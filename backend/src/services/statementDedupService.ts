import { createHash } from "crypto";
import type { Pool, PoolClient } from "pg";
import * as accountRepo from "../repositories/accountRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import type {
  LegacyFingerprintUpgrade,
  StatementDraftItem,
} from "../repositories/transactionRepository.js";
import { assertEnabled, HttpError } from "../utils/errors.js";

type Db = Pool | PoolClient;

export const FINGERPRINT_PREFIX = "v2:";

/** Descriptions of entries the app creates itself; never a bank transaction. */
export const BALANCE_ADJUSTMENT_DESC = "Balance adjustment";
export const ACCOUNT_RECONCILIATION_DESC = "Account balance reconciliation";

const sha256 = (raw: string) => createHash("sha256").update(raw).digest("hex");

/**
 * Identity of a statement row: account, date, amount, type, the balance after
 * it, and its occurrence number (1st, 2nd... row in this statement for which
 * all of those are equal). The description is deliberately left out, because an
 * LLM does not reproduce text reliably.
 *
 * `items` must be oldest first, so that the numbering is repeatable.
 */
export function assignFingerprints(
  accountId: bigint,
  items: Omit<StatementDraftItem, "fingerprint">[]
): StatementDraftItem[] {
  const seen = new Map<string, number>();
  return items.map((item) => {
    const key = [
      accountId,
      item.transactionDate,
      item.amount,
      item.direction,
      item.balanceAfter ?? "no-balance",
    ].join("|");
    const occurrence = (seen.get(key) ?? 0) + 1;
    seen.set(key, occurrence);
    return { ...item, fingerprint: FINGERPRINT_PREFIX + sha256(`${key}|${occurrence}`) };
  });
}

/** Fingerprint of an app-created adjustment entry, which has no statement row. */
export function adjustmentFingerprint(
  accountId: bigint,
  date: string,
  amount: string,
  description: string,
  type: "CREDIT" | "DEBIT"
): string {
  const normDesc = description.toLowerCase().replace(/\s+/g, "");
  return sha256(`${accountId}|${date}|${amount}|${normDesc}|${type}`);
}

export type DedupResult = {
  newItems: StatementDraftItem[];
  skippedItems: StatementDraftItem[];
  /** Already-imported rows to move to the new fingerprint when saving. */
  legacyUpgrades: LegacyFingerprintUpgrade[];
};

export async function splitNewAndExisting(
  db: Db,
  userId: bigint,
  accountId: bigint,
  items: StatementDraftItem[]
): Promise<DedupResult> {
  const existing = await txRepo.findExistingFingerprints(
    db,
    items.map((i) => i.fingerprint),
    userId
  );
  const unmatched = items.filter((i) => !existing.has(i.fingerprint));
  const legacyUpgrades = await matchLegacyRows(db, userId, accountId, unmatched);
  const upgraded = new Set(legacyUpgrades.map((u) => u.fingerprint));

  const isNew = (i: StatementDraftItem) =>
    !existing.has(i.fingerprint) && !upgraded.has(i.fingerprint);
  return {
    newItems: items.filter(isNew),
    skippedItems: items.filter((i) => !isNew(i)),
    legacyUpgrades,
  };
}

/**
 * Rows imported before the balance-based fingerprint have no stored balance, so
 * they are paired one-to-one by date, amount and direction instead.
 *
 * Safe to delete (with findLegacyStatementRows and upgradeLegacyFingerprints)
 * once nobody needs to re-upload a statement first imported in the old format.
 */
async function matchLegacyRows(
  db: Db,
  userId: bigint,
  accountId: bigint,
  unmatched: StatementDraftItem[]
): Promise<LegacyFingerprintUpgrade[]> {
  if (unmatched.length === 0) return [];
  const dates = unmatched.map((i) => i.transactionDate).sort();
  const legacyRows = await txRepo.findLegacyStatementRows(db, {
    userId,
    accountId,
    from: dates[0]!,
    to: dates.at(-1)!,
    currentPrefix: FINGERPRINT_PREFIX,
    excludeDescriptions: [BALANCE_ADJUSTMENT_DESC, ACCOUNT_RECONCILIATION_DESC],
  });

  const available = new Map<string, string[]>();
  for (const row of legacyRows) {
    const key = `${row.transaction_date}|${row.amount}|${row.direction}`;
    available.set(key, [...(available.get(key) ?? []), row.id]);
  }
  return unmatched.flatMap((item) => {
    const key = `${item.transactionDate}|${item.amount}|${item.direction}`;
    const id = available.get(key)?.shift();
    return id === undefined
      ? []
      : [{ id, fingerprint: item.fingerprint, balanceAfter: item.balanceAfter }];
  });
}

/**
 * Call inside a DB transaction. Returns the number of drafts inserted. Holds the
 * account, so it can't be disabled while drafts are being added to it.
 */
export async function saveStatementRows(
  client: PoolClient,
  userId: bigint,
  accountId: bigint,
  newItems: StatementDraftItem[],
  legacyUpgrades: LegacyFingerprintUpgrade[]
): Promise<number> {
  const account = await accountRepo.lockAccountForUser(client, userId, accountId);
  if (!account) throw new HttpError(404, "Account not found");
  assertEnabled(account);
  await txRepo.upgradeLegacyFingerprints(client, userId, legacyUpgrades, FINGERPRINT_PREFIX);
  return txRepo.insertStatementDrafts(client, userId, accountId, newItems);
}
