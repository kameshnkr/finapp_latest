/**
 * TEST SCRIPT — email OTP login, through the real HTTP routes. Brevo is faked:
 * no email is sent.
 *
 * Runs against the database in backend/.env with temporary emails that are
 * deleted at the end. Refuses production.
 *
 * Usage: npx tsx src/scripts/emailOtpTest.ts           (email OTP)
 *        npx tsx src/scripts/emailOtpTest.ts static    (fixed OTP)
 */
import type { AddressInfo } from "net";

const STATIC = process.argv[2] === "static";
// Set before env.ts loads; .env doesn't override these.
process.env.ENVIRONMENT = STATIC ? "development" : "production";
process.env.STATIC_OTP = "424242";
process.env.BREVO_API_KEY = "test-key";
process.env.BREVO_SENDER_EMAIL = "sender@phase9.test";

const { pool } = await import("../db/pool.js");
const { createApp } = await import("../app.js");

const TAG = `otp_${Date.now().toString(36)}`;
const mail = (name: string) => `${TAG}_${name}@phase9.test`;
let failed = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  const good = JSON.stringify(actual) === JSON.stringify(expected);
  if (!good) failed++;
  console.log(`  ${good ? "\u2713" : "\u2717"} ${label}`);
  if (!good) console.log(`      expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}

type Sent = { to: string; otp: string; sender: string; key: string };
const sent: Sent[] = [];
let brevoDown = false;
const realFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  if (!String(input).startsWith("https://api.brevo.com/")) return realFetch(input, init);
  if (brevoDown) return new Response('{"code":"unauthorized"}', { status: 401 });
  const body = JSON.parse(String(init!.body));
  sent.push({
    to: body.to[0].email,
    otp: /\b\d{6}\b/.exec(body.textContent)![0],
    sender: body.sender.email,
    key: (init!.headers as Record<string, string>)["api-key"]!,
  });
  return new Response('{"messageId":"1"}', { status: 201 });
};

const logged: string[] = [];
for (const level of ["log", "error"] as const) {
  const real = console[level];
  console[level] = (...args: unknown[]) => {
    logged.push(args.map(String).join(" "));
    real(...args);
  };
}

async function main(): Promise<void> {
  const db = (await pool.query("SELECT current_database() AS name")).rows[0].name as string;
  if (db.includes("prod")) throw new Error(`Refusing to run on ${db}`);

  const server = createApp().listen(0);
  const base = `http://localhost:${(server.address() as AddressInfo).port}/api/auth`;
  let ip = 1;
  const post = async (path: string, body: object, from = `10.0.0.${ip}`) => {
    const r = await realFetch(base + path, {
      method: "POST",
      headers: { "content-type": "application/json", "x-forwarded-for": from },
      body: JSON.stringify(body),
    });
    const text = await r.text();
    return { status: r.status, body: text ? JSON.parse(text) : null };
  };
  const send = (email: string, from?: string) => post("/otp", { email }, from);
  const login = (email: string, otp: string) => post("/login", { email, otp });
  const answer = (r: { status: number; body: { error?: string } | null }) => r.body?.error ?? r.status;
  const wrong = (otp: string) => (otp === "000000" ? "000001" : "000000");
  /** As if the last OTP was sent this long ago. */
  const age = (email: string, interval: string) =>
    pool.query(
      `UPDATE login_otps SET sent_at = sent_at - $2::interval, expires_at = expires_at - $2::interval,
         hour_started_at = hour_started_at - $2::interval WHERE email = $1`,
      [email, interval]
    );
  const last = () => sent[sent.length - 1]!.otp;

  try {
    if (STATIC) {
      console.log("\nFixed OTP");
      const a = mail("a");
      check("send OTP sends nothing", [answer(await send(a)), sent.length], [204, 0]);
      check("and saves nothing", (await pool.query(`SELECT 1 FROM login_otps WHERE email = $1`, [a])).rowCount, 0);
      check("wrong OTP", answer(await login(a, "111111")), "Wrong OTP");
      check("fixed OTP logs in", (await login(a, "424242")).status, 200);
      return;
    }

    console.log("\nLogin");
    const a = mail("a");
    check("OTP is sent", answer(await send(`  ${a.toUpperCase()} `)), 204);
    check("by Brevo, to the email", [sent[0]!.to, sent[0]!.sender, sent[0]!.key], [a, "sender@phase9.test", "test-key"]);
    const row = (await pool.query(`SELECT otp_hash FROM login_otps WHERE email = $1`, [a])).rows[0];
    check("only its hash is saved", row.otp_hash.includes(last()), false);
    check("fixed OTP does not work", answer(await login(a, "424242")), "Wrong OTP");
    const first = await login(a, last());
    check("new user gets in", [first.status, first.body.user.email, first.body.createdDefaults], [200, a, true]);
    const me = await realFetch(`${base}/me`, { headers: { authorization: `Bearer ${first.body.token}` } });
    check("session works", me.status, 200);
    check("OTP works once", answer(await login(a, last())), "This OTP no longer works. Resend OTP.");
    check("no OTP sent to this email", answer(await login(mail("none"), last())), "This OTP no longer works. Resend OTP.");

    console.log("\nResend");
    const b = mail("b");
    await send(b);
    const old = last();
    check("not within 30 seconds", /^Wait (30|29|28) seconds/.test(String(answer(await send(b)))), true);
    check("and nothing is sent", sent.length, 2);
    await age(b, "31 seconds");
    check("after 30 seconds", answer(await send(b)), 204);
    if (old !== last()) check("old OTP stops working", answer(await login(b, old)), "Wrong OTP");
    check("new OTP works", (await login(b, last())).status, 200);

    console.log("\nLimits");
    const c = mail("c");
    await send(c);
    await age(c, "10 minutes");
    check("expires after 10 minutes", answer(await login(c, last())), "This OTP no longer works. Resend OTP.");
    await send(c);
    const tries = [];
    for (let i = 0; i < 5; i++) tries.push(answer(await login(c, wrong(last()))));
    check("5 wrong tries", tries, ["Wrong OTP", "Wrong OTP", "Wrong OTP", "Wrong OTP", "Too many wrong tries. Resend OTP."]);
    check("then the right one is refused too", answer(await login(c, last())), "This OTP no longer works. Resend OTP.");
    const more = [];
    for (let i = 0; i < 4; i++) {
      await age(c, "31 seconds");
      more.push(answer(await send(c)));
    }
    check("5 OTPs an hour per email", more, [204, 204, 204, "Too many OTPs. Try again after an hour."]);
    await age(c, "1 hour");
    check("an hour later", answer(await send(c)), 204);

    const d = mail("d");
    const parallel = await Promise.all(Array.from({ length: 5 }, () => send(d)));
    check("parallel sends: one goes out", parallel.filter((r) => r.status === 204).length, 1);
    const logins = await Promise.all(Array.from({ length: 4 }, () => login(d, last())));
    check("parallel logins: one gets in", logins.filter((r) => r.status === 200).length, 1);

    const before = sent.length;
    for (let i = 0; i < 20; i++) await send(mail(`ip${i}`), "10.9.9.9");
    check("20 an hour per IP", [sent.length - before, answer(await send(mail("ip20"), "10.9.9.9"))], [20, "Too many OTPs. Try again after an hour."]);
    check("other IPs are fine", answer(await send(mail("ip21"), "10.9.9.8")), 204);

    console.log("\nBrevo problems");
    const e = mail("e");
    ip = 2;
    brevoDown = true;
    const down = [];
    for (let i = 0; i < 6; i++) down.push(answer(await send(e)));
    check("says so, and doesn't count", new Set(down).size === 1 && down[0], "Could not send the OTP. Please try again.");
    brevoDown = false;
    check("retry at once", answer(await send(e)), 204);
    check("and log in", (await login(e, last())).status, 200);

    console.log("\nInput and logs");
    check("not an email", (await send("abc")).status, 400);
    check("no OTP", (await login(e, "")).status, 400);
    check("logs have no OTP or user email", logged.filter((l) => l.includes(TAG) || sent.some((s) => l.includes(s.otp))), []);
  } finally {
    server.close();
  }
}

main()
  .catch((e) => {
    failed++;
    console.error(e);
  })
  .finally(async () => {
    await pool.query(`DELETE FROM users WHERE email LIKE $1`, [`${TAG}%`]);
    await pool.query(`DELETE FROM login_otps WHERE email LIKE $1`, [`${TAG}%`]);
    await pool.end();
    console.log(failed ? `\n${failed} FAILED\n` : "\nAll passed\n");
    process.exit(failed ? 1 : 0);
  });
