import { createCipheriv, createDecipheriv, randomBytes } from "crypto";
import { env } from "../config/env.js";

/**
 * Reversible encryption for secrets we must be able to read back (AES-256-GCM).
 * `context` is authenticated but not stored: a ciphertext copied onto another
 * row will fail to decrypt.
 */

const VERSION = "v1";

export function isSecretBoxConfigured(): boolean {
  return /^[0-9a-f]{64}$/i.test(env.statementPasswordKey);
}

function key(): Buffer {
  if (!isSecretBoxConfigured()) {
    throw new Error("STATEMENT_PASSWORD_KEY must be 64 hex characters");
  }
  return Buffer.from(env.statementPasswordKey, "hex");
}

export function encryptSecret(plain: string, context: string): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key(), iv);
  cipher.setAAD(Buffer.from(context));
  const data = Buffer.concat([cipher.update(plain, "utf8"), cipher.final()]);
  return [VERSION, iv, cipher.getAuthTag(), data]
    .map((part) => (typeof part === "string" ? part : part.toString("base64")))
    .join(":");
}

export function decryptSecret(payload: string, context: string): string {
  const [version, iv, tag, data] = payload.split(":");
  if (version !== VERSION || !iv || !tag || data === undefined) {
    throw new Error("Unrecognised secret format");
  }
  const decipher = createDecipheriv("aes-256-gcm", key(), Buffer.from(iv, "base64"), {
    authTagLength: 16,
  });
  decipher.setAAD(Buffer.from(context));
  decipher.setAuthTag(Buffer.from(tag, "base64"));
  return Buffer.concat([
    decipher.update(Buffer.from(data, "base64")),
    decipher.final(),
  ]).toString("utf8");
}
