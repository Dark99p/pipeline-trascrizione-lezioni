# Test delle funzioni pure di trascrivi_e_organizza.ps1 (senza avviare il watcher).
# Uso: powershell -ExecutionPolicy Bypass -File test_trascrivi.ps1
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot 'trascrivi_e_organizza.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$null)
foreach ($nome in 'Optimize-Titoli', 'Split-InChunk', 'Get-DataLezione') {
    $f = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nome }, $true) | Select-Object -First 1
    Invoke-Expression $f.Extent.Text
}
$ChunkWords = 400   # parametro dello script usato da Split-InChunk
$fallimenti = 0
function Verifica([string]$descrizione, [bool]$condizione) {
    if ($condizione) { Write-Host "OK  $descrizione" } else { Write-Host "KO  $descrizione" -ForegroundColor Red; $script:fallimenti++ }
}

$p = ('parola ' * 300).Trim()
$t = "## Saussure e la semiotica`n`n$p`n`n## Saussure e la semiotica`n`n$p`n`n## Saussure e la semiotica: il Corso`n`n$p`n`n## Wittgenstein`n`ntesto breve`n`n## Arbitrarieta del segno`n`n$p"
$r = Optimize-Titoli $t
$titoli = @([regex]::Matches($r, '(?m)^## (.+)$') | ForEach-Object { $_.Groups[1].Value })
Verifica "titolo ripetuto tolto" (($titoli | Where-Object { $_ -eq 'Saussure e la semiotica' }).Count -eq 1)
Verifica "titolo con la stessa radice prima dei due punti tolto" (-not ($titoli -contains 'Saussure e la semiotica: il Corso'))
Verifica "titolo nuovo dopo abbastanza testo tenuto" ($titoli -contains 'Wittgenstein')
Verifica "titolo a meno di 250 parole dal precedente tolto" (-not ($titoli -contains 'Arbitrarieta del segno'))
Verifica "il testo non si perde" ((($r -split '\s+') | Where-Object { $_ -eq 'parola' }).Count -eq 1200)

$r2 = Optimize-Titoli "## Il compito della linguistica secondo Saussure`n`n$p`n`n## I tre compiti della linguistica secondo Saussure`n`n$p`n`n## Cratilo e l'essenza delle cose`n`n$p"
$titoli2 = @([regex]::Matches($r2, '(?m)^## (.+)$') | ForEach-Object { $_.Groups[1].Value })
Verifica "titolo quasi uguale al precedente tolto" (-not ($titoli2 -contains 'I tre compiti della linguistica secondo Saussure'))
Verifica "titolo diverso dal precedente tenuto" ($titoli2 -contains "Cratilo e l'essenza delle cose")
$r3 = Optimize-Titoli "## Il linguaggio come organo formativo del pensiero`n`n$p`n`n## Il linguaggio come attivita`n`n$p"
Verifica "una sola parola in comune non basta per togliere il titolo" ($r3 -match '## Il linguaggio come attivita')

$chunk = Split-InChunk (("Frase di prova numero uno. " * 200).Trim())
Verifica "chunk tagliati a fine frase" ($chunk.Count -ge 2 -and ($chunk | ForEach-Object { $_.TrimEnd().EndsWith('.') }) -notcontains $false)

Verifica "data dal nome con suffisso _pt1" ((Get-DataLezione 'Logica_matematica_2026_10_07_pt1' '2026-10-09') -eq '2026-10-07')
Verifica "data dal nome semplice" ((Get-DataLezione 'Tirocinio_2026_10_06' '2026-10-09') -eq '2026-10-06')
Verifica "senza data nel nome si usa il ripiego" ((Get-DataLezione 'Tirocinio_lezione' '2026-10-09') -eq '2026-10-09')

if ($fallimenti) { Write-Host "$fallimenti test falliti" -ForegroundColor Red; exit 1 } else { Write-Host "OK - test trascrivi_e_organizza passati." }
