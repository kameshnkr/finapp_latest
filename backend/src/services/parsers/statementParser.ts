import type { PageExtraction } from "../statementVerification.js";

/** One bank's statement format, read by fixed rules instead of the LLM. */
export type StatementParser = {
  /** Used in DISABLE_STATIC_PARSER_IDS and the logs, so never change or reuse one. */
  id: string;
  /**
   * Whether the statement looks like this bank's. Use the layout, not just the
   * bank's name: payments to and from other banks mention them too.
   */
  matches(pageTexts: string[]): boolean;
  /** One entry per page; null = this page needs the LLM. */
  parse(pageTexts: string[]): (PageExtraction | null)[];
  /** Only accept a result that agrees with the balances and totals printed. */
  mustVerify: boolean;
};
