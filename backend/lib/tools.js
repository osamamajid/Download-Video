// Tools that make a new file from one in the library: cut a ringtone, make a
// video smaller, take the music or the voice out, remove a picture's
// background, make a WhatsApp sticker. Each runs as a job in the download
// list, so the app shows its progress the same way.

const fs = require('fs-extra');
const path = require('path');
const { execFile } = require('child_process');
const { promisify } = require('util');

const library = require('./library');
const media = require('./media');
const jobs = require('./jobs');

const execFileAsync = promisify(execFile);
const REMBG = process.env.REMBG_PATH || 'rembg';
const DEMUCS = process.env.DEMUCS_PATH || 'demucs';

async function available(cmd, args = ['--help']) {
  try {
    await execFileAsync(cmd, args, { timeout: 20000 });
    return true;
  } catch (error) {
    // A non-zero exit still means the program exists.
    return error.code !== 'ENOENT';
  }
}

const capabilityCache = {};
async function capabilities() {
  if (!capabilityCache.checked || Date.now() - capabilityCache.checked > 60000) {
    capabilityCache.rembg = await available(REMBG, ['--version']);
    capabilityCache.demucs = await available(DEMUCS, ['--help']);
    capabilityCache.ffmpeg = await media.hasFfmpeg();
    capabilityCache.checked = Date.now();
  }
  return { ffmpeg: capabilityCache.ffmpeg, removeBg: capabilityCache.rembg, aiSeparation: capabilityCache.demucs };
}

class ToolError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function tempPath(job, type, ext) {
  return path.join(library.TYPES[type].dir, `temp_${job.tag}${ext}`);
}

// Moves a finished temp file to its final, unused name.
function publish(job, tmp, type, wantedName) {
  const dir = library.TYPES[type].dir;
  const name = library.uniqueName(dir, wantedName);
  const filePath = path.join(dir, name);
  fs.moveSync(tmp, filePath);
  return { type, filePath };
}

async function runStoppable(job, ctl, args, duration) {
  const { promise, child } = media.runFfmpeg(args, duration, p => jobs.update(job, { progress: p }));
  ctl.onStop(() => child.kill('SIGTERM'));
  try {
    await promise;
  } catch (error) {
    if (ctl.stopped) throw new jobs.StoppedError();
    throw error;
  }
}

function findIn(dir, fileName) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      const hit = findIn(full, fileName);
      if (hit) return hit;
    } else if (entry.name === fileName) {
      return full;
    }
  }
  return null;
}

const secs = v => {
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 ? n : null;
};

// ---------------------------------------------------------------------------
// Trim (ringtone, notification, alarm, or any part of a sound or video)
// ---------------------------------------------------------------------------

jobs.registerRunner('trim', async (job, ctl) => {
  const { type, name, start, end, fadeIn, fadeOut, label } = job.params;
  const input = library.requireFile(type, name);
  const length = end - start;
  const filters = [];
  if (fadeIn) filters.push(`afade=t=in:st=0:d=${Math.min(1.5, length / 4)}`);
  if (fadeOut) filters.push(`afade=t=out:st=${Math.max(0, length - Math.min(2, length / 4))}:d=${Math.min(2, length / 4)}`);
  const tmp = tempPath(job, 'audio', '.mp3');
  await runStoppable(
    job,
    ctl,
    ['-ss', String(start), '-to', String(end), '-i', input, '-vn', ...(filters.length ? ['-af', filters.join(',')] : []), '-c:a', 'libmp3lame', '-q:a', '2', tmp],
    length
  );
  return publish(job, tmp, 'audio', `${library.displayName(name)} - ${label || 'مقطع'}.mp3`);
});

const TRIM_LABELS = { ringtone: 'نغمة رنين', notification: 'نغمة إشعار', alarm: 'منبه', clip: 'مقطع' };

async function startTrim({ type, name, start, end, fadeIn, fadeOut, purpose }) {
  library.requireFile(type, name);
  if (type !== 'audio' && type !== 'video') throw new ToolError(400, 'القص يعمل على الصوت والفيديو فقط');
  const s = secs(start);
  const e = secs(end);
  if (s === null || e === null || e - s < 1) throw new ToolError(400, 'اختر جزءًا لا يقل عن ثانية واحدة');
  if (e - s > 60 * 60) throw new ToolError(400, 'الجزء المختار أطول من ساعة');
  const label = TRIM_LABELS[purpose] || TRIM_LABELS.clip;
  return jobs.createJob('tool', {
    tool: 'trim',
    title: `${label}: ${library.displayName(name)}`,
    folder: library.fileMeta(type, name).folder || null,
    params: { type, name, start: s, end: e, fadeIn: Boolean(fadeIn), fadeOut: Boolean(fadeOut), label },
  });
}

// ---------------------------------------------------------------------------
// Compress a video
// ---------------------------------------------------------------------------

const COMPRESS_LEVELS = {
  small: { crf: 32, height: 480, audio: '64k', label: 'صغير' },
  medium: { crf: 28, height: 720, audio: '96k', label: 'متوسط' },
  high: { crf: 24, height: 1080, audio: '128k', label: 'جودة عالية' },
};

jobs.registerRunner('compress', async (job, ctl) => {
  const { name, level } = job.params;
  const input = library.requireFile('video', name);
  const cfg = COMPRESS_LEVELS[level];
  const duration = await media.probeDuration(input);
  const tmp = tempPath(job, 'video', '.mp4');
  await runStoppable(
    job,
    ctl,
    [
      '-i', input,
      '-vf', `scale=-2:'min(${cfg.height},ih)'`,
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', String(cfg.crf),
      '-c:a', 'aac', '-b:a', cfg.audio,
      '-movflags', '+faststart',
      tmp,
    ],
    duration
  );
  const before = fs.statSync(input).size;
  const after = fs.statSync(tmp).size;
  const saved = before > 0 ? Math.round((1 - after / before) * 100) : 0;
  jobs.update(job, {
    note: saved > 0 ? `أصبح الحجم أصغر بنسبة ${saved}%` : 'الملف كان مضغوطًا من قبل، ولم يصغر حجمه',
  });
  return publish(job, tmp, 'video', `${library.displayName(name)} - مضغوط.mp4`);
});

async function startCompress({ name, level }) {
  library.requireFile('video', name);
  if (!COMPRESS_LEVELS[level]) throw new ToolError(400, 'اختر مستوى الضغط');
  return jobs.createJob('tool', {
    tool: 'compress',
    title: `ضغط: ${library.displayName(name)}`,
    folder: library.fileMeta('video', name).folder || null,
    params: { name, level },
  });
}

// ---------------------------------------------------------------------------
// Remove the music, or remove the voice
// ---------------------------------------------------------------------------

// With Demucs installed on the server (pip install demucs) the AI model
// separates voice and music well. Without it, ffmpeg can only cancel what is
// in the middle of a stereo mix (usually the singer), which is rough, and
// cannot isolate the voice.
jobs.registerRunner('separate', async (job, ctl) => {
  const { type, name, remove, useAi } = job.params;
  const input = library.requireFile(type, name);
  const duration = await media.probeDuration(input);
  const suffix = remove === 'music' ? 'بدون موسيقى' : 'بدون صوت بشري';
  let audioSource = input;
  let workDir = null;

  try {
    if (useAi) {
      workDir = path.join(library.DOWNLOADS_DIR, `.work-${job.tag}`);
      fs.ensureDirSync(workDir);
      const child = require('child_process').spawn(DEMUCS, ['--two-stems=vocals', '-o', workDir, '--filename', '{stem}.{ext}', input]);
      ctl.onStop(() => child.kill('SIGTERM'));
      let stderr = '';
      await new Promise((resolve, reject) => {
        child.stderr.on('data', c => {
          stderr = (stderr + c.toString()).slice(-4000);
          const m = c.toString().match(/(\d{1,3})%\|/);
          if (m) jobs.update(job, { progress: Math.min(0.9, Number(m[1]) / 100) });
        });
        child.on('error', reject);
        child.on('close', code => (code === 0 ? resolve() : reject(Object.assign(new Error('فشل فصل الصوت'), { details: stderr }))));
      });
      if (ctl.stopped) throw new jobs.StoppedError();
      const stem = remove === 'music' ? 'vocals.wav' : 'no_vocals.wav';
      const found = findIn(workDir, stem);
      if (!found) throw new Error('فشل فصل الصوت');
      audioSource = found;
    }

    const filters = useAi ? 'anull' : 'pan=stereo|c0=c0-c1|c1=c1-c0';
    if (type === 'video') {
      const tmp = tempPath(job, 'video', '.mp4');
      const args = useAi
        ? ['-i', input, '-i', audioSource, '-map', '0:v:0', '-map', '1:a:0', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '160k', '-shortest', tmp]
        : ['-i', input, '-map', '0:v:0', '-map', '0:a:0', '-c:v', 'copy', '-af', filters, '-c:a', 'aac', '-b:a', '160k', tmp];
      await runStoppable(job, ctl, args, duration);
      return publish(job, tmp, 'video', `${library.displayName(name)} - ${suffix}.mp4`);
    }
    const tmp = tempPath(job, 'audio', '.mp3');
    await runStoppable(job, ctl, ['-i', audioSource, '-vn', '-af', filters, '-c:a', 'libmp3lame', '-q:a', '2', tmp], duration);
    return publish(job, tmp, 'audio', `${library.displayName(name)} - ${suffix}.mp3`);
  } finally {
    if (workDir) fs.removeSync(workDir);
  }
});

async function startSeparate({ type, name, remove }) {
  const input = library.requireFile(type, name);
  if (type !== 'audio' && type !== 'video') throw new ToolError(400, 'هذه الأداة تعمل على الصوت والفيديو فقط');
  if (remove !== 'music' && remove !== 'vocals') throw new ToolError(400, 'اختر ما تريد إزالته');
  const caps = await capabilities();
  if (!caps.aiSeparation) {
    if (remove === 'music') {
      throw new ToolError(
        501,
        'إزالة الموسيقى مع إبقاء الصوت البشري تحتاج برنامج Demucs على الخادم. ثبّته بالأمر: pip install demucs ثم أعد تشغيل الخادم.'
      );
    }
    const audio = (await media.probeStreams(input)).find(s => s.codec_type === 'audio');
    if (!audio) throw new ToolError(400, 'هذا الملف لا يحتوي على صوت');
    if ((audio.channels || 1) < 2) {
      throw new ToolError(400, 'الصوت أحادي القناة، ولا يمكن إزالة الصوت البشري منه بدون برنامج Demucs على الخادم.');
    }
  }
  return jobs.createJob('tool', {
    tool: 'separate',
    title: `${remove === 'music' ? 'إزالة الموسيقى' : 'إزالة الصوت البشري'}: ${library.displayName(name)}`,
    note: caps.aiSeparation ? null : 'نتيجة تقريبية: تُزال الأصوات التي في منتصف التسجيل غالبًا. للحصول على نتيجة أدق ثبّت Demucs على الخادم.',
    folder: library.fileMeta(type, name).folder || null,
    params: { type, name, remove, useAi: caps.aiSeparation },
  });
}

// ---------------------------------------------------------------------------
// Pictures: remove the background, make a sticker
// ---------------------------------------------------------------------------

function requireImage(name) {
  const input = library.requireFile('file', name);
  if (!/\.(jpe?g|png|webp|bmp|gif)$/i.test(name)) throw new ToolError(400, 'هذه الأداة تعمل على الصور فقط');
  return input;
}

async function removeBackground(job, ctl, input, output) {
  const child = require('child_process').spawn(REMBG, ['i', input, output]);
  ctl.onStop(() => child.kill('SIGTERM'));
  let stderr = '';
  await new Promise((resolve, reject) => {
    child.stderr.on('data', c => {
      stderr = (stderr + c.toString()).slice(-4000);
    });
    child.on('error', reject);
    child.on('close', code => (code === 0 ? resolve() : reject(Object.assign(new Error('فشلت إزالة الخلفية'), { details: stderr }))));
  });
  if (ctl.stopped) throw new jobs.StoppedError();
}

jobs.registerRunner('removeBg', async (job, ctl) => {
  const input = requireImage(job.params.name);
  const tmp = tempPath(job, 'file', '.png');
  jobs.update(job, { progress: 0.1 });
  await removeBackground(job, ctl, input, tmp);
  return publish(job, tmp, 'file', `${library.displayName(job.params.name)} - بدون خلفية.png`);
});

jobs.registerRunner('sticker', async (job, ctl) => {
  const input = requireImage(job.params.name);
  let source = input;
  const cut = tempPath(job, 'file', '.cut.png');
  try {
    if (job.params.removeBg) {
      jobs.update(job, { progress: 0.1 });
      await removeBackground(job, ctl, input, cut);
      source = cut;
    }
    jobs.update(job, { progress: 0.7 });
    const tmp = tempPath(job, 'file', '.webp');
    // WhatsApp stickers: 512x512 WebP, transparent edges, under 100 KB.
    for (const quality of [80, 60, 40]) {
      await runStoppable(
        job,
        ctl,
        [
          '-i', source,
          '-vf', 'scale=512:512:force_original_aspect_ratio=decrease,format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=0x00000000',
          '-frames:v', '1', '-c:v', 'libwebp', '-lossless', '0', '-q:v', String(quality),
          tmp,
        ],
        null
      );
      if (fs.statSync(tmp).size <= 100 * 1024) break;
    }
    return publish(job, tmp, 'file', `${library.displayName(job.params.name)} - ملصق.webp`);
  } finally {
    fs.removeSync(cut);
  }
});

async function startRemoveBg({ name }) {
  requireImage(name);
  if (!(await capabilities()).removeBg) {
    throw new ToolError(501, 'إزالة الخلفية تحتاج برنامج rembg على الخادم. ثبّته بالأمر: pip install "rembg[cli]" ثم أعد تشغيل الخادم.');
  }
  return jobs.createJob('tool', {
    tool: 'removeBg',
    title: `إزالة الخلفية: ${library.displayName(name)}`,
    folder: library.fileMeta('file', name).folder || null,
    params: { name },
  });
}

async function startSticker({ name, removeBg }) {
  requireImage(name);
  const caps = await capabilities();
  if (removeBg && !caps.removeBg) {
    throw new ToolError(501, 'الملصق بدون خلفية يحتاج برنامج rembg على الخادم. ثبّته بالأمر: pip install "rembg[cli]" أو اصنع الملصق مع الخلفية.');
  }
  return jobs.createJob('tool', {
    tool: 'sticker',
    title: `ملصق: ${library.displayName(name)}`,
    folder: library.fileMeta('file', name).folder || null,
    params: { name, removeBg: Boolean(removeBg) },
  });
}

module.exports = {
  ToolError,
  capabilities,
  startTrim,
  startCompress,
  startSeparate,
  startRemoveBg,
  startSticker,
  COMPRESS_LEVELS,
};
