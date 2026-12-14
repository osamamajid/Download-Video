// The download list: every download and tool run is a job. A few run at the
// same time and the rest wait their turn. Downloads can be paused and
// resumed (yt-dlp and direct links both continue from the partial file),
// and any job can be cancelled.

const crypto = require('crypto');
const fs = require('fs-extra');
const path = require('path');
const { spawn } = require('child_process');
const { Readable } = require('stream');
const { pipeline } = require('stream/promises');

const library = require('./library');
const media = require('./media');
const { YTDLP, cookieArgs, YtDlpError, ensureYtDlp, formatSelector } = require('./ytdlp');

const MAX_ACTIVE = Math.max(1, parseInt(process.env.MAX_ACTIVE_DOWNLOADS || '2', 10) || 2);
const FINISHED_TTL_MS = 24 * 60 * 60 * 1000;

const jobs = new Map(); // id -> job (insertion order = list order)
const controls = new Map(); // id -> { stop(): void } while running

class StoppedError extends Error {}

function publicJob(job) {
  const { params, ...rest } = job;
  return rest;
}

function createJob(kind, fields) {
  const id = crypto.randomUUID();
  const job = {
    id,
    kind, // video | audio | file | tool
    tool: null, // trim | compress | separate | removeBg | sticker
    url: null,
    title: null,
    thumbnail: null,
    folder: null,
    status: 'queued', // queued | downloading | processing | paused | done | error | cancelled
    progress: 0,
    downloadedBytes: 0,
    totalBytes: 0,
    speed: 0,
    eta: null,
    pausable: kind !== 'tool',
    note: null,
    type: null, // library type of the result
    file: null,
    path: null,
    size: null,
    error: null,
    createdAt: Date.now(),
    finishedAt: null,
    params: {},
    ...fields,
  };
  job.tag = id.slice(0, 8);
  jobs.set(id, job);
  schedule();
  return job;
}

function update(job, fields) {
  Object.assign(job, fields);
  if (['done', 'error', 'cancelled'].includes(job.status) && !job.finishedAt) {
    job.finishedAt = Date.now();
  }
}

const activeCount = () => [...jobs.values()].filter(j => controls.has(j.id)).length;

function schedule() {
  for (const job of jobs.values()) {
    if (activeCount() >= MAX_ACTIVE) return;
    if (job.status === 'queued' && !controls.has(job.id)) start(job);
  }
}

function start(job) {
  const runner = RUNNERS[job.kind === 'tool' ? job.tool : job.kind];
  let stopFn = () => {};
  const ctl = {
    onStop(fn) {
      stopFn = fn;
    },
    stopped: false,
  };
  controls.set(job.id, {
    stop() {
      ctl.stopped = true;
      stopFn();
    },
  });
  update(job, { status: job.kind === 'tool' ? 'processing' : 'downloading', error: null, speed: 0, eta: null });

  Promise.resolve()
    .then(() => runner(job, ctl))
    .then(async result => {
      if (ctl.stopped) throw new StoppedError();
      await finish(job, result);
    })
    .catch(error => {
      if (ctl.stopped || error instanceof StoppedError) {
        if (job.status === 'cancelled') cleanup(job);
        return;
      }
      console.error(`Job ${job.id} (${job.kind}/${job.tool || ''}) failed:`, error.details || error);
      cleanup(job);
      update(job, { status: 'error', error: error.message || 'فشلت العملية', speed: 0, eta: null });
    })
    .finally(() => {
      controls.delete(job.id);
      schedule();
    });
}

async function finish(job, { type, filePath }) {
  const name = path.basename(filePath);
  const duration = type === 'file' ? null : await media.probeDuration(filePath);
  library.setFileMeta(type, name, {
    folder: job.folder,
    source: job.url,
    duration: duration ? Math.round(duration) : null,
  });
  update(job, {
    status: 'done',
    progress: 1,
    speed: 0,
    eta: 0,
    type,
    file: name,
    title: library.displayName(name),
    path: library.publicPath(type, name),
    size: fs.statSync(filePath).size,
  });
}

// Partial files of a job that is cancelled or failed.
function cleanup(job) {
  for (const type of Object.keys(library.TYPES)) {
    const dir = library.TYPES[type].dir;
    for (const name of fs.readdirSync(dir)) {
      const mine = name.includes(`-${job.tag}.`) || name.startsWith(`temp_${job.tag}`);
      if (mine && library.isPartialFile(name)) fs.removeSync(path.join(dir, name));
    }
  }
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

function pause(id) {
  const job = jobs.get(id);
  if (!job) return null;
  if (!job.pausable || !['queued', 'downloading'].includes(job.status)) return job;
  update(job, { status: 'paused', speed: 0, eta: null });
  controls.get(id)?.stop();
  return job;
}

function resume(id) {
  const job = jobs.get(id);
  if (!job) return null;
  if (job.status === 'paused' || job.status === 'error') {
    update(job, { status: 'queued', error: null, finishedAt: null });
    schedule();
  }
  return job;
}

// Stops a running job, or takes a finished one off the list. Never deletes
// a finished download's file.
function remove(id) {
  const job = jobs.get(id);
  if (!job) return false;
  if (!['done', 'error', 'cancelled'].includes(job.status)) {
    update(job, { status: 'cancelled', speed: 0, eta: null });
    const running = controls.get(id);
    if (running) running.stop();
    else cleanup(job);
  }
  jobs.delete(id);
  return true;
}

function pauseAll() {
  for (const job of jobs.values()) pause(job.id);
}
function resumeAll() {
  for (const job of jobs.values()) if (job.status === 'paused') resume(job.id);
}
function clearFinished() {
  for (const job of [...jobs.values()]) {
    if (['done', 'error', 'cancelled'].includes(job.status)) jobs.delete(job.id);
  }
}

function list() {
  return [...jobs.values()].map(publicJob);
}
function get(id) {
  const job = jobs.get(id);
  return job ? publicJob(job) : null;
}

setInterval(() => {
  const now = Date.now();
  for (const [id, job] of jobs) {
    if (job.finishedAt && now - job.finishedAt > FINISHED_TTL_MS) jobs.delete(id);
  }
}, 10 * 60 * 1000).unref();

// ---------------------------------------------------------------------------
// yt-dlp downloads
// ---------------------------------------------------------------------------

const PROGRESS = '[prog]';
const PROGRESS_TEMPLATE =
  `download:${PROGRESS} %(progress.downloaded_bytes)s|%(progress.total_bytes)s|` +
  '%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s';

const num = v => {
  const n = parseFloat(v);
  return Number.isFinite(n) ? n : 0;
};

// Runs yt-dlp for a job and reports progress, speed and time left.
// streamCount: how many files yt-dlp downloads in a row (2 for video+audio).
function runYtDlp(job, ctl, args, streamCount) {
  return new Promise((resolve, reject) => {
    const child = spawn(YTDLP, [
      '--newline',
      '--no-warnings',
      '--no-playlist',
      '--windows-filenames',
      '--continue',
      '--progress-template',
      PROGRESS_TEMPLATE,
      ...cookieArgs(),
      ...args,
    ]);
    ctl.onStop(() => child.kill('SIGTERM'));

    let streamIndex = -1;
    let doneBytes = 0; // bytes of streams already finished
    let lastStreamBytes = 0;
    let stderr = '';
    let buffer = '';

    const handleLine = line => {
      const dest = line.match(/^\[download\] Destination: (.+)$/) || line.match(/^\[download\] (.+) has already been downloaded/);
      if (dest) {
        streamIndex = Math.min(streamIndex + 1, streamCount - 1);
        doneBytes += lastStreamBytes;
        lastStreamBytes = 0;
        if (!job.title) {
          const base = path.basename(dest[1]).replace(/(\.f[\w-]+)?\.[a-z0-9]+$/i, '');
          update(job, { title: library.displayName(`${base}.x`) });
        }
        return;
      }
      if (line.startsWith(PROGRESS)) {
        const [down, total, estimate, speed, eta] = line.slice(PROGRESS.length).trim().split('|');
        const streamTotal = num(total) || num(estimate);
        const streamDown = num(down);
        lastStreamBytes = streamTotal || streamDown;
        const index = Math.max(streamIndex, 0);
        const fraction = streamTotal ? Math.min(1, streamDown / streamTotal) : 0;
        update(job, {
          status: 'downloading',
          progress: Math.max(job.progress, Math.min(1, (index + fraction) / streamCount)),
          downloadedBytes: doneBytes + streamDown,
          totalBytes: Math.max(job.totalBytes, doneBytes + streamTotal),
          speed: num(speed),
          eta: eta === 'NA' ? null : Math.round(num(eta)),
        });
        return;
      }
      if (/^\[(ExtractAudio|Merger|VideoConvertor|VideoRemuxer|FixupM3u8|FixupM4a|ffmpeg)\]/.test(line)) {
        update(job, { status: 'processing', progress: 1, speed: 0, eta: null });
      }
    };

    child.stdout.on('data', chunk => {
      buffer += chunk.toString();
      const lines = buffer.split(/\r?\n|\r/);
      buffer = lines.pop();
      lines.forEach(handleLine);
    });
    child.stderr.on('data', chunk => {
      stderr = (stderr + chunk.toString()).slice(-20000);
    });
    child.on('error', reject);
    child.on('close', code => {
      if (buffer) handleLine(buffer);
      if (ctl.stopped) reject(new StoppedError());
      else if (code === 0) resolve();
      else reject(new YtDlpError(stderr || `yt-dlp exited with code ${code}`));
    });
  });
}

function findOutputFile(dir, tag) {
  const marker = `-${tag}.`;
  const matches = fs
    .readdirSync(dir)
    .filter(name => name.includes(marker) && !library.isPartialFile(name))
    .map(name => ({ name, size: fs.statSync(path.join(dir, name)).size }))
    .sort((a, b) => b.size - a.size);
  return matches[0] ? path.join(dir, matches[0].name) : null;
}

const outputTemplate = (dir, tag) => path.join(dir, `%(title).80B-${tag}.%(ext)s`);

async function runVideo(job, ctl) {
  const selector = formatSelector(job.params.quality);
  if (!selector) throw new Error('الجودة المختارة غير صحيحة');
  await ensureYtDlp();
  const dir = library.TYPES.video.dir;
  await runYtDlp(
    job,
    ctl,
    [
      '-f', selector,
      // Prefer MP4/M4A so the file plays on every phone.
      '-S', 'res,ext:mp4:m4a',
      '--merge-output-format', 'mp4/mkv',
      '-o', outputTemplate(dir, job.tag),
      '--', job.url,
    ],
    selector.includes('+') ? 2 : 1
  );
  const filePath = findOutputFile(dir, job.tag);
  if (!filePath) throw new Error('فشل في تحميل الفيديو');
  return { type: 'video', filePath };
}

const AUDIO_FORMATS = ['mp3', 'm4a'];

async function runAudio(job, ctl) {
  const format = AUDIO_FORMATS.includes(job.params.format) ? job.params.format : 'mp3';
  await ensureYtDlp();
  const dir = library.TYPES.audio.dir;
  await runYtDlp(
    job,
    ctl,
    ['-f', 'ba/b', '-x', '--audio-format', format, '--audio-quality', '0', '-o', outputTemplate(dir, job.tag), '--', job.url],
    1
  );
  const filePath = findOutputFile(dir, job.tag);
  if (!filePath) throw new Error('فشل في تحميل الصوت');
  return { type: 'audio', filePath };
}

// ---------------------------------------------------------------------------
// Direct links (images, PDFs, documents, or any file)
// ---------------------------------------------------------------------------

const DOCUMENT_TYPES =
  /^(image\/|application\/(pdf|zip|x-zip|x-rar|x-7z|epub|msword|vnd\.|octet-stream|rtf|json|x-mobipocket)|text\/(plain|csv))/i;

const EXT_BY_TYPE = {
  'image/jpeg': '.jpg',
  'image/png': '.png',
  'image/gif': '.gif',
  'image/webp': '.webp',
  'application/pdf': '.pdf',
  'application/zip': '.zip',
  'application/epub+zip': '.epub',
  'text/plain': '.txt',
  'text/csv': '.csv',
};

function nameFromResponse(url, headers) {
  const cd = headers.get('content-disposition') || '';
  let name = null;
  const star = cd.match(/filename\*=(?:UTF-8'')?([^;]+)/i);
  const plain = cd.match(/filename="?([^";]+)"?/i);
  try {
    if (star) name = decodeURIComponent(star[1].trim());
    else if (plain) name = plain[1].trim();
    else name = decodeURIComponent(path.basename(new URL(url).pathname));
  } catch {
    name = null;
  }
  const mime = (headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
  let ext = path.extname(name || '').toLowerCase();
  if (!ext || ext.length > 6) ext = EXT_BY_TYPE[mime] || '';
  const base = library.cleanBaseName((name || 'ملف').replace(/\.[^.]+$/, '')) || 'ملف';
  return { base, ext, mime };
}

// Looks at a link without downloading it: is it a file rather than a page?
async function probeDirectLink(url) {
  let res;
  try {
    res = await fetch(url, { method: 'HEAD', redirect: 'follow', signal: AbortSignal.timeout(10000) });
    if (res.status === 405 || res.status === 403) {
      res = await fetch(url, { headers: { Range: 'bytes=0-0' }, redirect: 'follow', signal: AbortSignal.timeout(10000) });
      res.body?.cancel();
    }
  } catch {
    return null;
  }
  if (!res.ok && res.status !== 206) return null;
  const mime = (res.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
  if (!DOCUMENT_TYPES.test(mime)) return null;
  const { base, ext } = nameFromResponse(res.url || url, res.headers);
  const range = res.headers.get('content-range');
  const size = range ? parseInt(range.split('/')[1], 10) : parseInt(res.headers.get('content-length') || '0', 10);
  return { title: base, ext: ext.replace('.', ''), mime, size: Number.isFinite(size) ? size : 0, isImage: mime.startsWith('image/') };
}

async function runDirect(job, ctl) {
  const dir = library.TYPES.file.dir;
  const controller = new AbortController();
  ctl.onStop(() => controller.abort());

  // Resume: a partial file from an earlier run of this job.
  const existing = fs.readdirSync(dir).find(n => n.includes(`-${job.tag}.`) && n.endsWith('.part'));
  let partPath = existing ? path.join(dir, existing) : null;
  let offset = partPath ? fs.statSync(partPath).size : 0;

  let res;
  try {
    res = await fetch(job.url, {
      redirect: 'follow',
      signal: controller.signal,
      headers: offset ? { Range: `bytes=${offset}-` } : {},
    });
  } catch (error) {
    if (ctl.stopped) throw new StoppedError();
    throw new Error('تعذر الاتصال بالموقع. تأكد من الإنترنت على جهاز الخادم ثم حاول مرة أخرى.');
  }
  if (!res.ok) throw new Error(`فشل تحميل الملف (HTTP ${res.status})`);

  if (offset && res.status !== 206) {
    // The site does not support resuming: start over.
    offset = 0;
  }
  const { base, ext } = nameFromResponse(res.url || job.url, res.headers);
  if (!partPath) {
    partPath = path.join(dir, `${base.slice(0, 80)}-${job.tag}${ext}.part`);
  }
  if (!job.title) update(job, { title: base });

  const length = parseInt(res.headers.get('content-length') || '0', 10) || 0;
  const total = length ? offset + length : 0;
  let received = offset;
  let lastTime = Date.now();
  let lastBytes = received;

  const counter = new (require('stream').Transform)({
    transform(chunk, _enc, cb) {
      received += chunk.length;
      const now = Date.now();
      if (now - lastTime > 500) {
        const speed = ((received - lastBytes) * 1000) / (now - lastTime);
        lastTime = now;
        lastBytes = received;
        update(job, {
          downloadedBytes: received,
          totalBytes: total,
          progress: total ? received / total : 0,
          speed,
          eta: total && speed ? Math.round((total - received) / speed) : null,
        });
      }
      cb(null, chunk);
    },
  });

  try {
    await pipeline(Readable.fromWeb(res.body), counter, fs.createWriteStream(partPath, { flags: offset ? 'a' : 'w' }));
  } catch (error) {
    if (ctl.stopped) throw new StoppedError();
    throw new Error('انقطع تحميل الملف. اضغط استئناف للمتابعة.');
  }
  const finalName = library.uniqueName(dir, path.basename(partPath).replace(/\.part$/, ''));
  const filePath = path.join(dir, finalName);
  fs.moveSync(partPath, filePath);
  return { type: 'file', filePath };
}

// Tool runners are added by tools.js.
const RUNNERS = { video: runVideo, audio: runAudio, file: runDirect };

function registerRunner(name, fn) {
  RUNNERS[name] = fn;
}

module.exports = {
  MAX_ACTIVE,
  createJob,
  update,
  pause,
  resume,
  remove,
  pauseAll,
  resumeAll,
  clearFinished,
  list,
  get,
  probeDirectLink,
  registerRunner,
  StoppedError,
  AUDIO_FORMATS,
  _jobs: jobs,
};
