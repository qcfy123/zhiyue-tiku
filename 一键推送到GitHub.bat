@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
set "PS1="
for %%f in ("%~dp0*.ps1") do set "PS1=%%~ff"
if not defined PS1 (
  echo [X] No .ps1 found in this folder.
  pause
  exit /b 1
)
echo Running: %PS1%
echo.
powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" echo [X] PowerShell exited with code %RC% - read the message above.
if "%RC%"=="0" echo [OK] Done.
pause
