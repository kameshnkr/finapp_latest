/**
 * Parser for HDFC Bank account statements (PDF text).
 *
 * Format characteristics:
 *  - A row is one line: DATE NARRATION REF VALUE_DATE AMOUNT BALANCE
 *  - The narration wraps after 40 characters, onto the lines BELOW the row
 *  - Withdrawals and deposits look the same in the text, so the type comes from
 *    the balance going up or down
 *  - The opening balance is only in the summary on the last page, so the pages
 *    have to be read together
 */

import { parseMoney, type ExtractedTransaction, type PageExtraction } from "../statementVerification.js";

const DATE = String.raw`\d{2}\/\d{2}\/(?:\d{4}|\d{2})`;
const MONEY = String.raw`-?[\d,]+\.\d{2}`;

const ROW_RE = new RegExp(`^(${DATE})\\s+(.+?)\\s+${DATE}\\s+(${MONEY})\\s+(${MONEY})$`);
const SUMMARY_RE = new RegExp(
  `STATEMENT SUMMARY[\\s\\S]*?^\\s*(${MONEY})\\s+(\\d+)\\s+(\\d+)\\s+(${MONEY})\\s+(${MONEY})\\s+(${MONEY})\\s*$`,
  "im"
);
const COLUMNS_RE =
  /Narration\s+Chq\.?\s*\/\s*Ref\.?\s*No\.?\s+Value\s+D(?:t|ate)\.?\s+Withdrawal\s+Amt\.?\s+Deposit\s+Amt/i;
/** First line after the rows of a page. */
const ROWS_END_RE = /^(Page No\b|STATEMENT SUMMARY|HDFC BANK L|\*Closing balance|-- \d+ of \d+ --)/i;

const NARRATION_WIDTH = 40;

// ── Human-readable description rules ─────────────────────────────────────────

function toTitleCase(s: string): string {
  return s
    .toLowerCase()
    .replace(/(^|[\s(.&/-])([a-z])/g, (_, before: string, c: string) => before + c.toUpperCase())
    .replace(/\s+/g, " ")
    .trim();
}

/** "POS 400000XXXXXX1234 SHOP": what follows the masked card number. */
const CARD = String.raw`\d{4,6}X+\d{4}`;

const READABLE_RULES: [RegExp, (m: RegExpExecArray) => string][] = [
  [/^INTEREST PAID/i, () => "Interest Paid"],
  [/^DC INTL POS TXN (MARKUP|DCC)/i, (m) => `International Card ${m[1]!.toUpperCase() === "DCC" ? "DCC" : "Markup"} Fee`],
  // UPI-PAYEE-VPA@BANK-IFSC-REF-REMARK
  [/^UPI-(.+?)-[^-\s]*@/i, (m) => toTitleCase(m[1]!)],
  [/^UPI-([^-]+)/i, (m) => toTitleCase(m[1]!)],
  // NEFT CR-IFSC-NAME-...
  [/^(?:NEFT|RTGS) (?:CR|DR)-[^-]+-([^-]+)/i, (m) => toTitleCase(m[1]!)],
  // IMPS-REF-NAME-...
  [/^IMPS-\d+-([^-]+)/i, (m) => toTitleCase(m[1]!)],
  // ACH D- COMPANY-REF
  [/^ACH [CD]-\s*([^-]+)/i, (m) => toTitleCase(m[1]!)],
  // ATW-CARD-ATM_ID-CITY
  [/^(?:ATW|NWD|EAW)-[^-]+-[^-]+-(.+)/i, (m) => `ATM Withdrawal - ${toTitleCase(m[1]!)}`],
  [/^(?:ATW|NWD|EAW)-/i, () => "ATM Withdrawal"],
  // Card payments; international ones have a terminal number, date and time first
  [
    new RegExp(`^(?:ME DC SI|POS) ${CARD} (?:\\d+ \\d{2}[A-Z]{3}\\d{2} \\d{2}:\\d{2}:\\d{2} )?(.+)`, "i"),
    (m) => toTitleCase(m[1]!),
  ],
];

function humanReadable(narration: string): string {
  for (const [pattern, name] of READABLE_RULES) {
    const match = pattern.exec(narration);
    const readable = match && name(match);
    if (readable) return readable;
  }
  return toTitleCase(narration.slice(0, 60));
}

// ── Rows ─────────────────────────────────────────────────────────────────────

type RawRow = { date: string; lines: string[]; ref: string; amount: number; balance: number };

function toIsoDate(raw: string): string {
  const [dd, mm, yy] = raw.split("/");
  return `${yy!.length === 2 ? `20${yy}` : yy}-${mm}-${dd}`;
}

function readRows(pageText: string): RawRow[] {
  const rows: RawRow[] = [];
  let current: RawRow | null = null;

  for (const line of pageText.split("\n").map((l) => l.trim()).filter(Boolean)) {
    const match = ROW_RE.exec(line);
    if (match) {
      // The reference is the last word before the value date.
      const [, text, ref = ""] = /^(.+?)(?:\s+([A-Z]*\d[A-Z0-9]{5,}))?$/i.exec(match[2]!)!;
      current = {
        date: toIsoDate(match[1]!),
        lines: [text!],
        ref: /^0+$/.test(ref) ? "" : ref,
        amount: parseMoney(match[3])!,
        balance: parseMoney(match[4])!,
      };
      rows.push(current);
    } else if (ROWS_END_RE.test(line)) {
      current = null;
    } else {
      current?.lines.push(line);
    }
  }
  return rows;
}

/** A full line was cut mid-word; a shorter one ended at a space. */
function joinNarration(lines: string[]): string {
  return lines
    .reduce((text, line, i) => text + (lines[i - 1]!.length >= NARRATION_WIDTH ? "" : " ") + line)
    .replace(/\s+/g, " ");
}

// ── Parser ───────────────────────────────────────────────────────────────────

export function isHdfcBankStatement(pageTexts: string[]): boolean {
  const text = pageTexts.join("\n");
  return COLUMNS_RE.test(text) && /HDFC BANK L(?:IMITED|TD)/i.test(text);
}

/** Throws when there is no summary: the first row's type can't be known then. */
export function parseHdfcBankStatement(pageTexts: string[]): PageExtraction[] {
  const summary = SUMMARY_RE.exec(pageTexts.join("\n"));
  if (!summary) throw new Error("statement summary not found");
  const [opening, debitCount, creditCount, debitTotal, creditTotal, closing] = summary
    .slice(1)
    .map(parseMoney);

  let previous = opening!;
  const pages = pageTexts.map((pageText): PageExtraction => {
    const transactions = readRows(pageText).map((row): ExtractedTransaction => {
      const type = row.balance > previous ? "CREDIT" : "DEBIT";
      previous = row.balance;
      const narration = joinNarration(row.lines);
      return {
        date: row.date,
        description: row.ref && !narration.includes(row.ref) ? `${narration} ${row.ref}` : narration,
        description_human_readable: humanReadable(narration),
        amount: row.amount,
        type,
        balance: row.balance,
      };
    });
    return { opening_balance: null, closing_balance: null, transactions };
  });

  pages[0]!.opening_balance = opening!;
  const last = pages.at(-1)!;
  last.closing_balance = closing!;
  last.totals = {
    debitTotal: debitTotal!,
    creditTotal: creditTotal!,
    debitCount: debitCount!,
    creditCount: creditCount!,
  };
  return pages;
}
