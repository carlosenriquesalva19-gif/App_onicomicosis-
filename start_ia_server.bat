@echo off
title OnyCare-IA Servidor YOLOv8
cd /d "%~dp0OnyCare-IA"
echo ==================================================
echo Iniciando Servidor de IA (OnyCare-IA YOLOv8)
echo ==================================================

if exist venv\Scripts\python.exe (
    venv\Scripts\python.exe app.py
) else (
    python app.py
)
pause
