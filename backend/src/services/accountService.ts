import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import type { AccountRow } from "../repositories/accountRepository.js";
import type { AccountType } from "../types/domain.js";
import { assertNameFits, formatAccountName } from "../utils/names.js";
import { assertEnabled, assertNameFree, HttpError } from "../utils/errors.js";

export async function listAccountsWithAllocations(userId: bigint) {
  const accounts = (await accountRepo.listAccounts(pool, userId)).filter((a) => !a.disabled_at);
  const ids = accounts.map((a) => a.id);
  const allocs = await allocationRepo.listAllocationsForAccounts(pool, ids);
  const budgets = (await budgetRepo.listBudgets(pool, userId)).filter((b) => !b.disabled_at);
  const lastStatementDates = await accountRepo.lastStatementDates(pool, userId);
  const budgetName = new Map(budgets.map((b) => [b.id.toString(), b.name]));
  return accounts.map((a) => ({
    ...serializeAccount(a),
    lastStatementDate: lastStatementDates.get(a.id.toString()) ?? null,
    allocations: allocs
      // A disabled budget has nothing in any account
      .filter((x) => x.account_id === a.id && budgetName.has(x.budget_id.toString()))
      .map((x) => ({
        budgetId: x.budget_id.toString(),
        budgetName: budgetName.get(x.budget_id.toString()) ?? "",
        amount: x.amount,
      })),
  }));
}

function serializeAccount(a: AccountRow) {
  return {
    id: a.id.toString(),
    name: a.name,
    totalBalance: a.total_balance,
    accountType: a.account_type,
    description: a.description,
    version: a.version,
    createdAt: a.created_at.toISOString(),
    updatedAt: a.updated_at.toISOString(),
  };
}

export async function reallocateAllocation(
  userId: bigint,
  accountId: bigint,
  body: {
    /** null = the unallocated money. It isn't stored: it changes when the budgets do. */
    targetBudgetId: bigint | null;
    targetNewAmount: string;
    unallocatedDeductAmount: string;
    sources: { budgetId: bigint; deductAmount: string }[];
    version: number;
  }
) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");

    // Held, so none of its budgets can be disabled meanwhile
    const acc = await accountRepo.lockAccountForUser(client, userId, accountId);
    if (!acc) throw new HttpError(404, "Account not found");
    assertEnabled(acc);
    if (acc.version !== body.version) throw new HttpError(409, "Version conflict");

    if (body.targetBudgetId !== null) {
      const targetBudget = await budgetRepo.getBudgetForUser(client, userId, body.targetBudgetId);
      if (!targetBudget) throw new HttpError(404, "Target budget not found");
      assertEnabled(targetBudget);
    }

    const allAllocs = await allocationRepo.listAllocationsForAccounts(client, [accountId]);
    const allocMap = new Map(allAllocs.map((a) => [a.budget_id.toString(), a.amount]));

    const totalBalance = parseFloat(acc.total_balance);
    const totalAllocated = [...allocMap.values()].reduce((s, v) => s + parseFloat(v), 0);
    const currentUnallocated = parseFloat((totalBalance - totalAllocated).toFixed(2));

    const currentTargetAlloc =
      body.targetBudgetId === null
        ? currentUnallocated
        : parseFloat(allocMap.get(body.targetBudgetId.toString()) ?? "0");
    const targetNewAmount = parseFloat(body.targetNewAmount);
    const delta = parseFloat((targetNewAmount - currentTargetAlloc).toFixed(2));

    // No-op: nothing to do
    if (Math.abs(delta) < 0.005) {
      await client.query("COMMIT");
      return;
    }

    const unallocDeduct = parseFloat(body.unallocatedDeductAmount);
    if (body.targetBudgetId === null && unallocDeduct !== 0) {
      throw new HttpError(400, "Unallocated cannot be both the target and a source");
    }
    const sourcesTotal = body.sources.reduce((s, src) => s + parseFloat(src.deductAmount), 0);

    if (delta > 0.005) {
      // ── Increase: sources must cover the delta exactly ─────────────────
      const totalDeduct = parseFloat((unallocDeduct + sourcesTotal).toFixed(2));
      if (Math.abs(totalDeduct - delta) > 0.015) {
        throw new HttpError(
          400,
          `Source deductions (${totalDeduct.toFixed(2)}) must equal required increase (${delta.toFixed(2)})`
        );
      }
      if (unallocDeduct < 0) {
        throw new HttpError(400, "Unallocated deduction cannot be negative");
      }
      if (unallocDeduct > Math.max(0, currentUnallocated) + 0.015) {
        throw new HttpError(
          400,
          `Cannot deduct ${unallocDeduct.toFixed(2)} from unallocated; only ${currentUnallocated.toFixed(2)} available`
        );
      }
      for (const src of body.sources) {
        if (src.budgetId === body.targetBudgetId) {
          throw new HttpError(400, "Source cannot be the target budget");
        }
        const srcBudget = await budgetRepo.getBudgetForUser(client, userId, src.budgetId);
        if (!srcBudget) throw new HttpError(404, `Source budget not found`);
        assertEnabled(srcBudget);
        const deduct = parseFloat(src.deductAmount);
        if (deduct < 0) {
          throw new HttpError(400, "Source deduction amount cannot be negative");
        }
        const currentSrcAlloc = parseFloat(allocMap.get(src.budgetId.toString()) ?? "0");
        if (deduct > Math.max(0, currentSrcAlloc) + 0.015) {
          throw new HttpError(
            400,
            `Cannot deduct ${deduct.toFixed(2)} from budget with allocation ${currentSrcAlloc.toFixed(2)}`
          );
        }
      }
    } else {
      // ── Decrease: distribute freed funds to destination budgets / unallocated ─
      const freed = Math.abs(delta);
      const totalAdd = parseFloat((unallocDeduct + sourcesTotal).toFixed(2));
      if (Math.abs(totalAdd - freed) > 0.015) {
        throw new HttpError(
          400,
          `Distributions (${totalAdd.toFixed(2)}) must equal freed amount (${freed.toFixed(2)})`
        );
      }
      if (unallocDeduct < 0) {
        throw new HttpError(400, "Unallocated amount cannot be negative");
      }
      for (const dst of body.sources) {
        if (dst.budgetId === body.targetBudgetId) {
          throw new HttpError(400, "Destination cannot be the target budget");
        }
        const dstBudget = await budgetRepo.getBudgetForUser(client, userId, dst.budgetId);
        if (!dstBudget) throw new HttpError(404, `Destination budget not found`);
        assertEnabled(dstBudget);
        const addAmt = parseFloat(dst.deductAmount);
        if (addAmt < 0) {
          throw new HttpError(400, "Destination add amount cannot be negative");
        }
      }
    }

    // ── Apply target allocation change ───────────────────────────────────
    if (body.targetBudgetId !== null) {
      await allocationRepo.upsertAllocation(
        client,
        accountId,
        body.targetBudgetId,
        parseFloat(body.targetNewAmount).toFixed(2)
      );
    }

    // ── Apply source deductions (increase) / destination additions (decrease) ─
    for (const src of body.sources) {
      const currentSrcAlloc = parseFloat(allocMap.get(src.budgetId.toString()) ?? "0");
      const amt = parseFloat(src.deductAmount);
      // Increase: deduct from source. Decrease: add to destination.
      const newSrcAmount = delta > 0
        ? (currentSrcAlloc - amt).toFixed(2)
        : (currentSrcAlloc + amt).toFixed(2);
      await allocationRepo.upsertAllocation(client, accountId, src.budgetId, newSrcAmount);
    }

    // ── Bump account version ─────────────────────────────────────────────
    await client.query(
      `UPDATE accounts SET version = version + 1, updated_at = now()
       WHERE id = $1 AND user_id = $2`,
      [accountId, userId]
    );

    await client.query("COMMIT");
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/** Name and type only: the balance changes through transactions, budgets through reallocation. */
export async function updateAccount(
  userId: bigint,
  accountId: bigint,
  body: { name: string; accountType?: AccountType; version: number }
) {
  const acc = await accountRepo.getAccountForUser(pool, userId, accountId);
  if (!acc) throw new HttpError(404, "Account not found");
  assertEnabled(acc);
  // Only a new name is formatted: older ones stay until they are changed
  const renamed = body.name !== acc.name;
  const name = renamed
    ? formatAccountName(body.name, body.accountType ?? acc.account_type)
    : acc.name;
  if (renamed) {
    assertNameFits(name);
    assertNameFree(await accountRepo.findAccountByName(pool, userId, name, accountId));
  }
  const updated = await accountRepo.updateAccountDetails(
    pool, userId, accountId, name, body.accountType ?? null, body.version
  );
  if (!updated) throw new HttpError(409, "Version conflict");
  return serializeAccount(updated);
}
