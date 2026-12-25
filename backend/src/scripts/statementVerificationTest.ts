/**
 * TEST SCRIPT — bank statement checks and fingerprints (pure, no DB, no network)
 *
 * Usage:
 *   npm run test:statements
 */

import { assignFingerprints } from "../services/statementDedupService.js";
import { parseAxisBankPage } from "../services/parsers/axisBankParser.js";
import {
  pagesToRetry,
  parseMoney,
  verifyStatement,
  type ExtractedTransaction,
  type PageExtraction,
  type PrintedTotals,
} from "../services/statementVerification.js";

let pass = 0;
let fail = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  if (JSON.stringify(actual) === JSON.stringify(expected)) {
    pass++;
    console.log(`  ✓ ${label}`);
  } else {
    fail++;
    console.log(`  ✗ ${label}`);
    console.log(`      expected: ${JSON.stringify(expected)}`);
    console.log(`      actual  : ${JSON.stringify(actual)}`);
  }
}

/** row("05", -100, 900) = debit of 100 on 5 Nov leaving 900 */
const row = (day: string, amount: number, balance: number | null): ExtractedTransaction => ({
  date: `2026-11-${day}`,
  description: "x",
  amount: Math.abs(amount),
  type: amount < 0 ? "DEBIT" : "CREDIT",
  balance,
});
const page = (
  transactions: ExtractedTransaction[],
  opening: number | null = null,
  closing: number | null = null,
  extra: Partial<PageExtraction> = {}
): PageExtraction => ({
  opening_balance: opening, closing_balance: closing, transactions, ...extra,
});
const totals = (t: Partial<PrintedTotals>): PrintedTotals => ({
  debitTotal: null, creditTotal: null, debitCount: null, creditCount: null, ...t,
});
const balances = (pages: PageExtraction[]) => verifyStatement(pages).rows.map((r) => r.balance);

console.log("\n── Amounts ──────────────────────────────────\n");
check("commas", parseMoney("2,333.26"), 2333.26);
check("Indian grouping and rupee sign", parseMoney("₹ 1,00,000.50"), 100000.5);
check("Cr is positive", parseMoney("500.00 Cr"), 500);
check("Dr is negative", parseMoney("500.00Dr"), -500);
check("(Dr) is negative", parseMoney("500.00 (Dr)"), -500);
check("brackets are negative", parseMoney("(500.00)"), -500);
check("trailing minus is negative", parseMoney("500.00-"), -500);
check("empty, text and dates are not numbers", ["", "abc", "01/10/26", null].map(parseMoney), [null, null, null, null]);

console.log("\n── Balance checks ───────────────────────────\n");
{
  const ok = [page([row("01", -100, 900), row("02", 50, 950)], 1000, 950)];
  check("correct statement", verifyStatement(ok).status, "VERIFIED");

  const missing = verifyStatement([page([row("01", -100, 900), row("03", -10, 840)], 1000, 840)]);
  check("missing row is caught", missing.status, "FAILED");
  check("...at the right row", missing.issues[0]?.message, "Page 1: the balance after ₹10.00 debit on 3 Nov 2026 doesn't add up");

  const wrongType = verifyStatement([page([row("01", -100, 900), row("02", -50, 950), row("03", -50, 900)], 1000, 900)]);
  check("reversed type is corrected", [wrongType.status, wrongType.rows[1]?.type], ["VERIFIED", "CREDIT"]);

  const owed = verifyStatement([page([row("01", -100, 1100), row("02", -50, 1150), row("03", -50, 1200)], 1000, 1200)]);
  check("all rows reversed is reported, not flipped", [owed.status, owed.rows.map((r) => r.type)], ["FAILED", ["DEBIT", "DEBIT", "DEBIT"]]);

  const boundary = verifyStatement([page([row("01", -100, 900)], 1000), page([row("03", -10, 840)])]);
  check("gap between pages re-reads both", pagesToRetry(boundary, 3), [1, 2]);

  check("overdrawn account", verifyStatement([page([row("01", -100, -50), row("02", 80, 30)], 50, 30)]).status, "VERIFIED");
  check("page totals carried forward are ignored", verifyStatement([
    page([row("01", -100, 900)], 1000, 900), page([row("02", -50, 850)], 900, 850),
  ]).openingBalance, 1000);
  check("no opening/closing, balances still checked", verifyStatement([page([row("01", -100, 900), row("02", 50, 950)])]).status, "VERIFIED");
  check("unreadable page is never silent", verifyStatement([page([row("01", -100, 900)], 1000), page([], null, null, { unreadable: true })]).status, "FAILED");
}

console.log("\n── Newest first ─────────────────────────────\n");
{
  const result = verifyStatement([page([row("03", 50, 850)], null, 850), page([row("02", -100, 800), row("01", -100, 900)], 1000)]);
  check("reordered and verified", [result.status, result.rows.map((r) => r.date.slice(-2))], ["VERIFIED", ["01", "02", "03"]]);
  check("single day, order found from balances", balances([page([row("01", -50, 850), row("01", -100, 900)], 1000, 850)]), [900, 850]);
}

console.log("\n── Missing balances ─────────────────────────\n");
{
  check("gap is calculated when the next balance confirms it", balances([page([row("01", -100, 900), row("02", -50, null), row("03", -50, 800)], 1000, 800)]), [900, 850, 800]);
  const bad = verifyStatement([page([row("01", -100, 900), row("02", -50, null), row("03", -50, 790)], 1000, 790)]);
  check("...and left empty when it doesn't", [bad.status, bad.rows[1]?.balance], ["FAILED", null]);
  check("last row confirmed by the closing balance", balances([page([row("01", -100, 900), row("02", -50, null)], 1000, 850)]), [900, 850]);

  const none = [row("01", -100, null), row("02", 50, null)];
  check("no balance column: opening/closing used", verifyStatement([page(none, 1000, 950)]).status, "VERIFIED");
  check("no balance column: balances stay empty", balances([page(none, 1000, 950)]), [null, null]);
  check("no balance column: gap is caught", verifyStatement([page(none, 1000, 940)]).status, "FAILED");
  check("only printed totals", verifyStatement([page(none, null, null, { totals: totals({ debitTotal: 100, creditCount: 1 }) })]).status, "VERIFIED");
  check("nothing printed to check", verifyStatement([page(none)]).status, "UNVERIFIED");
}
{
  // A payment and its refund both missed: balances still chain, only counts reveal it.
  const result = verifyStatement([page([row("01", -100, 900)], 1000, 900, { totals: totals({ debitCount: 2, creditCount: 1 }) })]);
  check("net-zero missing pair caught by counts", [result.status, pagesToRetry(result, 2)], ["FAILED", [1, 2]]);
}

console.log("\n── Fingerprints ─────────────────────────────\n");
{
  const items = (rows: ExtractedTransaction[], description = "a") =>
    assignFingerprints(1n, rows.map((r, i) => ({
      direction: r.type === "CREDIT" ? ("credit" as const) : ("debit" as const),
      amount: r.amount.toFixed(2), description, descriptionReadable: null,
      transactionDate: r.date, statementSeq: i,
      balanceAfter: r.balance === null ? null : r.balance.toFixed(2),
    }))).map((i) => i.fingerprint);

  const retried = [row("05", -100, 900), row("05", 100, 1000), row("05", -100, 900)];
  check("description does not matter", items(retried, "one text"), items(retried, "ANOTHER text"));
  check("pay, refund, pay again: 3 distinct", new Set(items(retried)).size, 3);
  check("same amount, different balance: distinct", new Set(items([row("06", -23.04, 500), row("06", -23.04, 476.96)])).size, 2);
  check("no balances, identical rows: distinct", new Set(items([row("06", -100, null), row("06", -100, null)])).size, 2);
  check("longer statement keeps earlier fingerprints", items([...retried, row("07", -1, 899)]).slice(0, 3), items(retried));
}

console.log("\n── Axis parser through the same checks ──────\n");
{
  const p1 = "AXIS BANK\nOPENING BALANCE 1,000.00\n01-11-2026 UPI/P2M/1/CAFE/x 100.00 900.00 001";
  const p2 = "02-11-2026 NEFT/1/SALARY/x 500.00 1,400.00 001\n03-11-2026 UPI/P2M/2/SHOP/x 400.00 1,000.00 001\nCLOSING BALANCE 1,000.00";
  const result = verifyStatement([parseAxisBankPage(p1), parseAxisBankPage(p2)]);
  check("verified with balances", [result.status, result.rows.map((r) => r.balance)], ["VERIFIED", [900, 1400, 1000]]);
  check("credit at the top of page 2 is no longer a debit", result.rows[1]?.type, "CREDIT");

  const footer = parseAxisBankPage("01-11-2026\nUPI/P2M/1/CAFE\n/UPI/YES BANK 100.00 900.00 001\nAXIS BANK\nPage 1 of 3\n\n-- 1 of 1 --");
  check("page footer doesn't swallow the last row", footer.transactions.map((t) => [t.description, t.balance]), [["UPI/P2M/1/CAFE /UPI/YES BANK", 900]]);
}

console.log(`\n${pass} passed, ${fail} failed\n`);
process.exit(fail > 0 ? 1 : 0);
