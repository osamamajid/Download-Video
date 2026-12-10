// Stop @distube/ytdl-core from dumping *-player-script.js debug files into the working folder.
process.env.YTDL_NO_DEBUG_FILE = process.env.YTDL_NO_DEBUG_FILE || '1';

const express = require('express');
const cors = require('cors');
const rateLimit = require('express-rate-limit');
const winston = require('winston');
const fs = require('fs-extra');
const path = require('path');
const crypto = require('crypto');
const ytdl = require('@distube/ytdl-core');
const ffmpegPath = require('ffmpeg-static');
const YTDlpWrap = require('yt-dlp-wrap').default;
const ytDlpWrap = new YTDlpWrap();

const app = express();
const PORT = process.env.PORT || 3000;

// Structured Logging
const logger = winston.createLogger({
  level: 'info',
  format: winston.format.combine(
    winston.format.timestamp(),
    winston.format.json()
  ),
  transports: [
    new winston.transports.File({ filename: 'error.log', level: 'error' }),
    new winston.transports.File({ filename: 'combined.log' }),
  ],
});

if (process.env.NODE_ENV !== 'production') {
  logger.add(new winston.transports.Console({
    format: winston.format.combine(
      winston.format.colorize(),
      winston.format.simple()
    ),
  }));
}

// Rate limiting
const apiLimiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  max: 100, // Limit each IP to 100 requests per windowMs
  message: {
    error: 'تجاوزت الحد المسموح من الطلبات. يرجى المحاولة لاحقاً.',
    errorEn: 'Too many requests, please try again later.'
  }
});

const downloadLimiter = rateLimit({
  windowMs: 60 * 60 * 1000, // 1 hour
  max: 20, // Limit each IP to 20 downloads per hour
  message: {
    error: 'تجاوزت الحد المسموح من التحميلات. يرجى المحاولة لاحقاً.',
    errorEn: 'Too many downloads, please try again later.'
  }
});

// Store download progress
const downloadsProgress = new Map();

// Middleware
const corsOptions = {
  origin: process.env.ALLOWED_ORIGINS ? process.env.ALLOWED_ORIGINS.split(',') : '*',
  methods: ['GET', 'POST', 'DELETE'],
  allowedHeaders: ['Content-Type', 'Authorization']
};

app.use(cors(corsOptions));
app.use(express.json());

// Helper for standardized error responses
function sendError(res, statusCode, messageAr, messageEn, detail = null) {
  logger.error(`${messageEn}: ${detail || ''}`);
  res.status(statusCode).json({
    error: messageAr,
    errorEn: messageEn,
    detail: detail
  });
}

// Create directories
const DOWNLOADS_DIR = path.join(__dirname, 'downloads');
const VIDEOS_DIR = path.join(DOWNLOADS_DIR, 'videos');
const AUDIOS_DIR = path.join(DOWNLOADS_DIR, 'audios');

[DOWNLOADS_DIR, VIDEOS_DIR, AUDIOS_DIR].forEach(dir => {
  fs.ensureDirSync(dir);
});

// Serve downloaded files
app.use('/downloads', express.static(DOWNLOADS_DIR));

// Allowed platforms and their regex patterns
const ALLOWED_PLATFORMS = [
  { name: 'youtube', regex: /^(https?:\/\/)?(www\.|m\.)?(youtube\.com|youtu\.be)\/.+$/ },
  { name: 'facebook', regex: /^(https?:\/\/)?(www\.)?(facebook\.com|fb\.com|fb\.watch)\/.+$/ },
  { name: 'twitter', regex: /^(https?:\/\/)?(www\.)?(twitter\.com|x\.com)\/.+$/ },
  { name: 'instagram', regex: /^(https?:\/\/)?(www\.)?instagram\.com\/.+$/ },
  { name: 'tiktok', regex: /^(https?:\/\/)?(www\.)?tiktok\.com\/.+$/ },
  { name: 'linkedin', regex: /^(https?:\/\/)?(www\.)?linkedin\.com\/.+$/ },
  { name: 'vimeo', regex: /^(https?:\/\/)?(www\.)?vimeo\.com\/.+$/ },
];

function detectPlatform(url) {
  if (!url || typeof url !== 'string') return 'other';
  for (const platform of ALLOWED_PLATFORMS) {
    if (platform.regex.test(url)) {
      return platform.name;
    }
  }
  return 'other';
}

// Get video info using yt-dlp (for all platforms)
async function getVideoInfoWithYtDlp(url) {
  try {
    const stdout = await ytDlpWrap.execPromise([
      '--dump-json',
      '--no-warnings',
      '--force-ipv4',
      '--',
      url
    ]);
    const info = JSON.parse(stdout);

    const formats = [];
    if (info.formats) {
      info.formats.forEach(format => {
        if (format.vcodec !== 'none' || format.acodec !== 'none') {
          formats.push({
            itag: format.format_id || format.format,
            quality: format.resolution || format.height + 'p' || format.quality || 'unknown',
            container: format.ext || 'mp4',
            hasVideo: format.vcodec !== 'none',
            hasAudio: format.acodec !== 'none',
            filesize: format.filesize || 0,
            url: format.url || url
          });
        }
      });
    }

    return {
      title: info.title || 'بدون عنوان',
      thumbnail: info.thumbnail || info.thumbnails?.[0]?.url,
      duration: info.duration || 0,
      formats: formats.length > 0 ? formats : [{
        itag: 'best',
        quality: 'أفضل جودة',
        container: info.ext || 'mp4',
        hasVideo: true,
        hasAudio: true,
        filesize: info.filesize || 0,
        url: url
      }],
      platform: detectPlatform(url)
    };
  } catch (error) {
    logger.error('yt-dlp error:', error);
    throw error;
  }
}

// Get video info
app.post('/api/video/info', apiLimiter, async (req, res) => {
  try {
    const { url } = req.body;
    
    if (!url) {
      return sendError(res, 400, 'الرابط مطلوب', 'URL is required');
    }

    const platform = detectPlatform(url);
    if (platform === 'other') {
      return sendError(res, 400, 'هذا الرابط غير مدعوم أو غير صالح', 'This URL is not supported or invalid');
    }

    // Use ytdl-core for YouTube (faster and more reliable)
    if (platform === 'youtube' && ytdl.validateURL(url)) {
      try {
        const info = await ytdl.getInfo(url, {
          requestOptions: {
            headers: {
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
            }
          }
        });
        
        const formats = info.formats
          .filter(format => format.hasVideo || format.hasAudio)
          .map(format => ({
            itag: format.itag,
            quality: format.qualityLabel || format.audioQuality || format.quality || 'unknown',
            container: format.container || 'mp4',
            hasVideo: format.hasVideo || false,
            hasAudio: format.hasAudio || false,
            filesize: format.contentLength || 0,
            url: format.url
          }));

        logger.info(`Fetched YouTube info for: ${url}`);
        return res.json({
          title: info.videoDetails.title,
          thumbnail: info.videoDetails.thumbnails[0]?.url || info.videoDetails.thumbnails[info.videoDetails.thumbnails.length - 1]?.url,
          duration: info.videoDetails.lengthSeconds,
          formats: formats,
          platform: 'youtube'
        });
      } catch (error) {
        logger.error('YouTube ytdl-core error, trying yt-dlp:', error);
        // Fallback to yt-dlp if ytdl-core fails
        const info = await getVideoInfoWithYtDlp(url);
        return res.json(info);
      }
    }

    // Use yt-dlp for all other platforms
    try {
      const info = await getVideoInfoWithYtDlp(url);
      logger.info(`Fetched info for: ${url}`);
      return res.json(info);
    } catch (error) {
      return sendError(res, 500, 'فشل في جلب معلومات الفيديو', 'Failed to fetch video information', error.message);
    }

  } catch (error) {
    sendError(res, 500, 'حدث خطأ غير متوقع', 'An unexpected error occurred', error.message);
  }
});

// Run yt-dlp without a shell and report real progress (0-100) as it downloads.
function runYtDlp(args, onProgress) {
  return new Promise((resolve, reject) => {
    // Shared flags go first: everything after the '--' in args is read as a URL.
    const proc = ytDlpWrap.exec([
      '--ffmpeg-location', ffmpegPath,
      '--no-warnings',
      '--force-ipv4',
      '--newline',
      ...args,
    ]);
    proc.on('progress', (p) => {
      if (onProgress && Number.isFinite(p.percent)) onProgress(p.percent);
    });
    proc.on('error', reject);
    proc.on('close', resolve);
  });
}

// yt-dlp picks the final extension (after merging or converting), so look for
// the file by the unique prefix we gave it instead of guessing its name.
function findOutput(dir, prefix) {
  const match = fs.readdirSync(dir).find(
    (f) => f.startsWith(prefix + '.') && !f.endsWith('.part') && !f.endsWith('.ytdl')
  );
  return match ? path.join(dir, match) : null;
}

// Keep letters from any language (Arabic titles used to become all underscores).
function safeTitle(title, fallback) {
  const cleaned = String(title || '')
    .replace(/[^\p{L}\p{N}]+/gu, '_')
    .replace(/^_+|_+$/g, '')
    .substring(0, 100);
  return cleaned || fallback;
}

async function fetchTitle(url, platform) {
  try {
    if (platform === 'youtube' && ytdl.validateURL(url)) {
      const info = await ytdl.getInfo(url);
      return info.videoDetails.title;
    }
    const info = await getVideoInfoWithYtDlp(url);
    return info.title;
  } catch (error) {
    logger.error(`Error getting title: ${error.message}`);
    return null;
  }
}

const VIDEO_CONTAINERS = ['mp4', 'webm', 'mkv'];

function startBackgroundDownload({ url, platform, kind, buildArgs }) {
  const downloadId = crypto.randomUUID();
  downloadsProgress.set(downloadId, { progress: 0, status: 'starting', platform });
  logger.info(`Starting ${kind} download: ${downloadId} for ${url}`);

  (async () => {
    const dir = kind === 'video' ? VIDEOS_DIR : AUDIOS_DIR;
    const prefix = `${safeTitle(await fetchTitle(url, platform), kind)}_${Date.now()}`;
    const template = path.join(dir, `${prefix}.%(ext)s`);
    try {
      downloadsProgress.set(downloadId, { progress: 0, status: 'downloading', platform });
      await runYtDlp(buildArgs(template), (percent) => {
        // Leave the last 5% for merging / converting.
        downloadsProgress.set(downloadId, {
          progress: Math.min(95, Math.round(percent)),
          status: 'downloading',
          platform,
        });
      });
      const outputPath = findOutput(dir, prefix);
      if (!outputPath) throw new Error('yt-dlp finished but no output file was found');
      const folder = kind === 'video' ? 'videos' : 'audios';
      downloadsProgress.set(downloadId, {
        progress: 100,
        status: 'finished',
        file: path.basename(outputPath),
        path: `/downloads/${folder}/${path.basename(outputPath)}`,
        size: fs.statSync(outputPath).size,
        platform,
      });
    } catch (error) {
      logger.error(`Download error for ${downloadId}: ${error.message}`);
      downloadsProgress.set(downloadId, {
        status: 'error',
        error: kind === 'video' ? 'فشل في تحميل الفيديو' : 'فشل في تحميل الصوت',
        errorEn: error.message,
        platform,
      });
    }
    // Forget the entry after an hour even if nobody polls it.
    setTimeout(() => downloadsProgress.delete(downloadId), 60 * 60 * 1000);
  })();

  return downloadId;
}

// Download video
app.post('/api/video/download', downloadLimiter, (req, res) => {
  const { url, quality, format } = req.body;

  if (!url) {
    return sendError(res, 400, 'الرابط مطلوب', 'URL is required');
  }

  const platform = detectPlatform(url);
  if (platform === 'other') {
    return sendError(res, 400, 'هذا الرابط غير مدعوم أو غير صالح', 'This URL is not supported or invalid');
  }

  // The container comes from the client and ends up in a file name: only allow known values.
  const container = VIDEO_CONTAINERS.includes(format) ? format : 'mp4';
  const qualityParam = typeof quality === 'string' && quality ? String(quality) : 'best';

  const downloadId = startBackgroundDownload({
    url,
    platform,
    kind: 'video',
    buildArgs: (template) => [
      '-f', qualityParam,
      '--merge-output-format', container,
      '-o', template,
      '--', url,
    ],
  });
  res.json({ downloadId });
});

// Download audio only
app.post('/api/audio/download', downloadLimiter, (req, res) => {
  const { url } = req.body;

  if (!url) {
    return sendError(res, 400, 'الرابط مطلوب', 'URL is required');
  }

  const platform = detectPlatform(url);
  if (platform === 'other') {
    return sendError(res, 400, 'هذا الرابط غير مدعوم أو غير صالح', 'This URL is not supported or invalid');
  }

  const downloadId = startBackgroundDownload({
    url,
    platform,
    kind: 'audio',
    buildArgs: (template) => [
      '-f', 'bestaudio/best',
      '-x',
      '--audio-format', 'mp3',
      '--audio-quality', '128K',
      '-o', template,
      '--', url,
    ],
  });
  res.json({ downloadId });
});

// Get download progress
app.get('/api/progress/:id', (req, res) => {
  const progress = downloadsProgress.get(req.params.id);
  if (progress) {
    res.json(progress);
  } else {
    res.status(404).json({ error: 'لم يتم العثور على التحميل', errorEn: 'Download not found' });
  }
});

// Get all downloaded files
app.get('/api/files', async (req, res) => {
  try {
    const videos = fs.readdirSync(VIDEOS_DIR).map(file => {
      const filePath = path.join(VIDEOS_DIR, file);
      const stats = fs.statSync(filePath);
      return {
        name: file,
        type: 'video',
        size: stats.size,
        date: stats.mtime,
        path: `/downloads/videos/${file}`
      };
    });

    const audios = fs.readdirSync(AUDIOS_DIR).map(file => {
      const filePath = path.join(AUDIOS_DIR, file);
      const stats = fs.statSync(filePath);
      return {
        name: file,
        type: 'audio',
        size: stats.size,
        date: stats.mtime,
        path: `/downloads/audios/${file}`
      };
    });

    res.json({
      videos: videos.sort((a, b) => b.date - a.date),
      audios: audios.sort((a, b) => b.date - a.date)
    });

  } catch (error) {
    logger.error('Error getting files:', error);
    res.status(500).json({ error: error.message });
  }
});

// Delete file
app.delete('/api/files/:type/:filename', async (req, res) => {
  try {
    const { type, filename } = req.params;
    if (type !== 'video' && type !== 'audio') {
      return res.status(400).json({ error: 'نوع غير صالح', errorEn: 'Invalid type' });
    }
    const dir = type === 'video' ? VIDEOS_DIR : AUDIOS_DIR;
    // Only a bare file name inside the folder: no "../" or sub-paths.
    if (filename !== path.basename(filename) || filename.startsWith('.')) {
      return res.status(400).json({ error: 'اسم ملف غير صالح', errorEn: 'Invalid file name' });
    }
    const filePath = path.join(dir, filename);

    if (fs.existsSync(filePath)) {
      fs.removeSync(filePath);
      res.json({ success: true, message: 'File deleted' });
    } else {
      res.status(404).json({ error: 'File not found' });
    }

  } catch (error) {
    logger.error('Error deleting file:', error);
    res.status(500).json({ error: error.message });
  }
});

app.listen(PORT, () => {
  logger.info(`Server running on http://localhost:${PORT}`);
  logger.info('Supported platforms: YouTube, Facebook, Twitter/X, Instagram, TikTok, LinkedIn, Vimeo, and more!');
});
