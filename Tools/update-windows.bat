@echo off
setlocal enabledelayedexpansion
rem ============================================================================
rem Tools\update-windows.bat
rem Windows PC 向け driving-game 最新開発版 (develop) 取得スクリプト
rem ============================================================================

pushd "%~dp0\.." >nul 2>&1
if errorlevel 1 (
    echo [ERROR] Failed to move to repository root.
    pause
    exit /b 1
)

echo ============================================================
echo  driving-game Windows Updater (branch: develop)
echo  Directory: %CD%
echo ============================================================
echo.

where git >nul 2>&1
if errorlevel 1 (
    echo [ERROR] git command not found. Please install Git for Windows.
    popd
    pause
    exit /b 1
)

rem 未コミットの変更がある場合は安全のため中断
for /f "delims=" %%i in ('git status --porcelain') do (
    echo [WARNING] Uncommitted local changes detected in Windows working tree.
    echo           Please review with "git status" before updating.
    echo.
    git status --short
    echo.
    popd
    pause
    exit /b 1
)

echo [1/3] Fetching latest branches and tags from origin...
git fetch origin --tags
if errorlevel 1 (
    echo [ERROR] git fetch failed. Check network or GitHub authentication.
    popd
    pause
    exit /b 1
)

echo.
echo [2/3] Switching to / updating develop branch (fast-forward only)...
git show-ref --verify --quiet refs/heads/develop
if errorlevel 1 (
    git checkout -b develop origin/develop
) else (
    git checkout develop
    if errorlevel 1 (
        echo [ERROR] Failed to checkout develop.
        popd
        pause
        exit /b 1
    )
    git pull --ff-only origin develop
)
if errorlevel 1 (
    echo [ERROR] Failed to update develop branch. Please check "git status".
    popd
    pause
    exit /b 1
)

echo.
echo [3/3] Pulling Git LFS assets...
git lfs pull
if errorlevel 1 (
    echo [WARNING] git lfs pull returned an error. Ensure Git LFS is installed.
)

echo.
echo ============================================================
echo  Update complete! Current commit:
git log -1 --oneline
echo ============================================================
echo.
popd
pause
exit /b 0
