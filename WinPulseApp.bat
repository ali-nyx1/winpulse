@echo off
chcp 65001 >nul
title WinPulse
cd /d "%~dp0"

rem Masaustu uygulamasini baslatir (konsol penceresi gizlenir).
start "" /min powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0WinPulseApp.ps1"
