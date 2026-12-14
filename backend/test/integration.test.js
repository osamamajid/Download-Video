// End-to-end tests: a real server, real yt-dlp and ffmpeg, and a local web
// server that plays the part of a video site (so no internet is needed).
//
// Needs yt-dlp and ffmpeg installed. Set YTDLP_PATH if yt-dlp is not on PATH.

const test = require('node:test');
const assert = require('node:assert');
const http = require('http');
const os = require('os');
const path = require('path');
const fs = require('fs');
const { execFileSync } = require('child_process');

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'dv-test-'));
process.env.DOWNLOADS_DIR = path.join(work, 'downloads');
process.env.MAX_ACTIVE_DOWNLOADS = '2';

const { app } = require('../server');

const media = path.join(work, 'media');
fs.mkdirSync(media);

// A 12 second video whose left and right channels differ, so the
// voice-removal tool has something to cancel.
execFileSync('ffmpeg', [
  '-v', 'error', '-y',
  '-f', 'lavfi', '-i', 'testsrc=size=640x360:rate=25:duration=12',
  '-f', 'lavfi', '-i', 'sine=frequency=440:duration=12',
  '-f', 'lavfi', '-i', 'sine=frequency=660:duration=12',
  '-filter_complex', '[1:a][2:a]amerge=inputs=2[a]',
  '-map', '0:v', '-map', '[a]',
  '-c:v', 'libx264', '-preset', 'ultrafast', '-b:v', '2M', '-c:a', 'aac', '-ac', '2',
  path.join(media, 'clip.mp4'),
]);
execFileSync('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc=size=800x600', '-frames:v', '1', path.join(media, 'photo.jpg')]);
fs.writeFileSync(path.join(media, 'book.pdf'), Buffer.concat([Buffer.from('%PDF-1.4\n'), Buffer.alloc(300 * 1024, 65), Buffer.from('\n%%EOF\n')]));

const TYPES = { '.mp4': 'video/mp4', '.jpg': 'image/jpeg', '.pdf': 'application/pdf' };

// Serves the media folder with Range support. /slow/ sends 64 KB every
// 100 ms so a download is still running when the test pauses it.
const site = http.createServer((req, res) => {
  const slow = req.url.startsWith('/slow/');
  const file = path.join(media, path.basename(decodeURIComponent(req.url.split('?')[0])));
  if (!fs.existsSync(file)) {
    res.writeHead(404, { 'Content-Type': 'text/html' });
    return res.end('<html>not found</html>');
  }
  const size = fs.statSync(file).size;
  const type = TYPES[path.extname(file)] || 'application/octet-stream';
  let start = 0;
  let end = size - 1;
  const range = (req.headers.range || '').match(/bytes=(\d+)-(\d*)/);
  if (range) {
    start = Number(range[1]);
    if (range[2]) end = Number(range[2]);
    res.writeHead(206, {
      'Content-Type': type,
      'Accept-Ranges': 'bytes',
      'Content-Range': `bytes ${start}-${end}/${size}`,
      'Content-Length': end - start + 1,
    });
  } else {
    res.writeHead(200, { 'Content-Type': type, 'Accept-Ranges': 'bytes', 'Content-Length': size });
  }
  if (req.method === 'HEAD') return res.end();
  const stream = fs.createReadStream(file, { start, end, highWaterMark: 64 * 1024 });
  if (!slow) return stream.pipe(res);
  stream.on('data', chunk => {
    stream.pause();
    res.write(chunk);
    setTimeout(() => stream.resume(), 100);
  });
  stream.on('end', () => res.end());
  res.on('close', () => stream.destroy());
});

let api;
let apiServer;
let siteUrl;

test.before(async () => {
  await new Promise(r => site.listen(0, '127.0.0.1', r));
  siteUrl = `http://127.0.0.1:${site.address().port}`;
  const server = app.listen(0, '127.0.0.1');
  await new Promise(r => server.once('listening', r));
  api = `http://127.0.0.1:${server.address().port}`;
  apiServer = server;
});

test.after(() => {
  apiServer?.close();
  site.close();
  fs.rmSync(work, { recursive: true, force: true });
});

async function call(method, route, body) {
  const res = await fetch(api + route, {
    method,
    headers: body ? { 'Content-Type': 'application/json' } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data = null;
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
  return { status: res.status, data };
}

async function waitFor(id, statuses, timeout = 60000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    const { data } = await call('GET', `/api/jobs/${id}`);
    if (statuses.includes(data.status)) return data;
    await new Promise(r => setTimeout(r, 150));
  }
  throw new Error(`job ${id} did not reach ${statuses}`);
}

const files = async () => (await call('GET', '/api/files')).data;

test('reads a video link and downloads it into a folder', async () => {
  const info = await call('POST', '/api/video/info', { url: `${siteUrl}/clip.mp4` });
  assert.strictEqual(info.status, 200, JSON.stringify(info.data));
  assert.strictEqual(info.data.kind, 'media');
  assert.strictEqual(info.data.hasVideo, true);

  const start = await call('POST', '/api/downloads', { url: `${siteUrl}/clip.mp4`, mode: 'video', quality: 'best', folder: 'محاضرات' });
  assert.strictEqual(start.status, 202);
  const job = await waitFor(start.data.jobId, ['done', 'error']);
  assert.strictEqual(job.status, 'done', job.error);
  assert.strictEqual(job.type, 'video');
  assert.ok(job.size > 100000);

  const lib = await files();
  const file = lib.files.find(f => f.name === job.file);
  assert.ok(file);
  assert.strictEqual(file.folder, 'محاضرات');
  assert.strictEqual(file.title, 'clip');
  assert.ok(file.duration >= 11);
  assert.deepStrictEqual(lib.folders, [{ name: 'محاضرات', count: 1 }]);
});

test('audio-only download makes an MP3', async () => {
  const start = await call('POST', '/api/downloads', { url: `${siteUrl}/clip.mp4`, mode: 'audio', format: 'mp3' });
  const job = await waitFor(start.data.jobId, ['done', 'error']);
  assert.strictEqual(job.status, 'done', job.error);
  assert.match(job.file, /\.mp3$/);
});

test('pauses a download and resumes it from where it stopped', async () => {
  const start = await call('POST', '/api/downloads', { url: `${siteUrl}/slow/clip.mp4`, mode: 'video', quality: 'best' });
  const id = start.data.jobId;
  const until = Date.now() + 20000;
  let job;
  do {
    await new Promise(r => setTimeout(r, 150));
    job = (await call('GET', `/api/jobs/${id}`)).data;
  } while (!(job.downloadedBytes > 300 * 1024) && Date.now() < until);
  assert.ok(job.downloadedBytes > 300 * 1024, 'download should have started');
  assert.ok(job.speed > 0);

  const paused = await call('POST', `/api/jobs/${id}/pause`);
  assert.strictEqual(paused.data.status, 'paused');
  await new Promise(r => setTimeout(r, 800));
  const stillPaused = (await call('GET', `/api/jobs/${id}`)).data;
  assert.strictEqual(stillPaused.status, 'paused');
  const atPause = stillPaused.downloadedBytes;

  await call('POST', `/api/jobs/${id}/resume`);
  const resumed = await waitFor(id, ['downloading', 'done']);
  assert.ok(resumed.downloadedBytes >= atPause * 0.9, 'resumed from the partial file, not from zero');
  const done = await waitFor(id, ['done', 'error']);
  assert.strictEqual(done.status, 'done', done.error);
  assert.strictEqual(done.size, fs.statSync(path.join(media, 'clip.mp4')).size);
});

test('runs several downloads, two at a time, and cancels one', async () => {
  const start = await call('POST', '/api/downloads', {
    urls: [`${siteUrl}/slow/clip.mp4?a`, `${siteUrl}/slow/clip.mp4?b`, `${siteUrl}/slow/clip.mp4?c`],
    mode: 'video',
    quality: 'best',
  });
  assert.strictEqual(start.status, 202);
  assert.strictEqual(start.data.jobs.length, 3);
  await new Promise(r => setTimeout(r, 1200));
  const { jobs: list } = (await call('GET', '/api/jobs')).data;
  const mine = list.filter(j => start.data.jobs.some(s => s.id === j.id));
  assert.strictEqual(mine.filter(j => j.status === 'downloading').length, 2);
  assert.strictEqual(mine.filter(j => j.status === 'queued').length, 1);

  const third = start.data.jobs[2].id;
  assert.strictEqual((await call('DELETE', `/api/jobs/${third}`)).status, 200);
  await call('POST', '/api/jobs/pause-all');
  const after = (await call('GET', '/api/jobs')).data.jobs;
  assert.ok(!after.some(j => j.id === third));
  for (const s of start.data.jobs.slice(0, 2)) {
    assert.strictEqual(after.find(j => j.id === s.id).status, 'paused');
    await call('DELETE', `/api/jobs/${s.id}`);
  }
  await new Promise(r => setTimeout(r, 500));
  const leftovers = fs.readdirSync(path.join(process.env.DOWNLOADS_DIR, 'videos')).filter(n => n.includes('.part'));
  assert.deepStrictEqual(leftovers, []);
});

test('downloads a PDF and a picture from a direct link', async () => {
  const info = await call('POST', '/api/video/info', { url: `${siteUrl}/book.pdf` });
  assert.strictEqual(info.data.kind, 'file');
  assert.strictEqual(info.data.file.ext, 'pdf');

  for (const name of ['book.pdf', 'photo.jpg']) {
    const start = await call('POST', '/api/downloads', { url: `${siteUrl}/${name}`, mode: 'file' });
    const job = await waitFor(start.data.jobId, ['done', 'error']);
    assert.strictEqual(job.status, 'done', job.error);
    assert.strictEqual(job.type, 'file');
    assert.strictEqual(job.size, fs.statSync(path.join(media, name)).size);
  }
  const lib = await files();
  assert.ok(lib.files.some(f => f.kind === 'pdf'));
  assert.ok(lib.files.some(f => f.kind === 'image'));
});

test('renames, pins, moves, copies and deletes files', async () => {
  const video = (await files()).files.find(f => f.type === 'video' && f.folder === 'محاضرات');
  const renamed = await call('PATCH', `/api/files/video/${encodeURIComponent(video.name)}`, { title: 'رحلة: وادي رم/2' });
  assert.strictEqual(renamed.status, 200, JSON.stringify(renamed.data));
  assert.strictEqual(renamed.data.name, 'رحلة وادي رم 2.mp4');
  assert.strictEqual(renamed.data.folder, 'محاضرات', 'folder follows the rename');

  const pinned = await call('PATCH', `/api/files/video/${encodeURIComponent(renamed.data.name)}`, { pinned: true, folder: 'سفر' });
  assert.strictEqual(pinned.data.pinned, true);
  assert.strictEqual(pinned.data.folder, 'سفر');

  const copy = await call('POST', `/api/files/video/${encodeURIComponent(renamed.data.name)}/copy`);
  assert.strictEqual(copy.status, 201);
  assert.strictEqual(copy.data.name, 'رحلة وادي رم 2 - نسخة.mp4');
  assert.strictEqual(copy.data.folder, 'سفر');

  assert.strictEqual((await call('DELETE', `/api/files/video/${encodeURIComponent(copy.data.name)}`)).status, 200);
  assert.strictEqual((await call('DELETE', '/api/files/video/..%2Fx')).status, 400);
  assert.strictEqual((await call('PATCH', '/api/files/video/nothing.mp4', { pinned: true })).status, 404);

  const thumb = await fetch(`${api}/api/files/video/${encodeURIComponent(renamed.data.name)}/thumbnail`);
  assert.strictEqual(thumb.status, 200);
  assert.strictEqual(thumb.headers.get('content-type'), 'image/jpeg');

  await call('POST', '/api/folders', { name: 'فارغ' });
  await call('PATCH', '/api/folders/%D8%B3%D9%81%D8%B1', { name: 'رحلات' });
  let lib = await files();
  assert.deepStrictEqual(lib.folders.find(f => f.name === 'رحلات'), { name: 'رحلات', count: 1 });
  assert.ok(lib.folders.some(f => f.name === 'فارغ' && f.count === 0));
  await call('DELETE', `/api/folders/${encodeURIComponent('رحلات')}`);
  lib = await files();
  assert.strictEqual(lib.files.find(f => f.name === renamed.data.name).folder, null);
});

test('cuts a ringtone with a waveform', async () => {
  const audio = (await files()).files.find(f => f.type === 'audio');
  const wave = await call('GET', `/api/files/audio/${encodeURIComponent(audio.name)}/waveform?points=50`);
  assert.strictEqual(wave.data.peaks.length, 50);
  assert.ok(Math.max(...wave.data.peaks) === 1);

  const start = await call('POST', '/api/tools/trim', { type: 'audio', name: audio.name, start: 2, end: 7.5, fadeIn: true, fadeOut: true, purpose: 'ringtone' });
  assert.strictEqual(start.status, 202, JSON.stringify(start.data));
  const job = await waitFor(start.data.jobId, ['done', 'error']);
  assert.strictEqual(job.status, 'done', job.error);
  assert.match(job.file, /نغمة رنين\.mp3$/);
  const made = (await files()).files.find(f => f.name === job.file);
  assert.ok(Math.abs(made.duration - 6) <= 1, `duration ${made.duration}`);

  assert.strictEqual((await call('POST', '/api/tools/trim', { type: 'audio', name: audio.name, start: 5, end: 5.2 })).status, 400);
});

test('compresses a video and removes the voice', async () => {
  const video = (await files()).files.find(f => f.type === 'video');
  const c = await call('POST', '/api/tools/compress', { name: video.name, level: 'small' });
  const cj = await waitFor(c.data.jobId, ['done', 'error']);
  assert.strictEqual(cj.status, 'done', cj.error);
  assert.ok(cj.size < video.size, 'compressed file is smaller');
  assert.match(cj.note, /أصغر/);

  const s = await call('POST', '/api/tools/separate', { type: 'video', name: video.name, remove: 'vocals' });
  assert.strictEqual(s.status, 202, JSON.stringify(s.data));
  const sj = await waitFor(s.data.jobId, ['done', 'error']);
  assert.strictEqual(sj.status, 'done', sj.error);
  assert.match(sj.file, /بدون صوت بشري\.mp4$/);
});

test('makes a sticker and explains what needs extra software', async () => {
  const photo = (await files()).files.find(f => f.kind === 'image');
  const s = await call('POST', '/api/tools/sticker', { name: photo.name });
  const job = await waitFor(s.data.jobId, ['done', 'error']);
  assert.strictEqual(job.status, 'done', job.error);
  assert.match(job.file, /ملصق\.webp$/);
  assert.ok(job.size <= 100 * 1024);
  const probe = execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', path.join(process.env.DOWNLOADS_DIR, 'files', job.file)]).toString().trim();
  assert.strictEqual(probe, '512,512');

  const health = (await call('GET', '/api/health')).data;
  if (!health.removeBg) {
    const r = await call('POST', '/api/tools/remove-background', { name: photo.name });
    assert.strictEqual(r.status, 501);
    assert.match(r.data.error, /rembg/);
  }
  if (!health.aiSeparation) {
    const audio = (await files()).files.find(f => f.type === 'audio');
    const r = await call('POST', '/api/tools/separate', { type: 'audio', name: audio.name, remove: 'music' });
    assert.strictEqual(r.status, 501);
  }
});

test('upload a picture from the phone', async () => {
  const res = await fetch(`${api}/api/files/upload`, {
    method: 'POST',
    headers: { 'X-File-Name': encodeURIComponent('صورة الهاتف.jpg'), 'Content-Type': 'application/octet-stream' },
    body: fs.readFileSync(path.join(media, 'photo.jpg')),
  });
  assert.strictEqual(res.status, 201);
  const data = await res.json();
  assert.strictEqual(data.name, 'صورة الهاتف.jpg');
  assert.strictEqual(data.kind, 'image');
});

test('hidden library data is not served', async () => {
  const res = await fetch(`${api}/downloads/.library.json`);
  assert.strictEqual(res.status, 404);
});
