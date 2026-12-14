# Video Downloader Backend

Backend API for video downloader application.

## Installation

```bash
npm install
```

## Requirements

- Node.js 18+
- [yt-dlp](https://github.com/yt-dlp/yt-dlp): does all the downloading, so any
  site it supports works (YouTube, Facebook, Instagram, TikTok, X, Snapchat,
  Vimeo, Reddit, SoundCloud and 1000+ more). Keep it up to date, because sites
  change often: `yt-dlp -U` (or `pip install -U yt-dlp`).
- FFmpeg: joins video and audio for HD qualities and makes MP3 files.

### Install

**Windows:** `winget install yt-dlp.yt-dlp Gyan.FFmpeg`

**Linux:** `pip install -U yt-dlp` and `sudo apt-get install ffmpeg`

**Mac:** `brew install yt-dlp ffmpeg`

Check that the server sees them: open http://localhost:3000/api/health

### Private videos, Instagram and Facebook

Some videos only download for a signed-in user. Start the server with your
browser's cookies (sign in to the site in that browser first):

```bash
YTDLP_COOKIES_FROM_BROWSER=chrome npm start
# or a cookies.txt file exported from the browser
YTDLP_COOKIES=/path/to/cookies.txt npm start
```

`YTDLP_PATH` sets the yt-dlp binary if it is not on the PATH.

## Run

```bash
npm start
# or for development
npm run dev
```

Server will run on http://localhost:3000

## API Endpoints

- `POST /api/video/info` - Get video information `{url}` (the url may be shared text that contains a link)
- `POST /api/video/download` - Start a video download `{url, quality}`; quality is `best`, `h1080`, `h720`, ...; answers `{jobId}`
- `POST /api/audio/download` - Start an audio-only download `{url, format}`; format is `mp3` (default) or `m4a`; answers `{jobId}`
- `GET /api/jobs/:id` - Download status and progress
- `GET /api/health` - Whether yt-dlp and ffmpeg are installed
- `GET /api/files` - Get all downloaded files
- `DELETE /api/files/:type/:filename` - Delete a file



