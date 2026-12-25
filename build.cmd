@echo off
rem Build the ExifTool installer packages and publish them to GitHub.
rem
rem   build.cmd            build, then publish a release to obetz/ExifTool_Installer
rem   build.cmd -NoPublish build only
rem   build.cmd -Force     replace the assets of an existing release
rem
rem Publishing needs the user environment variable EXIFTOOL_RELEASE_TOKEN
rem (fine-grained token for this repository only, Contents: read and write).

cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_release.ps1" -Repo obetz/ExifTool_Installer %*
set "RC=%ERRORLEVEL%"
echo.
echo build_release.ps1 finished with exit code %RC%
pause
exit /b %RC%
