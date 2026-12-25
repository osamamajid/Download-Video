const express = require('express');
const cors = require('cors');
const fs = require('fs-extra');
const path = require('path');

const yt = require('./lib/ytdlp');
const library = require('./lib/library');
const media = require('./lib/media');
const jobs = require('./lib/jobs');
const tools = require('./lib/tools');

const { extractUrl, formatSelector, friendlyError, detectPlatform, buildQualityOptions, YtDlpError } = yt;

const app = express();
const PORT = process.env.PORT || 3000;

app.use(cors());
app.use(express.json());
// The app's web build (flutter build web), so a browser can use the server
// directly. WEB_APP_DIR points at another folder, e.g. ../build/web.
app.use(express.static(process.env.WEB_APP_DIR ? path.resolve(process.env.WEB_APP_DIR) : path.join(__dirname, 'public')));

// Serve downloaded files (the hidden library data and thumbnails are not served).
app.use('/downloads', (req, res, next) => (/\/\./.test(req.path) ? res.sendStatus(404) : next()));
app.use('/downloads', express.static(library.DOWNLOADS_DIR, { dotfiles: 'deny' }));

// Sends an error from the library or the tools with its HTTP status.
function sendError(res, error, fallback = 500) {
  const status = error.status || fallback;
  if (status >= 500) console.error(error.details || error);
  res.status(status).json({ error: error.message });
}

const badLink = res => res.status(400).json({ error: 'الصق رابطًا صحيحًا يبدأ بـ http أو https.' });

// ---------------------------------------------------------------------------
// Video info
// ---------------------------------------------------------------------------

async function getVideoInfo(url) {
  // A direct link to a picture, PDF or other file: no need for yt-dlp.
  const direct = await jobs.probeDirectLink(url);
  if (direct) {
    return {
      kind: 'file',
      title: direct.title,
      thumbnail: direct.isImage ? url : null,
      duration: 0,
      uploader: null,
      platform: detectPlatform(url),
      hasVideo: false,
      formats: [],
      file: { ext: direct.ext, mime: direct.mime, size: direct.size },
      url,
    };
  }

  await yt.ensureYtDlp();
  let stdout;
  try {
    ({ stdout } = await yt.execFileAsync(
      yt.YTDLP,
      ['--dump-single-json', '--no-warnings', '--no-playlist', '--socket-timeout', '10', '--playlist-items', '1', ...yt.baseArgs(), '--', url],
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
    kind: 'media',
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
  if (!url) return badLink(res);
  try {
    res.json(await getVideoInfo(url));
  } catch (error) {
    console.error('Error getting video info:', error.details || error);
    res.status(422).json({ error: error.message });
  }
});

// ---------------------------------------------------------------------------
// Downloads
//
// Every download is a job in the download list. Several can run at once
// (MAX_ACTIVE_DOWNLOADS, 2 by default) and the rest wait. The app polls
// GET /api/jobs for progress.
// ---------------------------------------------------------------------------

// Starts one download. Body: { url, mode: video|audio|file, quality, format,
// title, thumbnail, folder }
function startDownload(body) {
  const url = extractUrl(body?.url);
  if (!url) throw Object.assign(new Error('الصق رابطًا صحيحًا يبدأ بـ http أو https.'), { status: 400 });
  const mode = body.mode || 'video';
  let folder = null;
  if (body.folder) folder = library.createFolder(body.folder);
  const common = {
    url,
    folder,
    title: typeof body.title === 'string' ? body.title.slice(0, 200) : null,
    thumbnail: typeof body.thumbnail === 'string' && /^https?:\/\//.test(body.thumbnail) ? body.thumbnail : null,
  };
  if (mode === 'video') {
    if (!formatSelector(body.quality)) throw Object.assign(new Error('الجودة المختارة غير صحيحة'), { status: 400 });
    return jobs.createJob('video', { ...common, params: { quality: body.quality || 'best' } });
  }
  if (mode === 'audio') {
    const format = body.format || 'mp3';
    if (!jobs.AUDIO_FORMATS.includes(format)) throw Object.assign(new Error('صيغة الصوت غير مدعومة'), { status: 400 });
    return jobs.createJob('audio', { ...common, params: { format } });
  }
  if (mode === 'file') {
    return jobs.createJob('file', { ...common, params: {} });
  }
  throw Object.assign(new Error('نوع التحميل غير معروف'), { status: 400 });
}

app.post('/api/downloads', (req, res) => {
  try {
    // Several links at once: { urls: [...], ...same options }
    if (Array.isArray(req.body?.urls)) {
      const urls = [...new Set(req.body.urls.map(extractUrl).filter(Boolean))].slice(0, 50);
      if (!urls.length) return badLink(res);
      const created = urls.map(url => startDownload({ ...req.body, url, title: null, thumbnail: null }));
      return res.status(202).json({ jobs: created.map(j => jobs.get(j.id)) });
    }
    const job = startDownload(req.body);
    res.status(202).json({ jobId: job.id, job: jobs.get(job.id) });
  } catch (error) {
    sendError(res, error);
  }
});

// Older app versions.
app.post('/api/video/download', (req, res) => {
  try {
    const job = startDownload({ ...req.body, mode: 'video' });
    res.status(202).json({ jobId: job.id, status: job.status });
  } catch (error) {
    sendError(res, error);
  }
});
app.post('/api/audio/download', (req, res) => {
  try {
    const job = startDownload({ ...req.body, mode: 'audio' });
    res.status(202).json({ jobId: job.id, status: job.status });
  } catch (error) {
    sendError(res, error);
  }
});

app.get('/api/jobs', (req, res) => res.json({ jobs: jobs.list(), maxActive: jobs.MAX_ACTIVE }));

app.get('/api/jobs/:id', (req, res) => {
  const job = jobs.get(req.params.id);
  if (!job) return res.status(404).json({ error: 'Job not found' });
  res.json(job);
});

app.post('/api/jobs/pause-all', (req, res) => {
  jobs.pauseAll();
  res.json({ jobs: jobs.list() });
});
app.post('/api/jobs/resume-all', (req, res) => {
  jobs.resumeAll();
  res.json({ jobs: jobs.list() });
});
app.post('/api/jobs/clear-finished', (req, res) => {
  jobs.clearFinished();
  res.json({ jobs: jobs.list() });
});

app.post('/api/jobs/:id/pause', (req, res) => {
  const job = jobs.pause(req.params.id);
  if (!job) return res.status(404).json({ error: 'Job not found' });
  res.json(jobs.get(job.id));
});
app.post('/api/jobs/:id/resume', (req, res) => {
  const job = jobs.resume(req.params.id);
  if (!job) return res.status(404).json({ error: 'Job not found' });
  res.json(jobs.get(job.id));
});

// Cancel a running download, or take a finished one off the list (its file stays).
app.delete('/api/jobs/:id', (req, res) => {
  if (!jobs.remove(req.params.id)) return res.status(404).json({ error: 'Job not found' });
  res.json({ success: true });
});

// Is the server ready? (yt-dlp, ffmpeg and the optional AI tools)
app.get('/api/health', async (req, res) => {
  let version = null;
  try {
    version = await yt.ensureYtDlp();
  } catch {
    // reported below
  }
  const caps = await tools.capabilities();
  res.json({ ok: Boolean(version), ytDlp: version, ffmpeg: caps.ffmpeg, removeBg: caps.removeBg, aiSeparation: caps.aiSeparation });
});

// ---------------------------------------------------------------------------
// Files and folders
// ---------------------------------------------------------------------------

app.get('/api/files', (req, res) => {
  try {
    const files = library.listFiles();
    res.json({
      files,
      folders: library.listFolders(files),
      // Older app versions read these two lists.
      videos: files.filter(f => f.type === 'video'),
      audios: files.filter(f => f.type === 'audio'),
    });
  } catch (error) {
    sendError(res, error);
  }
});

// Change a file: { title } renames it, { folder } moves it (null: no folder),
// { pinned } pins it to the top.
app.patch('/api/files/:type/:name', (req, res) => {
  try {
    const { title, folder, pinned } = req.body || {};
    res.json(library.updateFile(req.params.type, req.params.name, { title, folder, pinned }));
  } catch (error) {
    sendError(res, error);
  }
});

app.post('/api/files/:type/:name/copy', (req, res) => {
  try {
    res.status(201).json(library.copyFile(req.params.type, req.params.name));
  } catch (error) {
    sendError(res, error);
  }
});

app.delete('/api/files/:type/:name', (req, res) => {
  try {
    library.deleteFile(req.params.type, req.params.name);
    res.json({ success: true, message: 'File deleted' });
  } catch (error) {
    sendError(res, error);
  }
});

// A small picture for the library list.
app.get('/api/files/:type/:name/thumbnail', async (req, res) => {
  try {
    const { type, name } = req.params;
    const input = library.requireFile(type, name);
    const isVideo = type === 'video';
    const isImage = type === 'file' && /\.(jpe?g|png|gif|webp|bmp)$/i.test(name);
    if (!isVideo && !isImage) return res.sendStatus(404);
    const thumb = await media.makeThumbnail(input, library.thumbPath(type, name), isVideo);
    res.set('Cache-Control', 'max-age=86400').sendFile(thumb);
  } catch (error) {
    if (error.status) return sendError(res, error);
    res.sendStatus(404);
  }
});

// Loudness of the sound, for drawing a waveform when cutting a ringtone.
app.get('/api/files/:type/:name/waveform', async (req, res) => {
  try {
    const { type, name } = req.params;
    if (type !== 'audio' && type !== 'video') return res.status(400).json({ error: 'ليس ملف صوت' });
    const input = library.requireFile(type, name);
    const points = Math.min(400, Math.max(20, parseInt(req.query.points, 10) || 120));
    const [peaks, duration] = await Promise.all([media.waveform(input, points), media.probeDuration(input)]);
    res.json({ peaks, duration });
  } catch (error) {
    sendError(res, error);
  }
});

// Upload a picture or file from the phone, to use with the tools.
app.post('/api/files/upload', express.raw({ type: () => true, limit: '300mb' }), (req, res) => {
  try {
    let original = '';
    try {
      original = decodeURIComponent(req.get('X-File-Name') || '');
    } catch {
      original = '';
    }
    const ext = path.extname(original).toLowerCase().replace(/[^.a-z0-9]/g, '').slice(0, 6);
    const base = library.cleanBaseName(path.basename(original, path.extname(original))) || 'ملف';
    const type = /^\.(mp4|mkv|webm|mov|m4v|3gp)$/.test(ext) ? 'video' : /^\.(mp3|m4a|aac|wav|ogg|opus|flac)$/.test(ext) ? 'audio' : 'file';
    if (!req.body || !req.body.length) return res.status(400).json({ error: 'الملف فارغ' });
    const dir = library.TYPES[type].dir;
    const name = library.uniqueName(dir, `${base}${ext}`);
    fs.writeFileSync(path.join(dir, name), req.body);
    if (req.get('X-Folder')) {
      let folder = '';
      try {
        folder = decodeURIComponent(req.get('X-Folder'));
      } catch {
        folder = '';
      }
      if (folder) library.updateFile(type, name, { folder });
    }
    res.status(201).json(library.describe(type, name));
  } catch (error) {
    sendError(res, error);
  }
});

app.get('/api/folders', (req, res) => res.json({ folders: library.listFolders() }));

app.post('/api/folders', (req, res) => {
  try {
    res.status(201).json({ name: library.createFolder(req.body?.name) });
  } catch (error) {
    sendError(res, error);
  }
});

app.patch('/api/folders/:name', (req, res) => {
  try {
    res.json({ name: library.renameFolder(req.params.name, req.body?.name) });
  } catch (error) {
    sendError(res, error);
  }
});

// Deletes the folder only; its files stay, with no folder.
app.delete('/api/folders/:name', (req, res) => {
  library.deleteFolder(req.params.name);
  res.json({ success: true });
});

// ---------------------------------------------------------------------------
// Tools
// ---------------------------------------------------------------------------

function toolRoute(start) {
  return async (req, res) => {
    try {
      const job = await start(req.body || {});
      res.status(202).json({ jobId: job.id, job: jobs.get(job.id) });
    } catch (error) {
      sendError(res, error);
    }
  };
}

app.post('/api/tools/trim', toolRoute(tools.startTrim));
app.post('/api/tools/compress', toolRoute(tools.startCompress));
app.post('/api/tools/separate', toolRoute(tools.startSeparate));
app.post('/api/tools/remove-background', toolRoute(tools.startRemoveBg));
app.post('/api/tools/sticker', toolRoute(tools.startSticker));

if (require.main === module) {
  app.listen(PORT, async () => {
    console.log(`Server running on http://localhost:${PORT}`);
    const lan = Object.values(require('os').networkInterfaces()).flat()
      .filter((a) => a && a.family === 'IPv4' && !a.internal)
      .map((a) => `http://${a.address}:${PORT}`);
    if (lan.length) {
      console.log('On your phone (same Wi-Fi), put this in Settings > Server address:');
      lan.forEach((u) => console.log(`  ${u}`));
    }
    const update = await yt.updateYtDlp();
    if (update) console.log(update);
    try {
      console.log(`yt-dlp ${await yt.ensureYtDlp()}: YouTube, Facebook, Instagram, TikTok, X and 1000+ other sites`);
    } catch (error) {
      console.warn(error.message);
    }
    const caps = await tools.capabilities();
    if (!caps.ffmpeg) console.warn('ffmpeg not found: high-quality video, MP3 and all tools need it.');
    if (!caps.removeBg) console.log('Optional: pip install "rembg[cli]" to remove picture backgrounds.');
    if (!caps.aiSeparation) console.log('Optional: pip install demucs for accurate music and voice removal.');
  });
}

module.exports = { app, extractUrl, formatSelector, friendlyError, detectPlatform, buildQualityOptions };
