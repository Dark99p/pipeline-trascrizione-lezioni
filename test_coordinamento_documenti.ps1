# Test per coordinamento_documenti.ps1 — eseguire con:
# powershell -NoProfile -ExecutionPolicy Bypass -File test_coordinamento_documenti.ps1
$ErrorActionPreference = "Stop"
function Log-Info { param($m) }
function Log-Ok   { param($m) }
function Log-Warn { param($m) Write-Host "WARN $m" }
. (Join-Path $PSScriptRoot "coordinamento_documenti.ps1")

function Assert-Vero { param($Condizione, $Messaggio) if (-not $Condizione) { throw "FALLITO: $Messaggio" } }

$tmp = Join-Path $env:TEMP ("test_coord_" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$lock = Join-Path $tmp "documento_in_corso.lock"
$adesso = (Get-Date).ToString("s")

Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "lock assente = non valido"
# Il lock lo scrive smista_documenti.py: serve un processo python vivo
$python = Start-Process -FilePath "python" `
    -ArgumentList "-c", "import time; time.sleep(60)" -PassThru -WindowStyle Hidden
Set-Content -Path $lock -Value "$($python.Id)`n$adesso" -Encoding ASCII
Assert-Vero (Test-LockDocumentoValido -LockPath $lock) "lock di un processo python vivo = valido"
Set-Content -Path $lock -Value "999999`n$adesso" -Encoding ASCII
Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "PID morto = non valido"
Set-Content -Path $lock -Value "$($python.Id)`n$((Get-Date).AddMinutes(-120).ToString('s'))" -Encoding ASCII
Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "lock di 120 minuti fa = non valido"
Stop-Process -Id $python.Id -Force -ErrorAction SilentlyContinue  # pulizia: puo' essere gia' terminato
Set-Content -Path $lock -Value "$PID`n$adesso" -Encoding ASCII
Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "PID vivo ma non python (powershell) = non valido"
Set-Content -Path $lock -Value "4`n$adesso" -Encoding ASCII
Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "PID riusato da un processo non Python = non valido"
Set-Content -Path $lock -Value "spazzatura" -Encoding ASCII
Assert-Vero (-not (Test-LockDocumentoValido -LockPath $lock)) "lock illeggibile = non valido"

$inizio = Get-Date
Wait-DocumentoInCorso -LockPath $lock
Assert-Vero (((Get-Date) - $inizio).TotalSeconds -lt 2) "nessuna attesa con lock non valido"

$registro = Join-Path $tmp "fallimenti.jsonl"
Add-Fallimento -RegistroPath $registro -Fase "atomizer" -Motivo "AttributeError: è | rotto" `
    -File "C:\x\Logica_matematica_2026_10_01.m4a" -Subject "Logica_matematica" -Corso "Logica_matematica" `
    -TestoPronto "C:\x\Logica_matematica_2026_10_01.md" -DataLezione "2026-10-01"
Add-Fallimento -RegistroPath $registro -Fase "whisper" -Motivo "Whisper non ha creato il .txt" `
    -File "C:\x\failed\Matematica_2026_10_02.m4a" -Subject "Matematica" -Corso "Matematica"
$righe = @(Get-Content -Path $registro -Encoding UTF8)
Assert-Vero ($righe.Count -eq 2) "due righe nel registro"
$prima = $righe[0] | ConvertFrom-Json
Assert-Vero ($prima.fase -eq "atomizer" -and $prima.origine -eq "audio" -and $prima.tipo -eq "fallimento") "campi base"
Assert-Vero ($prima.motivo -eq "AttributeError: è | rotto") "motivo con accenti"
Assert-Vero ($prima.data_lezione -eq "2026-10-01") "data lezione"
$seconda = $righe[1] | ConvertFrom-Json
Assert-Vero ($null -eq $seconda.testo_pronto) "testo_pronto null se non passato"
$byte = [System.IO.File]::ReadAllBytes($registro)
Assert-Vero ($byte[0] -ne 0xEF) "registro senza BOM"

# Lo script audio deve funzionare anche se coordinamento_documenti.ps1 manca
$righeScript = Get-Content -Path (Join-Path $PSScriptRoot "trascrivi_e_organizza.ps1")
$inizioBlocco = [array]::IndexOf($righeScript, "# Convivenza con smista_documenti.py (lock + registro fallimenti unico)")
Assert-Vero ($inizioBlocco -ge 0) "blocco di convivenza trovato nello script audio"
$fineBlocco = $inizioBlocco
while ($fineBlocco + 1 -lt $righeScript.Count -and $righeScript[$fineBlocco + 1].Trim()) { $fineBlocco++ }
$senzaHelper = Join-Path $tmp "senza_helper"
New-Item -ItemType Directory -Path $senzaHelper | Out-Null
$prova = @('$ErrorActionPreference = "Stop"', '$RootDir = Join-Path $PSScriptRoot "registrazioni"') +
         $righeScript[$inizioBlocco..$fineBlocco] +
         @('Wait-DocumentoInCorso -LockPath (Join-Path $PSScriptRoot "x.lock")',
           'Add-Fallimento -RegistroPath $RegistroFallimenti -Fase "whisper" -Motivo "m" -File "a.m4a" -Subject "S" -Corso "S"',
           'Write-Output "VIVO"')
Set-Content -Path (Join-Path $senzaHelper "prova.ps1") -Value $prova -Encoding ASCII
$ErrorActionPreference = "Continue"
$uscita = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $senzaHelper "prova.ps1") 2>&1 | Out-String
$ErrorActionPreference = "Stop"
Assert-Vero ($uscita -match "VIVO") "script audio senza coordinamento_documenti.ps1 continua a funzionare: $uscita"

Remove-Item -Path $tmp -Recurse -Force
Write-Host "OK — test coordinamento_documenti.ps1 passati."
