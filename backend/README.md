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

Environment: `PORT` (3000), `DOWNLOADS_DIR` (./downloads), `MAX_ACTIVE_DOWNLOADS` (2),
`YTDLP_PATH`, `WEB_APP_DIR` (serve a `flutter build web` folder at `/`).

Optional tools: `rembg` (background removal) and `demucs` (voice/music separation).
Without them those routes answer 501 with an install hint; voice removal falls back to an ffmpeg approximation.

## Tests

```bash
npm test   # unit tests and integration tests (needs yt-dlp and ffmpeg)
```

## API Endpoints

Downloads and the download list
- `POST /api/video/info` `{url}`: what the link is. `kind: media` (formats) or `kind: file` (direct picture, PDF...)
- `POST /api/downloads` `{url, mode: video|audio|file, quality, format, title, thumbnail, folder}` or `{urls: [...], ...}`: answers 202 `{jobId, job}` or `{jobs}`
- `GET /api/jobs`, `GET /api/jobs/:id`: progress, sizes, speed, time left
- `POST /api/jobs/:id/pause`, `POST /api/jobs/:id/resume`, `DELETE /api/jobs/:id` (cancel, or drop a finished one from the list)
- `POST /api/jobs/pause-all`, `POST /api/jobs/resume-all`, `POST /api/jobs/clear-finished`
- `POST /api/video/download`, `POST /api/audio/download`: older single-download routes, still answered

Library
- `GET /api/files`: `{files, folders}`
- `PATCH /api/files/:type/:name` `{title}` rename, `{folder}` move (null: no folder), `{pinned}`
- `POST /api/files/:type/:name/copy`, `DELETE /api/files/:type/:name`
- `GET /api/files/:type/:name/thumbnail`, `GET /api/files/:type/:name/waveform?points=120`
- `POST /api/files/upload`: raw body, `X-File-Name` and optional `X-Folder` headers (URI-encoded)
- `GET|POST /api/folders`, `PATCH|DELETE /api/folders/:name` (deleting a folder keeps its files)

Tools (each starts a job in the download list)
- `POST /api/tools/trim` `{type, name, start, end, fadeIn, fadeOut, purpose: ringtone|notification|alarm|clip}`
- `POST /api/tools/compress` `{name, level: small|medium|high}`
- `POST /api/tools/separate` `{type, name, remove: vocals|music}`
- `POST /api/tools/remove-background` `{name}`, `POST /api/tools/sticker` `{name, removeBg}`

- `GET /api/health`: yt-dlp version and which tools are available
