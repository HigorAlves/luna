import { WIN, grow, terminal as term } from './sets.js';

const BOX = { ...WIN, x: 2240 };

export async function terminal(s) {
  // ---- two terminals, the same tools ----
  const cc = term(s, { title: 'Claude Code', x: 70, y: 110, w: 870, h: 640 }, [
    ['$', "claude mcp add --scope user --transport http luna-terminal http://127.0.0.1:4318/agent/mcp --header 'Authorization: Bearer ${LUNA_HARNESS_TOKEN}'"], ['$', 'claude'],
    ['>', 'Do we still need dark mode for the emails?'], ['tool', '<i>●</i><u>luna-terminal</u> jira_read <em>PLAT-44</em>'], ['tool', '<i>●</i><u>luna-terminal</u> changes_propose <em>2 changes</em>'], ['say', 'No. I proposed to close it. It waits in Luna’s Inbox.']]);
  const cx = term(s, { title: 'Codex', x: 980, y: 110, w: 870, h: 640 }, [
    ['$', 'codex mcp add luna-terminal --url http://127.0.0.1:4318/agent/mcp --bearer-token-env-var LUNA_HARNESS_TOKEN'], ['$', 'codex'],
    ['>', 'Is there a ticket for the slow search?'], ['tool', '<i>●</i><u>luna-terminal</u> jira_search <em>search slow</em>'], ['tool', '<i>●</i><u>luna-terminal</u> changes_propose <em>1 change</em>'], ['say', 'There is none. I proposed one. It waits in Luna’s Inbox.']]);
  const codex = s.at('or Codex', -0.1), same = s.at('the same tools', -0.05), theirs = s.at('Their proposals', -0.1);
  s.look({ x: 505, y: 479, z: 1.3 }, { at: 0, for: 0 });
  s.look({ x: 960, y: 520, z: 1 }, { at: codex - 0.35, for: 0.95 });
  s.move(cc.el, { y: [90, 0], opacity: [0, 1] }, { at: 0.05, ease: 'settle' });
  s.move(cx.el, { x: [260, 0], opacity: [0, 1] }, { at: codex - 0.1, ease: 'settle' });
  const add = s.at('Connect', -0.15);
  cc.type(0, add, 0.95); cc.type(1, add + 1.15, 0.2); cc.type(2, add + 1.6, 0.6);
  cx.type(0, codex + 0.1, 0.5); cx.type(1, codex + 0.7, 0.1); cx.type(2, codex + 0.85, 0.45);
  for (const t of [cc, cx]) {
    [3, 4].forEach((i, n) => { t.print(i, same + n * 0.4); s.move(t.rows[i], { background: ['rgba(142,140,245,.5)', 'rgba(142,140,245,.16)'] }, { at: same + n * 0.4, for: 0.7, ease: 'fade' }) });
    t.print(5, same + 0.85);
  }
  s.sound('blip', same, 0.3); s.sound('blip', same + 0.4, 0.3);
  const where = s.html('<div class="where" style="top:790px"><b>Luna gives you both commands:</b> Settings <i>→</i> Harness <i>→</i> Terminals</div>');
  s.show(where, codex + 0.5, { from: 16, ease: 'settle' });

  // ---- what they propose goes to the Inbox ----
  const box = await s.study('inbox', { hash: '#view=needs&pick=d1&insp=on&api=hide&look=dark', ...BOX });
  const mine = box.$$('.gl').filter(e => e.querySelector('.rid').textContent === 'Proposal'), at = mine.map(e => s.rect(e));
  s.look({ x: BOX.x + 720, y: 540, z: 1.06 }, { at: theirs, for: 1.2 });
  const lands = theirs + 1.3;
  [[cc, 'Close the email ticket', 'Claude Code'], [cx, 'Create a ticket for the slow search', 'Codex']].forEach(([t, title, who], i) => {
    const from = s.rect(t.rows[4]), chip = s.html(`<div class="fly"><b>${title}</b><span>${who}</span></div>`);
    chip.style.left = `${from.x}px`; chip.style.top = `${from.y - 8}px`;
    s.move(chip, { opacity: [0, 1], scale: [0.8, 1] }, { at: theirs - 0.15 + i * 0.08, ease: 'pop' });
    s.move(chip, { x: at[i].x + 90 - from.x, y: at[i].y - from.y + 8 }, { at: theirs + 0.1 + i * 0.12, for: 1.15, ease: 'camera' });
    s.move(chip, { opacity: 0 }, { at: lands + i * 0.12, for: 0.15, ease: 'fade' });
    s.sound('pop', lands + i * 0.12, 0.35);
    s.move(mine[i], { opacity: [0, 1] }, { at: lands + i * 0.12 - 0.05, for: 0.25, ease: 'fade' });
  });

  // ---- the card, and the click ----
  const card = await s.study('card', { hash: '#state=terminal&look=dark', x: BOX.x + 990, y: BOX.y + 66, w: 440, h: 700, style: 'box-shadow:none;' });
  card.doc.body.prepend(card.$('#thread'));
  card.frame.style.height = `${card.$('.card').offsetHeight}px`;
  s.show(card.frame, lands + 0.35, { from: 20, ease: 'settle' });
  s.look({ x: BOX.x + 880, y: BOX.y + 260, z: 1.7 }, { at: lands + 0.35, for: 1.0 });
  const press = s.at('your click', 0.3), rows = card.$$('.row'), go = card.$('.foot .primary'), note = card.$('.foot span');
  s.point(go, { at: press - 0.06, for: 0.85 }); s.click(press, { sound: 'approve', gain: 0.5 });
  const metas = rows.map(r => r.querySelector('.m')), was = metas.map(m => m.innerHTML);
  s.draw(t => {
    const n = [0.3, 0.6].filter(d => t >= press + d).length;
    metas.forEach((m, i) => { m.innerHTML = i < n ? '<span style="color:#5BD69C;font-weight:600">✓ Done</span>' : was[i] });
    note.textContent = t < press ? 'Nothing is written until you press it' : `${n} of 2 done`;
    card.$('.card').classList.toggle('waits', t < press);
    for (const b of card.$$('.foot .b')) b.classList.toggle('no', t >= press);
  });
  s.still = same + 1.0;
}
