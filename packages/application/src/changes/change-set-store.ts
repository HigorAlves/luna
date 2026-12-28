import type { ChangeSetState } from "@hardness/contracts";
import type { KeptChangeSet } from "@hardness/domain/changes";

/** Where the change sets are kept (RFC 0018). */
export interface ChangeSetStore {
  /** Keeps a new set, in one step with ending the one it replaces: `too_many` when `max` sets of its source wait already, `not_waiting` when the one it
   *  replaces is not the same source's or does not wait any more. */
  add(set: KeptChangeSet, max: number): Promise<"added" | "too_many" | "not_waiting">;
  get(id: string): Promise<KeptChangeSet | null>;
  /** Newest first. */
  list(query: { session?: string; states?: readonly ChangeSetState[]; limit: number }): Promise<KeptChangeSet[]>;
  /** Moves a set that is at `from` to `applying`, for one caller alone; null for every other. */
  take(id: string, from: ChangeSetState): Promise<KeptChangeSet | null>;
  save(set: KeptChangeSet): Promise<void>;
}
