/**
 * All static statement parsers, tried in this order. Whatever they can't read
 * goes to the LLM.
 *
 * Parser ids (for DISABLE_STATIC_PARSER_IDS):
 *   axis_statement_parser_v1   Axis Bank
 *   hdfc_statement_parser_v1   HDFC Bank
 *
 * To add a bank: write its parser in this folder and add it to the list below.
 */

import { verifyStatement, type PageExtraction } from "../statementVerification.js";
import { isAxisBankPage, parseAxisBankPage } from "./axisBankParser.js";
import { isHdfcBankStatement, parseHdfcBankStatement } from "./hdfcBankParser.js";
import type { StatementParser } from "./statementParser.js";

const axis: StatementParser = {
  id: "axis_statement_parser_v1",
  matches: (pageTexts) => isAxisBankPage(pageTexts[0] ?? ""),
  // Page by page: a page with dates but no rows was not understood.
  parse: (pageTexts) =>
    pageTexts.map((text) => {
      try {
        const result = parseAxisBankPage(text);
        const hasDates = /\d{2}-\d{2}-\d{4}/.test(text);
        return result.transactions.length > 0 || !hasDates ? result : null;
      } catch {
        return null;
      }
    }),
  mustVerify: false,
};

const hdfc: StatementParser = {
  id: "hdfc_statement_parser_v1",
  matches: isHdfcBankStatement,
  parse: parseHdfcBankStatement,
  mustVerify: true,
};

export const STATEMENT_PARSERS: readonly StatementParser[] = [axis, hdfc];

export type StaticParseResult = {
  /** null = no parser could read it. */
  parserId: string | null;
  /** One entry per page; null = this page needs the LLM. */
  pages: (PageExtraction | null)[];
};

/** Tries every enabled parser and returns the first usable result. */
export function runStaticParsers(
  pageTexts: string[],
  disabledIds: readonly string[] = [],
  log: (message: string) => void = () => {}
): StaticParseResult {
  for (const parser of STATEMENT_PARSERS) {
    if (disabledIds.includes(parser.id)) {
      log(`${parser.id}: disabled`);
      continue;
    }
    try {
      if (!parser.matches(pageTexts)) continue;

      const pages = parser.parse(pageTexts);
      const { status, rows, issues } = verifyStatement(pages.filter((p) => p !== null));
      // Another bank's statement can look like a match, but then no rows are found.
      // A statement without any transactions is fine if its balances agree.
      const usable = status === "VERIFIED" || (rows.length > 0 && !parser.mustVerify);
      if (usable) {
        log(`${parser.id}: used, ${rows.length} transactions`);
        return { parserId: parser.id, pages };
      }
      log(`${parser.id}: not used, ${rows.length} transactions, ${status}` + issues.map((i) => `\n  - ${i.message}`).join(""));
    } catch (err) {
      log(`${parser.id}: not used, ${err instanceof Error ? err.message : err}`);
    }
  }
  return { parserId: null, pages: pageTexts.map(() => null) };
}
