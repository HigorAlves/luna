import { glyph } from './sets.js';

const BOARD = { x: 160, y: 30, w: 1600, h: 900 }, HERO = 'LUNA-53', Z = 1.39;
// Under the cards, as wide as the eight stages.
const PANEL = { x: BOARD.x + 236, y: BOARD.y + 366, w: 1346, h: 384 };
const li = (words, mark = '') => `<li>${mark}<span>${words}</span></li>`;
const file = (g, name, more = '') => `<li><em>${glyph(g, 17)}</em><code>${name}</code><small>${more}</small></li>`;
const CODE = `export function CardForm({ order }) {
  const pay = usePayment(order.id);
  return (
    <form onSubmit={pay.send}>
      <CardNumber /> <Expiry /> <Code />
      <Button>Pay {price(order.total)}</Button>
    </form>
  );
}`;
const PANELS = {
  triage: ['Triage', '1fr 1.2fr', `<div><h4>Reads</h4><ul>${file('ticket', 'PLAT-101', '2 criteria')}${file('file', 'src/checkout/Cart.tsx')}${file('file', 'src/payments/gateway.ts')}${file('file', 'docs/payments.md')}</ul></div>
    <div class="gate"><h5>Question for you</h5><b>Does the shop take American Express on day one?</b><p class="opt"><i></i>No, Visa and Mastercard only</p><p class="opt"><i></i>Yes, all three</p><div class="acts"><span class="btn pri">Answer</span></div></div>`],
  plan: ['Plan', '1.15fr .9fr 1fr 1.45fr', `<div><h4>Steps</h4><ol>${['Add the card form', 'Send the payment to the gateway', 'Save the receipt', 'Show each error in the form'].map(w => li(w)).join('')}</ol></div>
    <div><h4>Risks</h4><ul class="flags"><li><b class="pill warn">Medium</b></li>${li('Touches money', '<em>!</em>')}${li('New public route', '<em>!</em>')}</ul></div>
    <div><h4>Tests</h4><ul class="flags">${['Pays with Visa', 'Pays with Mastercard', 'Refuses a bad card', 'Shows a receipt'].map(w => li(w, '<em class="dot"></em>')).join('')}</ul></div>
    <div class="col"><div class="gate"><h5>Plan approval</h5><b>Approve the plan?</b><div class="acts"><span class="btn">Send back…</span><span class="btn pri">Approve…</span></div></div>
      <div class="low"><b>LUNA-16 · Import the price list</b><span class="pill good">Risk low</span><p></p><div class="bar"><i></i></div></div>
      <div class="set"><span>Approve plans after</span><span class="val"><u>10 min</u><u>Off: only your click</u></span></div></div>`],
  build: ['Build', '.8fr 1.2fr', `<div><h4>Tests first</h4><ul class="tests">${['pays with Visa', 'pays with Mastercard', 'refuses a bad card', 'shows a receipt'].map(w => `<li><i class="no">✕</i><i class="yes">✓</i><span>${w}</span></li>`).join('')}</ul><p class="sum"></p></div>
    <div class="code"><h6>src/checkout/CardForm.tsx</h6><pre></pre></div>`],
  verify: ['Verify', '.8fr 1.2fr', `<div><h4>Your checks</h4><ul class="tests">${['Lint', 'Types', '128 of 128 tests', 'Build'].map(w => `<li><i class="spin"></i><i class="yes">✓</i><span>${w}</span></li>`).join('')}</ul></div>
    <div><h4>Review <small>6 files · <u class="add">+240</u> <u class="rem">−12</u></small></h4><div class="find"><code>src/payments/amount.ts:18</code><b>It rounds the amount two times</b><p>49.995 becomes 50.00, and then 50.</p><span class="pill warn">Found</span><span class="pill good">Fixed</span></div><p class="clean"><i>✓</i>Nothing else in the change needs you</p></div>`],
  evidence: ['Evidence', '1.35fr 1fr', `<div class="web"><div class="web-bar"><i></i><i></i><i></i><span>localhost:3000/checkout</span></div><div class="web-page"><div><small>Your order</small><b>Desk lamp</b><p>1 × $48.00</p><hr><b class="tot">Total $48.00</b></div>
      <div class="form"><label>Card number</label><p class="in" data-n></p><div><p class="in" data-e></p><p class="in" data-c></p></div><span class="pay">Pay $48.00</span></div><div class="paid"><i>✓</i><b>Paid</b><p>The receipt is on its way</p></div></div></div>
    <div><div class="shots">${['Card form', 'Paid', 'Receipt', 'Recording 0:21'].map((w, i) => `<figure><div class="sh s${i}"></div><figcaption>${w}</figcaption></figure>`).join('')}</div></div>`],
  ship: ['Ship', '1fr 1fr', `<div class="prr"><small>acme/app #42</small><b>feat: pay by card</b><div class="segs">${'<i></i>'.repeat(9)}</div><p class="sum2"></p></div>
    <div><ul class="tests big3">${['Checks', 'Review', 'Up to date with main'].map(w => `<li><i class="spin"></i><i class="yes">✓</i><span>${w}</span></li>`).join('')}</ul><div class="ready"><i>✓</i>Ready to merge</div></div>`],
};

export async function factory(s) {
  const st = await s.study('factory', { hash: '#look=dark&width=1600', ...BOARD }), { board } = st.win;
  // A column scrolls, so it would cut the card that travels to it.
  st.doc.head.insertAdjacentHTML('beforeend', '<style>.grid.nolanes .cell { overflow: visible }</style>');
  const hero = board.BUSY.find(t => t.k === HERO), draft = { ...hero };

  // ---- the ticket's states, each on its word ----
  const start = s.at('the factory work', 0.35), T = {
    triage: s.at('Triage reads', -0.35), asks: s.at('and asks when', 0.1), answered: s.at('is missing', 0.6), plan: s.at('Plan writes', -0.2), gate: s.at('then it asks', 0.1),
    build: s.at('Build writes', -0.25), code: s.at('and then the code', -0.05), verify: s.at('Verify runs', -0.25), review: s.at('and reviews'), evidence: s.at('For a web app', 0.15), ship: s.at('Ship watches', -0.25), ready: s.at('it is ready', 0.2) };
  const STATES = [
    [0, {}],
    [T.triage, { s: 'triage', st: 'working', act: 'Reading the ticket' }], [T.asks, { s: 'triage', st: 'question', q: 'American Express on day one?', clock: '1m' }], [T.answered, { s: 'triage', st: 'working', act: 'Has your answer' }],
    [T.plan, { s: 'plan', st: 'working', act: 'Writing the plan', spend: 0.21 }], [T.gate, { s: 'plan', st: 'gate', clock: '1m of 1h', crit: [0, 4], spend: 0.46 }],
    [T.build, { s: 'build', st: 'working', act: 'Writing the tests', phase: [1, 5], crit: [0, 4], spend: 0.52 }], [T.code, { s: 'build', st: 'working', act: 'Writing the code', phase: [4, 5], crit: [3, 4], diff: [240, 12], spend: 1.34 }],
    [T.verify, { s: 'verify', st: 'working', act: 'Running your checks', phase: [1, 3], crit: [4, 4], diff: [240, 12], spend: 1.40 }], [T.review, { s: 'verify', st: 'working', act: 'Reviewing the change', phase: [2, 3], crit: [4, 4], diff: [240, 12], spend: 1.62 }],
    [T.evidence, { s: 'evidence', st: 'working', act: 'Using the app', crit: [4, 4], diff: [240, 12], spend: 1.90 }],
    [T.ship, { s: 'ship', st: 'watching', act: 'Watching CI · 6 of 9', crit: [4, 4], diff: [240, 12], spend: 2.05 }], [T.ready, { s: 'ship', st: 'ready', crit: [4, 4], diff: [240, 12], spend: 2.05 }],
  ].map(([at, change]) => ({ at, change }));
  const put = i => { for (const k of Object.keys(hero)) delete hero[k]; Object.assign(hero, draft, STATES[i].change); board.render() };
  const cards = () => new Map(st.$$('#win .k').map(e => [e.querySelector('.key')?.textContent, e]));
  // Where each card is in each state, so that a card travels between two places and does not jump.
  STATES.forEach((state, i) => { put(i); state.at0 = new Map([...cards()].map(([k, e]) => [k, e.getBoundingClientRect()])) });
  let shown = STATES.length - 1;
  const TRAVEL = 0.75, ease = Motion.cubicBezier(0.5, 0, 0.12, 1);
  s.draw(t => {
    const i = STATES.findLastIndex(x => t >= x.at);
    if (i !== shown) { put(i); shown = i }
    const p = i ? Math.min(1, (t - STATES[i].at) / TRAVEL) : 1, k = 1 - ease(p);
    for (const [key, el] of cards()) {
      const to = STATES[i].at0.get(key), from = STATES[Math.max(0, i - 1)].at0.get(key), mine = key === HERO, far = mine && from.x !== to.x;
      el.style.transform = p < 1 && from ? `translate(${(from.x - to.x) * k}px, ${(from.y - to.y) * k - (far ? Math.sin(Math.PI * ease(p)) * 16 : 0)}px) scale(${far ? 1 + Math.sin(Math.PI * ease(p)) * 0.07 : 1})` : '';
      if (mine) { el.style.position = 'relative'; el.style.zIndex = 9; el.style.boxShadow = `0 0 0 2px rgba(142,140,245,${Math.min(1, Math.max(0, (t - 0.5) / 0.3))}), 0 ${far && p < 1 ? 18 : 6}px ${far && p < 1 ? 40 : 18}px rgba(0,0,0,.4)` }
    }
  });
  for (const { at, change } of STATES.slice(1)) if (!STATES.some(x => x.at < at && x.change.s === change.s)) s.sound('blip', at + 0.55, 0.3);

  // ---- the camera, and the start ----
  s.move(st.frame, { y: [70, 0], scale: [0.96, 1] }, { at: 0, ease: 'settle' });
  const near = { x: BOARD.x + 910, y: BOARD.y + 86 + 540 / Z, z: Z };
  s.look(near, { at: 0.55, for: 1.35 });
  const first = STATES[0].at0.get(HERO), startAt = { px: BOARD.x + first.x + first.width - 34, py: BOARD.y + first.y + 17 };
  s.point(startAt, { at: start - 0.05, for: 0.8 });
  s.click(start); s.pointerGone(start + 0.4);

  // ---- a panel a stage, under its column ----
  const panels = {}, order = Object.keys(PANELS);
  order.forEach((name, i) => {
    const [title, cols, body] = PANELS[name], at = T[name] + 0.3, until = i + 1 < order.length ? T[order[i + 1]] - 0.02 : Infinity;
    const el = panels[name] = s.html(`<div class="sp sp-${name}"><header><b>${title}</b><span>LUNA-53 · Pay by card</span></header><div class="sp-b" style="grid-template-columns:${cols}">${body}</div></div>`);
    el.style.cssText = `left:${PANEL.x}px;top:${PANEL.y}px;width:${PANEL.w}px;height:${PANEL.h}px`;
    s.show(el, at, { from: 26, ease: 'settle' });
    if (until < Infinity) s.hide(el, until, { to: -14, for: 0.22 });
    // A small roof over the panel points at the column that it is about.
    const notch = document.createElement('i'), col = STATES.find(x => x.change.s === name).at0.get(HERO);
    notch.className = 'sp-n'; notch.style.left = `${BOARD.x + col.x + col.width / 2 - PANEL.x - 11}px`; el.append(notch);
  });
  const $ = (name, sel) => [...panels[name].querySelectorAll(sel)], one = (name, sel) => $(name, sel)[0];
  const colour = (el, prop, from, to, at, length = 0.2) => s.move(el, { [prop]: [from, to] }, { at, for: length, ease: 'fade' });

  // Triage: what it reads, then the question.
  const reads = $('triage', 'li'), on = [s.at('the ticket', 0, 1), s.at('and the code'), s.at('and the code', 0.25), s.at('and the code', 0.5)];
  reads.forEach((e, i) => s.show(e, on[i], { from: 12 }));
  s.show(one('triage', '.gate'), T.asks, { from: 22, ease: 'settle' });
  const picked = T.asks + 1.2, opt = $('triage', '.opt')[0];
  s.move(s.pointer, { opacity: 1 }, { at: picked - 0.75, for: 0.2, ease: 'fade' });
  s.point(opt.querySelector('i'), { at: picked - 0.08, for: 0.7, dx: 3, dy: 3 }); s.click(picked);
  colour(opt, 'background', 'rgba(142,140,245,0)', 'rgba(142,140,245,.24)', picked); s.mark(opt, 'on', picked);
  s.point(one('triage', '.btn'), { at: T.answered - 0.12, for: 0.45 }); s.click(T.answered - 0.05, { sound: 'send' });

  // Plan: three lists, the gate, and the plan that needs no click.
  const cols = $('plan', '.sp-b > div');
  [['the steps', 0], ['the risks', 1], ['and the tests', 2]].forEach(([w, i]) => { const at = s.at(w, -0.05); s.show(cols[i].firstElementChild, at, { from: 8 }); s.show([...cols[i].querySelectorAll('li')], at + 0.06, { from: 10, each: 0.07 }) });
  const gate = one('plan', '.gate'), low = one('plan', '.low'), set = one('plan', '.set'), lowAt = s.at('A low-risk', -0.1), off = s.at('turn that off', 0.35), approve = T.build - 0.35;
  s.show(gate, T.gate, { from: 22, ease: 'settle' });
  s.show(low, lowAt, { from: 18, ease: 'settle' }); s.show(set, s.at('and you can turn', -0.1), { from: 14, ease: 'settle' });
  const left = low.querySelector('p'), bar = low.querySelector('.bar i');
  s.draw(t => { const p = Math.min(1, Math.max(0, (t - s.at('after ten', -0.2)) / 1.4)); left.innerHTML = p < 1 ? `Approves itself at 10:24, in <u>${Math.ceil(10 * (1 - p))} m</u>` : '<u>✓ Approved by itself at 10:24</u>'; bar.style.width = `${p * 100}%` });
  const [ten, never] = set.querySelectorAll('.val u');
  s.point(set.querySelector('.val'), { at: off - 0.05, for: 0.7 }); s.click(off);
  s.draw(t => { ten.style.display = t < off ? '' : 'none'; never.style.display = t < off ? 'none' : '' });
  s.point(gate.querySelector('.pri'), { at: approve - 0.04, for: 0.45 }); s.click(approve, { sound: 'approve', gain: 0.5 }); s.pointerGone(approve + 0.35);

  // Build: red, then the code, then green.
  const tests = $('build', 'li'), sum = one('build', '.sum'), pre = one('build', 'pre'), red = i => s.at('the failing tests', -0.15) + i * 0.24, green = i => s.at('makes them pass', -0.1) + i * 0.2;
  tests.forEach((e, i) => { s.show(e, red(i), { from: 10 }); s.move(e.children[0], { opacity: [1, 0] }, { at: green(i), for: 0.1, ease: 'fade' }); s.move(e.children[1], { opacity: [0, 1], scale: [0.5, 1] }, { at: green(i), ease: 'pop' }) });
  s.draw(t => { const n = tests.filter((_, i) => t >= green(i)).length, all = tests.filter((_, i) => t >= red(i)).length; sum.textContent = all ? n ? `${n} of 4 pass` : `${all} fail, as they must` : ''; sum.style.color = n === 4 ? 'var(--green)' : n ? 'var(--ink-2)' : 'var(--red)' });
  s.type(pre, CODE, { at: T.code, for: green(0) - T.code + 0.25 });
  s.show(one('build', '.code'), T.code - 0.35, { from: 20, ease: 'settle' });
  s.sound('error', red(3) + 0.1, 0.16); s.sound('finish', green(3), 0.3);

  // Verify: your checks, then the review.
  $('verify', 'li').forEach((e, i) => { const at = s.at('runs your checks', 0.15) + i * 0.32; s.move(e.children[0], { opacity: [1, 0] }, { at, for: 0.1, ease: 'fade' }); s.move(e.children[1], { opacity: [0, 1], scale: [0.5, 1] }, { at, ease: 'pop' }) });
  const find = one('verify', '.find'), [found, fixed] = find.querySelectorAll('.pill'), fix = s.at('the change', 0.55);
  s.show($('verify', '.sp-b > div')[1].firstElementChild, T.review, { from: 10 }); s.show(find, T.review + 0.15, { from: 18, ease: 'settle' });
  s.move(found, { opacity: [1, 0] }, { at: fix, for: 0.12, ease: 'fade' }); s.move(fixed, { opacity: [0, 1], scale: [0.7, 1] }, { at: fix, ease: 'pop' });
  s.show(one('verify', '.clean'), fix + 0.15, { from: 8 });

  // Evidence: an agent's own pointer in a real page.
  const uses = s.at('uses it in', -0.35), agent = s.html('<div class="agent"><svg viewBox="0 0 26 34" width="20" height="26"><path d="M2 2v24.500l6.300-5.700 4 9.700 4.700-2-4-9.500h8.600z" fill="#8E8CF5" stroke="#fff" stroke-width="2" stroke-linejoin="round"/></svg><b>agent</b></div>');
  const go = (el, at, length = 0.4) => { const r = s.rect(el); s.move(agent, { x: r.x + Math.min(r.w / 2, 70), y: r.y + r.h / 2 }, { at: at - length, for: length, ease: 'glide' }) };
  const num = one('evidence', '[data-n]'), exp = one('evidence', '[data-e]'), cvc = one('evidence', '[data-c]'), pay = one('evidence', '.pay'), paid = one('evidence', '.paid');
  const r0 = s.rect(num); s.move(agent, { x: [r0.x + 300, r0.x + 300], y: [r0.y + 190, r0.y + 190] }, { at: 0, for: 0 });
  s.move(agent, { opacity: [0, 1] }, { at: uses - 0.45, for: 0.2, ease: 'fade' });
  go(num, uses); s.type(num, '4242 4242 4242 4242', { at: uses + 0.05, for: 0.55 });
  go(exp, uses + 0.85, 0.25); s.type(exp, '12 / 28', { at: uses + 0.88, for: 0.18 });
  go(cvc, uses + 1.25, 0.18); s.type(cvc, '123', { at: uses + 1.27, for: 0.1 });
  const pays = s.at('browser', -0.05); go(pay, pays, 0.3); s.sound('tick', pays, 0.4);
  s.move(pay, { scale: [1, 0.95] }, { at: pays, for: 0.06, ease: 'fade' }); s.move(pay, { scale: 1 }, { at: pays + 0.08, for: 0.12, ease: 'fade' });
  s.move(paid, { opacity: [0, 1] }, { at: pays + 0.2, for: 0.25, ease: 'fade' });
  s.move(agent, { opacity: 0 }, { at: pays + 0.5, for: 0.2, ease: 'fade' });
  $('evidence', 'figure').forEach((e, i) => { const at = s.at('and keeps', -0.05) + i * 0.22; s.move(e, { opacity: [0, 1], scale: [1.25, 1] }, { at, ease: 'arrive' }); s.sound('blip', at, 0.18) });

  // Ship: nine checks, then the word.
  const segs = $('ship', '.segs i'), lines = $('ship', 'li'), sum2 = one('ship', '.sum2'), last = T.ready - 0.25, tick = i => i < 6 ? T.ship + 0.4 : T.ship + 1.1 + (i - 5) * (last - T.ship - 1.1) / 3;
  s.draw(t => { const n = segs.filter((e, i) => { const y = t >= tick(i); e.classList.toggle('on', y); return y }).length; sum2.textContent = n < 9 ? `Watching CI · ${n} of 9 checks` : '9 of 9 checks passed' });
  lines.forEach((e, i) => { const at = [last, s.at('request until', 0.1), last - 0.4][i]; s.move(e.children[0], { opacity: [1, 0] }, { at, for: 0.1, ease: 'fade' }); s.move(e.children[1], { opacity: [0, 1], scale: [0.5, 1] }, { at, ease: 'pop' }) });
  s.move(one('ship', '.ready'), { opacity: [0, 1], scale: [0.85, 1] }, { at: T.ready, ease: 'open' }); s.sound('proud', T.ready, 0.35);
  s.still = T.gate + 0.8;
}
