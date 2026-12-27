// The change sets' area (RFC 0018): their routes, and the start that settles the ones a stop cut off.
import { changesErrors, changesRoutes } from "@hardness/adapters/http";
import type { AreaFactory } from "./index.ts";

export const changesArea: AreaFactory = (m) => {
  let settling: Promise<unknown> = Promise.resolve();
  return {
    id: "changes",
    routes: changesRoutes({ changes: m.changes }),
    loops: [{ name: "change sets", start: () => void (settling = m.changes.recover().catch((error: unknown) => console.error("could not settle the change sets", error))), stop: () => {}, settled: () => settling }],
    onError: changesErrors,
  };
};
