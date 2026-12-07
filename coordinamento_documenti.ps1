# coordinamento_documenti.ps1
# Funzioni per far convivere trascrivi_e_organizza.ps1 con smista_documenti.py
# (C:\second-brain\scripts). Stesse regole di coordinamento.py e registro_fallimenti.py.

$LockDocumentoMaxMinuti = 90

# Lock valido = file presente, PID di un processo python ancora in esecuzione (Windows
# riusa i PID) e lock piu' giovane di 90 minuti.
# Un lock non valido viene solo ignorato: lo sovrascrive smista_documenti.py.
function Test-LockDocumentoValido {
    param([string]$LockPath)
    if (-not (Test-Path $LockPath)) { return $false }
    try {
        $righe   = @(Get-Content -Path $LockPath -Encoding UTF8 -ErrorAction Stop | Where-Object { $_.Trim() })
        $lockPid = [int]$righe[0]
        $inizio  = [datetime]::Parse($righe[1], [System.Globalization.CultureInfo]::InvariantCulture)
    } catch { return $false }
    $processo = Get-Process -Id $lockPid -ErrorAction SilentlyContinue
    $vivo     = ($null -ne $processo) -and ($processo.ProcessName -like "python*")
    $recente = ((Get-Date) - $inizio).TotalMinutes -lt $LockDocumentoMaxMinuti
    return ($vivo -and $recente)
}

# Gli audio hanno precedenza, ma un blocco documento gia' iniziato finisce sempre.
function Wait-DocumentoInCorso {
    param([string]$LockPath, [int]$IntervalloSecondi = 15)
    $avvisato = $false
    while (Test-LockDocumentoValido -LockPath $LockPath) {
        if (-not $avvisato) {
            Log-Info "Documento in elaborazione (smista_documenti.py): attendo che finisca il blocco in corso..."
            $avvisato = $true
        }
        Start-Sleep -Seconds $IntervalloSecondi
    }
    if ($avvisato) { Log-Ok "Blocco documento finito, riprendo con l'audio." }
}

# Aggiunge una riga al registro unico fallimenti.jsonl (UTF-8 senza BOM, solo in aggiunta).
function Add-Fallimento {
    param(
        [string]$RegistroPath, [string]$Fase, [string]$Motivo, [string]$File,
        [string]$Subject, [string]$Corso, [string]$TestoPronto = "", [string]$DataLezione = ""
    )
    $ora = Get-Date
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $riga = [ordered]@{
        id           = $ora.ToString("yyyyMMdd_HHmmss", $inv) + "_" + [System.IO.Path]::GetFileNameWithoutExtension($File)
        tipo         = "fallimento"
        quando       = $ora.ToString("yyyy-MM-dd'T'HH:mm:ss", $inv)
        origine      = "audio"
        file         = $File
        materia      = $Subject
        corso        = $Corso
        fase         = $Fase
        motivo       = $(if ($Motivo.Length -gt 300) { $Motivo.Substring(0, 300) } else { $Motivo })
        testo_pronto = $(if ($TestoPronto) { $TestoPronto } else { $null })
        data_lezione = $(if ($DataLezione) { $DataLezione } else { $null })
        blocco       = $null
        avanzamento  = $null
    }
    $json = $riga | ConvertTo-Json -Compress
    try {
        [System.IO.File]::AppendAllText($RegistroPath, $json + "`n", (New-Object System.Text.UTF8Encoding $false))
    } catch {
        Log-Warn "Impossibile scrivere nel registro fallimenti: $_"
    }
}
