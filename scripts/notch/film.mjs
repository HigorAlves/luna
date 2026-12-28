#!/usr/bin/env node
// Makes the Luna film (docs/design/video/) into ~/Movies/Luna. Needs Google Chrome, ffmpeg and, for the voice,
// the runner-video image (`pnpm --filter @hardness/machine runner-video:build`); no packages.
//
//   node scripts/notch/film.mjs voice            the voice, each word's time, the captions
//   node scripts/notch/film.mjs serve            the page with a scrubber, to look at a scene
//   node scripts/notch/film.mjs stills [ids…]    a picture of a scene, or of a moment: id@seconds, or seconds
//   node scripts/notch/film.mjs storyboard       every scene's pictures and words on one page, with the voice
//   node scripts/notch/film.mjs draft [ids…]     720p, 30 fps
//   node scripts/notch/film.mjs final            1080p, 60 fps, with chapters and a cover
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, createReadStream, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { homedir } from 'node:os';
import { extname, join, normalize } from 'node:path';
import { pathToFileURL } from 'node:url';
import { launch, evaluate, root } from './readme-media.mjs';
import { STUDIES } from '../../docs/design/video/studies.mjs';
import { bed, presence } from '../../docs/design/video/bed.mjs';
import { chaptersOf, clocked, cuesOf, dressed, joined, measured, privateNames, rangesOf, sentences, spoken, toSrt } from '../../docs/design/video/timing.mjs';

const VIDEO = 'docs/design/video';
const OUT = process.env.LUNA_FILM_DIR || join(homedir(), 'Movies/Luna');
const WORK = join(OUT, 'work');
const IMAGE = process.env.RUNNER_VIDEO_IMAGE || 'hardness-runner-video:dev';
const read = path => JSON.parse(readFileSync(path, 'utf8'));
const script = () => read(join(root, VIDEO, 'timeline.json'));
const timed = () => {
  const file = join(WORK, 'voice/voice.json');
  if (!existsSync(file)) throw new Error('No voice yet: run `node scripts/notch/film.mjs voice`');
  return measured(script(), read(file));
};
const ffmpeg = args => execFileSync('ffmpeg', ['-v', 'error', '-y', ...args], { stdio: ['ignore', 'inherit', 'inherit'] });

// ---- the voice: the machine's own video image, with no network ----
const RATE = 24000;
/** A clip's samples, and where its sound starts and ends: the voice puts silence round each sentence. */
function clip(file, tempo) {
  const raw = execFileSync('ffmpeg', ['-v', 'error', '-i', file, '-af', `atempo=${tempo}`, '-ac', '1', '-ar', String(RATE), '-f', 's16le', '-'], { maxBuffer: 1 << 28 });
  const pcm = new Int16Array(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength - raw.byteLength % 2));
  const loud = i => Math.abs(pcm[i]) > 260;
  let from = 0, to = pcm.length - 1;
  while (from < to && !loud(from)) from++;
  while (to > from && !loud(to)) to--;
  return { pcm, from: Math.max(0, from / RATE - 0.03), to: Math.min(pcm.length / RATE, to / RATE + 0.08) };
}

function voice() {
  const film = script(), dir = join(WORK, 'voice'), tempo = film.meta.tempo ?? 1;
  mkdirSync(dir, { recursive: true });
  // One sentence a clip: the voice cuts a text short after about 510 tokens. The tool writes into the timeline it reads, so it gets a copy.
  const parts = film.scenes.flatMap(s => sentences(s.text).map((p, i) => ({ ...p, scene: s.id, id: `${s.id}-${String(i).padStart(2, '0')}` })));
  writeFileSync(join(WORK, 'timeline.json'), JSON.stringify({ ...film, scenes: parts.map(p => ({ id: p.id, title: p.id, kind: 'demo', start: 0, end: 1, text: p.text })) }));
  execFileSync('docker', ['run', '--rm', '--network', 'none', '--read-only', '--tmpfs', '/tmp:rw,exec,size=512m',
    '--security-opt', 'no-new-privileges', '--memory', '4g', '--cpus', '4', '--pids-limit', '1024',
    '--user', `${process.getuid()}:${process.getgid()}`, '-e', 'HOME=/tmp', '-v', `${WORK}:/work`, '-w', '/work',
    '--entrypoint', 'node', IMAGE, '/video-tools/tools/narrate.ts', '--timeline', '/work/timeline.json', '--out', '/work/narration'],
  { stdio: ['ignore', 'inherit', 'ignore'] });
  const heard = read(join(WORK, 'narration/narration.json')).scenes;
  const scenes = film.scenes.map(s => {
    // The clip as the voice made it: the tool's own levelling pumps on a sentence this short, so the whole track is levelled once, at the end.
    const own = parts.filter(p => p.scene === s.id).map(p => ({ ...p, ...clip(join(WORK, `narration/scene-${p.id}.wav`), tempo),
      words: heard.find(h => h.id === p.id).words.map(w => ({ w: w.w, t0: w.t0 / tempo, t1: w.t1 / tempo })) }));
    const v = joined(s.id, own), out = new Int16Array(Math.ceil(v.durationS * RATE) + 8);
    own.forEach((p, i) => out.set(p.pcm.subarray(Math.round(p.from * RATE), Math.round(p.to * RATE)), Math.round(v.at[i] * RATE)));
    execFileSync('ffmpeg', ['-v', 'error', '-y', '-f', 's16le', '-ar', String(RATE), '-ac', '1', '-i', '-', join(dir, `${s.id}.wav`)], { input: Buffer.from(out.buffer) });
    return v;
  });
  writeFileSync(join(dir, 'voice.json'), JSON.stringify({ scenes }, null, 1));
  const m = timed();
  writeFileSync(join(OUT, 'luna-film.srt'), toSrt(cuesOf(m)));
  for (const s of m.scenes) console.log(`${s.start.toFixed(1).padStart(6)}  ${s.length.toFixed(1).padStart(5)} s  ${s.id}`);
  console.log(`${m.dur.toFixed(1)} s`);
}

// ---- the page: served on this Mac only, each study dressed on its way out ----
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml', '.wav': 'audio/wav' };
const OPEN = ['/docs/design/', '/apps/site/node_modules/motion/dist/', '/apple/Luna/Assets.xcassets/AppIcon.appiconset/'];
/** A study that moves by requestAnimationFrame moves by `filmClock(t)` in its place: always the same steps, so the same picture. */
const CLOCK = `<script>(() => {
  let now = 0, id = 0, steps = 0, seed = 7; const due = new Map(), day = Date.UTC(2026, 3, 20, 13, 14);
  window.requestAnimationFrame = f => (due.set(++id, f), id); window.cancelAnimationFrame = i => due.delete(i);
  performance.now = () => now; Date.now = () => day + now;
  Math.random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  window.filmClock = t => { for (const to = Math.round(t * 60); steps < to; steps++) { now += 1000 / 60; const run = [...due.values()]; due.clear(); for (const f of run) f(now) } };
})()</script>`;

function serve(port = 0) {
  const server = createServer((req, res) => {
    const url = new URL(req.url, 'http://film'), path = normalize(decodeURIComponent(url.pathname)), name = url.searchParams.get('film');
    const file = path.startsWith('/work/') ? join(OUT, path) : OPEN.some(o => path.startsWith(o)) ? join(root, path) : null;
    if (!file || !existsSync(file) || !statSync(file).isFile()) { res.writeHead(404).end(); return }
    res.writeHead(200, { 'content-type': TYPES[extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' });
    if (!name) { createReadStream(file).pipe(res); return }
    try { res.end(clocked(dressed(readFileSync(file, 'utf8'), STUDIES[name]), CLOCK)) } catch (e) { console.error(`${name}: ${e.message}`); res.end() }
  });
  return new Promise(ok => server.listen(port, '127.0.0.1', () => ok({ url: `http://127.0.0.1:${server.address().port}/${VIDEO}/film.html`, close: () => server.close() })));
}

/** The film in a Chrome of its own, ready to be drawn at any moment. */
async function page(url, only) {
  const cdp = await launch();
  try {
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
    await cdp.send('Page.enable');
    const loaded = cdp.once('Page.loadEventFired');
    await cdp.send('Page.navigate', { url: only ? `${url}?only=${only.join(',')}` : url });
    await loaded;
    await evaluate(cdp, 'new Promise((ok, no) => { const go = () => window.film ? film.ready.then(() => ok(), no) : setTimeout(go, 20); go(); setTimeout(() => no(new Error("The film did not start")), 60000) })');
    return cdp;
  } catch (e) { await cdp.close(); throw e }
}
async function shot(cdp, t) {
  await evaluate(cdp, `film.seek(${t})`);
  return Buffer.from((await cdp.send('Page.captureScreenshot', { format: 'png', optimizeForSpeed: true })).data, 'base64');
}

/** The scenes that a moment needs: its own, and the one that it fades from. */
const around = (film, from, to) => film.scenes.filter((s, i) => s.start < to && (film.scenes[i + 1]?.start ?? film.dur) + 0.5 > from).map(s => s.id);

async function stills(wanted) {
  const made = [], film = timed(), dir = join(WORK, 'stills'), { url, close } = await serve();
  mkdirSync(dir, { recursive: true });
  const at = w => /^[\d.]+$/.test(w) ? { name: `t-${w}`, t: Number(w) } : (([id, s]) => { const scene = film.scenes.find(x => x.id === id); if (!scene) throw new Error(`No scene "${id}"`); return { name: s ? `${id}-${s}` : id, t: scene.start + Number(s ?? 0), scene, own: !s } })(w.split('@'));
  let cdp, open;
  try {
    for (const w of wanted.length ? wanted : film.scenes.map(s => s.id)) {
      const p = at(w), only = p.scene ? [p.scene.id] : around(film, p.t, p.t + 0.01);
      // One Chrome for the pictures of one scene, one after another.
      if (open !== only.join()) { await cdp?.close(); cdp = null; cdp = await page(url, only); open = only.join() }
      const t = p.own ? p.scene.start + await evaluate(cdp, `film.stills[${JSON.stringify(p.scene.id)}] ?? 1`) : p.t, file = join(dir, `${p.name}.png`);
      writeFileSync(file, await shot(cdp, t));
      const real = privateNames(await evaluate(cdp, 'film.words()'));
      if (real.length) throw new Error(`Real names on the screen at ${t}: ${real.join(', ')}`);
      made.push({ scene: p.scene?.id, t, file });
      console.log(`${t.toFixed(2).padStart(7)}  ${file}`);
    }
  } finally { await cdp?.close(); close() }
  return made;
}

// ---- the sound: each clip in its place, then the whole levelled once ----
const HZ = 48000, LUFS = -14;
const samples = file => { const raw = execFileSync('ffmpeg', ['-v', 'error', '-i', file, '-ac', '1', '-ar', String(HZ), '-f', 'f32le', '-'], { maxBuffer: 1 << 28 }); return new Float32Array(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength)) };
const lay = (all, pcm, at, gain) => { for (let i = 0, from = Math.round(at * HZ); i < pcm.length && from + i < all.length; i++) all[from + i] += pcm[i] * gain };
const highest = pcm => pcm.reduce((m, v) => Math.max(m, Math.abs(v)), 0);
/** The voice, Luna's sounds (`{ name, at, gain }`, in seconds of the film) and, as loud as `music`, the bed. */
function mixed(film, out, { sounds = [], music = 0 } = {}) {
  const wav = join(WORK, 'mix.wav'), voice = new Float32Array(Math.round(film.dur * HZ)), heard = new Map();
  for (const s of film.scenes) lay(voice, samples(join(WORK, `voice/${s.id}.wav`)), s.voiceAt, 1);
  const [left, right] = music ? bed(film.dur, HZ, presence(voice, HZ)) : [0, 0].map(() => new Float32Array(voice.length));
  const both = new Float32Array(voice.length * 2), effects = new Float32Array(voice.length);
  for (const { name, at, gain } of sounds) {
    // On disk the sounds are as loud as the app wants them, from a tick to a chime 32 dB above it. Here `gain` says it all.
    if (!heard.has(name)) { const pcm = samples(join(root, `apple/Luna/Resources/sounds/${name}.wav`)), peak = highest(pcm); heard.set(name, pcm.map(v => v / peak)) }
    lay(effects, heard.get(name), at, gain * 0.6);
  }
  for (let i = 0; i < voice.length; i++) { const mid = voice[i] + effects[i]; both[i * 2] = mid + left[i] * music; both[i * 2 + 1] = mid + right[i] * music }
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-f', 'f32le', '-ar', String(HZ), '-ac', '2', '-i', '-', '-c:a', 'pcm_f32le', wav], { input: Buffer.from(both.buffer), maxBuffer: 1 << 28 });
  // Its peaks are tamed first; then one gain for the whole film brings it to the loudness that players expect.
  const tame = 'highpass=f=50,acompressor=threshold=-22dB:ratio=3:attack=4:release=140';
  const said = spawnSync('ffmpeg', ['-hide_banner', '-i', wav, '-af', `${tame},ebur128`, '-f', 'null', '-'], { encoding: 'utf8', maxBuffer: 1 << 28 }).stderr;
  const is = Number(said.slice(said.lastIndexOf('Summary:')).match(/I:\s+(-?[\d.]+) LUFS/)[1]);
  ffmpeg(['-i', wav, '-af', `${tame},volume=${(LUFS - is).toFixed(2)}dB,alimiter=limit=0.75:level=false`, '-c:a', 'aac', '-b:a', '192k', out]);
}

// ---- the storyboard: what to change while a change is cheap ----
const clock = t => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`;
async function storyboard() {
  const film = timed(), { scenes } = script(), dir = join(OUT, 'storyboard');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(OUT, 'luna-film.srt'), toSrt(cuesOf(film)));
  mixed(film, join(dir, 'voice.m4a'));
  const made = await stills(scenes.flatMap(s => [s.id, ...(s.beats ?? []).map(b => `${s.id}@${b}`)]));
  const rows = film.scenes.map((s, i) => {
    const pictures = made.filter(m => m.scene === s.id).sort((a, b) => a.t - b.t).map((m, n) => {
      const name = `${s.id}-${n + 1}.jpg`;
      ffmpeg(['-i', m.file, '-vf', 'scale=960:-2:flags=lanczos', '-q:v', '3', join(dir, name)]);
      return `<figure data-t="${m.t}"><img src="${name}" alt=""><figcaption>${clock(m.t)}</figcaption></figure>`;
    });
    return `<section data-t="${s.start}" data-to="${s.end}"><div><h2><i>${i + 1}</i>${s.title}</h2><time>${clock(s.start)}–${clock(s.end)}</time><p>${spoken(scenes[i].text)}</p></div><div class="shots">${pictures.join('')}</div></section>`;
  });
  writeFileSync(join(dir, 'index.html'), `<!doctype html><html lang="en"><meta charset="utf-8"><title>Luna film: storyboard</title><style>
:root{color-scheme:dark}*{box-sizing:border-box}body{margin:0;background:#11142C;color:#ECECF4;font:16px/1.5 -apple-system,BlinkMacSystemFont,sans-serif}
header{position:sticky;top:0;z-index:2;display:flex;gap:28px;align-items:center;padding:14px 32px;background:rgba(13,15,32,.96);border-bottom:1px solid rgba(255,255,255,.12)}h1{font-size:21px;margin:0;white-space:nowrap}audio{flex:1;height:38px}
section{display:grid;grid-template-columns:330px 1fr;gap:28px;padding:24px 32px;border-bottom:1px solid rgba(255,255,255,.09)}section.now{background:#1B1E40}h2{margin:0;font-size:20px;display:flex;gap:10px}h2 i{font-style:normal;color:#A9A7FF}time{color:rgba(236,236,244,.6);font-size:14px}p{margin:10px 0 0;color:rgba(236,236,244,.86)}
.shots{display:grid;grid-template-columns:repeat(auto-fill,minmax(330px,1fr));gap:14px;align-content:start}figure{margin:0;cursor:pointer}img{display:block;width:100%;border-radius:9px;border:1px solid rgba(255,255,255,.14)}figcaption{font-size:13px;color:rgba(236,236,244,.6);margin-top:4px}
</style><header><h1>Luna film: storyboard · ${clock(film.dur)}</h1><audio controls preload="auto" src="voice.m4a"></audio></header>${rows.join('\n')}
<script>const a=document.querySelector('audio');document.onclick=e=>{const f=e.target.closest('figure');if(f){a.currentTime=f.dataset.t;a.play()}};a.ontimeupdate=()=>{for(const s of document.querySelectorAll('section'))s.classList.toggle('now',!a.paused&&a.currentTime>=s.dataset.t&&a.currentTime<s.dataset.to)}</script></html>`);
  // The same page as one picture.
  const cdp = await launch();
  try {
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1800, height: 1200, deviceScaleFactor: 1.5, mobile: false });
    await cdp.send('Page.enable');
    const loaded = cdp.once('Page.loadEventFired');
    await cdp.send('Page.navigate', { url: pathToFileURL(join(dir, 'index.html')).href }); await loaded;
    const height = await evaluate(cdp, 'document.documentElement.scrollHeight');
    writeFileSync(join(OUT, 'storyboard.png'), Buffer.from((await cdp.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true, clip: { x: 0, y: 0, width: 1800, height, scale: 1 } })).data, 'base64'));
  } finally { await cdp.close() }
  console.log(join(dir, 'index.html'));
}

// ---- the film ----
/** Frames `from`..`to` of the film into one silent clip that loses nothing: the whole is encoded once, at the end. */
async function clipOf(url, film, { from, to, fps, height, file }) {
  const cdp = await page(url, around(film, from, to));
  const enc = spawn('ffmpeg', ['-v', 'error', '-y', '-f', 'image2pipe', '-framerate', String(fps), '-c:v', 'png', '-i', '-', '-an', '-vf', `scale=-2:${height}:flags=lanczos:out_color_matrix=bt709:out_range=tv,format=yuv420p`,
    '-c:v', 'libx264', '-preset', 'ultrafast', '-qp', '0', ...BT709, file], { stdio: ['pipe', 'inherit', 'inherit'] });
  const ended = new Promise((ok, no) => enc.on('close', code => code ? no(new Error(`ffmpeg: ${code}`)) : ok()));
  const hash = createHash('sha256'), real = new Set();
  try {
    await evaluate(cdp, `film.warm(${from}, ${fps})`);
    // Whole frames of the film's own grid, so that two clips meet with no frame twice.
    for (let n = Math.round(from * fps); n < Math.round(to * fps); n++) {
      const png = await shot(cdp, n / fps);
      hash.update(png);
      if (!enc.stdin.write(png)) await new Promise(ok => enc.stdin.once('drain', ok));
      if (n % fps === 0) for (const name of privateNames(await evaluate(cdp, 'film.words()'))) real.add(name);
    }
    enc.stdin.end();
    await ended;
  } finally { await cdp.close() }
  if (real.size) throw new Error(`Real names on the screen, ${from}-${to} s: ${[...real].join(', ')}`);
  return hash.digest('hex');
}
const BT709 = ['-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv'];

/** The film, or the scenes `ids` of it, with its sound. Eight Chromes draw it, each a few seconds at a time. */
async function render(name, { fps, height, crf, preset, ids = [] }) {
  const film = timed(), { meta } = script(), dir = join(WORK, name), { url, close } = await serve(), began = Date.now();
  const unknown = ids.filter(id => !film.scenes.some(s => s.id === id));
  if (unknown.length) throw new Error(`No scene ${unknown.join(', ')}`);
  rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true });
  const part = ids.length ? { from: film.scenes.find(s => s.id === ids[0]).start, to: film.scenes.find(s => s.id === ids.at(-1)).end } : { from: 0, to: film.dur };
  const clips = rangesOf(film.dur, fps, 12).filter(r => r.to > part.from && r.from < part.to).map((r, i) => ({ ...r, file: join(dir, `${String(i).padStart(2, '0')}.mkv`) }));
  const sound = join(dir, 'sound.m4a'), silent = join(dir, 'clips.txt'), about = join(dir, 'chapters.txt'), out = join(OUT, `${name}.mp4`);
  try {
    const whole = await page(url);
    try { mixed(film, sound, { sounds: await evaluate(whole, 'film.sounds'), music: meta.music ?? 0 }) } finally { await whole.close() }
    const left = [...clips];
    // After an error the others end the clip in hand, so that each closes its Chrome.
    const ends = await Promise.allSettled(Array.from({ length: Math.min(8, left.length) }, async () => {
      for (let c; (c = left.shift());) try {
        await clipOf(url, film, { ...c, fps, height });
        console.log(`${clock(c.from)}–${clock(c.to)}  ${left.length} left, ${Math.round((Date.now() - began) / 1000)} s`);
      } catch (e) { left.length = 0; throw e }
    }));
    for (const e of ends) if (e.reason) throw e.reason;
  } finally { close() }
  writeFileSync(silent, clips.map(c => `file '${c.file}'\n`).join(''));
  writeFileSync(about, chaptersOf(film, meta.title));
  const [from, to] = [clips[0].from, clips.at(-1).to];
  ffmpeg(['-f', 'concat', '-safe', '0', '-i', silent, '-ss', String(from), '-t', String(to - from), '-i', sound, ...(ids.length ? [] : ['-i', about, '-map_metadata', '2', '-map_chapters', '2']), '-map', '0:v', '-map', '1:a',
    // aq-mode 3 gives the dark parts their bits: without it, a window that fades out stays as a ghost on the night sky.
    '-r', String(fps), '-c:v', 'libx264', '-preset', preset, '-crf', crf, '-aq-mode', '3', '-pix_fmt', 'yuv420p', ...BT709, '-c:a', 'copy', '-movflags', '+faststart', out]);
  writeFileSync(join(OUT, 'luna-film.srt'), toSrt(cuesOf(film)));
  rmSync(dir, { recursive: true, force: true });
  console.log(out);
}
async function final() {
  await render('luna-film', { fps: 60, height: 1080, crf: '17', preset: 'slow' });
  const [cover] = await stills([script().meta.cover]);
  copyFileSync(cover.file, join(OUT, 'luna-film-cover.png'));
}

export { timed, WORK, OUT, serve, clipOf, page, shot, around };

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [command, ...rest] = process.argv.slice(2);
  if (command === 'voice') voice();
  else if (command === 'serve') console.log(`${(await serve(4399)).url}?look`);
  else if (command === 'stills') await stills(rest);
  else if (command === 'storyboard') await storyboard();
  else if (command === 'draft') await render('luna-film-draft', { fps: 30, height: 720, crf: '23', preset: 'medium', ids: rest });
  else if (command === 'final') await final();
  else { console.error('voice | serve | stills | storyboard | draft | final'); process.exit(1) }
}
