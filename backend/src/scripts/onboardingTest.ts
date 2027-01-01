/**
 * TEST SCRIPT — what a new user starts with, and how accounts are named.
 *
 * Runs against the database in backend/.env with a temporary user that is
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/onboardingTest.ts
 */
import { pool } from "../db/pool.js";
import * as userRepo from "../repositories/userRepository.js";
import { createAccount } from "../services/accountCreateService.js";
import { createBudget } from "../services/budgetCreateService.js";
import { listAccountsWithAllocations, updateAccount } from "../services/accountService.js";
import { ensureDefaultDataForUser } from "../services/bootstrapService.js";
import { deleteCategory, listBudgetsWithCategories, updateBudgetMeta, upsertCategory } from "../services/budgetService.js";
import type { AccountType } from "../types/domain.js";
import { MAX_NAME_LENGTH, formatAccountName, formatBudgetName } from "../utils/names.js";
import { HttpError } from "../utils/errors.js";

const EMAIL = `onboarding_${Date.now().toString(36)}@phase9.test`;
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

  console.log("\nNames");
  const names: [string, AccountType, string][] = [
    ["my kotak account", "bank", "My Kotak Account"],
    ["my HDFC account", "bank", "My HDFC Account"],
    ["ICICI BANK ACCOUNT", "bank", "ICICI BANK Account"],
    ["sbi account", "bank", "SBI Account"],
    ["Sbi", "bank", "SBI Account"],
    ["  hdfc   savings ", "bank", "HDFC Savings Account"],
    ["HDFC A/c", "bank", "HDFC Account"],
    ["axis acc.", "bank", "Axis Account"],
    ["McKinley joint", "bank", "McKinley Joint Account"],
    ["Account", "bank", "Account"],
    ["axis account 2", "bank", "Axis Account 2"],
    ["hdfc a/c joint", "bank", "HDFC Account Joint"],
    ["joint accounts", "bank", "Joint Accounts"],
    ["petty cash", "cash", "Petty Cash"],
    ["cash account", "cash", "Cash Account"],
    ["  ", "bank", ""],
  ];
  for (const [typed, type, expected] of names) {
    check(`${type}: "${typed}"`, formatAccountName(typed, type), expected);
  }

  for (const [typed, expected] of [
    ["goa trip", "Goa Trip Budget"],
    ["wedding fund", "Wedding Fund"],
    ["fund for car", "Fund For Car"],
    ["TRAVEL BUDGET 2027", "TRAVEL Budget 2027"],
    ["iPhone", "iPhone Budget"],
    ["refund", "Refund Budget"],
  ] as const) {
    check(`budget: "${typed}"`, formatBudgetName(typed), expected);
  }

  const user = (await userRepo.createUser(pool, EMAIL)).id;
  const budgets = () => listBudgetsWithCategories(user);
  const accounts = () => listAccountsWithAllocations(user);

  console.log("\nA new user");
  const started = Date.now();
  const created = await Promise.all([ensureDefaultDataForUser(user), ensureDefaultDataForUser(user)]);
  console.log(`  (took ${Date.now() - started} ms, two logins at once)`);
  check("created by one of them, and not again later", [created.filter(Boolean).length, await ensureDefaultDataForUser(user)], [1, false]);
  check("accounts", (await accounts()).map((a) => [a.name, a.accountType, a.allocations.length]),
    [["HDFC Account", "bank", 5], ["Axis Account", "bank", 5], ["Cash Wallet", "cash", 5]]);
  const all = await budgets();
  check("budgets", all.map((b) => [b.name, b.resetType, b.categories.map((c) => c.name)]), [
    ["Monthly Budget", "scheduled", ["House EMI", "Groceries", "Electricity", "Eat Out", "Transportation", "Shopping", "Subscriptions", "Others"]],
    ["Emergency Fund", "manual", ["General"]],
    ["Savings Fund", "manual", ["General"]],
    ["Travel Budget", "manual", ["Transportation", "Accommodation", "Food", "Activities", "Shopping", "Others"]],
    ["Home Purchase Budget", "manual", ["Property Cost", "Registration & Legal", "Interiors", "Furniture", "Repairs & Renovation", "Others"]],
  ]);
  check("monthly runs from the 1st", [all[0]!.resetSchedule?.date, !!all[0]!.periodStart, !!all[0]!.periodEnd], [1, true, true]);
  check("no name is too long", all.flatMap((b) => [b.name, ...b.categories.map((c) => c.name), ...b.recommendedCategories.map((c) => c.name)])
    .concat((await accounts()).map((a) => a.name)).filter((n) => n.length > MAX_NAME_LENGTH), []);
  check("fixed ones", all[0]!.categories.filter((c) => c.categoryType === "fixed").map((c) => c.name), ["House EMI", "Subscriptions"]);

  console.log("\nRecommended categories");
  const id = BigInt(all[0]!.id);
  const recommended = async () => (await budgets())[0]!.recommendedCategories.map((c) => c.name);
  const rest = ["House Rent", "Water", "Gas", "Milk", "Internet & Mobile", "Healthcare", "Entertainment", "Personal Care", "Donations"];
  check("the ones not created", await recommended(), rest);
  check("only for Monthly", all.slice(1).map((b) => b.recommendedCategories.length), [0, 0, 0, 0]);
  await upsertCategory(user, id, { name: "milk", estimated: "0", categoryType: "variable" });
  check("not once added", await recommended(), rest.filter((n) => n !== "Milk"));
  await deleteCategory(user, id, BigInt(all[0]!.categories[1]!.id));
  check("back once deleted", (await recommended()).includes("Groceries"), true);
  await updateBudgetMeta(user, id, { name: "Home", resetType: "manual", resetSchedule: null, version: all[0]!.version });
  check("also after renaming the budget", [(await budgets())[0]!.name, (await recommended()).length], ["Home Budget", 9]);

  console.log("\nCreating and renaming budgets");
  const refused = (fn: () => Promise<unknown>) =>
    fn().then(() => "ok", (e) => (e instanceof HttpError ? e.message : String(e)));
  const trip = await createBudget(user, "goa trip", "manual", null);
  const tripNow = async () => (await budgets()).find((b) => b.id === trip.id)!;
  check("the name is completed, with one category", [trip.name, (await tripNow()).categories.map((c) => c.name)], ["Goa Trip Budget", ["General"]]);
  check("no duplicates", await refused(() => createBudget(user, "savings fund", "manual", null)), "You already have Savings Fund");
  const renameTrip = async (name: string) =>
    updateBudgetMeta(user, BigInt(trip.id), { name, resetType: "manual", resetSchedule: null, version: (await tripNow()).version });
  check("nor by renaming", await refused(() => renameTrip("travel")), "You already have Travel Budget");
  await renameTrip("goa fund");
  check("a new name is formatted", (await tripNow()).name, "Goa Fund");
  const remove = async () => deleteCategory(user, BigInt(trip.id), BigInt((await tripNow()).categories[0]!.id));
  check("the last category stays", [await refused(remove), (await tripNow()).categories.length], ["A budget needs at least one category", 1]);
  await upsertCategory(user, BigInt(trip.id), { name: "Food", estimated: "0", categoryType: "variable" });
  check("also with two deleted at once", [
    (await Promise.all((await tripNow()).categories.map((c) => refused(() => deleteCategory(user, BigInt(trip.id), BigInt(c.id)))))).sort(),
    (await tripNow()).categories.length,
  ], [["A budget needs at least one category", "ok"], 1]);

  console.log("\nCreating and renaming accounts");
  const sbi = await createAccount(user, "sbi");
  check("the name is completed", sbi.name, "SBI Account");
  check("no duplicates", await refused(() => createAccount(user, "hdfc a/c")), "You already have HDFC Account");
  const rename = (name: string, accountType?: AccountType) => async () => {
    const a = (await accounts()).find((x) => x.id === sbi.id)!;
    return updateAccount(user, BigInt(sbi.id), { name, accountType, version: a.version });
  };
  check("nor by renaming", await refused(rename("axis")), "You already have Axis Account");
  check("its own name is fine", await refused(rename("Sbi account")), "ok");
  check("a new name is completed", (await rename("sbi joint")()).name, "SBI Joint Account");
  await pool.query(`UPDATE accounts SET name = 'old name' WHERE id = $1`, [sbi.id]);
  check("an older name stays when only the type changes", (await rename("old name", "cash")()).name, "old name");

  console.log("\nLong names");
  const tooLong = (name: string) => `${name} is too long. Use up to 20 characters.`;
  check("account, with the added word", await refused(() => createAccount(user, "union bank of india")), tooLong("Union Bank Of India Account"));
  check("20 is fine", (await createAccount(user, "union bank 1")).name.length, 20);
  check("renaming an account", await refused(rename("standard chartered", "bank")), tooLong("Standard Chartered Account"));
  check("budget", await refused(() => createBudget(user, "home renovation", "manual", null)), tooLong("Home Renovation Budget"));
  check("renaming a budget", await refused(() => renameTrip("home renovation")), tooLong("Home Renovation Budget"));
  const tripId = BigInt(trip.id);
  const long = "Activities & Sightseeing";
  const category = async () => (await tripNow()).categories[0]!;
  const saveCategory = async (name: string, estimated: string) => {
    const c = await category();
    return upsertCategory(user, tripId, { id: BigInt(c.id), name, estimated, version: c.version, categoryType: "variable" });
  };
  check("category", await refused(() => upsertCategory(user, tripId, { name: long, estimated: "0", categoryType: "variable" })), tooLong(long));
  check("renaming a category", await refused(() => saveCategory(long, "0")), tooLong(long));
  await pool.query(`UPDATE budget_categories SET name = $1 WHERE id = $2`, [long, (await category()).id]);
  check("an older long one can still be changed", [await refused(() => saveCategory(long, "50")), Number((await category()).estimated)], ["ok", 50]);

  console.log("\nAccounts created at the same moment");
  await pool.query(`UPDATE accounts SET created_at = now() WHERE user_id = $1`, [user]);
  const order = async () => (await accounts()).map((a) => a.id);
  const before = await order();
  for (const accountId of before) {
    await pool.query(`UPDATE accounts SET total_balance = total_balance + 1 WHERE id = $1`, [accountId]);
    check("keep their order when one changes", await order(), before);
  }
}

main()
  .catch((e) => {
    failed++;
    console.error(e);
  })
  .finally(async () => {
    await pool.query(`DELETE FROM users WHERE email = $1`, [EMAIL]);
    console.log(failed ? `\n${failed} FAILED` : "\nAll passed");
    await pool.end();
    process.exit(failed ? 1 : 0);
  });
