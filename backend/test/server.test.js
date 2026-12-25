const test = require('node:test');
const assert = require('node:assert');
const { extractUrl, formatSelector, friendlyError, detectPlatform, buildQualityOptions } = require('../server');

test('takes the link out of shared text', () => {
  assert.strictEqual(extractUrl('شاهد https://vm.tiktok.com/ZMabc/ رائع'), 'https://vm.tiktok.com/ZMabc/');
  assert.strictEqual(extractUrl('https://www.instagram.com/reel/Cx1/?igsh=abc.'), 'https://www.instagram.com/reel/Cx1/?igsh=abc');
  assert.strictEqual(extractUrl('www.facebook.com/watch?v=1'), 'https://www.facebook.com/watch?v=1');
  assert.strictEqual(extractUrl('javascript:alert(1)'), null);
  assert.strictEqual(extractUrl('--exec rm'), null);
  assert.strictEqual(extractUrl(undefined), null);
});

test('names the platform', () => {
  assert.strictEqual(detectPlatform('https://youtu.be/x'), 'youtube');
  assert.strictEqual(detectPlatform('https://fb.watch/x'), 'facebook');
  assert.strictEqual(detectPlatform('https://x.com/a/status/1'), 'twitter');
  assert.strictEqual(detectPlatform('https://netflix.com/x'), 'other');
  assert.strictEqual(detectPlatform('https://example.org/v', 'Bilibili'), 'bilibili');
});

test('turns a quality choice into a yt-dlp format with sound', () => {
  assert.strictEqual(formatSelector('best'), 'bv*+ba/b');
  assert.strictEqual(formatSelector(undefined), 'bv*+ba/b');
  assert.strictEqual(formatSelector('h720'), 'bv*[height<=720]+ba/b[height<=720]/bv*+ba/b');
  assert.strictEqual(formatSelector('720p'), formatSelector('h720'));
  assert.strictEqual(formatSelector('18'), '18+ba/18');
  assert.strictEqual(formatSelector('--exec x'), null);
  assert.strictEqual(formatSelector('a;b'), null);
});

test('offers one choice per height, with audio size added', () => {
  const { options, hasVideo } = buildQualityOptions({
    formats: [
      { ext: 'mhtml', vcodec: 'none', acodec: 'none' },
      { vcodec: 'none', acodec: 'mp4a', abr: 128, filesize: 3e6 },
      { vcodec: 'avc1', acodec: 'mp4a', height: 360, filesize: 9e6 },
      { vcodec: 'avc1', acodec: 'none', height: 1080, filesize: 5e7 },
    ],
  });
  assert.ok(hasVideo);
  assert.deepStrictEqual(options.map(o => o.itag), ['best', 'h1080', 'h360']);
  assert.strictEqual(options[1].filesize, 5.3e7);
  assert.strictEqual(options[2].filesize, 9e6);
});

test('audio-only sources offer no video', () => {
  assert.deepStrictEqual(buildQualityOptions({ formats: [{ vcodec: 'none', acodec: 'opus' }] }), { options: [], hasVideo: false });
});

test('explains yt-dlp errors in Arabic', () => {
  assert.match(friendlyError('ERROR: Unsupported URL: https://example.com/'), /غير مدعوم/);
  assert.match(friendlyError('ERROR: [Instagram] x: login required. Use --cookies'), /تسجيل دخول/);
  assert.match(friendlyError('ERROR: [youtube] x: Video unavailable'), /غير متاح/);
  assert.match(friendlyError('ERROR: something odd'), /something odd/);
});

test('every yt-dlp run can solve YouTube challenges with this Node', () => {
  const { baseArgs } = require('../lib/ytdlp');
  const args = baseArgs();
  assert.deepStrictEqual(args.slice(0, 4), ['--js-runtimes', `node:${process.execPath}`, '--remote-components', 'ejs:github']);
});

test('explains YouTube challenge failures', () => {
  assert.match(friendlyError('WARNING: [youtube] x: n challenge solving failed\nERROR: Requested format is not available'), /حدّث yt-dlp/);
});
