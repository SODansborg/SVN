@echo off
REM ============================================================
REM  VisualSVN API — Task Scheduler installer
REM  No third-party tools needed. Run as Administrator.
REM ============================================================

SET TASK_NAME=VisualSVN-API
SET XML_FILE=D:\svn-api\VisualSVN-API.xml
SET LOG_DIR=D:\svn-api\logs

echo.
echo  [1/4] Creating log directory...
if not exist "%LOG_DIR%" (
    mkdir "%LOG_DIR%"
    echo        Created: %LOG_DIR%
) else (
    echo        Already exists: %LOG_DIR%
)

echo.
echo  [2/4] Removing old task if it exists...
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1
echo        Done.

echo.
echo  [3/4] Registering scheduled task from XML...
schtasks /Create /XML "%XML_FILE%" /TN "%TASK_NAME%"
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo  ERROR: Task registration failed. Make sure you are running as Administrator.
    pause
    exit /b 1
)

echo.
echo  [4/4] Starting the task now...
schtasks /Run /TN "%TASK_NAME%"
if %ERRORLEVEL% NEQ 0 (
    echo  WARNING: Could not start task immediately. It will start on next reboot.
) else (
    echo        Task started successfully.
)

echo.
echo  ============================================================
echo   Setup complete!
echo  ============================================================
echo   Task name  : %TASK_NAME%
echo   Runs as    : SYSTEM (Administrator level)
echo   Trigger    : At system startup (auto-restart on crash)
echo   Log dir    : %LOG_DIR%
echo.
echo   Useful commands:
echo     Check status : schtasks /Query /TN "%TASK_NAME%" /FO LIST
echo     Stop API     : schtasks /End   /TN "%TASK_NAME%"
echo     Start API    : schtasks /Run   /TN "%TASK_NAME%"
echo     Remove task  : schtasks /Delete /TN "%TASK_NAME%" /F
echo.
echo   Test the API (from server):
echo     curl http://localhost:5000/api/health
echo  ============================================================
echo.
pause
