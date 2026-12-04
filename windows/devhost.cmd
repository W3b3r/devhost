@echo off
rem Launcher: lets you type "devhost ..." in cmd and PowerShell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0devhost.ps1" %*
