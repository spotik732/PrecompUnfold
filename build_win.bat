@echo off
setlocal enabledelayedexpansion

REM Native Windows (x64) build script for PrecompUnfold.aex using Visual Studio MSVC (x64 Native Tools Command Prompt)

set "PROJ_DIR=%~dp0"
if "%PROJ_DIR:~-1%"=="\" set "PROJ_DIR=%PROJ_DIR:~0,-1%"

if "%AE_SDK_DIR%"=="" (
    set "AE_SDK_DIR=%USERPROFILE%\Developer\AfterEffectsSDK\Examples"
)

if not exist "%AE_SDK_DIR%\Headers\AE_GeneralPlug.h" (
    echo ERROR: Adobe After Effects SDK not found at "%AE_SDK_DIR%".
    echo Set AE_SDK_DIR to your AfterEffectsSDK\Examples folder and run from x64 Native Tools Command Prompt.
    exit /b 1
)

set "BUILD_DIR=%PROJ_DIR%\build_win"
if exist "%BUILD_DIR%" rmdir /s /q "%BUILD_DIR%"
mkdir "%BUILD_DIR%"

echo [1/4] Generating Windows PiPL resource and embedded ExtendScript header...
python "%PROJ_DIR%\scripts\gen_win_assets.py" ^
    --jsx "%PROJ_DIR%\scripts\precomp_unfold_core.jsx" ^
    --out-dir "%BUILD_DIR%"
if errorlevel 1 exit /b 1

echo [2/4] Compiling Windows resource (.rc -> .res)...
rc /nologo /I "%BUILD_DIR%" /I "%PROJ_DIR%\src" /fo "%BUILD_DIR%\PrecompUnfold_Win.res" "%PROJ_DIR%\src\PrecompUnfold_Win.rc"
if errorlevel 1 exit /b 1

echo [3/4] Compiling and linking PrecompUnfold.aex (MSVC x64)...
cl /nologo /LD /O2 /MT /EHsc /std:c++17 ^
    /D MSWindows /D WIN32 /D _WIN32 /D _WINDOWS /D WIN_ENV=1 /D NDEBUG ^
    /I "%BUILD_DIR%" ^
    /I "%AE_SDK_DIR%\Headers" ^
    /I "%AE_SDK_DIR%\Headers\SP" ^
    /I "%AE_SDK_DIR%\Headers\Win" ^
    /I "%AE_SDK_DIR%\Util" ^
    /I "%AE_SDK_DIR%\Resources" ^
    "%PROJ_DIR%\src\PrecompUnfold_Win.cpp" ^
    "%AE_SDK_DIR%\Util\AEGP_SuiteHandler.cpp" ^
    "%AE_SDK_DIR%\Util\MissingSuiteError.cpp" ^
    "%BUILD_DIR%\PrecompUnfold_Win.res" ^
    /Fo"%BUILD_DIR%\\" ^
    /Fe"%BUILD_DIR%\PrecompUnfold.aex" ^
    /link /DEF:"%PROJ_DIR%\src\PrecompUnfold_Win.def" user32.lib kernel32.lib
if errorlevel 1 exit /b 1

echo [4/4] Done: "%BUILD_DIR%\PrecompUnfold.aex"
echo To install, run PowerShell as Administrator: .\scripts\install.ps1
endlocal
