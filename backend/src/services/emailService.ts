import { env } from "../config/env.js";

const BREVO_URL = "https://api.brevo.com/v3/smtp/email";
const TIMEOUT_MS = 10_000;

/** Throws when Brevo doesn't accept the email. */
export async function sendOtpEmail(to: string, otp: string, validMinutes: number): Promise<void> {
  const note = `It works once and is valid for ${validMinutes} minutes. If you did not ask for it, ignore this email.`;
  const res = await fetch(BREVO_URL, {
    method: "POST",
    headers: {
      accept: "application/json",
      "content-type": "application/json",
      "api-key": env.brevoApiKey,
    },
    body: JSON.stringify({
      sender: { name: "Finapp", email: env.brevoSenderEmail },
      to: [{ email: to }],
      subject: "Your Finapp OTP",
      htmlContent:
        `<html><body style="font-family:Arial,sans-serif;color:#111827">` +
        `<p>Your OTP to log in to Finapp:</p>` +
        `<p style="font-size:28px;font-weight:bold;letter-spacing:4px">${otp}</p>` +
        `<p>${note}</p></body></html>`,
      textContent: `Your OTP to log in to Finapp: ${otp}\n\n${note}`,
    }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!res.ok) {
    throw new Error(`Brevo ${res.status}: ${(await res.text()).slice(0, 300)}`);
  }
}
