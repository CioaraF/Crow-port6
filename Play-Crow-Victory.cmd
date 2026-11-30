@echo off
rem Crow-victory launcher: Series S profile (1080p output, FSR); F1 in the game changes the rest.
rem   Play-Crow-Victory.cmd            play
rem   Play-Crow-Victory.cmd preload    make every shader and pipeline first (long; once per new build)
rem
rem Your paths go in crow-victory.local.cmd beside this file (git-ignored), for example:
rem   set "CROW_GAME_EXE=D:\Games\MyTitle\game.exe"
rem   set "CROW_DATA_ROOT=D:\crow-victory-data"
rem CROW_DATA_ROOT holds settings and logs (home), shader and pipeline caches (cache) and saves
rem (data). Default: crow-victory-data beside the repository folder. Keep it outside the repository.
setlocal
cd /d "%~dp0"
if exist "%~dp0crow-victory.local.cmd" call "%~dp0crow-victory.local.cmd"
if not defined CROW_GAME_EXE (
  echo Set CROW_GAME_EXE to the title's executable in "%~dp0crow-victory.local.cmd", for example:
  echo   set "CROW_GAME_EXE=D:\Games\MyTitle\game.exe"
  pause
  exit /b 1
)
if not defined CROW_DATA_ROOT for %%I in ("%~dp0..\crow-victory-data") do set "CROW_DATA_ROOT=%%~fI"
for %%I in ("%CROW_GAME_EXE%\..") do set "VICTORY_GAME_DIR=%%~fI"
set "VICTORY_HOME=%CROW_DATA_ROOT%\home"
set "VICTORY_CACHE_DIR=%CROW_DATA_ROOT%\cache"
set "VICTORY_DATA_DIR=%CROW_DATA_ROOT%\data"
if exist "%~dp0victory.toml" set "VICTORY_CONFIG=%~dp0victory.toml"
set "EXE=%~dp0target\release\crow-victory.exe"
if not exist "%EXE%" (
  echo No build yet: run  cargo build --release --locked --bin crow-victory
  pause
  exit /b 1
)
if /i "%~1"=="preload" (
  "%EXE%" play "%CROW_GAME_EXE%" --series-s --preload
) else (
  "%EXE%" play "%CROW_GAME_EXE%" --series-s
)
pause
