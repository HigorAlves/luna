// The film for one moment: `film.seek(t)` draws second t, whole, whatever was drawn before it. The renderer calls it frame
// by frame. The curves are Motion's (motion.dev); the moves are kept here, because Motion's own player takes an element of
// another frame, such as a study's, for a plain object and never moves it.
import { cuesOf, measured, said, valueAt } from './timing.mjs';
import { SCENES } from './scenes/index.mjs';

const M = window.Motion;
const wait = (target, event) => new Promise((ok, no) => { target.addEventListener(event, ok, { once: true }); target.addEventListener('error', no, { once: true }) });
const json = async path => { const r = await fetch(path); if (!r.ok) throw new Error(`${path}: ${r.status}`); return r.json() };

// ---- curves: the app's own (LunaDesign's Motion.swift), and the camera's ----
const spring = (visualDuration, bounce) => {
  const g = M.spring({ keyframes: [0, 1], visualDuration, bounce });
  let ms = 0; while (ms < 4000 && !g.next(ms).done) ms += 10;
  return { for: ms / 1000, ease: p => p >= 1 ? 1 : g.next(p * ms).value };
};
const CURVE = {
  open: spring(0.5, 0.28), close: spring(0.35, 0), arrive: spring(0.4, 0.2), select: spring(0.3, 0.2), pop: spring(0.25, 0.4), settle: spring(0.7, 0.12),
  fade: { for: 0.25, ease: M.cubicBezier(0.42, 0, 0.58, 1) }, camera: { for: 1.25, ease: M.cubicBezier(0.62, 0.02, 0.2, 1) },
  glide: { for: 0.7, ease: M.cubicBezier(0.5, 0, 0.15, 1) }, out: { for: 0.5, ease: M.cubicBezier(0.16, 1, 0.3, 1) }, in: { for: 0.4, ease: M.cubicBezier(0.55, 0, 0.9, 0.4) },
  linear: { for: 1, ease: p => p },
};

const TRANSFORM = ['x', 'y', 'scale', 'scaleX', 'scaleY', 'rotate'];
const REST = { opacity: 1, x: 0, y: 0, scale: 1, scaleX: 1, scaleY: 1, rotate: 0 };
const UNITLESS = new Set(['opacity', 'zIndex', 'strokeDashoffset', 'flexGrow']);
const css = p => p.startsWith('--') ? p : p.replace(/[A-Z]/g, c => '-' + c.toLowerCase());

class Scene {
  constructor(timing, root) {
    Object.assign(this, { timing, root, id: timing.id, length: timing.length, tracks: new Map(), frames: [], sounds: [], studies: [] });
    this.world = root.querySelector('.world');
    this.eye = { x: [], y: [], z: [] };
    this.look({ x: 960, y: 540, z: 1 }, { at: 0, for: 0 });
  }
  /** When the voice says `phrase` here. */
  at(phrase, plus = 0, nth = 1) { return said(this.timing, phrase, nth) + plus }
  $(sel) { return this.root.querySelector(sel) }
  $$(sel) { return [...this.root.querySelectorAll(sel)] }
  html(markup) { this.world.insertAdjacentHTML('beforeend', markup); return this.world.lastElementChild }

  /** A design study in a frame, dressed by the server with the film's demo data (studies.mjs). */
  async study(name, { hash = '', x = 0, y = 0, w, h, zoom = 1, style = '' }) {
    const { file } = (await import('./studies.mjs')).STUDIES[name];
    const f = document.createElement('iframe');
    f.className = 'study'; f.style.cssText = `left:${x}px;top:${y}px;width:${w}px;height:${h}px;${zoom === 1 ? '' : `transform:scale(${zoom});transform-origin:0 0;`}${style}`;
    f.src = `/${file}?film=${name}${hash}`;
    const loaded = wait(f, 'load'); this.world.append(f); await loaded;
    const doc = f.contentDocument, win = f.contentWindow;
    await doc.fonts.ready;
    const s = { frame: f, doc, win, zoom, $: sel => { const e = doc.querySelector(sel); if (!e) throw new Error(`${name} has no ${sel}`); return e }, $$: sel => [...doc.querySelectorAll(sel)] };
    this.studies.push(s);
    return s;
  }
  /** Where an element is in the world, before any move. */
  rect(el) {
    const own = el.getBoundingClientRect(), s = this.studies.find(s => s.doc === el.ownerDocument);
    if (!s) return { x: own.x, y: own.y, w: own.width, h: own.height };
    const f = s.frame.getBoundingClientRect(), z = s.zoom;
    return { x: f.x + own.x * z, y: f.y + own.y * z, w: own.width * z, h: own.height * z };
  }

  /** Moves: `[from, to]`, or `to` alone from wherever it is then. `at` in seconds, `each` later for each element. */
  move(target, props, { at = 0, for: length, ease = 'arrive', each = 0 } = {}) {
    const els = typeof target === 'string' ? this.$$(target) : Array.isArray(target) ? target : [target];
    if (!els.length || els.some(e => !e)) throw new Error(`${this.id}: nothing to move at ${target}`);
    const curve = CURVE[ease];
    els.forEach((el, i) => {
      if (!this.tracks.has(el)) this.tracks.set(el, new Map());
      for (const [prop, value] of Object.entries(props)) {
        const mine = this.tracks.get(el), segs = mine.get(prop) ?? [], start = at + i * each;
        if (segs.length && start < segs[segs.length - 1].at) throw new Error(`${this.id}: ${prop} moves at ${start} s are out of order`);
        const [from, to] = Array.isArray(value) ? value : [segs.length ? valueAt(segs, start) : REST[prop] ?? 0, value];
        segs.push({ at: start, for: length ?? curve.for, ease: curve.ease, mix: M.mix(from, to) });
        mine.set(prop, segs);
      }
    });
    return this;
  }
  show(target, at, { from = 14, ease = 'arrive', each = 0.06, ...rest } = {}) {
    this.move(target, { opacity: [0, 1] }, { at, for: 0.28, ease: 'fade', each });
    return this.move(target, { y: [from, 0] }, { at, ease, each, ...rest });
  }
  hide(target, at, { to = 0, for: length = 0.24 } = {}) {
    this.move(target, { opacity: 0 }, { at, for: length, ease: 'fade' });
    return to ? this.move(target, { y: to }, { at, for: length, ease: 'in' }) : this;
  }
  /** The camera: a point and a zoom, or an element with the room round it. One move at a time. */
  look(to, { at = 0, for: length, ease = 'camera', pad = 80, zoom, dx = 0, dy = 0 } = {}) {
    let p = to;
    if (!('z' in to)) {
      const r = this.rect(to), z = zoom ?? Math.min(1920 / (r.w + pad * 2), 900 / (r.h + pad * 2));
      p = { x: r.x + r.w / 2 + dx, y: r.y + r.h / 2 + 40 / z + dy, z };
    }
    // The browser drops a transform with NaN in it, and the picture before it stays: so it is an error here.
    if (![p.x, p.y, p.z].every(Number.isFinite)) throw new Error(`${this.id}: no camera at ${at} s`);
    for (const [k, v] of [['x', p.x], ['y', p.y], ['z', Math.log(p.z)]]) {
      const segs = this.eye[k];
      segs.push({ at, for: length ?? CURVE[ease].for, ease: CURVE[ease].ease, mix: M.mix(segs.length ? valueAt(segs, at) : v, v) });
    }
    return this;
  }
  /** Something drawn anew for each moment: a count, a canvas, words typed. `t` is the scene's. */
  draw(fn) { this.frames.push(fn); return this }
  /** Words typed: their room is kept, so nothing beside them moves. */
  type(el, words, { at, for: length = words.length / 46, caret = true }) {
    const doc = el.ownerDocument, typed = doc.createElement('span'), rest = doc.createElement('span'), bar = doc.createElement('i');
    rest.style.opacity = 0; bar.style.cssText = 'display:inline-block;width:0;height:1.05em;vertical-align:-.18em;box-shadow:0 0 0 1px var(--accent,#8E8CF5)';
    el.replaceChildren(typed, ...(caret ? [bar] : []), rest);
    return this.draw(t => {
      const n = Math.round(Math.min(1, Math.max(0, (t - at) / length)) * words.length);
      typed.textContent = words.slice(0, n); rest.textContent = words.slice(n);
      bar.style.opacity = t >= at - 0.4 && t < at + length + 0.5 ? 1 : 0;
    });
  }
  /** A class on an element from `at` until `until`. */
  mark(el, name, at, until = Infinity) { return this.draw(t => el.classList.toggle(name, t >= at && t < until)) }
  sound(name, at, gain = 1) { this.sounds.push({ name, at, gain }); return this }

  // ---- the pointer ----
  /** The pointer goes to an element and is there at `at`. */
  point(el, { at, for: length = 0.75, dx = 0, dy = 0 }) {
    const r = el instanceof Object && 'px' in el ? { x: el.px, y: el.py, w: 0, h: 0 } : this.rect(el), x = r.x + r.w / 2 + dx, y = r.y + r.h / 2 + dy;
    if (!this.pointer) {
      this.pointer = this.html('<svg class="pointer" viewBox="0 0 26 34"><path d="M2 2v24.500l6.300-5.700 4 9.700 4.700-2-4-9.500h8.600z" fill="#0c0c0e" stroke="#fff" stroke-width="2" stroke-linejoin="round"/></svg>');
      this.move(this.pointer, { opacity: [0, 1] }, { at: at - length, for: 0.2, ease: 'fade' });
      this.move(this.pointer, { x: [x + 220, x], y: [y + 160, y] }, { at: at - length, for: length, ease: 'glide' });
    } else this.move(this.pointer, { x, y }, { at: at - length, for: length, ease: 'glide' });
    this.tip = { x, y };
    return this;
  }
  click(at, { sound = 'tick', gain = 0.5 } = {}) {
    const ring = this.html('<i class="tap"></i>'), { x, y } = this.tip;
    ring.style.left = `${x + 3}px`; ring.style.top = `${y + 3}px`;
    this.move(ring, { opacity: [0.9, 0], scale: [0.25, 1.15] }, { at, for: 0.45, ease: 'out' });
    this.draw(t => { ring.style.visibility = t >= at && t < at + 0.45 ? 'visible' : 'hidden' });
    this.move(this.pointer, { scale: [1, 0.86] }, { at: at - 0.06, for: 0.07, ease: 'fade' });
    this.move(this.pointer, { scale: 1 }, { at: at + 0.03, for: 0.16, ease: 'fade' });
    return sound ? this.sound(sound, at, gain) : this;
  }
  pointerGone(at) { return this.move(this.pointer, { opacity: 0 }, { at, for: 0.25, ease: 'fade' }) }

  // ---- one moment ----
  seek(t) {
    for (const [el, props] of this.tracks) {
      const style = el.style; let transform = '';
      for (const name of TRANSFORM) if (props.has(name)) {
        const v = valueAt(props.get(name), t);
        transform += name[0] === 'x' || name[0] === 'y' ? `translate${name.toUpperCase()}(${v}px) ` : name === 'rotate' ? `rotate(${v}deg) ` : `${name}(${v}) `;
      }
      if (transform) style.transform = transform;
      for (const [name, segs] of props) if (!TRANSFORM.includes(name)) {
        const v = valueAt(segs, t);
        style.setProperty(css(name), typeof v === 'number' && !UNITLESS.has(name) && !name.startsWith('--') ? `${v}px` : v);
      }
    }
    const x = valueAt(this.eye.x, t), y = valueAt(this.eye.y, t), z = Math.exp(valueAt(this.eye.z, t));
    this.world.style.transform = `translate(${960 - x * z}px, ${540 - y * z}px) scale(${z})`;
    for (const fn of this.frames) fn(t);
    for (const s of this.studies) s.win.filmClock?.(t);
  }
}

// ---- the whole film ----
const FADE = 0.5;
const film = { sounds: [], stills: {} };
const scenes = [];
let cues = [];

async function load() {
  film.timing = measured(await json('timeline.json'), await json('/work/voice/voice.json'));
  film.dur = film.timing.dur;
  cues = cuesOf(film.timing);
  await document.fonts.load('700 60px "Bricolage Grotesque"'); await document.fonts.load('500 30px "IBM Plex Sans"'); await document.fonts.load('500 30px "IBM Plex Mono"');
  const only = new URLSearchParams(location.search).get('only')?.split(',');
  for (const timing of film.timing.scenes) {
    if (!SCENES[timing.id] || (only && !only.includes(timing.id))) continue;
    const root = document.createElement('section');
    root.className = 'scene'; root.id = `s-${timing.id}`; root.innerHTML = '<div class="world"></div>';
    document.getElementById('scenes').append(root);
    const s = new Scene(timing, root);
    await SCENES[timing.id](s);
    scenes.push(s);
    film.stills[timing.id] = s.still ?? timing.length / 2;
    for (const c of s.sounds) film.sounds.push({ ...c, at: timing.start + c.at });
  }
  await document.fonts.ready;
}

film.seek = t => {
  for (const s of scenes) {
    const { start, end } = s.timing, first = start === 0, last = end === film.dur;
    const on = t >= start && (t < end + FADE);
    s.root.style.visibility = on ? 'visible' : 'hidden';
    // What a scene made visible by itself stays so in a hidden scene: no opacity hides that too.
    if (!on) { s.root.style.opacity = 0; continue }
    s.root.style.opacity = Math.min(first ? 1 : M.clamp(0, 1, (t - start) / FADE), last ? 1 : M.clamp(0, 1, 1 - (t - end) / FADE));
    s.seek(t - start);
    // The studies' own CSS loops (a spinner, a band) turn on the film's clock too.
    for (const doc of [document, ...s.studies.map(x => x.doc)]) for (const a of doc.getAnimations()) { a.pause(); a.currentTime = t * 1000 }
  }
  const cue = cues.find(c => t >= c.from && t < c.to);
  document.querySelector('#caption span').textContent = cue?.text ?? '';
  const here = film.timing.scenes.find(s => t >= s.start && t < s.end) ?? film.timing.scenes.at(-1);
  const label = document.getElementById('chapter'), since = film.timing.scenes.filter(s => s.start <= here.start && s.chapter === here.chapter)[0].start;
  label.firstElementChild.textContent = here.chapter ?? '';
  label.style.opacity = here.chapter ? M.clamp(0, 1, (t - since - 0.3) / 0.4) : 0;
  const [near, far] = document.querySelectorAll('.stars');
  near.style.transform = `translate(${-t * 0.16}px, ${Math.sin(t / 40) * 14}px)`; far.style.transform = `translate(${-t * 0.07}px, 0)`;
};
/** Before a clip that starts in the middle of a scene: some buddies move by what was drawn before, such as Sol's rays. */
film.warm = (t, fps) => {
  const s = scenes.find(s => t > s.timing.start && t < s.timing.end + FADE && s.root.querySelector('canvas'));
  if (s) for (let n = Math.ceil(s.timing.start * fps); n < Math.round(t * fps); n++) film.seek(n / fps);
};
/** Every word that shows now, for the check for real names. */
film.words = () => [document.body.innerText, ...scenes.filter(s => s.root.style.visibility === 'visible').flatMap(s => s.studies.map(x => x.doc.body.innerText))].join('\n');
film.ready = load();
window.film = film;

// ---- a person looking: space plays, the bar scrubs ----
if (new URLSearchParams(location.search).has('look')) film.ready.then(async () => {
  const bar = Object.assign(document.createElement('input'), { type: 'range', min: 0, max: film.dur, step: 0.01, value: Number(location.hash.slice(1)) || 0 });
  bar.style.cssText = 'position:fixed;left:0;right:0;bottom:0;width:100%;z-index:99'; document.body.append(bar);
  let playing = false, last = 0;
  const draw = () => { film.seek(Number(bar.value)); history.replaceState(null, '', `#${Number(bar.value).toFixed(1)}`) };
  bar.oninput = draw; draw();
  addEventListener('keydown', e => { if (e.key === ' ') { e.preventDefault(); playing = !playing; last = performance.now() } });
  const tick = now => { if (playing) { bar.value = Number(bar.value) + (now - last) / 1000; last = now; draw() } requestAnimationFrame(tick) };
  requestAnimationFrame(tick);
});
