export class HttpError extends Error {
  constructor(
    public status: number,
    message: string,
    public code?: string
  ) {
    super(message);
    this.name = "HttpError";
  }
}

/** For a name that is taken, also by something disabled: that can be enabled again. */
export function assertNameFree(existing: { name: string; disabled_at: Date | null } | null): void {
  if (!existing) return;
  throw new HttpError(
    409,
    existing.disabled_at
      ? `${existing.name} is disabled. Enable it to use it again.`
      : `You already have ${existing.name}`
  );
}

/** Nothing disabled can be changed, or get money. */
export function assertEnabled(row: { name: string; disabled_at: Date | null }): void {
  if (row.disabled_at) throw new HttpError(400, `${row.name} is disabled. Enable it first.`);
}

export function assertUserResource<T extends { user_id: bigint } | null>(
  row: T,
  userId: bigint
): asserts row is NonNullable<T> {
  if (!row || row.user_id !== userId) {
    throw new HttpError(404, "Not found");
  }
}
