const express = require('express');
const cors = require('cors');
const fs = require('fs-extra');
const path = require('path');
const crypto = require('crypto');
const { execFile, spawn } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);

const app = express();
const PORT = process.env.PORT || 3000;

// yt-dlp does all the downloading, so the app works with every site yt-dlp
// supports (YouTube, Facebook, Instagram, TikTok, X, Snapchat, Vimeo, Reddit,
// SoundCloud and well over a thousand more). Path or name of the binary:
const YTDLP = process.env.YTDLP_PATH || 'yt-dlp';

// Some sites (Instagram, Facebook, private or age-restricted videos) only work
// for a signed-in user. Point one of these at your browser's cookies:
//   YTDLP_COOKIES=/path/to/cookies.txt
//   YTDLP_COOKIES_FROM_BROWSER=chrome   (or firefox, edge, safari, ...)
function cookieArgs() {
  if (process.env.YTDLP_COOKIES) {
    return ['--cookies', process.env.YTDLP_COOKIES];
  }
  if (process.env.YTDLP_COOKIES_FROM_BROWSER) {
    return ['--cookies-from-browser', process.env.YTDLP_COOKIES_FROM_BROWSER];
  }
  return [];
}

// Middleware
app.use(cors());
app.use(express.json());
app.use(express.static('public'));

// Create directories
const DOWNLOADS_DIR = path.join(__dirname, 'downloads');
const VIDEOS_DIR = path.join(DOWNLOADS_DIR, 'videos');
const AUDIOS_DIR = path.join(DOWNLOADS_DIR, 'audios');

[DOWNLOADS_DIR, VIDEOS_DIR, AUDIOS_DIR].forEach(dir => {
  fs.ensureDirSync(dir);
});

// Serve downloaded files
app.use('/downloads', express.static(DOWNLOADS_DIR));

// ---------------------------------------------------------------------------
// Links
// ---------------------------------------------------------------------------

// Apps share text like "Watch this! https://vm.tiktok.com/abc/", so take the
// first link out of whatever was pasted. Only http(s) links are accepted.
function extractUrl(text) {
  if (typeof text !== 'string') return null;
  const match = text.match(/https?:\/\/[^\s<>"']+/i) || text.match(/(?:^|\s)(www\.[^\s<>"']+)/i);
  if (!match) return null;
  let candidate = (match[1] || match[0]).trim();
  if (!/^https?:\/\//i.test(candidate)) candidate = `https://${candidate}`;
  candidate = candidate.replace(/[),.!?،]+$/, '');
  try {
    const parsed = new URL(candidate);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
    return parsed.toString();
  } catch {
    return null;
  }
}

// A readable name for the site, for display only. yt-dlp decides what it can
// download, not this list.
function detectPlatform(url, extractor) {
  const host = (() => {
    try {
      return new URL(url).hostname.replace(/^www\./, '').toLowerCase();
    } catch {
      return '';
    }
  })();
  const known = [
    [/(^|\.)(youtube\.com|youtu\.be)$/, 'youtube'],
    [/(^|\.)(facebook\.com|fb\.com|fb\.watch)$/, 'facebook'],
    [/(^|\.)instagram\.com$/, 'instagram'],
    [/(^|\.)tiktok\.com$/, 'tiktok'],
    [/(^|\.)(twitter\.com|x\.com)$/, 'twitter'],
    [/(^|\.)snapchat\.com$/, 'snapchat'],
    [/(^|\.)threads\.(net|com)$/, 'threads'],
    [/(^|\.)linkedin\.com$/, 'linkedin'],
    [/(^|\.)vimeo\.com$/, 'vimeo'],
    [/(^|\.)(reddit\.com|redd\.it)$/, 'reddit'],
    [/(^|\.)(pinterest\.[a-z.]+|pin\.it)$/, 'pinterest'],
    [/(^|\.)twitch\.tv$/, 'twitch'],
    [/(^|\.)dailymotion\.com$/, 'dailymotion'],
    [/(^|\.)soundcloud\.com$/, 'soundcloud'],
  ];
  for (const [pattern, name] of known) {
    if (pattern.test(host)) return name;
  }
  if (extractor && extractor.toLowerCase() !== 'generic') {
    return extractor.toLowerCase();
  }
  return 'other';
}

// Turns yt-dlp's English error output into a message the app can show.
function friendlyError(stderr) {
  const text = String(stderr || '');
  const lastLine = text.trim().split('\n').filter(Boolean).pop() || '';
  const rules = [
    [/Unsupported URL/i, 'هذا الرابط غير مدعوم. انسخ رابط الفيديو نفسه وليس رابط الصفحة الرئيسية أو الحساب.'],
    [/Sign in to confirm you.?re not a bot/i, 'يوتيوب طلب التحقق. شغّل الخادم مع ملف كوكيز (YTDLP_COOKIES) أو حدّث yt-dlp بالأمر: yt-dlp -U'],
    [/private|login required|log in|sign in|cookies|authentication|age.?restricted|inappropriate for some users|confirm your age/i, 'هذا الفيديو خاص أو يحتاج تسجيل دخول. يمكن تحميله فقط إذا شغّلت الخادم مع كوكيز حسابك (YTDLP_COOKIES).'],
    [/Video unavailable|has been removed|not available|HTTP Error 404|does not exist|deleted/i, 'الفيديو غير متاح أو تم حذفه.'],
    [/No video formats found|no video in this|There is no video|No media found/i, 'لا يوجد فيديو في هذا الرابط.'],
    [/HTTP Error 429|Too Many Requests|rate.?limit/i, 'الموقع رفض الطلبات مؤقتًا لكثرتها. حاول بعد قليل.'],
    [/geo.?restrict|not available in your country/i, 'هذا الفيديو غير متاح في بلدك.'],
    [/ffmpeg|ffprobe/i, 'برنامج ffmpeg غير مثبت على الخادم، وهو مطلوب لدمج الصوت مع الفيديو ولتحويل الصوت إلى MP3.'],
    [/Unable to download webpage|getaddrinfo|timed out|Connection|Network is unreachable|Name or service not known/i, 'تعذر الاتصال بالموقع. تأكد من الإنترنت على جهاز الخادم ثم حاول مرة أخرى.'],
  ];
  for (const [pattern, message] of rules) {
    if (pattern.test(text)) return message;
  }
  return lastLine ? `فشل التحميل: ${lastLine.replace(/^ERROR:\s*/, '')}` : 'فشل التحميل';
}

class YtDlpError extends Error {
  constructor(stderr) {
    super(friendlyError(stderr));
    this.details = String(stderr || '').trim();
  }
}

let ytDlpVersion = null;
async function ensureYtDlp() {
  if (ytDlpVersion) return ytDlpVersion;
  try {
    const { stdout } = await execFileAsync(YTDLP, ['--version']);
    ytDlpVersion = stdout.trim();
    return ytDlpVersion;
  } catch {
    throw new Error('yt-dlp غير مثبت على الخادم. ثبّته من https://github.com/yt-dlp/yt-dlp ثم أعد تشغيل الخادم.');
  }
}

async function hasFfmpeg() {
  try {
    await execFileAsync('ffmpeg', ['-version']);
    return true;
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// Video info
// ---------------------------------------------------------------------------

// Quality choices the app shows. Each one is a "q" code the download endpoint
// turns into a yt-dlp format, so picking 720p always gives video with sound,
// even on sites (like YouTube) that keep video and audio in separate files.
function buildQualityOptions(info) {
  const formats = (info.formats || []).filter(f => f.ext !== 'mhtml' && f.format_note !== 'storyboard');
  const isVideo = f => f.vcodec && f.vcodec !== 'none';
  const isAudioOnly = f => (!f.vcodec || f.vcodec === 'none') && f.acodec && f.acodec !== 'none';
  const size = f => f.filesize || f.filesize_approx || 0;

  const bestAudio = formats.filter(isAudioOnly).sort((a, b) => (b.abr || 0) - (a.abr || 0))[0];
  const hasVideo = formats.length === 0 ? Boolean(info.vcodec !== 'none') : formats.some(f => isVideo(f) || !f.vcodec);
  const audioOnlySource = formats.length > 0 && formats.every(f => f.vcodec === 'none');

  if (audioOnlySource || !hasVideo) {
    return { options: [], hasVideo: false };
  }

  const byHeight = new Map();
  for (const f of formats.filter(isVideo)) {
    if (!f.height) continue;
    const current = byHeight.get(f.height);
    if (!current || size(f) > size(current)) byHeight.set(f.height, f);
  }

  const options = [
    {
      itag: 'best',
      quality: 'أفضل جودة',
      container: 'mp4',
      hasVideo: true,
      hasAudio: true,
      filesize: 0,
    },
  ];

  [...byHeight.keys()]
    .sort((a, b) => b - a)
    .forEach(height => {
      const f = byHeight.get(height);
      const needsAudio = !f.acodec || f.acodec === 'none';
      options.push({
        itag: `h${height}`,
        quality: `${height}p`,
        container: 'mp4',
        hasVideo: true,
        hasAudio: true,
        filesize: size(f) + (needsAudio && bestAudio ? size(bestAudio) : 0),
      });
    });

  return { options, hasVideo: true };
}

async function getVideoInfo(url) {
  await ensureYtDlp();
  let stdout;
  try {
    ({ stdout } = await execFileAsync(
      YTDLP,
      ['--dump-single-json', '--no-warnings', '--no-playlist', '--playlist-items', '1', ...cookieArgs(), '--', url],
      { maxBuffer: 128 * 1024 * 1024, timeout: 2 * 60 * 1000 }
    ));
  } catch (error) {
    throw new YtDlpError(error.stderr || error.message);
  }

  let info = JSON.parse(stdout);
  // Posts with several videos (Instagram carousels, X threads) come back as a
  // playlist: use the first video.
  if (info._type === 'playlist') {
    const first = (info.entries || []).find(Boolean);
    if (!first) throw new Error('لا يوجد فيديو في هذا الرابط.');
    info = { ...first, title: first.title || info.title };
  }

  const { options, hasVideo } = buildQualityOptions(info);
  return {
    title: info.title || info.fulltitle || 'بدون عنوان',
    thumbnail: info.thumbnail || info.thumbnails?.[info.thumbnails.length - 1]?.url || null,
    duration: Math.round(info.duration || 0),
    uploader: info.uploader || info.channel || null,
    platform: detectPlatform(url, info.extractor_key),
    hasVideo,
    formats: options,
    url,
  };
}

app.post('/api/video/info', async (req, res) => {
  const url = extractUrl(req.body?.url);
  if (!url) {
    return res.status(400).json({ error: 'الصق رابطًا صحيحًا يبدأ بـ http أو https.' });
  }
  try {
    res.json(await getVideoInfo(url));
  } catch (error) {
    console.error('Error getting video info:', error.details || error);
    res.status(422).json({ error: error.message });
  }
});

// ---------------------------------------------------------------------------
// Download jobs
//
// Downloads run in the background. POST /api/video/download and
// POST /api/audio/download answer at once with a jobId, and the app polls
// GET /api/jobs/:id for status and progress until the job is done.
// ---------------------------------------------------------------------------

const jobs = new Map();
const JOB_TTL_MS = 60 * 60 * 1000; // forget finished jobs after an hour

function createJob(type) {
  const id = crypto.randomUUID();
  const job = {
    id,
    type, // video | audio
    status: 'starting', // starting | downloading | processing | done | error
    progress: 0, // 0..1
    file: null,
    path: null,
    size: null,
    error: null,
    createdAt: Date.now(),
    finishedAt: null,
  };
  jobs.set(id, job);
  return job;
}

function updateJob(job, fields) {
  Object.assign(job, fields);
  if (job.status === 'done' || job.status === 'error') {
    job.finishedAt = Date.now();
  }
}

setInterval(() => {
  const now = Date.now();
  for (const [id, job] of jobs) {
    if (job.finishedAt && now - job.finishedAt > JOB_TTL_MS) {
      jobs.delete(id);
    }
  }
}, 10 * 60 * 1000).unref();

// Files that are still being written, or intermediate pieces yt-dlp merges.
function isPartialFile(name) {
  return (
    name.endsWith('.part') ||
    name.endsWith('.ytdl') ||
    name.endsWith('.temp') ||
    name.includes('.part-Frag') ||
    name.startsWith('temp_') ||
    /\.f[0-9a-z_-]+\.[a-z0-9]+$/i.test(name)
  );
}

// Every file of a job ends in "-<tag>.<ext>", so it can be found again
// whatever title and extension yt-dlp gave it.
function findOutputFile(dir, tag) {
  const marker = `-${tag}.`;
  const matches = fs
    .readdirSync(dir)
    .filter(name => name.includes(marker) && !isPartialFile(name))
    .map(name => ({ name, size: fs.statSync(path.join(dir, name)).size }))
    .sort((a, b) => b.size - a.size);
  return matches[0] ? path.join(dir, matches[0].name) : null;
}

function removeJobLeftovers(dir, tag) {
  const marker = `-${tag}.`;
  for (const name of fs.readdirSync(dir)) {
    if (name.includes(marker) && isPartialFile(name)) {
      fs.removeSync(path.join(dir, name));
    }
  }
}

function finishJob(job, filePath, publicDir) {
  updateJob(job, {
    status: 'done',
    progress: 1,
    file: path.basename(filePath),
    path: `/downloads/${publicDir}/${encodeURIComponent(path.basename(filePath))}`,
    size: fs.statSync(filePath).size,
  });
}

// Output template: the title (cut to 80 bytes) plus the job tag.
function outputTemplate(dir, tag) {
  return path.join(dir, `%(title).80B-${tag}.%(ext)s`);
}

// Runs yt-dlp and reports progress from its output.
// streamCount: how many files yt-dlp downloads in a row (2 for "video+audio"),
// so the overall progress does not jump back to 0 for the second file.
function runYtDlp(args, job, streamCount = 1) {
  return new Promise((resolve, reject) => {
    const child = spawn(YTDLP, ['--newline', '--no-warnings', '--no-playlist', '--windows-filenames', ...cookieArgs(), ...args]);
    let streamIndex = -1;
    let stderr = '';
    let buffer = '';

    const handleLine = line => {
      if (line.startsWith('[download] Destination:')) {
        streamIndex = Math.min(streamIndex + 1, streamCount - 1);
        return;
      }
      const match = line.match(/^\[download\]\s+([\d.]+)%/);
      if (match) {
        const index = Math.max(streamIndex, 0);
        const percent = parseFloat(match[1]) / 100;
        const overall = Math.min(1, (index + percent) / streamCount);
        updateJob(job, {
          status: 'downloading',
          progress: Math.max(job.progress, overall),
        });
        return;
      }
      if (/^\[(ExtractAudio|Merger|VideoConvertor|VideoRemuxer|FixupM3u8|FixupM4a|ffmpeg)\]/.test(line)) {
        updateJob(job, { status: 'processing', progress: 1 });
      }
    };

    child.stdout.on('data', chunk => {
      buffer += chunk.toString();
      const lines = buffer.split(/\r?\n|\r/);
      buffer = lines.pop();
      lines.forEach(handleLine);
    });
    child.stderr.on('data', chunk => {
      stderr += chunk.toString();
    });
    child.on('error', reject);
    child.on('close', code => {
      if (buffer) handleLine(buffer);
      if (code === 0) {
        resolve();
      } else {
        reject(new YtDlpError(stderr || `yt-dlp exited with code ${code}`));
      }
    });
  });
}

// Turns the quality the app picked into a yt-dlp format selector.
//   best  -> best video + best audio, merged
//   h720  -> best video up to 720p + best audio, merged
//   other -> a raw yt-dlp format id, with audio added when it has none
function formatSelector(quality) {
  const q = quality == null ? 'best' : String(quality).trim();
  if (q === '' || q === 'best') {
    return 'bv*+ba/b';
  }
  const height = q.match(/^h(\d{2,4})$|^(\d{2,4})p$/i);
  if (height) {
    const h = height[1] || height[2];
    return `bv*[height<=${h}]+ba/b[height<=${h}]/bv*+ba/b`;
  }
  if (/^[\w.\-=]+$/.test(q)) {
    return `${q}+ba/${q}`;
  }
  return null;
}

async function runVideoJob(job, url, quality) {
  const selector = formatSelector(quality);
  if (!selector) throw new Error('الجودة المختارة غير صحيحة');
  await ensureYtDlp();
  const tag = job.id.slice(0, 8);
  updateJob(job, { status: 'downloading' });

  try {
    await runYtDlp(
      [
        '-f', selector,
        // Prefer MP4/M4A so the file plays on every phone.
        '-S', 'res,ext:mp4:m4a',
        '--merge-output-format', 'mp4/mkv',
        '-o', outputTemplate(VIDEOS_DIR, tag),
        '--', url,
      ],
      job,
      selector.includes('+') ? 2 : 1
    );
  } finally {
    removeJobLeftovers(VIDEOS_DIR, tag);
  }

  const outputPath = findOutputFile(VIDEOS_DIR, tag);
  if (!outputPath) {
    throw new Error('فشل في تحميل الفيديو');
  }
  finishJob(job, outputPath, 'videos');
}

const AUDIO_FORMATS = ['mp3', 'm4a'];

async function runAudioJob(job, url, audioFormat) {
  await ensureYtDlp();
  const tag = job.id.slice(0, 8);
  updateJob(job, { status: 'downloading' });

  try {
    await runYtDlp(
      [
        '-f', 'ba/b',
        '-x',
        '--audio-format', audioFormat,
        '--audio-quality', '0',
        '-o', outputTemplate(AUDIOS_DIR, tag),
        '--', url,
      ],
      job
    );
  } finally {
    removeJobLeftovers(AUDIOS_DIR, tag);
  }

  const outputPath = findOutputFile(AUDIOS_DIR, tag);
  if (!outputPath) {
    throw new Error('فشل في تحميل الصوت');
  }
  finishJob(job, outputPath, 'audios');
}

function startJob(type, runner) {
  const job = createJob(type);
  runner(job).catch(error => {
    console.error(`Error in ${type} download job:`, error.details || error);
    updateJob(job, { status: 'error', error: error.message });
  });
  return job;
}

// Start a video download
app.post('/api/video/download', (req, res) => {
  const url = extractUrl(req.body?.url);
  if (!url) {
    return res.status(400).json({ error: 'الصق رابطًا صحيحًا يبدأ بـ http أو https.' });
  }
  const { quality } = req.body;
  if (!formatSelector(quality)) {
    return res.status(400).json({ error: 'الجودة المختارة غير صحيحة' });
  }
  const job = startJob('video', job => runVideoJob(job, url, quality));
  res.status(202).json({ jobId: job.id, status: job.status });
});

// Start an audio-only download (MP3 by default, or M4A)
app.post('/api/audio/download', (req, res) => {
  const url = extractUrl(req.body?.url);
  if (!url) {
    return res.status(400).json({ error: 'الصق رابطًا صحيحًا يبدأ بـ http أو https.' });
  }
  const audioFormat = req.body.format || 'mp3';
  if (!AUDIO_FORMATS.includes(audioFormat)) {
    return res.status(400).json({ error: 'صيغة الصوت غير مدعومة' });
  }
  const job = startJob('audio', job => runAudioJob(job, url, audioFormat));
  res.status(202).json({ jobId: job.id, status: job.status });
});

// Download status and progress
app.get('/api/jobs/:id', (req, res) => {
  const job = jobs.get(req.params.id);
  if (!job) {
    return res.status(404).json({ error: 'Job not found' });
  }
  res.json(job);
});

// Is the server ready to download? (yt-dlp and ffmpeg installed)
app.get('/api/health', async (req, res) => {
  let version = null;
  try {
    version = await ensureYtDlp();
  } catch {
    // reported below
  }
  res.json({ ok: Boolean(version), ytDlp: version, ffmpeg: await hasFfmpeg() });
});

// ---------------------------------------------------------------------------
// Files
// ---------------------------------------------------------------------------

function listFiles(dir, type, publicDir) {
  return fs
    .readdirSync(dir)
    .filter(file => !isPartialFile(file) && !file.startsWith('.'))
    .map(file => {
      const stats = fs.statSync(path.join(dir, file));
      return {
        name: file,
        type,
        size: stats.size,
        date: stats.mtime,
        path: `/downloads/${publicDir}/${encodeURIComponent(file)}`,
      };
    })
    .sort((a, b) => b.date - a.date);
}

app.get('/api/files', (req, res) => {
  try {
    res.json({
      videos: listFiles(VIDEOS_DIR, 'video', 'videos'),
      audios: listFiles(AUDIOS_DIR, 'audio', 'audios'),
    });
  } catch (error) {
    console.error('Error getting files:', error);
    res.status(500).json({ error: error.message });
  }
});

// Delete file
app.delete('/api/files/:type/:filename', (req, res) => {
  try {
    const { type, filename } = req.params;
    if (type !== 'video' && type !== 'audio') {
      return res.status(400).json({ error: 'Invalid type' });
    }
    // Only a plain file name inside the downloads folder, never a path.
    if (!filename || filename !== path.basename(filename) || filename.startsWith('.')) {
      return res.status(400).json({ error: 'Invalid file name' });
    }
    const dir = type === 'video' ? VIDEOS_DIR : AUDIOS_DIR;
    const filePath = path.join(dir, filename);

    if (fs.existsSync(filePath)) {
      fs.removeSync(filePath);
      res.json({ success: true, message: 'File deleted' });
    } else {
      res.status(404).json({ error: 'File not found' });
    }
  } catch (error) {
    console.error('Error deleting file:', error);
    res.status(500).json({ error: error.message });
  }
});

if (require.main === module) {
  app.listen(PORT, async () => {
    console.log(`Server running on http://localhost:${PORT}`);
    try {
      console.log(`yt-dlp ${await ensureYtDlp()}: YouTube, Facebook, Instagram, TikTok, X and 1000+ other sites`);
    } catch (error) {
      console.warn(error.message);
    }
    if (!(await hasFfmpeg())) {
      console.warn('ffmpeg not found: high-quality video (separate video and audio) and MP3 need it.');
    }
  });
}

module.exports = { app, extractUrl, formatSelector, friendlyError, detectPlatform, buildQualityOptions };
