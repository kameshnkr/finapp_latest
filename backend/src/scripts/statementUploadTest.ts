/**
 * TEST SCRIPT — finding a statement upload again, one at a time, and when an
 * upload counts as cancelled: a review after 48 hours, a stuck one after 60
 * minutes.
 *
 * Runs against the database in backend/.env with a temporary user that is
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/statementUploadTest.ts
 */
import { mkdtempSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { Response } from "express";
import { PDFDocument } from "pdf-lib";
import * as controller from "../controllers/statementController.js";
import { pool } from "../db/pool.js";
import type { AuthedRequest } from "../middleware/authMiddleware.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as jobRepo from "../repositories/statementJobRepository.js";
import * as userRepo from "../repositories/userRepository.js";
import { createAccount } from "../services/accountCreateService.js";
import { disableAccount, getAccountBlockers } from "../services/disableService.js";
import { HttpError } from "../utils/errors.js";

const EMAIL = `upload_${Date.now().toString(36)}@phase9.test`;
let failed = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  const good = JSON.stringify(actual) === JSON.stringify(expected);
  if (!good) failed++;
  console.log(`  ${good ? "\u2713" : "\u2717"} ${label}`);
  if (!good) console.log(`      expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}

async function main(): Promise<void> {
  const db = (await pool.query("SELECT current_database() AS name")).rows[0].name as string;
  if (db.includes("prod")) throw new Error(`Refusing to run on ${db}`);

  const userId = (await userRepo.createUser(pool, EMAIL)).id;
  const axis = BigInt((await createAccount(userId, "Axis", "bank")).id);
  await createAccount(userId, "HDFC", "bank");

  /** What the app gets: the body, or the message when refused. */
  const call = async (
    handler: (req: AuthedRequest, res: Response) => Promise<void>,
    req: Record<string, unknown> = {}
  ): Promise<any> => {
    let sent: unknown;
    const res = { json: (b: unknown) => { sent = b; }, status: () => res } as unknown as Response;
    try {
      await handler({ userId, query: {}, body: {}, ...req } as unknown as AuthedRequest, res);
      return sent;
    } catch (e) {
      return e instanceof HttpError ? e.message : String(e);
    }
  };
  const latest = async () => (await call(controller.getLatest)).upload;
  const status = (id: string) => call(controller.getStatus, { query: { job_id: id } });
  const age = (id: string, minutes: number) =>
    pool.query(
      `UPDATE statement_jobs SET created_at = now() - $2 * interval '1 minute',
         updated_at = now() - $2 * interval '1 minute' WHERE id = $1`,
      [id, minutes]
    );
  const stored = async (id: string) =>
    (await pool.query(`SELECT status FROM statement_jobs WHERE id = $1`, [id])).rows[0].status as string;
  const waiting = (id: string) =>
    jobRepo.setAwaitingConfirmation(pool, id, {
      pending_transactions: [], total_extracted: 0, duplicates_skipped: 0, delta: 0, latest_date: "2026-12-31",
    });
  const confirm = (id: string) => call(controller.confirmStatement, { body: { job_id: id, create_dummy: false } });
  const a = `${EMAIL}-a`, b = `${EMAIL}-b`, c = `${EMAIL}-c`;

  console.log("\nFinding it again");
  check("none yet", await latest(), null);
  await jobRepo.createJob(pool, a, userId, axis);
  check("running", await latest(), { job_id: a, status: "UPLOADING" });
  await waiting(a);
  check("waiting for review", await latest(), { job_id: a, status: "AWAITING_CONFIRMATION" });
  check("confirmed", await confirm(a), { status: "COMPLETED" });
  check("finished", await latest(), { job_id: a, status: "COMPLETED" });
  await age(a, 61);
  check("not an old one", await latest(), null);
  check("whose result is still there", (await status(a)).status, "COMPLETED");

  console.log("\nA review counts as cancelled after 48 hours");
  await jobRepo.createJob(pool, b, userId, axis);
  await waiting(b);
  await age(b, 48 * 60 - 1);
  check("not just before", [(await latest())?.job_id, (await getAccountBlockers(userId, axis)).uploads.length], [b, 1]);
  await age(b, 48 * 60 + 1);
  check("not found any more", await latest(), null);
  check("its status says so", await status(b), { status: "REJECTED", expired: true });
  check("can't be confirmed", await confirm(b), "This upload has expired. Please upload the statement again.");
  check("processing stops", await jobRepo.updateJobStatus(pool, b, "VALIDATING", "x"), false);
  check("and can't complete", await jobRepo.completeJob(pool, b, {}), false);
  check("the stored status is unchanged", await stored(b), "AWAITING_CONFIRMATION");
  check("doesn't block disabling the account", (await getAccountBlockers(userId, axis)).uploads, []);

  console.log("\nOne that is stuck counts as cancelled after 60 minutes");
  const stuck = `${EMAIL}-stuck`;
  await jobRepo.createJob(pool, stuck, userId, axis);
  await age(stuck, 59);
  check("not at 59 minutes", (await latest())?.job_id, stuck);
  await age(stuck, 61);
  check("not found any more", [await latest(), await jobRepo.hasUnfinishedJob(pool, userId)], [null, false]);

  console.log("\nReviewing it a day later");
  const old = `${EMAIL}-old`, newer = `${EMAIL}-newer`;
  const pending = (n: number, amount: string) => ({
    direction: "credit" as const, amount, description: `row ${n}`, descriptionReadable: null,
    transactionDate: "2026-12-31", statementSeq: n, balanceAfter: null, fingerprint: `v2:${EMAIL}-${n}`,
  });
  await jobRepo.createJob(pool, old, userId, axis);
  await jobRepo.setAwaitingConfirmation(pool, old, {
    pending_transactions: [pending(0, "100.00")], total_extracted: 1, duplicates_skipped: 0, delta: 0, latest_date: "2026-12-31",
    acct_delta: 900, acct_dummy_type: "CREDIT", acct_db_balance: 0, acct_projected_balance: 100, acct_closing_balance: 1000,
  });
  await age(old, 24 * 60);
  await jobRepo.createJob(pool, newer, userId, axis);
  await jobRepo.completeJob(pool, newer, {});
  check("found before one that has ended since", (await latest())?.job_id, old);
  const gap = async () => {
    const d = (await status(old)).confirmation_data;
    return [d.acct_delta, d.acct_dummy_type, d.acct_projected_balance];
  };
  const shown = (await status(old)).confirmation_data;
  check("its account and when it was uploaded",
    [shown.account_id, Math.round((Date.now() - new Date(shown.uploaded_at).getTime()) / 3_600_000)], [axis.toString(), 24]);
  check("gap", await gap(), [900, "CREDIT", 100]);
  const setBalance = (v: number) => pool.query("UPDATE accounts SET total_balance = $2 WHERE id = $1", [axis, v]);
  await setBalance(900);
  check("none once the balance matches", await gap(), [null, null, 1000]);
  await setBalance(1200);
  check("follows the balance", await gap(), [300, "DEBIT", 1300]);
  check("confirmed", await call(controller.confirmStatement, { body: { job_id: old, create_dummy: false, create_account_balance_dummy: true } }), { status: "COMPLETED" });
  check("and completed", await stored(old), "COMPLETED");
  check("reconciled with the current gap",
    (await pool.query(`SELECT direction, amount::text FROM transactions WHERE account_id = $1 ORDER BY statement_seq`, [axis])).rows,
    [{ direction: "credit", amount: "100.00" }, { direction: "debit", amount: "300.00" }]);
  await pool.query(`DELETE FROM transactions WHERE account_id = $1`, [axis]);
  await setBalance(0);

  console.log("\nOne at a time");
  const dir = mkdtempSync(join(tmpdir(), "upload-test-"));
  const pdf = await PDFDocument.create();
  pdf.addPage();
  const bytes = await pdf.save();
  let files = 0;
  const upload = () => {
    const path = join(dir, `${++files}.pdf`);
    writeFileSync(path, bytes);
    return call(controller.uploadStatement as never, { file: { path }, body: { accountId: axis.toString() } });
  };
  const refusal = "Another statement upload is not finished yet. Complete or cancel it first.";
  await jobRepo.createJob(pool, c, userId, axis);
  check("refused while one is running", await upload(), refusal);
  check("cancelled", await call(controller.rejectStatement, { body: { job_id: c } }), { status: "REJECTED" });
  check("a cancelled one isn't found", await latest(), null);
  // Without any text, so it fails or finishes without adding anything
  const both = await Promise.all([upload(), upload()]);
  check("two at the same moment: one wins", both.filter((r) => r === refusal).length, 1);
  const won = both.find((r) => r !== refusal).job_id as string;
  for (let i = 0; i < 60 && ["UPLOADING", "PROCESSING", "VALIDATING", "SAVING"].includes(await stored(won)); i++) {
    await new Promise((r) => setTimeout(r, 1000));
  }
  console.log(`  (the empty statement ended as ${await stored(won)})`);
  check("and is the one found", (await latest())?.job_id, won);
  await jobRepo.rejectJob(pool, won);
  await pool.query(`DELETE FROM transactions WHERE account_id = $1`, [axis]);
  const version = (await accountRepo.getAccountForUser(pool, userId, axis))!.version;
  check("then the account can be disabled", await disableAccount(userId, axis, version).then(() => "ok", String), "ok");
}

main()
  .catch((e) => { failed++; console.error(e); })
  .finally(async () => {
    await pool.query("DELETE FROM users WHERE email = $1", [EMAIL]).catch((e) => { failed++; console.error("cleanup", e); });
    await pool.end();
    console.log(failed ? `\n${failed} failed` : "\nAll passed");
    process.exit(failed ? 1 : 0);
  });
