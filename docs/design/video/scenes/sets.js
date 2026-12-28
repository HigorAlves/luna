// What more than one scene needs: the window's place, a few glyphs, and the session's window round the change card.
export const WIN = { x: 240, y: 52, w: 1440, h: 900 };

const G = {
  bubble: '<path d="M3 4h10v6.5H7.2L4.5 13v-2.5H3z"/>', board: '<rect x="2.5" y="3" width="3" height="10" rx="1"/><rect x="6.5" y="3" width="3" height="6.5" rx="1"/><rect x="10.5" y="3" width="3" height="8" rx="1"/>',
  tray: '<path d="M2.5 9.5h3l1 2h3l1-2h3"/><path d="M4 4h8l1.5 5.5v3a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1v-3z"/>', git: '<circle cx="5" cy="4" r="1.5"/><circle cx="5" cy="12" r="1.5"/><circle cx="11" cy="8" r="1.5"/><path d="M5 5.5v5M9.5 8H7a2 2 0 0 1-2-2"/>',
  ticket: '<path d="M2.5 5.5V4h11v1.5a1.5 1.5 0 0 0 0 3V12h-11V8.5a1.5 1.5 0 0 0 0-3z"/>', server: '<rect x="3" y="3" width="10" height="4" rx="1"/><rect x="3" y="9" width="10" height="4" rx="1"/>',
  search: '<circle cx="7" cy="7" r="3.8"/><path d="M9.8 9.8 13 13"/>', folder: '<path d="M2 4.500h4l1.500 1.500H14v7H2z"/>', branch: '<circle cx="5" cy="4" r="1.5"/><circle cx="5" cy="12" r="1.500"/><circle cx="11" cy="5" r="1.500"/><path d="M5 5.500v5M11 6.500c0 2.500-6 1.500-6 4"/>',
  talk: '<path d="M2 3h8.500v5.500H6L4 10.500v-2H2z"/><path d="M12 6h2v5.500h-1.500v2l-2-2H7.500V10"/>', plus: '<path d="M8 3.5v9M3.5 8h9"/>', up: '<path d="M8 13V3.500M4 7.500l4-4 4 4"/>', shield: '<path d="M8 2.500l5 1.800v3.700c0 3-2.200 4.800-5 5.800-2.800-1-5-2.800-5-5.800V4.300z"/><path d="M5.800 8l1.600 1.600 2.900-3"/>',
  file: '<path d="M4 2.500h5l3 3v8H4z"/><path d="M9 2.500v3h3"/>', eye: '<path d="M1.800 8S4 4 8 4s6.200 4 6.200 4-2.200 4-6.200 4-6.200-4-6.200-4z"/><circle cx="8" cy="8" r="1.700"/>',
};
export const glyph = (n, s = 14, w = 1.5) => `<svg width="${s}" height="${s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round">${G[n]}</svg>`;

export const jiraWindow = (s, name = 'jira', { pick = 'PLAT-12', ...place } = {}) =>
  s.study(name, { hash: `#view=assigned&group=luna&pick=${pick}&api=hide&look=dark&tab=desc`, ...WIN, ...place });

/** Something that opens to its own height, as a row does in a list, and moves what is under it. */
export function grow(s, el, at, { for: length = 0.5, ease = 'out' } = {}) {
  const h = el.offsetHeight;
  s.move(el, { height: [0, h] }, { at, for: length, ease });
  return s.move(el, { opacity: [0, 1] }, { at: at + length * 0.2, for: 0.3, ease: 'fade' });
}
/** Words typed over several elements, one after another. */
export function typed(s, runs, { at, for: length }) {
  const all = runs.reduce((n, [, w]) => n + w.length, 0);
  let from = at;
  for (const [el, words] of runs) { const own = length * words.length / all; s.type(el, words, { at: from, for: own, caret: el === runs.at(-1)[0] }); from += own }
  return from;
}

const ROWS = [['Let’s discuss PLAT-12', 'Claude Code · now', true, '#50ABFB'], ['Fix the tax rounding', 'Claude Code · Idle · 14 m', false], ['Why is the build slow', 'Codex · Idle · 1 h', false]];
const SHELL = `<div class="w"><aside class="w-side">
  <div class="w-lights"><i style="background:#FF5F57"></i><i style="background:#FEBC2E"></i><i style="background:#28C840"></i></div>
  <div class="w-modes">${['bubble', 'board', 'tray', 'git', 'ticket', 'server'].map((n, i) => `<span class="${i ? '' : 'on'}">${glyph(n, 15)}</span>`).join('')}</div>
  <div class="w-find">${glyph('search', 13)}<span>Find a session</span></div>
  <h4>shop</h4>${ROWS.map(([a, b, on, c]) => `<div class="w-s${on ? ' on' : ''}"><i${c ? ` style="background:${c}"` : ''}></i><b>${a}</b><small>${b}</small></div>`).join('')}
  </aside><div class="w-main">
  <div class="w-band"><span><b>Let’s discuss PLAT-12</b><small>shop · main</small></span><span class="w-pill"></span></div>
  <div class="w-thread"><div class="w-flow"></div></div>
  <div class="w-hero"><b>Good morning.</b><span>Luna is listening. What should Claude Code work on?</span></div>
  <div class="w-dock"><div class="w-comp"><div class="w-ctx"><span>${glyph('folder', 13)}shop</span><span>${glyph('branch', 13)}main</span></div>
    <div class="w-fld"><span class="w-draft"></span></div>
    <div class="w-chips"><span>${glyph('plus', 13)}</span><span>Claude Code</span><span>High</span><span>${glyph('shield', 13)}Standard</span><span class="w-send">${glyph('up', 14, 2)}</span></div></div></div>
  </div></div>`;

/** A session's window. `blocks` are the thread's, each `[name, markup]`; `card` is the study's own card, in its place. */
export async function sessionWindow(s, { state = 'split', blocks = [], ...place } = {}) {
  const st = await s.study('session', { hash: `#state=${state}&look=dark`, ...WIN, ...place });
  st.doc.body.insertAdjacentHTML('afterbegin', SHELL);
  const flow = st.$('.w-flow');
  for (const [name, markup] of blocks) flow.insertAdjacentHTML('beforeend', `<div class="w-grow" data-b="${name}">${markup}</div>`);
  flow.append(st.$('#thread'));
  st.block = name => st.$(`[data-b="${name}"]`);
  return st;
}
/** Wraps a card's row so that it can open; the row's own markup stays the study's. */
export function openable(el) {
  const w = el.ownerDocument.createElement('div');
  w.style.overflow = 'hidden'; el.replaceWith(w); w.append(el);
  return w;
}

// ---- the buddies, on the film's clock (moments.js and buddies.js are the page's own scripts) ----
const sharp = make => {
  // A bot's canvas follows the screen's density; the film shows it larger than any screen does.
  const own = Object.getOwnPropertyDescriptor(window, 'devicePixelRatio');
  Object.defineProperty(window, 'devicePixelRatio', { value: 2, configurable: true });
  try { return make() } finally { Object.defineProperty(window, 'devicePixelRatio', own) }
};
/** A buddy moves by springs, step by step: whole steps of its clock give the same pose from wherever the film is drawn. */
const step = t => Math.floor(Math.max(0, t) * 60 + 0.51) / 60;
/** The notch: a buddy says hello from `at`, then folds into the closed island. `w` is the canvas's width in the world. */
export function greeting(s, key, { at, w = 1664, x = (1920 - w) / 2, y = 0 }) {
  const cv = s.html(`<canvas class="notch" width="${w}" height="${w * G_H / G_W}" style="left:${x}px;top:${y}px"></canvas>`), X = cv.getContext('2d'), fill = X.fillRect;
  // The study paints its own page behind the island. Here the film's sky is behind it.
  X.fillRect = (a, b, c, d) => { if (c !== G_W || d !== G_H) fill.call(X, a, b, c, d) };
  const st = new Stage(cv, G_W, G_H);
  sharp(() => st.load(MOMENTS[key].greet, key));
  const reset = st.reset; st.reset = function () { sharp(() => reset.call(this)) };
  s.draw(t => drawGreeting(st, step(t - at)));
  return cv;
}
const G_W = 640, G_H = 200;
/** One buddy on its own, `size` wide. `cues`: `[second, bot => …]`, on the scene's clock. `res`: pixels a point, for a close camera. */
export function buddy(s, key, { x, y, size, cues = [], look, res = 1 }) {
  const px = size * res, cv = s.html(`<canvas class="buddy" width="${px}" height="${px}" style="left:${x - size / 2}px;top:${y - size / 2}px;width:${size}px;height:${size}px"></canvas>`), X = cv.getContext('2d');
  const st = new Stage(cv, px, px), pose = t => ({ x: px / 2, y: px / 2, s: px * 0.6, look: look?.(t) ?? { x: 0, y: 0 } });
  sharp(() => st.load({ cues, pose }, key));
  const reset = st.reset; st.reset = function () { sharp(() => reset.call(this)) };
  s.draw(t => { st.advance(step(t)); X.clearRect(0, 0, px, px); st.buddy(pose(t)) });
  return cv;
}

/** A ticket as the board draws it, larger. */
export const ticketCard = (key, title, more = '') => `<b class="tk-k">${key}</b><span class="tk-t">${title}</span>${more}`;

/** A terminal. Each line is `[kind, words]`: `$` is typed after a prompt, `>` after an agent's, the rest is printed. */
export function terminal(s, { title, x, y, w, h, prompt = '~/shop', size = 23 }, lines) {
  const e = s.html(`<div class="term" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px;font-size:${size}px"><header><i></i><i></i><i></i><span>${title}</span></header><div class="term-b">${lines.map(([k, words]) =>
    k === '$' ? `<p><b>${prompt} $</b> <span data-in>${words}</span></p>` : k === '>' ? `<p class="ask"><b>›</b> <span data-in>${words}</span></p>` : `<p class="${k}">${words}</p>`).join('')}</div></div>`);
  const rows = [...e.querySelectorAll('.term-b p')];
  return { el: e, rows,
    /** Line `i` is typed from `at`. */
    type(i, at, length) { const into = rows[i].querySelector('[data-in]'); s.move(rows[i], { opacity: [0, 1] }, { at: at - 0.15, for: 0.08, ease: 'fade' }); s.type(into, into.textContent, { at, for: length }) },
    print(i, at) { s.move(rows[i], { opacity: [0, 1] }, { at, for: 0.12, ease: 'fade' }) } };
}
