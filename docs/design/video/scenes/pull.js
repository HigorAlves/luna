import { WIN, grow } from './sets.js';

const GIT = { ...WIN, x: 2240 }, LAST = 4320;
const PROOF = [
  ['Tests', '128 of 128 pass', `<ul class="tests">${['Pays with Visa', 'Pays with Mastercard', 'Refuses a bad card', 'Shows a receipt'].map(w => `<li><i class="yes">✓</i><span>${w}</span></li>`).join('')}</ul>`],
  ['Checks', '9 of 9 pass', `<div class="segs">${'<i class="on"></i>'.repeat(9)}</div><ul class="tests">${['Lint and types', 'Build', 'Security'].map(w => `<li><i class="yes">✓</i><span>${w}</span></li>`).join('')}</ul>`],
  ['Pictures', 'from a real browser', `<div class="shots">${['Card form', 'Paid', 'Receipt', 'Recording 0:21'].map((w, i) => `<figure><div class="sh s${i}"></div><figcaption>${w}</figcaption></figure>`).join('')}</div>`],
];
const line = (state, k, v) => `<div class="mb-r"><i class="${state}">${state === 'ok' ? '✓' : '!'}</i><span>${k}</span><b>${v}</b></div>`;
const MERGE = `<div class="mb"><header><b class="mb-w">Blocked: waiting on a review</b><b class="mb-g">Ready to merge</b><small>GitHub says</small></header>
  ${line('ok', 'Checks', '9 of 9 passed')}<div class="mb-r" data-look><i class="wait">!</i><i class="ok">✓</i><span>Review</span><b class="a">a review is still missing</b><b class="b">ana approved</b></div>${line('ok', 'Threads', 'none open')}${line('ok', 'Branch', 'up to date with main')}</div>`;
const CHOICES = ['Never', 'Low risk', 'Medium, when review is required', 'Low and medium'];
const SETTING = `<div class="mb"><header><b>Ship &amp; review</b><small>Projects · shop</small></header>
  <div class="mb-s"><span>Merge</span><u>Squash</u></div><div class="mb-s"><span>Merges by itself<small>Once a shipped PR is ready</small></span><u data-pick>Never<em>⌄</em></u></div>
  <div class="mb-m">${CHOICES.map((w, i) => `<p><i>${i ? '' : '✓'}</i>${w}</p>`).join('')}</div></div>`;

export async function pull(s) {
  // ---- it arrives with its proof ----
  const pr = s.html('<div class="big pr" style="left:460px;top:96px;width:1000px;padding:34px 44px;gap:16px"><b class="tk-k" style="font-size:28px">acme/app #42 · LUNA-53</b><span class="tk-t">feat: pay by card</span></div>');
  s.move(pr, { y: [520, 0], opacity: [0, 1], scale: [0.86, 1] }, { at: 0.35, ease: 'settle' });
  s.sound('finish', 0.5, 0.35);
  PROOF.forEach(([title, sum, body], i) => {
    const e = s.html(`<div class="proof"><h4>${title}<small>${sum}</small></h4>${body}</div>`), at = s.at(['the tests', 'the checks', 'the pictures'][i], -0.1);
    e.style.left = `${120 + i * 575}px`;
    s.move(e, { y: [-190, 0], opacity: [0, 1], scale: [0.9, 1] }, { at, ease: 'settle' });
    s.move([...e.querySelectorAll('.yes, figure')], { opacity: [0, 1] }, { at: at + 0.18, for: 0.2, ease: 'fade', each: 0.08 });
    s.sound('tick', at + 0.1, 0.3);
  });

  // ---- Git mode ----
  const hash = page => `#view=needs&page=${page}&pick=42&insp=on&api=hide&look=dark`;
  const list = await s.study('git', { hash: hash('list'), ...GIT }), rv = await s.study('git', { hash: hash('review'), ...GIT });
  const read = s.at('Read it', -0.35), opens = s.at('Git mode', 0.62);
  s.look({ x: GIT.x + 720, y: 540, z: 1.06 }, { at: read, for: 1.05 });
  s.point(list.$('.ifoot .primary'), { at: opens - 0.05, for: 0.7 }); s.click(opens);
  s.move(rv.frame, { opacity: [0, 1] }, { at: opens + 0.05, for: 0.12, ease: 'fade' });
  const near = { x: GIT.x + 1000, y: GIT.y + 312, z: 1.62 };
  s.look(near, { at: opens + 0.15, for: 1.0 });

  // A comment on a line.
  const lines = rv.$$('.dl'), mine = lines.find(e => e.textContent.includes('receiptOf')), say = s.at('comment on it', 0.55);
  mine.insertAdjacentHTML('afterend', `<div class="wrap" style="overflow:hidden"><div class="ith" style="padding:9px 10px 10px"><b>Comment on charge.ts:25</b><div class="rep" style="margin:7px 0 0"><span class="words"></span></div></div></div>`);
  const box = mine.nextElementSibling, words = box.querySelector('.words'); words.style.color = 'var(--w-fg)';
  s.point(mine, { at: say - 0.08, for: 0.55, dx: -150 }); s.click(say, { gain: 0.35 }); s.pointerGone(say + 0.3);
  s.move(mine, { boxShadow: ['inset 3px 0 0 rgba(142,140,245,0)', 'inset 3px 0 0 rgba(142,140,245,1)'] }, { at: say, for: 0.2, ease: 'fade' });
  grow(s, box, say, { for: 0.35 });
  s.type(words, 'Send the receipt by mail too.', { at: say + 0.25, for: 0.75 });

  // The answer to a review, written by a session, sent by a click.
  const thread = rv.$('[data-ana]'), ask = s.at('ask a session', -0.05), card = await s.study('card', { hash: '#state=github&look=dark', x: GIT.x + 985, y: GIT.y + 104, w: 560, h: 900 });
  card.doc.body.prepend(card.$('#thread'));
  card.frame.style.height = `${card.$('.card').offsetHeight}px`;
  s.move(thread, { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 2px rgba(142,140,245,1)'] }, { at: ask, for: 0.3, ease: 'fade' });
  s.move(card.frame, { opacity: [0, 1] }, { at: s.at('draft', -0.25), for: 0.25, ease: 'fade' });
  s.move(card.frame, { x: [110, 0], scale: [0.96, 1] }, { at: s.at('draft', -0.25), ease: 'settle' });
  s.sound('open', s.at('draft', -0.2), 0.3);
  const send = s.at('to a review', 0.95), after = s.at('Luna merges', -0.15);
  s.move(s.pointer, { opacity: 1 }, { at: send - 0.8, for: 0.2, ease: 'fade' });
  s.point(card.$('.foot .primary'), { at: send - 0.06, for: 0.8 }); s.click(send, { sound: 'send' });
  thread.querySelector('.cm').insertAdjacentHTML('afterend', `<div style="overflow:hidden"><div class="cm"><span class="av lg" style="background:#8794F3">Y</span><div><b>You</b><span class="at">now</span><div>The key is the cart’s, so the gateway takes the money one time.</div></div></div></div>`);
  grow(s, thread.children[1], send + 0.12, { for: 0.35 });
  s.pointerGone(after);

  // ---- who decides ----
  s.look({ x: LAST + 960, y: 540, z: 1 }, { at: after, for: 1.1 });
  const boxes = [MERGE, SETTING].map((m, i) => { const e = s.html(m); e.style.left = `${LAST + (i ? 990 : 110)}px`; return e });
  const looked = s.at('looked at', 0.05), decide = s.at('You decide', -0.1), look = boxes[0].querySelector('[data-look]'), swap = (a, b, at) => { s.move(a, { opacity: [1, 0] }, { at, for: 0.15, ease: 'fade' }); s.move(b, { opacity: [0, 1] }, { at: at + 0.05, for: 0.2, ease: 'fade' }) };
  s.show(boxes[0], after + 0.35, { from: 60, ease: 'settle' });
  swap([look.querySelector('.wait'), look.querySelector('.a')], [look.querySelector('.ok'), look.querySelector('.b')], looked);
  swap(boxes[0].querySelector('.mb-w'), boxes[0].querySelector('.mb-g'), looked + 0.15);
  s.move(boxes[0], { borderColor: ['rgba(214,151,21,.8)', 'rgba(91,214,156,.8)'] }, { at: looked + 0.15, for: 0.3, ease: 'fade' });
  s.sound('approve', looked + 0.1, 0.4);
  s.show(boxes[1], decide, { from: 60, ease: 'settle' });
  const pick = boxes[1].querySelector('[data-pick]'), menu = boxes[1].querySelector('.mb-m'), open = s.at('how much', 0.1), rows = [...menu.children];
  s.move(s.pointer, { opacity: 1 }, { at: open - 0.75, for: 0.2, ease: 'fade' });
  s.point(pick, { at: open - 0.05, for: 0.7 }); s.click(open);
  s.move(menu, { opacity: [0, 1] }, { at: open, for: 0.15, ease: 'fade' });
  s.move(menu, { scale: [0.94, 1] }, { at: open, ease: 'pop' });
  s.point(rows[3], { at: open + 1.15, for: 0.9 });
  s.draw(t => rows.forEach((r, i) => { const at = open + 0.4 + i * 0.2; r.style.background = t >= at && (t < at + 0.2 || i === 3) ? '#8794F3' : ''; r.style.color = r.style.background ? '#111' : '' }));
  s.still = s.at('draft', 0.95);
}
