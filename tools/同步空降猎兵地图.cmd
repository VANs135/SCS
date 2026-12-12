@echo off
setlocal
python "%~dp0sync_fj_map.py" sync
if errorlevel 1 goto failed
python "%~dp0sync_fj_map.py" verify
if errorlevel 1 goto failed
echo FJ map ready. Start a new game to load it.
pause
exit /b 0
:failed
echo FJ sync failed. See the message above.
pause
exit /b 1
