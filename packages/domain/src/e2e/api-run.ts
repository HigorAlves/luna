// When the e2e stage runs for a change with no rendered surface (RFC 0020): the repository names the Swagger page of its app, something starts
// that app, and the plan has a scenario for the browser. The page is a fact a person approved in the settings, never a guess. Pure.

export interface ApiRunFacts {
  /** luna.yaml `verify.e2e.api.docs`: the path of the Swagger page on the started app. */
  docs: string | null;
  /** The machine has an app to open: a start command, a preview or a QA target. With none, the agent would boot a dev script with no services. */
  startable: boolean;
  /** Approved scenarios whose layer is `e2e`, by the plan's own word: a plan with no layers names none. */
  e2eScenarios: number;
}

/** `reason` is what the stage records when it skips; null when the repository is not an API repository at all, so the old reason stands. */
export type ApiRun = { run: true; docs: string } | { run: false; reason: string | null };

export function apiRunOf(facts: ApiRunFacts): ApiRun {
  if (!facts.docs) return { run: false, reason: null };
  if (!facts.startable) return { run: false, reason: "the repository has a Swagger page, but nothing starts its app: set verify.e2e.start, verify.e2e.deploy or a QA target" };
  if (facts.e2eScenarios === 0) return { run: false, reason: "the repository has a Swagger page, but no approved scenario has the layer e2e" };
  return { run: true, docs: facts.docs };
}
