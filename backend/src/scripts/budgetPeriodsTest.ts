/**
 * TEST SCRIPT — budget periods, resets and spent-by-date, against the DEV database.
 *
 * Uses the real services with an injected "today", so months can pass within one
 * run. Creates its own temporary users and deletes them at the end (also on
 * failure), so it is safe to re-run. Refuses to run on a production database.
 *
 * Usage:
 *   npx tsx src/scripts/budgetPeriodsTest.ts
 */

import { env } from "../config/env.js";
import { pool } from "../db/pool.js";
import * as userRepo from "../repositories/userRepository.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import { listPreviousPeriods, startNewPeriod } from "../services/budgetPeriodService.js";
import {
  deleteCategory,
  listBudgetsWithCategories,
  updateBudgetMeta,
  upsertCategory,
} from "../services/budgetService.js";
import {
  createDraft,
  settleDrafts,
  updateSettledTransaction,
} from "../services/transactionService.js";
import type { ResetSchedule, TransactionType } from "../types/domain.js";
import { latestResetDate, nextResetDate, startOfDayIso, todayForUser } from "../utils/calendarDate.js";
import { HttpError } from "../utils/errors.js";
import { nextId } from "../utils/id.js";

const RUN_TAG = Date.now().toString(36);
const OWNER_EMAIL = `budgetperiods_owner_${RUN_TAG}@phase9.test`;
const OTHER_EMAIL = `budgetperiods_other_${RUN_TAG}@phase9.test`;

let pass = 0;
let fail = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a === e) {
    pass++;
    console.log(`  \u2713 ${label}`);
  } else {
    fail++;
    console.log(`  \u2717 ${label}\n      expected ${e}, got ${a}`);
  }
}

async function checkRejects(label: string, fn: () => Promise<unknown>, status: number): Promise<void> {
  try {
    await fn();
    check(label, "succeeded", `rejected with ${status}`);
  } catch (e) {
    check(label, e instanceof HttpError ? e.status : String(e), status);
  }
}

const onDay = (date: number): ResetSchedule => ({
  type: "every_month_on_date", date, is_last_day_of_month: false,
});
const LAST_DAY: ResetSchedule = { type: "every_month_on_date", date: null, is_last_day_of_month: true };

async function main(): Promise<void> {
  console.log("\n1. Reset dates");
  check("1a. next 1st after 1 Dec", nextResetDate(onDay(1), "2026-12-01"), "2027-01-01");
  check("1b. next 10th from 9 Mar", nextResetDate(onDay(10), "2026-03-09"), "2026-03-10");
  check("1c. latest 10th on 9 Jan is last year's", latestResetDate(onDay(10), "2026-01-09"), "2025-12-10");
  check("1d. last day, February", nextResetDate(LAST_DAY, "2026-01-31"), "2026-02-28");
  check("1e. last day, leap February", nextResetDate(LAST_DAY, "2028-01-31"), "2028-02-29");
  check("1f. 1 AM in India is already the next day", todayForUser(new Date("2026-03-04T19:30:00Z")), "2026-03-05");

  const user = (await userRepo.createUser(pool, OWNER_EMAIL)).id;
  const other = (await userRepo.createUser(pool, OTHER_EMAIL)).id;
  const account = (await accountRepo.insertAccount(pool, user, "Test Account", "10000", "cash")).id;

  const newBudget = async (name: string, schedule: ResetSchedule | null, funds: string) => {
    const b = await budgetRepo.insertBudget(pool, user, name, schedule ? "scheduled" : "manual", schedule);
    await allocationRepo.upsertAllocation(pool, account, b.id, funds);
    const food = await categoryRepo.insertCategory(pool, b.id, "Food", "1000");
    const rent = await categoryRepo.insertCategory(pool, b.id, "Rent", "2000");
    return { id: b.id, food: food.id, rent: rent.id };
  };
  const draft = async (amount: string, date: string, direction: "debit" | "credit" = "debit") =>
    (await createDraft(user, account, direction, amount, null, date)).id;
  const settle = async (
    amount: string, date: string, today: string,
    b: { id: bigint }, category: bigint | null, type: TransactionType = "expense",
    direction: "debit" | "credit" = type === "expense_refund" ? "credit" : "debit"
  ) => {
    const id = await draft(amount, date, direction);
    const periods = await settleDrafts(user, [id], type, b.id, category, today);
    return { id, periods };
  };
  const view = async (b: { id: bigint }, today: string) =>
    (await listBudgetsWithCategories(user, today)).find((x) => x.id === b.id.toString())!;
  const previous = async (b: { id: bigint }, today: string) => listPreviousPeriods(user, b.id, today);
  const range = (p: { startDate: string | null; endDate: string }) => `${p.startDate}..${p.endDate}`;
  const balance = async () => (await accountRepo.getAccountForUser(pool, user, account))!.total_balance;
  const edit = async (
    id: bigint, today: string,
    patch: Partial<{
      accountId: bigint; budgetId: bigint | null; categoryId: bigint | null; direction: "debit" | "credit";
      amount: string; transactionType: TransactionType; note: string | null;
    }>
  ) => {
    const t = (await txRepo.getTransactionForUser(pool, user, id))!;
    return updateSettledTransaction(user, id, {
      accountId: t.account_id, budgetId: t.budget_id, categoryId: t.category_id,
      direction: t.direction, amount: t.amount, transactionType: t.transaction_type!,
      note: t.note, version: t.version, ...patch,
    }, today);
  };

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n2. What counts as spent");
  const m = await newBudget("Monthly", onDay(1), "5000");
  await settle("500", "2026-01-10", "2026-01-15", m, m.food);
  await settle("100", "2026-01-12", "2026-01-15", m, m.food, "expense_refund");
  await settle("300", "2026-01-12", "2026-01-15", m, null, "transfer", "debit");
  await settle("200", "2026-01-12", "2026-01-15", m, null, "transfer", "credit");
  let v = await view(m, "2026-01-15");
  check("2a. expense − refund; transfers ignored", v.spent, "400.00");
  check("2b. category spent and remaining", [v.categories[0]!.spent, v.categories[0]!.remaining], ["400.00", "600.00"]);
  check("2c. funds follow every type (5000 −500 +100 −300 +200)", v.fundsAvailable, "4500.00");
  check("2d. period is 1 Jan to 1 Feb (exclusive)", [v.periodStart, v.periodEnd],
    [startOfDayIso("2026-01-01"), startOfDayIso("2026-02-01")]);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n3. Scheduled resets, including months the app was never opened");
  v = await view(m, "2026-04-05");
  check("3a. new month starts at zero", v.spent, "0.00");
  let prev = await previous(m, "2026-04-05");
  check("3b. every missed month exists, newest first", prev.map(range),
    ["2026-03-01..2026-03-31", "2026-02-01..2026-02-28", "2026-01-01..2026-01-31"]);
  check("3c. January keeps its totals", [prev[2]!.estimated, prev[2]!.spent, prev[2]!.fundsAvailable],
    ["3000.00", "400.00", "4500.00"]);
  check("3d. January keeps its categories", prev[2]!.categories.map((c) => [c.name, c.estimated, c.spent, c.remaining]),
    [["Food", "1000.00", "400.00", "600.00"], ["Rent", "2000.00", "0.00", "2000.00"]]);

  await Promise.all(Array.from({ length: 6 }, () => listBudgetsWithCategories(user, "2026-05-02")));
  check("3e. six loads at once create April only once", (await previous(m, "2026-05-02")).length, 4);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n4. One settle across several periods");
  const ids = [await draft("50", "2026-01-20"), await draft("60", "2026-05-01"), await draft("70", "2026-05-02")];
  const placed = await settleDrafts(user, ids, "expense", m.id, m.food, "2026-05-02");
  check("4a. reports 1 in January, 2 in May", placed.map((p) => [p.startDate, p.endDate, p.isActive, p.count]),
    [["2026-01-01", "2026-01-31", false, 1], ["2026-05-01", "2026-05-31", true, 2]]);
  check("4b. current period only has May's", (await view(m, "2026-05-02")).spent, "130.00");
  prev = await previous(m, "2026-05-02");
  check("4c. January now includes the late one", prev[3]!.spent, "450.00");
  check("4d. closing funds drop from January on, not for May's", prev.map((p) => p.fundsAvailable),
    ["4450.00", "4450.00", "4450.00", "4450.00"]);
  check("4e. funds available today include all three", (await view(m, "2026-05-02")).fundsAvailable, "4320.00");

  // A period closed days late must not include what happened after it ended.
  const late = await newBudget("Closed late", null, "1000");
  await settle("100", "2026-03-05", "2026-03-20", late, late.food);
  await settle("40", "2026-03-15", "2026-03-20", late, late.food);
  await startNewPeriod(user, late.id, "2026-03-10", "2026-03-20");
  prev = await previous(late, "2026-03-20");
  check("4f. backdated reset: spent before, funds before", [prev[0]!.spent, prev[0]!.fundsAvailable], ["100.00", "900.00"]);
  check("4g. backdated reset: later spending is in the new period", (await view(late, "2026-03-20")).spent, "40.00");

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n5. Older than the first period");
  const old = await settle("25", "2025-11-15", "2026-05-02", m, m.food);
  prev = await previous(m, "2026-05-02");
  check("5a. earlier months are added back to November", prev.slice(4).map(range),
    ["2025-12-01..2025-12-31", "2025-11-01..2025-11-30"]);
  check("5b. it counts in November, funds unknown", [prev[5]!.spent, prev[5]!.fundsAvailable], ["25.00", null]);
  check("5c. settle reports November", old.periods.map((p) => [p.startDate, p.count]), [["2025-11-01", 1]]);
  const life = await newBudget("Never reset", null, "500");
  await settle("10", "2024-02-01", "2026-05-02", life, life.food);
  await settle("20", "2026-05-01", "2026-05-02", life, life.food);
  v = await view(life, "2026-05-02");
  check("5d. a never-reset budget counts everything", [v.spent, v.periodStart, v.periodEnd], ["30.00", null, null]);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n6. Editing settled transactions");
  const e1 = await settle("80", "2026-02-10", "2026-05-02", m, m.food);
  const feb = async () => (await previous(m, "2026-05-02")).find((p) => p.startDate === "2026-02-01")!;
  const balBefore = await balance();
  await edit(e1.id, "2026-05-02", { amount: "90" });
  check("6a. amount change updates February", [(await feb()).spent, (await feb()).fundsAvailable], ["90.00", "4335.00"]);
  await edit(e1.id, "2026-05-02", { categoryId: m.rent });
  check("6b. category change moves it", (await feb()).categories.map((c) => c.spent), ["0.00", "90.00"]);
  await edit(e1.id, "2026-05-02", { budgetId: life.id, categoryId: life.food });
  check("6c. budget change leaves February", [(await feb()).spent, (await feb()).fundsAvailable], ["0.00", "4425.00"]);
  check("6d. and joins the other budget", (await view(life, "2026-05-02")).spent, "120.00");
  await edit(e1.id, "2026-05-02", { budgetId: m.id, categoryId: null, transactionType: "transfer" });
  check("6e. as a transfer: funds move, spent doesn't", [(await feb()).spent, (await feb()).fundsAvailable], ["0.00", "4335.00"]);
  await edit(e1.id, "2026-05-02", { amount: "80", categoryId: m.food, transactionType: "expense" });
  check("6f. back to the start: account balance is unchanged", await balance(), balBefore);
  check("6g. May was never affected", (await view(m, "2026-05-02")).spent, "130.00");

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n7. Estimates and deleted categories");
  const food = (await view(m, "2026-05-02")).categories[0]!;
  await upsertCategory(user, m.id, {
    id: BigInt(food.id), name: "Food", estimated: "1500", version: food.version, categoryType: "variable",
  }, "2026-06-03");
  check("7a. a new estimate applies from now on", (await view(m, "2026-06-03")).estimated, "3500.00");
  check("7b. May, which had just ended, keeps the old one", (await previous(m, "2026-06-03"))[0]!.estimated, "3000.00");

  const r1 = await settle("700", "2026-06-02", "2026-06-03", m, m.rent);
  await deleteCategory(user, m.id, m.rent, "2026-06-03");
  v = await view(m, "2026-06-03");
  check("7c. deleted category is hidden", v.categories.map((c) => c.name), ["Food"]);
  check("7d. its spending still counts", [v.spent, v.archivedCategories.map((c) => [c.name, c.spent])], ["700.00", [["Rent", "700.00"]]]);
  await checkRejects("7e. nothing new can go in it", () => settle("5", "2026-06-02", "2026-06-03", m, m.rent), 404);
  await edit(r1.id, "2026-06-03", { amount: "650" });
  check("7f. its own transactions can still be edited", (await view(m, "2026-06-03")).spent, "650.00");
  prev = await previous(m, "2026-07-01");
  check("7g. June shows it by name", prev[0]!.categories.map((c) => [c.name, c.estimated, c.spent]),
    [["Food", "1500.00", "0.00"], ["Rent", "0.00", "650.00"]]);

  // Left behind by older versions, which cleared the category on delete
  const orphan = await settle("30", "2026-07-01", "2026-07-01", m, m.food);
  await pool.query(`UPDATE transactions SET category_id = NULL WHERE id = $1`, [orphan.id]);
  check("7h. an expense without a category isn't counted", (await view(m, "2026-07-01")).spent, "0.00");
  const b7 = await balance();
  await edit(orphan.id, "2026-07-01", { categoryId: m.food });
  check("7i. fixing it doesn't deduct the account twice", await balance(), b7);
  check("7j. and it counts again", (await view(m, "2026-07-01")).spent, "30.00");

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n8. Renames and schedule changes");
  const meta = async (b: { id: bigint }, today: string, schedule: ResetSchedule | null, name = `Renamed ${b.id} Budget`) =>
    updateBudgetMeta(user, b.id, {
      name, resetType: schedule ? "scheduled" : "manual", resetSchedule: schedule,
      version: (await view(b, today)).version,
    }, today);
  const span = async (b: { id: bigint }, today: string) => {
    const x = await view(b, today);
    return [x.periodStart, x.periodEnd];
  };
  const count = (await previous(m, "2026-07-10")).length;
  await meta(m, "2026-07-10", onDay(1));
  check("8a. rename keeps the period", await span(m, "2026-07-10"), [startOfDayIso("2026-07-01"), startOfDayIso("2026-08-01")]);
  await meta(m, "2026-07-10", onDay(5));
  check("8b. new reset day: current period runs to the next one", await span(m, "2026-07-10"),
    [startOfDayIso("2026-07-01"), startOfDayIso("2026-08-05")]);
  await meta(m, "2026-07-10", null);
  check("8c. to manual: stays open", await span(m, "2026-07-10"), [startOfDayIso("2026-07-01"), null]);
  check("8d. finished periods untouched", (await previous(m, "2026-07-10")).length, count);

  // Production's Monthly Regular: manual from 1 Dec, switched to the 1st later
  const reg = await newBudget("Regular", null, "1000");
  await view(reg, "2025-12-10");
  await pool.query(`UPDATE budget_periods SET start_date = '2025-12-01' WHERE budget_id = $1`, [reg.id]);
  const outside = await settle("15", "2025-11-28", "2025-12-10", reg, reg.food);
  check("8e. manual: a date before its first period is outside", outside.periods.map((p) => [p.startDate, p.isActive, p.count]), [[null, null, 1]]);
  check("8f. and doesn't add to December", (await view(reg, "2025-12-10")).spent, "0.00");
  await settle("200", "2025-12-05", "2025-12-10", reg, reg.food);
  await meta(reg, "2025-12-26", onDay(1));
  check("8g. switched in December: 1–31 Dec", await span(reg, "2025-12-26"), [startOfDayIso("2025-12-01"), startOfDayIso("2026-01-01")]);
  await meta(reg, "2025-12-26", null);
  await meta(reg, "2026-01-05", onDay(1));
  check("8h. switched in January: December closes, January starts", await span(reg, "2026-01-05"),
    [startOfDayIso("2026-01-01"), startOfDayIso("2026-02-01")]);
  prev = await previous(reg, "2026-01-05");
  check("8i. December is complete", prev.map((p) => [range(p), p.spent]), [["2025-12-01..2025-12-31", "200.00"]]);

  await meta(life, "2026-05-10", onDay(1));
  check("8j. a since-the-beginning budget splits at this month", [await span(life, "2026-05-10"), (await view(life, "2026-05-10")).spent],
    [[startOfDayIso("2026-05-01"), startOfDayIso("2026-06-01")], "20.00"]);
  const empty = await newBudget("Empty", null, "0");
  await view(empty, "2026-05-10");
  await meta(empty, "2026-05-10", onDay(1));
  check("8k. with nothing earlier, no empty period is left behind", (await previous(empty, "2026-05-10")).length, 0);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n9. Manual resets");
  const man = await newBudget("Manual", null, "1000");
  await settle("10", "2026-03-05", "2026-03-20", man, man.food);
  await startNewPeriod(user, man.id, undefined, "2026-03-20");
  await startNewPeriod(user, man.id, undefined, "2026-03-20");
  await Promise.all([startNewPeriod(user, man.id, "2026-03-20", "2026-03-20"), startNewPeriod(user, man.id, "2026-03-20", "2026-03-20")]);
  check("9a. resetting again on the same date changes nothing", (await previous(man, "2026-03-20")).length, 1);
  await checkRejects("9b. a future date is rejected", () => startNewPeriod(user, man.id, "2026-03-21", "2026-03-20"), 400);
  await checkRejects("9c. a date before the current period is rejected", () => startNewPeriod(user, man.id, "2026-03-01", "2026-03-20"), 400);
  await checkRejects("9d. another user can't reset it", () => startNewPeriod(other, man.id, undefined, "2026-03-20"), 404);
  await checkRejects("9e. or see its periods", () => listPreviousPeriods(other, man.id, "2026-03-20"), 404);
  const sch = await newBudget("Early reset", onDay(1), "0");
  await view(sch, "2026-03-20");
  await startNewPeriod(user, sch.id, undefined, "2026-03-20");
  check("9f. scheduled: an early reset keeps the next date", await span(sch, "2026-03-20"),
    [startOfDayIso("2026-03-20"), startOfDayIso("2026-04-01")]);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n10. Everything or nothing, and other flows");
  const before = [await balance(), (await view(man, "2026-03-20")).fundsAvailable];
  const mixed = [await draft("10", "2026-03-20"), await draft("10", "2026-03-20", "credit")];
  await checkRejects("10a. a batch with one invalid item is rejected",
    () => settleDrafts(user, mixed, "expense", man.id, man.food, "2026-03-20"), 400);
  check("10b. and nothing changed", [await balance(), (await view(man, "2026-03-20")).fundsAvailable], before);
  await checkRejects("10c. a future transaction date is rejected", () => draft("1", "2999-01-01"), 400);

  // New ones can't be made any more, but old ones are still in the history
  await pool.query(
    `INSERT INTO transactions (id, user_id, account_id, budget_id, direction, amount, status, source,
       transaction_type, settled_at, transaction_date)
     VALUES ($1, $2, $3, $4, 'debit', 100, 'settled', 'manual', 'balance_adjustment', now(), $5::date)`,
    [nextId(), user, account, man.id, todayForUser()]);
  v = await view(man, todayForUser());
  check("10d. an old balance adjustment is not spent", v.spent, "0.00");

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n11. Editing a statement transaction: labels only");
  await txRepo.insertStatementDrafts(pool, user, account, [{
    direction: "debit", amount: "70.00", description: "x", descriptionReadable: null,
    transactionDate: "2026-03-20", statementSeq: 0, balanceAfter: null, fingerprint: `budgetperiods_${RUN_TAG}`,
  }]);
  const st = BigInt((await pool.query<{ id: string }>(
    `SELECT id::text FROM transactions WHERE user_id = $1 AND source = 'statement'`, [user]
  )).rows[0]!.id);
  await settleDrafts(user, [st], "expense", man.id, man.food, "2026-03-20");
  const secondAccount = (await accountRepo.insertAccount(pool, user, "Second Account", "0", "cash")).id;
  const balanceBefore = await balance();
  await checkRejects("11a. amount is refused", () => edit(st, "2026-03-20", { amount: "71.00" }), 400);
  await checkRejects("11b. account is refused", () => edit(st, "2026-03-20", { accountId: secondAccount }), 400);
  await checkRejects("11c. direction is refused",
    () => edit(st, "2026-03-20", { direction: "credit", transactionType: "expense_refund" }), 400);
  check("11d. and the balance is unchanged", await balance(), balanceBefore);
  const relabelled = await edit(st, "2026-03-20", {
    amount: "70", categoryId: null, transactionType: "transfer", budgetId: sch.id, note: "lunch",
  });
  check("11e. type, budget, category and note can change",
    [relabelled.transaction_type, relabelled.budget_id?.toString(), relabelled.category_id, relabelled.note, relabelled.amount],
    ["transfer", sch.id.toString(), null, "lunch", "70.00"]);
  const own = await settle("10", "2026-03-20", "2026-03-20", man, man.food);
  check("11f. a manual transaction's amount can still change",
    (await edit(own.id, "2026-03-20", { amount: "12.00" })).amount, "12.00");

  const gaps = await pool.query(
    `SELECT 1 FROM (
       SELECT start_date, budget_id, closed_at,
              LAG(end_date)  OVER w AS prev_end,
              LAG(id)        OVER w AS prev_id,
              LEAD(id)       OVER w AS next_id
       FROM budget_periods WHERE budget_id IN (SELECT id FROM budgets WHERE user_id = $1)
       WINDOW w AS (PARTITION BY budget_id ORDER BY start_date ASC NULLS FIRST)
     ) x
     WHERE (prev_id IS NOT NULL AND prev_end IS DISTINCT FROM start_date)
        OR ((closed_at IS NULL) <> (next_id IS NULL))`,
    [user]
  );
  check("12. no gaps or overlaps, and the active period is last, in every budget", gaps.rowCount, 0);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n12. The type must fit the direction, also when Unallocated");
  const moneyIn = await draft("40", "2026-03-20", "credit");
  const moneyOut = await draft("30", "2026-03-20");
  const start = parseFloat(await balance());
  const moved = async () => parseFloat(await balance()) - start;
  await checkRejects("12a. money in can't be an expense",
    () => settleDrafts(user, [moneyIn], "expense", null, null, "2026-03-20"), 400);
  await checkRejects("12b. money out can't be a refund",
    () => settleDrafts(user, [moneyOut], "expense_refund", null, null, "2026-03-20"), 400);
  await checkRejects("12c. nor can a mixed selection be an expense",
    () => settleDrafts(user, [moneyOut, moneyIn], "expense", null, null, "2026-03-20"), 400);
  check("12d. and the balance is unchanged", await moved(), 0);
  await settleDrafts(user, [moneyIn], "expense_refund", null, null, "2026-03-20");
  await settleDrafts(user, [moneyOut], "expense", null, null, "2026-03-20");
  check("12e. matching types settle", await moved(), 10);
  await checkRejects("12f. an edit can't break it either",
    () => edit(moneyIn, "2026-03-20", { transactionType: "expense" }), 400);
  await edit(moneyIn, "2026-03-20", { transactionType: "transfer" });
  check("12g. transfer fits both, and the balance is right", await moved(), 10);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n13. Refunds above the expenses");
  const back = await newBudget("Refunded", onDay(1), "5000");
  const shown = (b: { spent: string; categories: { spent: string; remaining: string }[] }) =>
    [b.spent, ...b.categories.map((c) => [c.spent, c.remaining])];
  await settle("5000", "2026-03-10", "2026-03-20", back, back.food);
  await settle("6000", "2026-03-11", "2026-03-20", back, back.food, "expense_refund");
  const refunded = await view(back, "2026-03-20");
  check("13a. spent is 0, nothing of the estimate is used", shown(refunded),
    ["0.00", ["0.00", "1000.00"], ["0.00", "2000.00"]]);
  check("13b. the money still reaches the funds", refunded.fundsAvailable, "6000.00");
  await settle("1500", "2026-03-12", "2026-03-20", back, back.rent);
  const partly = ["500.00", ["0.00", "1000.00"], ["1500.00", "500.00"]];
  check("13c. the budget total still subtracts every refund", shown(await view(back, "2026-03-20")), partly);
  check("13d. previous periods show the same", shown((await previous(back, "2026-04-02"))[0]!), partly);
}

async function cleanup(): Promise<void> {
  await pool.query(`DELETE FROM users WHERE email = ANY($1::text[])`, [[OWNER_EMAIL, OTHER_EMAIL]]);
}

if (new URL(env.databaseUrl).pathname.includes("prod")) {
  console.error("Refusing to run: DATABASE_URL points to production.");
  process.exit(1);
}

main()
  .catch((e) => {
    fail++;
    console.error("\nUNEXPECTED ERROR:", e);
  })
  .finally(async () => {
    await cleanup();
    await pool.end();
    console.log(`\n\u2500\u2500 ${pass} passed, ${fail} failed \u2500\u2500\n`);
    process.exit(fail > 0 ? 1 : 0);
  });
