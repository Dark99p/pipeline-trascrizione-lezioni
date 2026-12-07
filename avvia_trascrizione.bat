@echo off
echo Impostazione policy di esecuzione...
powershell -Command "Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force" 2>nul

echo Chiusura di eventuali llama-server orfani (restano dopo un riavvio di Ollama e tengono ~9 GB di RAM)...
powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='llama-server.exe'\" | Where-Object { -not (Get-Process -Id $_.ParentProcessId -ErrorAction SilentlyContinue) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host ('  chiuso llama-server orfano PID ' + $_.ProcessId) }"

echo Avvio smistamento documenti (finestra separata)...
start "Smistamento documenti" "python" "C:\second-brain\scripts\smista_documenti.py"

echo Avvio trascrizione...
powershell -ExecutionPolicy Bypass -File "%~dp0trascrivi_e_organizza.ps1"

pause
