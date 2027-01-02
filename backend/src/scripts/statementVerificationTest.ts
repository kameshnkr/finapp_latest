/**
 * TEST SCRIPT — bank statement checks and fingerprints (pure, no DB, no network)
 *
 * Usage:
 *   npm run test:statements
 */

import { mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { PDFDocument } from "pdf-lib";
import { parseForcedLlmAccounts, parseIdList } from "../config/statementParserConfig.js";
import { assignFingerprints } from "../services/statementDedupService.js";
import { isAxisBankPage, parseAxisBankPage } from "../services/parsers/axisBankParser.js";
import { runStaticParsers as runParsers, STATEMENT_PARSERS } from "../services/parsers/index.js";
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
  check("no closing balance printed: the last row's is used", verifyStatement([page([row("01", -100, 900), row("02", 50, 950)])]).closingBalance, 950);
  check("...also when the newest is first", verifyStatement([page([row("02", 50, 950), row("01", -100, 900)])]).closingBalance, 950);
  check("...but not when it isn't printed either", verifyStatement([page([row("01", -100, 900), row("02", 50, null)])]).closingBalance, null);
  check("a printed closing balance is kept", verifyStatement([page([row("01", -100, 900)], 1000, 800)]).closingBalance, 800);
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

/** Only the ICICI parser opens the file. */
const runStaticParsers = (texts: string[], disabledIds: string[] = [], path = "not-needed.pdf") =>
  runParsers(texts, { path }, disabledIds);

// Made-up rows in the layout of a real HDFC statement.
const HDFC_COLUMNS = "Date Narration Chq./Ref.No. Value Dt Withdrawal Amt. Deposit Amt. Closing Balance";
const HDFC_FOOTER = "Page No .: 1\nMR TEST USER\nStatement of account\tFrom : 01/11/2026 To : 30/11/2026\nHDFC BANK LIMITED\n*Closing balance includes funds earmarked for hold";
const hdfcPages = (closing = "1,390.00") => [
  [
    HDFC_COLUMNS,
    "01/11/26 ME DC SI 400000XXXXXX1234 NIMBUS, AI POW 0000000000001111 01/11/26 100.00 900.00",
    "ERED IDE",
    "02/11/26 UPI-CAFE ONE-CAFE@OKAXIS-UTIB0000001-123 0000123456789012 02/11/26 10.00 890.00",
    "456789012-AXIS BANK",
    HDFC_FOOTER,
  ].join("\n"),
  [
    "03/11/26 NEFT CR-ABCD0000001-ACME CORP-TEST USER 0000000000002222 03/11/26 600.00 1,490.00",
    "04/11/26 POS 400000XXXXXX1234 123456 04NOV26 19:4 0000000000003333 04/11/26 100.00 1,390.00",
    "3:37 CITY STORE",
    "STATEMENT SUMMARY :-",
    "Opening Balance Dr Count Cr Count Debits Credits Closing Bal",
    `1,000.00 3 1 210.00 600.00 ${closing}`,
    "Generated On: 01-DEC-2026 10:00",
    HDFC_FOOTER,
  ].join("\n"),
];
const axisPages = [
  "AXIS BANK\nOPENING BALANCE 1,000.00\n01-11-2026 NEFT/1/SALARY/HDFC BANK LTD 500.00 1,500.00 001\nCLOSING BALANCE 1,500.00",
];

console.log("\n── HDFC parser ──────────────────────────────\n");
{
  const { parserId, pages } = await runStaticParsers(hdfcPages());
  const result = verifyStatement(pages.filter((p) => p !== null));
  check("read and verified", [parserId, result.status], ["hdfc_statement_parser_v1", "VERIFIED"]);
  check("dates", result.rows.map((r) => r.date), ["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04"]);
  check("types, also at the top of a page", result.rows.map((r) => r.type), ["DEBIT", "DEBIT", "CREDIT", "DEBIT"]);
  check("names", result.rows.map((r) => r.description_human_readable), ["Nimbus, Ai Powered Ide", "Cafe One", "Acme Corp", "City Store"]);
  check("wrapped narration is joined, footer left out", result.rows[1]?.description, "UPI-CAFE ONE-CAFE@OKAXIS-UTIB0000001-123456789012-AXIS BANK 0000123456789012");
  check("wrong totals: not used", (await runStaticParsers(hdfcPages("1,300.00"))).parserId, null);
  check("missing row: not used", (await runStaticParsers(hdfcPages().map((p) => p.replace(/^02\/11.*\n.*\n/m, "")))).parserId, null);
  check("no summary: not used", (await runStaticParsers(hdfcPages().slice(0, 1))).parserId, null);
}

// Made-up rows in the layout of a real ICICI statement.
const ICICI_COLUMNS = "S No. Transaction\nDate Cheque Number Transaction Remarks Withdrawal\nAmount (INR)\nDeposit\nAmount (INR)\nBalance\n(INR)";
const ICICI_FOOTER = "Never share your OTP\nwww.icici.bank.in Dial your Bank";
const iciciPages = [
  [
    "1", ICICI_COLUMNS,
    "1 01.11.2026 VISA trxn", "VPS/CITY STORE /20261101000000/0 200.00 1000.00",
    "2 02.11.2026 600000000001", "UPI/600000000001/UPI/some.shop@ok/Axis", "Bank Ltd.", "50.00 1050.00",
    "3 03.11.2026 Salary trxn", "SAL/Salary Oct 2026 5000.00 6050.00",
    "TEST USER, 5-82/1, Some Street - 500001",
    "Statement of Transactions in Account no. 000000000000 in INR for the period November 1, 2026 - November 30, 2026",
    ICICI_FOOTER,
  ].join("\n"),
  [
    "2", ICICI_COLUMNS,
    "4 04.11.2026 Mr Landlord", "MMT/IMPS/600000000002/rent/Mr", "Landlord/SBIN0000001", "6000.00 50.00",
    "5 05.11.2026 Credit trxn", "000000000000:Int.Pd:30-06-2026 to 28-09-2026 7.00 57.00",
    "Legends for transactions in your Account Statement", ICICI_FOOTER,
  ].join("\n"),
];
const tempDir = mkdtempSync(join(tmpdir(), "icici-test-"));
/** A page with the first amount under "Withdrawal" (x 430) or "Deposit" (x 495). */
const iciciPdf = async (amountX: number) => {
  const pdf = await PDFDocument.create();
  const pdfPage = pdf.addPage();
  const draw = (text: string, x: number, y: number) => pdfPage.drawText(text, { x, y, size: 8 });
  draw("Withdrawal", 399, 619);
  draw("Deposit", 474, 619);
  draw("Balance", 532, 619);
  draw("200.00", amountX, 589);
  draw("1000.00", 540, 589);
  const path = join(tempDir, `${amountX}.pdf`);
  writeFileSync(path, await pdf.save());
  return path;
};

console.log("\n── ICICI parser ─────────────────────────────\n");
{
  const withdrawal = await iciciPdf(430);
  const { parserId, pages } = await runStaticParsers(iciciPages, [], withdrawal);
  const result = verifyStatement(pages.filter((p) => p !== null));
  check("read and verified", [parserId, result.status], ["icici_statement_parser_v1", "VERIFIED"]);
  check("dates", result.rows.map((r) => r.date.slice(-2)), ["01", "02", "03", "04", "05"]);
  check("types", result.rows.map((r) => r.type), ["DEBIT", "CREDIT", "CREDIT", "DEBIT", "CREDIT"]);
  check("names", result.rows.map((r) => r.description_human_readable), ["City Store", "some.shop", "Salary Oct 2026", "Mr Landlord", "Interest Paid"]);
  check("wrapped remarks are joined, footer left out", result.rows[3]?.description, "MMT/IMPS/600000000002/rent/Mr Landlord/SBIN0000001");
  check("labels that say nothing are left out", result.rows[0]?.description, "VPS/CITY STORE /20261101000000/0");
  check("first row a withdrawal: opening balance", [result.openingBalance, result.closingBalance], [1200, 57]);

  const deposit = await runStaticParsers(iciciPages, [], await iciciPdf(495));
  check("first row a deposit", [deposit.pages[0]?.opening_balance, deposit.pages[0]?.transactions[0]?.type], [800, "CREDIT"]);

  const edited = async (from: RegExp | string, to: string) =>
    (await runStaticParsers(iciciPages.map((p) => p.replace(from, to)), [], withdrawal)).parserId;
  check("missing row: not used", await edited(/^2 02\.11[\s\S]*?1050\.00\n/m, ""), null);
  check("missing last row: not used", await edited("5 05.11.2026", "05.11.2026"), null);
  check("row without amounts: not used", await edited("7.00 57.00", ""), null);
  check("wrong amount: not used", await edited("50.00 1050.00", "51.00 1050.00"), null);
  check("columns not found: not used", (await runStaticParsers(iciciPages)).parserId, null);
}
rmSync(tempDir, { recursive: true });

console.log("\n── Choosing a parser ────────────────────────\n");
{
  check("ids are unique", new Set(STATEMENT_PARSERS.map((p) => p.id)).size, STATEMENT_PARSERS.length);
  check("HDFC statement mentioning Axis also looks like Axis", isAxisBankPage(hdfcPages()[0]!), true);
  check("...but is read as HDFC (see above); Axis mentioning HDFC is Axis", (await runStaticParsers(axisPages)).parserId, "axis_statement_parser_v1");
  check("unknown bank goes to the LLM", await runStaticParsers(["SOME BANK\n01/11/26 X 1.00 2.00", "page 2"]), { parserId: null, pages: [null, null] });
  check("Axis page that wasn't understood goes to the LLM", (await runStaticParsers([...axisPages, "02-11-2026 something new"])).pages.map((p) => p === null), [false, true]);
  check("Axis statement without transactions", (await runStaticParsers(["AXIS BANK\nOPENING BALANCE 5.00\nCLOSING BALANCE 5.00"])).parserId, "axis_statement_parser_v1");
  check("disabled parser is skipped", (await runStaticParsers(hdfcPages(), ["hdfc_statement_parser_v1"])).parserId, null);
  check("...and the others still work", (await runStaticParsers(axisPages, ["hdfc_statement_parser_v1"])).parserId, "axis_statement_parser_v1");
}

console.log("\n── Parser settings ──────────────────────────\n");
{
  const entries = (raw: string | undefined) => [...parseForcedLlmAccounts(raw)].map(([user, ids]) => [user, [...ids]]);
  check("forced LLM accounts keep long ids exact", entries('{"1774781766102307688":["1774781766423415119","1774781766357161309"]}'), [["1774781766102307688", ["1774781766423415119", "1774781766357161309"]]]);
  check("empty or missing: none", [entries(""), entries(undefined)], [[], []]);
  check("mistakes are ignored", ['{"1":["2"', '{"1":[2]}', '["1"]', "null"].map(entries), [[], [], [], []]);
  check("disabled ids", [parseIdList(" a, b,"), parseIdList(undefined)], [["a", "b"], []]);
}

console.log(`\n${pass} passed, ${fail} failed\n`);
process.exit(fail > 0 ? 1 : 0);
