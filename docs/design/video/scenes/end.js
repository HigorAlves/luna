import { buddy } from './sets.js';

export async function end(s) {
  const title = s.html('<div class="card-title" style="top:150px"><h1 class="h1">Start with one small ticket.</h1><p class="sub" style="font-size:40px">Read the plan. See what comes back.</p><p class="addr">github.com/HigorAlves/luna</p></div>');
  s.show(title.children[0], s.at('Start with'), { from: 30, ease: 'settle' });
  s.show(title.children[1], s.at('Read the plan'), { from: 20, ease: 'settle' });
  s.show(title.children[2], s.at('And see', 0.9), { from: 16, ease: 'settle' });
  // Two rows of six. Each hops in after the one before it, and they all wave at the end.
  const wave = s.at('And see', 0.2);
  ORDER.forEach((key, i) => {
    const x = 335 + (i % 6) * 250, y = i < 6 ? 610 : 825, at = 0.5 + i * 0.09;
    const b = buddy(s, key, { x, y, size: 260, cues: [[wave + i * 0.07, bot => bot.wave()], [wave + 1.9 + i * 0.05, bot => bot.emote('happy')]] });
    s.show(b, at, { from: 90, ease: 'open' });
  });
  s.sound('proud', wave + 0.1, 0.4);
  s.still = wave + 0.9;
}
