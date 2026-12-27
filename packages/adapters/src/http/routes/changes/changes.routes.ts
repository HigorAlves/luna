// The change sets over HTTP (RFC 0018): what the app shows as a card, and a person's click on it.
import type { Context } from "hono";
import { z } from "zod";

import type { ChangeSets } from "@hardness/application/changes";
import { notFound } from "@hardness/application/tickets";
import { createOpenApiRouter } from "../../openapi/router.ts";
import { jiraFailure } from "../jira/jira.errors.ts";
import { refusalAnswer } from "../preconditions.ts";
import { applyChangesRoute, dismissChangesRoute, listChangesRoute, readChangesRoute } from "./changes.openapi.ts";

/** Ids are UUIDs; anything else cannot exist, so it is a 404 rather than a SQL error. */
const idOf = (id: string): string => {
  if (!z.uuid().safeParse(id).success) throw notFound("proposal");
  return id;
};

export function changesRoutes({ changes }: { changes: Pick<ChangeSets, "apply" | "dismiss" | "get" | "list"> }) {
  const app = createOpenApiRouter();
  app.onError((error, c) => {
    const answer = changesErrors(error, c);
    if (answer) return answer;
    throw error;
  });
  app.openapi(listChangesRoute, async (c) => c.json({ sets: await changes.list(c.req.valid("query")) }, 200));
  app.openapi(readChangesRoute, async (c) => {
    const set = await changes.get(idOf(c.req.valid("param").id));
    if (!set) throw notFound("proposal");
    return c.json(set, 200);
  });
  app.openapi(applyChangesRoute, async (c) => c.json(await changes.apply(idOf(c.req.valid("param").id), c.req.valid("json")), 200));
  app.openapi(dismissChangesRoute, async (c) => c.json(await changes.dismiss(idOf(c.req.valid("param").id)), 200));
  return app;
}

/** The area's own errors. Jira's are answered as its routes answer them: the look before an apply reads Jira. */
export const changesErrors = (error: Error, c: Context): Response | null => refusalAnswer(error, c) ?? jiraFailure(c, error);
