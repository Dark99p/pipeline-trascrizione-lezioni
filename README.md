# Lecture Transcription Pipeline

> Turn recorded university lectures into clean, structured study notes — fully offline, on a consumer GPU.

Drop an audio recording into a folder and, a few minutes later, get a readable PDF handout of the lecture.
Everything runs locally: no audio or text ever leaves the computer.

**In real use:** ~99 hours of lectures from 5 university courses processed so far, at about
**9–10 minutes per hour of audio** on an 8 GB NVIDIA GPU.

## How it works

```mermaid
flowchart LR
    A[Audio recording<br/>.m4a / .mp3] --> B[faster-whisper<br/>large-v3-turbo]
    B --> C[Raw transcript]
    G[Per-course glossary] --> B
    G --> D
    C --> D[Local LLM via Ollama<br/>qwen3.5:9b]
    D --> E[Structured handout<br/>Markdown]
    E --> F[PDF with table of contents]
    E --> H[Second brain<br/>atomic notes]
```

1. **Watch** — `trascrivi_e_organizza.ps1` watches a folder of recordings, organised by course.
2. **Transcribe** — `trascrivi_whisper.py` uses **faster-whisper** (`large-v3-turbo`). The course glossary is passed
   as the initial prompt, so names and technical terms are spelled correctly. On 10 minutes of audio it takes
   16 s vs 75 s for the reference `openai-whisper` implementation (RTX 3060).
3. **Rewrite** — a local model served by **Ollama** turns the spoken transcript into a structured handout
   (`prompt_dispensa.txt`), fixing transcription errors with the help of the glossary.
4. **Export** — `genera_pdf.py` produces a PDF with a table of contents.
5. **Feed the knowledge base** — the handout is passed to
   [second-brain-universitario](https://github.com/Dark99p/second-brain-universitario), which splits it into linked notes.

Reliability details: failed jobs are logged and can be retried (`rinvia_falliti.bat`), and
`coordinamento_documenti.ps1` stops this pipeline and the document watcher from competing for the GPU.

## Design choices

| Choice | Why |
|---|---|
| Everything local (Whisper + Ollama) | Lecture recordings stay private; no API costs |
| `large-v3-turbo` instead of `large-v3` | ~31× real time with a 2–4% word error rate, good enough once the LLM cleans the text |
| Different models for different jobs | A/B tests on the same transcript: `qwen3.5:9b` was faithful on proofs and definitions, so it writes the handouts; the lighter `qwen2.5:7b-instruct` is enough for note splitting |
| Glossary per course | Proper names (authors, theorems) are the most common transcription errors |
| Prompt written in English, output in Italian | Gave more consistent structure from the local models |

## Tech stack

PowerShell · Python · faster-whisper · Ollama · Pandoc / MiKTeX (PDF)

## Getting started

Requirements: Windows, Python 3, an NVIDIA GPU (recommended), [Ollama](https://ollama.com), Pandoc + MiKTeX.

```powershell
pip install faster-whisper
ollama pull qwen3.5:9b
copy glossari\_modello.txt glossari\<Course>.txt   # one glossary per course
.\avvia_trascrizione.bat
```

Folder paths in the scripts are examples (`C:\second-brain\...`) and must be adapted.
Real glossaries are not published (they contain names of real people); `glossari/_modello.txt` shows the format.

## How it was built

This is an **AI-assisted project**. I came up with the idea and the requirements, chose to keep everything local,
directed [Claude Code](https://claude.com/claude-code) through prompts, tested every step on my own lectures and
reported bugs and missing features. The code was written by Claude Code under that direction.

## Related

- [second-brain-universitario](https://github.com/Dark99p/second-brain-universitario) — turns these handouts into an Obsidian knowledge base

## License

[MIT](LICENSE) © 2026 Leonardo Pisana
