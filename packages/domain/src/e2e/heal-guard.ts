// What a heal of a Playwright spec may change (RFC 0020): how the spec finds an element and how long it waits, never what it proves.
// The rule reads the two texts, not a syntax tree: each `expect` keeps its matcher and its expected value in the same order (its subject, a
// locator, may change), each test keeps its title, and the spec gets no new way to pass without proving: a skip, an expected failure, `only`,
// a `try` or a `.catch(`. An assertion inside a helper function that the heal rewrites is outside what this sees. Pure.

export type HealJudgement = { ok: true } | { ok: false; reason: string };

/** The text with its comments blanked, and for each character whether it is inside a string, a template or a regular expression. */
function scan(text: string): { code: string; literal: boolean[] } {
  const code = [...text];
  const literal = new Array<boolean>(code.length).fill(false);
  /** The last character of code before `i` that is not a space: what decides whether a `/` starts a regular expression. */
  let last = "";
  for (let i = 0; i < code.length; i++) {
    const c = code[i]!;
    const next = code[i + 1];
    if (c === "/" && (next === "/" || next === "*")) {
      const end = next === "/" ? text.indexOf("\n", i) : text.indexOf("*/", i + 2);
      const stop = end === -1 ? code.length : next === "/" ? end : end + 2;
      for (; i < stop; i++) if (code[i] !== "\n") code[i] = " ";
      i--;
      continue;
    }
    const regex = c === "/" && (last === "" || "(,=:[!&|?{};".includes(last));
    if (c === '"' || c === "'" || c === "`" || regex) {
      let inClass = false;
      literal[i] = true;
      for (i++; i < code.length; i++) {
        literal[i] = true;
        if (code[i] === "\\") literal[++i] = true;
        else if (regex && code[i] === "[") inClass = true;
        else if (regex && code[i] === "]") inClass = false;
        else if (code[i] === c && !inClass) break;
      }
      last = c;
      continue;
    }
    if (!/\s/.test(c)) last = c;
  }
  return { code: code.join(""), literal };
}

type Scanned = ReturnType<typeof scan>;

/** The index of the `)` that closes the `(` at `open`; the end of the text when none does. */
function closing({ code, literal }: Scanned, open: number): number {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if (literal[i]) continue;
    if ("([{".includes(code[i]!)) depth++;
    else if (")]}".includes(code[i]!) && --depth === 0) return i;
  }
  return code.length;
}

/** The text from `from` to `to` with the white space outside its literals gone, so two layouts of one call compare equal. */
const compact = ({ code, literal }: Scanned, from: number, to: number): string => {
  let out = "";
  for (let i = from; i < to; i++) if (literal[i] || !/\s/.test(code[i]!)) out += code[i];
  return out;
};

const skipSpace = (code: string, i: number): number => {
  while (i < code.length && /\s/.test(code[i]!)) i++;
  return i;
};

/** Each assertion in order, as what it proves: `expect`, `expect.soft` or `expect.poll`, then the chain after its subject (`.not.toHaveText("x")`). */
function assertions(s: Scanned): string[] {
  const out: string[] = [];
  const start = /(?<![\w$.])expect((?:\s*\.\s*(?:soft|poll))?)\s*\(/g;
  for (let m = start.exec(s.code); m; m = start.exec(s.code)) {
    if (s.literal[m.index]) continue;
    let i = closing(s, m.index + m[0].length - 1) + 1;
    let chain = "";
    for (;;) {
      const dot = skipSpace(s.code, i);
      const name = /^\.\s*([\w$]+)/.exec(s.code.slice(dot));
      if (!name) break;
      chain += `.${name[1]}`;
      i = dot + name[0].length;
      const open = skipSpace(s.code, i);
      if (s.code[open] !== "(") continue;
      const close = closing(s, open);
      chain += compact(s, open, close + 1);
      i = close + 1;
    }
    out.push(`expect${compact(s, m.index + 6, m.index + 6 + m[1]!.length)}(…)${chain}`);
    start.lastIndex = i;
  }
  return out;
}

/** The title of each `test(...)` and `test.describe(...)` call, in order. */
function titles(s: Scanned): string[] {
  const out: string[] = [];
  const call = /(?<![\w$.])test(?:\s*\.\s*[\w$]+)*\s*\(\s*/g;
  for (let m = call.exec(s.code); m; m = call.exec(s.code)) {
    let end = m.index + m[0].length;
    if (s.literal[m.index] || !s.literal[end]) continue;
    const from = end;
    while (s.literal[end] && !(end > from && s.code[end] === s.code[from] && s.code[end - 1] !== "\\")) end++;
    out.push(s.code.slice(from, end + 1));
  }
  return out;
}

/** What lets a test pass without proving its scenario, with the word the reason names. */
const SILENCERS: ReadonlyArray<[RegExp, string]> = [
  [/\.\s*skip\b/g, "`.skip`"],
  [/\.\s*fixme\b/g, "`.fixme`"],
  [/\.\s*fail\b/g, "`.fail`"],
  [/\.\s*only\b/g, "`.only`"],
  [/(?<![\w$.])try\s*\{/g, "a `try`"],
  [/\.\s*catch\s*\(/g, "a `.catch(`"],
];

/** The code with each literal blanked, so a selector such as `.only` in a string is not read as code. */
const bare = ({ code, literal }: Scanned): string => [...code].map((c, i) => (literal[i] ? " " : c)).join("");

/** Whether `after` is `before` healed within the rule; a refusal says which part of the rule broke. */
export function healGuard(before: string, after: string): HealJudgement {
  const [was, now] = [scan(before), scan(after)];
  const [proved, proves] = [assertions(was), assertions(now)];
  if (proves.length < proved.length) return { ok: false, reason: `the heal removed an assertion: the spec had ${proved.length} and has ${proves.length}` };
  if (proves.length > proved.length) return { ok: false, reason: `the heal added an assertion: the spec had ${proved.length} and has ${proves.length}` };
  const changed = proved.findIndex((assertion, i) => assertion !== proves[i]);
  if (changed !== -1) return { ok: false, reason: `the heal changed an assertion: ${proved[changed]} is now ${proves[changed]}` };
  if (titles(was).join("\n") !== titles(now).join("\n")) return { ok: false, reason: "the heal changed a test title" };
  const [wasBare, nowBare] = [bare(was), bare(now)];
  for (const [pattern, word] of SILENCERS) {
    if ((nowBare.match(pattern)?.length ?? 0) > (wasBare.match(pattern)?.length ?? 0)) return { ok: false, reason: `the heal added ${word} that the spec did not have` };
  }
  return { ok: true };
}
