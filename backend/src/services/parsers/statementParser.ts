import type { PageExtraction } from "../statementVerification.js";

/** The uploaded PDF, for parsers that need more than its text. */
export type StatementFile = { path: string; password?: string };

/** One entry per page; null = this page needs the LLM. */
export type ParsedPages = (PageExtraction | null)[];

/** One bank's statement format, read by fixed rules instead of the LLM. */
export type StatementParser = {
  /** Used in DISABLE_STATIC_PARSER_IDS and the logs, so never change or reuse one. */
  id: string;
  /**
   * Whether the statement looks like this bank's. Use the layout, not just the
   * bank's name: payments to and from other banks mention them too.
   */
  matches(pageTexts: string[]): boolean;
  parse(pageTexts: string[], file: StatementFile): ParsedPages | Promise<ParsedPages>;
  /** Only accept a result that agrees with the balances and totals printed. */
  mustVerify: boolean;
};
