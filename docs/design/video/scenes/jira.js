import { jiraWindow, WIN } from './sets.js';

/** The camera on the story's own words: the scene after this one starts from the same place. */
export const onWords = (s, w, options) => s.look(w.$('.dcard'), { zoom: 2.35, dy: -30, ...options });

export async function jira(s) {
  const w = await jiraWindow(s);
  s.move(w.frame, { y: [70, 0], scale: [0.96, 1] }, { at: 0, ease: 'settle' });

  // Where work comes from: the glyph of each mode, on its word.
  const modes = w.$$('.modes span'), box = i => s.rect(modes[i]);
  const ring = s.html('<i class="ring"></i>'), names = [['Jira', 4, 'in Jira'], ['GitHub', 3, 'GitHub'], ['Luna’s board', 1, 'own board']];
  const first = s.at('in Jira');
  s.look({ x: WIN.x + 190, y: WIN.y + 105, z: 3.3 }, { at: first - 1.15, for: 1.15 });
  names.forEach(([word, i, said], n) => {
    const r = box(i), at = s.at(said), tag = s.html(`<b class="modetag">${word}</b>`);
    tag.style.left = `${r.x + r.w / 2}px`; tag.style.top = `${r.y + r.h + 8}px`;
    if (n) s.move(ring, { x: r.x, y: r.y }, { at: at - 0.12, ease: 'select' });
    else { s.move(ring, { x: [r.x, r.x], y: [r.y, r.y] }, { at: 0, for: 0 }); s.move(ring, { opacity: [0, 1], scale: [1.5, 1] }, { at: at - 0.05, ease: 'arrive' }) }
    s.move(tag, { opacity: [0, 1], y: [-5, 0] }, { at, ease: 'arrive' });
    s.hide(tag, n < 2 ? s.at(names[n + 1][2]) - 0.12 : s.at('Take this') - 0.35, { for: 0.14 });
  });
  s.hide(ring, s.at('Take this') - 0.35);

  // The story that the film follows.
  s.look({ x: WIN.x + 838, y: WIN.y + 330, z: 1.54 }, { at: s.at('Take this') - 0.3 });
  const row = w.$('.jl[data-pick="PLAT-12"]');
  s.move(row, { boxShadow: ['0 0 0 0px rgba(142,140,245,0)', '0 0 0 2px rgba(142,140,245,.9)'] }, { at: s.at('build the'), for: 0.3, ease: 'fade' });
  const crits = w.$$('.dcard .crit');
  onWords(s, w, { at: s.at('and it is too') - 0.55, for: 1 });
  crits.forEach((c, i) => s.move(c, { color: ['rgb(236,236,238)', 'rgb(240,190,82)'] }, { at: s.at('too big') - 0.1 + i * 0.09, for: 0.25, ease: 'fade' }));
  s.still = s.at('build the') + 0.7;
}
