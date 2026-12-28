// OpenAPI route definitions of the change sets (RFC 0018). There is no route that proposes one: a session does, through the machine's MCP server.
import { ApplyChangesInput, ChangeRow, ChangeSet, ChangesQuery } from "@hardness/contracts";
import { createRoute, z } from "@hono/zod-openapi";

import { errorResponses, jsonBody, jsonContent } from "../../openapi/schemas.ts";

const TAGS = ["Changes"];

export const ChangeRowSchema = z.discriminatedUnion("kind", ChangeRow.options).openapi("ChangeRow");
export const ChangeSetSchema = z.object({ ...ChangeSet.shape, rows: z.array(ChangeRowSchema) }).openapi("ChangeSet");
const ApplyChangesInputSchema = z.object(ApplyChangesInput.shape).strict().openapi("ApplyChangesInput");

const ChangeSetParams = z.object({ id: z.string().openapi({ param: { name: "id", in: "path" }, description: "The change set's id" }) });

export const listChangesRoute = createRoute({
  operationId: "listChanges",
  method: "get",
  path: "/changes",
  tags: TAGS,
  summary: "What sessions propose for your tickets",
  description:
    "A change set is what a session and a person agreed on about tickets: new texts, new tickets, comments, moves in Jira, an archive, an answer to a gate. It is one card, and nothing of it is written before `POST /changes/{id}/apply`. " +
    "Newest first, 100 at most: the ones that wait for a person (`open`, `applying`, `partial`), or `state=all`. `session` keeps one session's. `changes.changed` on the stream says when to read one again. A set is kept for 90 days after it was decided.",
  request: { query: z.object(ChangesQuery.shape) },
  responses: { 200: jsonContent(z.object({ sets: z.array(ChangeSetSchema) }), "The change sets"), ...errorResponses(400) },
});

export const readChangesRoute = createRoute({
  operationId: "getChanges",
  method: "get",
  path: "/changes/{id}",
  tags: TAGS,
  summary: "One change set",
  request: { params: ChangeSetParams },
  responses: { 200: jsonContent(ChangeSetSchema, "The change set"), ...errorResponses(404) },
});

export const applyChangesRoute = createRoute({
  operationId: "applyChanges",
  method: "post",
  path: "/changes/{id}/apply",
  tags: TAGS,
  summary: "Apply the ticked rows",
  description:
    "A person's click. `hash` is the one of the card that was shown: another one is 409 `changes_moved` with `current`, and nothing is sent. Every ticked row is looked at again before the first write: when a text, a status, a column or a gate is not what the row was written against, the answer is 409 `changes_stale` with `current`, whose rows say which, and nothing is sent. " +
    "Then the rows run in order: edits, new tickets, comments, moves, archives, and last the answer to a gate. A row that fails stops the ones after it (`held`), and the set is `partial`: apply it again with the same `hash` to do what is left. A row that was sent and whose answer never came is `unknown`, and is never sent again. A row that is not ticked is `skipped`, and cannot be applied later. " +
    "A set that was applied answers itself again. 409 `changes_closed`: it was dismissed or replaced. 409 `changes_busy`: it is being applied. 400 `changes_invalid`: the ticked rows cannot go without the others.",
  request: { params: ChangeSetParams, ...jsonBody(ApplyChangesInputSchema) },
  responses: { 200: jsonContent(ChangeSetSchema, "The change set, with what became of each row"), ...errorResponses(400, 404, 409, 422, 429, 502) },
});

export const dismissChangesRoute = createRoute({
  operationId: "dismissChanges",
  method: "post",
  path: "/changes/{id}/dismiss",
  tags: TAGS,
  summary: "Put a change set away",
  description: "What it did already stays done, and it then reads as `applied`. 409 `changes_closed` for one that is over, `changes_busy` for one that is being applied.",
  request: { params: ChangeSetParams },
  responses: { 200: jsonContent(ChangeSetSchema, "The change set"), ...errorResponses(404, 409) },
});
