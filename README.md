# Pipeline di trascrizione delle lezioni

Automazione Windows (PowerShell + Python) che trasforma le registrazioni audio delle lezioni
universitarie in dispense scritte, interamente in locale.

## Come funziona

1. `trascrivi_e_organizza.ps1` controlla una cartella di registrazioni, divise per materia.
2. `trascrivi_whisper.py` trascrive l'audio con **faster-whisper**: su 10 minuti di lezione
   con una RTX 3060 impiega 16 s, contro i 75 s di openai-whisper.
3. Un modello locale via **Ollama** riscrive la trascrizione come dispensa
   (`prompt_dispensa.txt`), usando un glossario per materia (`glossari/`, qui è pubblicato solo il modello `_modello.txt`) per correggere
   termini e nomi propri; `genera_glossario_bozza.py` prepara la bozza di un glossario nuovo.
4. `genera_pdf.py` esporta la dispensa in PDF; il testo passa poi al
   [second brain universitario](https://github.com/Dark99p/second-brain-universitario) per diventare note atomiche.
5. `coordinamento_documenti.ps1` evita conflitti con il watcher dei documenti;
   `rinvia_falliti.bat` rilancia le elaborazioni fallite.

## Requisiti

Windows, Python 3, faster-whisper (GPU NVIDIA consigliata), Ollama, Pandoc/MiKTeX per il PDF.
I percorsi sono di esempio (`C:\second-brain\...`) e vanno adattati.
