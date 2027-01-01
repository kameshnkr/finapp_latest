import type { Response } from "express";
import { z } from "zod";
import type { AuthedRequest } from "../middleware/authMiddleware.js";
import * as budgetService from "../services/budgetService.js";
import * as disableService from "../services/disableService.js";
import * as budgetCreateService from "../services/budgetCreateService.js";
import * as budgetPeriodService from "../services/budgetPeriodService.js";

// ---------------------------------------------------------------------------
// Shared sub-schemas
// ---------------------------------------------------------------------------

const resetScheduleSchema = z
  .object({
    type: z.literal("every_month_on_date"),
    /** Day of month (1–28). Must be null when is_last_day_of_month is true. */
    date: z.number().int().min(1).max(28).nullable(),
    is_last_day_of_month: z.boolean(),
  })
  .refine(
    (s) => s.is_last_day_of_month || s.date !== null,
    { message: "date is required when is_last_day_of_month is false" }
  );

// ---------------------------------------------------------------------------
// Route-level schemas
// ---------------------------------------------------------------------------

const updateMetaSchema = z
  .object({
    name: z.string().trim().min(1),
    reset_type: z.enum(["scheduled", "manual"]),
    reset_schedule: resetScheduleSchema.nullable().optional(),
    version: z.number().int().positive(),
  })
  .refine(
    (b) => b.reset_type !== "scheduled" || !!b.reset_schedule,
    { message: "reset_schedule is required when reset_type is 'scheduled'" }
  );

const categoryUpsertSchema = z.object({
  id: z.string().optional().transform((s) => (s ? BigInt(s) : undefined)),
  name: z.string().trim().min(1),
  estimated: z.string().regex(/^\d+(\.\d{1,2})?$/),
  version: z.number().int().positive().optional(),
  categoryType: z.enum(["fixed", "variable"]).default("variable"),
});

const createBudgetSchema = z
  .object({
    name: z.string().trim().min(1),
    reset_type: z.enum(["scheduled", "manual"]).default("manual"),
    reset_schedule: resetScheduleSchema.nullable().optional(),
  })
  .refine(
    (b) => b.reset_type !== "scheduled" || !!b.reset_schedule,
    { message: "reset_schedule is required when reset_type is 'scheduled'" }
  );

const resetSchema = z.object({
  /** First day of the new period (YYYY-MM-DD). Defaults to today. */
  startDate: z.string().date().optional(),
});

const disableSchema = z.object({
  /** One for every account the budget has money in, positive or negative. */
  moves: z.array(
    z.object({
      accountId: z.string().transform((s) => BigInt(s)),
      amount: z.string().regex(/^-?\d+(\.\d{1,2})?$/),
      /** null = unallocated */
      budgetId: z.string().transform((s) => BigInt(s)).nullable(),
    })
  ),
});

const reallocateSchema = z.object({
  fromBudgetId: z.string().transform((s) => BigInt(s)),
  toBudgetId: z.string().transform((s) => BigInt(s)),
  amount: z.string().regex(/^\d+(\.\d{1,2})?$/),
});

// ---------------------------------------------------------------------------
// Handlers
// ---------------------------------------------------------------------------

export async function list(req: AuthedRequest, res: Response): Promise<void> {
  const [budgets, disabledBudgets] = await Promise.all([
    budgetService.listBudgetsWithCategories(req.userId),
    disableService.listDisabledBudgets(req.userId),
  ]);
  res.json({ budgets, disabledBudgets });
}

export async function disable(req: AuthedRequest, res: Response): Promise<void> {
  const body = disableSchema.parse(req.body);
  await disableService.disableBudget(req.userId, BigInt(req.params.id), body.moves);
  res.json({ ok: true });
}

export async function enable(req: AuthedRequest, res: Response): Promise<void> {
  await disableService.enableBudget(req.userId, BigInt(req.params.id));
  res.json({ ok: true });
}

export async function updateMeta(req: AuthedRequest, res: Response): Promise<void> {
  const budgetId = BigInt(req.params.id);
  const body = updateMetaSchema.parse(req.body);
  await budgetService.updateBudgetMeta(req.userId, budgetId, {
    name: body.name,
    resetType: body.reset_type,
    resetSchedule: body.reset_schedule ?? null,
    version: body.version,
  });
  res.json({ ok: true });
}

export async function upsertCategory(req: AuthedRequest, res: Response): Promise<void> {
  const budgetId = BigInt(req.params.id);
  const body = categoryUpsertSchema.parse(req.body);
  await budgetService.upsertCategory(req.userId, budgetId, {
    id: body.id,
    name: body.name,
    estimated: body.estimated,
    version: body.version,
    categoryType: body.categoryType,
  });
  const data = await budgetService.listBudgetsWithCategories(req.userId);
  res.json({ budgets: data });
}

export async function deleteCategory(req: AuthedRequest, res: Response): Promise<void> {
  const budgetId = BigInt(req.params.budgetId);
  const categoryId = BigInt(req.params.categoryId);
  await budgetService.deleteCategory(req.userId, budgetId, categoryId);
  res.json({ ok: true });
}

export async function create(req: AuthedRequest, res: Response): Promise<void> {
  const body = createBudgetSchema.parse(req.body);
  const result = await budgetCreateService.createBudget(
    req.userId,
    body.name,
    body.reset_type,
    body.reset_schedule ?? null
  );
  res.status(201).json({ budget: result });
}

export async function listPeriods(req: AuthedRequest, res: Response): Promise<void> {
  const budgetId = BigInt(req.params.id);
  const periods = await budgetPeriodService.listPreviousPeriods(req.userId, budgetId);
  res.json({ periods });
}

export async function resetBudget(req: AuthedRequest, res: Response): Promise<void> {
  const budgetId = BigInt(req.params.id);
  const body = resetSchema.parse(req.body ?? {});
  await budgetPeriodService.startNewPeriod(req.userId, budgetId, body.startDate);
  res.json({ ok: true });
}

export async function reallocate(req: AuthedRequest, res: Response): Promise<void> {
  const body = reallocateSchema.parse(req.body);
  await budgetService.reallocateBetweenBudgets(
    req.userId,
    body.fromBudgetId,
    body.toBudgetId,
    body.amount
  );
  res.json({ ok: true });
}
