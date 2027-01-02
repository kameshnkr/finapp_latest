import { createHash, randomInt, timingSafeEqual } from "crypto";
import { pool } from "../db/pool.js";
import { env } from "../config/env.js";
import * as otpRepo from "../repositories/loginOtpRepository.js";
import * as userRepo from "../repositories/userRepository.js";
import * as sessionRepo from "../repositories/sessionRepository.js";
import { ensureDefaultDataForUser } from "./bootstrapService.js";
import { sendOtpEmail } from "./emailService.js";
import { HttpError } from "../utils/errors.js";
import { hourlyLimit } from "../utils/hourlyLimit.js";

const LIMITS: otpRepo.OtpLimits = { validMinutes: 10, resendSeconds: 30, maxPerHour: 5 };
const MAX_ATTEMPTS = 5;
const allowIp = hourlyLimit(20);

const hashOtp = (email: string, otp: string) =>
  createHash("sha256").update(`${email}:${otp}`).digest("hex");

/** `email` must be trimmed and lower case, here and in `login`. */
export async function sendOtp(email: string, ip: string): Promise<void> {
  if (env.useStaticOtp) return;

  if (!allowIp(ip)) throw new HttpError(429, "Too many OTPs. Try again after an hour.");
  const otp = randomInt(0, 1_000_000).toString().padStart(6, "0");
  const hash = hashOtp(email, otp);
  if (!(await otpRepo.saveOtp(pool, email, hash, LIMITS))) {
    const wait = await otpRepo.secondsUntilResend(pool, email, LIMITS.resendSeconds);
    throw new HttpError(
      429,
      wait > 0
        ? `Wait ${wait} seconds to get a new OTP.`
        : "Too many OTPs. Try again after an hour."
    );
  }
  try {
    await sendOtpEmail(email, otp, LIMITS.validMinutes);
  } catch (e) {
    console.error("OTP email failed:", e instanceof Error ? e.message : e);
    await otpRepo.undoSend(pool, email, hash);
    throw new HttpError(502, "Could not send the OTP. Please try again.");
  }
}

async function checkOtp(email: string, otp: string): Promise<void> {
  if (env.useStaticOtp) {
    if (otp !== env.staticOtp) throw new HttpError(401, "Wrong OTP");
    return;
  }
  const saved = await otpRepo.useAttempt(pool, email, MAX_ATTEMPTS);
  if (!saved) throw new HttpError(401, "This OTP no longer works. Resend OTP.");
  const hash = hashOtp(email, otp);
  if (!timingSafeEqual(Buffer.from(hash), Buffer.from(saved.otp_hash))) {
    throw new HttpError(
      401,
      saved.attempts >= MAX_ATTEMPTS ? "Too many wrong tries. Resend OTP." : "Wrong OTP"
    );
  }
  if (!(await otpRepo.consumeOtp(pool, email, hash))) {
    throw new HttpError(401, "This OTP no longer works. Resend OTP.");
  }
}

export async function login(
  email: string,
  otp: string
): Promise<{ token: string; userId: bigint; email: string; createdDefaults: boolean }> {
  await checkOtp(email, otp);
  let user = await userRepo.findUserByEmail(pool, email);
  if (!user) {
    user = await userRepo.createUser(pool, email);
  }
  const createdDefaults = await ensureDefaultDataForUser(user.id);
  const session = await sessionRepo.createSession(pool, user.id);
  return { token: session.token, userId: user.id, email: user.email, createdDefaults };
}

export async function logout(token: string): Promise<void> {
  await sessionRepo.deleteSessionByToken(pool, token);
}
