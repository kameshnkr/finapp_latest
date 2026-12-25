import { readFileSync, statSync } from "fs";
import { PasswordException, PDFParse } from "pdf-parse";
import { env } from "../config/env.js";
import { pool } from "../db/pool.js";
import * as passwordRepo from "../repositories/statementPasswordRepository.js";
import { HttpError } from "../utils/errors.js";
import { decryptSecret, encryptSecret, isSecretBoxConfigured } from "../utils/secretBox.js";

/**
 * How the processing pipeline should read an uploaded PDF.
 * `password` is absent for files that are encrypted only to restrict
 * printing/copying and therefore open without one.
 */
export type PdfAccess = { encrypted: false } | { encrypted: true; password?: string };

export type PdfAccessResult = {
  access: PdfAccess;
  /** Set only when the user asked to remember the password they just typed. */
  passwordSaved?: boolean;
};

type OpenResult = "PLAIN" | "ENCRYPTED" | "LOCKED";

/** Throws for anything other than a password problem (e.g. a corrupt file). */
async function openPdf(bytes: Buffer, password?: string): Promise<OpenResult> {
  // pdf.js takes ownership of the array it is given, so hand it a copy.
  const parser = new PDFParse({ data: new Uint8Array(bytes), password });
  try {
    const { info } = await parser.getInfo();
    return info?.EncryptFilterName ? "ENCRYPTED" : "PLAIN";
  } catch (err) {
    if (err instanceof PasswordException) return "LOCKED";
    throw err;
  } finally {
    await parser.destroy();
  }
}

const secretContext = (userId: bigint, accountId: bigint) =>
  `statement-password:${userId}:${accountId}`;

/** Any failure here just means we ask the user, so it never blocks an upload. */
async function loadSavedPassword(userId: bigint, accountId: bigint): Promise<string | null> {
  try {
    const stored = await passwordRepo.findEncryptedPassword(pool, userId, accountId);
    return stored === null ? null : decryptSecret(stored, secretContext(userId, accountId));
  } catch (err) {
    console.error(`[statement][account:${accountId}] Could not read saved PDF password:`, err);
    return null;
  }
}

async function savePassword(
  userId: bigint,
  accountId: bigint,
  password: string
): Promise<boolean> {
  if (!isSecretBoxConfigured()) {
    console.warn("[statement] PDF password not saved: STATEMENT_PASSWORD_KEY is missing or invalid");
    return false;
  }
  try {
    const encrypted = encryptSecret(password, secretContext(userId, accountId));
    await passwordRepo.upsertEncryptedPassword(pool, userId, accountId, encrypted);
    return true;
  } catch (err) {
    console.error(`[statement][account:${accountId}] Could not save PDF password:`, err);
    return false;
  }
}

/**
 * Works out how to open an uploaded statement: no password first, then the one
 * typed by the user or else the one saved for the account. Throws a 422 with a
 * `PDF_*` code when the user needs to be asked.
 */
export async function resolvePdfAccess(input: {
  filePath: string;
  userId: bigint;
  accountId: bigint;
  password?: string;
  rememberPassword: boolean;
}): Promise<PdfAccessResult> {
  const { filePath, userId, accountId, password, rememberPassword } = input;

  // Oversized files are rejected by the pipeline; don't ask for a password first.
  if (statSync(filePath).size / 1024 > env.maxStatementFileSizeKb) {
    return { access: { encrypted: false } };
  }

  const bytes = readFileSync(filePath);
  // Unreadable for a non-password reason: let the pipeline report it as it always has.
  const initial = await openPdf(bytes).catch((): OpenResult => "PLAIN");
  if (initial === "PLAIN") return { access: { encrypted: false } };
  if (initial === "ENCRYPTED") return { access: { encrypted: true } };

  if (password !== undefined) {
    if ((await openPdf(bytes, password)) === "LOCKED") {
      throw new HttpError(422, "Incorrect PDF password", "PDF_PASSWORD_INCORRECT");
    }
    return {
      access: { encrypted: true, password },
      passwordSaved: rememberPassword
        ? await savePassword(userId, accountId, password)
        : undefined,
    };
  }

  const saved = await loadSavedPassword(userId, accountId);
  if (saved === null) {
    throw new HttpError(422, "This PDF is password-protected", "PDF_PASSWORD_REQUIRED");
  }
  if ((await openPdf(bytes, saved)) === "LOCKED") {
    throw new HttpError(
      422,
      "The saved password did not open this PDF",
      "PDF_SAVED_PASSWORD_INCORRECT"
    );
  }
  return { access: { encrypted: true, password: saved } };
}
