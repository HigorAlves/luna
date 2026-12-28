const W = 680, SPOT = [[960, 540], [2070, 540], [960, 1170], [2070, 1170]];
const ROWS = [
  ['In progress', '#50ABFB', [['LUNA-22', 'Sign in with a passkey', 'Build · writes the tests'], ['LUNA-16', 'Import the price list', 'Build · just started'], ['LUNA-15', 'Search the catalog', 'Plan · writes the steps']]],
  ['Waits for you', '#F0BE52', [['LUNA-19', 'The cart forgets the coupon', 'PR #31 is ready to merge'], ['LUNA-53', 'Pay by card', 'A draft: start it on the board']]],
];
const STATUS = `<div class="stat"><p class="stat-q">What is in progress, and what waits for me?</p>${ROWS.map(([h, c, rows]) => `<h5><i style="background:${c}"></i>${h}</h5>${rows.map(([k, t, w]) => `<div class="stat-r"><b>${k}</b><span>${t}</span><em>${w}</em></div>`).join('')}`).join('')}</div>`;

/** Four cards, two by two. The camera goes to each on its word, and stays while it is read. */
export async function decide(s) {
  const cards = [];
  const place = (i, h) => ({ x: SPOT[i][0], y: SPOT[i][1], h });
  for (const [i, [state, label]] of [['edit', 'Write better text'], ['drop', 'Close what nobody needs'], ['triage', 'Answer triage']].entries()) {
    const st = await s.study('card', { hash: `#state=${state}&look=dark`, x: SPOT[i][0] - W / 2, y: 0, w: W, h: 900 });
    st.doc.body.prepend(st.$('#thread'));
    const h = st.$('.card').offsetHeight;
    st.frame.style.height = `${h}px`; st.frame.style.top = `${SPOT[i][1] - h / 2}px`;
    cards.push({ el: st.frame, st, label, ...place(i, h) });
  }
  const own = s.html(STATUS); own.style.cssText = `left:${SPOT[3][0] - W / 2}px;width:${W}px`;
  own.style.top = `${SPOT[3][1] - own.offsetHeight / 2}px`;
  cards.push({ el: own, label: 'Or just ask', ...place(3, own.offsetHeight) });

  const starts = [s.at('Write a better', -0.75), s.at('Close a ticket', -0.55), s.at('Answer the questions', -0.55), s.at('Or just ask', -0.5)];
  const eye = c => { const z = Math.min(1.85, 850 / (c.h + 84)); return { x: c.x + (c === cards[0] ? 104 : 0), y: c.y - 34 + 70 / z, z } };
  // All four, small, while the voice names them; then one at a time.
  s.look({ x: 1515, y: 876, z: 0.78 }, { at: 0, for: 0 });
  cards.forEach((c, i) => {
    const title = s.html(`<h3 class="strip-h">${c.label}</h3>`);
    title.style.cssText = `left:${c.x - W / 2}px;width:${W}px;top:${c.y - c.h / 2 - 62}px`;
    s.move([c.el, title], { y: [120, 0], opacity: [0, 1] }, { at: 0.1 + i * 0.16, ease: 'settle' });
    s.look(eye(c), { at: starts[i], for: i ? 1.05 : 1.2 });
  });
  s.sound('open', 0.3, 0.25);
  const lit = (el, at) => s.move(el, { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 2px rgba(142,140,245,.95)'] }, { at, for: 0.3, ease: 'fade' });
  const tiles = i => cards[i].st.$$('.tile');

  // The same words go to two places.
  lit(tiles(0).slice(0, 3), s.at('better description', 0.1));
  const both = [['Jira', 'PLAT-40'], ['The board', 'LUNA-31']].map(([a, b], i) => {
    const e = s.html(`<div class="goes"><i>✓</i><b>${a}</b><span>${b}</span></div>`);
    e.style.cssText = `left:${cards[0].x + W / 2 + 26}px;top:${540 - 70 + i * 74}px`;
    s.move(e, { x: [-60, 0], opacity: [0, 1] }, { at: s.at(i ? 'the board' : 'Jira', -0.05), ease: 'settle' });
    return e;
  });
  s.sound('tick', s.at('Jira'), 0.3); s.sound('tick', s.at('the board'), 0.3);
  s.hide(both, starts[1] + 0.2);
  lit(tiles(1)[0], s.at('the reason', -0.05));
  lit(tiles(2)[0], s.at('the questions', -0.05));

  // The question, then the answer row by row.
  const q = own.querySelector('.stat-q'), parts = [...own.querySelectorAll('h5, .stat-r')], first = s.at('what is in', 0.2), wait = s.at('what waits', 0);
  s.type(q, q.textContent, { at: starts[3] + 0.75, for: 0.9 });
  parts.forEach((e, i) => s.show(e, i < 4 ? first + i * 0.13 : wait + (i - 4) * 0.13, { from: 10 }));
  s.still = s.at('the board', 0.6);
}
