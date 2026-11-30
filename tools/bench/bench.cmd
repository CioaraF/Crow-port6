@echo off
rem Started by the bench scripts (common.ps1, Start-Bench), not by hand: runs CROW_BENCH_EXE on
rem CROW_BENCH_GAME with the folders the script set (VICTORY_HOME, VICTORY_CACHE_DIR,
rem VICTORY_DATA_DIR), Series S, no warm-up restart. Extra arguments go to `play`.
rem The console's output is kept in %VICTORY_HOME%\console-last.txt: what the launcher and a
rem crash print goes there, not to the log.
"%CROW_BENCH_EXE%" play "%CROW_BENCH_GAME%" --series-s --set VICTORY_WARMUP_RESTART=0 %* > "%VICTORY_HOME%\console-last.txt" 2>&1
