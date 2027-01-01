/**
 * TEST SCRIPT — moving money inside one account (accountService.reallocateAllocation),
 * with a budget or the unallocated money as the target, and editing its name.
 *
 * Runs against the database in backend/.env with a temporary user that is
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/accountReallocationTest.ts
 */
import { pool } from "../db/pool.js";
import * as userRepo from "../repositories/userRepository.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import { reallocateAllocation, updateAccount } from "../services/accountService.js";
import { HttpError } from "../utils/errors.js";

const EMAIL = `accountrealloc_${Date.now().toString(36)}@phase9.test`;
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

  const user = await userRepo.createUser(pool, EMAIL);
  const food = await budgetRepo.insertBudget(pool, user.id, "Food", "manual", null);
  const fuel = await budgetRepo.insertBudget(pool, user.id, "Fuel", "manual", null);

  /** A fresh account, one move, then what is left: [Food, Fuel, version] or the error status. */
  async function move(
    balance: string,
    amounts: [string, string],
    target: bigint | null,
    newAmount: string,
    sources: [bigint, string][],
    { fromUnallocated = "0", version = 1 } = {}
  ): Promise<unknown> {
    const acc = await accountRepo.insertAccount(pool, user.id, "Bank", balance);
    await allocationRepo.upsertAllocation(pool, acc.id, food.id, amounts[0]);
    await allocationRepo.upsertAllocation(pool, acc.id, fuel.id, amounts[1]);
    let status = 0;
    try {
      await reallocateAllocation(user.id, acc.id, {
        targetBudgetId: target,
        targetNewAmount: newAmount,
        unallocatedDeductAmount: fromUnallocated,
        sources: sources.map(([budgetId, deductAmount]) => ({ budgetId, deductAmount })),
        version,
      });
    } catch (e) {
      if (!(e instanceof HttpError)) throw e;
      status = e.status;
    }
    const after = [
      await allocationRepo.getAllocationAmount(pool, acc.id, food.id),
      await allocationRepo.getAllocationAmount(pool, acc.id, fuel.id),
      (await accountRepo.getAccountForUser(pool, user.id, acc.id))!.version,
    ].map(Number);
    if (!status) return after;
    // A refused move must leave everything as it was
    check(`   (${status} changed nothing)`, after, [Number(amounts[0]), Number(amounts[1]), 1]);
    return status;
  }

  console.log("\nUnallocated as the target");
  check("raised from two budgets", await move("1000", ["500", "400"], null, "250", [[food.id, "100"], [fuel.id, "50"]]), [400, 350, 2]);
  check("lowered into two budgets, one negative", await move("1000", ["-50", "400"], null, "0", [[food.id, "600"], [fuel.id, "50"]]), [550, 450, 2]);
  check("over-allocated brought back to 0", await move("44994", ["20300", "25256.49"], null, "0", [[fuel.id, "562.49"]]), [20300, 24694, 2]);
  check("no change", await move("1000", ["500", "400"], null, "100", []), [500, 400, 1]);
  check("amounts must add up", await move("1000", ["500", "400"], null, "250", [[food.id, "100"]]), 400);
  check("not more than a budget has", await move("1000", ["100", "800"], null, "300", [[food.id, "200"]]), 400);
  check("not from a negative budget", await move("1000", ["-50", "400"], null, "700", [[food.id, "50"]]), 400);
  check("not from itself", await move("1000", ["500", "400"], null, "200", [], { fromUnallocated: "100" }), 400);
  check("stale version", await move("1000", ["500", "400"], null, "200", [[food.id, "100"]], { version: 2 }), 409);

  console.log("\nA budget as the target, as before");
  check("raised from Unallocated and a budget", await move("1000", ["500", "400"], food.id, "650", [[fuel.id, "50"]], { fromUnallocated: "100" }), [650, 350, 2]);
  check("lowered into Unallocated and a budget", await move("1000", ["500", "400"], food.id, "300", [[fuel.id, "50"]], { fromUnallocated: "150" }), [300, 450, 2]);
  check("a negative budget covered in part", await move("1000", ["-500", "1500"], food.id, "-300", [[fuel.id, "200"]]), [-300, 1300, 2]);
  check("not more than Unallocated has", await move("1000", ["500", "400"], food.id, "700", [], { fromUnallocated: "200" }), 400);
  check("not from itself", await move("1000", ["500", "400"], food.id, "600", [[food.id, "100"]]), 400);

  console.log("\nOrder of the budgets");
  const ordered = await accountRepo.insertAccount(pool, user.id, "Ordered", "1000");
  await allocationRepo.upsertAllocation(pool, ordered.id, fuel.id, "0");
  await allocationRepo.upsertAllocation(pool, ordered.id, food.id, "0");
  await allocationRepo.upsertAllocation(pool, ordered.id, food.id, "10");
  const rows = await allocationRepo.listAllocationsForAccounts(pool, [ordered.id]);
  check("oldest first, also after a change", rows.map((r) => r.budget_id === food.id), [true, false]);

  console.log("\nRenaming");
  const acc = await accountRepo.insertAccount(pool, user.id, "Old", "1000");
  await allocationRepo.upsertAllocation(pool, acc.id, food.id, "500");
  const renamed = await updateAccount(user.id, acc.id, { name: "New", version: 1 });
  check("only the name changes", [renamed.name, Number(renamed.totalBalance), renamed.version], ["New Account", 1000, 2]);
  check("budgets stay", Number(await allocationRepo.getAllocationAmount(pool, acc.id, food.id)), 500);
  const stale = await updateAccount(user.id, acc.id, { name: "Newer", version: 1 }).catch((e) => e.status);
  check("stale version", stale, 409);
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
