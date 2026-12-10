const express = require('express');
const cors = require('cors');
const fs = require('fs-extra');
const path = require('path');
const ytdl = require('@distube/ytdl-core');
const ffmpeg = require('fluent-ffmpeg');
const crypto = require('crypto');
const { execFile, spawn } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);

const app = express();
const PORT = process.env.PORT || 3000;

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

// Detect platform from URL
function detectPlatform(url) {
  if (url.includes('youtube.com') || url.includes('youtu.be')) {
    return 'youtube';
  } else if (url.includes('facebook.com') || url.includes('fb.com') || url.includes('fb.watch')) {
    return 'facebook';
  } else if (url.includes('twitter.com') || url.includes('x.com')) {
    return 'twitter';
  } else if (url.includes('instagram.com')) {
    return 'instagram';
  } else if (url.includes('tiktok.com')) {
    return 'tiktok';
  } else if (url.includes('linkedin.com')) {
    return 'linkedin';
  } else if (url.includes('vimeo.com')) {
    return 'vimeo';
  }
  return 'other';
}

// Get video info using yt-dlp (for all platforms)
async function getVideoInfoWithYtDlp(url) {
  try {
    // Check if yt-dlp is installed
    await ensureYtDlp();

    // execFile passes the URL as an argument, not through a shell
    const { stdout } = await execFileAsync(
      'yt-dlp',
      ['--dump-json', '--no-warnings', '--no-playlist', url],
      { maxBuffer: 64 * 1024 * 1024 }
    );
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
    console.error('yt-dlp error:', error);
    throw error;
  }
}

// Get video info
app.post('/api/video/info', async (req, res) => {
  try {
    const { url } = req.body;
    
    if (!url) {
      return res.status(400).json({ error: 'URL is required' });
    }

    const platform = detectPlatform(url);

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

        return res.json({
          title: info.videoDetails.title,
          thumbnail: info.videoDetails.thumbnails[0]?.url || info.videoDetails.thumbnails[info.videoDetails.thumbnails.length - 1]?.url,
          duration: info.videoDetails.lengthSeconds,
          formats: formats,
          platform: 'youtube'
        });
      } catch (error) {
        console.error('YouTube ytdl-core error, trying yt-dlp:', error);
        // Fallback to yt-dlp if ytdl-core fails
        const info = await getVideoInfoWithYtDlp(url);
        return res.json(info);
      }
    }

    // Use yt-dlp for all other platforms
    try {
      const info = await getVideoInfoWithYtDlp(url);
      return res.json(info);
    } catch (error) {
      console.error('Error getting video info:', error);
      throw new Error(`فشل في جلب معلومات الفيديو: ${error.message}`);
    }

  } catch (error) {
    console.error('Error getting video info:', error);
    res.status(500).json({ error: error.message });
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

function sanitizeTitle(title) {
  return title.replace(/[^a-z0-9]/gi, '_').substring(0, 100);
}

async function getSafeTitle(url, platform, fallback) {
  try {
    if (platform === 'youtube' && ytdl.validateURL(url)) {
      const info = await ytdl.getInfo(url);
      return sanitizeTitle(info.videoDetails.title);
    }
    const info = await getVideoInfoWithYtDlp(url);
    return sanitizeTitle(info.title);
  } catch (error) {
    console.error('Error getting title:', error);
    return fallback;
  }
}

// Files that are still being written, or intermediate pieces yt-dlp merges.
function isPartialFile(name) {
  return (
    name.endsWith('.part') ||
    name.endsWith('.ytdl') ||
    name.endsWith('.temp') ||
    name.startsWith('temp_') ||
    /\.f[0-9a-z-]+\.[a-z0-9]+$/i.test(name)
  );
}

// yt-dlp picks the final extension itself, so find the file by its base name.
function findOutputFile(dir, baseName) {
  const matches = fs
    .readdirSync(dir)
    .filter(name => name.startsWith(`${baseName}.`) && !isPartialFile(name))
    .map(name => ({ name, size: fs.statSync(path.join(dir, name)).size }))
    .sort((a, b) => b.size - a.size);
  return matches[0] ? path.join(dir, matches[0].name) : null;
}

function finishJob(job, filePath, publicDir) {
  updateJob(job, {
    status: 'done',
    progress: 1,
    file: path.basename(filePath),
    path: `/downloads/${publicDir}/${path.basename(filePath)}`,
    size: fs.statSync(filePath).size,
  });
}

async function ensureYtDlp() {
  try {
    await execFileAsync('yt-dlp', ['--version']);
  } catch {
    throw new Error('yt-dlp غير مثبت. يرجى تثبيته من https://github.com/yt-dlp/yt-dlp');
  }
}

// Runs yt-dlp and reports progress from its output.
// streamCount: how many files yt-dlp downloads in a row (2 for "video+audio"),
// so the overall progress does not jump back to 0 for the second file.
function runYtDlp(args, job, streamCount = 1) {
  return new Promise((resolve, reject) => {
    const child = spawn('yt-dlp', ['--newline', '--no-warnings', '--no-playlist', ...args]);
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
        reject(new Error(stderr.trim().split('\n').pop() || `yt-dlp exited with code ${code}`));
      }
    });
  });
}

// Pipes a ytdl-core stream to a file, reporting download progress.
function downloadYtdlStream(stream, filePath, job) {
  return new Promise((resolve, reject) => {
    const writeStream = fs.createWriteStream(filePath);
    stream.on('progress', (chunkLength, downloaded, total) => {
      if (total > 0) {
        updateJob(job, { status: 'downloading', progress: downloaded / total });
      }
    });
    stream.on('error', error => {
      writeStream.destroy();
      reject(error);
    });
    writeStream.on('error', reject);
    writeStream.on('finish', resolve);
    stream.pipe(writeStream);
  });
}

function convertToMp3(inputPath, outputPath) {
  return new Promise((resolve, reject) => {
    ffmpeg(inputPath)
      .toFormat('mp3')
      .audioBitrate(128)
      .on('end', resolve)
      .on('error', reject)
      .save(outputPath);
  });
}

async function runVideoJob(job, url, quality, format) {
  const platform = detectPlatform(url);
  const title = await getSafeTitle(url, platform, 'video');
  const baseName = `${title}_${Date.now()}`;
  updateJob(job, { status: 'downloading' });

  // YouTube: try ytdl-core first
  if (platform === 'youtube' && ytdl.validateURL(url)) {
    const ext = format || 'mp4';
    const outputPath = path.join(VIDEOS_DIR, `${baseName}.${ext}`);
    const partPath = `${outputPath}.part`;
    try {
      const info = await ytdl.getInfo(url, {
        requestOptions: {
          headers: {
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
          }
        }
      });

      let selectedFormat;
      if (quality) {
        selectedFormat = info.formats.find(f =>
          f.qualityLabel === quality || f.itag === parseInt(quality)
        );
      }

      const byQuality = (a, b) => (parseInt(b.qualityLabel) || 0) - (parseInt(a.qualityLabel) || 0);
      if (!selectedFormat) {
        selectedFormat = info.formats
          .filter(f => f.hasVideo && f.hasAudio && f.container === 'mp4')
          .sort(byQuality)[0];
      }
      if (!selectedFormat) {
        selectedFormat = info.formats.filter(f => f.hasVideo).sort(byQuality)[0];
      }
      if (!selectedFormat) {
        throw new Error('لا توجد جودة متاحة للتحميل');
      }

      const videoStream = ytdl.downloadFromInfo(info, { format: selectedFormat });
      await downloadYtdlStream(videoStream, partPath, job);
      fs.moveSync(partPath, outputPath, { overwrite: true });
      finishJob(job, outputPath, 'videos');
      return;
    } catch (error) {
      console.error('YouTube ytdl-core download error, trying yt-dlp:', error);
      fs.removeSync(partPath);
      updateJob(job, { status: 'downloading', progress: 0 });
    }
  }

  // yt-dlp for all platforms (and the YouTube fallback)
  await ensureYtDlp();
  const formatSpec = quality ? String(quality) : 'best';
  await runYtDlp(
    ['-f', formatSpec, '-o', path.join(VIDEOS_DIR, `${baseName}.%(ext)s`), url],
    job,
    formatSpec.split('+').length
  );

  const outputPath = findOutputFile(VIDEOS_DIR, baseName);
  if (!outputPath) {
    throw new Error('فشل في تحميل الفيديو');
  }
  finishJob(job, outputPath, 'videos');
}

async function runAudioJob(job, url) {
  const platform = detectPlatform(url);
  const title = await getSafeTitle(url, platform, 'audio');
  const baseName = `${title}_${Date.now()}`;
  updateJob(job, { status: 'downloading' });

  // yt-dlp for audio (works for all platforms, needs ffmpeg for mp3)
  let ytDlpError;
  try {
    await ensureYtDlp();
    await runYtDlp(
      ['-f', 'bestaudio', '-x', '--audio-format', 'mp3', '-o', path.join(AUDIOS_DIR, `${baseName}.%(ext)s`), url],
      job
    );
    const outputPath = findOutputFile(AUDIOS_DIR, baseName);
    if (outputPath) {
      finishJob(job, outputPath, 'audios');
      return;
    }
    ytDlpError = new Error('فشل في تحميل الصوت');
  } catch (error) {
    console.error('Audio download error:', error);
    ytDlpError = error;
  }

  // Fallback to ytdl-core for YouTube only
  if (!(platform === 'youtube' && ytdl.validateURL(url))) {
    throw ytDlpError;
  }

  updateJob(job, { status: 'downloading', progress: 0 });
  const tempPath = path.join(AUDIOS_DIR, `temp_${baseName}.m4a`);
  const outputPath = path.join(AUDIOS_DIR, `${baseName}.mp3`);

  try {
    const info = await ytdl.getInfo(url);
    const audioFormat = ytdl.chooseFormat(info.formats, {
      quality: 'highestaudio',
      filter: 'audioonly'
    });
    if (!audioFormat) {
      throw new Error('لا يوجد تنسيق صوت متاح');
    }

    const audioStream = ytdl.downloadFromInfo(info, { format: audioFormat });
    await downloadYtdlStream(audioStream, tempPath, job);

    updateJob(job, { status: 'processing', progress: 1 });
    try {
      await convertToMp3(tempPath, outputPath);
      fs.removeSync(tempPath);
      finishJob(job, outputPath, 'audios');
    } catch (err) {
      // ffmpeg missing or failed: keep the original m4a
      console.error('FFmpeg error:', err);
      fs.removeSync(outputPath);
      const fallbackPath = path.join(AUDIOS_DIR, `${baseName}.m4a`);
      fs.moveSync(tempPath, fallbackPath, { overwrite: true });
      finishJob(job, fallbackPath, 'audios');
    }
  } catch (error) {
    fs.removeSync(tempPath);
    throw error;
  }
}

function startJob(type, runner) {
  const job = createJob(type);
  runner(job).catch(error => {
    console.error(`Error in ${type} download job:`, error);
    updateJob(job, { status: 'error', error: error.message });
  });
  return job;
}

// Start a video download
app.post('/api/video/download', (req, res) => {
  const { url, quality, format } = req.body;
  if (!url) {
    return res.status(400).json({ error: 'URL is required' });
  }
  const job = startJob('video', job => runVideoJob(job, url, quality, format));
  res.status(202).json({ jobId: job.id, status: job.status });
});

// Start an audio-only download
app.post('/api/audio/download', (req, res) => {
  const { url } = req.body;
  if (!url) {
    return res.status(400).json({ error: 'URL is required' });
  }
  const job = startJob('audio', job => runAudioJob(job, url));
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

// Get all downloaded files
app.get('/api/files', async (req, res) => {
  try {
    const videos = fs.readdirSync(VIDEOS_DIR).filter(file => !isPartialFile(file)).map(file => {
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

    const audios = fs.readdirSync(AUDIOS_DIR).filter(file => !isPartialFile(file)).map(file => {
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
    console.error('Error getting files:', error);
    res.status(500).json({ error: error.message });
  }
});

// Delete file
app.delete('/api/files/:type/:filename', async (req, res) => {
  try {
    const { type, filename } = req.params;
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

app.listen(PORT, () => {
  console.log(`Server running on http://localhost:${PORT}`);
  console.log('Supported platforms: YouTube, Facebook, Twitter/X, Instagram, TikTok, LinkedIn, Vimeo, and more!');
});
