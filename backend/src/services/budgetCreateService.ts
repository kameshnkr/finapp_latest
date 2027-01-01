import { pool } from "../db/pool.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import { ensurePeriods } from "./budgetPeriodService.js";
import { startOfDayIso } from "../utils/calendarDate.js";
import { HttpError } from "../utils/errors.js";
import { formatBudgetName } from "../utils/names.js";
import type { ResetType, ResetSchedule } from "../types/domain.js";

export async function createBudget(
  userId: bigint,
  typedName: string,
  resetType: ResetType,
  resetSchedule: ResetSchedule | null
) {
  const name = formatBudgetName(typedName);
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    if (await budgetRepo.budgetNameExists(client, userId, name)) {
      throw new HttpError(409, `You already have ${name}`);
    }
    const b = await budgetRepo.insertBudget(
      client,
      userId,
      name,
      resetType,
      resetSchedule
    );
    // A budget always has at least one category
    await categoryRepo.insertCategory(client, b.id, "General", "0");
    const period = await ensurePeriods(client, b);
    const accounts = await accountRepo.listAccounts(client, userId);
    for (const a of accounts) {
      await allocationRepo.upsertAllocation(client, a.id, b.id, "0");
    }
    await client.query("COMMIT");
    return {
      id: b.id.toString(),
      name: b.name,
      resetType: b.reset_type,
      resetSchedule: b.reset_schedule ?? null,
      periodStart: period.start_date ? startOfDayIso(period.start_date) : null,
      periodEnd: period.end_date ? startOfDayIso(period.end_date) : null,
      version: b.version,
    };
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}
