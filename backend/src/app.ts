import express from "express";
import cors from "cors";
import type { CorsOptions } from "cors";
import { env } from "./config/env.js";
import { errorHandler } from "./middleware/errorHandler.js";
import { authRouter } from "./routes/authRoutes.js";
import { accountRouter } from "./routes/accountRoutes.js";
import { budgetRouter } from "./routes/budgetRoutes.js";
import { transactionRouter } from "./routes/transactionRoutes.js";
import { statementRouter } from "./routes/statementRoutes.js";
import { bankingReallocationRouter } from "./routes/bankingReallocationRoutes.js";
import { investmentsPotRouter } from "./routes/investmentsPotRoutes.js";
import { investmentsAccountRouter } from "./routes/investmentsAccountRoutes.js";
import { investmentsAssetRouter } from "./routes/investmentsAssetRoutes.js";
import { investmentsUploadRouter } from "./routes/investmentsUploadRoutes.js";
import { investmentsTradeRouter } from "./routes/investmentsTradeRoutes.js";
import { investmentsPriceRouter } from "./routes/investmentsPriceRoutes.js";
import { investmentsReallocationRouter } from "./routes/investmentsReallocationRoutes.js";

function buildCorsOptions(): CorsOptions {
  const common: CorsOptions = {
    credentials: false,
    allowedHeaders: ["Content-Type", "Authorization"],
    methods: ["GET", "POST", "PATCH", "DELETE", "OPTIONS", "HEAD"],
  };

  if (env.corsOrigin === "*") {
    return { ...common, origin: true };
  }
  const list = env.corsOrigin.split(",").map((s) => s.trim()).filter(Boolean);
  if (list.length > 1) {
    return { ...common, origin: list };
  }
  return { ...common, origin: list[0] ?? true };
}

export function createApp() {
  const app = express();
  // Railway's proxy: without this, every user would share the proxy's IP.
  app.set("trust proxy", 1);

  app.use(cors(buildCorsOptions()));
  app.use(express.json({ limit: "1mb" }));

  app.get("/health", (_req, res) => {
    res.json({ ok: true, version: "v2.0.0" });
  });

  app.use("/api/auth", authRouter);
  app.use("/api/accounts", accountRouter);
  app.use("/api/budgets", budgetRouter);
  app.use("/api/transactions", transactionRouter);
  app.use("/api/statements", statementRouter);

  // New user-controlled, multi-account Budget↔Budget transfer flow (Budget
  // detail screen's "Reallocate Funds" button) — independent of both the
  // existing per-account `/api/budgets/reallocate` (greedy, no user control)
  // and the per-account Accounts-tab reallocation sheet, neither of which
  // this touches. See banking_budget_funds_reallocation.log.
  app.use("/api/banking/reallocation", bankingReallocationRouter);

  // ── Investments (parallel implementation — independent tables/services) ──
  app.use("/api/investments/pots", investmentsPotRouter);
  app.use("/api/investments/accounts", investmentsAccountRouter);
  app.use("/api/investments/assets", investmentsAssetRouter);
  app.use("/api/investments/uploads", investmentsUploadRouter);
  app.use("/api/investments/trades", investmentsTradeRouter);
  app.use("/api/investments/prices", investmentsPriceRouter);
  app.use("/api/investments/reallocation", investmentsReallocationRouter);

  app.use(errorHandler);
  return app;
}
