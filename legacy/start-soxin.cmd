@echo off
setlocal
set "SOXIN_BASH="
set "SOXIN_MODE=%~1"

if /i "%SOXIN_MODE%"=="discord" (
  set "SOXIN_MODE=discord"
  goto launch
)
if /i "%SOXIN_MODE%"=="app" (
  set "SOXIN_MODE=app"
  goto launch
)
if not "%SOXIN_MODE%"=="" (
  echo Usage: start-soxin.cmd [discord ^| app]
  exit /b 2
)

echo [D] Discord
echo [A] Dashboard
choice /c DA /n /m "Choose a SoXin mode [D/A]: "
if errorlevel 3 exit /b 1
if errorlevel 2 (
  set "SOXIN_MODE=app"
) else if errorlevel 1 (
  set "SOXIN_MODE=discord"
) else (
  exit /b 1
)

:launch

for /f "delims=" %%G in ('where git.exe 2^>nul') do if not defined SOXIN_BASH (
  if exist "%%~dpG..\bin\bash.exe" set "SOXIN_BASH=%%~dpG..\bin\bash.exe"
)
if not defined SOXIN_BASH if exist "%ProgramFiles%\Git\bin\bash.exe" set "SOXIN_BASH=%ProgramFiles%\Git\bin\bash.exe"
if not defined SOXIN_BASH if exist "%LocalAppData%\Programs\Git\bin\bash.exe" set "SOXIN_BASH=%LocalAppData%\Programs\Git\bin\bash.exe"
if not defined SOXIN_BASH (
  echo SoXin requires Git for Windows for this launcher. From the project directory, run npm ci, then npm run discord for Discord or npm run build followed by npm start for Dashboard.
  pause
  exit /b 1
)

pushd "%~dp0" || exit /b 1
"%SOXIN_BASH%" ./start-soxin.command "%SOXIN_MODE%"
set "SOXIN_EXIT=%ERRORLEVEL%"
popd
if not "%SOXIN_EXIT%"=="0" pause
exit /b %SOXIN_EXIT%
