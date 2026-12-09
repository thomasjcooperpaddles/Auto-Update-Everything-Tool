@echo off
rem Start-AutoUpdate.cmd - launcher (roadmap P0.3).
rem Starts Windows PowerShell 5.1 by FULL path (so a PS 7 or another
rem powershell.exe on PATH is never picked up), with -ExecutionPolicy Bypass
rem for this process only, and -File so the script's exit code (0-5) is
rem passed through. "%~dp0AutoUpdate.ps1" is safe: the trailing backslash of
rem %~dp0 is followed by a letter, not by the closing quote.
rem Elevation is done inside AutoUpdate.ps1, not here.
rem Usage: Start-AutoUpdate.cmd [-Audit ^| -Auto] [-DevMode]
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0AutoUpdate.ps1" %*
exit /b %ERRORLEVEL%
