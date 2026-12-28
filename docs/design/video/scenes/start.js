import { buddy, terminal } from './sets.js';

const SET = { x: 2240 + 340, y: 70, w: 1240, h: 730 };
const NEEDS = ['macOS 26', 'Docker', 'Node 24 and pnpm', 'Xcode 27'], LOGINS = ['Claude', 'Codex', 'GitHub', 'Jira'];
const tick = w => `<li><i class="spin"></i><i class="yes">✓</i><span>${w}</span></li>`;
const PANES = [['General', '#8E8E93'], ['Buddy', '#F0BE52'], ['AI Tools'], ['Agents', '#8E8CF5'], ['Sessions', '#8E8CF5'], ['Integrations'], ['Harness', '#55586A'], ['GitHub', '#55586A'], ['Jira', '#3B82F6'], ['Harness'], ['Projects', '#50ABFB'], ['System'], ['About', '#8E8E93'], ['Labs', '#B57BE8']];
const on = (v = true) => `<em class="sw${v ? ' on' : ''}"></em>`;
const project = (n, hue, prefix) => `<div class="st-r" data-p><i class="dot" style="background:${hue}"></i><span><b>${n}</b> <u>${prefix}</u><small>Proposed by setup · linked on the Harness</small></span>${on()}</div>`;
const flag = (t, d, k, v) => `<div class="st-r"${k ? ` data-${k}` : ''}><span><b>${t}</b><small>${d}</small></span>${on(v)}</div>`;
const BODY = {
  Projects: `<header><h3>Projects</h3><span class="btn pri">Add a project…</span></header><div class="st-c">${project('acme/app', '#8E8CF5', 'PLAT')}${project('acme/admin', '#14A8B8', 'PLAT')}</div>`,
  Jira: `<header><h3>Jira</h3></header><h6>Sites · 1</h6><div class="st-c"><div class="st-r" data-j><span><b>acme.atlassian.net</b><small>As octo · •••• 9f2a · kept by the Harness</small></span><em class="works">Works</em></div></div>`,
  About: `<header><h3>About</h3></header><div class="st-a"><img src="/apple/Luna/Assets.xcassets/AppIcon.appiconset/ICON" alt=""><span><b>Luna</b><small>Version 1.0</small><small data-hint></small></span></div><div class="st-c"><div class="st-r"><span><b>Website</b></span></div><div class="st-r"><span><b>Support</b></span></div></div>`,
  Labs: `<header><h3>Labs</h3></header><h6>App</h6><div class="st-c">${flag('Onboarding', 'The first-run window: buddy, agents and permissions', '', true)}${flag('Session tools', 'Discuss tickets, the ticket pinned with its phases, quiet sessions, and more', 'flag', false)}</div>`,
};

export async function start(s) {
  // ---- three commands ----
  const t = terminal(s, { title: 'Terminal', x: 70, y: 60, w: 1130, h: 800, prompt: '~/luna', size: 26 }, [
    ['$', 'git clone https://github.com/HigorAlves/luna.git && cd luna'], ['$', 'make setup'],
    ['ok', '<i>✓</i>1/5 Tools'], ['ok', '<i>✓</i>2/5 Dependencies'], ['ok', '<i>✓</i>3/5 Credentials'], ['ok', '<i>✓</i>4/5 Integrations'], ['ok', '<i>✓</i>5/5 The machine'],
    ['$', 'make up'], ['ok', '<i>✓</i>The machine answers on http://127.0.0.1:4318'], ['$', 'make app-run'], ['ok', '<i>✓</i>Launch Luna']]);
  t.rows[0].querySelector('b').textContent = '~ $';
  s.move(t.el, { y: [80, 0], opacity: [0, 1] }, { at: 0.05, ease: 'settle' });
  const setup = s.at('run make setup', 0.1), checks = s.at('checks your Mac', -0.05), login = s.at('asks for each', 0), up = s.at('make up', -0.1), runs = s.at('starts the factory', 0.3), app = s.at('make app-run', -0.1), opens = s.at('opens Luna', -0.05);
  t.type(0, s.at('clone', -0.25), 0.8); t.type(1, setup, 0.55);
  t.print(2, checks); t.print(3, checks + 0.7); t.print(4, login + 0.5); t.print(5, login + 0.9); t.print(6, login + 1.2);
  t.type(7, up, 0.45); t.print(8, runs); t.type(9, app, 0.6); t.print(10, opens - 0.1);

  const side = s.html(`<div class="need" style="left:1260px;top:60px"><h4>Your Mac</h4><ul class="tests">${NEEDS.map(tick).join('')}</ul><h4>Your logins</h4><ul class="tests">${LOGINS.map(tick).join('')}</ul></div>`), rows = [...side.querySelectorAll('li')];
  s.show(side, 0.5, { from: 40, ease: 'settle' });
  rows.forEach((r, i) => {
    const at = i < 4 ? checks + i * 0.22 : login + (i - 4) * 0.28;
    s.move(r.children[0], { opacity: [1, 0] }, { at, for: 0.1, ease: 'fade' }); s.move(r.children[1], { opacity: [0, 1], scale: [0.5, 1] }, { at, ease: 'pop' });
    s.sound('tick', at, 0.18);
  });
  s.hide(side, opens - 0.25, { to: 30 });
  const luna = buddy(s, 'luna', { x: 1555, y: 430, size: 620, cues: [[opens + 0.45, bot => bot.wave()]] });
  s.move(luna, { scale: [0.3, 1], opacity: [0, 1] }, { at: opens, ease: 'open' });
  s.sound('greet', opens + 0.1, 0.45);

  // ---- Settings ----
  const icon = 'icon_256x256.png';
  const win = s.html(`<div class="setw" style="left:${SET.x}px;top:${SET.y}px;width:${SET.w}px;height:${SET.h}px"><aside><div class="w-lights"><i style="background:#FF5F57"></i><i style="background:#FEBC2E"></i><i style="background:#28C840"></i></div>${PANES.map(([n, c]) => c ? `<p data-n="${n}"><i style="background:${c}"></i>${n}</p>` : `<h5>${n}</h5>`).join('')}</aside><main>${Object.entries(BODY).map(([n, b]) => `<section data-b="${n}">${b.replace('ICON', icon)}</section>`).join('')}</main></div>`);
  const $ = sel => win.querySelector(sel), pane = n => $(`p[data-n="${n}"]`);
  const go = s.at('Add your', -0.45), jira = s.at('and Jira', 0.05), about = s.at('To discuss', -0.35), taps = about + 0.55, tap = 0.115, labs = taps + 10 * tap + 0.1, turn = s.at('Session tools', 0.3);
  const when = { Projects: go, Jira: jira, About: about, Labs: labs }, order = Object.keys(when);
  s.look({ x: SET.x + SET.w / 2, y: 528, z: 1.1 }, { at: go, for: 1.15 });
  s.draw(now => {
    const here = order.findLast(n => now >= when[n]) ?? 'Projects';
    for (const n of order) { pane(n).classList.toggle('on', n === here); $(`[data-b="${n}"]`).style.visibility = n === here ? 'visible' : 'hidden' }
    pane('Labs').style.visibility = now >= labs ? '' : 'hidden';
    const left = 10 - Math.floor(Math.max(0, (now - taps) / tap + 1));
    $('[data-hint]').textContent = now >= taps && left <= 3 && left > 0 ? (left === 1 ? '1 more tap' : `${left} more taps`) : '';
    $('[data-flag] .sw').classList.toggle('on', now >= turn);
  });
  win.querySelectorAll('[data-p]').forEach((r, i) => { const at = s.at('your repositories', 0.15) + i * 0.35; s.show(r, at, { from: 14 }); s.sound('pop', at, 0.3) });
  s.move($('.works'), { opacity: [0, 1], scale: [0.7, 1] }, { at: jira + 0.6, ease: 'pop' });
  s.point(pane('Jira'), { at: jira - 0.05, for: 0.7 }); s.click(jira);
  s.point(pane('About'), { at: about - 0.05, for: 0.7 }); s.click(about);
  const logo = $('.st-a img');
  s.point(logo, { at: taps - 0.04, for: 0.42 });
  for (let i = 0; i < 10; i++) { s.click(taps + i * tap, { gain: 0.2 }); }
  s.move(pane('Labs'), { opacity: [0, 1], x: [-14, 0] }, { at: labs, ease: 'pop' });
  s.sound('love', labs, 0.4);
  s.point($('[data-flag] .sw'), { at: turn - 0.05, for: 0.8 }); s.click(turn, { sound: 'approve', gain: 0.4 });
  const steps = s.html(`<div class="where" style="left:${SET.x}px;width:${SET.w}px;top:${SET.y + SET.h + 18}px"><b>About</b> <i>→</i> tap the logo ten times <i>→</i> <b>Labs</b> <i>→</i> <b>Session tools</b></div>`);
  s.show(steps, about + 0.2, { from: 14, ease: 'settle' });
  s.still = turn + 0.6;
}
