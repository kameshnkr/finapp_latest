/**
 * TEST SCRIPT — paging and filters of the transaction lists, against the DEV database.
 *
 * Creates its own temporary users and deletes them at the end (also on
 * failure), so it is safe to re-run. Refuses to run on a production database.
 *
 * Usage:
 *   npx tsx src/scripts/transactionFiltersTest.ts
 */

import { env } from "../config/env.js";
import { pool } from "../db/pool.js";
import * as userRepo from "../repositories/userRepository.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import { deleteCategory } from "../services/budgetService.js";
import { getDraftSummary, listDraftUploads, listForUserPaged } from "../services/transactionQueryService.js";
import { createDraft, deleteDraftUpload, settleDrafts } from "../services/transactionService.js";
import type { TxStatus } from "../types/domain.js";
import { startOfDayIso } from "../utils/calendarDate.js";

const RUN_TAG = Date.now().toString(36);
const OWNER_EMAIL = `txfilters_owner_${RUN_TAG}@phase9.test`;
const OTHER_EMAIL = `txfilters_other_${RUN_TAG}@phase9.test`;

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

type Filters = { accountIds?: bigint[]; budgetId?: bigint | null; categoryIds?: bigint[] };

async function main(): Promise<void> {
  const user = (await userRepo.createUser(pool, OWNER_EMAIL)).id;
  const other = (await userRepo.createUser(pool, OTHER_EMAIL)).id;
  const account = (await accountRepo.insertAccount(pool, user, "Test Account", "10000", "cash")).id;

  const range = { from: new Date(startOfDayIso("2026-01-01")), to: new Date(startOfDayIso("2026-01-31")) };

  /** Every amount in the list, read page by page the way the app does. */
  const readAll = async (
    status: TxStatus, limit: number, filters: Filters = {}, owner = user, dates = range
  ): Promise<string[]> => {
    const amounts: string[] = [];
    let cursor: string | undefined;
    for (let page = 0; page < 50; page++) {
      const r = await listForUserPaged(owner, status, { ...dates, limit, cursor, ...filters });
      const rows = r.transactions.map((t) => t.amount);
      // Drafts come oldest first within a page
      amounts.push(...(status === "draft" ? rows.reverse() : rows));
      if (!r.hasMore) return amounts;
      cursor = r.nextCursor!;
    }
    throw new Error("Paging never ended");
  };

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n1. Paging through a day that mixes manual and statement transactions");
  // Ids go up in the order below, so on this day statement order and id order disagree.
  const statement = (amounts: string[], tag: string) =>
    txRepo.insertStatementDrafts(pool, user, account, amounts.map((amount, i) => ({
      direction: "debit" as const, amount, description: "x", descriptionReadable: null,
      transactionDate: "2026-01-10", statementSeq: i, balanceAfter: null,
      fingerprint: `txfilters_${RUN_TAG}_${tag}_${i}`,
    })));
  await statement(["101.00", "102.00", "103.00", "104.00"], "a");
  await createDraft(user, account, "debit", "105.00", null, "2026-01-10");
  await statement(["106.00", "107.00"], "b");
  await createDraft(user, account, "debit", "108.00", null, "2026-01-10");

  const whole = await readAll("draft", 100);
  check("1a. one page has all 8", whole.length, 8);
  for (const limit of [1, 2, 3, 5]) {
    check(`1b. pages of ${limit} give the same list`, await readAll("draft", limit), whole);
  }

  const drafts = await pool.query<{ id: string }>(
    `SELECT id::text FROM transactions WHERE user_id = $1 AND status = 'draft'`, [user]
  );
  await settleDrafts(user, drafts.rows.map((r) => BigInt(r.id)), "expense", null, null, "2026-01-31");
  for (const limit of [1, 3]) {
    check(`1c. settled, pages of ${limit}`, await readAll("settled", limit), whole);
  }

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n2. Budget and category filters");
  const newBudget = async (name: string) => {
    const b = await budgetRepo.insertBudget(pool, user, name, "manual", null);
    const food = await categoryRepo.insertCategory(pool, b.id, "Food", "1000");
    const rent = await categoryRepo.insertCategory(pool, b.id, "Rent", "2000");
    return { id: b.id, food: food.id, rent: rent.id };
  };
  const home = await newBudget("Home");
  const trip = await newBudget("Trip");
  const settle = async (amount: string, date: string, budget: bigint | null, category: bigint | null) => {
    const d = await createDraft(user, account, "debit", amount, null, date);
    await settleDrafts(user, [d.id], category || !budget ? "expense" : "transfer", budget, category, "2026-01-31");
  };
  await settle("1.00", "2026-01-20", home.id, home.food);
  await settle("2.00", "2026-01-19", home.id, home.rent);
  await settle("3.00", "2026-01-18", home.id, null); // transfer
  await settle("4.00", "2026-01-17", trip.id, trip.food);
  await settle("5.00", "2026-01-16", home.id, home.food);
  await settle("6.00", "2026-01-15", null, null);

  check("2a. a budget includes its transfers", await readAll("settled", 100, { budgetId: home.id }),
    ["1.00", "2.00", "3.00", "5.00"]);
  check("2b. one category", await readAll("settled", 100, { budgetId: home.id, categoryIds: [home.food] }),
    ["1.00", "5.00"]);
  check("2c. two categories", await readAll("settled", 100, { budgetId: home.id, categoryIds: [home.food, home.rent] }),
    ["1.00", "2.00", "5.00"]);
  check("2d. a category of another budget matches nothing",
    await readAll("settled", 100, { budgetId: home.id, categoryIds: [trip.food] }), []);
  check("2e. unallocated only", await readAll("settled", 100, { budgetId: null }), ["6.00", ...whole]);
  check("2f. filters hold across pages", await readAll("settled", 1, { budgetId: home.id }),
    ["1.00", "2.00", "3.00", "5.00"]);
  check("2g. unallocated across pages", await readAll("settled", 2, { budgetId: null }), ["6.00", ...whole]);
  check("2h. together with dates, both days included", await readAll("settled", 100, { budgetId: home.id }, user,
    { from: new Date(startOfDayIso("2026-01-16")), to: new Date(startOfDayIso("2026-01-19")) }),
    ["2.00", "3.00", "5.00"]);
  check("2i. no filter returns everything", (await readAll("settled", 100)).length, 14);
  check("2j. another user sees nothing", await readAll("settled", 100, { budgetId: home.id }, other), []);

  await deleteCategory(user, home.id, home.food);
  check("2k. a deleted category still finds its transactions",
    await readAll("settled", 100, { budgetId: home.id, categoryIds: [home.food] }), ["1.00", "5.00"]);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n3. Account filter, on both lists");
  const second = (await accountRepo.insertAccount(pool, user, "Second Account", "10000", "cash")).id;
  for (const [amount, budget, category] of [["7.00", home.id, home.rent], ["8.00", trip.id, trip.food]] as const) {
    const d = await createDraft(user, second, "debit", amount, null, "2026-01-21");
    await settleDrafts(user, [d.id], "expense", budget, category, "2026-01-31");
  }
  await createDraft(user, second, "debit", "9.00", null, "2026-01-22");
  await createDraft(user, second, "debit", "10.00", null, "2026-01-21");
  await createDraft(user, account, "debit", "11.00", null, "2026-01-22");

  check("3a. settled", await readAll("settled", 100, { accountIds: [second] }), ["8.00", "7.00"]);
  check("3b. settled, with a budget", await readAll("settled", 100, { accountIds: [second], budgetId: home.id }), ["7.00"]);
  check("3c. settled, with a category", await readAll("settled", 100,
    { accountIds: [account], budgetId: home.id, categoryIds: [home.rent] }), ["2.00"]);
  check("3d. drafts", await readAll("draft", 100, { accountIds: [second] }), ["9.00", "10.00"]);
  check("3e. drafts, across pages", await readAll("draft", 1, { accountIds: [second] }), ["9.00", "10.00"]);
  check("3f. the other account", await readAll("draft", 100, { accountIds: [account] }), ["11.00"]);
  check("3g. two accounts", await readAll("draft", 1, { accountIds: [account, second] }), ["11.00", "9.00", "10.00"]);
  check("3h. another user sees nothing", await readAll("settled", 100, { accountIds: [second] }, other), []);

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n4. Draft summary");
  check("4a. counts drafts only, not settled ones", await getDraftSummary(user),
    { count: 3, uploadedCount: 0, oldestDate: "2026-01-21", latestDate: "2026-01-22" });
  await createDraft(user, account, "debit", "12.00", null, "2023-05-06");
  check("4b. includes drafts older than the list's default range", await getDraftSummary(user),
    { count: 4, uploadedCount: 0, oldestDate: "2023-05-06", latestDate: "2026-01-22" });
  check("4c. another user has none", await getDraftSummary(other),
    { count: 0, uploadedCount: 0, oldestDate: null, latestDate: null });

  // ───────────────────────────────────────────────────────────────────────
  console.log("\n5. Deleting an upload");
  const bank = (await accountRepo.insertAccount(pool, user, "Bank", "500", "bank")).id;
  const item = (tag: string, amount: string, date: string) => ({
    direction: "debit" as const, amount, description: "x", descriptionReadable: null,
    transactionDate: date, statementSeq: 0, balanceAfter: null, fingerprint: `txfilters_${RUN_TAG}_${tag}`,
  });
  /** Like confirming an import: its rows, then an adjustment entry on its own. */
  const upload = async (tag: string, amounts: string[]) => {
    const client = await pool.connect();
    try {
      await client.query("BEGIN");
      await txRepo.insertStatementDrafts(client, user, bank,
        amounts.map((a, i) => item(`${tag}_${i}`, a, `2026-01-0${i + 1}`)));
      await txRepo.insertStatementDrafts(client, user, bank, [item(`${tag}_adj`, "0.50", "2026-01-09")]);
      await client.query("COMMIT");
    } finally {
      client.release();
    }
  };
  const uploads = async () =>
    (await listDraftUploads(user)).map((u) => [u.accountId === bank.toString(), u.count, u.fromDate, u.toDate]);
  const bankDrafts = () => readAll("draft", 100, { accountIds: [bank] });
  const rejects = (run: () => Promise<unknown>) => run().then(() => "ok", (e: { status?: number }) => e.status ?? String(e));

  await upload("first", ["21.00", "22.00", "23.00"]);
  await upload("second", ["31.00"]);
  check("5a. newest first, each with its adjustment entry; manual drafts are left out", await uploads(),
    [[true, 2, "2026-01-01", "2026-01-09"], [true, 4, "2026-01-01", "2026-01-09"]]);
  check("5b. counted in the summary", (await getDraftSummary(user)).uploadedCount, 6);

  const first = BigInt((await listDraftUploads(user))[1]!.id);
  await settleDrafts(user, [first], "expense", null, null, "2026-01-31");
  const balance = async () => (await accountRepo.getAccountForUser(pool, user, bank))!.total_balance;
  const before = await balance();
  check("5c. another user can't delete it", await rejects(() => deleteDraftUpload(other, first)), 404);
  const manual = await createDraft(user, account, "debit", "13.00", null, "2026-01-02");
  check("5d. a manual draft is not an upload", await rejects(() => deleteDraftUpload(user, manual.id)), 404);
  check("5e. deletes the rest, even if the draft standing for it was settled", await deleteDraftUpload(user, first), 3);
  check("5f. the other upload stays", await bankDrafts(), ["0.50", "31.00"]);
  check("5g. the settled one stays", (await readAll("settled", 100, { accountIds: [bank] })).length, 1);
  check("5h. the balance stays", await balance(), before);
  check("5i. manual drafts stay", (await getDraftSummary(user)).count, 7);
  check("5j. nothing left to delete", await rejects(() => deleteDraftUpload(user, first)), 404);

  await txRepo.insertStatementDrafts(pool, user, bank,
    ["21.00", "22.00", "23.00"].map((a, i) => item(`first_${i}`, a, `2026-01-0${i + 1}`)));
  check("5k. uploading again brings back only the deleted ones", (await uploads())[0]?.[1], 2);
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
