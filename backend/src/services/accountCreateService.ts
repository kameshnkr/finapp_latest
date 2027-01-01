import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import type { AccountType } from "../types/domain.js";
import { formatAccountName } from "../utils/names.js";
import { HttpError } from "../utils/errors.js";

export async function createAccount(
  userId: bigint,
  typedName: string,
  accountType: AccountType = "bank"
) {
  const name = formatAccountName(typedName, accountType);
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    if (await accountRepo.accountNameExists(client, userId, name)) {
      throw new HttpError(409, `You already have ${name}`);
    }
    const acc = await accountRepo.insertAccount(client, userId, name, "0", accountType);
    const budgets = await budgetRepo.listBudgets(client, userId);
    for (const b of budgets) {
      await allocationRepo.upsertAllocation(client, acc.id, b.id, "0");
    }
    await client.query("COMMIT");
    return {
      id: acc.id.toString(),
      name: acc.name,
      totalBalance: acc.total_balance,
      accountType: acc.account_type,
      version: acc.version,
    };
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}
