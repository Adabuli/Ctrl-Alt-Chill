@echo off
rem 测试模式：5 秒后弹出提醒，休息 30 秒
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0CtrlAltChill.ps1" -Test
