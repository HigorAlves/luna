/** What one agent may ask in a minute, and how much of it may reach Jira or GitHub. */
export const CALLS_A_MINUTE = 120;
export const OUTSIDE_CALLS_A_MINUTE = 20;

const MINUTE_MS = 60_000;

/** How often each agent may ask. The clock is the caller's. */
export class ToolRate {
  private readonly calls = new Map<string, Array<{ at: number; outside: boolean }>>();

  /** Whether `who` may ask now; counted when it may. */
  take(who: string, outside: boolean, now: number): boolean {
    for (const [name, calls] of this.calls) {
      const recent = calls.filter((c) => now - c.at < MINUTE_MS);
      if (recent.length > 0) this.calls.set(name, recent);
      else this.calls.delete(name);
    }
    const mine = this.calls.get(who) ?? [];
    if (mine.length >= CALLS_A_MINUTE || (outside && mine.filter((c) => c.outside).length >= OUTSIDE_CALLS_A_MINUTE)) return false;
    this.calls.set(who, [...mine, { at: now, outside }]);
    return true;
  }
}
