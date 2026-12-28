/** Adds decimal amount strings exactly (in paise) and returns "123.45". */
export function sumMoney(amounts: Iterable<string>): string {
  let paise = 0;
  for (const a of amounts) paise += Math.round(Number(a) * 100);
  return (paise / 100).toFixed(2);
}

/** a − b for decimal amount strings. */
export function subtractMoney(a: string, b: string): string {
  return ((Math.round(Number(a) * 100) - Math.round(Number(b) * 100)) / 100).toFixed(2);
}

/** The amount, or "0.00" when it is below zero. */
export function atLeastZero(amount: string): string {
  return Number(amount) < 0 ? "0.00" : amount;
}
