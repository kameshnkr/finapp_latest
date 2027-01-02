/**
 * Checks extracted statement rows against the balances and totals the bank
 * printed. Pure logic, shared by every extraction path (coded parsers and LLM).
 *
 * All arithmetic is done in paise (integers) to avoid floating-point drift.
 */

export type TxType = "CREDIT" | "DEBIT";

export type ExtractedTransaction = {
  date: string; // YYYY-MM-DD
  description: string;
  description_human_readable?: string;
  amount: number;
  type: TxType;
  /** Running balance printed on the row; null when the statement shows none. */
  balance: number | null;
};

export type PrintedTotals = {
  debitTotal: number | null;
  creditTotal: number | null;
  debitCount: number | null;
  creditCount: number | null;
};

export type PageExtraction = {
  opening_balance: number | null;
  closing_balance: number | null;
  transactions: ExtractedTransaction[];
  totals?: PrintedTotals;
  /** The extractor's output could not be parsed at all. */
  unreadable?: boolean;
  /** Rows dropped because a required field was missing or invalid. */
  invalidRows?: number;
};

export type VerificationIssue = {
  kind: "PAGE" | "ROW" | "OVERALL" | "TOTALS";
  message: string;
  /** Pages worth reading again; empty when the problem can't be located. */
  pages: number[];
};

export type VerifiedRow = ExtractedTransaction & { pageNum: number };

export type VerificationResult = {
  /** UNVERIFIED = the statement prints nothing we could check against. */
  status: "VERIFIED" | "FAILED" | "UNVERIFIED";
  issues: VerificationIssue[];
  /** Oldest first, with balances filled in and types corrected where provable. */
  rows: VerifiedRow[];
  openingBalance: number | null;
  closingBalance: number | null;
};

const paise = (value: number): number => Math.round(value * 100);
const signed = (t: { amount: number; type: TxType }): number =>
  t.type === "CREDIT" ? paise(t.amount) : -paise(t.amount);

/**
 * Reads a printed amount: "2,333.26", "₹ 1,000.00", "500.00 Dr", "(500.00)",
 * "500.00-". Returns null for anything that is not clearly a number.
 */
export function parseMoney(raw: unknown): number | null {
  if (typeof raw === "number") return Number.isFinite(raw) ? raw : null;
  if (typeof raw !== "string") return null;

  let s = raw.trim().replace(/^(?:₹|rs\.?|inr)\s*/i, "");
  let negative = false;
  const suffix = /\s*\(?(?<![a-z])(dr|cr)\.?\)?$/i.exec(s);
  if (suffix) {
    negative = suffix[1]!.toLowerCase() === "dr";
    s = s.slice(0, suffix.index);
  }
  if (/^\(.*\)$/.test(s)) {
    negative = true;
    s = s.slice(1, -1);
  }
  if (/^-|-$/.test(s)) {
    negative = true;
    s = s.replace(/^-|-$/g, "");
  }
  s = s.replace(/[,\s]/g, "");
  if (!/^\d+(\.\d+)?$/.test(s)) return null;
  const value = parseFloat(s);
  return negative ? -value : value;
}

function describe(row: VerifiedRow): string {
  const amount = row.amount.toLocaleString("en-IN", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
  const date = new Date(`${row.date}T00:00:00Z`).toLocaleDateString("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  });
  return `₹${amount} ${row.type.toLowerCase()} on ${date}`;
}

type NumberedPage = PageExtraction & { pageNum: number };

/**
 * Opening/closing balance of the whole statement. Values that only carry a
 * balance from one page to the next are ignored.
 */
function resolveStatementBalances(pages: NumberedPage[]): {
  opening: number | null;
  closing: number | null;
} {
  const sameAmount = (a: number | null, b: number | null | undefined) =>
    a !== null && b !== null && b !== undefined && paise(a) === paise(b);
  const lastBalance = (upTo: NumberedPage[]) =>
    upTo.flatMap((p) => p.transactions).at(-1)?.balance;

  const opening = pages.find(
    (p, i) =>
      p.opening_balance !== null && !sameAmount(p.opening_balance, lastBalance(pages.slice(0, i)))
  );
  const closing = pages
    .filter((p, i) => {
      if (p.closing_balance === null) return false;
      const hasLaterRows = pages.slice(i + 1).some((later) => later.transactions.length > 0);
      return !(hasLaterRows && sameAmount(p.closing_balance, lastBalance(pages.slice(0, i + 1))));
    })
    .at(-1);
  return {
    opening: opening?.opening_balance ?? null,
    closing: closing?.closing_balance ?? null,
  };
}

/** Puts pages and rows oldest-first; some banks print the newest first. */
function toChronological(input: PageExtraction[]): NumberedPage[] {
  const pages = input.map((p, i) => ({ ...p, pageNum: i + 1 }));
  const reversed = () =>
    pages.map((p) => ({ ...p, transactions: [...p.transactions].reverse() })).reverse();

  const rows = pages.flatMap((p) => p.transactions);
  const first = rows[0];
  const last = rows.at(-1);
  if (!first || !last || first.date < last.date) return pages;
  if (first.date > last.date) return reversed();

  // Single-day statement: dates can't tell, so see which way the balances run.
  const breaks = (ordered: ExtractedTransaction[]) =>
    ordered.filter((row, i) => {
      const prev = ordered[i - 1]?.balance;
      return (
        prev !== undefined && prev !== null && row.balance !== null &&
        paise(prev) + signed(row) !== paise(row.balance)
      );
    }).length;
  return breaks([...rows].reverse()) < breaks(rows) ? reversed() : pages;
}

/**
 * Walks the rows checking previous balance ± amount = this balance.
 *  - A type that is provably the wrong way round is corrected in place.
 *  - Missing balances are calculated, but kept only once they lead exactly to
 *    the next printed balance (or the closing balance).
 */
function checkRunningBalance(
  rows: VerifiedRow[],
  opening: number | null,
  closing: number | null
): { issues: VerificationIssue[]; comparisons: number } {
  type Step = { row: VerifiedRow; index: number; before: number };
  const mismatches: Step[] = [];
  let matched = 0;
  let calculated: VerifiedRow[] = [];
  let prev = opening === null ? null : paise(opening);

  const discardCalculated = () => {
    for (const row of calculated) row.balance = null;
    calculated = [];
  };

  rows.forEach((row, index) => {
    if (row.balance === null) {
      if (prev === null) return;
      prev += signed(row);
      row.balance = prev / 100;
      calculated.push(row);
      return;
    }
    const printed = paise(row.balance);
    if (prev !== null) {
      if (prev + signed(row) === printed) {
        matched++;
        calculated = [];
      } else {
        mismatches.push({ row, index, before: prev });
        discardCalculated();
      }
    }
    prev = printed;
  });
  if (calculated.length > 0 && !(closing !== null && prev === paise(closing))) {
    discardCalculated();
  }

  // If most rows look reversed, the balance itself means something else (e.g.
  // amount owed on a card), so flipping would be a guess rather than a proof.
  const reversed = mismatches.filter((m) => m.before - signed(m.row) === paise(m.row.balance!));
  const canCorrect = matched > reversed.length;
  if (canCorrect) {
    for (const { row } of reversed) row.type = row.type === "CREDIT" ? "DEBIT" : "CREDIT";
  }

  const issues = mismatches
    .filter((m) => !(canCorrect && reversed.includes(m)))
    .map(({ row, index }): VerificationIssue => {
      const previousPage = rows[index - 1]?.pageNum ?? row.pageNum;
      return {
        kind: "ROW",
        message: `Page ${row.pageNum}: the balance after ${describe(row)} doesn't add up`,
        pages: [...new Set([previousPage, row.pageNum])],
      };
    });

  for (const row of rows) {
    if (row.balance === null) {
      issues.push({
        kind: "ROW",
        message: `Page ${row.pageNum}: no balance found for ${describe(row)}`,
        pages: [row.pageNum],
      });
    }
  }
  return { issues, comparisons: matched + mismatches.length };
}

function checkTotals(rows: VerifiedRow[], totals: PrintedTotals): VerificationIssue[] {
  const of = (type: TxType) => rows.filter((r) => r.type === type);
  const sum = (type: TxType) => of(type).reduce((acc, r) => acc + paise(r.amount), 0);
  const checks: [string, number | null, number][] = [
    ["number of debits", totals.debitCount, of("DEBIT").length],
    ["number of credits", totals.creditCount, of("CREDIT").length],
    ["total debits", totals.debitTotal === null ? null : paise(totals.debitTotal), sum("DEBIT")],
    ["total credits", totals.creditTotal === null ? null : paise(totals.creditTotal), sum("CREDIT")],
  ];
  return checks
    .filter(([, printed, actual]) => printed !== null && Math.abs(printed) !== actual)
    .map(([label]) => ({
      kind: "TOTALS" as const,
      message: `The ${label} doesn't match the statement's own summary`,
      pages: [],
    }));
}

const hasAnyTotal = (t: PrintedTotals | undefined): t is PrintedTotals =>
  t !== undefined && Object.values(t).some((v) => v !== null);

export function verifyStatement(input: PageExtraction[]): VerificationResult {
  const pages = toChronological(input);
  const { opening, closing } = resolveStatementBalances(pages);
  const rows: VerifiedRow[] = pages.flatMap((p) =>
    p.transactions.map((t) => ({ ...t, pageNum: p.pageNum }))
  );

  const issues: VerificationIssue[] = [];
  let checked = false;

  for (const page of pages) {
    if (page.unreadable) {
      issues.push({
        kind: "PAGE",
        message: `Page ${page.pageNum} couldn't be read`,
        pages: [page.pageNum],
      });
    } else if (page.invalidRows) {
      issues.push({
        kind: "PAGE",
        message: `Page ${page.pageNum}: ${page.invalidRows} row(s) couldn't be read`,
        pages: [page.pageNum],
      });
    }
  }

  if (rows.some((r) => r.balance !== null)) {
    const running = checkRunningBalance(rows, opening, closing);
    issues.push(...running.issues);
    checked = running.comparisons > 0;
  }

  if (closing !== null) {
    const net = rows.reduce((acc, r) => acc + signed(r), 0);
    const lastBalance = rows.at(-1)?.balance ?? null;
    const expected =
      opening !== null ? paise(opening) + net : lastBalance !== null ? paise(lastBalance) : null;
    if (expected !== null) {
      checked = true;
      if (expected !== paise(closing)) {
        issues.push({
          kind: "OVERALL",
          message: "The transactions don't add up to the closing balance",
          pages: [],
        });
      }
    }
  }

  const totals = pages.map((p) => p.totals).filter(hasAnyTotal).at(-1);
  if (totals) {
    checked = true;
    issues.push(...checkTotals(rows, totals));
  }

  return {
    status: issues.length > 0 ? "FAILED" : checked ? "VERIFIED" : "UNVERIFIED",
    issues,
    rows,
    openingBalance: opening,
    // Some banks print no closing balance; the balance after the last row is the same.
    closingBalance: closing ?? rows.at(-1)?.balance ?? null,
  };
}

/** Pages to read again. Falls back to all pages when the fault can't be located. */
export function pagesToRetry(result: VerificationResult, totalPages: number): number[] {
  const located = new Set(result.issues.flatMap((i) => i.pages));
  if (located.size > 0) return [...located].sort((a, b) => a - b);
  return result.issues.length > 0 ? Array.from({ length: totalPages }, (_, i) => i + 1) : [];
}

/** Lower is better. A lost page is worse than any number of row problems. */
export function issueScore(result: VerificationResult): number {
  return result.issues.reduce((acc, i) => acc + (i.kind === "PAGE" ? 1000 : 1), 0);
}
