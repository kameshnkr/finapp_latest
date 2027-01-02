import type { Request, Response } from "express";
import { z } from "zod";
import type { AuthedRequest } from "../middleware/authMiddleware.js";
import * as authService from "../services/authService.js";
import * as userRepo from "../repositories/userRepository.js";
import { pool } from "../db/pool.js";

const emailSchema = z.string().trim().toLowerCase().email().max(254);
const sendOtpSchema = z.object({ email: emailSchema });
const loginSchema = z.object({ email: emailSchema, otp: z.string().trim().min(1).max(20) });

export async function sendOtp(req: Request, res: Response): Promise<void> {
  const { email } = sendOtpSchema.parse(req.body);
  await authService.sendOtp(email, req.ip ?? "");
  res.status(204).end();
}

export async function login(req: Request, res: Response): Promise<void> {
  const body = loginSchema.parse(req.body);
  const result = await authService.login(body.email, body.otp);
  res.json({
    token: result.token,
    user: { id: result.userId.toString(), email: result.email },
    // The app then explains where these budgets and accounts come from
    createdDefaults: result.createdDefaults,
  });
}

export async function logout(req: AuthedRequest, res: Response): Promise<void> {
  await authService.logout(req.sessionToken);
  res.status(204).end();
}

export async function me(req: AuthedRequest, res: Response): Promise<void> {
  const user = await userRepo.findUserById(pool, req.userId);
  if (!user) {
    res.status(404).json({ error: "User not found" });
    return;
  }
  res.json({ id: user.id.toString(), email: user.email });
}
