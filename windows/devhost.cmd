@echo off
rem Lanciatore: permette di scrivere "devhost ..." da cmd e PowerShell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0devhost.ps1" %*
