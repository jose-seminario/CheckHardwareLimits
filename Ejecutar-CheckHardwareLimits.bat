@echo off
chcp 65001 >nul
title TECHMONSTER // Auditor de BIOS y Hardware (Solo Lectura)
cd /d "%~dp0"

:: Solicita elevacion UAC limpia para verificar Secure Boot y evitar bloqueos de ExecutionPolicy
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "try { Start-Process -FilePath '%~f0' -Verb RunAs } catch { exit 1 }" >nul 2>&1
    if %errorlevel% neq 0 (
        echo.
        echo [AVISO] No se otorgo permiso de Administrador. Ejecutando en modo usuario...
        powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Check-HardwareLimits.ps1"
        if %errorlevel% neq 0 (
            echo.
            echo [ERROR] El script termino con codigo %errorlevel%.
            pause
        )
    )
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Unblock-File -LiteralPath '%~dp0Check-HardwareLimits.ps1' -ErrorAction SilentlyContinue } catch {}"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Check-HardwareLimits.ps1"
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] El script termino con codigo %errorlevel%.
    pause
)
