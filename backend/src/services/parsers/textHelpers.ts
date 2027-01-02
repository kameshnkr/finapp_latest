/** "CITY STORE" → "City Store" */
export function toTitleCase(s: string): string {
  return s
    .toLowerCase()
    .replace(/(^|[\s(.&/-])([a-z])/g, (_, before: string, c: string) => before + c.toUpperCase())
    .replace(/\s+/g, " ")
    .trim();
}
