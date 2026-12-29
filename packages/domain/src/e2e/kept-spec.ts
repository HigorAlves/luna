// A spec that a card keeps from its last browser run (RFC 0020) is named by a number: the place of its scenario in the plan. A plan that changed
// since can give that number to another scenario. The spec is still that scenario's when its text has the scenario's title as a whole string,
// which is how the QA agent writes the title of the test. Pure.

/** Whether `text` has `title` as one whole string of the code, in double quotes, single quotes or a template. */
export function specNamesScenario(text: string, title: string): boolean {
  if (!title) return false;
  const inner = JSON.stringify(title).slice(1, -1);
  return [JSON.stringify(title), `'${inner.replace(/\\"/g, '"').replace(/'/g, "\\'")}'`, `\`${inner.replace(/\\"/g, '"').replace(/`/g, "\\`")}\``].some((literal) => text.includes(literal));
}
