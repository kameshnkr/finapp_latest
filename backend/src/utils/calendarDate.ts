import { USER_TIMEZONE_OFFSET_MS } from "../config/constants.js";
import type { ResetSchedule } from "../types/domain.js";

/**
 * A calendar day as "YYYY-MM-DD", the same form pg DATE columns are read in
 * (see pool.ts). Plain string comparison gives date order.
 */
export type CalendarDate = string;

const DAY_MS = 24 * 60 * 60 * 1000;

function fromUtcMs(ms: number): CalendarDate {
  return new Date(ms).toISOString().slice(0, 10);
}

/** Today in the user's timezone (IST). */
export function todayForUser(now: Date = new Date()): CalendarDate {
  return fromUtcMs(now.getTime() + USER_TIMEZONE_OFFSET_MS);
}

export function addDays(date: CalendarDate, days: number): CalendarDate {
  return fromUtcMs(Date.parse(`${date}T00:00:00Z`) + days * DAY_MS);
}

/** Midnight IST at the start of the day, as a UTC ISO timestamp. */
export function startOfDayIso(date: CalendarDate): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) - USER_TIMEZONE_OFFSET_MS).toISOString();
}

/** The reset day in a month. `month` is 0-based and may run past either end of the year. */
function resetDateInMonth(schedule: ResetSchedule, year: number, month: number): CalendarDate {
  return schedule.is_last_day_of_month
    ? fromUtcMs(Date.UTC(year, month + 1, 0))
    : fromUtcMs(Date.UTC(year, month, schedule.date!));
}

/** The first reset day strictly after `date`. */
export function nextResetDate(schedule: ResetSchedule, date: CalendarDate): CalendarDate {
  const year = Number(date.slice(0, 4));
  const month = Number(date.slice(5, 7)) - 1;
  const thisMonth = resetDateInMonth(schedule, year, month);
  return thisMonth > date ? thisMonth : resetDateInMonth(schedule, year, month + 1);
}

/** The most recent reset day on or before `date`. */
export function latestResetDate(schedule: ResetSchedule, date: CalendarDate): CalendarDate {
  const year = Number(date.slice(0, 4));
  const month = Number(date.slice(5, 7)) - 1;
  const thisMonth = resetDateInMonth(schedule, year, month);
  return thisMonth <= date ? thisMonth : resetDateInMonth(schedule, year, month - 1);
}
