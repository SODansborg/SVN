@echo off
REM ============================================================
REM  Open port 5000 for the VisualSVN API listener
REM  Run as Administrator on the SVN server
REM ============================================================

echo Opening port 9876 in Windows Firewall (inbound)...

netsh advfirewall firewall add rule ^
    name="VisualSVN API Port 9876" ^
    dir=in ^
    action=allow ^
    protocol=TCP ^
    localport=9876 ^
    remoteip=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,127.0.0.1 ^
    profile=domain,private ^
    description="Allow internal network access to VisualSVN Management API"

if %ERRORLEVEL% EQU 0 (
    echo.
    echo  Firewall rule added successfully.
    echo  Port 9876 is now open for internal network traffic only.
) else (
    echo.
    echo  ERROR: Failed to add firewall rule. Make sure you are running as Administrator.
)

echo.
echo  Test from this server:
echo    curl http://localhost:9876/api/health
echo.
pause
