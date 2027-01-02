import { readFile } from "fs/promises";
import { getDocument } from "pdfjs-dist/legacy/build/pdf.mjs";
import type { StatementFile } from "./statementParser.js";

/** A piece of text and the middle of it, measured from the left of the page. */
export type PositionedText = { text: string; centerX: number };

/**
 * The texts of one page with their position, for what plain text can't tell:
 * in which column an amount is printed.
 */
export async function readPositionedTexts(file: StatementFile, pageNum: number): Promise<PositionedText[]> {
  const loading = getDocument({
    data: new Uint8Array(await readFile(file.path)),
    password: file.password,
    verbosity: 0,
  });
  try {
    const page = await (await loading.promise).getPage(pageNum);
    const { items } = await page.getTextContent();
    return items.flatMap((item) =>
      "str" in item && item.str.trim()
        ? [{ text: item.str.trim(), centerX: item.transform[4] + item.width / 2 }]
        : []
    );
  } finally {
    await loading.destroy();
  }
}
