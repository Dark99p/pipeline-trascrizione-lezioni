"""
trascrivi_whisper.py
Trascrizione con faster-whisper: stesso modello e stessi parametri di openai-whisper
(beam 5), ma motore CTranslate2. Misurato su 10 min di lezione con RTX 3060:
openai-whisper 75 s, faster-whisper 16 s, con errori leggermente inferiori.

Scrive <output_dir>/<nome_audio>.txt, un segmento per riga, come openai-whisper.
Codice di uscita 0 solo se il .txt è stato scritto.

Con --glossario il file glossari/<Materia>.txt fornisce la riga "PER WHISPER:" come
initial_prompt: nomi e termini della materia che Whisper altrimenti storpia.

Uso: python trascrivi_whisper.py <audio> <output_dir> [--model large-v3-turbo] [--language it]
     [--device cuda] [--glossario glossari/Materia.txt]
"""

import argparse
import os
import subprocess
import sys
from pathlib import Path

import numpy as np

CAMPIONAMENTO = 16000


def aggiungi_dll_cuda():
    """cuBLAS/cuDNN per CUDA 12: le DLL incluse in PyTorch bastano a CTranslate2."""
    try:
        import torch
        cartella = Path(torch.__file__).parent / "lib"
        if cartella.is_dir():
            os.add_dll_directory(str(cartella))
            os.environ["PATH"] = str(cartella) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass


def leggi_audio(percorso: Path) -> np.ndarray:
    """Decodifica con ffmpeg (come openai-whisper): PyAV con Python 3.14 non è compatibile."""
    comando = ["ffmpeg", "-nostdin", "-loglevel", "error", "-i", str(percorso),
               "-f", "s16le", "-ac", "1", "-ar", str(CAMPIONAMENTO), "-"]
    grezzo = subprocess.run(comando, capture_output=True, check=True).stdout
    return np.frombuffer(grezzo, np.int16).astype(np.float32) / 32768.0


def leggi_prompt_glossario(percorso: str | None) -> str | None:
    """Riga 'PER WHISPER:' del glossario della materia; None se manca il file o la riga."""
    if not percorso or not Path(percorso).is_file():
        return None
    for riga in Path(percorso).read_text(encoding="utf-8").splitlines():
        if riga.startswith("PER WHISPER:"):
            return riga[len("PER WHISPER:"):].strip() or None
    return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("audio")
    ap.add_argument("output_dir")
    ap.add_argument("--model", default="large-v3-turbo")
    ap.add_argument("--language", default="it")
    ap.add_argument("--device", default="cuda")
    ap.add_argument("--beam-size", type=int, default=5)
    ap.add_argument("--glossario", default=None)
    args = ap.parse_args()
    prompt_iniziale = leggi_prompt_glossario(args.glossario)

    audio = Path(args.audio)
    uscita = Path(args.output_dir) / (audio.stem + ".txt")
    if args.device == "cuda":
        aggiungi_dll_cuda()

    from faster_whisper import WhisperModel

    tipo = "float16" if args.device == "cuda" else "int8"
    modello = WhisperModel(args.model, device=args.device, compute_type=tipo)
    # vad_filter: salta i silenzi, dove Whisper inventa frasi ("Grazie a tutti.").
    # condition_on_previous_text=False: evita i cicli di ripetizione ("L'OB, L'OB, L'OB")
    # e le lezioni trascritte due volte.
    segmenti, info = modello.transcribe(leggi_audio(audio), language=args.language, beam_size=args.beam_size,
                                        initial_prompt=prompt_iniziale, vad_filter=True,
                                        condition_on_previous_text=False)

    righe = []
    for s in segmenti:
        testo = s.text.strip()
        if testo:
            righe.append(testo)
    if not righe:
        print("Nessun testo trascritto.", file=sys.stderr)
        return 1

    tmp = uscita.with_suffix(".txt.tmp")
    tmp.write_text("\n".join(righe) + "\n", encoding="utf-8")
    tmp.replace(uscita)
    print(f"OK {uscita} ({info.duration:.0f} s di audio, {len(righe)} segmenti)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
