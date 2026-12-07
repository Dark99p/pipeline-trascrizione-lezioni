"""
genera_glossario_bozza.py
Bozza del glossario di una materia nuova (glossari/<Materia>.txt), da rileggere a mano.

Raccoglie dai testi già disponibili della materia (libri in materiali_*/testi_estratti,
dispense in trascrizioni_riordinate_*) i nomi propri più frequenti e le parole lunghe
più ricorrenti. Gli ERRORI WHISPER NOTI restano da compilare: emergono solo leggendo le
prime trascrizioni.

Uso: python genera_glossario_bozza.py <Materia> [--sovrascrivi]
"""

import collections
import re
import sys
from pathlib import Path

CARTELLA = Path(__file__).parent
PAROLE_COMUNI = set("""
allora anche ancora quando quindi questo questa questi queste quello quella quelli quelle perché
essere avere fatto fare dire detto possiamo possono dobbiamo diciamo abbiamo hanno sono stato stata
sempre molto tutto tutti tutte altro altri altre ogni cioè proprio infatti invece mentre dopo prima
poiché attraverso secondo rispetto modo caso parte punto senso cosa cose volta anni lezione esempio
""".split())


def testi_materia(materia: str) -> list[str]:
    base = CARTELLA / materia
    file = list(base.glob("materiali_*/testi_estratti/*.md")) + list(base.glob("trascrizioni_riordinate_*/*.md"))
    return [f.read_text(encoding="utf-8", errors="ignore") for f in file]


def bozza(materia: str) -> str:
    testi = testi_materia(materia)
    if not testi:
        raise SystemExit(f"Nessun testo per {materia}: servono libri in materiali_{materia}/testi_estratti "
                         f"o dispense in trascrizioni_riordinate_{materia}")
    nomi, termini = collections.Counter(), collections.Counter()
    for t in testi:
        # nomi propri: parole maiuscole non a inizio frase, anche composte (Wilhelm von Humboldt)
        for m in re.finditer(r"(?<=[a-zà-ù,;:] )([A-ZÀ-Ý][a-zà-ÿ]+(?: (?:von|de|di|van|del|da) [A-Z][a-zà-ÿ]+| [A-Z][a-zà-ÿ]+)*)", t):
            nomi[m.group(1)] += 1
        for parola in re.findall(r"\b[a-zà-ù]{8,}\b", t.lower()):
            if parola not in PAROLE_COMUNI:
                termini[parola] += 1
    nomi_top = [n for n, c in nomi.most_common(60) if c >= 3]
    termini_top = [p for p, c in termini.most_common(80) if c >= 5]
    whisper = ", ".join(nomi_top[:20] + termini_top[:20])
    return (f"PER WHISPER: {materia.replace('_', ' ')}. {whisper}.\n"
            f"NOMI: {', '.join(nomi_top)}\n"
            f"TERMINI: {', '.join(termini_top)}\n"
            f"ERRORI WHISPER NOTI: \n")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    materia = sys.argv[1]
    destinazione = CARTELLA / "glossari" / f"{materia}.txt"
    if destinazione.exists() and "--sovrascrivi" not in sys.argv:
        print(f"{destinazione} esiste già: usa --sovrascrivi per rigenerarlo")
        return 1
    destinazione.write_text(bozza(materia), encoding="utf-8")
    print(f"Bozza scritta in {destinazione}: rileggila, togli i falsi positivi e aggiungi gli errori di Whisper.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
