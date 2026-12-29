// What a heal of a Playwright spec may change (RFC 0020): how the spec finds an element and how long it waits, never what it proves.
// The rule reads the two texts, not a syntax tree. Each `expect` keeps its matcher and its expected value, in the same order, in the same
// blocks and calls, and behind the same words (`await`); its subject, a locator, may change, but not into a fixed value. A name that a
// matcher compares with keeps its value. Each test keeps its title. The spec gets no new way to pass without proving: a skip, an expected
// failure, `only`, a retry, a `try`, a `.catch(`, an early `return`, a second locator (`.or(`), or a page that the spec itself makes.
// A wait inside a matcher (`{ timeout }`) is part of the assertion: a longer wait goes before it.
// An assertion inside a helper function that the heal rewrites is outside what this sees. Pure.

export type HealJudgement = { ok: true } | { ok: false; reason: string };

/** The words after which a `/` starts a regular expression, where after any other word it divides. */
const BEFORE_REGEX = new Set(["return", "typeof", "case", "do", "else", "in", "of", "void", "delete", "throw", "await", "yield", "instanceof"]);

/** The text with its comments blanked, and for each character whether it is inside a string, a template or a regular expression. */
function scan(text: string): { code: string; literal: boolean[] } {
  const code = [...text];
  const literal = new Array<boolean>(code.length).fill(false);
  /** The last character of code before `i` that is not a space, and the word it ends: what decides whether a `/` starts a regular expression. */
  let last = "";
  let word = "";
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
    const regex = c === "/" && (last === "" || "(,=:[!&|?{};>".includes(last) || BEFORE_REGEX.has(word));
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
      word = "";
      continue;
    }
    if (/\s/.test(c)) continue;
    word = /[\w$]/.test(c) ? (i > 0 && /[\w$]/.test(code[i - 1]!) ? word + c : c) : "";
    last = c;
  }
  return { code: code.join(""), literal };
}

/** A scanned text, and the same text with each literal blanked, so a selector such as `.only` in a string is not read as code. */
type Scanned = ReturnType<typeof scan> & { bare: string };

const scanned = (text: string): Scanned => {
  const s = scan(text);
  return { ...s, bare: [...s.code].map((c, i) => (s.literal[i] ? " " : c)).join("") };
};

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

/** The brackets that are open at `at`, each with what opened it: `test(`, `=>{`, `if{`, `try{`, `Promise.all(`, `[`. */
function enclosing({ bare }: Scanned, at: number): string {
  const open: string[] = [];
  /** What opened the `(` that the last `)` closed: the `if` of `if (…) {`. */
  let closed = "";
  for (let i = 0; i < at; i++) {
    const c = bare[i]!;
    if (c === "(") open.push(`${(/([\w$]+(?:\s*\.\s*[\w$]+)*)\s*$/.exec(bare.slice(Math.max(0, i - 200), i))?.[1] ?? "").replace(/\s/g, "")}(`);
    else if (c === "[") open.push("[");
    else if (c === "{") {
      const head = bare.slice(Math.max(0, i - 200), i).trimEnd();
      open.push(`${head.endsWith(")") ? closed.slice(0, -1) : head.endsWith("=>") ? "=>" : (/[\w$]+$/.exec(head)?.[0] ?? "")}{`);
    } else if (")]}".includes(c)) closed = (c === ")" ? open.pop() : (open.pop(), "")) ?? "";
  }
  return open.join(" ");
}

/** The words of code in `text` that no `.` comes before: the names that it reads. */
const names = (text: string): string[] => [...text.matchAll(/(?<![\w$.])[A-Za-z_$][\w$]*/g)].map((m) => m[0]);

const FIXED = new Set(["true", "false", "null", "undefined", "NaN", "Infinity", "void", "typeof", "await", "new"]);

type Assertion = {
  /** What it proves: `expect`, `expect.soft` or `expect.poll`, then the chain after its subject (`.not.toHaveText("x")`). */
  proves: string;
  /** Where it runs: the open brackets around it, then the words between the start of its statement and `expect` (`await`). */
  where: string;
  subject: string;
  /** Its subject names nothing: a string, a number. */
  fixed: boolean;
  /** The names that its matchers compare with. */
  compares: string[];
};

/** Each assertion in order, one inside the subject of another included (`expect(async () => { … }).toPass()`). */
function assertions(s: Scanned): Assertion[] {
  const out: Assertion[] = [];
  const start = /(?<![\w$.])expect((?:\s*\.\s*(?:soft|poll))?)\s*\(/g;
  for (let m = start.exec(s.bare); m; m = start.exec(s.bare)) {
    const open = m.index + m[0].length - 1;
    const end = closing(s, open);
    let i = end + 1;
    let chain = "";
    const compares: string[] = [];
    for (;;) {
      const dot = skipSpace(s.code, i);
      const name = /^\.\s*([\w$]+)/.exec(s.bare.slice(dot));
      if (!name) break;
      chain += `.${name[1]}`;
      i = dot + name[0].length;
      const args = skipSpace(s.code, i);
      if (s.bare[args] !== "(") continue;
      const close = closing(s, args);
      chain += compact(s, args, close + 1);
      compares.push(...names(s.bare.slice(args, close)));
      i = close + 1;
    }
    let from = m.index;
    while (from > 0 && !";{}([,".includes(s.bare[from - 1]!)) from--;
    out.push({
      proves: `expect${m[1]!.replace(/\s/g, "")}(…)${chain}`,
      where: `${enclosing(s, m.index)} | ${s.bare.slice(from, m.index).replace(/\s+/g, " ").trim()}`,
      subject: compact(s, open + 1, end),
      fixed: names(s.bare.slice(open + 1, end)).every((name) => FIXED.has(name)),
      compares,
    });
  }
  return out;
}

/** Whether the statement goes on after the line end at `at`: the line ends, or the next one starts, with an operator. */
const goesOn = ({ bare }: Scanned, at: number): boolean => "=,+-*/%&|?:.<>!".includes(bare.slice(0, at).trimEnd().slice(-1) || ";") || /^\s*[.?:+\-*/%&|,=<>)\]}]/.test(bare.slice(at));

/** Each statement that gives `name` a value (`const name = …`, `const { name } = …`, `name = …`), with its literals, in order. */
function values(s: Scanned, name: string): string[] {
  const word = `(?<![\\w$.])${name.replace(/\$/g, "\\$")}(?![\\w$])`;
  const gives = new RegExp(`(?<![\\w$.])(?:const|let|var)\\s[^=;]*?${word}[^=;]*=(?![=>])|${word}\\s*(?:[-+*/%]|\\|\\||&&|\\?\\?)?=(?![=>])`, "g");
  const out: string[] = [];
  for (const m of s.bare.matchAll(gives)) {
    let depth = 0;
    let end = m.index;
    for (; end < s.bare.length; end++) {
      const c = s.bare[end]!;
      if ("([{".includes(c)) depth++;
      else if (")]}".includes(c) && --depth < 0) break;
      else if (depth === 0 && (c === ";" || (c === "\n" && !goesOn(s, end)))) break;
    }
    out.push(compact(s, m.index, end));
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

/** The words that stop a test or let it pass alone, as a name (`test.skip`, `const { skip } = test`) or as a whole string (`test["skip"]`). */
const SILENCING_WORDS = ["skip", "fixme", "fail", "only", "retries"];

/** What lets a test pass without proving its scenario, with the word the reason names. */
const SILENCERS: ReadonlyArray<[RegExp, string]> = [
  [/(?<![\w$.])try\s*\{/g, "a `try`"],
  [/\.\s*catch\s*\(/g, "a `.catch(`"],
  [/(?<![\w$.])return(?![\w$])/g, "a `return`"],
  [/(?<![\w$.])(?:break|continue)(?![\w$])/g, "a `break` or a `continue`"],
  [/\.\s*or\s*\(/g, "a second locator (`.or(`)"],
  [/\.\s*extend\s*\(/g, "its own matchers or fixtures (`.extend(`)"],
  [/\.\s*(?:route|fulfill|setContent|evaluate|evaluateHandle|addInitScript)\s*\(/g, "a page that the spec itself makes (`route`, `setContent`, `evaluate`)"],
];

/** How many times `word` is in the code as a name, or is the whole of a string. */
function uses(s: Scanned, word: string): number {
  let count = s.bare.match(new RegExp(`(?<![\\w$])${word}(?![\\w$])`, "g"))?.length ?? 0;
  for (let i = 0; i < s.code.length; i++) {
    if (!s.literal[i]) continue;
    const from = i;
    while (s.literal[i + 1]) i++;
    if (s.code.slice(from + 1, i) === word) count++;
  }
  return count;
}

/** Whether `after` is `before` healed within the rule; a refusal says which part of the rule broke. */
export function healGuard(before: string, after: string): HealJudgement {
  const [was, now] = [scanned(before), scanned(after)];
  const [proved, proves] = [assertions(was), assertions(now)];
  if (proves.length < proved.length) return { ok: false, reason: `the heal removed an assertion: the spec had ${proved.length} and has ${proves.length}` };
  if (proves.length > proved.length) return { ok: false, reason: `the heal added an assertion: the spec had ${proved.length} and has ${proves.length}` };
  for (const [i, old] of proved.entries()) {
    const healed = proves[i]!;
    if (old.proves !== healed.proves) {
      const wait = /timeout/.test(healed.proves) && !/timeout/.test(old.proves) ? " (a longer wait goes before the assertion, not in its matcher)" : "";
      return { ok: false, reason: `the heal changed an assertion: ${old.proves} is now ${healed.proves}${wait}` };
    }
  }
  // Before the place of each assertion: `test.skip(` also moves them, and the word says more.
  for (const word of SILENCING_WORDS) {
    if (uses(now, word) > uses(was, word)) return { ok: false, reason: `the heal added \`${word}\` that the spec did not have` };
  }
  for (const [pattern, word] of SILENCERS) {
    if ((now.bare.match(pattern)?.length ?? 0) > (was.bare.match(pattern)?.length ?? 0)) return { ok: false, reason: `the heal added ${word} that the spec did not have` };
  }
  for (const [i, old] of proved.entries()) {
    const healed = proves[i]!;
    if (old.where !== healed.where) return { ok: false, reason: `the heal changed where an assertion runs or how the test waits for it: ${old.proves}` };
    if (old.subject !== healed.subject && healed.fixed) return { ok: false, reason: `the heal made the subject of an assertion a fixed value: ${old.proves}` };
  }
  for (const name of new Set(proved.flatMap((assertion) => assertion.compares))) {
    if (values(was, name).join("\n") !== values(now, name).join("\n")) return { ok: false, reason: `the heal changed \`${name}\`, a value that an assertion compares with` };
  }
  if (titles(was).join("\n") !== titles(now).join("\n")) return { ok: false, reason: "the heal changed a test title" };
  return { ok: true };
}
