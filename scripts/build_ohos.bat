@echo off
setlocal
set "BASH_EXE=%ProgramFiles%\Git\bin\bash.exe"
if not exist "%BASH_EXE%" set "BASH_EXE=%ProgramW6432%\Git\bin\bash.exe"
if not exist "%BASH_EXE%" (
    echo Git Bash was not found. Install Git for Windows or add Git Bash to PATH.
    pause
    exit /b 1
)
"%BASH_EXE%" "%~dp0build_ohos.sh" %*
set "BUILD_EXIT_CODE=%ERRORLEVEL%"
if "%~1"=="" pause
exit /b %BUILD_EXIT_CODE%
