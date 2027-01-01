/**
 * TEST SCRIPT — account types: bank accounts take statements, cash accounts
 * take manual entries.
 *
 * Runs against the database in backend/.env with a temporary user that is
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/accountTypeTest.ts
 */
import type { Response } from "express";
import { uploadStatement } from "../controllers/statementController.js";
import { pool } from "../db/pool.js";
import * as txRepo from "../repositories/transactionRepository.js";
import * as userRepo from "../repositories/userRepository.js";
import { createAccount } from "../services/accountCreateService.js";
import { listAccountsWithAllocations, updateAccount } from "../services/accountService.js";
import { ensureDefaultDataForUser } from "../services/bootstrapService.js";
import { createDraft, settleDrafts, updateSettledTransaction } from "../services/transactionService.js";
import type { AccountType } from "../types/domain.js";
import { HttpError } from "../utils/errors.js";

const EMAIL = `accounttype_${Date.now().toString(36)}@phase9.test`;
let failed = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  const good = JSON.stringify(actual) === JSON.stringify(expected);
  if (!good) failed++;
  console.log(`  ${good ? "\u2713" : "\u2717"} ${label}`);
  if (!good) console.log(`      expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}

/** "ok", or the message it was refused with. */
async function outcome(fn: () => Promise<unknown>): Promise<string> {
  try {
    await fn();
    return "ok";
  } catch (e) {
    if (e instanceof HttpError && e.status === 400) return e.message;
    throw e;
  }
}
const USE_STATEMENT = "Bank accounts are updated from statements. Upload a statement instead.";
const USE_MANUAL = "Cash accounts don't have statements. Add the transaction manually.";

async function main(): Promise<void> {
  const db = (await pool.query("SELECT current_database() AS name")).rows[0].name as string;
  if (db.includes("prod")) throw new Error(`Refusing to run on ${db}`);

  const user = (await userRepo.createUser(pool, EMAIL)).id;
  const accounts = () => listAccountsWithAllocations(user);
  const find = async (id: string) => (await accounts()).find((a) => a.id === id)!;
  const setType = async (id: string, accountType?: AccountType) => {
    const a = await find(id);
    return updateAccount(user, BigInt(id), { name: a.name, accountType, version: a.version });
  };

  console.log("\nTypes");
  await ensureDefaultDataForUser(user);
  check("two bank accounts and one cash to start with", (await accounts()).map((a) => a.accountType), ["bank", "bank", "cash"]);
  const bank = (await createAccount(user, "Bank")).id;
  check("so is a new one", (await find(bank)).accountType, "bank");
  const cash = (await createAccount(user, "Wallet", "cash")).id;
  check("unless created as cash", (await find(cash)).accountType, "cash");

  console.log("\nManual entries");
  const draft = (id: string) => createDraft(user, BigInt(id), "debit", "10", null);
  check("refused for bank", await outcome(() => draft(bank)), USE_STATEMENT);
  check("accepted for cash", await outcome(() => draft(cash)), "ok");

  console.log("\nStatements");
  const upload = (id: string) =>
    uploadStatement(
      { userId: user, body: { accountId: id }, file: { path: "/tmp/no-such-statement.pdf" } } as never,
      {} as Response
    );
  check("refused for cash", await outcome(() => upload(cash)), USE_MANUAL);
  const bankUpload = await outcome(() => upload(bank)).catch((e: Error) => e.message);
  check("bank gets as far as opening the file", bankUpload.includes("no-such-statement"), true);

  console.log("\nLast statement date");
  const lastDate = async (id: string) => (await find(id)).lastStatementDate;
  const addRow = (id: string, date: string) =>
    txRepo.insertStatementDrafts(pool, user, BigInt(id), [{
      direction: "debit", amount: "1", description: "x", descriptionReadable: null, transactionDate: date,
      statementSeq: 0, balanceAfter: null, fingerprint: `${EMAIL}_${id}_${date}`,
    }]);
  const dated = (await createAccount(user, "Dated")).id;
  check("none without a statement, manual entries don't count", [await lastDate(dated), await lastDate(cash)], [null, null]);
  await addRow(dated, "2026-03-25");
  await addRow(dated, "2026-02-10");
  check("the latest one, also after an older upload", await lastDate(dated), "2026-03-25");
  await addRow(dated, "2099-01-01");
  check("not one in the future", await lastDate(dated), "2026-03-25");
  const rows = await pool.query<{ id: string }>("SELECT id::text FROM transactions WHERE account_id = $1", [dated]);
  await settleDrafts(user, rows.rows.map((r) => BigInt(r.id)), "expense", null, null);
  check("the same once settled", await lastDate(dated), "2026-03-25");
  check("other accounts keep theirs", await lastDate(bank), null);

  console.log("\nChanging the type");
  await setType(bank, "cash");
  const pending = await draft(bank);
  const toEdit = await draft(bank);
  const other = await draft(cash);
  await setType(bank);
  check("an app that sends no type keeps it", (await find(bank)).accountType, "cash");
  await setType(bank, "bank");
  check("and back to bank", [(await find(bank)).accountType, await outcome(() => draft(bank))], ["bank", USE_STATEMENT]);
  check("a manual draft from before still settles",
    await outcome(() => settleDrafts(user, [pending.id, toEdit.id, other.id], "expense", null, null)), "ok");

  const edit = async (id: bigint, accountId: string, amount: string) => {
    const t = (await txRepo.getTransactionForUser(pool, user, id))!;
    return outcome(() =>
      updateSettledTransaction(user, id, {
        accountId: BigInt(accountId), budgetId: null, categoryId: null, direction: "debit",
        amount, transactionType: "expense", note: null, version: t.version,
      }));
  };
  const balances = async () => [Number((await find(bank)).totalBalance), Number((await find(cash)).totalBalance)];
  check("and can be edited", [await edit(toEdit.id, bank, "15"), await balances()], ["ok", [-25, -10]]);
  check("a cash one can't be moved into bank", [await edit(other.id, bank, "10"), await balances()], [USE_STATEMENT, [-25, -10]]);
  check("a bank one can be moved to cash", [await edit(toEdit.id, cash, "15"), await balances()], ["ok", [-10, -25]]);
}

main()
  .catch((e) => {
    failed++;
    console.error(e);
  })
  .finally(async () => {
    await pool.query("DELETE FROM users WHERE email = $1", [EMAIL]);
    await pool.end();
    console.log(failed ? `\n${failed} failed` : "\nAll passed");
    process.exit(failed ? 1 : 0);
  });
