/**
 * TEST SCRIPT — disabling and enabling budgets and accounts, cancelling
 * statement uploads and deleting manual drafts.
 *
 * Runs against the database in backend/.env with a temporary user that is
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/disableTest.ts
 */
import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as jobRepo from "../repositories/statementJobRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import * as userRepo from "../repositories/userRepository.js";
import { createAccount } from "../services/accountCreateService.js";
import { listAccountsWithAllocations, reallocateAllocation, updateAccount } from "../services/accountService.js";
import { createBudget } from "../services/budgetCreateService.js";
import { listPreviousPeriods } from "../services/budgetPeriodService.js";
import { listBudgetsWithCategories, updateBudgetMeta, upsertCategory } from "../services/budgetService.js";
import {
  disableAccount, disableBudget, enableAccount, enableBudget, getAccountBlockers,
  listDisabledAccounts, listDisabledBudgets, type BudgetMove,
} from "../services/disableService.js";
import { saveStatementRows } from "../services/statementDedupService.js";
import { createDraft, deleteManualDrafts, settleDrafts, updateSettledTransaction } from "../services/transactionService.js";
import { HttpError } from "../utils/errors.js";

const EMAIL = `disable_${Date.now().toString(36)}@phase9.test`;
let failed = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  const good = JSON.stringify(actual) === JSON.stringify(expected);
  if (!good) failed++;
  console.log(`  ${good ? "\u2713" : "\u2717"} ${label}`);
  if (!good) console.log(`      expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}

const refused = (run: () => Promise<unknown>) =>
  run().then(() => "ok", (e) => (e instanceof HttpError ? e.message : String(e)));

async function main(): Promise<void> {
  const db = (await pool.query("SELECT current_database() AS name")).rows[0].name as string;
  if (db.includes("prod")) throw new Error(`Refusing to run on ${db}`);

  const user = (await userRepo.createUser(pool, EMAIL)).id;
  const budget = async (name: string) => BigInt((await createBudget(user, name, "manual", null)).id);
  const account = async (name: string, type: "bank" | "cash" = "bank") =>
    BigInt((await createAccount(user, name, type)).id);
  const hdfc = await account("HDFC");
  const axis = await account("Axis");
  const cash = await account("Cash Wallet", "cash");
  const travel = await budget("Travel");
  const monthly = await budget("Monthly");

  const setBalance = (id: bigint, amount: string) =>
    pool.query(`UPDATE accounts SET total_balance = $2 WHERE id = $1`, [id, amount]);
  const put = (a: bigint, b: bigint, amount: string) => allocationRepo.upsertAllocation(pool, a, b, amount);
  const version = async (id: bigint) => (await accountRepo.getAccountForUser(pool, user, id))!.version;
  /** [balance, Travel, Monthly], as stored. */
  const held = async (id: bigint) => [
    Number((await accountRepo.getAccountForUser(pool, user, id))!.total_balance),
    await allocationRepo.getAllocationAmount(pool, id, travel),
    await allocationRepo.getAllocationAmount(pool, id, monthly),
  ];
  const move = (accountId: bigint, amount: string, budgetId: bigint | null = null): BudgetMove => ({ accountId, amount, budgetId });
  const categoryOf = async (id: bigint) =>
    BigInt((await listBudgetsWithCategories(user)).find((b) => b.id === id.toString())!.categories[0]!.id);

  console.log("\nA budget's money stays in its account");
  await setBalance(hdfc, "11000"); await put(hdfc, travel, "3000");
  await setBalance(axis, "2000"); await put(axis, travel, "-500"); await put(axis, monthly, "2500");
  const disableTravel = (...moves: BudgetMove[]) => disableBudget(user, travel, moves);
  const changed = "The amounts have changed. Check them and try again.";
  check("every account has to be covered", await refused(() => disableTravel(move(hdfc, "3000"))), changed);
  check("with the amount the user saw", await refused(() => disableTravel(move(hdfc, "2999"), move(axis, "-500", monthly))), changed);
  check("unallocated can't give what it doesn't have", await refused(() => disableTravel(move(hdfc, "3000"), move(axis, "-500"))), "Unallocated doesn't have enough in Axis Account");
  check("nothing moved so far", [await held(hdfc), await held(axis)], [[11000, 3000, 0], [2000, -500, 2500]]);
  const before = await version(axis);

  // Something already settled in it, to look at later
  await setBalance(cash, "100");
  const spent = await createDraft(user, cash, "debit", "40", null);
  await settleDrafts(user, [spent.id], "expense", travel, await categoryOf(travel));
  const stored = async () => (await pool.query(`SELECT * FROM transactions WHERE id = $1`, [spent.id])).rows[0];
  const original = await stored();

  await disableTravel(move(hdfc, "3000"), move(axis, "-500", monthly), move(cash, "-40"));
  check("positive to unallocated, negative from another budget", [await held(hdfc), await held(axis), await held(cash)], [[11000, 0, 0], [2000, 0, 2000], [60, 0, 0]]);
  check("an older screen can't overwrite it", (await version(axis)) > before, true);
  check("its transactions weren't touched", await stored(), original);

  console.log("\nA disabled budget");
  check("is listed apart, with its categories", [
    (await listBudgetsWithCategories(user)).map((b) => b.name),
    (await listDisabledBudgets(user)).map((b) => [b.name, b.categories.map((c) => c.name)]),
  ], [["Monthly Budget"], [["Travel Budget", ["General"]]]]);
  check("isn't in any account", (await listAccountsWithAllocations(user)).map((a) => a.allocations.map((x) => x.budgetName)), [["Monthly Budget"], ["Monthly Budget"], ["Monthly Budget"]]);
  const off = "Travel Budget is disabled. Enable it first.";
  const edit = (patch: object = {}) => updateSettledTransaction(user, spent.id, {
    accountId: cash, budgetId: travel, categoryId: original.category_id, direction: "debit", amount: "40.00",
    transactionType: "expense", note: "x", version: original.version, ...patch,
  });
  check("its transactions can't be edited", await refused(() => edit()), off);
  check("or moved out of it", await refused(async () => edit({ budgetId: monthly, categoryId: await categoryOf(monthly) })), off);
  const draft = await createDraft(user, cash, "debit", "5", null);
  check("nothing can be settled into it", await refused(() => settleDrafts(user, [draft.id], "transfer", travel, null)), off);
  check("no funds can be moved to it", await refused(async () => reallocateAllocation(user, hdfc, {
    targetBudgetId: travel, targetNewAmount: "10", unallocatedDeductAmount: "10", sources: [], version: await version(hdfc),
  })), off);
  check("its categories stay", await refused(() => upsertCategory(user, travel, { name: "a", estimated: "0", categoryType: "variable" })), off);
  const taken = "Travel Budget is disabled. Enable it to use it again.";
  check("its name stays taken", await refused(() => budget("travel")), taken);
  check("also when renaming", await refused(async () => updateBudgetMeta(user, monthly, {
    name: "travel", resetType: "manual", resetSchedule: null,
    version: (await listBudgetsWithCategories(user))[0]!.version,
  })), taken);
  check("the last one in use stays", await refused(() => disableBudget(user, monthly, [move(axis, "2000")])), "You need at least one budget");

  await enableBudget(user, travel);
  check("comes back empty", (await listBudgetsWithCategories(user)).map((b) => [b.name, Number(b.fundsAvailable), Number(b.spent)]), [["Travel Budget", 0, 40], ["Monthly Budget", 2000, 0]]);
  check("and its transactions can be edited", await refused(() => edit()), "ok");
  check("which changes nothing else", await held(cash), [60, 0, 0]);

  console.log("\nNegative with nothing to cover it");
  await setBalance(axis, "-500"); await put(axis, monthly, "0"); await put(axis, travel, "-500");
  await disableBudget(user, travel, [move(axis, "-500")]);
  check("unallocated takes it while the balance is negative", await held(axis), [-500, 0, 0]);
  await enableBudget(user, travel);

  console.log("\nA monthly budget");
  const rent = BigInt((await createBudget(user, "Rent", "scheduled", { type: "every_month_on_date", date: 1, is_last_day_of_month: false })).id);
  await pool.query(`UPDATE budget_periods SET start_date = '2026-01-01', end_date = '2026-02-01' WHERE budget_id = $1`, [rent]);
  await disableBudget(user, rent, [], "2026-01-15");
  await listPreviousPeriods(user, rent, "2026-04-10");
  const periods = async () => (await pool.query(`SELECT start_date::text AS s FROM budget_periods WHERE budget_id = $1 ORDER BY start_date`, [rent])).rows.map((r) => r.s);
  check("doesn't start new periods while disabled", await periods(), ["2026-01-01"]);
  await enableBudget(user, rent, "2026-04-10");
  check("catches up once enabled", await periods(), ["2026-01-01", "2026-02-01", "2026-03-01", "2026-04-01"]);
  check("with nothing spent", (await listPreviousPeriods(user, rent, "2026-04-10")).map((p) => [p.spent, Number(p.fundsAvailable)]), [["0.00", 0], ["0.00", 0], ["0.00", 0]]);

  console.log("\nAn account");
  const disableIt = async (id: bigint, v?: number) => disableAccount(user, id, v ?? (await version(id)));
  check("negative: not before it is corrected", await refused(() => disableIt(axis)), "Axis Account balance is negative. Correct it first.");
  check("drafts first", [await refused(() => disableIt(cash)), (await getAccountBlockers(user, cash)).draftCount], ["Cash Wallet has drafts. Settle or delete them first.", 1]);
  await setBalance(axis, "5000"); await put(axis, travel, "3000"); await put(axis, monthly, "-500");
  await jobRepo.createJob(pool, `${EMAIL}-1`, user, axis);
  await jobRepo.createJob(pool, `${EMAIL}-2`, user, axis);
  await jobRepo.setAwaitingConfirmation(pool, `${EMAIL}-2`, {});
  check("unfinished uploads first", await refused(() => disableIt(axis)), "Axis Account has a statement in progress. Finish or cancel it first.");
  check("which are listed", (await getAccountBlockers(user, axis)).uploads.map((u) => u.needsReview).sort(), [false, true]);
  check("each can be cancelled", [await jobRepo.rejectJob(pool, `${EMAIL}-1`), await jobRepo.rejectJob(pool, `${EMAIL}-2`), (await getAccountBlockers(user, axis)).uploads.length], [true, true, 0]);
  check("and then stays cancelled", [
    await jobRepo.updateJobStatus(pool, `${EMAIL}-1`, "SAVING", ""), await jobRepo.completeJob(pool, `${EMAIL}-1`, {}),
    await jobRepo.failJob(pool, `${EMAIL}-1`, ""), await jobRepo.rejectJob(pool, `${EMAIL}-1`),
    (await jobRepo.getJob(pool, `${EMAIL}-1`, user))!.status,
  ], [false, false, false, false, "REJECTED"]);
  check("not with older amounts", await refused(async () => disableIt(axis, (await version(axis)) - 1)), "This account has changed. Check the amounts and try again.");

  const old = await txRepo.insertDraft(pool, user, axis, "debit", "10", null, "2026-06-01");
  await settleDrafts(user, [old.id], "expense", null, null);
  await disableIt(axis);
  check("keeps its balance, all unallocated", await held(axis), [4990, 0, 0]);
  check("is listed apart", [(await listAccountsWithAllocations(user)).map((a) => a.name), (await listDisabledAccounts(user)).map((a) => [a.name, a.totalBalance])], [["HDFC Account", "Cash Wallet"], [["Axis Account", "4990.00"]]]);
  const closed = "Axis Account is disabled. Enable it first.";
  check("its transactions can't be edited", await refused(() => updateSettledTransaction(user, old.id, {
    accountId: axis, budgetId: null, categoryId: null, direction: "debit", amount: "10", transactionType: "expense", note: null, version: 2,
  })), closed);
  check("others can't be moved to it", await refused(async () => edit({ accountId: axis, version: (await stored()).version })), "Bank accounts are updated from statements. Upload a statement instead.");
  check("no drafts can be added", await refused(() => createDraft(user, axis, "debit", "1", null)), closed);
  check("also not from a statement", await refused(async () => {
    const client = await pool.connect();
    try { await saveStatementRows(client, user, axis, [], []); } finally { client.release(); }
  }), closed);
  check("no funds can be moved", await refused(async () => reallocateAllocation(user, axis, {
    targetBudgetId: travel, targetNewAmount: "10", unallocatedDeductAmount: "10", sources: [], version: await version(axis),
  })), closed);
  check("it can't be renamed", await refused(async () => updateAccount(user, axis, { name: "x", version: await version(axis) })), closed);
  check("its name stays taken", await refused(() => account("axis")), "Axis Account is disabled. Enable it to use it again.");
  await enableAccount(user, axis);
  check("comes back with its balance", (await listAccountsWithAllocations(user)).filter((a) => a.name === "Axis Account").map((a) => [a.totalBalance, a.allocations.map((x) => Number(x.amount))]), [["4990.00", [0, 0, 0]]]);

  console.log("\nManual drafts");
  const second = await createDraft(user, cash, "debit", "6", null);
  const fromBank = await txRepo.insertDraft(pool, user, axis, "debit", "7", null, "2026-06-01");
  await pool.query(`UPDATE transactions SET source = 'statement' WHERE id = $1`, [fromBank.id]);
  const left = async () => (await txRepo.getDraftSummary(pool, user)).count;
  check("not together with statement ones", [await refused(() => deleteManualDrafts(user, [draft.id, fromBank.id])), await left()], ["Statement drafts can only be deleted by upload", 3]);
  check("not settled ones", [await refused(() => deleteManualDrafts(user, [draft.id, spent.id])), await left()], ["Some of these drafts are already settled or deleted", 3]);
  const stranger = (await userRepo.createUser(pool, `x${EMAIL}`)).id;
  check("not someone else's", [await refused(() => deleteManualDrafts(stranger, [draft.id])), await left()], ["Some of these drafts are already settled or deleted", 3]);
  await pool.query(`DELETE FROM users WHERE id = $1`, [stranger]);
  await deleteManualDrafts(user, [draft.id, second.id]);
  check("several at once", await left(), 1);
  await pool.query(`DELETE FROM transactions WHERE id = $1`, [fromBank.id]);

  console.log("\nAt the same moment");
  await setBalance(cash, "1000"); await put(cash, travel, "0");
  let hidden = 0;
  for (let i = 0; i < 6; i++) {
    const d = await createDraft(user, cash, "debit", "1", null);
    const amount = (await allocationRepo.getAllocationAmount(pool, cash, travel)).toFixed(2);
    await Promise.allSettled([
      disableBudget(user, travel, Number(amount) === 0 ? [] : [move(cash, amount)]),
      settleDrafts(user, [d.id], "transfer", travel, null),
      reallocateAllocation(user, cash, { targetBudgetId: travel, targetNewAmount: "5", unallocatedDeductAmount: "5", sources: [], version: await version(cash) }),
    ]);
    const disabled = (await listDisabledBudgets(user)).some((b) => b.name === "Travel Budget");
    if (disabled && (await allocationRepo.getAllocationAmount(pool, cash, travel)) !== 0) hidden++;
    await enableBudget(user, travel);
    await put(cash, travel, "0");
    await pool.query(`DELETE FROM transactions WHERE id = $1`, [d.id]);
  }
  check("a disabled budget never holds money", hidden, 0);
  const accountsNow = (await listAccountsWithAllocations(user)).map((a) => BigInt(a.id));
  const results = await Promise.all(accountsNow.map((id) => refused(() => disableIt(id))));
  check("one account always stays", [results.filter((r) => r === "ok").length, results.filter((r) => r === "You need at least one account").length], [2, 1]);
}

main()
  .catch((e) => {
    failed++;
    console.error(e);
  })
  .finally(async () => {
    await pool.query(`DELETE FROM users WHERE email = $1`, [EMAIL]);
    await pool.end();
    console.log(failed ? `\n${failed} FAILED\n` : "\nAll passed\n");
    process.exit(failed ? 1 : 0);
  });
