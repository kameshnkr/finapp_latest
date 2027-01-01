import type { Response } from "express";
import { z } from "zod";
import type { AuthedRequest } from "../middleware/authMiddleware.js";
import * as accountService from "../services/accountService.js";
import * as disableService from "../services/disableService.js";
import * as accountCreateService from "../services/accountCreateService.js";

const accountTypeSchema = z.enum(["bank", "cash"]);

const updateSchema = z.object({
  name: z.string().trim().min(1),
  accountType: accountTypeSchema.optional(),
  version: z.number().int().positive(),
});

const reallocateSchema = z.object({
  /** null = the account's unallocated money */
  targetBudgetId: z
    .string()
    .transform((s) => BigInt(s))
    .nullable(),
  // Frontend enforces >= 0; backend trusts the math, not sign
  targetNewAmount: z.string().regex(/^-?\d+(\.\d{1,2})?$/),
  // How much to pull from the implicit unallocated pool (>= 0)
  unallocatedDeductAmount: z
    .string()
    .regex(/^\d+(\.\d{1,2})?$/)
    .optional()
    .default("0"),
  sources: z.array(
    z.object({
      budgetId: z.string().transform((s) => BigInt(s)),
      deductAmount: z.string().regex(/^\d+(\.\d{1,2})?$/),
    })
  ),
  version: z.number().int().positive(),
});

const disableSchema = z.object({ version: z.number().int().positive() });

const createSchema = z.object({
  name: z.string().trim().min(1),
  accountType: accountTypeSchema.default("bank"),
});

export async function list(req: AuthedRequest, res: Response): Promise<void> {
  const [accounts, disabledAccounts] = await Promise.all([
    accountService.listAccountsWithAllocations(req.userId),
    disableService.listDisabledAccounts(req.userId),
  ]);
  res.json({ accounts, disabledAccounts });
}

export async function blockers(req: AuthedRequest, res: Response): Promise<void> {
  res.json(await disableService.getAccountBlockers(req.userId, BigInt(req.params.id)));
}

export async function disable(req: AuthedRequest, res: Response): Promise<void> {
  const body = disableSchema.parse(req.body);
  await disableService.disableAccount(req.userId, BigInt(req.params.id), body.version);
  res.json({ ok: true });
}

export async function enable(req: AuthedRequest, res: Response): Promise<void> {
  await disableService.enableAccount(req.userId, BigInt(req.params.id));
  res.json({ ok: true });
}

export async function update(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const accountId = BigInt(req.params.id);
  const body = updateSchema.parse(req.body);
  const result = await accountService.updateAccount(req.userId, accountId, body);
  res.json({ account: result });
}

export async function reallocate(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const accountId = BigInt(req.params.id);
  const body = reallocateSchema.parse(req.body);
  await accountService.reallocateAllocation(req.userId, accountId, {
    targetBudgetId: body.targetBudgetId,
    targetNewAmount: body.targetNewAmount,
    unallocatedDeductAmount: body.unallocatedDeductAmount,
    sources: body.sources.map((s) => ({
      budgetId: s.budgetId,
      deductAmount: s.deductAmount,
    })),
    version: body.version,
  });
  res.json({ success: true });
}

export async function create(
  req: AuthedRequest,
  res: Response
): Promise<void> {
  const body = createSchema.parse(req.body);
  const result = await accountCreateService.createAccount(
    req.userId,
    body.name,
    body.accountType
  );
  res.status(201).json({ account: result });
}
