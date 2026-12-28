import { buddy } from './sets.js';

// The island in the world: K times the app's points, from the top of the screen.
const K = 1.62, W = 780, H = 248, EAR = 420, BAR = 32;
const top = z => ({ x: 960, y: 540 / z, z });
const NOTES = ['We open the new checkout in May.', 'Cards on day one. Wallets come next.', 'Support gets the refund page in June.', 'Ask the shop team for three pictures of the lamp.'];

export async function notch(s) {
  // ---- your own work, on your own screen ----
  s.html('<div class="desk-bar"><b>Notes</b><span>File</span><span>Edit</span><span>View</span><em>Mon 10:24</em></div>');
  const doc = s.html(`<div class="doc"><div class="doc-t"><i></i><i></i><i></i></div><h2>Notes for the May launch</h2>${NOTES.map(() => '<p></p>').join('')}</div>`), lines = [...doc.querySelectorAll('p')];
  const opens = s.at('the notch opens', -0.1), shuts = s.at('Then go back', -0.05), choose = s.at('And choose', -0.15);
  s.type(lines[0], NOTES[0], { at: 0.35, for: 1.3 }); s.type(lines[1], NOTES[1], { at: 2.1, for: 1.5 });
  s.type(lines[2], NOTES[2], { at: shuts + 0.35, for: 0.8 }); s.type(lines[3], NOTES[3], { at: shuts + 1.2, for: 0.8 });
  s.move(doc, { opacity: [1, 0.3] }, { at: s.at('Luna lives', -0.3), for: 0.9, ease: 'fade' }); s.move(doc, { opacity: 1 }, { at: shuts, for: 0.6, ease: 'fade' });

  // ---- one island, from the study's pieces ----
  const st = await s.study('island', { hash: '#luna-busy', x: 0, y: 0, w: 1920 / K, h: 420, zoom: K, style: 'background:transparent;box-shadow:none;border-radius:0;pointer-events:none;' });
  const { win, doc: d } = st, FR = win.eval('FR'), SAMPLE = win.eval('SAMPLE'), CARDS = ['inboxAllow', 'inboxQuestion', 'inboxPlan'];
  d.documentElement.style.setProperty('--cam', '208px');
  const stage = d.createElement('div'); stage.id = 'film';
  const slot = name => `<div class="slot-in" data-slot="${name}">${win.slot(name, SAMPLE[name])}</div>`;
  stage.innerHTML = `<div class="isl" data-shell style="position:absolute;top:0;overflow:hidden">
    ${CARDS.map(id => `<div data-card="${id}" style="position:absolute;top:0;left:50%;width:${W}px;height:${H}px;margin-left:${-W / 2}px">${FR[id].render()}</div>`).join('')}
    <div data-ears style="position:absolute;top:0;left:50%;width:${EAR}px;height:${BAR}px;margin-left:${-EAR / 2}px">${['working', 'needs', 'done'].map(slot).join('')}</div></div>`;
  d.body.append(stage);
  const shell = st.$('[data-shell]'), ears = st.$('[data-ears]'), mid = 1920 / K / 2, cards = CARDS.map(id => st.$(`[data-card="${id}"]`));
  // How many wait: one less after each answer.
  cards.forEach((c, i) => { const n = c.querySelector('.need'); n.lastChild.textContent = `${3 - i} need${i === 2 ? 's' : ''} you`; for (const p of c.querySelectorAll('.ib-meta .pg')) p.innerHTML = p.innerHTML.replace('of 4', 'of 3'); c.querySelector('.ib-bar').lastElementChild.remove(); const b = c.querySelector('.tabs b'); b.textContent = `Inbox ${3 - i}` });
  const size = (w, h, r, at, ease) => { for (const [k, v] of [['width', w], ['height', h]]) s.move(shell, { [k]: v }, { at, ease }); s.move(shell, { left: mid - w / 2, borderRadius: `0px 0px ${r}px ${r}px` }, { at, ease }) };
  s.move(shell, { width: [EAR, EAR], height: [BAR, BAR], left: [mid - EAR / 2, mid - EAR / 2], borderRadius: ['0px 0px 14px 14px', '0px 0px 14px 14px'] }, { at: 0, for: 0 });
  size(W, H, 22, opens, 'open'); size(EAR, BAR, 14, shuts, 'close');

  // ---- the ring ----
  const green = s.at('the work goes', -0.05), amber = s.at('When an agent', 0.15);
  const at = [['working', 0, green], ['done', green, amber], ['needs', amber, opens + 0.05], ['working', shuts + 0.25, Infinity]];
  s.draw(t => { for (const e of ears.children) e.style.visibility = at.some(([n, a, b]) => n === e.dataset.slot && t >= a && t < b) ? 'visible' : 'hidden' });
  const ring = [[0.02, b => b.setState('working')], [green, b => b.setState('finished')], [amber, b => b.setState('approval')], [s.at('answer a'), b => b.setState('question')], [s.at('or approve', 0.1), b => b.setState('approval')], [shuts - 0.25, b => b.setState('finished')], [shuts + 0.5, b => b.setState('working')]];
  // The buddy: in the ear while the island is closed, on the rail while it is open. Drawn on the page, sharp at every zoom.
  const left = 960 - EAR * K / 2 + 22 * K, rail = 960 - W * K / 2 + 56 * K, small = 20 / 48;
  const moon = buddy(s, 'luna', { x: left, y: 16 * K, size: 80 * K, res: 2, cues: ring, look: t => t < opens || t > shuts ? { x: 0, y: 0.1 } : { x: 0.5, y: 0 } });
  s.move(moon, { scale: [small, small], x: [0, 0], y: [0, 0], zIndex: [5, 5] }, { at: 0, for: 0 });
  s.move(moon, { scale: 1, x: rail - left, y: (140 - 16) * K }, { at: opens, ease: 'open' });
  s.move(moon, { scale: small, x: 0, y: 0 }, { at: shuts, ease: 'close' });
  s.look(top(1), { at: 0, for: 0 });
  s.look(top(2.45), { at: s.at('Luna lives', -0.3), for: 1.15 });
  const names = [['Working', '#50ABFB', s.at('and its ring'), green], ['Done', '#14C37C', green, amber], ['Needs you', '#F0BE52', amber, opens - 0.1]];
  for (const [word, c, from, to] of names) {
    const e = s.html(`<div class="ring-w"><i style="background:${c}"></i>${word}</div>`);
    s.move(e, { opacity: [0, 1], y: [-8, 0] }, { at: from + 0.05, ease: 'arrive' }); s.hide(e, to - 0.05, { for: 0.12 });
  }
  s.sound('finish', green, 0.25); s.sound('approval', amber, 0.4); s.sound('open', opens, 0.4);

  // ---- three answers ----
  s.look(top(1.36), { at: opens - 0.15, for: 0.95 });
  const starts = [opens + 0.1, s.at('answer a', -0.12), s.at('or approve', -0.05)], ends = [starts[1], starts[2], shuts];
  cards.forEach((c, i) => {
    s.move(c, { opacity: [0, 1] }, { at: starts[i] + (i ? 0.06 : 0.1), for: 0.22, ease: 'fade' });
    if (i) s.move([...c.querySelector('.ib').children].slice(1), { x: [46, 0] }, { at: starts[i], ease: 'arrive', each: 0.02 });
    s.move(c, { opacity: 0 }, { at: ends[i] - 0.02, for: i < 2 ? 0.14 : 0.1, ease: 'fade' });
    // Each card's own button, pressed just before it goes.
    const b = c.querySelector('.nc-btn.pri'), r = s.rect(b), press = ends[i] - (i < 2 ? 0.26 : 0.5);
    s.point({ px: 960 - W * K / 2 + (r.x - (960 - W * K / 2)) + r.w / 2, py: r.y + r.h / 2 }, { at: press - 0.03, for: i ? 0.5 : 0.9 });
    s.click(press, { sound: i === 1 ? 'send' : 'approve', gain: 0.4 });
    s.move(b, { scale: [1, 0.94] }, { at: press, for: 0.06, ease: 'fade' }); s.move(b, { scale: 1 }, { at: press + 0.08, for: 0.12, ease: 'fade' });
  });
  s.pointerGone(shuts + 0.1); s.sound('close', shuts, 0.35);
  s.look(top(1), { at: shuts - 0.05, for: 1 });

  // ---- twelve of them ----
  s.move(doc, { opacity: [1, 0], y: [0, 60] }, { at: choose - 0.35, for: 0.35, ease: 'in' });
  const spot = i => ({ x: 960 + (i % 6 - 2.5) * 235, y: i < 6 ? 320 : 590 }), wins = [[0, 'luna'], [1, 'ghost'], [2, 'cat'], [3, 'owl']];
  const pick = i => s.at('There are', 0.1) + (i - 1) * 0.55;
  ORDER.forEach((key, i) => {
    const { x, y } = spot(i), b = buddy(s, key, { x, y, size: 230, res: 1.2, cues: [[choose + 0.9 + i * 0.05, bot => bot.wave()]] }), n = s.html(`<b class="who-n">${CHARS[key].name}</b>`);
    n.style.cssText = `left:${x - 100}px;top:${y + 92}px`;
    s.move([b, n], { opacity: [0, 1], scale: [0.6, 1] }, { at: choose + i * 0.06, ease: 'open' });
  });
  // The one that you choose is the one in the notch.
  const frame = s.html('<i class="pick"></i>'), go = i => spot(ORDER.indexOf(wins[i][1]));
  s.move(frame, { x: [go(0).x, go(0).x], y: [go(0).y, go(0).y] }, { at: 0, for: 0 });
  s.move(frame, { opacity: [0, 1] }, { at: choose + 0.9, for: 0.2, ease: 'fade' });
  const inEar = [moon];
  wins.slice(1).forEach(([, key], i) => {
    s.move(frame, { x: go(i + 1).x, y: go(i + 1).y }, { at: pick(i + 1), ease: 'select' }); s.sound('tick', pick(i + 1), 0.35);
    const b = buddy(s, key, { x: left, y: 16 * K, size: 80 * K, res: 2, cues: [[0.02, bot => bot.setState('working')]] });
    s.move(b, { scale: [small, small], zIndex: [5, 5] }, { at: 0, for: 0 }); inEar.push(b);
  });
  s.draw(t => { const n = wins.filter((_, i) => i && t >= pick(i)).length; inEar.forEach((b, i) => { b.style.visibility = i === n ? 'visible' : 'hidden' }) });
  s.still = starts[0] + 1.1;
}
