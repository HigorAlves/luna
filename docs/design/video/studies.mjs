// The design studies as film sets. Each keeps its own markup and script: only its demo data and a few colours change,
// before its script reads them (`dressed` in timing.mjs). An edit that no longer finds its place stops the film.

// The window alone, in the app's own dark colours (measured in the pictures of LunaTests' snapshot suites).
const WINDOW = `
:root{--accent:#8E8CF5!important}
html,body{overflow:hidden!important;background:#19191C!important}
body{padding:0!important;visibility:hidden}
#win,#win *{visibility:visible}
#win{position:fixed!important;inset:0;width:100vw!important;height:100vh!important;margin:0!important;border:0!important;border-radius:0!important;box-shadow:none!important;z-index:9}
#win .side{background:linear-gradient(#282A39,#242632 45%,#21222C)!important}
#win .main,#win .insp,#win .band,#win .listwrap,#win .boardwrap,#win .strip,#win .hidline,#win .keys{background:#19191C!important}
#win .band{border-color:#2B2B2E!important}
#win .find{background:#363845!important;border-color:transparent!important}
#win .srow.on{background:#8794F3!important;color:#111!important}
#win .srow.on .ic,#win .srow.on .cnt{color:#111!important}
#win .b.primary{background:#8794F3!important;color:#111!important}
#win .b.primary .kc{border-color:rgba(0,0,0,.35)!important;color:rgba(0,0,0,.65)!important}
.api{display:none!important}
`;

// ---- Jira ----
const issue = (t, s, st, cat, o = {}) => JSON.stringify({ t, s, site: 'acme', st, cat, pr: 'Medium', due: null, dueL: 'no due date', tk: null, g: 'off', ...o });
const ticket = (id, stage, run, runW) => ({ id, stage, run, runW });
const COMMON = {
  'PLAT-33': issue('story', 'Import the price list', 'Ready', 'todo', { due: 'Tue', dueL: 'due Tue', tk: ticket('LUNA-16', 'Plan', 'wait', 'Waiting on you: approve the plan'),
    l2: { tone: 'warn', w: 'The plan is ready: approve it on the board', at: '09:58' }, act: ['warn', 'Open ticket'], g: 'you' }),
  'PLAT-28': issue('story', 'Sign in with a passkey', 'In Progress', 'prog', { due: 'Thu', dueL: 'due Thu', tk: ticket('LUNA-22', 'Build', 'work', 'An agent is building'),
    l2: { w: 'Luna moved it to <b>In Progress</b>', at: '09:20' }, g: 'luna' }),
  'PLAT-25': issue('bug', 'The cart forgets the coupon', 'In Review', 'prog', { due: 'Fri', dueL: 'due Fri', tk: ticket('LUNA-19', 'Ship', 'idle', 'PR #31 open · checks passed'),
    l2: { w: 'Luna moved it to <b>In Review</b> and posted the PR', at: '10:02' }, g: 'luna' }),
  'PLAT-31': issue('story', 'Search the catalog', 'In Refinement', 'todo', { tk: ticket('LUNA-15', 'Triage', 'work', 'Triage reads it'),
    l2: { w: 'Luna moved it to <b>In Refinement</b>', at: '09:33' }, g: 'luna' }),
  'PLAT-77': issue('task', 'Retry a failed payment call', 'In Progress', 'prog', { pr: 'Low', tk: ticket('LUNA-52', 'Build', 'idle', 'Waits for a free slot'), l2: { w: 'Luna moved it to <b>In Progress</b>', at: '08:50' }, g: 'luna' }),
  'PLAT-40': issue('task', 'Export audit log', 'To Do', 'todo', { tk: ticket('LUNA-31', 'Intake', 'idle', 'In Intake'), l2: { w: 'Ana commented', at: '08:41' }, g: 'off' }),
  'PLAT-44': issue('story', 'Dark mode for the emails', 'To Do', 'todo', { pr: 'Low', l2: { w: 'No change in Jira for 12 days', at: '' }, g: 'off' }),
  'PLAT-20': issue('story', 'Show the stock on a product page', 'Done', 'done', { tk: ticket('LUNA-11', 'Done', 'done', ''), l2: { w: 'Luna moved it to <b>Done</b>', at: 'Mon' }, g: 'done' }),
  'PLAT-18': issue('bug', 'Two emails for one order', 'Done', 'done', { tk: ticket('LUNA-9', 'Done', 'done', ''), l2: { w: 'Luna moved it to <b>Done</b>', at: 'Sun' }, g: 'done' }),
};
const data = (first, assigned, done, describe) => `const I = {${Object.entries({ ...first, ...COMMON }).map(([k, v]) => `'${k}':${v}`).join(',\n')}};
const ASSIGNED = ${JSON.stringify(assigned)};
const DONE = ${JSON.stringify(done)};
const FEED = [], STORY = {}, DESC = ${JSON.stringify(describe)};
`;
const checkout = 'A customer pays for the cart on the shop. Cards and wallets. Support can give the money back.';
const CHECKOUT = { 'PLAT-12': { d: checkout, n: 4, m: [], c: [['Pays with Visa and Mastercard', 0], ['Pays with Apple Pay and Google Pay', 0], ['Shows a receipt', 0], ['Support refunds a payment', 0], ['Works on a phone', 0]] } };
const jira = (block, count, sub) => ({
  file: 'docs/design/plan/jira.html', css: WINDOW,
  edits: [
    ['const I = {', 'const MAPPING =', block],
    ["const counts = { needs: 3, changed: 9, assigned: 8, intake: 2, board: 5, due: 4 };", `const counts = { needs: 2, changed: 5, assigned: ${count}, intake: 1, board: 5, due: 3 };`],
    ["'7', [['PLAT', 'luna-notch', '#6E6AE8', 6], ['PAN', 'agent-pool', '#14C37C', 1]])", `'${count}', [['PLAT', 'shop', '#8E8CF5', ${count}]])`],
    ['      + (refused() ? siteRow(', '  }\n  return `<aside class="side jside">', ';\n'],
    ["assigned: '8 open on 2 sites · 5 on the board · 2 need you',", `assigned: '${sub}',`],
    ['Key or text, every site', 'Find an issue'],
    ['Branch <span class="mono">bug/${k}</span>', 'Branch <span class="mono">feat/${k}</span>'],
    ["'as Luna last moved it'", "'as Jira has it'"],
    ['render();\nanatomy();\n', 'render();\n'],
  ],
});

// ---- the board ----
export const TICKETS = {
  audit: `T('LUNA-31', 'adm', 'intake', 3, 'Export audit log', { lb: ['feature'], jira: 'PLAT-40', st: 'draft' })`,
  search: `T('LUNA-15', 'shop', 'triage', 3, 'Search the catalog', { lb: ['feature'], jira: 'PLAT-31', st: 'question', q: 'Which index does search read?', clock: '9m', spend: 0.14 })`,
  prices: `T('LUNA-16', 'adm', 'plan', 3, 'Import the price list', { lb: ['feature'], jira: 'PLAT-33', st: 'gate', clock: '12m of 1h', crit: [0, 4], spend: 0.42 })`,
  passkey: `T('LUNA-22', 'shop', 'build', 3, 'Sign in with a passkey', { lb: ['auth'], jira: 'PLAT-28', st: 'working', phase: [3, 7], act: 'Writing the tests', spend: 1.10, diff: [212, 38] })`,
  retry: `T('LUNA-52', 'shop', 'build', 4, 'Retry a failed payment call', { lb: ['api'], jira: 'PLAT-77', st: 'queued' })`,
  coupon: `T('LUNA-19', 'shop', 'ship', 2, 'The cart forgets the coupon', { lb: ['bug'], jira: 'PLAT-25', st: 'ready', crit: [3, 3], diff: [40, 12], spend: 0.80 })`,
  card: `T('LUNA-53', 'shop', 'intake', 2, 'Pay by card', { lb: ['feature'], jira: 'PLAT-101', st: 'draft' })`,
  wallet: `T('LUNA-54', 'shop', 'intake', 2, 'Pay by wallet', { lb: ['feature'], jira: 'PLAT-102', st: 'draft' })`,
};
const board = (keys, first = '') => ({
  file: 'docs/design/plan/board.html', css: `${WINDOW}#win .k{background:#212123}#win .k:not(.warn):not(.bad):not(.good):not(.live){border-color:#38383A}#win .strip{border-color:#2B2B2E!important}#win .hidline{display:none!important}`,
  edits: [
    ['const BUSY = [', 'const DONE = [', `const BUSY = [${keys.map(k => TICKETS[k]).join(',\n')}];\n`],
    ["const PROJ = { atl: { name: 'atlas', hue: '#7C6CF0' }, orb: { name: 'orbit', hue: '#14A8B8' }, rel: { name: 'relay', hue: '#E07B39' } };",
      "const PROJ = { shop: { name: 'shop', hue: '#8E8CF5' }, adm: { name: 'admin', hue: '#14A8B8' } };"],
    ["props: ['id', 'project', 'labels', 'estimate', 'due', 'criteria', 'comments', 'spend', 'changes'] };", "props: ['id', 'project', 'labels', 'jira', 'criteria', 'spend', 'changes'] };"],
    ['\nrender();\n})();\n</script>', `\nwindow.board = { T, BUSY, S, render };\n${first}\nrender();\n})();\n</script>`],
  ],
});

// ---- the change card, in a session's window (scenes/sets.js draws the window round it) ----
const CARD = `
:root{--accent:#717EF8!important;--onaccent:#111!important}
html,body{overflow:hidden!important;background:#19191C!important}
body{padding:0!important}
main{display:none!important}
.card{background:#212123!important;border-color:#38383A!important}
.card.waits{border-color:rgba(214,151,21,.55)!important}
.tile,.b:not(.primary){background:#2C2C2E!important}
`;
const SHELL = `
.w{position:fixed;inset:0;display:grid;grid-template-columns:220px minmax(0,1fr);background:#19191C;color:var(--w-fg);font:12.5px/1.35 -apple-system,BlinkMacSystemFont,"SF Pro Text","Helvetica Neue",sans-serif;-webkit-font-smoothing:antialiased}
.w svg{display:block;flex:none}
.w-side{background:linear-gradient(#282A39,#242632 45%,#21222C);border-right:1px solid rgba(255,255,255,.07);display:flex;flex-direction:column}
.w-lights{display:flex;gap:8px;padding:14px 14px 10px}.w-lights i{width:12px;height:12px;border-radius:50%}
.w-modes{display:flex;gap:2px;padding:0 10px 10px}.w-modes span{width:30px;height:26px;border-radius:7px;display:grid;place-items:center;color:var(--w-2)}
.w-modes .on{color:#8E8CF5;background:rgba(142,140,245,.14)}
.w-find{margin:0 10px 12px;height:26px;border-radius:7px;background:#363845;color:var(--w-3);display:flex;align-items:center;gap:6px;padding:0 8px;font-size:12px}
.w-side h4{margin:4px 0 4px 18px;font-size:11px;color:var(--w-3);font-weight:600}
.w-s{display:grid;grid-template-columns:8px 1fr;gap:1px 8px;margin:0 8px 2px;padding:6px 8px;border-radius:7px;align-items:center}
.w-s i{width:7px;height:7px;border-radius:50%;background:#A0A5AC}.w-s b{font-weight:500;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.w-s small{grid-column:2;font-size:11px;color:var(--w-3)}
.w-s.on{background:#8794F3;color:#111}.w-s.on small{color:rgba(0,0,0,.62)}
.w-main{display:grid;grid-template-rows:52px minmax(0,1fr) auto;min-width:0;position:relative}
.w-band{display:flex;align-items:center;gap:10px;padding:0 16px;border-bottom:1px solid #2B2B2E}.w-band b{display:block;font-size:13px}.w-band small{font-size:11px;color:var(--w-2)}
.w-pill{margin-left:auto;font-size:11px;font-weight:600;border-radius:999px;padding:3px 10px}
.w-thread{position:relative;overflow:hidden}
.w-flow{position:absolute;left:50%;bottom:0;width:720px;margin-left:-360px;padding:0 20px 14px;font-size:13px;line-height:1.45}
.w-grow{overflow:hidden}
.w-you{margin:0 0 14px auto;width:fit-content;max-width:78%;background:#2A2B33;border-radius:12px;padding:9px 13px}
.w-at{color:#A9A7FF;font-weight:500}
.w-tool{display:flex;align-items:center;gap:8px;color:var(--w-2);font-size:12px;height:24px}.w-tool code{font:11.5px ui-monospace,"SF Mono",Menlo,monospace;color:var(--w-fg)}.w-tool b{font-weight:600;color:var(--w-fg)}
.w-ai{padding:8px 0 12px}.w-ai p{margin:0 0 7px;max-width:none}.w-ai b{font-weight:600}
.w-line{display:grid;grid-template-columns:104px 1fr;gap:12px;padding:7px 0;border-top:1px solid #2B2B2E}.w-line b{color:#A9A7FF}
.w-dock{padding:0 0 16px;position:relative;z-index:3}
.w-comp{width:720px;margin:0 auto;border:1px solid #38383A;background:#212123;border-radius:12px}
.w-ctx{display:flex;gap:16px;padding:9px 14px 0;font-weight:600;font-size:12px}.w-ctx span{display:inline-flex;gap:6px;align-items:center}
.w-fld{padding:10px 14px 14px;min-height:42px;font-size:13px;line-height:1.5;position:relative}.w-ghost{color:var(--w-3)}
.w-chips{display:flex;gap:14px;align-items:center;padding:0 12px 10px;font-size:12px;color:var(--w-2)}.w-chips span{display:inline-flex;gap:6px;align-items:center}
.w-send{margin-left:auto;width:28px;height:28px;border-radius:8px;background:#8794F3;color:#111;display:grid!important;place-items:center}
.w-hero{position:absolute;inset:52px 0 0;display:grid;place-content:center;justify-items:center;text-align:center;gap:6px;padding-bottom:300px}.w-hero b{font-size:22px;font-weight:600}.w-hero span{font-size:13px;color:var(--w-2)}
#thread{width:auto;margin:0;padding:0;border:0;background:none}
`;

const CHANGES = {
  file: 'docs/design/plan/session-changes.html',
  edits: [
    ['h: "Approve the plan of LUNA-16", m: "Export the audit log · Plan · 4 steps · low risk", tile: "Writes the CSV in a job, and mails a link when it is ready."',
      'h: "Approve the plan of LUNA-16", m: "Import the price list · Plan · 4 steps · low risk", tile: "Reads the CSV in a job, and shows each line that it cannot read."'],
    ['title: "Answer triage, approve the export", why: "Search waits for the index. The export plan covers what we discussed."', 'title: "Answer triage, approve the import", why: "Search waits for the index. The import plan covers what we discussed."'],
    ['github: { label: "On GitHub"', 'applying: { label:', `github: { label: "On GitHub", you: "", said: "", title: "Answer Ana on the card payment", why: "She asks what a second click does. The code has the answer, and a test for it.",
    rows: [{ g: "pull", h: "Reply on acme/app#42", m: "feat: pay by card · src/payments/charge.ts:23 · as octo", tile: "The key is the cart's, so the gateway takes the money one time. charge.test.ts clicks Pay two times.", x: '<div class="m">Answers ana:</div><div class="tile"><span class="was">What happens when a customer clicks Pay two times?</span></div>' }],
    button: "Apply 1 change", foot: "Nothing is written until you press it", caption: "" },
  `],
    ['terminal: { label: "From a terminal"', '\n};\nlet state = ', `terminal: { label: "From a terminal", inbox: true, title: "Close the email ticket", why: "The mail app of each reader sets the dark colours, so this work has no effect.", from: "Terminal · Claude Code on this Mac",
    rows: [{ g: "comment", h: "Comment on PLAT-44", m: "acme.atlassian.net · To Do", tile: "Each mail app sets its own dark colours, and our emails follow them. This is not needed." }, { g: "move", h: 'Move PLAT-44 <span class="was">To Do →</span> Won\\'t do', m: "acme.atlassian.net" }],
    button: "Apply 2 changes", foot: "Nothing is written until you press it", caption: "" },`],
    ['\nrender();\n</script>', '\nrender();\nwindow.card = { S, G, check, row, show: k => { state = k; render() } };\n</script>'],
  ],
};

// ---- Git mode ----
const pull = (num, repo, t, by, g, o = {}) => JSON.stringify({ repo, num, t, by, g, ck: 'ok', checks: '9 of 9', age: '1 h', branch: 'feat/x', base: 'main', why: '', tone: '', chg: null, files: 4, plus: 60, minus: 9, threads: 0, ...o });
const PULLS = {
  17: pull(17, 'admin', 'feat: a page for the stock', 'leo', 'review', { age: '1 d', checks: '6 of 6', why: '<b>Waiting on your review</b> · asked 1 d ago', chg: 'updated 40 m', act: ['primary', 'Review ↩'], nw: true }),
  36: pull(36, 'app', 'chore: the newest test tools', 'You', 'cifailed', { ck: 'bad', age: '5 h', checks: '8 of 9', why: '<b>lint failed</b> (1 of 9) · the Harness is fixing it', tone: 'bad', tag: ['work', 'Fixing CI'] }),
  42: pull(42, 'app', 'feat: pay by card', 'You', 'changes', { age: '20 m', branch: 'feat/pay-by-card', why: '<b>ana asked for changes</b> · 1 open thread', tone: 'warn', chg: 'updated 2 m', act: ['primary', 'Answer threads t'], nw: true, files: 6, plus: 240, minus: 12, threads: 1 }),
  31: pull(31, 'app', 'fix: the cart keeps the coupon', 'You', 'ready', { age: '2 h', why: '<b>Approved by leo</b> · 9 of 9 green · up to date', tone: 'good', act: ['primary', 'Merge… m'] }),
  40: pull(40, 'app', 'feat: sign in with a passkey', 'You', 'running', { ck: 'run', checks: '4 of 9', why: 'Checks running, 4 of 9' }),
  15: pull(15, 'admin', 'docs: how to add a product', 'You', 'mine', { why: 'Waiting on a review · asked of ana' }),
};
const L = (o, n, sign, code, cls = '') => `\${L('${o}', '${n}', '${sign}', \`${code}\`, '${cls}')}`;
const kw = w => `<span class="kw">${w}</span>`;
const DIFF = [
  L('', '', '', '@@ -18,7 +18,16 @@ export class Charges {', 'hunk'),
  L(18, 18, ' ', `  constructor(${kw('private')} gateway: Gateway) {}`), L(19, 19, ' ', ''),
  L(20, '', '−', `  ${kw('async')} pay(cart: Cart) { ${kw('return')} charge(cart.total); }`, 'del'),
  L('', 20, '+', `  ${kw('async')} pay(cart: Cart, card: CardToken): Promise&lt;Receipt&gt; {`, 'add'),
  L('', 21, '+', `    ${kw('const')} charge = ${kw('await this')}.gateway.charge({`, 'add'),
  L('', 22, '+', '      card, amount: cart.total, key: cart.id,', 'add'), L('', 23, '+', '    });', 'add'),
  `<div class="ith" data-ana><div class="cm">\${av('ana', 'lg')}<div><b>ana</b><span class="at">2 m</span><div>What happens when a customer clicks Pay two times?</div></div></div><div class="rep">\${ic('comment', 12)}Reply… <span class="kc">↩</span></div></div>`,
  L('', 24, '+', `    ${kw('if')} (charge.declined) ${kw('throw new')} CardDeclined();`, 'add'),
  L('', 25, '+', `    ${kw('return')} receiptOf(charge);`, 'add'), L('', 26, '+', '  }', 'add'),
  L(21, 27, ' ', ''), L(22, 28, ' ', '  refund(charge: Charge) {'), L(23, 29, ' ', `    ${kw('return this')}.gateway.refund(charge.id);`), L(24, 30, ' ', '  }'),
].join('\n    ');
const GIT = {
  file: 'docs/design/plan/git.html', css: `${WINDOW}#win .gl.sel{background:#262836!important}`,
  edits: [
    ['const PEOPLE = {', 'const av = (', "const PEOPLE = { ana: '#2E9E8F', leo: '#D9558B', You: '#8794F3' };\n"],
    ['const REPOS = {', 'const rd = ', "const REPOS = { app: '#8E8CF5', admin: '#14A8B8' };\n"],
    ['const PR = {', 'const GROUPS = [', `const PR = {${Object.entries(PULLS).map(([k, v]) => `${k}:${v}`).join(',\n')}};\n`],
    ['const FEED = [', 'const S = {', 'const FEED = [];\n'],
    ["i === 3 && live() ? '<b>7</b>'", "i === 3 && live() ? '<b>4</b>'"],
    ['<span class="cnt dot">6</span>', '<span class="cnt dot">3</span>'],
    ["cnt(42))", "cnt(11))"],
    ['const FILES = [', 'function reviewPage() {', `const FILES = [['src/payments/', 'charge.ts', 46, 6, 1, false], ['src/checkout/', 'CardForm.tsx', 88, 0, 0, true], ['src/checkout/', 'Cart.tsx', 9, 4, 0, false], ['src/payments/', 'amount.ts', 7, 2, 0, false], ['src/payments/__tests__/', 'charge.test.ts', 74, 0, 0, false], ['docs/', 'payments.md', 16, 0, 0, false]];\n`],
    ['· +120 −8', '· +240 −12'],
    ['<span class="p">warm-host.ts:41</span><span class="tc">1</span>', '<span class="p">charge.ts:23</span><span class="tc">1</span>'],
    ["${L('', '', '', '@@ -32,9 +32,18 @@ export class WarmHost {', 'hunk')}", "\n  </div></div>`;\n  return `<div class=\"rv\">${tree}${diff}</div>`;", DIFF],
    ['else box = `<div class="mbox warn">', '  let harness = ', "else box = `<div class=\"mbox warn\"><div class=\"mh\">${ic('comment', 13)}<b>Blocked: changes requested</b><span class=\"r\">GitHub says</span></div>${R('ok', 'Checks', '9 of 9 passed')}${R('warn', 'Review', 'ana asked for changes', 'Answer threads')}${R('warn', 'Threads', '1 open from ana', 'Open')}${R('ok', 'Branch', 'up to date with main')}</div>`;\n"],
    [": TE('mkato', '<b>mkato</b> pushed 2 commits'", "}</div>`;\n  else if (S.tab === 'threads')", ": TE('ana', '<b>ana</b> asked for changes', '10:41', null, true) + TE('ana', '<b>ana</b> commented on charge.ts:23', '10:41', 'What happens when a customer clicks Pay two times?') + TE('luna', '<b>9 of 9</b> checks passed', '10:32') + TE('You', 'You asked <b>ana</b> to review', '10:24') + TE('You', 'You opened it', '10:24')"],
    [': `<div class="ifoot"><span class="b primary wide" data-page="review">Start review<span class="kc">↩</span></span><span class="b wide">Review on GitHub ↗</span></div>`;', ': `<div class="ifoot"><span class="b wide" style="opacity:.55">Merge · blocked</span><span class="b primary wide" data-page="review">Open the review<span class="kc">↩</span></span></div>`;'],
    ['render();\nanatomy();\n', 'render();\nwindow.git = { S, render };\n'],
  ],
};

// ---- the Inbox: what two terminals proposed (the scene lays the card in its side panel) ----
const item = (k, g, id, proj, t, why, age, act, o = {}) => JSON.stringify({ k, g, id, proj, t, why, age, act, ...o });
const INBOX = {
  file: 'docs/design/plan/inbox.html', css: `${WINDOW}#win .gl.sel{background:#262836!important}#win .insp>*{display:none!important}`,
  edits: [
    ['const PEOPLE = {', 'const AGENT = {', "const PEOPLE = { ana: '#2E9E8F', leo: '#D9558B', You: '#8794F3' };\n"],
    ['const REPOS = {', 'const rd = ', "const REPOS = { shop: '#8E8CF5', admin: '#14A8B8' };\n"],
    ['const IT = {', 'const GROUPS = [', `const IT = {
  54: ${item('plan', 'approve', 'LUNA-54', 'shop', 'Pay by wallet', '<b>The plan is ready</b> · 5 steps · size M', '12 m', ['tint', 'Approve <span class="kc">a</span>'])},
  d1: ${item('draft', 'review', 'Proposal', 'shop', 'Close the email ticket', '<b>Claude Code proposes 2 changes</b> · from a terminal', 'now', ['primary', 'Read <span class="kc">↩</span>'], { who: 'cc', nw: true })},
  d2: ${item('draft', 'review', 'Proposal', 'shop', 'Create a ticket for the slow search', '<b>Codex proposes 1 change</b> · from a terminal', 'now', ['tint', 'Read <span class="kc">↩</span>'], { who: 'cx', nw: true })},
  17: ${item('pr', 'pr', 'admin #17', 'admin', 'feat: a page for the stock', '<b>leo asked for your review</b> · 1 d ago · 6 of 6 green', '1 d', ['tint', 'Review <span class="kc">↩</span>'], { who: 'leo' })},
};
`],
    ['const ORDER = [', 'const inGroup = ', "const ORDER = ['54', 'd1', 'd2', '17'];\n"],
    ['const FEED = [', 'const S = {', 'const FEED = [];\n'],
    ["i === 3 ? '<b>7</b>'", "i === 3 ? '<b>4</b>'"],
    ['<span class="cnt dot">5</span>', '<span class="cnt dot">2</span>'], ['cnt(live() ? 2 : 0)', 'cnt(0)'], ['cnt(live() ? 4 : 0)', 'cnt(3)'],
    ['need you · 2 late · the oldest waits 3 d', 'need you · the oldest waits 1 d'],
    ["const tog = live() && !zero() && (S.view", "const tog = false && (S.view"],
    ["if (!IT[S.pick]) S.pick = '41';", ''],
    ['render();\nanatomy();\n', 'render();\n'],
  ],
};

// ---- the notch: the scene takes the island's own pieces and puts them in one island that opens and closes ----
const ISLAND = {
  file: 'docs/design/island/island-redesign.html',
  css: ':root{color-scheme:dark!important}html,body{background:transparent!important;margin:0;overflow:hidden}body>:not(#film){display:none!important}#film .notch,#film .hdr .cam{border-color:transparent!important}',
  edits: [
    ["'Codex in the assistant · luna-notch · 40 s ago'", "'Pay by card · shop · 10 s ago'"],
    ['<div class="ib-code">xcodebuild -project Luna.xcodeproj -scheme Luna test</div>\n    <div class="ib-sub">“Run the suite to check the Usage fix.”</div>', '<div class="ib-code">pnpm test src/payments</div>\n    <div class="ib-sub">“Run the tests of the payment form.”</div>'],
    ["'QUESTION · 1 of 2', '#67E8F9', 'Hook state hardening', 2", "'QUESTION', '#67E8F9', 'Search the catalog · shop', 2"],
    ['Which stale cards should the notch put away?', 'Which products does the search show?'],
    ["ibOpt(1, 'Ended sessions', true)", "ibOpt(1, 'In stock', true)"], ["ibOpt(2, 'Idle over 1 hour', false)", "ibOpt(2, 'Sold out', false)"], ["ibOpt(3, 'Answered in the terminal', true)", "ibOpt(3, 'Back soon', true)"],
    ["'LUNA-48 · luna-notch · Triage', 3, `<span class=\"nc-clock warn\">${svg('stopwatch')}52 m of 1 h</span>`", "'LUNA-16 · admin · Plan', 3, `<span class=\"nc-clock\">${svg('stopwatch')}12 m of 1 h</span>`"],
    ['</svg>Board: fixed stages</div>', '</svg>Import the price list</div>'],
    ['✓ Eight stages, no column editor · ✓ Approve is a click · ✓ Saved boards move over · ✓ Per-stage limits', '✓ Reads a file of 10 MB · ✓ Shows each bad line · ✓ Keeps the old prices · ✓ One click puts them back'],
  ],
};

export const STUDIES = {
  jira: jira(data({
    'PLAT-12': issue('story', 'Build the checkout', 'To Do', 'todo', { pr: 'High', due: 'May 4', dueL: 'due May 4', nw: true, g: 'you', next: 'When triage starts, Luna moves it to <b>In Refinement</b>.',
      tk: ticket('LUNA-14', 'Intake', 'wait', 'In Intake: triage it on the board'), l2: { tone: 'warn', w: 'Intake took it in: triage it on the board', at: '10:14' }, act: ['warn', 'Open ticket'] }),
  }, ['PLAT-12', 'PLAT-33', 'PLAT-28', 'PLAT-25', 'PLAT-31', 'PLAT-77', 'PLAT-44'], ['PLAT-20', 'PLAT-18'], CHECKOUT), 7, '7 open · 6 on the board · 2 need you'),
  jiraAfter: jira(data({
    'PLAT-101': issue('story', 'Pay by card', 'To Do', 'todo', { pr: 'High', due: 'May 4', dueL: 'due May 4', nw: true, g: 'you', next: 'When triage starts, Luna moves it to <b>In Refinement</b>.',
      tk: ticket('LUNA-53', 'Intake', 'idle', 'A draft on the board'), l2: { w: 'You split <b>PLAT-12</b> into it', at: 'now' } }),
    'PLAT-102': issue('story', 'Pay by wallet', 'To Do', 'todo', { pr: 'High', nw: true, g: 'you', next: '', tk: ticket('LUNA-54', 'Intake', 'idle', 'A draft on the board'), l2: { w: 'You split <b>PLAT-12</b> into it', at: 'now' } }),
    'PLAT-12': issue('story', 'Build the checkout', 'Closed', 'done', { pr: 'High', nw: true, g: 'done', next: '', tk: ticket('LUNA-14', 'Archived', 'done', 'Split into 2 tickets'), l2: { w: 'You moved it to <b>Closed</b>: split into PLAT-101 and PLAT-102', at: 'now' } }),
  }, ['PLAT-101', 'PLAT-102', 'PLAT-33', 'PLAT-28', 'PLAT-25', 'PLAT-31', 'PLAT-77', 'PLAT-44'], ['PLAT-12', 'PLAT-20', 'PLAT-18'],
  { ...CHECKOUT, 'PLAT-101': { d: 'A customer pays with a card at the end of the checkout.', n: 0, m: [], c: [['Pays with Visa and Mastercard', 0], ['Shows a receipt', 0]] } }), 8, '8 open · 7 on the board · 3 need you'),
  // Every stage open: the film follows one card through all eight.
  factory: board(['card', 'wallet', 'search', 'prices', 'passkey', 'coupon'], `S.empty = 'show';`),
  board: board(['card', 'wallet', 'audit', 'search', 'prices', 'passkey', 'retry', 'coupon']),
  session: { file: CHANGES.file, css: CARD + SHELL, edits: CHANGES.edits },
  island: ISLAND,
  git: GIT, inbox: INBOX,
  // The card alone: the scene puts several of them side by side.
  card: { file: CHANGES.file, css: `${CARD}#thread{width:auto;margin:0;padding:0;border:0;background:none}#thread .you,#thread .said{display:none!important}.card{border-radius:14px!important;margin:0!important;max-width:none!important}`, edits: CHANGES.edits },
};
