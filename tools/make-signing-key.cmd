@echo off
REM Double-click: make (or reuse) Revline's permanent Android signing key, back it up,
REM put it into GitHub's secrets and, if you like, start the signed Android build.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make-signing-key.ps1"
echo.
pause
