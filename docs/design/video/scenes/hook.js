import { greeting, ticketCard } from './sets.js';

// The list, from the bottom of the pile to its top: `[key, title, middle x, middle y, turn]`.
const PILE = [
  ['PLAT-44', 'Dark mode for the emails', 420, 838, -5], ['PLAT-20', 'Show the stock on a product page', 712, 852, 3], ['PLAT-61', 'Speed up the product list', 1010, 844, -2], ['PLAT-28', 'Sign in with a passkey', 1300, 850, 4], ['PLAT-18', 'Two emails for one order', 1540, 836, -6],
  ['PLAT-33', 'Import the price list', 560, 742, 6], ['PLAT-40', 'Export audit log', 862, 748, -4], ['PLAT-31', 'Search the catalog', 1156, 744, 2], ['PLAT-70', 'Fix the tax rounding', 1424, 738, 7],
  ['PLAT-12', 'Build the checkout', 712, 640, -3], ['PLAT-25', 'The cart forgets the coupon', 1010, 646, 5], ['PLAT-77', 'Retry a failed payment call', 1290, 640, -5],
  ['PLAT-52', 'Add a phone field', 890, 548, 4], ['PLAT-66', 'Rename the old settings page', 1120, 544, -7],
];

export async function hook(s) {
  const cards = PILE.map(([key, title, x, y]) => {
    const c = s.html(`<div class="tk">${ticketCard(key, title)}</div>`);
    c.style.left = `${x - 170}px`; c.style.top = `${y - 50}px`;
    return c;
  });
  cards.forEach((c, i) => {
    const at = 0.1 + i * 0.15, turn = PILE[i][4];
    s.move(c, { y: [-PILE[i][3] - 160, 0], rotate: [turn * 5, turn] }, { at, for: 0.55, ease: 'in' });
    s.move(c, { scaleY: [1, 1] }, { at: 0, for: 0 });
    s.move(c, { scaleY: [0.9, 1] }, { at: at + 0.55, ease: 'pop' });
    if (i % 3 === 0) s.sound('blip', at + 0.53, 0.18);
  });

  // Three of them, each on its word.
  const pick = (key, at, x, y, scale, word, tone) => {
    const i = PILE.findIndex(p => p[0] === key), c = cards[i], tag = document.createElement('i');
    tag.className = `tk-tag ${tone}`; tag.textContent = word; c.append(tag);
    s.move(c, { zIndex: [i + 1, i + 1] }, { at: 0, for: 0 }); s.move(c, { zIndex: 40 }, { at, for: 0 });
    s.move(c, { x: [0, x - PILE[i][2]], scale: [1, scale] }, { at, ease: 'settle' });
    s.move(c, { y: y - PILE[i][3], rotate: 0 }, { at, ease: 'settle' });
    s.move(tag, { opacity: [0, 1], scale: [0.6, 1] }, { at: at + 0.35, ease: 'pop' });
    s.sound('pop', at + 0.35, 0.3);
    return c;
  };
  const clear = s.at('Some are clear', 0.1), big = s.at('Some are too big', 0.1), none = s.at('And some should', 0.2);
  pick('PLAT-52', clear, 430, 330, 1.18, 'Clear', 'good');
  const whole = pick('PLAT-12', big, 960, 290, 1.55, 'Too big', 'warn');
  // What is in it comes out as it grows.
  whole.insertAdjacentHTML('beforeend', `<span class="tk-in">${['Cards', 'Wallets', 'Refunds', 'Receipts'].map(w => `<i>${w}</i>`).join('')}</span>`);
  s.move(whole, { height: [100, 138] }, { at: big + 0.3, ease: 'arrive' });
  s.move([...whole.querySelectorAll('.tk-in i')], { opacity: [0, 1], y: [8, 0] }, { at: big + 0.45, ease: 'arrive', each: 0.07 });
  const dead = pick('PLAT-77', none, 1490, 330, 1.18, 'Not needed', 'bad');
  s.move(dead, { filter: ['grayscale(0) brightness(1)', 'grayscale(1) brightness(.62)'] }, { at: s.at('not exist'), for: 0.5, ease: 'fade' });

  // The notch takes the whole list, and Luna comes out.
  const take = s.at('at all', 0.75), hello = s.at('Meet Luna', -0.35), notch = greeting(s, 'luna', { at: hello });
  s.move(notch, { y: [-110, 0], zIndex: [60, 60] }, { at: take - 0.55, for: 0.5, ease: 'out' });
  const order = [...cards.keys()].sort((a, b) => PILE[a][3] - PILE[b][3]);
  order.forEach((i, n) => {
    const c = cards[i], own = ['PLAT-52', 'PLAT-12', 'PLAT-77'].includes(PILE[i][0]) ? n * 0.02 : 0.1 + n * 0.035;
    s.move(c, { x: 960 - PILE[i][2], y: 20 - PILE[i][3], scale: 0.06 }, { at: take + own, for: 0.55, ease: 'in' });
    s.move(c, { opacity: [1, 0] }, { at: take + own + 0.5, for: 0.06, ease: 'fade' });
  });
  s.sound('gulp', take + 0.6, 0.5); s.sound('greet', hello + 0.4, 0.5);
  const name = s.html('<div class="card-title" style="top:470px"><h1 class="h1" style="font-size:150px">Luna</h1><p class="sub">From a ticket to a pull request, on your Mac</p></div>');
  s.show([...name.children], s.at('Luna.', 0.1), { from: 34, ease: 'settle', each: 0.35 });
  s.still = hello + 2.35;
}
