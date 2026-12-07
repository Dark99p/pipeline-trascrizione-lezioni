# trascrivi_e_organizza.ps1 - versione DEBUG completo

param(
    [string]$RootDir     = "C:\second-brain\corsi\registrazioni_da_trascrivere",
    [string]$WhisperExe  = "whisper",
    # "faster" = faster-whisper (stesso modello, ~4.7x piu' veloce); "openai" = whisper.exe come prima
    [ValidateSet("faster", "openai")]
    [string]$WhisperEngine = "faster",
    [string]$PythonExe   = "python",
    [string]$OllamaUrl   = "http://localhost:11434",
    # Dispense: qwen3.5:9b (A/B del 9/10/2026: fedele e corregge i nomi; qwen2.5 copiava gli errori di Whisper).
    # Note atomiche: qwen2.5, a parita' di qualita' su una dispensa pulita e' 2,5x piu' veloce e regge lo schema JSON.
    # Servono in Ollama OLLAMA_FLASH_ATTENTION=1 e OLLAMA_KV_CACHE_TYPE=q8_0, altrimenti qwen3.5 con 3 slot esce dalla GPU.
    [string]$OllamaModel   = "qwen3.5:9b",
    [string]$AtomizerModel = "qwen2.5:7b-instruct",
    [string]$Model       = "large-v3-turbo",
    [string]$Language    = "it",
    [string]$Device      = "cuda",
    [int]$CheckInterval  = 5,
    [int]$StableFor      = 60,
    [int]$QuietSeconds   = 30,
    [int]$NumCtx         = 8192,
    [int]$ParallelChunks = 3,
    [int]$ChunkWords     = 400,
    # Bassa: il modello deve ricostruire il parlato, non inventare
    [double]$Temperature = 0.2,
    [int]$NumPredict     = 1500,
    [int]$ContextWords   = 40,
    [string]$VaultPath      = "C:\second-brain\vault",
    [string]$ScriptsRoot    = "C:\second-brain\scripts"
)

$PdfScriptPath  = Join-Path $PSScriptRoot "genera_pdf.py"
$WhisperScript  = Join-Path $PSScriptRoot "trascrivi_whisper.py"
$DebugDir       = Join-Path $PSScriptRoot "debug_log"
$AtomizerScript = Join-Path $ScriptsRoot "atomizer.py"
$NotionScript   = Join-Path $ScriptsRoot "notion_lezioni.py"
$LogFile       = Join-Path $PSScriptRoot "watcher.log"
# Istruzioni per Ollama (in inglese, output in italiano) e glossari per materia (glossari\<Materia>.txt)
$PromptDispensaPath = Join-Path $PSScriptRoot "prompt_dispensa.txt"
$GlossariDir        = Join-Path $PSScriptRoot "glossari"

# Convivenza con smista_documenti.py (lock + registro fallimenti unico)
$CorsiDir           = Split-Path $RootDir -Parent
$LockDocumento      = Join-Path $CorsiDir "documento_in_corso.lock"
$RegistroFallimenti = Join-Path $CorsiDir "fallimenti.jsonl"
$HelperDocumenti    = Join-Path $PSScriptRoot "coordinamento_documenti.ps1"
if (Test-Path $HelperDocumenti) {
    . $HelperDocumenti
} else {
    # Senza l'helper l'audio funziona come prima: nessuna attesa del lock, nessun registro
    Write-Host "[WARN] coordinamento_documenti.ps1 non trovato: niente coordinamento con i documenti." -ForegroundColor Yellow
    function Wait-DocumentoInCorso { param([string]$LockPath) }
    function Add-Fallimento { param([string]$RegistroPath, [string]$Fase, [string]$Motivo, [string]$File, [string]$Subject, [string]$Corso, [string]$TestoPronto = "", [string]$DataLezione = "") }
}

# Il corso nel vault ha lo stesso nome della cartella materia, come i prompt
# (C:\second-brain\scripts\prompts\<Materia>.txt) e i glossari (glossari\<Materia>.txt).
# La vecchia mappa Filosofia_politica -> FilosofiaPolitica e' stata tolta l'8/10/2026.

# Log e file di debug: watcher.log ruota oltre 1 MB, i file di debug_log oltre 30 giorni vengono cancellati
$LogMaxByte       = 1MB
$DebugGiorniTenuti = 30

function Write-LogFile {
    # Apertura condivisa (un lettore come tail non blocca la scrittura), 3 tentativi, poi file di riserva:
    # il 9/10/2026 un tail rimasto aperto ha fatto perdere in silenzio tutto il log di una lezione.
    param([string]$Line)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Line + "`r`n")
    foreach ($percorso in @($LogFile, $LogFile, $LogFile, "$LogFile.riserva")) {
        try {
            $fs = [System.IO.File]::Open($percorso, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write,
                                          [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
            try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
            return
        } catch { Start-Sleep -Milliseconds 200 }
    }
}

function Log-Info    { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [INFO]    $msg"; Write-Host $l -ForegroundColor Cyan; Write-LogFile $l }
function Log-Ok      { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [OK]      $msg"; Write-Host $l -ForegroundColor Green; Write-LogFile $l }
function Log-Warn    { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [WARN]    $msg"; Write-Host $l -ForegroundColor Yellow; Write-LogFile $l }
function Log-Error   { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [ERRORE]  $msg"; Write-Host $l -ForegroundColor Red; Write-LogFile $l }
function Log-Watch   { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [ASCOLTO] $msg"; Write-Host $l -ForegroundColor Magenta; Write-LogFile $l }
function Log-Ai       { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [OLLAMA]  $msg"; Write-Host $l -ForegroundColor Blue; Write-LogFile $l }
function Log-Debug   { param($msg) $l = "$(Get-Date -Format HH:mm:ss)  [DEBUG]   $msg"; Write-Host $l -ForegroundColor DarkYellow; Write-LogFile $l }
function Log-Section { param($msg) Write-Host ""; $l = "$(Get-Date -Format HH:mm:ss)  === $msg ==="; Write-Host $l -ForegroundColor White; Write-LogFile ""; Write-LogFile $l }

function Write-DebugFile {
    param([string]$Name, [string]$Content)
    New-Item -ItemType Directory -Path $DebugDir -Force | Out-Null
    $path = Join-Path $DebugDir $Name
    $Content | Set-Content -Path $path -Encoding UTF8
    Log-Debug "Debug salvato: $path"
}

$AudioExtensions = @(".mp3", ".wav", ".m4a", ".ogg", ".flac", ".mp4")

function Get-Subject {
    param([string]$Stem)
    $m = [regex]::Match($Stem, "^(.*?)_(\d)")
    if ($m.Success) { return $m.Groups[1].Value }
    if ([regex]::Match($Stem, "^(\d)").Success) { return "sconosciuto" }
    return $Stem
}

function Test-FileLibero {
    # Un file ancora in copia e' tenuto aperto da chi lo scrive: l'apertura esclusiva fallisce
    param([string]$FilePath)
    try {
        $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
        $fs.Close()
        return $true
    } catch { return $false }
}

function Wait-UntilStable {
    # Pronto quando: apribile in esclusiva + dimensione invariata tra due controlli +
    # (non modificato da QuietSeconds  oppure  dimensione ferma da StableFor).
    # Un file copiato da tempo parte dopo un solo controllo (~CheckInterval s)
    # invece di aspettare sempre StableFor.
    param([string]$FilePath)
    Log-Info "Attendo stabilita: $(Split-Path $FilePath -Leaf)"
    $sf = 0; $ls = -1
    while ($true) {
        if (-not (Test-Path $FilePath)) { Log-Warn "File scomparso."; return $false }
        $item = Get-Item $FilePath
        $sz = $item.Length
        if ($sz -eq $ls -and $sz -gt 0) { $sf += $CheckInterval } else { $sf = 0; $ls = $sz }
        if ($sf -gt 0 -and (Test-FileLibero $FilePath)) {
            $quiete = ((Get-Date) - $item.LastWriteTime).TotalSeconds
            if ($quiete -ge $QuietSeconds -or $sf -ge $StableFor) { break }
        }
        Start-Sleep -Seconds $CheckInterval
    }
    Log-Ok "Stabile: $(Split-Path $FilePath -Leaf) ($ls byte)"
    return $true
}

function Move-SafeFile {
    param([string]$Source, [string]$Destination)
    if (Test-Path $Destination) {
        $ts = Get-Date -Format "yyyyMMdd_HHmmss"
        $it = Get-Item $Destination
        $Destination = Join-Path $it.DirectoryName ($it.BaseName + "_$ts" + $it.Extension)
        Log-Warn "Rinominato: $(Split-Path $Destination -Leaf)"
    }
    Move-Item -Path $Source -Destination $Destination -Force
    return $Destination
}

# Tiene solo alfabeto latino con accenti, punteggiatura tipografica, lettere
# greche e simboli matematici; rimuove il resto (es. ideogrammi cinesi che il
# modello a volte inserisce). Stesso insieme usato in genera_pdf.py e atomizer.py.
function Remove-NonItalianChars {
    param([string]$Text)
    if ($null -eq $Text) { return $null }
    $clean = $Text -replace '[^\t\n\r\x20-\x7E\u00A0-\u017F\u0300-\u036F\u0391-\u03C9\u2010-\u2027\u2030-\u205E\u2190-\u21FF\u2200-\u22FF\u27E8\u27E9]', ''
    $removed = $Text.Length - $clean.Length
    if ($removed -gt 0) { Log-Warn "Rimossi $removed caratteri non italiani dalla risposta di Ollama." }
    return $clean
}

function Get-Glossario {
    # Glossario della sola materia della lezione (glossari\<Materia>.txt); "" se non esiste.
    # La riga "PER WHISPER:" serve a Whisper, non a Ollama.
    param([string]$Subject)
    $file = Get-ChildItem -Path $GlossariDir -Filter "*.txt" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -ieq $Subject } | Select-Object -First 1
    if (-not $file) { return "" }
    $righe = [System.IO.File]::ReadAllLines($file.FullName, [System.Text.Encoding]::UTF8)
    return (($righe | Where-Object { $_.Trim() -and -not $_.StartsWith("PER WHISPER:") }) -join "`n")
}

function Split-InChunk {
    # Pezzi da ~ChunkWords parole tagliati a fine frase; una frase oltre 2x ChunkWords
    # (parlato senza punteggiatura) viene tagliata a parole come prima.
    param([string]$Text)
    $frasi = [regex]::Split(($Text -replace "\s+", " ").Trim(), '(?<=[.!?])\s+')
    $chunks = New-Object System.Collections.Generic.List[string]
    $corrente = New-Object System.Collections.Generic.List[string]
    $n = 0
    foreach ($frase in $frasi) {
        $parole = @($frase -split " " | Where-Object { $_ })
        if ($parole.Count -gt $ChunkWords * 2) {
            # Un pezzo corrente corto si unisce alla frase lunga invece di restare da solo
            if ($n -gt 0 -and $n -lt $ChunkWords / 2) { $parole = @(($corrente -join " ") -split " ") + $parole }
            elseif ($n -gt 0) { $chunks.Add(($corrente -join " ")) }
            $corrente.Clear(); $n = 0
            # Parti uguali invece di 400+400+resto: niente chunk da poche parole
            $nParti = [Math]::Ceiling($parole.Count / $ChunkWords)
            $dim = [Math]::Ceiling($parole.Count / $nParti)
            for ($i = 0; $i -lt $parole.Count; $i += $dim) {
                $end = [Math]::Min($i + $dim - 1, $parole.Count - 1)
                $chunks.Add(($parole[$i..$end] -join " "))
            }
            continue
        }
        if ($n -gt 0 -and $n + $parole.Count -gt $ChunkWords) { $chunks.Add(($corrente -join " ")); $corrente.Clear(); $n = 0 }
        $corrente.Add($frase); $n += $parole.Count
    }
    if ($n -gt 0) { $chunks.Add(($corrente -join " ")) }
    return ,$chunks.ToArray()
}

function Optimize-Titoli {
    # I chunk elaborati in parallelo non vedono i titoli l'uno dell'altro e qwen3.5 ne mette quasi
    # uno per chunk (34 titoli in 7.700 parole il 9/10/2026). Un titolo "## " resta solo se:
    # non e' gia' stato usato, non ripete la parte prima dei ":" del titolo precedente,
    # non condivide almeno 2 parole significative (prime 5 lettere), e meta' o piu', con il precedente,
    # e arriva dopo almeno $MinParoleTraTitoli parole dal titolo precedente.
    param([string]$Testo, [int]$MinParoleTraTitoli = 250)
    $significative = {
        param([string]$t)
        @(($t -replace "[^\p{L}\s]", ' ') -split '\s+' | Where-Object { $_.Length -gt 3 -and $_ -notin 'della','delle','dello','degli','sulla','nella','secondo','come','oltre','loro','alla' } |
          ForEach-Object { if ($_.Length -gt 5) { $_.Substring(0, 5) } else { $_ } } | Select-Object -Unique)
    }
    $righe = $Testo -split "`r?`n"
    $usati = @{}; $precedente = $null; $parole = $MinParoleTraTitoli
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($r in $righe) {
        if ($r -match '^##\s+(.+?)\s*$') {
            $titolo = $Matches[1].Trim()
            $chiave = ($titolo -replace '[\*_"«»]', '').ToLower()
            $radice = ($chiave -split ':')[0].Trim()
            $radicePrec = if ($precedente) { ($precedente -split ':')[0].Trim() } else { $null }
            $simile = $false
            if ($precedente) {
                $a = & $significative $chiave; $b = & $significative $precedente
                $minimo = [Math]::Min($a.Count, $b.Count)
                $comuni = @($a | Where-Object { $_ -in $b }).Count
                if ($minimo -gt 0) { $simile = $comuni -ge 2 -and ($comuni / $minimo) -ge 0.5 }
            }
            if ($usati.ContainsKey($chiave) -or ($radicePrec -and $radice -eq $radicePrec) -or $simile -or $parole -lt $MinParoleTraTitoli) {
                continue
            }
            $usati[$chiave] = $true; $precedente = $chiave; $parole = 0
            $out.Add($r)
            continue
        }
        $parole += @($r -split '\s+' | Where-Object { $_ }).Count
        $out.Add($r)
    }
    return (($out -join "`n") -replace "(`n){3,}", "`n`n")
}

function New-OllamaBody {
    # Istruzioni (inglese) come messaggio di sistema; materia, glossario, contesto e
    # trascrizione nel messaggio utente. L'output resta in italiano.
    param([string]$TextChunk, [int]$ChunkIndex, [int]$TotalChunks, [string]$Subject,
          [string]$Glossario, [string]$UltimoTitolo, [string]$CodaPrecedente)

    $sistema = [System.IO.File]::ReadAllText($PromptDispensaPath, [System.Text.Encoding]::UTF8)
    $titolo  = if ($UltimoTitolo) { $UltimoTitolo } else { "nessuno (inizio della lezione)" }
    $coda    = if ($CodaPrecedente) { "...$CodaPrecedente" } else { "nessuno (primo frammento)" }
    $gloss   = if ($Glossario) { $Glossario } else { "nessuno" }
    $utente  = "MATERIA: $($Subject -replace '_', ' ')`n" +
               "GLOSSARIO (grafie corrette di termini e nomi che possono comparire):`n$gloss`n`n" +
               "CONTESTO (solo per orientarti, non riscriverlo):`n" +
               "- ultimo titolo usato: `"$titolo`"`n" +
               "- fine del frammento precedente: `"$coda`"`n`n" +
               "FRAMMENTO $ChunkIndex DI ${TotalChunks}:`n<trascrizione>`n$TextChunk`n</trascrizione>"

    # num_ctx esplicito e uguale ad atomizer.py: un valore diverso fa ricaricare il modello
    $richiesta = @{
        model    = $OllamaModel
        stream   = $false
        messages = @(
            @{ role = "system"; content = $sistema },
            @{ role = "user";   content = $utente }
        )
        options  = @{ num_ctx = $NumCtx; temperature = $Temperature; top_p = 0.9; num_predict = $NumPredict }
    }
    # Modelli con "ragionamento" (qwen3*...): senza think=false scrivono prima il ragionamento
    if ($OllamaModel -match 'qwen3|deepseek-r1|gpt-oss|magistral') { $richiesta.think = $false }
    $body = $richiesta | ConvertTo-Json -Depth 5 -Compress

    # DEBUG 1: salva il body inviato a Ollama
    Write-DebugFile "01_ollama_request_chunk${ChunkIndex}.txt" $body
    return $body
}

# Ollama ha OLLAMA_NUM_PARALLEL=3 slot: i chunk partono a gruppi di $ParallelChunks.
# Misurato su RTX 3060: 6 chunk in 88 s uno alla volta, 32 s tre alla volta.
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::DefaultConnectionLimit = 16
$OllamaHttp = New-Object System.Net.Http.HttpClient
$OllamaHttp.Timeout = [TimeSpan]::FromMinutes(10)

function Get-DataLezione {
    # Data dal nome file (<Materia>_AAAA_MM_GG, anche con suffisso: _pt1, _pt2...); altrimenti $Ripiego.
    # Prima la data doveva stare in fondo al nome: le lezioni _pt1/_pt2 prendevano il giorno di elaborazione.
    param([string]$Stem, [string]$Ripiego)
    if ($Stem -match '(\d{4})_(\d{2})_(\d{2})') { return "$($Matches[1])-$($Matches[2])-$($Matches[3])" }
    return $Ripiego
}

function Invoke-OllamaParallel {
    # Restituisce le risposte nell'ordine dei body: testo, oppure $null se la chiamata e' fallita
    # o se la risposta e' stata troncata da num_predict (done_reason "length"), salvo -AccettaTroncate.
    param([string[]]$Bodies, [int[]]$ChunkIndexes, [switch]$AccettaTroncate)
    $tasks = @()
    foreach ($b in $Bodies) {
        $content = New-Object System.Net.Http.StringContent($b, [System.Text.Encoding]::UTF8, "application/json")
        $tasks += $OllamaHttp.PostAsync("$OllamaUrl/api/chat", $content)
    }
    $risposte = @()
    for ($k = 0; $k -lt $tasks.Count; $k++) {
        $idx = $ChunkIndexes[$k]
        try {
            $resp = $tasks[$k].GetAwaiter().GetResult()
            $json = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if (-not $resp.IsSuccessStatusCode) { throw "HTTP $([int]$resp.StatusCode): $json" }
            $r = $json | ConvertFrom-Json

            # DEBUG 2: salva la risposta grezza di Ollama
            Write-DebugFile "02_ollama_response_chunk${idx}.txt" $json
            $risposta = $r.message.content
            Write-DebugFile "02_ollama_response_text_chunk${idx}.txt" $risposta

            Log-Debug "Ollama risposta chunk ${idx} - lunghezza: $($risposta.Length) caratteri"
            if ($r.done_reason -eq 'length') {
                if (-not $AccettaTroncate) { throw "risposta troncata da num_predict ($NumPredict token)" }
                Log-Warn "Chunk ${idx}: risposta troncata anche al secondo tentativo, la tengo cosi'."
            }
            $testo = Remove-NonItalianChars $risposta
            # Chunk non didattico: il prompt chiede "VUOTO" (varianti viste in passato incluse)
            if ($testo -match '^\W*(vuoto|stringa vuota|""|nessun contenuto didattico)\W*$') { $testo = "" }
            $risposte += ,$testo
        } catch {
            Log-Error "Errore Ollama (chunk ${idx}): $_"
            $risposte += ,$null
        }
    }
    return ,$risposte
}

function Clear-OllamaModel {
    # Libera la GPU prima di Whisper: qwen con 3 slot occupa ~5.5 GB su 8
    try {
        foreach ($m in @($OllamaModel, $AtomizerModel) | Select-Object -Unique) {
            $b = @{ model = $m; keep_alive = 0 } | ConvertTo-Json -Compress
            Invoke-RestMethod -Uri "$OllamaUrl/api/generate" -Method POST -ContentType "application/json" -Body $b -TimeoutSec 30 | Out-Null
        }
    } catch {}
}

function Get-GpuOccupataMB {
    # Memoria video gia' usata (MB) dopo aver scaricato i modelli di Ollama; $null se nvidia-smi non risponde
    try {
        $r = & nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>$null
        if ($LASTEXITCODE -eq 0 -and $r) { return [int](@($r)[0].Trim()) }
    } catch {}
    return $null
}

function Test-GpuLibera {
    # Con 8 GB, Whisper e qwen3.5 (~5,5 GB) ci stanno solo se gli altri programmi usano poca memoria video.
    # Un gioco aperto (il 9/10/2026 Forza Horizon: 7,7 GB su 8 con Ollama) fa usare a Windows la RAM come
    # memoria video: tutto rallenta e la RAM si esaurisce. Non si blocca la lezione, ma il log lo dice.
    param([int]$SogliaMB = 1500)
    $usata = Get-GpuOccupataMB
    if ($null -ne $usata -and $usata -gt $SogliaMB) {
        Log-Warn "GPU gia' occupata da altri programmi ($usata MB): la trascrizione sara' piu' lenta e usera' piu' RAM. Chiudi giochi e programmi 3D se puoi."
        return $false
    }
    return $true
}

function Send-ToSecondBrain {
    param(
        [string]$Subject,
        [string]$MdPath,
        [string]$BaseName,
        [string]$DataLezione,
        [string]$FileOriginale = ""
    )

    if (-not (Test-Path $AtomizerScript)) {
        Log-Warn "atomizer.py non trovato in $AtomizerScript - salto invio al Second Brain."
        return
    }
    if (-not (Test-Path $VaultPath)) {
        Log-Warn "Vault non trovato in $VaultPath - salto invio al Second Brain."
        return
    }
    if (-not (Test-Path $MdPath) -or (Get-Item $MdPath).Length -eq 0) {
        Log-Warn "Testo vuoto, nulla da inviare al Second Brain."
        return
    }

    $corso = $Subject
    $mdPath = $MdPath

    Log-Ai "Invio a Second Brain (corso=$corso)..."
    $result = & $PythonExe $AtomizerScript --input $mdPath --corso $corso --vault $VaultPath --modello $AtomizerModel --data-lezione $DataLezione 2>&1
    Write-DebugFile "07_atomizer_output_${BaseName}.txt" ($result -join "`n")

    if ($LASTEXITCODE -ne 0) {
        Log-Error "atomizer.py ha restituito un errore (vedi debug_log\07_atomizer_output_${BaseName}.txt)"
        $motivo = @($result | ForEach-Object { "$_" } | Where-Object { $_.Trim() }) | Select-Object -Last 1
        Add-Fallimento -RegistroPath $RegistroFallimenti -Fase "atomizer" -Motivo "$motivo" `
            -File $FileOriginale -Subject $Subject -Corso $corso -TestoPronto $mdPath -DataLezione $DataLezione
    } else {
        Log-Ok "Second Brain aggiornato per corso $corso."
    }
}

function New-PdfFromMarkdown {
    # Il PDF si genera direttamente dal .md della dispensa (nessuna copia temporanea del testo).
    # Il titolo passa da un file perche' PowerShell 5.1 storpia gli accenti negli argomenti.
    param([string]$Title, [string]$MdPath, [string]$OutputPath)

    New-Item -ItemType Directory -Path $DebugDir -Force | Out-Null
    $tmpTitle = Join-Path $env:TEMP "pdf_title.txt"
    [System.IO.File]::WriteAllText($tmpTitle, $Title, (New-Object System.Text.UTF8Encoding($false)))
    $debugPdf = Join-Path $DebugDir ((Split-Path $OutputPath -Leaf) + ".debug.txt")

    $result = & $PythonExe $PdfScriptPath $tmpTitle $MdPath $OutputPath $debugPdf 2>&1

    # DEBUG 5: output di Python
    Write-DebugFile "05_python_output.txt" ($result -join "`n")
    Log-Debug "Python output: $($result -join ' | ')"

    Remove-Item $tmpTitle -ErrorAction SilentlyContinue

    if ($LASTEXITCODE -ne 0 -or ($result -join "") -notmatch "OK") {
        Log-Error "Errore PDF: $result"
        return $false
    }
    return $true
}

function Invoke-Transcription {
    param([string]$AudioPath)
    $audioFile = Get-Item $AudioPath
    $timerStart = Get-Date
    Log-Section "Processo: $($audioFile.Name)"

    if (-not (Wait-UntilStable -FilePath $AudioPath)) { return }
    Wait-DocumentoInCorso -LockPath $LockDocumento

    $subject = Get-Subject -Stem $audioFile.BaseName
    $corso   = $subject
    Log-Info "Materia: $subject"

    $parentDir  = Split-Path $RootDir -Parent
    $subjectDir = Get-ChildItem -Path $parentDir -Directory | Where-Object { $_.Name -ieq $subject } | Select-Object -First 1
    if ($subjectDir) { $subjectPath = $subjectDir.FullName }
    else { $subjectPath = Join-Path $parentDir $subject; New-Item -ItemType Directory -Path $subjectPath -Force | Out-Null }
    Log-Info "Cartella materia: $subjectPath"

    $registrazioniDir = Join-Path $subjectPath "registrazioni_$subject"
    $trascrizioniDir  = Join-Path $subjectPath "trascrizioni_whisper_$subject"
    $riordinateDir    = Join-Path $subjectPath "trascrizioni_riordinate_$subject"
    foreach ($dir in @($registrazioniDir, $trascrizioniDir, $riordinateDir)) {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null; Log-Info "Creata: $dir" }
    }

    $transcriptFile = Join-Path $trascrizioniDir ($audioFile.BaseName + ".txt")
    $pdfFile        = Join-Path $riordinateDir   ($audioFile.BaseName + ".pdf")

    Clear-OllamaModel
    Test-GpuLibera | Out-Null
    $tempi = [ordered]@{}
    $fase = Get-Date
    Log-Info "Avvio Whisper ($WhisperEngine, $Model) su $Device..."
    if ($WhisperEngine -eq "faster") {
        # Il glossario della materia (riga "PER WHISPER:") diventa l'initial_prompt di Whisper
        $glossarioFile = Join-Path $GlossariDir "$subject.txt"
        if (Test-Path $glossarioFile) {
            & $PythonExe $WhisperScript $audioFile.FullName $trascrizioniDir --model $Model --language $Language --device $Device --glossario $glossarioFile
        } else {
            Log-Warn "Nessun glossario per $subject in $GlossariDir (crealo da glossari\_modello.txt o con: python genera_glossario_bozza.py $subject)"
            & $PythonExe $WhisperScript $audioFile.FullName $trascrizioniDir --model $Model --language $Language --device $Device
        }
    } else {
        & $WhisperExe $audioFile.FullName --model $Model --language $Language --device $Device --output_format txt --output_dir $trascrizioniDir
    }

    if (-not (Test-Path $transcriptFile)) {
        Log-Error "Whisper non ha creato il .txt"
        $failedDir = Join-Path $parentDir "failed"
        New-Item -ItemType Directory -Path $failedDir -Force | Out-Null
        $audioFallito = Move-SafeFile -Source $audioFile.FullName -Destination (Join-Path $failedDir $audioFile.Name)
        Add-Fallimento -RegistroPath $RegistroFallimenti -Fase "whisper" -Motivo "Whisper non ha creato il .txt" `
            -File $audioFallito -Subject $subject -Corso $corso
        return
    }

    # DEBUG 0: info sul file Whisper
    $whisperContent = Get-Content -Path $transcriptFile -Raw -Encoding UTF8
    Write-DebugFile "00_whisper_output.txt" "Lunghezza: $($whisperContent.Length) chars`n---`n$($whisperContent.Substring(0, [Math]::Min(500, $whisperContent.Length)))"
    Log-Ok "Whisper OK: $transcriptFile ($($whisperContent.Length) chars)"

    $tempi["Whisper"] = (Get-Date) - $fase; $fase = Get-Date
    $audioArchiviato = Move-SafeFile -Source $audioFile.FullName -Destination (Join-Path $registrazioniDir $audioFile.Name)
    Log-Ok "Audio archiviato."

    Log-Ai "Invio a Ollama ($OllamaModel)..."
    $rawText = Get-Content -Path $transcriptFile -Raw -Encoding UTF8
    $chunks  = Split-InChunk -Text $rawText
    $glossario = Get-Glossario -Subject $subject
    if (-not $glossario) { Log-Warn "Nessun glossario per ${subject}: Ollama lavora senza." }

    $parts = @()
    # Ultimo titolo "## " prodotto finora: arriva ai chunk del gruppo successivo
    # (dentro un gruppo i chunk partono insieme e non si vedono tra loro)
    $ultimoTitolo = ""
    Log-Ai "$($chunks.Count) chunk da elaborare"

    for ($inizio = 0; $inizio -lt $chunks.Count; $inizio += $ParallelChunks) {
        $fine = [Math]::Min($inizio + $ParallelChunks, $chunks.Count) - 1
        Log-Ai "Chunk $($inizio+1)-$($fine+1)/$($chunks.Count)..."
        $bodies = @(); $indici = @()
        for ($c = $inizio; $c -le $fine; $c++) {
            $coda = ""
            if ($c -gt 0) {
                $parolePrec = @($chunks[$c - 1] -split " ")
                $coda = ($parolePrec | Select-Object -Last $ContextWords) -join " "
            }
            $bodies += New-OllamaBody -TextChunk $chunks[$c] -ChunkIndex ($c+1) -TotalChunks $chunks.Count -Subject $subject `
                -Glossario $glossario -UltimoTitolo $ultimoTitolo -CodaPrecedente $coda
            $indici += ($c + 1)
        }
        $risultati = Invoke-OllamaParallel -Bodies $bodies -ChunkIndexes $indici
        for ($k = 0; $k -lt $risultati.Count; $k++) {
            $res = $risultati[$k]
            if ($null -eq $res) {
                # Secondo tentativo da solo e con piu' spazio: un errore passeggero di Ollama
                # faceva perdere la lezione intera (Whisper compreso) per un solo chunk
                Log-Warn "Chunk $($indici[$k]): nuovo tentativo."
                $corpo = $bodies[$k] -replace '"num_predict":\d+', ('"num_predict":' + (2 * $NumPredict))
                $res = (Invoke-OllamaParallel -Bodies @($corpo) -ChunkIndexes @($indici[$k]) -AccettaTroncate)[0]
            }
            if ($null -eq $res) {
                Log-Error "Risposta vuota da Ollama."
                Add-Fallimento -RegistroPath $RegistroFallimenti -Fase "ollama" `
                    -Motivo "Ollama non ha risposto (chunk $($indici[$k])/$($chunks.Count))" `
                    -File $audioArchiviato -Subject $subject -Corso $corso
                return
            }
            if ([string]::IsNullOrWhiteSpace($res)) { Log-Debug "Chunk $($indici[$k]) scartato (solo contenuto non didattico)."; continue }
            $parts += $res.Trim()
            $titoli = [regex]::Matches($res, '(?m)^##\s+(.+?)\s*$')
            if ($titoli.Count -gt 0) { $ultimoTitolo = $titoli[$titoli.Count - 1].Groups[1].Value }
        }
    }

    $fullText = Optimize-Titoli ($parts -join "`n`n")

    # DEBUG 6: testo finale prima di passarlo al PDF
    Write-DebugFile "06_fulltext_before_pdf.txt" "Lunghezza: $($fullText.Length) chars`nParti: $($parts.Count)`n---`n$($fullText.Substring(0, [Math]::Min(500, $fullText.Length)))"
    Log-Debug "Testo finale: $($fullText.Length) chars, $($parts.Count) parti"

    Log-Ai "Riordinamento completato."
    $tempi["Dispensa (Ollama)"] = (Get-Date) - $fase; $fase = Get-Date

    # La dispensa si salva una sola volta, come .md: da qui nascono il PDF e le note del Second Brain
    $mdFile = Join-Path $riordinateDir ($audioFile.BaseName + ".md")
    try {
        [System.IO.File]::WriteAllText($mdFile, $fullText, (New-Object System.Text.UTF8Encoding($false)))
        Log-Ok "Dispensa: $mdFile"
    } catch {
        Log-Error "Impossibile scrivere la dispensa $mdFile : $_"
        return
    }

    Log-Info "Generazione PDF..."
    $pdfTitle = ($audioFile.BaseName -replace "_", " ").ToUpper()
    $ok = New-PdfFromMarkdown -Title $pdfTitle -MdPath $mdFile -OutputPath $pdfFile

    if ($ok -and (Test-Path $pdfFile)) {
        Log-Ok "PDF: $pdfFile"
    } else {
        Log-Error "PDF fallito: la dispensa resta disponibile in $mdFile"
    }

    $dataLezione = Get-DataLezione -Stem $audioFile.BaseName -Ripiego $timerStart.ToString("yyyy-MM-dd")

    # Qwen3.5 (dispense) e qwen2.5 (note) insieme superano gli 8 GB: si scarica il primo prima dell'atomizer
    if ($OllamaModel -ne $AtomizerModel) {
        try {
            $b = @{ model = $OllamaModel; keep_alive = 0 } | ConvertTo-Json -Compress
            Invoke-RestMethod -Uri "$OllamaUrl/api/generate" -Method POST -ContentType "application/json" -Body $b -TimeoutSec 30 | Out-Null
        } catch {}
    }

    $tempi["PDF"] = (Get-Date) - $fase; $fase = Get-Date
    Send-ToSecondBrain -Subject $subject -MdPath $mdFile `
        -BaseName $audioFile.BaseName -DataLezione $dataLezione -FileOriginale $audioArchiviato
    $tempi["Note (atomizer)"] = (Get-Date) - $fase

    # Lezione su Notion (D070): lo script controlla tutte le dispense, quindi un errore qui si recupera al giro dopo
    if (Test-Path $NotionScript) {
        $env:NOTION_TOKEN = [Environment]::GetEnvironmentVariable("NOTION_TOKEN", "User")
        $env:PYTHONIOENCODING = "utf-8"
        $out = & $PythonExe $NotionScript 2>&1
        Write-DebugFile "08_notion_$($audioFile.BaseName).txt" ($out -join "`n")
        if ($LASTEXITCODE -eq 0) { Log-Ok "Notion aggiornato." }
        else { Log-Warn "Notion non aggiornato (riprovo alla prossima lezione): $(@($out)[-1])" }
    }

    $timerEnd      = Get-Date
    $elapsed       = $timerEnd - $timerStart
    $elapsedStr    = "{0}h {1}m {2}s" -f [int]$elapsed.TotalHours, $elapsed.Minutes, $elapsed.Seconds
    Log-Section "Tempo totale elaborazione: $($audioFile.Name)"
    Log-Ok "Durata:    $elapsedStr"
    foreach ($nome in $tempi.Keys) { Log-Ok ("  {0,-18} {1}m {2:00}s" -f $nome, [int][Math]::Floor($tempi[$nome].TotalMinutes), $tempi[$nome].Seconds) }
    Log-Ok "Avvio:     $($timerStart.ToString('HH:mm:ss'))"
    Log-Ok "Fine:      $($timerEnd.ToString('HH:mm:ss'))"
}

# ---------------------------------------------------------------------------
# Validazione
# ---------------------------------------------------------------------------
# Rotazione di watcher.log e pulizia dei file di debug vecchi (prima di scrivere nel log)
if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt $LogMaxByte) {
    Move-Item -Path $LogFile -Destination "$LogFile.1" -Force
}
if (Test-Path $DebugDir) {
    Get-ChildItem -Path $DebugDir -File -Recurse |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$DebugGiorniTenuti) } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

Log-Section "Controllo configurazione"

# Una sola istanza: due watcher attivi prendono lo stesso audio e fanno girare
# due Whisper sulla stessa GPU (successo il 2026-10-06: 1h51m invece di ~40m).
# Il mutex viene rilasciato da Windows quando il processo termina, anche se va in crash.
$IstanzaMutex = New-Object System.Threading.Mutex($false, "Global\SecondBrain_trascrivi_e_organizza")
$haIstanza = $false
try { $haIstanza = $IstanzaMutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $haIstanza = $true }
if (-not $haIstanza) {
    Log-Error "trascrivi_e_organizza.ps1 e' gia' in esecuzione in un'altra finestra: chiudo questa."
    exit 1
}

$errCount = 0
if (-not (Test-Path $RootDir))       { Log-Error "Cartella non esiste: $RootDir"; $errCount++ }
if ($WhisperEngine -eq "faster") {
    if (-not (Test-Path $WhisperScript)) { Log-Error "trascrivi_whisper.py non trovato: $WhisperScript"; $errCount++ }
    $fw = & $PythonExe -c "import faster_whisper; print('ok')" 2>&1
    if (($fw -join "") -notmatch "ok") { Log-Error "faster-whisper non installato (pip install faster-whisper), oppure avvia con -WhisperEngine openai"; $errCount++ }
} elseif (-not (Test-Path $WhisperExe)) { Log-Error "Whisper non trovato: $WhisperExe"; $errCount++ }
if (-not (Test-Path $PythonExe))     { Log-Error "Python non trovato: $PythonExe"; $errCount++ }
if (-not (Test-Path $PdfScriptPath)) { Log-Error "genera_pdf.py non trovato: $PdfScriptPath"; $errCount++ }
if (-not (Test-Path $PromptDispensaPath)) { Log-Error "prompt_dispensa.txt non trovato: $PromptDispensaPath"; $errCount++ }
if (-not (Test-Path $GlossariDir)) { Log-Warn "Cartella glossari non trovata: $GlossariDir (Whisper e Ollama lavoreranno senza glossario)" }

if ($Device -eq "cuda") {
    $cudaCheck = & $PythonExe -c "import torch,sys; sys.exit(0 if torch.cuda.is_available() else 1)" 2>&1
    if ($LASTEXITCODE -ne 0) {
        Log-Error "GPU/CUDA non disponibile per PyTorch: Whisper e' configurato per girare SOLO su GPU (-Device cuda) e non deve ripiegare silenziosamente su CPU."
        Log-Error "Controlla driver NVIDIA / installazione di torch con supporto CUDA, oppure avvia esplicitamente con -Device cpu se vuoi consentire la CPU."
        $errCount++
    } else {
        Log-Ok "GPU/CUDA verificata e disponibile."
    }
}

if ($errCount -gt 0) { exit 1 }

$fpdf2 = & $PythonExe -c "import fpdf; print('ok')" 2>&1
if (($fpdf2 -join "") -notmatch "ok") { Log-Warn "fpdf2 mancante. Installo..."; & $PythonExe -m pip install fpdf2 --quiet }

if (-not (Test-Path $VaultPath))      { Log-Warn "Vault Second Brain non trovato: $VaultPath (l'invio al vault verra' saltato)" }
if (-not (Test-Path $AtomizerScript)) { Log-Warn "atomizer.py non trovato: $AtomizerScript (l'invio al vault verra' saltato)" }

try { Invoke-RestMethod -Uri "$OllamaUrl/api/tags" -TimeoutSec 5 -ErrorAction Stop | Out-Null; Log-Ok "Ollama OK" }
catch { Log-Warn "Ollama non raggiungibile su $OllamaUrl" }

Log-Ok "Root:    $RootDir"
Log-Ok "Whisper: $WhisperEngine | Modello: $Model"
Log-Ok "Ollama:  $OllamaUrl | dispense $OllamaModel | note $AtomizerModel"
Log-Ok "Debug:   $DebugDir"

# ---------------------------------------------------------------------------
# File gia presenti
# ---------------------------------------------------------------------------
$existing = Get-ChildItem -Path $RootDir -File | Where-Object { $AudioExtensions -contains $_.Extension.ToLower() -and -not $_.Name.StartsWith(".") }
if ($existing.Count -gt 0) {
    Log-Section "File presenti: $($existing.Count)"
    foreach ($f in $existing) {
        try { Invoke-Transcription -AudioPath $f.FullName }
        catch { Log-Error "Eccezione non gestita durante l'elaborazione di $($f.Name) : $_" }
    }
}

# ---------------------------------------------------------------------------
# Watcher
# ---------------------------------------------------------------------------
$watcher = New-Object System.IO.FileSystemWatcher
$watcher.Path = $RootDir
$watcher.Filter = "*.*"
$watcher.IncludeSubdirectories = $false
$watcher.EnableRaisingEvents = $true
$processing = [System.Collections.Generic.HashSet[string]]::new()

$action = {
    $path = $Event.SourceEventArgs.FullPath
    $ext  = [System.IO.Path]::GetExtension($path).ToLower()
    $name = [System.IO.Path]::GetFileName($path)
    if ($AudioExtensions -notcontains $ext) { return }
    if ($name.StartsWith("."))              { return }
    if (-not $processing.Add($path))        { return }
    try {
        Log-Watch "Rilevato: $name"
        Invoke-Transcription -AudioPath $path
    } catch {
        Log-Error "Eccezione non gestita durante l'elaborazione di $name : $_"
    } finally {
        $processing.Remove($path) | Out-Null
    }
}

Register-ObjectEvent $watcher Created -Action $action -SourceIdentifier "WatchCreated" | Out-Null
Register-ObjectEvent $watcher Renamed -Action $action -SourceIdentifier "WatchRenamed" | Out-Null

Log-Section "Watcher attivo"
Log-Watch "In ascolto su $RootDir - Ctrl+C per fermare."
Log-Info "Log persistente: $LogFile"

$lastHeartbeat = Get-Date
try {
    while ($true) {
        Start-Sleep -Seconds 1
        if (((Get-Date) - $lastHeartbeat).TotalMinutes -ge 30) {
            Log-Watch "Heartbeat: watcher ancora attivo su $RootDir."
            $lastHeartbeat = Get-Date
        }
    }
} catch {
    Log-Error "Il watcher si e' arrestato per un errore imprevisto: $_"
} finally {
    Unregister-Event -SourceIdentifier "WatchCreated" -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier "WatchRenamed" -ErrorAction SilentlyContinue
    $watcher.Dispose()
    Write-Host "Watcher fermato." -ForegroundColor Gray
}
