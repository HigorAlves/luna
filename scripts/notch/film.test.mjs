// The film's rules (docs/design/video/): `node --test scripts/notch/film.test.mjs`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { align, chaptersOf, clocked, cuesOf, dressed, joined, measured, privateNames, rangesOf, said, sentences, toSrt, valueAt } from '../../docs/design/video/timing.mjs';
import { bed, presence } from '../../docs/design/video/bed.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const film = JSON.parse(readFileSync(join(root, 'docs/design/video/timeline.json'), 'utf8'));

const script = {
  meta: { title: 'T' },
  scenes: [
    { id: 'a', title: 'One', text: 'Hello there.', lead: 0.5, tail: 0.5 },
    { id: 'b', title: 'Two', text: 'Do you not want one? Untick it.', lead: 1, tail: 1, min: 9 },
  ],
};
const voice = { scenes: [
  { id: 'a', durationS: 2, words: [{ w: 'Hello', t0: 0.1, t1: 0.5 }, { w: 'there.', t0: 0.6, t1: 1 }] },
  { id: 'b', durationS: 4, words: [{ w: 'Do', t0: 0, t1: 0.2 }, { w: 'you', t0: 0.2, t1: 0.4 }, { w: 'not', t0: 0.4, t1: 0.6 }, { w: 'want', t0: 0.6, t1: 0.9 },
    { w: 'one?', t0: 0.9, t1: 1.2 }, { w: 'Untic', t0: 2, t1: 2.4 }, { w: 'it.', t0: 2.4, t1: 2.8 }] },
] };

test('a scene is said one sentence at a time, because the voice cuts a long text short', () => {
  assert.deepEqual(sentences('Untick it. [1.2] Nothing is written. Now?'), [{ text: 'Untick it.', gap: 1.2 }, { text: 'Nothing is written.', gap: 0.45 }, { text: 'Now?', gap: 0 }]);
  for (const s of film.scenes) for (const { text } of sentences(s.text)) assert.ok(text.length < 300, text);
});

test('sentences join into one voice, their words on its clock, the silence round each one gone', () => {
  const parts = [{ gap: 0.5, from: 0.2, to: 1.2, words: [{ w: 'One.', t0: 0.3, t1: 1.1 }] }, { gap: 0, from: 0.1, to: 0.9, words: [{ w: 'Two.', t0: 0.2, t1: 0.9 }] }];
  const v = joined('a', parts);
  assert.equal(v.durationS, 2.3);
  assert.deepEqual(v.words.map(w => [w.t0, w.t1]), [[0.1, 0.9], [1.6, 2.3]]);
  assert.deepEqual(v.at, [0, 1.5]);
});

test('scenes follow each other with no gap, each as long as its voice needs', () => {
  const m = measured(script, voice);
  assert.deepEqual(m.scenes.map(s => [s.start, s.end]), [[0, 3], [3, 12]]);
  assert.equal(m.dur, 12);
  assert.equal(m.scenes[1].voiceAt, 4);
});

test('a scene whose voice is missing stops the film', () => {
  assert.throws(() => measured(script, { scenes: voice.scenes.slice(0, 1) }), /"b" has no voice/);
});

test('a move bound to words lands on them, on the scene\'s own clock', () => {
  const b = measured(script, voice).scenes[1];
  assert.equal(said(b, 'Untick it'), 3);
  assert.equal(said(b, 'want one'), 1.6);
});

test('a pause in the script is not a word', () => {
  const m = measured({ scenes: [{ id: 'a', title: 'One', text: 'Hello [2] there.', lead: 0 }] }, voice);
  assert.deepEqual(m.scenes[0].words.map(w => w.w), ['Hello', 'there.']);
});

test('words that the scene does not say stop the film', () => {
  assert.throws(() => said(measured(script, voice).scenes[0], 'Untick'), /"a" never says "Untick"/);
});

test('the script\'s words are kept where the ear misheard them, each inside its neighbours', () => {
  const words = align('Luna watches PLAT twelve now', [{ w: 'Luna', t0: 0, t1: 0.4 }, { w: 'watch', t0: 0.5, t1: 0.8 }, { w: 'is', t0: 0.8, t1: 0.9 }, { w: 'flat', t0: 1, t1: 1.3 }, { w: 'now.', t0: 2, t1: 2.3 }]);
  assert.deepEqual(words.map(w => w.w), ['Luna', 'watches', 'PLAT', 'twelve', 'now']);
  for (let i = 1; i < words.length; i++) assert.ok(words[i].t0 >= words[i - 1].t0 && words[i].t1 > words[i].t0, JSON.stringify(words[i]));
  assert.equal(words[4].t0, 2);
});

test('a caption is one readable line, on the film\'s clock, and never over the next one', () => {
  const long = { scenes: [{ id: 'a', title: 'One', lead: 0, tail: 0, text: 'It tells you what is not clear, what is missing, and if the ticket is too big. You answer, as you would with a colleague.' }] };
  const words = long.scenes[0].text.split(' ').map((w, i) => ({ w, t0: i * 0.3, t1: i * 0.3 + 0.25 }));
  const cues = cuesOf(measured(long, { scenes: [{ id: 'a', durationS: 8, words }] }));
  assert.equal(cues.map(c => c.text).join(' '), long.scenes[0].text);
  for (const [i, c] of cues.entries()) {
    assert.ok(c.text.length <= 62, c.text);
    assert.ok(c.to > c.from);
    if (cues[i + 1]) assert.ok(c.to <= cues[i + 1].from, `${c.text} runs into the next`);
  }
});

test('captions as SubRip, scenes as chapters', () => {
  assert.equal(toSrt([{ from: 0.5, to: 61.25, text: 'Hello.' }]), '1\n00:00:00,500 --> 00:01:01,250\nHello.\n');
  const meta = chaptersOf(measured(script, voice), 'My film');
  assert.match(meta, /^;FFMETADATA1\ntitle=My film\n/);
  assert.match(meta, /\[CHAPTER\]\nTIMEBASE=1\/1000\nSTART=3000\nEND=12000\ntitle=Two\n/);
});

test('a value holds before its first move and after its last, and a cut-off move carries on from where it is', () => {
  const lin = p => p, mix = (a, b) => p => a + (b - a) * p;
  const segs = [{ at: 1, for: 1, ease: lin, mix: mix(0, 10) }, { at: 3, for: 2, ease: lin, mix: mix(10, 0) }];
  assert.deepEqual([0, 1, 1.5, 2, 2.9, 4, 9].map(t => valueAt(segs, t)), [0, 0, 5, 10, 10, 5, 0]);
});

test('a study\'s text is changed only where the film says, and a study that moved on stops the film', () => {
  assert.equal(dressed('<head></head><b>luna-notch</b>', { css: 'b{color:red}', edits: [['<b>luna-notch</b>', '<b>app</b>']] }), '<head></head><style>b{color:red}</style><b>app</b>');
  assert.equal(dressed('<head></head>const I = {a: 1};\nconst S = 2;', { edits: [['const I =', 'const S', 'const I = 9;\n']] }), '<head></head>const I = 9;\nconst S = 2;');
  assert.throws(() => dressed('<head></head>', { edits: [['gone', 'x']] }), /found 0 times: gone/);
  assert.throws(() => dressed('<head></head>a a', { edits: [['a a', 'x'], ['head', 'x']] }), /found 2 times: head/);
});

test('a long sentence breaks at its colon, else at the comma nearest its middle', () => {
  const lines = text => cuesOf({ scenes: [{ start: 0, words: text.split(' ').map((w, i) => ({ w, t0: i, t1: i + 1 })) }] }).map(c => c.text);
  assert.deepEqual(lines('A low-risk plan can go on by itself after ten minutes, and you can turn that off.'), ['A low-risk plan can go on by itself after ten minutes,', 'and you can turn that off.']);
  assert.deepEqual(lines('For a web app, an agent also uses it in a real browser, and keeps the evidence.'), ['For a web app, an agent also uses it in a real browser,', 'and keeps the evidence.']);
  // A colon is a better place than any comma: it keeps the list after it whole.
  assert.deepEqual(lines("Work starts where your team already is: in Jira, on GitHub, or on Luna's own board."), ['Work starts where your team already is:', "in Jira, on GitHub, or on Luna's own board."]);
});

test('a real name on the screen is found, a demo name is not', () => {
  assert.deepEqual(privateNames('acme/app · ana · PLAT-12 · octo'), []);
  assert.deepEqual(privateNames('@HigorAlves opened gatherapi#879 in Discover'), ['HigorAlves', 'gatherapi', 'Discover']);
});

test("the repository's address may be on the screen, its owner's name alone may not", () => {
  assert.deepEqual(privateNames('git clone https://github.com/HigorAlves/luna.git && cd luna · github.com/HigorAlves/luna'), []);
  assert.deepEqual(privateNames('github.com/HigorAlves/other'), ['HigorAlves']);
  assert.deepEqual(privateNames('github.com/HigorAlves/luna-notch'), ['HigorAlves', 'luna-notch']);
  assert.deepEqual(privateNames('github.com/HigorAlves/luna by @HigorAlves'), ['HigorAlves']);
});

test('every claim of the film names a file that still says it', () => {
  assert.ok(film.facts.length >= 20);
  for (const f of film.facts) {
    assert.ok(existsSync(join(root, f.source)), f.source);
    assert.ok(readFileSync(join(root, f.source), 'utf8').includes(f.quote), `${f.source} no longer says: ${f.quote}`);
  }
});

test('the script holds no real name, and no scene is without a voice', () => {
  assert.deepEqual(privateNames(film.scenes.map(s => `${s.title} ${s.text}`).join(' ')), []);
  for (const s of film.scenes) assert.ok(s.text.trim(), s.id);
});

test('every study in the film can still be dressed', async () => {
  const { STUDIES } = await import('../../docs/design/video/studies.mjs');
  for (const [name, study] of Object.entries(STUDIES)) assert.ok(dressed(readFileSync(join(root, study.file), 'utf8'), study).includes(study.css.slice(0, 60)), name);
  assert.ok(Object.keys(STUDIES).length >= 2);
});

test('a study with no head gets the film\'s styles after its own, and its clock before its first script', () => {
  const page = '<title>Island</title><style>b{color:red}</style><script>go()</script>';
  assert.equal(dressed(page, { css: 'b{color:blue}' }), '<title>Island</title><style>b{color:red}</style><style>b{color:blue}</style><script>go()</script>');
  assert.equal(clocked(page, '<script>clock</script>'), `<script>clock</script>${page}`);
  assert.equal(clocked('<html><head><title>x</title></head>', '<script>clock</script>'), '<html><head><script>clock</script><title>x</title></head>');
});

test('the film is cut into ranges that share no frame and lose none', () => {
  const cut = rangesOf(241.308, 60, 12), frames = cut.map(r => [Math.round(r.from * 60), Math.round(r.to * 60)]);
  assert.equal(frames[0][0], 0);
  assert.equal(frames.at(-1)[1], Math.round(241.308 * 60));
  frames.slice(1).forEach(([from], i) => assert.equal(from, frames[i][1]));
  // No short one at the end: each costs a Chrome.
  for (const r of cut) assert.ok(r.to - r.from > 6 && r.to - r.from <= 12, `${r.to - r.from} s`);
  assert.deepEqual(rangesOf(5, 30, 12), [{ from: 0, to: 5 }]);
});

test('the bed goes down under the voice, and it starts and ends in silence', () => {
  const rate = 8000, dur = 40, voice = new Float32Array(dur * rate).map((_, i) => i > 10 * rate && i < 25 * rate ? 0.3 * Math.sin(i / 3) : 0);
  const [left, right] = bed(dur, rate, presence(voice, rate));
  const loud = (pcm, from, to) => Math.sqrt(pcm.slice(from * rate, to * rate).reduce((n, v) => n + v * v, 0) / ((to - from) * rate));
  assert.equal(left.length, dur * rate);
  assert.ok(loud(left, 14, 23) < loud(left, 28, 36) * 0.6, `${loud(left, 14, 23)} under the voice, ${loud(left, 28, 36)} alone`);
  assert.ok(loud(left, 0, 0.1) < 0.002 && loud(left, 39.9, 40) < 0.002);
  assert.ok(left.every(v => Math.abs(v) <= 1) && left.some((v, i) => v !== right[i]));
  assert.deepEqual(bed(dur, rate, presence(voice, rate))[0].slice(90000, 90050), left.slice(90000, 90050));
});

test("each sound of a scene is one of Luna's own", () => {
  const scenes = join(root, 'docs/design/video/scenes'), names = new Set();
  for (const f of readdirSync(scenes)) for (const m of readFileSync(join(scenes, f), 'utf8').matchAll(/sound(?:\(|: )'([a-z]+)'/g)) names.add(m[1]);
  assert.ok(names.size > 5);
  for (const n of names) assert.ok(existsSync(join(root, `apple/Luna/Resources/sounds/${n}.wav`)), n);
});
