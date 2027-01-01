import type { PoolClient } from "pg";
import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import { DEFAULT_ACCOUNTS, DEFAULT_BUDGETS } from "./defaultBudgets.js";

async function ensureDisplayOrder(
  client: PoolClient,
  userId: bigint,
  accountIds: bigint[]
): Promise<void> {
  await client.query(
    `INSERT INTO accounts_display_order (user_id, display_order)
     VALUES ($1, $2::jsonb)
     ON CONFLICT (user_id) DO UPDATE SET display_order = EXCLUDED.display_order`,
    [userId, JSON.stringify(accountIds.map(String))]
  );
}

/** Returns whether anything was created, so only for a new user. */
export async function ensureDefaultDataForUser(userId: bigint): Promise<boolean> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    // Two first logins at once would otherwise both create everything
    await client.query(`SELECT 1 FROM users WHERE id = $1 FOR UPDATE`, [userId]);
    const noAccounts = (await accountRepo.countAccountsForUser(client, userId)) === 0;
    const noBudgets = (await budgetRepo.countBudgetsForUser(client, userId)) === 0;
    if (!noAccounts && !noBudgets) {
      await client.query("COMMIT");
      return false;
    }

    if (noAccounts) {
      const ids: bigint[] = [];
      for (const a of DEFAULT_ACCOUNTS) {
        ids.push((await accountRepo.insertAccount(client, userId, a.name, "0", a.accountType)).id);
      }
      await ensureDisplayOrder(client, userId, ids);
    }

    if (noBudgets) {
      for (const d of DEFAULT_BUDGETS) {
        const budget = await budgetRepo.insertBudget(
          client, userId, d.name, d.resetSchedule ? "scheduled" : "manual", d.resetSchedule, d.template
        );
        await categoryRepo.insertCategories(client, budget.id, d.categories.filter((c) => c.active));
      }
    }

    const accounts = await accountRepo.listAccounts(client, userId);
    const budgets = await budgetRepo.listBudgets(client, userId);
    await allocationRepo.insertEmptyAllocations(
      client, accounts.map((a) => a.id), budgets.map((b) => b.id)
    );

    await client.query("COMMIT");
    return true;
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}
