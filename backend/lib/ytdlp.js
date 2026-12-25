// yt-dlp: links, site names, quality choices and error messages.

const { execFile } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);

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

// Options every yt-dlp run gets. YouTube now needs a JavaScript runtime to
// solve its player challenges, otherwise downloads fail or only images come
// back. yt-dlp looks for Deno by default; the server already runs on Node, so
// point yt-dlp at that one. The challenge scripts (yt-dlp-ejs) ship inside the
// yt-dlp.exe / standalone builds; a plain "pip install yt-dlp" lacks them, so
// let yt-dlp fetch them from its GitHub releases when they are missing.
function baseArgs() {
  return [
    '--js-runtimes', `node:${process.execPath}`,
    '--remote-components', 'ejs:github',
    ...cookieArgs(),
  ];
}

// Sites change all the time and an old yt-dlp is the most common reason a
// link stops downloading, so update it when the server starts. Works for the
// standalone yt-dlp / yt-dlp.exe; a pip install says to use pip and is left
// alone. Set YTDLP_AUTO_UPDATE=0 to turn this off.
async function updateYtDlp() {
  if (process.env.YTDLP_AUTO_UPDATE === '0') return null;
  try {
    const { stdout } = await execFileAsync(YTDLP, ['-U'], { timeout: 2 * 60 * 1000 });
    ytDlpVersion = null;
    return stdout.trim().split('\n').pop();
  } catch (error) {
    return `yt-dlp update skipped: ${String(error.stderr || error.message).trim().split('\n').pop()}`;
  }
}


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
    [/JavaScript runtime|challenge solving|n challenge|Requested format is not available|Only images are available/i, 'يوتيوب غيّر طريقة عمله. حدّث yt-dlp (أعد تشغيل الخادم أو نفّذ yt-dlp -U) وتأكد أن Node.js مثبت، ثم حاول مرة أخرى.'],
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


module.exports = {
  YTDLP,
  cookieArgs,
  baseArgs,
  updateYtDlp,
  extractUrl,
  detectPlatform,
  friendlyError,
  YtDlpError,
  ensureYtDlp,
  buildQualityOptions,
  formatSelector,
  execFileAsync,
};
