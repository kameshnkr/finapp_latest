import type { AccountType, BudgetTemplate, ResetSchedule } from "../types/domain.js";

type DefaultCategory = {
  name: string;
  categoryType: "fixed" | "variable";
  /** false = not created, only recommended in the budget's details. */
  active: boolean;
};

type DefaultBudget = {
  name: string;
  template: BudgetTemplate | null;
  resetSchedule: ResetSchedule | null;
  categories: DefaultCategory[];
};

const variable = (name: string): DefaultCategory => ({ name, categoryType: "variable", active: true });
const fixed = (name: string): DefaultCategory => ({ name, categoryType: "fixed", active: true });
const recommended = (c: DefaultCategory): DefaultCategory => ({ ...c, active: false });

const MONTHLY_CATEGORIES: DefaultCategory[] = [
  fixed("House EMI"),
  recommended(fixed("House Rent")),
  variable("Groceries"),
  variable("Electricity"),
  recommended(variable("Water")),
  recommended(variable("Gas")),
  recommended(variable("Milk")),
  recommended(fixed("Internet & Mobile")),
  variable("Eat Out"),
  variable("Transportation"),
  recommended(variable("Healthcare")),
  variable("Shopping"),
  recommended(variable("Entertainment")),
  recommended(variable("Personal Care")),
  fixed("Subscriptions"),
  recommended(variable("Donations")),
  variable("Others"),
];

/** What a new user starts with, in the order it is shown. */
export const DEFAULT_BUDGETS: DefaultBudget[] = [
  {
    name: "Monthly Budget",
    template: "monthly",
    resetSchedule: { type: "every_month_on_date", date: 1, is_last_day_of_month: false },
    categories: MONTHLY_CATEGORIES,
  },
  { name: "Emergency Fund", template: null, resetSchedule: null, categories: [variable("General")] },
  { name: "Savings Fund", template: null, resetSchedule: null, categories: [variable("General")] },
  {
    name: "Travel Budget",
    template: null,
    resetSchedule: null,
    categories: [
      "Transportation", "Accommodation", "Food", "Activities & Sightseeing", "Shopping", "Others",
    ].map(variable),
  },
  {
    name: "Home Purchase Budget",
    template: null,
    resetSchedule: null,
    categories: [
      "Property Cost", "Registration & Legal", "Interiors", "Furniture & Appliances",
      "Repairs & Renovation", "Others",
    ].map(variable),
  },
];

export const DEFAULT_ACCOUNTS: { name: string; accountType: AccountType }[] = [
  { name: "HDFC Account", accountType: "bank" },
  { name: "Axis Account", accountType: "bank" },
  { name: "Cash Wallet", accountType: "cash" },
];

/** Default categories a budget doesn't have (any more), to offer adding them. */
export function recommendedCategories(
  template: BudgetTemplate | null,
  existingNames: string[]
): { name: string; categoryType: string }[] {
  if (template !== "monthly") return [];
  const existing = new Set(existingNames.map((n) => n.trim().toLowerCase()));
  return MONTHLY_CATEGORIES.filter((c) => !existing.has(c.name.toLowerCase())).map(
    ({ name, categoryType }) => ({ name, categoryType })
  );
}
