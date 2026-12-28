import { greeting, ticketCard } from './sets.js';

const STAGES = ['Intake', 'Triage', 'Plan', 'Build', 'Verify', 'Evidence', 'Ship', 'Done'], BOXED = ['Triage', 'Plan', 'Build', 'Verify', 'Evidence'];
const far = 0.46;

/** The hook's screen goes back until it is the screen of a Mac: 1920 x 1080 of the world, with the notch where it was. */
export async function what(s) {
  s.html(`<div class="mac"><div class="mac-lid"></div><div class="mac-base"></div><div class="mac-screen"></div></div>`);
  s.move(s.$('.mac-lid'), { opacity: [0, 1] }, { at: 0, for: 0.3, ease: 'fade' });
  const line = s.html(`<div class="fab">${STAGES.map((n, i) => `<div class="fab-s" data-s="${n}"><small>${i + 1}</small><b>${n}</b><i></i></div>`).join('')}</div>`);
  const boxes = [...line.children], tile = i => s.rect(boxes[i]);
  greeting(s, 'luna', { at: -8 });

  // ---- an app for your Mac ----
  s.look({ x: 960, y: 540, z: 1 }, { at: 0, for: 0 });
  s.look({ x: 960, y: 640, z: far }, { at: 0.15, for: 1.75, ease: 'camera' });
  s.show(boxes, s.at('a software', -0.15), { from: 70, ease: 'settle', each: 0.07 });
  s.sound('open', s.at('a software'), 0.3);

  // ---- what goes in ----
  const put = (cls, html, x, y) => { const e = s.html(`<div class="big ${cls}">${html}</div>`); e.style.left = `${x}px`; e.style.top = `${y}px`; return e };
  const ticket = put('tk2', ticketCard('PLAT-52', 'Add a phone field'), -960, 250), repo = put('tk2', ticketCard('repository', 'acme/app'), -960, 640);
  const give = s.at('a ticket', -0.1), also = s.at('a repository', -0.1), out = s.at('It gives you', 0.05);
  s.move(ticket, { x: [-900, 0], opacity: [0, 1] }, { at: give, ease: 'settle' });
  s.move(repo, { x: [-900, 0], opacity: [0, 1] }, { at: also, ease: 'settle' });
  s.sound('attach', give + 0.1, 0.35); s.sound('attach', also + 0.1, 0.35);
  // Both go to the first stage, and the work goes through all eight.
  const into = also + 0.75, first = tile(0);
  for (const [e, y] of [[ticket, 250], [repo, 640]]) {
    s.move(e, { x: first.x + first.w / 2 - (-960 + 380), y: first.y + first.h / 2 - (y + 110), scale: [1, 0.2] }, { at: into, for: 0.6, ease: 'in' });
    s.move(e, { opacity: 0 }, { at: into + 0.5, for: 0.1, ease: 'fade' });
  }
  const run = into + 0.55, step = (out + 0.55 - run) / 8;
  boxes.forEach((b, i) => {
    const at = run + i * step, dot = b.querySelector('i');
    s.move(b, { borderColor: ['rgba(255,255,255,.14)', 'rgba(142,140,245,1)'], background: ['rgba(33,33,35,.92)', 'rgba(74,72,150,.95)'] }, { at, for: 0.12, ease: 'fade' });
    s.move(b, { borderColor: 'rgba(91,214,156,.55)', background: 'rgba(33,40,38,.95)' }, { at: at + step, for: 0.3, ease: 'fade' });
    s.move(dot, { opacity: [0, 1], scale: [0.4, 1] }, { at: at + step, ease: 'pop' });
    s.sound('tick', at, 0.16);
  });

  // ---- what comes out ----
  const last = tile(7);
  const pr = put('pr', `<b class="tk-k">pull request #38</b><span class="tk-t">feat: add a phone field</span>
    <div class="pr-l" data-a><i>✓</i>14 tests pass</div><div class="pr-l" data-b><i>✓</i>9 of 9 checks pass</div><div class="pr-p" data-c><u></u><u></u><u></u></div>`, 2010, 210);
  s.move(pr, { x: [last.x + last.w / 2 - 2400, 0], y: [last.y - 420, 0], scale: [0.15, 1] }, { at: out + 0.5, ease: 'settle' });
  s.move(pr, { opacity: [0, 1] }, { at: out + 0.5, for: 0.15, ease: 'fade' });
  s.sound('pop', out + 0.55, 0.4);
  s.show([pr.querySelector('[data-a]'), pr.querySelector('[data-b]')], s.at('with tests', 0.15), { from: 20, each: 0.25 });
  s.show(pr.querySelector('[data-c]'), s.at('evidence', -0.05), { from: 20 });

  // ---- where the work runs ----
  const inside = s.at('The agents work', -0.3), cont = s.at('in containers', -0.05);
  s.look({ x: 960, y: 575, z: 0.86 }, { at: inside, for: 1.3 });
  boxes.forEach((b, i) => {
    if (!BOXED.includes(STAGES[i])) { s.move(b, { opacity: 0.28 }, { at: cont, for: 0.4, ease: 'fade' }); return }
    const r = tile(i), box = s.html('<div class="ctn"><em>container</em></div>');
    box.style.cssText = `left:${r.x - 16}px;top:${r.y - 16}px;width:${r.w + 32}px;height:${r.h + 32}px`;
    s.move(box, { opacity: [0, 1], scale: [1.16, 1] }, { at: cont + BOXED.indexOf(STAGES[i]) * 0.1, ease: 'arrive' });
  });
  s.sound('tick', cont, 0.3);
  const subs = [['Claude', 'your subscription', 610], ['Codex', 'your subscription', 1310]].map(([a, b, x], i) => {
    const e = s.html(`<div class="sub-chip"><b>${a}</b><span>${b}</span></div>`);
    e.style.left = `${x - 210}px`; e.style.top = '905px';
    s.move(e, { y: [120, 0], opacity: [0, 1] }, { at: s.at(a, -0.05), ease: 'settle' });
    return e;
  });
  s.move(subs, { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 3px rgba(142,140,245,.9)'] }, { at: s.at('that you already'), for: 0.3, ease: 'fade', each: 0.12 });
  s.still = s.at('evidence', 0.9);
}
