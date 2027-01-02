/**
 * Parser for ICICI Bank account statements (PDF text).
 *
 * Format characteristics:
 *  - A row starts with its number and date, and ends with AMOUNT BALANCE, often
 *    a few lines further down: "12 22.08.2018 label" / "BIL/..." / "600.00 342.45"
 *  - Rows are numbered 1, 2, 3..., so a missing one is noticed
 *  - Withdrawals and deposits look the same in the text, so the type comes from
 *    the balance going up or down
 *  - No opening balance is printed, so the type of the very first row comes from
 *    the column its amount is in
 */

import { parseMoney, type ExtractedTransaction, type PageExtraction } from "../statementVerification.js";
import { readPositionedTexts } from "./pdfPositions.js";
import type { StatementFile } from "./statementParser.js";
import { toTitleCase } from "./textHelpers.js";

const MONEY = String.raw`-?[\d,]+\.\d{2}`;
const MONEY_RE = new RegExp(`^${MONEY}$`);
const ROW_START_RE = /^(\d+)\s+(\d{2})\.(\d{2})\.(\d{4})(?:\s+(.*))?$/;
const ROW_END_RE = new RegExp(`^(?:(.*?)\\s+)?(${MONEY})\\s+(${MONEY})$`);
const COLUMNS_RE =
  /S\s*No\.?\s+Transaction\s+Date\s+Cheque\s+Number\s+Transaction\s+Remarks\s+Withdrawal\s+Amount\s*\(INR\s*\)\s+Deposit\s+Amount/i;

// ── Human-readable description rules ─────────────────────────────────────────

/** Remarks that say nothing about the payment. */
const NO_REMARK_RE = /^(|NA|UPI|HI|PAYMENT|PAYMENT FR.*)$/i;

function humanReadable(label: string, remarks: string): string {
  const parts = remarks.split("/").map((p) => p.trim());

  if (/Int\.Pd/i.test(remarks)) return "Interest Paid";
  if (/CASH WDL/i.test(remarks)) return "ATM Withdrawal";

  const salary = /\/(Salary\b[^/]*)/i.exec(remarks);
  if (salary) return toTitleCase(salary[1]!);

  // UPI/REF/REMARK/VPA/BANK, or UPI/PAYEE/VPA/...
  if (/^UPI\//i.test(remarks)) {
    const [, first = "", remark = "", vpa = ""] = parts;
    if (!/^\d+$/.test(first)) return toTitleCase(first);
    return NO_REMARK_RE.test(remark) ? vpa.split("@")[0]! : toTitleCase(remark);
  }
  // The label of an IMPS transfer is the payee or the remark.
  if (/^MMT\/IMPS\//i.test(remarks)) {
    return NO_REMARK_RE.test(label) ? "IMPS Transfer" : toTitleCase(label);
  }
  // NEFT-REF-NAME-...
  const neft = /^(?:NEFT|RTGS)-[^-]+-([^-]+)/i.exec(remarks);
  if (neft) return toTitleCase(neft[1]!);

  // REF SHOP or VISA REF SHOP: card refunds, such as fuel surcharges
  const refund = /^(?:VISA )?REF (.+)/i.exec(remarks);
  if (refund) return `Refund - ${toTitleCase(refund[1]!)}`;

  // Card payments: VPS/SHOP/...; I-Debit: IIN/I-Debit/SHOP/...; bills: BIL/REF/REMARK/...
  const named = /^(?:(?:VPS|VIN|IPS)\/|IIN\/(?:I-Debit\/)?|BIL\/\d+\/)([^/]+)/i.exec(remarks);
  if (named) return toTitleCase(named[1]!);

  return toTitleCase((remarks || label).slice(0, 60));
}

// ── Rows ─────────────────────────────────────────────────────────────────────

type RawRow = { date: string; label: string; remarks: string; amount: number; balance: number };

/** Lines break at spaces, or inside a long reference after or before a symbol. */
function joinLines(lines: string[]): string {
  return lines
    .filter(Boolean)
    .reduce((text, line) => text + (/[-./@_]$/.test(text) || /^[@/]/.test(line) ? "" : " ") + line, "")
    .replace(/\s+/g, " ")
    .trim();
}

/** Throws when something is not understood, so that no row is lost silently. */
function readRows(pageTexts: string[]): RawRow[][] {
  let count = 0;
  return pageTexts.map((pageText) => {
    const rows: RawRow[] = [];
    let open: { date: string; lines: string[] } | null = null;

    for (const line of pageText.split("\n").map((l) => l.trim()).filter(Boolean)) {
      let rest = line;
      const start = ROW_START_RE.exec(line);
      if (start && Number(start[1]) === count + 1) {
        if (open) throw new Error(`row ${count} has no amount`);
        count++;
        open = { date: `${start[4]}-${start[3]}-${start[2]}`, lines: [] };
        rest = start[5] ?? "";
      } else if (!open) {
        if (start || ROW_END_RE.test(line)) throw new Error(`row ${count + 1} is missing`);
        continue;
      }

      const end = ROW_END_RE.exec(rest);
      open.lines.push(end ? end[1] ?? "" : rest);
      if (end) {
        rows.push({
          date: open.date,
          label: open.lines[0]!,
          remarks: joinLines(open.lines.slice(1)),
          amount: parseMoney(end[2])!,
          balance: parseMoney(end[3])!,
        });
        open = null;
      }
    }
    if (open) throw new Error(`row ${count} has no amount`);
    return rows;
  });
}

/** In which column the first amount of a page is printed. */
async function firstAmountType(file: StatementFile, pageNum: number): Promise<"CREDIT" | "DEBIT"> {
  const texts = await readPositionedTexts(file, pageNum);
  const withdrawal = texts.find((t) => /^Withdrawal/i.test(t.text));
  const deposit = texts.find((t) => /^Deposit/i.test(t.text));
  const amount = texts.find((t) => MONEY_RE.test(t.text));
  if (!withdrawal || !deposit || !amount) throw new Error("amount columns not found");
  const distance = (column: { centerX: number }) => Math.abs(amount.centerX - column.centerX);
  return distance(deposit) < distance(withdrawal) ? "CREDIT" : "DEBIT";
}

// ── Parser ───────────────────────────────────────────────────────────────────

export function isIciciBankStatement(pageTexts: string[]): boolean {
  const text = pageTexts.join("\n");
  return COLUMNS_RE.test(text) && /ICICI/i.test(text);
}

export async function parseIciciBankStatement(
  pageTexts: string[],
  file: StatementFile
): Promise<PageExtraction[]> {
  const pages = readRows(pageTexts);
  const firstPage = pages.findIndex((rows) => rows.length > 0);
  if (firstPage < 0) throw new Error("no transactions found");

  const first = pages[firstPage]![0]!;
  const firstType = await firstAmountType(file, firstPage + 1);
  const opening =
    Math.round((first.balance + (firstType === "CREDIT" ? -first.amount : first.amount)) * 100) / 100;

  let previous = opening;
  const result = pages.map((rows): PageExtraction => ({
    opening_balance: null,
    closing_balance: null,
    transactions: rows.map((row): ExtractedTransaction => {
      const type = row.balance > previous ? "CREDIT" : "DEBIT";
      previous = row.balance;
      // Labels like "VISA trxn" or the reference again add nothing.
      const useLabel = !/\btrxn$/i.test(row.label) && !row.remarks.includes(row.label);
      return {
        date: row.date,
        description: useLabel || !row.remarks ? `${row.label} ${row.remarks}`.trim() : row.remarks,
        description_human_readable: humanReadable(row.label, row.remarks) || undefined,
        amount: row.amount,
        type,
        balance: row.balance,
      };
    }),
  }));

  result[0]!.opening_balance = opening;
  result.at(-1)!.closing_balance = previous;
  return result;
}
