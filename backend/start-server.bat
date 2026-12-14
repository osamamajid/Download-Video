@echo off
chcp 65001 >nul
rem Starts the video downloader server on this Windows PC so the phone app can use it.
rem Double-click it. The first run asks for administrator rights once, to open port 3000.
cd /d "%~dp0"

net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

where node >nul 2>&1 || (
  echo Installing Node.js...
  winget install -e --id OpenJS.NodeJS.LTS --accept-source-agreements --accept-package-agreements
  echo Close this window and double-click start-server.bat again.
  pause
  exit /b
)
where yt-dlp >nul 2>&1 || winget install -e --id yt-dlp.yt-dlp --accept-source-agreements --accept-package-agreements
where ffmpeg >nul 2>&1 || winget install -e --id Gyan.FFmpeg --accept-source-agreements --accept-package-agreements

rem Let the phone reach port 3000 on home (private) networks.
netsh advfirewall firewall show rule name="Video Downloader server" >nul 2>&1 || ^
netsh advfirewall firewall add rule name="Video Downloader server" dir=in action=allow protocol=TCP localport=3000 profile=private,domain >nul

if not exist node_modules call npm install --omit=dev

echo.
echo Keep this window open while you use the app.
node server.js
pause
