import fs from "fs";
import { unlinkSync } from "fs";
import { PDFDocument } from "pdf-lib";
import { PDFParse } from "pdf-parse";
import type { Pool, PoolClient } from "pg";
import { pool } from "../db/pool.js";
import { env } from "../config/env.js";
import * as jobRepo from "../repositories/statementJobRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import type { StatementDraftItem } from "../repositories/transactionRepository.js";
import type { Direction, JobStatus } from "../types/domain.js";
import { callLlm, ACTIVE_PROVIDER } from "./llmService.js";
import type { PdfAccess } from "./statementPdfAccessService.js";
import { assignFingerprints, saveStatementRows, splitNewAndExisting } from "./statementDedupService.js";
import {
  issueScore,
  pagesToRetry,
  parseMoney,
  verifyStatement,
  type ExtractedTransaction,
  type PageExtraction,
} from "./statementVerification.js";
import { parseAxisBankPage, isAxisBankPage } from "./parsers/axisBankParser.js";

// ── Per-page extraction prompt ────────────────────────────────────────────────

function buildPagePrompt(
  pageNum: number,
  totalPages: number,
  pageText: string,
  isRetry: boolean
): string {
  return `You are a bank statement parser. Extract all transactions from page ${pageNum} of ${totalPages} of a bank statement.
${isRetry ? "\nA previous reading of this page did not add up: a row was missing, repeated, or had a wrong amount, type or balance. Read every row again carefully.\n" : ""}
The text below was extracted from a PDF page. Column headers may be absent on this page — they sometimes only appear on the first page. Infer the structure (date, narration, reference, amount, debit/credit, balance) from the data patterns.
A row's narration often wraps onto the next line, AFTER the numeric columns of the row. That continuation belongs to the narration of the row above it.

Return ONLY a single-line valid JSON object. No markdown, no code blocks, no explanation, no newlines anywhere in the output.

Exact format:
{"ob":<string or null>,"cb":<string or null>,"tot":[debit_total,credit_total,debit_count,credit_count],"t":[["date","ref","amount","type","balance","narration","readable"]]}

Field definitions:
- ob: opening / brought-forward balance if printed on this page (including in a summary table), else null
- cb: closing / carried-forward balance if printed on this page (including in a summary table), else null
- tot: totals and counts printed for the WHOLE statement, each a string or null. Never use page subtotals and never calculate them.
- t: array of transactions — each is an inner array with exactly 7 elements in this fixed order:
  [0] date      — YYYY-MM-DD. If the row has two dates, use the transaction date (normally the first), never the value date
  [1] ref       — cheque / reference number column copied exactly, "" if there is none
  [2] amount    — the transaction amount as printed, e.g. "2,333.26"
  [3] type      — exactly "CREDIT" or "DEBIT"
  [4] balance   — the running balance printed on that row, including any Dr/Cr or minus sign, "" if not printed
  [5] narration — the narration text only, WITHOUT the ref, value date, amount or balance
  [6] readable  — clean, user-friendly payee/merchant name (see rules below)

Rules:
- CRITICAL: output must be a single line. Do NOT include any newline characters (\\n) anywhere.
- CRITICAL: every inner transaction array must have exactly 7 elements. Never omit an element; use "" for unknown values.
- CRITICAL: never calculate or guess a number. If it is not printed, use "" or null.
- type must be exactly "CREDIT" or "DEBIT" — no other values
- readable: strip UPI transaction IDs, reference numbers, bank routing codes and numeric noise; keep only the meaningful payee name or transaction purpose the user can recognise.
  Examples:
    "upi/p2m/646765141499/meridian restaurant/upi/hdfc bank ltd" → "Meridian Restaurant"
    "NEFT/00394857283/RAMESH KUMAR SHARMA" → "Ramesh Kumar Sharma"
    "ATM WITHDRAWAL 00123 SECTOR 14 GURGAON" → "ATM Withdrawal - Sector 14 Gurgaon"
    "ACH CREDIT SALARY ACME CORP LTD" → "Salary - Acme Corp"
- Preserve transaction order exactly as they appear top-to-bottom on this page
- Include ALL transactions, even ones that look identical; do not skip or merge any
- Opening/closing balance lines are not transactions
- If no transactions exist on this page use an empty array for t

Page text:
---
${pageText}
---`;
}

// ── Normalization helpers ─────────────────────────────────────────────────────

function normalizeDescription(raw: string): string {
  return raw.toLowerCase().replace(/\s+/g, " ").trim();
}

function isValidDate(raw: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(raw)) return false;
  const d = new Date(`${raw}T00:00:00Z`);
  return !isNaN(d.getTime()) && d.toISOString().startsWith(raw);
}

function stripJsonFences(text: string): string {
  const fenced = text.match(/```(?:json)?\s*([\s\S]*?)```/);
  if (fenced) return fenced[1].trim();
  return text.trim();
}

/** null = the row is unusable; "skip" = a zero-value line, not a transaction. */
function parseLlmRow(row: unknown): ExtractedTransaction | "skip" | null {
  if (!Array.isArray(row) || row.length !== 7) return null;
  const text = (i: number) => String(row[i] ?? "").trim();

  const date = text(0);
  const amount = parseMoney(row[2]);
  const type = text(3).toUpperCase();
  if (amount === 0) return "skip";
  if (!isValidDate(date) || amount === null || (type !== "CREDIT" && type !== "DEBIT")) return null;

  // The reference is worth keeping for the user, but not for identifying the row.
  const ref = text(1);
  const narration = text(5);
  return {
    date,
    description: ref && !narration.includes(ref) ? `${narration} ${ref}` : narration,
    description_human_readable: text(6) || undefined,
    amount: Math.abs(amount),
    type,
    balance: parseMoney(row[4]),
  };
}

/** Parse the compact array-of-arrays JSON string returned by the LLM. */
function parseLlmRawOutput(raw: string, pageNum: number, jobId: string): PageExtraction {
  console.log(
    `[statement][job:${jobId}] Page ${pageNum} [${ACTIVE_PROVIDER}] raw (${raw.length} chars):\n` +
      raw.slice(0, 2000) +
      (raw.length > 2000 ? `\n...(truncated)` : "")
  );
  try {
    const parsed = JSON.parse(stripJsonFences(raw)) as {
      ob?: unknown;
      cb?: unknown;
      tot?: unknown;
      t?: unknown;
    };
    if (!Array.isArray(parsed.t)) throw new Error("missing transactions array");

    const rows = parsed.t.map(parseLlmRow);
    const transactions = rows.filter((r): r is ExtractedTransaction => r !== null && r !== "skip");
    const tot = Array.isArray(parsed.tot) ? parsed.tot.map(parseMoney) : [];
    const result: PageExtraction = {
      opening_balance: parseMoney(parsed.ob),
      closing_balance: parseMoney(parsed.cb),
      transactions,
      totals: {
        debitTotal: tot[0] ?? null,
        creditTotal: tot[1] ?? null,
        debitCount: tot[2] ?? null,
        creditCount: tot[3] ?? null,
      },
      invalidRows: rows.filter((r) => r === null).length,
    };
    console.log(
      `[statement][job:${jobId}] Page ${pageNum} [llm]: opening=${result.opening_balance}, closing=${result.closing_balance}, txns=${transactions.length}, invalid=${result.invalidRows}`
    );
    return result;
  } catch {
    console.warn(`[statement][job:${jobId}] Page ${pageNum} returned unusable output. Raw: ${raw.slice(0, 200)}`);
    return { opening_balance: null, closing_balance: null, transactions: [], unreadable: true };
  }
}

// ── PDF helpers ───────────────────────────────────────────────────────────────

function assertFileSizeAllowed(filePath: string): void {
  const fileSizeKb = fs.statSync(filePath).size / 1024;
  if (fileSizeKb > env.maxStatementFileSizeKb) {
    throw new Error(
      `File size ${fileSizeKb.toFixed(1)} KB exceeds the maximum allowed ${env.maxStatementFileSizeKb} KB.`
    );
  }
}

function assertPageCountAllowed(totalPages: number): void {
  if (totalPages > env.maxStatementPages) {
    throw new Error(
      `File has ${totalPages} pages. Maximum allowed pages per statement is ${env.maxStatementPages}. ` +
        `This is a temporary limitation; please upload statements with smaller date ranges.`
    );
  }
}

/**
 * Validate file size, load the PDF, enforce page limit, and return per-page Buffers.
 */
async function splitPdfIntoPages(filePath: string): Promise<Buffer[]> {
  assertFileSizeAllowed(filePath);

  const originalBytes = fs.readFileSync(filePath);
  const srcDoc = await PDFDocument.load(originalBytes);
  const totalPages = srcDoc.getPageCount();

  assertPageCountAllowed(totalPages);

  const pageBuffers: Buffer[] = [];
  for (let i = 0; i < totalPages; i++) {
    const pageDoc = await PDFDocument.create();
    const [copied] = await pageDoc.copyPages(srcDoc, [i]);
    pageDoc.addPage(copied);
    const bytes = await pageDoc.save();
    pageBuffers.push(Buffer.from(bytes));
  }

  return pageBuffers;
}

/**
 * Extract plain text from a single-page PDF buffer using pdf-parse v2.
 */
async function extractPageText(pageBuffer: Buffer): Promise<string> {
  const parser = new PDFParse({ data: pageBuffer });
  const result = await parser.getText();
  return result.text.trim();
}

/**
 * Per-page text for encrypted PDFs. pdf-lib cannot decrypt, so instead of
 * splitting the file we let pdf-parse open it and return text page by page.
 */
async function extractEncryptedPageTexts(filePath: string, password?: string): Promise<string[]> {
  assertFileSizeAllowed(filePath);

  const parser = new PDFParse({ data: new Uint8Array(fs.readFileSync(filePath)), password });
  try {
    assertPageCountAllowed((await parser.getInfo()).total);
    const result = await parser.getText();
    return result.pages.map((page) => page.text.trim());
  } finally {
    await parser.destroy();
  }
}

// ── Per-page LLM call ─────────────────────────────────────────────────────────

async function callLlmPage(
  pageText: string,
  pageNum: number,
  totalPages: number,
  jobId: string,
  isRetry = false
): Promise<PageExtraction> {
  const prompt = buildPagePrompt(pageNum, totalPages, pageText, isRetry);
  const label = `job:${jobId}/page:${pageNum}${isRetry ? "/retry" : ""}`;
  return parseLlmRawOutput(await callLlm(prompt, label), pageNum, jobId);
}

class UploadCancelled extends Error {}

// ── Main async pipeline ───────────────────────────────────────────────────────

export async function processStatement(
  jobId: string,
  userId: bigint,
  accountId: bigint,
  filePath: string,
  isLatestStatement: boolean | null,
  pdfAccess: PdfAccess = { encrypted: false }
): Promise<void> {
  /** Stops here once the user has cancelled it, or it has expired. */
  const progress = async (status: JobStatus, message: string, db: Pool | PoolClient = pool) => {
    if (!(await jobRepo.updateJobStatus(db, jobId, status, message))) throw new UploadCancelled();
  };

  try {
    await progress("PROCESSING", "Extracting transactions...");

    // ── Steps 1–2: Validate, then extract text from each page ────────────────
    let pageTexts: string[];
    if (pdfAccess.encrypted) {
      pageTexts = await extractEncryptedPageTexts(filePath, pdfAccess.password);
    } else {
      const pageBuffers = await splitPdfIntoPages(filePath);
      console.log(`[statement][job:${jobId}] PDF split into ${pageBuffers.length} page(s)`);
      pageTexts = await Promise.all(pageBuffers.map(extractPageText));
    }
    const totalPages = pageTexts.length;
    console.log(
      `[statement][job:${jobId}] Text extracted. Char counts per page: [${pageTexts.map((t) => t.length).join(", ")}]`
    );

    // Warn about suspiciously empty pages (likely image-based)
    pageTexts.forEach((text, i) => {
      if (text.length < 50) {
        console.warn(
          `[statement][job:${jobId}] Page ${i + 1} has very little text (${text.length} chars) — may be image-based.`
        );
      }
    });

    // ── Step 3: Custom parser first, LLM fallback for unresolved pages ───────
    const pageResults: PageExtraction[] = new Array(totalPages);
    const llmNeeded: number[] = [];  // 1-indexed page numbers that need LLM

    // Detect bank format on the full concatenated text (first page usually has the header)
    const isAxisBank = isAxisBankPage(pageTexts[0] ?? "");
    console.log(`[statement][job:${jobId}] Bank detection: ${isAxisBank ? "Axis Bank → custom parser" : "unknown → LLM only"}`);

    // 3a: Try custom parser for each page (only if bank detected)
    for (let i = 0; i < totalPages; i++) {
      const pageNum = i + 1;
      if (!isAxisBank) {
        llmNeeded.push(pageNum);
        continue;
      }
      try {
        const result = parseAxisBankPage(pageTexts[i]);
        const hasDatePatterns = /\d{2}-\d{2}-\d{4}/.test(pageTexts[i]);
        if (result.transactions.length > 0 || !hasDatePatterns) {
          console.log(
            `[statement][job:${jobId}] Page ${pageNum} [custom]: opening=${result.opening_balance}, closing=${result.closing_balance}, txns=${result.transactions.length}`
          );
          pageResults[i] = result;
        } else {
          console.warn(`[statement][job:${jobId}] Page ${pageNum} [custom]: 0 txns but date patterns found — falling back to LLM`);
          llmNeeded.push(pageNum);
        }
      } catch (err) {
        console.warn(`[statement][job:${jobId}] Page ${pageNum} [custom]: error — falling back to LLM: ${err}`);
        llmNeeded.push(pageNum);
      }
    }

    // 3b: LLM for remaining pages (batched, max 3 parallel)
    if (llmNeeded.length > 0) {
      console.log(`[statement][job:${jobId}] LLM needed for pages: [${llmNeeded.join(", ")}]`);
      const BATCH_SIZE = 3;

      for (let batchStart = 0; batchStart < llmNeeded.length; batchStart += BATCH_SIZE) {
        const batch = llmNeeded.slice(batchStart, batchStart + BATCH_SIZE);
        const batchLast = batch[batch.length - 1];

        await progress(
          "PROCESSING",
          batch.length === 1
            ? `Extracting transactions... (page ${batch[0]} of ${totalPages})`
            : `Extracting transactions... (pages ${batch[0]}–${batchLast} of ${totalPages})`
        );

        const results = await Promise.all(
          batch.map((pageNum) => callLlmPage(pageTexts[pageNum - 1], pageNum, totalPages, jobId))
        );
        results.forEach((result, k) => {
          pageResults[batch[k] - 1] = result;
        });
      }
    } else {
      console.log(`[statement][job:${jobId}] All pages parsed by custom parser — LLM not needed`);
      await progress("PROCESSING", `Extracting transactions... (page ${totalPages} of ${totalPages})`);
    }

    // ── Step 4: Check against the printed balances; re-read bad pages once ────
    let verification = verifyStatement(pageResults);
    const retryPages = pagesToRetry(verification, totalPages);
    if (retryPages.length > 0) {
      console.warn(
        `[statement][job:${jobId}] Checks failed, re-reading pages [${retryPages.join(", ")}]:\n  ` +
          verification.issues.map((i) => i.message).join("\n  ")
      );
      await progress("PROCESSING", "Double-checking the balances...");

      const retried = [...pageResults];
      const RETRY_BATCH = 3;
      for (let i = 0; i < retryPages.length; i += RETRY_BATCH) {
        await Promise.all(
          retryPages.slice(i, i + RETRY_BATCH).map(async (pageNum) => {
            retried[pageNum - 1] = await callLlmPage(
              pageTexts[pageNum - 1], pageNum, totalPages, jobId, true
            );
          })
        );
      }
      const second = verifyStatement(retried);
      if (issueScore(second) < issueScore(verification)) verification = second;
    }
    const { openingBalance, closingBalance } = verification;
    console.log(
      `[statement][job:${jobId}] Verification: ${verification.status}, opening=${openingBalance}, closing=${closingBalance}` +
        verification.issues.map((i) => `\n  - ${i.message}`).join("")
    );

    if (verification.rows.length === 0 && verification.status !== "VERIFIED") {
      throw new Error(
        "No transactions could be read from this statement. If it is a scanned image, please download the original PDF from your bank."
      );
    }

    const totalExtractedRaw = verification.rows.length;

    // ── Step 7: VALIDATING ────────────────────────────────────────────────────
    await progress("VALIDATING", "Validating data...");

    const normalized = verification.rows
      .map((t) => ({
        date: t.date,
        description: normalizeDescription(t.description),
        descriptionReadable: (t.description_human_readable ?? "").trim() || null,
        amount: t.amount.toFixed(2),
        type: t.type,
        balanceAfter: t.balance === null ? null : t.balance.toFixed(2),
        pageNum: t.pageNum,
      }))
      // Sort by date ASC only — stable sort preserves statement order within a date
      .sort((a, b) => a.date.localeCompare(b.date))
      // Assign global statement_seq after sorting
      .map((t, idx) => ({ ...t, seq: idx }));

    // ── TEST ONLY: drop 2 transactions to force AWAITING_CONFIRMATION ────────
    // TODO: remove before prod
    // normalized.splice(0, 2);
    // ─────────────────────────────────────────────────────────────────────────

    const totalExtracted = normalized.length;

    // ── Step 7b: Balance validation + delta classification ───────────────────
    //
    // allowed_delta = (total_extracted / 3) * 10
    //   delta > allowed_delta  → ERROR  (likely missing transactions)
    //   0 < delta ≤ allowed_delta → WARNING (minor rounding / partial page)
    //   delta == 0             → OK     (perfect match or no balance info)
    //
    // On ERROR or WARNING we pause in AWAITING_CONFIRMATION so the user can
    // decide whether to insert a balancing dummy transaction or discard.

    let delta = 0;
    let deltaStatus: "OK" | "WARNING" | "ERROR" = "OK";
    let allowedDelta = 0;
    let dummyType: "CREDIT" | "DEBIT" | null = null;
    // latest date among all extracted transactions (used for dummy transaction date)
    const latestDate = normalized.reduce(
      (max, t) => (t.date > max ? t.date : max),
      normalized[0]?.date ?? ""
    );

    if (openingBalance !== null && closingBalance !== null) {
      const totalCredits = normalized
        .filter((t) => t.type === "CREDIT")
        .reduce((sum, t) => sum + parseFloat(t.amount), 0);
      const totalDebits = normalized
        .filter((t) => t.type === "DEBIT")
        .reduce((sum, t) => sum + parseFloat(t.amount), 0);

      const expectedClosing = openingBalance + totalCredits - totalDebits;
      const diff = expectedClosing - closingBalance; // positive → expected > actual → add DEBIT to reconcile

      console.log(
        `[statement][job:${jobId}] Balance check:\n` +
          `  opening_balance  : ${openingBalance.toFixed(2)}\n` +
          `  total_credits    : +${totalCredits.toFixed(2)} (${normalized.filter((t) => t.type === "CREDIT").length} txns)\n` +
          `  total_debits     : -${totalDebits.toFixed(2)} (${normalized.filter((t) => t.type === "DEBIT").length} txns)\n` +
          `  expected_closing : ${expectedClosing.toFixed(2)}\n` +
          `  actual_closing   : ${closingBalance.toFixed(2)}\n` +
          `  difference       : ${diff.toFixed(2)}\n` +
          `  result           : ${Math.abs(diff) <= 1 ? "✅ PASS" : "❌ MISMATCH"}`
      );

      if (Math.abs(diff) > 1) {
        delta = parseFloat(Math.abs(diff).toFixed(2));
        allowedDelta = parseFloat(((totalExtracted / 3) * 10).toFixed(2));
        deltaStatus = delta > allowedDelta ? "ERROR" : "WARNING";
        // If expected > actual: we overcounted credits / undercounted debits → insert DEBIT to reconcile
        dummyType = diff > 0 ? "DEBIT" : "CREDIT";

        const topByAmount = [...normalized]
          .sort((a, b) => parseFloat(b.amount) - parseFloat(a.amount))
          .slice(0, 10);
        console.warn(
          `[statement][job:${jobId}] ⚠️  Balance mismatch — delta=${delta}, allowedDelta=${allowedDelta}, status=${deltaStatus}, dummyType=${dummyType}\n` +
            `  Top 10 transactions by amount:\n` +
            topByAmount
              .map(
                (t) =>
                  `  [pg${t.pageNum}][${t.date}] ${t.type.padEnd(6)} ${parseFloat(t.amount).toFixed(2).padStart(12)}  ${t.description.slice(0, 60)}`
              )
              .join("\n")
        );
      }
    } else {
      console.warn(
        `[statement][job:${jobId}] ⚠️  Balance validation skipped — ` +
          `opening=${openingBalance}, closing=${closingBalance} (not found across all pages)`
      );
      // Cannot compute delta; proceed directly to save without confirmation prompt
    }

    // ── Step 8: Build items and deduplicate ───────────────────────────────────
    const items: StatementDraftItem[] = assignFingerprints(
      accountId,
      normalized.map((t) => ({
        direction: (t.type === "CREDIT" ? "credit" : "debit") as Direction,
        amount: t.amount,
        description: t.description,
        descriptionReadable: t.descriptionReadable,
        transactionDate: t.date,
        statementSeq: t.seq,
        balanceAfter: t.balanceAfter,
      }))
    );

    const { newItems, skippedItems, legacyUpgrades } = await splitNewAndExisting(
      pool, userId, accountId, items
    );
    const duplicatesSkipped = skippedItems.length;

    // ── Step 8c: Account balance reconciliation check ─────────────────────────
    //
    // Projected balance after settling everything this statement covers:
    //   projected = account.total_balance
    //             + net(existing statement drafts, source='statement' only)
    //             + net(new items from this upload)
    //
    // We exclude manual drafts to avoid double-counting transactions that appear
    // in both a manual draft and the current statement import.
    //
    // Gate conditions (all must be true):
    //   1. closingBalance was found in the statement
    //   2. isLatestStatement !== false  (user didn't explicitly say "not latest")
    //   3. isLatestStatement === true   (user flagged it)
    //      OR  latestDate >= yesterday  (auto-detect: statement likely current)

    const todayUtc     = new Date().toISOString().slice(0, 10);
    const yesterdayUtc = new Date(Date.now() - 86_400_000).toISOString().slice(0, 10);
    const autoDetect   = latestDate >= yesterdayUtc;
    const runAcctCheck =
      closingBalance !== null &&
      isLatestStatement !== false &&
      (isLatestStatement === true || autoDetect);

    let acctDelta: number | null           = null;
    let acctDummyType: "CREDIT" | "DEBIT" | null = null;
    let acctDbBalance: number | null       = null;
    let acctProjectedBalance: number | null = null;

    if (runAcctCheck) {
      const accRow = await pool.query<{ total_balance: string }>(
        `SELECT total_balance::text FROM accounts WHERE id = $1 AND user_id = $2`,
        [accountId, userId]
      );
      const dbBalance = parseFloat(accRow.rows[0]?.total_balance ?? "0");

      const existingNet = await txRepo.getNetStatementDrafts(pool, userId, accountId);

      const newItemsNet = newItems.reduce((sum, item) => {
        const amt = parseFloat(item.amount);
        return sum + (item.direction === "credit" ? amt : -amt);
      }, 0);

      const projected = dbBalance + existingNet.net + newItemsNet;
      // positive diff → statement CB > projected → need CREDIT to bring projected up
      const diff = closingBalance! - projected;

      acctDbBalance        = dbBalance;
      acctProjectedBalance = parseFloat(projected.toFixed(2));

      console.log(
        `[statement][job:${jobId}] Account balance check:\n` +
          `  db_balance        : ${dbBalance.toFixed(2)}\n` +
          `  existing_stmt_net : ${existingNet.net.toFixed(2)} (credits=${existingNet.netCredits.toFixed(2)}, debits=${existingNet.netDebits.toFixed(2)})\n` +
          `  new_items_net     : ${newItemsNet.toFixed(2)}\n` +
          `  projected_balance : ${projected.toFixed(2)}\n` +
          `  statement_closing : ${closingBalance!.toFixed(2)}\n` +
          `  difference        : ${diff.toFixed(2)}\n` +
          `  result            : ${Math.abs(diff) <= 1 ? "✅ PASS" : "⚠️  MISMATCH"}`
      );

      if (Math.abs(diff) > 1) {
        acctDelta     = parseFloat(Math.abs(diff).toFixed(2));
        acctDummyType = diff > 0 ? "CREDIT" : "DEBIT";
        console.warn(
          `[statement][job:${jobId}] ⚠️  Account balance mismatch — acctDelta=${acctDelta}, dummyType=${acctDummyType}`
        );
      }
    } else {
      console.log(
        `[statement][job:${jobId}] Account balance check skipped — ` +
          `closingBalance=${closingBalance}, isLatestStatement=${isLatestStatement}, ` +
          `autoDetect=${autoDetect} (latestDate=${latestDate}, today=${todayUtc})`
      );
    }

    // ── Step 8b: If any check requires confirmation, pause here ───────────────
    // Nothing to check against only matters if there is something to import.
    const needsReview =
      verification.status === "FAILED" ||
      (verification.status === "UNVERIFIED" && newItems.length > 0);
    // The app already explains an overall gap in its own section.
    const reviewMessages = verification.issues
      .filter((i) => !(i.kind === "OVERALL" && delta > 0))
      .map((i) => i.message);

    if (needsReview || deltaStatus !== "OK" || acctDelta !== null) {
      const waiting = await jobRepo.setAwaitingConfirmation(pool, jobId, {
        pending_transactions: newItems,
        legacy_upgrades: legacyUpgrades,
        verification_status: verification.status,
        verification_messages: reviewMessages,
        total_extracted: totalExtracted,
        duplicates_skipped: duplicatesSkipped,
        delta,
        allowed_delta: allowedDelta,
        delta_status: deltaStatus,
        dummy_type: dummyType,
        latest_date: latestDate,
        acct_delta: acctDelta,
        acct_dummy_type: acctDummyType,
        acct_db_balance: acctDbBalance,
        acct_projected_balance: acctProjectedBalance,
        acct_closing_balance: closingBalance,
      });
      if (!waiting) throw new UploadCancelled();
      console.log(
        `[statement][job:${jobId}] ⏸  AWAITING_CONFIRMATION — ` +
          `delta=${delta} (allowed=${allowedDelta}), status=${deltaStatus}, ` +
          `acctDelta=${acctDelta}, pendingToInsert=${newItems.length}`
      );
      return;
    }

    // ── Step 9: SAVING — insert drafts, then COMPLETED ────────────────────────
    // Sample log — one inserted and one skipped for quick visual verification
    const sampleInserted = newItems[0];
    const sampleSkipped = skippedItems[0];
    if (sampleInserted) {
      console.log(
        `[statement][job:${jobId}] 🟢 Sample inserted:  ${sampleInserted.transactionDate} | ${sampleInserted.direction.toUpperCase()} ${sampleInserted.amount} | "${sampleInserted.descriptionReadable ?? sampleInserted.description}"`
      );
    }
    if (sampleSkipped) {
      console.log(
        `[statement][job:${jobId}] 🟡 Sample skipped:   ${sampleSkipped.transactionDate} | ${sampleSkipped.direction.toUpperCase()} ${sampleSkipped.amount} | "${sampleSkipped.descriptionReadable ?? sampleSkipped.description}"`
      );
    }

    const client = await pool.connect();
    let totalInserted: number;
    try {
      await client.query("BEGIN");
      // Together with the drafts: it is either cancelled, or they are all saved
      await progress("SAVING", "Saving drafts...", client);
      totalInserted = await saveStatementRows(client, userId, accountId, newItems, legacyUpgrades);
      await jobRepo.completeJob(client, jobId, {
        total_extracted: totalExtracted,
        total_inserted: totalInserted,
        duplicates_skipped: duplicatesSkipped,
        validation_status: "SUCCESS",
      });
      await client.query("COMMIT");
    } catch (err) {
      await client.query("ROLLBACK");
      throw err;
    } finally {
      client.release();
    }

    console.log(
      `[statement][job:${jobId}] ✅ Done — extracted=${totalExtracted} (raw=${totalExtractedRaw}), inserted=${totalInserted}, skipped=${duplicatesSkipped}, upgraded=${legacyUpgrades.length}`
    );
  } catch (err) {
    if (err instanceof UploadCancelled) {
      console.log(`[statement][job:${jobId}] 🚫 Cancelled or expired`);
      return;
    }
    const message = err instanceof Error ? err.message : "Unknown processing error";
    console.error(`[statement][job:${jobId}] ❌ Failed: ${message}`);
    await jobRepo.failJob(pool, jobId, message);
  } finally {
    try {
      unlinkSync(filePath);
    } catch {
      // Non-fatal
    }
  }
}
