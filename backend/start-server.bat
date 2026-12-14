@echo off
chcp 65001 >nul
rem Starts the video downloader server on this Windows PC so the phone app can use it.
rem Double-click it. The first run asks for administrator rights once, to open port 3000,
rem and downloads yt-dlp and ffmpeg into the "bin" folder next to this file.
cd /d "%~dp0"

net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

where node >nul 2>&1 || (
  echo Node.js is missing. Install it from https://nodejs.org ^(LTS^), then run this file again.
  start https://nodejs.org
  pause
  exit /b
)

if not exist bin mkdir bin
set "PATH=%~dp0bin;%PATH%"

if not exist bin\yt-dlp.exe (
  echo Downloading yt-dlp...
  curl.exe -L --fail -o bin\yt-dlp.exe https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe
)
if not exist bin\ffmpeg.exe (
  echo Downloading ffmpeg ^(about 200 MB, one time only^)...
  curl.exe -L --fail -o bin\ffmpeg.zip https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip
  tar.exe -xf bin\ffmpeg.zip -C bin
  for /d %%d in (bin\ffmpeg-*) do (
    copy /y "%%d\bin\ffmpeg.exe" bin\ >nul
    copy /y "%%d\bin\ffprobe.exe" bin\ >nul
    rmdir /s /q "%%d"
  )
  del bin\ffmpeg.zip
)
set "YTDLP_PATH=%~dp0bin\yt-dlp.exe"
set "FFMPEG_PATH=%~dp0bin\ffmpeg.exe"

rem Let the phone reach port 3000 on home (private) networks.
netsh advfirewall firewall show rule name="Video Downloader server" >nul 2>&1 || ^
netsh advfirewall firewall add rule name="Video Downloader server" dir=in action=allow protocol=TCP localport=3000 profile=private,domain >nul

if not exist node_modules call npm install --omit=dev

echo.
echo Keep this window open while you use the app.
node server.js
pause
