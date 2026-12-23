// The OpenAPI schema of GET /planner/days/{day}, pinned to the contract's `DaySummary`.
import { DaySummary } from "@hardness/contracts/planner";
import type { z } from "@hono/zod-openapi";

import { expectSame, type Same } from "./schemas.ts";

export const DaySummarySchema = DaySummary;
expectSame<Same<z.infer<typeof DaySummarySchema>, DaySummary>>();
