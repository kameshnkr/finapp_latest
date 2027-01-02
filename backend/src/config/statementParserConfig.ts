/** User id → ids of that user's accounts whose statements always go to the LLM. */
export type ForcedLlmAccounts = ReadonlyMap<string, ReadonlySet<string>>;

/**
 * Reads {"<userid>":["<accountid>"]}. A mistake is logged and ignored, so that
 * a typo in this testing aid can't stop the server.
 */
export function parseForcedLlmAccounts(raw: string | undefined): ForcedLlmAccounts {
  const accounts = new Map<string, Set<string>>();
  if (!raw?.trim()) return accounts;

  const ignored = (reason: string) =>
    console.warn(`[config] FORCED_LLM_STATEMENT_PARSER_ACCOUNTS ignored: ${reason}`);
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    ignored("not valid JSON");
    return accounts;
  }
  // Ids without quotes are too big for a JavaScript number and would change.
  const isValid =
    typeof parsed === "object" && parsed !== null && !Array.isArray(parsed) &&
    Object.values(parsed).every((ids) => Array.isArray(ids) && ids.every((id) => typeof id === "string"));
  if (!isValid) {
    ignored('expected {"<userid>":["<accountid>"]}, with every id in quotes');
    return accounts;
  }
  for (const [userId, ids] of Object.entries(parsed as Record<string, string[]>)) {
    accounts.set(userId.trim(), new Set(ids.map((id) => id.trim())));
  }
  return accounts;
}

/** "a, b" → ["a", "b"] */
export function parseIdList(raw: string | undefined): string[] {
  return (raw ?? "").split(",").map((id) => id.trim()).filter(Boolean);
}
