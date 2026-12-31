@echo off
setlocal
cd /d "%~dp0"
python -B check_phone.py
pause
