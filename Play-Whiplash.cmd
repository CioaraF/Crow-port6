@echo off
rem Whiplash NVIDIA on this PC: settings, logs, caches and saves all under D:\whiplash-data.
rem   Play-Whiplash.cmd            play (Series S; F1 changes the rest)
rem   Play-Whiplash.cmd preload    make every shader and pipeline first (long, once)
set "VICTORY_HOME=D:\whiplash-data\home"
set "VICTORY_CONFIG=%~dp0victory.toml"
rem (Over the user-wide VICTORY_CACHE_DIR of the other build: the two builds' caches stay apart.)
set "VICTORY_GAME_DIR=D:\Games\MyTitle"
set "VICTORY_CACHE_DIR=D:\whiplash-data\cache"
set "VICTORY_DATA_DIR=D:\whiplash-data\data"
cd /d "%~dp0"
if /i "%~1"=="preload" (
  "%~dp0target\release\whiplash-nvidia.exe" play "D:\Games\MyTitle\game.exe" --series-s --preload
) else (
  "%~dp0target\release\whiplash-nvidia.exe" play "D:\Games\MyTitle\game.exe" --series-s
)
pause
