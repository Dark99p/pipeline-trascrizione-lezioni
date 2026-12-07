import sys, os, re, shutil, subprocess, tempfile
from fpdf import FPDF

PANDOC_EXE  = shutil.which("pandoc") or os.path.expandvars(r"%LOCALAPPDATA%\Pandoc\pandoc.exe")
MIKTEX_BIN  = os.path.expandvars(r"%LOCALAPPDATA%\Programs\MiKTeX\miktex\bin\x64")
TIMEOUT_LATEX = 600  # la prima compilazione puo' scaricare pacchetti MiKTeX

# Caratteri ammessi: alfabeto latino con accenti, punteggiatura tipografica,
# lettere greche e simboli matematici (servono alle formule). Tutto il resto
# (es. ideogrammi cinesi allucinati dal modello, BOM) viene rimosso.
CARATTERI_NON_AMMESSI = re.compile(
    r"[^\t\n\r\x20-\x7E\u00A0-\u017F\u0300-\u036F\u0391-\u03C9\u2010-\u2027\u2030-\u205E"
    r"\u2190-\u21FF\u2200-\u22FF\u27E8\u27E9]"
)


def pulisci_caratteri(testo):
    return CARATTERI_NON_AMMESSI.sub("", testo)


def rimuovi_recinti_codice(testo):
    """Il modello a volte racchiude la dispensa tra ``` : sono righe spurie, non codice."""
    return re.sub(r"(?m)^[ \t]*```[A-Za-z]*[ \t]*$", "", testo)


# +tex_math_single_backslash: formule anche tra \( \) e \[ \]
# -raw_tex: comandi LaTeX fuori da una formula stampati come testo invece di
#           passarli a LaTeX (dove farebbero fallire la compilazione)
FORMATO_CON_FORMULE = "markdown+tex_math_single_backslash-raw_tex-implicit_figures"
FORMATO_SENZA_FORMULE = "markdown-tex_math_dollars-tex_math_single_backslash-raw_tex-implicit_figures"
MAX_CORREZIONI_COMANDI = 5
MIN_TITOLI_INDICE = 3


def make_pdf_latex_con_ripieghi(title, text, output_path):
    """Prova a compilare le formule; se il modello ha inventato comandi LaTeX
    inesistenti li trasforma in testo e riprova. Se non basta, compila
    lasciando le formule come testo. Restituisce una descrizione dell'esito."""
    correzioni = []
    for _ in range(MAX_CORREZIONI_COMANDI + 1):
        try:
            make_pdf_latex(title, text, output_path, FORMATO_CON_FORMULE)
            return "latex" + (f", comandi neutralizzati: {' '.join(correzioni)}" if correzioni else "")
        except RuntimeError as e:
            m = re.search(r"Undefined control sequence\.\s*(?:<[^>]*>\s*)?.*?(\\[A-Za-z]+)\s*$",
                          str(e), re.MULTILINE)
            if not m or m.group(1) in correzioni:
                errore = e
                break
            comando = m.group(1)
            correzioni.append(comando)
            text = re.sub(re.escape(comando) + r"(?![A-Za-z])",
                          lambda _: r"\mathrm{" + comando[1:] + "}", text)
    make_pdf_latex(title, text, output_path, FORMATO_SENZA_FORMULE)
    return f"latex senza formule (errore: {str(errore).splitlines()[-1][:200]})"


def make_pdf_latex(title, text, output_path, formato=FORMATO_CON_FORMULE):
    """Markdown -> pandoc -> xelatex. Solleva eccezione se la compilazione fallisce."""
    if not os.path.isfile(PANDOC_EXE):
        raise RuntimeError(f"pandoc non trovato ({PANDOC_EXE})")
    env = os.environ.copy()
    if os.path.isdir(MIKTEX_BIN):
        env["PATH"] = MIKTEX_BIN + os.pathsep + env.get("PATH", "")
    xelatex = os.path.join(MIKTEX_BIN, "xelatex.exe")
    if not os.path.isfile(xelatex):
        xelatex = "xelatex"

    with tempfile.TemporaryDirectory() as tmp:
        md_path = os.path.join(tmp, "lezione.md")
        with open(md_path, "w", encoding="utf-8") as f:
            f.write(rimuovi_recinti_codice(text))
        cmd = [
            PANDOC_EXE, md_path,
            "-f", formato,
            "-o", os.path.join(tmp, "lezione.pdf"),
            "--pdf-engine=" + xelatex,
            "-M", "title=" + title,
            "-V", "lang=it",
            "-V", "geometry:margin=2cm",
            "-V", "fontsize=11pt",
            "-V", "colorlinks=true",
        ]
        # Indice dei temi (cliccabile) in testa alla dispensa, se ci sono abbastanza titoli
        if len(re.findall(r"(?m)^#{1,3} \S", text)) >= MIN_TITOLI_INDICE:
            cmd += ["--toc", "-M", "toc-title=Indice dei temi", "-V", "toc-depth=2"]
        r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8",
                           errors="replace", env=env, cwd=tmp, timeout=TIMEOUT_LATEX)
        if r.returncode != 0:
            raise RuntimeError((r.stderr or r.stdout).strip()[-1500:])
        shutil.move(os.path.join(tmp, "lezione.pdf"), output_path)


def make_pdf(title, text, output_path):
    pdf = FPDF()
    pdf.set_margins(15, 15, 15)
    pdf.set_auto_page_break(auto=True, margin=15)
    pdf.add_page()

    pdf.add_font("Arial", style="",  fname="C:/Windows/Fonts/arial.ttf")
    pdf.add_font("Arial", style="B", fname="C:/Windows/Fonts/arialbd.ttf")

    # Titolo
    pdf.set_font("Arial", "B", 14)
    pdf.set_text_color(30, 30, 30)
    pdf.multi_cell(0, 9, title, align="C")
    pdf.ln(5)
    pdf.set_draw_color(180, 180, 180)
    pdf.line(15, pdf.get_y(), 195, pdf.get_y())
    pdf.ln(5)

    # Corpo
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    pdf.set_text_color(40, 40, 40)
    for line in text.split("\n"):
        line = line.strip()
        if not line:
            pdf.ln(2)
            continue
        if line.startswith("## ") or line.startswith("# "):
            heading = line.lstrip("#").strip()
            if not heading:
                continue
            pdf.set_font("Arial", "B", 12)
            pdf.set_text_color(20, 80, 160)
            pdf.ln(3)
            try:
                pdf.multi_cell(0, 7, heading)
            except Exception:
                pdf.multi_cell(0, 7, heading[:80])
            pdf.set_text_color(40, 40, 40)
            pdf.ln(1)
        else:
            pdf.set_font("Arial", "", 10)
            try:
                pdf.multi_cell(0, 5, line)
            except Exception:
                for chunk in [line[i:i+80] for i in range(0, len(line), 80)]:
                    try:
                        pdf.multi_cell(0, 5, chunk)
                    except Exception:
                        pass

    pdf.output(output_path)

title_path  = sys.argv[1]
text_path   = sys.argv[2]
output_path = sys.argv[3]

# Prova tutti gli encoding possibili
with open(text_path, "r", encoding="utf-8") as f:
    text = pulisci_caratteri(f.read())

with open(title_path, "r", encoding="utf-8") as f:
    title = pulisci_caratteri(f.read()).strip()

# Log di debug: in debug_log/, non accanto al PDF (riempiva trascrizioni_riordinate di .txt)
if len(sys.argv) > 4:
    debug_path = sys.argv[4]
else:
    cartella_debug = os.path.join(os.path.dirname(os.path.abspath(__file__)), "debug_log")
    os.makedirs(cartella_debug, exist_ok=True)
    debug_path = os.path.join(cartella_debug, os.path.basename(output_path) + ".debug.txt")
with open(debug_path, "w", encoding="utf-8") as dbg:
    dbg.write(f"title: {repr(title)}\n")
    dbg.write(f"text length: {len(text)}\n")
    dbg.write(f"text[:200]: {repr(text[:200])}\n")

# Prima scelta: PDF compilato da LaTeX (formule impaginate).
# Ripiego: generatore fpdf2 (formule lasciate come testo LaTeX).
try:
    esito = make_pdf_latex_con_ripieghi(title, text, output_path)
    with open(debug_path, "a", encoding="utf-8") as dbg:
        dbg.write(f"\nPDF: {esito}\n")
    print(f"OK ({esito})")
except Exception as e:
    with open(debug_path, "a", encoding="utf-8") as dbg:
        dbg.write(f"\nCompilazione LaTeX fallita, uso fpdf2:\n{e}\n")
    make_pdf(title, text, output_path)
    print(f"OK (fpdf2 - ripiego, vedi {debug_path})")
