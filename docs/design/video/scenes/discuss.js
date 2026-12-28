import { glyph, grow, jiraWindow, openable, sessionWindow, typed, WIN } from './sets.js';
import { onWords } from './jira.js';

const DRAFT = ['Let’s discuss ', '@PLAT-12', ' before any work starts on it. Read it and the code it touches. Then tell me what is not clear, what is missing, and if it is too big for one ticket. When we agree on a change, propose it to me.'];
const MINE = ' We launch in May.';
const ANSWER = 'Yes, split it into those three. Close the original.';
const tool = (g, verb, what, more = '') => `<div class="w-tool">${glyph(g, 13)}<b>${verb}</b><code>${what}</code>${more}</div>`;
const line = (k, words) => `<div class="w-line"><b>${k}</b><span>${words}</span></div>`;

export async function discuss(s) {
  const jira = await jiraWindow(s);
  const ses = await sessionWindow(s, { blocks: [
    ['ask', `<div class="w-you">${DRAFT[0]}<span class="w-at">${DRAFT[1]}</span>${DRAFT[2]}${MINE}</div>`],
    ['t1', tool('ticket', 'Read', 'PLAT-12', '4 comments')], ['t2', tool('file', 'Read', 'src/checkout/Cart.tsx')], ['t3', tool('file', 'Read', 'src/payments/gateway.ts')],
    ['a0', '<div class="w-ai" style="padding-bottom:4px"><p>I read the story and the code. Three things before anyone starts:</p></div>'],
    ['a1', line('Not clear', 'Which wallet comes first? The story says “cards and wallets”.')],
    ['a2', line('Missing', 'What support sees after a refund. No criterion says it.')],
    ['a3', line('Too big', 'It holds three things that can ship on their own: cards, wallets and refunds.')],
    ['gap', '<div style="height:14px"></div>'],
  ] });
  // The study writes these as text; here each opens in its turn.
  const card = ses.$('#thread .card'), rows = [...card.querySelectorAll('.row')];
  const you = openable(ses.$('#thread .you')), said = openable(ses.$('#thread .said'));
  you.firstElementChild.className = 'w-you';
  const results = ['PLAT-101, a draft on the board', 'PLAT-102, a draft on the board', null, 'Done', 'Done', 'Done'].map((words, i) => {
    rows[i].lastElementChild.insertAdjacentHTML('beforeend', words ? `<div class="ok"><span>✓ ${words}</span></div>` : '<div class="dimmed"><span>Left out</span></div>');
    return openable(rows[i].lastElementChild.lastElementChild);
  });
  const holds = rows.map(openable), foot = openable(card.querySelector('.foot'));
  card.style.gap = 0; for (const h of [...holds, foot]) h.style.paddingTop = '9px';
  const cardBox = openable(card);
  cardBox.style.paddingTop = '2px';

  // ---- the menu of the issue ----
  onWords(s, jira, { at: 0, for: 0 });
  const row = jira.$('.jl[data-pick="PLAT-12"]'), r = s.rect(row), spot = { px: r.x + 330, py: r.y + 20 };
  const open = s.at('Open the menu'), choose = s.at('choose Discuss', 0.35);
  s.look({ x: r.x + 400, y: r.y + 130, z: 2.5 }, { at: open - 0.9, for: 1.3 });
  s.point(spot, { at: open + 0.25, for: 0.9 });
  s.click(open + 0.4);
  const menu = s.html(`<div class="menu" style="left:${spot.px + 4}px;top:${spot.py + 4}px"><div><i></i>Open the ticket</div><div data-d><i>${glyph('talk', 15)}</i>Discuss in a session</div></div>`);
  s.move(menu, { opacity: [0, 1], scale: [0.94, 1] }, { at: open + 0.45, for: 0.2, ease: 'out' });
  const item = menu.querySelector('[data-d]');
  s.point(item, { at: choose - 0.12, for: 0.6, dx: -30 });
  s.move(item, { background: ['rgba(135,148,243,0)', 'rgba(135,148,243,1)'], color: ['#ECECEE', '#111111'] }, { at: choose - 0.25, for: 0.1, ease: 'fade' });
  s.click(choose);
  s.hide(menu, choose + 0.14, { for: 0.16 });

  // ---- the session opens on a draft ----
  const opens = s.at('Luna opens', -0.35), send = s.at('send it', 0.35);
  s.look({ x: 960, y: 540, z: 1 }, { at: choose + 0.2, for: 1.1 });
  s.pointerGone(choose + 0.3);
  s.move(ses.frame, { opacity: [0, 1] }, { at: opens, for: 0.35, ease: 'fade' });
  s.move(jira.frame, { opacity: 0 }, { at: opens + 0.4, for: 0.1, ease: 'fade' });
  const dock = ses.$('.w-dock'), hero = ses.$('.w-hero'), fld = ses.$('.w-fld'), draft = ses.$('.w-draft');
  s.move(dock, { y: [-236, -236] }, { at: 0, for: 0 });
  draft.innerHTML = '<span></span><span class="w-at"></span><span></span><span></span>';
  const parts = [...draft.children];
  // The room for the whole draft, before a letter of it is typed.
  [...DRAFT, MINE].forEach((w, i) => { parts[i].textContent = w });
  const tall = fld.offsetHeight;
  s.move(fld, { height: [tall, tall] }, { at: 0, for: 0 });
  const comp = s.rect(ses.$('.w-comp'));
  s.look({ x: 960 + 110, y: comp.y - 236 + comp.h / 2 - 24, z: 2 }, { at: opens + 0.55, for: 1.2 });
  typed(s, DRAFT.map((w, i) => [parts[i], w]), { at: opens + 0.45, for: 1.5 });
  s.type(parts[3], MINE, { at: s.at('Change it', 0.1), for: 0.9 });
  s.sound('open', opens, 0.35);

  // ---- it goes, and the agent reads ----
  const sendButton = ses.$('.w-send'), pressed = s.rect(sendButton);
  s.point({ px: pressed.x + 14, py: pressed.y - 236 + 14 }, { at: send - 0.1, for: 0.7 });
  s.move(s.pointer, { opacity: 1 }, { at: send - 0.8, for: 0.2, ease: 'fade' });
  s.click(send, { sound: 'send' });
  s.pointerGone(send + 0.35);
  const next = ses.doc.createElement('span'), ghost = ses.doc.createElement('span');
  ghost.className = 'w-ghost'; ghost.textContent = 'Message Claude Code…';
  for (const e of [next, ghost]) { e.style.cssText = 'position:absolute;left:14px;top:10px;white-space:nowrap'; fld.append(e) }
  s.move(draft, { opacity: [1, 0] }, { at: send + 0.05, for: 0.12, ease: 'fade' });
  s.move(fld, { height: 42 }, { at: send + 0.1, for: 0.55, ease: 'glide' });
  s.move(hero, { opacity: [1, 0] }, { at: send + 0.05, for: 0.25, ease: 'fade' });
  s.move(dock, { y: 0 }, { at: send + 0.1, for: 0.65, ease: 'glide' });
  s.move(ghost, { opacity: [0, 1] }, { at: send + 0.5, for: 0.25, ease: 'fade' });

  const block = name => ses.block(name), flow = s.rect(ses.$('.w-flow'));
  // The window's end over the captions, at any zoom.
  const thread = z => ({ x: flow.x + flow.w / 2, y: WIN.y + WIN.h - 395 / z, z });
  s.look(thread(1.7), { at: send + 0.15, for: 1.2 });
  grow(s, block('ask'), send + 0.2);
  const reads = s.at('The agent reads');
  grow(s, block('t1'), s.at('the issue, its'), { for: 0.35 });
  grow(s, block('t2'), s.at('its comments', 0.15), { for: 0.35 });
  grow(s, block('t3'), s.at('your code'), { for: 0.35 });
  const pill = ses.$('.w-pill');
  s.draw(t => { const [w, c] = t < send + 0.2 ? ['', ''] : t < s.at('It tells you') + 5 ? ['Working', '#50ABFB'] : t < s.at('When you agree', -0.4) ? ['Your turn', '#5BD69C'] : t < cardAt + 2 ? ['Working', '#50ABFB'] : t < done ? ['Waits for you', '#F0BE52'] : ['Done', '#5BD69C'];
    pill.textContent = w; pill.style.color = c; pill.style.background = c ? `color-mix(in srgb, ${c} 18%, transparent)` : 'none' });
  grow(s, block('a0'), s.at('It tells you', -0.2));
  grow(s, block('a1'), s.at('not clear', -0.1));
  grow(s, block('a2'), s.at('what is missing', 0.25));
  grow(s, block('a3'), s.at('too big'));
  grow(s, block('gap'), s.at('too big', 0.3));

  // ---- your answer ----
  const answer = s.at('You answer', 0.1), sent = answer + 2.35;
  s.move(ghost, { opacity: 0 }, { at: answer - 0.1, for: 0.1, ease: 'fade' });
  s.type(next, ANSWER, { at: answer, for: 1.7 });
  s.move(next, { opacity: [1, 0] }, { at: sent, for: 0.08, ease: 'fade' });
  s.move(ghost, { opacity: 1 }, { at: sent + 0.1, for: 0.2, ease: 'fade' });
  grow(s, you, sent + 0.05);
  s.sound('send', sent, 0.4);

  // ---- one card ----
  const cardAt = s.at('When you agree', 0.5);
  grow(s, said, cardAt - 0.5);
  const full = holds.map(h => h.offsetHeight), bare = full.map((h, i) => h - results[i].offsetHeight), footH = foot.offsetHeight;
  cardBox.style.overflow = 'visible';
  s.move(cardBox, { opacity: [0, 1] }, { at: cardAt, for: 0.3, ease: 'fade' });
  const [top, why] = [...card.children].filter(c => !holds.includes(c) && c !== foot).map(openable);
  grow(s, top, cardAt); grow(s, why, cardAt + 0.1);
  const three = s.at('Here are three');
  holds.forEach((h, i) => { h.style.boxSizing = 'border-box'; s.move(h, { height: [0, bare[i]], opacity: [0, 1] }, { at: i < 3 ? cardAt + 0.5 + i * 0.4 : cardAt + 1.8 + (i - 3) * 0.3, for: 0.45, ease: 'out' }) });
  s.move(foot, { height: [0, footH], opacity: [0, 1] }, { at: cardAt + 2.75, for: 0.45, ease: 'out' });
  s.sound('pop', cardAt, 0.35);
  // The thread keeps its end in view, so the top of a tall card is over the edge: the thread goes down to read it, as a hand scrolls.
  const inner = ses.$('.w-flow'), room = ses.$('.w-thread').clientHeight, tallCard = bare.reduce((a, b) => a + b, 0) + footH + top.offsetHeight + why.offsetHeight + 40;
  const over = Math.max(0, tallCard - room + 60);
  s.look(thread(1.3), { at: cardAt - 0.2, for: 1.4 });
  s.move(inner, { y: [0, over] }, { at: three - 0.7, for: 0.9, ease: 'glide' });
  const cardTop = WIN.y + 52 + room - 14 - tallCard + 30 + over;
  s.look({ x: flow.x + flow.w / 2, y: cardTop + 215, z: 1.95 }, { at: three - 0.6, for: 1.2 });
  // What the voice names, on the three stories.
  const words = (word, at) => rows.slice(0, 3).forEach((r, i) => {
    const m = r.querySelector('.m');
    m.innerHTML = m.innerHTML.replace(word, `<span class="said-${at}">${word}</span>`);
    s.move(m.querySelector(`.said-${at}`), { color: ['rgba(236,236,238,.62)', 'rgb(169,167,255)'] }, { at: s.at(at === 'epic' ? 'the same epic' : 'linked to') + i * 0.12, for: 0.3, ease: 'fade' });
  });
  words('under PLAT-9', 'epic'); words('linked to PLAT-12', 'link');

  // ---- one of them can wait ----
  const untick = s.at('Untick it', 0.3), box = rows[2].querySelector('.box'), count = card.querySelector('.b.primary');
  s.look({ x: flow.x + flow.w / 2 - 60, y: cardTop + tallCard - 30 - 390 / 2.05, z: 2.05 }, { at: s.at('Do you not want') - 0.2, for: 1.1 });
  const boxAt = { px: flow.x + 20 + 15 + 6.5, py: cardTop + top.offsetHeight + why.offsetHeight + bare[0] + bare[1] + 32 };
  s.point(boxAt, { at: untick - 0.1, for: 0.8 });
  s.move(s.pointer, { opacity: 1 }, { at: untick - 0.85, for: 0.2, ease: 'fade' });
  s.click(untick);
  const pressApply = s.at('press Apply', 0.55), rest = [0, 1, 3, 4, 5], each = 0.36;
  const doneAt = i => pressApply + 0.4 + rest.indexOf(i) * each, done = doneAt(5) + 0.35;
  s.draw(t => {
    box.classList.toggle('on', t < untick); box.firstElementChild.style.visibility = t < untick ? '' : 'hidden';
    rows[2].classList.toggle('off', t >= untick);
    count.textContent = t < untick + 0.05 ? 'Apply 6 changes' : 'Apply 5 changes';
    for (const b of card.querySelectorAll('.foot .b')) b.classList.toggle('no', t >= pressApply);
    const n = rest.filter(i => t >= doneAt(i)).length;
    card.querySelector('.foot span').textContent = t < pressApply ? 'Nothing is written until you press it' : `${n} of 5 done`;
    card.classList.toggle('waits', t < pressApply);
    for (const i of rest) rows[i].querySelector('.box').classList.toggle('dim', t >= pressApply);
  });

  // ---- apply ----
  const toFoot = s.at('Nothing is written', 0.1), apply = { px: flow.x + 20 + 15 + 58, py: WIN.y + 52 + room - 14 - 12 - 15 };
  s.move(inner, { y: 0 }, { at: toFoot, for: 0.9, ease: 'glide' });
  s.look({ x: flow.x + flow.w / 2 - 40, y: WIN.y + 52 + room + 20 - 390 / 1.95, z: 1.95 }, { at: toFoot, for: 1.1 });
  s.point(apply, { at: pressApply - 0.12, for: 1.2 });
  s.move(count, { scale: [1, 0.96] }, { at: pressApply - 0.03, for: 0.06, ease: 'fade' });
  s.move(count, { scale: 1 }, { at: pressApply + 0.06, for: 0.15, ease: 'fade' });
  s.click(pressApply, { sound: 'approve', gain: 0.5 });
  s.pointerGone(pressApply + 0.5);
  s.look(thread(1.3), { at: pressApply + 0.35, for: 1 });
  holds.forEach((h, i) => {
    const at = i === 2 ? pressApply + 0.1 : doneAt(i);
    s.move(h, { height: full[i] }, { at, for: 0.3, ease: 'out' });
    s.move(results[i], { opacity: [0, 1] }, { at, for: 0.2, ease: 'fade' });
    if (i !== 2) s.sound('tick', at, 0.35);
  });
  s.sound('finish', done, 0.4);

  // ---- and there they are ----
  const after = await jiraWindow(s, 'jiraAfter', { pick: 'PLAT-101' }), board = await s.study('board', { hash: '#look=dark', ...WIN });
  const inJira = s.at('Now Jira has', -0.45), onBoard = s.at('and your board', -0.1);
  s.look({ x: WIN.x + 838, y: WIN.y + 330, z: 1.54 }, { at: inJira - 0.1, for: 0.9 });
  s.move(after.frame, { opacity: [0, 1] }, { at: inJira, for: 0.35, ease: 'fade' });
  s.move(ses.frame, { opacity: 0 }, { at: inJira + 0.36, for: 0.05, ease: 'fade' });
  const lit = { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 2px rgba(142,140,245,.9)'] };
  s.move(['PLAT-101', 'PLAT-102'].map(k => after.$(`.jl[data-pick="${k}"]`)), lit, { at: inJira + 0.45, for: 0.3, ease: 'fade', each: 0.15 });
  s.move(board.frame, { opacity: [0, 1] }, { at: onBoard, for: 0.35, ease: 'fade' });
  s.look({ x: WIN.x + 620, y: WIN.y + 310, z: 1.62 }, { at: onBoard - 0.1, for: 0.9 });
  const drafts = board.$$('.k').slice(0, 2);
  s.move(drafts, { y: [18, 0], opacity: [0, 1] }, { at: onBoard + 0.35, ease: 'arrive', each: 0.16 });
  s.move(drafts, { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 2px rgba(142,140,245,.9)'] }, { at: onBoard + 0.5, for: 0.3, ease: 'fade', each: 0.16 });
  s.sound('pop', onBoard + 0.35, 0.35);
  s.still = cardAt + 4.2;
}
