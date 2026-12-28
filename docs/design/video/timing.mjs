// The film's clock, pure: when each scene starts, when each word is said, the captions, and a move's value at a time.
// The page (film.js) and the renderer (scripts/notch/film.mjs) both read it, so they never disagree.

const round = n => Math.round(n * 1000) / 1000;
const plain = w => w.toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');

const PAUSE = /\s*\[([\d.]+)\]/;
/** What is said: the script without its pauses, which are written `[1.2]`, in seconds, after a sentence. */
export const spoken = text => text.replace(new RegExp(PAUSE, 'g'), '');

/** The script's sentences, each with the silence after it. */
export const sentences = text => text.match(/[^.!?]+[.!?]+(?:\s*\[[\d.]+\])?/g).map((s, i, all) => ({
  text: spoken(s).trim(), gap: PAUSE.test(s) ? Number(s.match(PAUSE)[1]) : i < all.length - 1 ? 0.45 : 0 }));

/** A scene's sentences as one voice. Each part: its words, and where its sound starts and ends in its own clip. */
export function joined(id, parts) {
  let at = 0;
  const words = [], starts = [];
  for (const p of parts) {
    starts.push(round(at));
    for (const w of p.words) words.push({ w: w.w, t0: round(at + Math.max(0, w.t0 - p.from)), t1: round(at + Math.min(w.t1, p.to) - p.from) });
    at += p.to - p.from + p.gap;
  }
  return { id, durationS: round(at), words, at: starts };
}

/** Scenes one after another, each as long as its voice needs, with its words on the scene's own clock. */
export function measured(film, narration) {
  let at = 0;
  const scenes = film.scenes.map(s => {
    const voice = narration.scenes.find(v => v.id === s.id);
    if (!voice) throw new Error(`Scene "${s.id}" has no voice`);
    const lead = s.lead ?? 0.5, tail = s.tail ?? 0.6;
    const length = round(Math.max(s.min ?? 0, lead + voice.durationS + tail));
    const words = align(spoken(s.text), voice.words).map(w => ({ w: w.w, t0: round(w.t0 + lead), t1: round(w.t1 + lead) }));
    const scene = { id: s.id, title: s.title, chapter: s.chapter, start: at, end: round(at + length), length, voiceAt: round(at + lead), words };
    at = scene.end;
    return scene;
  });
  return { dur: at, scenes };
}

/** The script's own words with the times of what was heard: the ear (whisper) mishears names, the captions must not. */
export function align(text, heard) {
  const words = text.split(/\s+/).filter(Boolean);
  const a = words.map(plain), b = heard.map(h => plain(h.w));
  // The longest common run of words, in order.
  const L = Array.from({ length: a.length + 1 }, () => new Array(b.length + 1).fill(0));
  for (let i = a.length - 1; i >= 0; i--) for (let j = b.length - 1; j >= 0; j--)
    L[i][j] = a[i] && a[i] === b[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1]);
  const at = new Array(a.length).fill(null), pair = new Array(a.length).fill(-1);
  for (let i = 0, j = 0; i < a.length && j < b.length;) {
    if (a[i] && a[i] === b[j] && L[i][j] === L[i + 1][j + 1] + 1) { pair[i] = j; at[i++] = heard[j++] }
    else if (L[i + 1][j] >= L[i][j + 1]) i++; else j++;
  }
  const last = heard.length ? heard[heard.length - 1].t1 : 0;
  // A misheard run takes the time of what was heard in its place; one nobody heard, the gap between its neighbours.
  for (let i = 0; i < at.length; i++) {
    if (at[i]) continue;
    let k = i; while (k < at.length && !at[k]) k++;
    const instead = heard.slice(i ? pair[i - 1] + 1 : 0, k < at.length ? pair[k] : heard.length);
    const from = instead.length ? instead[0].t0 : i ? at[i - 1].t1 : 0;
    const to = Math.max(instead.length ? instead[instead.length - 1].t1 : k < at.length ? at[k].t0 : last, from + 0.05 * (k - i));
    const size = words.slice(i, k).reduce((n, w) => n + w.length, 0);
    let t = from;
    for (; i < k; i++) { const d = (to - from) * words[i].length / size; at[i] = { t0: t, t1: t + d }; pair[i] = pair[i - 1] ?? -1; t += d }
    pair[i - 1] = k < at.length ? pair[k] - 1 : heard.length - 1;
    i--;
  }
  return words.map((w, i) => ({ w, t0: round(at[i].t0), t1: round(Math.max(at[i].t1, at[i].t0 + 0.02)) }));
}

/** When the scene says `phrase`, in seconds from the scene's start. `nth` counts from 1. */
export function said(scene, phrase, nth = 1) {
  const want = phrase.split(/\s+/).map(plain);
  for (let i = 0; i + want.length <= scene.words.length; i++)
    if (want.every((w, k) => plain(scene.words[i + k].w) === w) && --nth === 0) return scene.words[i].t0;
  throw new Error(`Scene "${scene.id}" never says "${phrase}"`);
}

const MAX_CAPTION = 62;

/** One line at a time: whole sentences where they fit, else cut at a colon or the best comma, else into even parts. */
export function cuesOf(film) {
  const cues = [];
  for (const s of film.scenes) {
    let from = 0;
    const cut = to => {
      const run = s.words.slice(from, to), text = run.map(w => w.w).join(' ');
      from = to;
      const parts = Math.ceil(text.length / MAX_CAPTION);
      for (let i = 0; i < run.length;) {
        const rest = run.slice(i).map(w => w.w).join(' ').length, goal = Math.min(MAX_CAPTION, parts > 1 ? rest / Math.ceil(rest / MAX_CAPTION) + 6 : MAX_CAPTION);
        let k = i, len = 0, comma = -1, far = Infinity;
        for (let j = i; j < run.length && len + (len ? 1 : 0) + run[j].w.length <= MAX_CAPTION; j++) {
          len += (len ? 1 : 0) + run[j].w.length;
          if (len <= goal) k = j + 1;
          const off = /[:;]$/.test(run[j].w) ? 0 : /,$/.test(run[j].w) ? Math.abs(len - goal) + 1 : Infinity;
          if (len > 18 && off < far) { comma = j + 1; far = off }
        }
        if (k < run.length && comma > 0) k = comma;
        k = Math.max(k, i + 1);
        cues.push({ from: s.start + run[i].t0, to: s.start + run[k - 1].t1, text: run.slice(i, k).map(w => w.w).join(' ') });
        i = k;
      }
    };
    s.words.forEach((w, i) => { if (/[.!?]$/.test(w.w)) cut(i + 1) });
    if (from < s.words.length) cut(s.words.length);
  }
  // Each stays a moment after its last word, and leaves before the next one comes.
  return cues.map((c, i) => ({ from: round(c.from), to: round(Math.min(c.to + 0.6, cues[i + 1]?.from ?? Infinity)), text: c.text }));
}

const stamp = s => {
  const ms = Math.round(s * 1000), p = (n, l = 2) => String(n).padStart(l, '0');
  return `${p(Math.floor(ms / 3600000))}:${p(Math.floor(ms / 60000) % 60)}:${p(Math.floor(ms / 1000) % 60)},${p(ms % 1000, 3)}`;
};
export const toSrt = cues => cues.map((c, i) => `${i + 1}\n${stamp(c.from)} --> ${stamp(c.to)}\n${c.text}\n`).join('\n');

/** ffmpeg's metadata: a chapter a scene. */
export const chaptersOf = (film, title) => `;FFMETADATA1\ntitle=${title}\n` + film.scenes.map(s =>
  `[CHAPTER]\nTIMEBASE=1/1000\nSTART=${Math.round(s.start * 1000)}\nEND=${Math.round(s.end * 1000)}\ntitle=${s.title}\n`).join('');

/** The film in ranges of `most` seconds or less, all nearly as long: whole frames, so each frame is in one of them. */
export function rangesOf(dur, fps, most) {
  const frames = Math.round(dur * fps), count = Math.ceil(frames / (most * fps)), cut = i => Math.round(i * frames / count) / fps;
  return Array.from({ length: count }, (_, i) => ({ from: cut(i), to: cut(i + 1) }));
}

/** A property's moves, in order, read at `t`: before the first it is at rest there, after the last it stays. */
export function valueAt(segs, t) {
  let cur = segs[0];
  for (const s of segs) if (t >= s.at) cur = s;
  const p = cur.for > 0 ? Math.min(1, Math.max(0, (t - cur.at) / cur.for)) : (t >= cur.at ? 1 : 0);
  return cur.mix(cur.ease(p));
}

/** A design study as the film shows it: its demo data changed in the text, before its own script reads it.
 *  An edit is `[find, put]`, or `[from, to, put]` for all from one mark up to the next. */
export function dressed(html, { css = '', edits = [] } = {}) {
  const only = mark => {
    const n = html.split(mark).length - 1;
    if (n !== 1) throw new Error(`The study changed: found ${n} times: ${mark.slice(0, 120)}`);
    return html.indexOf(mark);
  };
  for (const edit of edits) {
    const put = edit.at(-1), start = only(edit[0]), end = edit.length === 3 ? only(edit[1]) : start + edit[0].length;
    if (end < start) throw new Error(`The study changed: ${edit[1]} comes before ${edit[0]}`);
    html = html.slice(0, start) + put + html.slice(end);
  }
  if (!css) return html;
  // A study may have no head tag: then after its own styles.
  const mark = html.includes('</head>') ? '</head>' : '</style>';
  return html.replace(mark, () => `${mark}<style>${css}</style>`);
}

/** The page with a script before all of its own. */
export const clocked = (html, script) => html.includes('<head>') ? html.replace('<head>', () => `<head>${script}`) : script + html;

// Names in the studies that are real: none may be on the screen. The one exception is this repository's own public address.
const REAL = /\b(?:HigorAlves|higor|gather\w*|Discover|Foundry|korus|sbe hub|pandacode|luna-notch)\b/gi;
const ADDRESS = /github\.com\/HigorAlves\/luna(?:\.git)?(?![\w-])/g;
export const privateNames = text => [...new Set(text.replace(ADDRESS, '').match(REAL) ?? [])];
