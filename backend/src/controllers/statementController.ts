import type { Response } from "express";
import { randomUUID } from "crypto";
import { unlinkSync } from "fs";
import { z } from "zod";
import type { AuthedRequest } from "../middleware/authMiddleware.js";
import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as jobRepo from "../repositories/statementJobRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import type {
  LegacyFingerprintUpgrade,
  StatementDraftItem,
} from "../repositories/transactionRepository.js";
import { checkAccountBalance } from "../services/accountBalanceCheck.js";
import { assertTakesStatements } from "../services/accountTypeRules.js";
import {
  ACCOUNT_RECONCILIATION_DESC,
  BALANCE_ADJUSTMENT_DESC,
  FINGERPRINT_PREFIX,
  adjustmentFingerprint,
  saveStatementRows,
} from "../services/statementDedupService.js";
import { processStatement } from "../services/statementProcessingService.js";
import { resolvePdfAccess } from "../services/statementPdfAccessService.js";
import { assertEnabled, HttpError } from "../utils/errors.js";

const uploadBodySchema = z.object({
  accountId: z.string().min(1),
  // Multipart fields are always strings; accept 'true'/'false', default to null (auto-detect)
  isLatestStatement: z.enum(["true", "false"]).optional(),
  // Only sent when retrying a password-protected PDF
  pdfPassword: z.string().min(1).max(256).optional(),
  rememberPassword: z.enum(["true", "false"]).optional(),
});

export async function uploadStatement(
  req: AuthedRequest & { file?: Express.Multer.File },
  res: Response
): Promise<void> {
  if (!req.file) {
    throw new HttpError(400, "PDF file is required");
  }

  // Capture file path immediately — must be cleaned up in ALL error paths
  // before processStatement takes ownership of it.
  const filePath = req.file.path;

  try {
    const body = uploadBodySchema.parse(req.body);
    const accountId = BigInt(body.accountId);

    // Verify the account belongs to the user
    const account = await accountRepo.getAccountForUser(pool, req.userId, accountId);
    if (!account) throw new HttpError(404, "Account not found");
    assertEnabled(account);
    assertTakesStatements(account);

    const isLatestStatement =
      body.isLatestStatement === "true" ? true :
      body.isLatestStatement === "false" ? false :
      null;

    // Before creating a job: a PDF we can't open is rejected here, and the app
    // resends the file with the password.
    const { access, passwordSaved } = await resolvePdfAccess({
      filePath,
      userId: req.userId,
      accountId,
      password: body.pdfPassword,
      rememberPassword: body.rememberPassword !== "false",
    });

    const jobId = randomUUID();
    await createOnlyJob(jobId, req.userId, accountId);

    // Immediately move job to PROCESSING before kicking off async work
    await jobRepo.updateJobStatus(pool, jobId, "PROCESSING", "Extracting transactions...");

    // Hand off file ownership to processStatement — its finally block handles cleanup
    setImmediate(() => {
      void processStatement(jobId, req.userId, accountId, filePath, isLatestStatement, access);
    });

    res.status(202).json({
      job_id: jobId,
      status: "PROCESSING",
      ...(passwordSaved !== undefined && { password_saved: passwordSaved }),
    });
  } catch (err) {
    // processStatement never started — delete the multer file ourselves
    try { unlinkSync(filePath); } catch { /* non-fatal */ }
    throw err;
  }
}

/** One upload at a time: the app follows only one. */
async function createOnlyJob(jobId: string, userId: bigint, accountId: bigint): Promise<void> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    // So that two at the same moment can't both find none
    await client.query("SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE", [userId]);
    if (await jobRepo.hasUnfinishedJob(client, userId)) {
      throw new HttpError(
        409,
        "Another statement upload is not finished yet. Complete or cancel it first.",
        "UPLOAD_IN_PROGRESS"
      );
    }
    await jobRepo.createJob(client, jobId, userId, accountId);
    await client.query("COMMIT");
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
}

/**
 * The gap to the account's balance as it is now: a review can wait for two days,
 * and the balance may change meanwhile. Not for statements that weren't checked,
 * because they are not the latest one.
 */
async function currentAccountGap(job: jobRepo.StatementJobRow): Promise<{
  delta: number | null;
  dummyType: "CREDIT" | "DEBIT" | null;
  dbBalance: number | null;
  projected: number | null;
}> {
  const r = job.result as Record<string, unknown>;
  const closing = r["acct_closing_balance"] as number | null | undefined;
  if (closing == null || r["acct_projected_balance"] == null) {
    return { delta: null, dummyType: null, dbBalance: null, projected: null };
  }
  return checkAccountBalance(
    job.user_id, job.account_id, closing, r["pending_transactions"] as StatementDraftItem[]
  );
}

/** How the app finds an upload again after it was left or closed. */
export async function getLatest(req: AuthedRequest, res: Response): Promise<void> {
  const job = await jobRepo.getLatestJob(pool, req.userId);
  res.json({ upload: job && { job_id: job.id, status: job.status } });
}

export async function getStatus(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const jobId = z.string().min(1).parse(req.query.job_id);
  const job = await jobRepo.getJob(pool, jobId, req.userId);
  if (!job) throw new HttpError(404, "Job not found");

  if (job.expired) {
    res.json({ status: "REJECTED", expired: true });
    return;
  }

  if (job.status === "COMPLETED") {
    res.json({ status: "COMPLETED", result: job.result });
    return;
  }

  if (job.status === "FAILED") {
    res.json({
      status: "FAILED",
      error_message: job.error_message ?? "Processing failed",
    });
    return;
  }

  if (job.status === "AWAITING_CONFIRMATION") {
    const r = job.result as Record<string, unknown>;
    const gap = await currentAccountGap(job);
    res.json({
      status: "AWAITING_CONFIRMATION",
      confirmation_data: {
        account_id: String(job.account_id),
        uploaded_at: job.created_at,
        delta: r["delta"],
        allowed_delta: r["allowed_delta"],
        delta_status: r["delta_status"],
        dummy_type: r["dummy_type"],
        latest_date: r["latest_date"],
        total_extracted: r["total_extracted"],
        duplicates_skipped: r["duplicates_skipped"],
        pending_count: (r["pending_transactions"] as unknown[])?.length ?? 0,
        acct_delta: gap.delta,
        acct_dummy_type: gap.dummyType,
        acct_db_balance: gap.dbBalance,
        acct_projected_balance: gap.projected,
        acct_closing_balance: r["acct_closing_balance"] ?? null,
        verification_status: r["verification_status"] ?? "VERIFIED",
        verification_messages: r["verification_messages"] ?? [],
      },
    });
    return;
  }

  if (job.status === "REJECTED") {
    res.json({ status: "REJECTED" });
    return;
  }

  res.json({
    status: job.status,
    message: job.stage_message ?? job.status,
  });
}

const confirmBodySchema = z.object({
  job_id: z.string().min(1),
  create_dummy: z.boolean(),
  create_account_balance_dummy: z.boolean().optional().default(false),
});

export async function confirmStatement(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const body = confirmBodySchema.parse(req.body);
  const job = await jobRepo.getJob(pool, body.job_id, req.userId);
  if (!job) throw new HttpError(404, "Job not found");
  if (job.expired) {
    throw new HttpError(409, "This upload has expired. Please upload the statement again.");
  }
  if (job.status !== "AWAITING_CONFIRMATION") {
    throw new HttpError(409, `Job is not awaiting confirmation (status: ${job.status})`);
  }

  const r = job.result as Record<string, unknown>;
  const pendingTransactions = r["pending_transactions"] as StatementDraftItem[];
  const totalExtracted      = r["total_extracted"] as number;
  const duplicatesSkipped   = r["duplicates_skipped"] as number;
  const delta               = r["delta"] as number;
  const dummyType           = r["dummy_type"] as "CREDIT" | "DEBIT";
  const latestDate          = r["latest_date"] as string;
  const { delta: acctDelta, dummyType: acctDummyType } = await currentAccountGap(job);

  const legacyUpgrades = (r["legacy_upgrades"] ?? []) as LegacyFingerprintUpgrade[];

  // Prepared before balance-based fingerprints: its duplicates were not detected.
  if (pendingTransactions.some((t) => !t.fingerprint.startsWith(FINGERPRINT_PREFIX))) {
    throw new HttpError(409, "This import is out of date. Please discard it and upload the statement again.");
  }

  let totalInserted = 0;
  let extraSkipped = 0;
  let dummyInserted = 0;
  let acctDummyInserted = 0;

  // All or nothing: on failure the job goes back to awaiting confirmation.
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    if (!(await jobRepo.updateJobStatus(client, body.job_id, "SAVING", "Saving drafts..."))) {
      throw new HttpError(409, "This upload was already finished or cancelled");
    }

    // Re-check fingerprints in case a concurrent upload already inserted some
    const allFingerprints = pendingTransactions.map((i) => i.fingerprint);
    const existing = await txRepo.findExistingFingerprints(client, allFingerprints, req.userId);
    const toInsert = pendingTransactions.filter((i) => !existing.has(i.fingerprint));
    extraSkipped = pendingTransactions.length - toInsert.length;

    totalInserted = await saveStatementRows(
      client, req.userId, job.account_id, toInsert, legacyUpgrades
    );

    // ── Internal balance dummy ────────────────────────────────────────────────
    if (body.create_dummy && delta > 0 && latestDate) {
      const dummyDesc = BALANCE_ADJUSTMENT_DESC;
      const dummyFp = adjustmentFingerprint(
        job.account_id,
        latestDate,
        delta.toFixed(2),
        dummyDesc,
        dummyType
      );
      const dummyItem: StatementDraftItem = {
        direction: dummyType === "CREDIT" ? "credit" : "debit",
        amount: delta.toFixed(2),
        description: dummyDesc,
        descriptionReadable: "Balance adjustment",
        transactionDate: latestDate,
        // Use the highest seq among all pending transactions so this dummy sorts last
        statementSeq: pendingTransactions.reduce((max, t) => Math.max(max, t.statementSeq), totalExtracted - 1) + 1,
        balanceAfter: null,
        fingerprint: dummyFp,
      };
      const existingDummy = await txRepo.findExistingFingerprints(client, [dummyFp], req.userId);
      if (!existingDummy.has(dummyFp)) {
        await txRepo.insertStatementDrafts(client, req.userId, job.account_id, [dummyItem]);
        dummyInserted = 1;
      }
    }

    // ── Account balance reconciliation dummy ──────────────────────────────────
    if (body.create_account_balance_dummy && acctDelta && acctDelta > 0 && acctDummyType && latestDate) {
      const dummyDesc = ACCOUNT_RECONCILIATION_DESC;
      const dummyFp = adjustmentFingerprint(
        job.account_id,
        latestDate,
        acctDelta.toFixed(2),
        dummyDesc,
        acctDummyType
      );
      const dummyItem: StatementDraftItem = {
        direction: acctDummyType === "CREDIT" ? "credit" : "debit",
        amount: acctDelta.toFixed(2),
        description: dummyDesc,
        descriptionReadable: "Account balance reconciliation",
        transactionDate: latestDate,
        statementSeq: pendingTransactions.reduce((max, t) => Math.max(max, t.statementSeq), totalExtracted - 1) + 2,
        balanceAfter: null,
        fingerprint: dummyFp,
      };
      const existingDummy = await txRepo.findExistingFingerprints(client, [dummyFp], req.userId);
      if (!existingDummy.has(dummyFp)) {
        await txRepo.insertStatementDrafts(client, req.userId, job.account_id, [dummyItem]);
        acctDummyInserted = 1;
      }
    }

    const anyDummyInserted = dummyInserted > 0 || acctDummyInserted > 0;

    await jobRepo.completeJob(client, body.job_id, {
      total_extracted: totalExtracted,
      total_inserted: totalInserted + dummyInserted + acctDummyInserted,
      duplicates_skipped: duplicatesSkipped + extraSkipped,
      validation_status: anyDummyInserted ? "SUCCESS" : "REVIEW_REQUIRED",
      dummy_inserted: dummyInserted > 0,
      acct_dummy_inserted: acctDummyInserted > 0,
    });

    await client.query("COMMIT");
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }

  console.log(
    `[statement][job:${body.job_id}] ✅ Confirmed — inserted=${totalInserted}, ` +
      `dummyInserted=${dummyInserted}, acctDummyInserted=${acctDummyInserted}, extraSkipped=${extraSkipped}`
  );

  res.json({ status: "COMPLETED" });
}

const rejectBodySchema = z.object({
  job_id: z.string().min(1),
});

export async function rejectStatement(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const body = rejectBodySchema.parse(req.body);
  const job = await jobRepo.getJob(pool, body.job_id, req.userId);
  if (!job) throw new HttpError(404, "Job not found");
  // Also while it is being read: that stops at its next step
  if (!(await jobRepo.rejectJob(pool, body.job_id))) {
    throw new HttpError(409, "This upload was already finished or cancelled");
  }
  console.log(`[statement][job:${body.job_id}] 🚫 Rejected — all pending transactions discarded`);
  res.json({ status: "REJECTED" });
}
