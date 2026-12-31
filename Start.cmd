@echo off
cd /d "%~dp0"
python -B h6link.py
if errorlevel 1 pause
