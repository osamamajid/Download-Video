// ffmpeg and ffprobe: duration, thumbnails, waveforms, and running a
// conversion with progress.

const fs = require('fs-extra');
const path = require('path');
const { execFile, spawn } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);
const FFMPEG = process.env.FFMPEG_PATH || 'ffmpeg';
const FFPROBE = process.env.FFPROBE_PATH || 'ffprobe';

async function hasFfmpeg() {
  try {
    await execFileAsync(FFMPEG, ['-version']);
    return true;
  } catch {
    return false;
  }
}

// Duration in seconds, or null when the file has none (images, documents).
async function probeDuration(file) {
  try {
    const { stdout } = await execFileAsync(
      FFPROBE,
      ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', file],
      { timeout: 30000 }
    );
    const value = parseFloat(stdout);
    return Number.isFinite(value) && value > 0 ? value : null;
  } catch {
    return null;
  }
}

async function probeStreams(file) {
  try {
    const { stdout } = await execFileAsync(
      FFPROBE,
      ['-v', 'error', '-show_entries', 'stream=codec_type,channels,width,height', '-of', 'json', file],
      { timeout: 30000 }
    );
    return JSON.parse(stdout).streams || [];
  } catch {
    return [];
  }
}

// A small JPEG for the library list: a frame from a video, or the picture
// itself scaled down. Cached next to the downloads.
async function makeThumbnail(source, target, isVideo) {
  if (fs.existsSync(target)) return target;
  fs.ensureDirSync(path.dirname(target));
  const tmp = `${target}.tmp.jpg`;
  const args = isVideo
    ? ['-y', '-ss', '1', '-i', source, '-frames:v', '1', '-vf', 'scale=320:-2', '-q:v', '5', tmp]
    : ['-y', '-i', source, '-frames:v', '1', '-vf', 'scale=320:-2', '-q:v', '5', tmp];
  try {
    await execFileAsync(FFMPEG, args, { timeout: 30000 });
  } catch {
    if (!isVideo) throw new Error('no thumbnail');
    // Very short videos: take the first frame instead.
    await execFileAsync(FFMPEG, ['-y', '-i', source, '-frames:v', '1', '-vf', 'scale=320:-2', '-q:v', '5', tmp], {
      timeout: 30000,
    });
  }
  fs.moveSync(tmp, target, { overwrite: true });
  return target;
}

// Loudness peaks for drawing a waveform: `points` numbers from 0 to 1.
function waveform(file, points = 120) {
  return new Promise((resolve, reject) => {
    const child = spawn(FFMPEG, ['-v', 'error', '-i', file, '-ac', '1', '-ar', '4000', '-f', 's16le', 'pipe:1']);
    const chunks = [];
    let total = 0;
    const limit = 4000 * 2 * 60 * 60 * 3; // three hours of audio
    child.stdout.on('data', c => {
      if (total < limit) {
        chunks.push(c);
        total += c.length;
      }
    });
    child.on('error', reject);
    child.on('close', code => {
      if (code !== 0 && total === 0) return reject(new Error('waveform failed'));
      const buf = Buffer.concat(chunks);
      const samples = Math.floor(buf.length / 2);
      if (!samples) return resolve(new Array(points).fill(0));
      const per = Math.max(1, Math.floor(samples / points));
      const peaks = [];
      for (let p = 0; p < points; p++) {
        let max = 0;
        const start = p * per;
        const end = Math.min(samples, start + per);
        for (let i = start; i < end; i++) {
          const v = Math.abs(buf.readInt16LE(i * 2));
          if (v > max) max = v;
        }
        peaks.push(max / 32768);
      }
      const top = Math.max(...peaks, 0.0001);
      resolve(peaks.map(v => Math.round((v / top) * 1000) / 1000));
    });
  });
}

// Runs ffmpeg and calls onProgress(0..1) using the expected output length.
// Returns { promise, child } so a caller can stop it.
function runFfmpeg(args, durationSeconds, onProgress) {
  const child = spawn(FFMPEG, ['-hide_banner', '-nostats', '-progress', 'pipe:1', '-y', ...args]);
  let stderr = '';
  let buffer = '';
  const promise = new Promise((resolve, reject) => {
    child.stdout.on('data', chunk => {
      buffer += chunk.toString();
      const lines = buffer.split('\n');
      buffer = lines.pop();
      for (const line of lines) {
        const m = line.match(/^out_time_(?:us|ms)=(\d+)/);
        if (m && durationSeconds) {
          onProgress(Math.min(0.99, Number(m[1]) / 1e6 / durationSeconds));
        }
      }
    });
    child.stderr.on('data', c => {
      stderr = (stderr + c.toString()).slice(-4000);
    });
    child.on('error', reject);
    child.on('close', (code, signal) => {
      if (code === 0) resolve();
      else {
        const err = new Error(signal ? 'stopped' : `ffmpeg failed: ${stderr.trim().split('\n').pop() || code}`);
        err.details = stderr;
        reject(err);
      }
    });
  });
  return { promise, child };
}

module.exports = { FFMPEG, hasFfmpeg, probeDuration, probeStreams, makeThumbnail, waveform, runFfmpeg, execFileAsync };
