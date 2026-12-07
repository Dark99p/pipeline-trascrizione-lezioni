# Avvia watcher e smistamento documenti solo se non sono già in esecuzione.
# Lanciato dall'attività pianificata "SecondBrain-Watcher" all'accesso e ogni mattina alle 7:50:
# il 10/10/2026 il watcher risultava chiuso senza che nessuno se ne accorgesse.
$cartella = Split-Path -Parent $MyInvocation.MyCommand.Path
$processi = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' or Name='python.exe' or Name='pythonw.exe'"
$watcher = $processi | Where-Object { $_.CommandLine -like '*trascrivi_e_organizza.ps1*' }
$smista = $processi | Where-Object { $_.CommandLine -like '*smista_documenti.py*' }
$log = Join-Path $cartella 'watcher.log'
$ora = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

if (-not $watcher) {
    Add-Content -Path $log -Value "$ora  [AVVIO]   Watcher spento: riavviato da avvia_se_spento.ps1" -Encoding UTF8
    # avvia_trascrizione.bat avvia anche lo smistamento documenti
    Start-Process -FilePath (Join-Path $cartella 'avvia_trascrizione.bat') -WorkingDirectory $cartella
} elseif (-not $smista) {
    Add-Content -Path $log -Value "$ora  [AVVIO]   Smistamento documenti spento: riavviato da avvia_se_spento.ps1" -Encoding UTF8
    Start-Process -FilePath 'python' `
        -ArgumentList '"C:\second-brain\scripts\smista_documenti.py"' -WorkingDirectory 'C:\second-brain\scripts'
}
