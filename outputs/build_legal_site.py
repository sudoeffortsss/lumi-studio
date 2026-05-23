#!/usr/bin/env python3
"""Regenerate legal_site/*.html from assets/legal/*.txt sources."""

from __future__ import annotations

import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets" / "legal"
OUT = ROOT / "legal_site"

SHARED_CSS = """\
* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body {
  margin: 0;
  padding: 0;
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto,
               "Helvetica Neue", Arial, sans-serif;
  font-size: 16px;
  line-height: 1.6;
  color: #1f1a18;
  background: #fdfaf5;
  -webkit-font-smoothing: antialiased;
  -moz-osx-font-smoothing: grayscale;
}
.topbar {
  background: #1f1a18;
  color: #fdfaf5;
  padding: 14px 24px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 13px;
  font-weight: 500;
  letter-spacing: 0.4px;
}
.topbar a {
  color: #fdfaf5;
  text-decoration: none;
  border-bottom: 1px solid rgba(253, 250, 245, 0.4);
  padding-bottom: 1px;
}
.topbar a:hover { border-bottom-color: #FC822C; }
.brand { color: #FC822C; font-weight: 700; }
.wrap {
  max-width: 720px;
  margin: 0 auto;
  padding: 56px 24px 96px;
}
h1 {
  font-size: 32px;
  font-weight: 800;
  line-height: 1.1;
  letter-spacing: -0.4px;
  color: #1f1a18;
  margin: 0 0 8px;
}
.effective-date {
  font-size: 14px;
  color: #6e6863;
  margin: 0 0 40px;
  letter-spacing: 0.2px;
}
h2 {
  font-size: 18px;
  font-weight: 700;
  letter-spacing: -0.1px;
  color: #1f1a18;
  margin: 36px 0 12px;
  padding-top: 24px;
  border-top: 1px solid rgba(31, 26, 24, 0.08);
}
h2:first-of-type { border-top: 0; padding-top: 0; }
p {
  margin: 0 0 14px;
  color: #2c2622;
}
.lead {
  font-weight: 500;
  font-size: 15px;
  color: #1f1a18;
  margin-bottom: 24px;
}
.notice {
  background: rgba(252, 130, 44, 0.08);
  border-left: 3px solid #FC822C;
  padding: 14px 18px;
  margin: 24px 0;
  font-size: 14px;
  color: #4a3f38;
  border-radius: 0 6px 6px 0;
}
ul { padding-left: 24px; margin: 8px 0 14px; }
li { margin-bottom: 6px; }
.footer {
  margin-top: 64px;
  padding-top: 32px;
  border-top: 1px solid rgba(31, 26, 24, 0.08);
  font-size: 13px;
  color: #6e6863;
}
.footer a { color: #FC822C; text-decoration: none; }
.footer a:hover { text-decoration: underline; }
@media (max-width: 600px) {
  .wrap { padding: 40px 20px 80px; }
  h1 { font-size: 26px; }
  .topbar { padding: 12px 18px; font-size: 12px; }
}"""

INDEX_EXTRA_CSS = """
.cards { display: grid; gap: 16px; margin-top: 32px; }
.card {
  display: block;
  padding: 20px 22px;
  background: #fff;
  border: 1px solid rgba(31, 26, 24, 0.1);
  border-radius: 12px;
  text-decoration: none;
  color: #1f1a18;
  transition: border-color 0.15s ease, transform 0.15s ease;
}
.card:hover {
  border-color: #FC822C;
  transform: translateY(-1px);
}
.card-title { font-weight: 700; font-size: 16px; margin-bottom: 4px; }
.card-sub { font-size: 13px; color: #6e6863; }
.lang-section { margin-top: 32px; }
.lang-label {
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 1.2px;
  color: #6e6863;
  text-transform: uppercase;
  margin-bottom: 12px;
}"""

_SECTION = re.compile(r"^\d+\.\s+[A-ZÁÉÍÓÚÜÑ]")

DOCS = [
    {
        "src": "terms_of_service.txt",
        "out": "terms.html",
        "lang": "en",
        "page_title": "Lumi Studio — Terms of Service",
        "alt_href": "terms-es.html",
        "alt_label": "Español",
        "footer_back": "← All legal documents",
    },
    {
        "src": "terms_of_service_es.txt",
        "out": "terms-es.html",
        "lang": "es",
        "page_title": "Lumi Studio — Términos del Servicio",
        "alt_href": "terms.html",
        "alt_label": "English",
        "footer_back": "← Todos los documentos legales",
    },
    {
        "src": "privacy_policy.txt",
        "out": "privacy.html",
        "lang": "en",
        "page_title": "Lumi Studio — Privacy Policy",
        "alt_href": "privacy-es.html",
        "alt_label": "Español",
        "footer_back": "← All legal documents",
    },
    {
        "src": "privacy_policy_es.txt",
        "out": "privacy-es.html",
        "lang": "es",
        "page_title": "Lumi Studio — Política de Privacidad",
        "alt_href": "privacy.html",
        "alt_label": "English",
        "footer_back": "← Todos los documentos legales",
    },
]


def esc(text: str) -> str:
    return html.escape(text, quote=True)


def is_section_heading(line: str) -> bool:
    if re.match(r"^\d+\.\d+", line):
        return False
    if not _SECTION.match(line):
        return False
    rest = line.split(".", 1)[1].strip()
    alpha = [c for c in rest if c.isalpha()]
    if not alpha:
        return False
    upper = sum(1 for c in alpha if c.isupper())
    return upper / len(alpha) > 0.7


def is_lead_line(line: str) -> bool:
    s = line.strip()
    if len(s) < 40:
        return False
    alpha = [c for c in s if c.isalpha()]
    if not alpha:
        return False
    return all(c.isupper() or not c.isalpha() for c in s)


def is_notice_line(line: str) -> bool:
    return line.startswith("NOTA SOBRE LA TRADUCCIÓN")


def parse_body(lines: list[str]) -> str:
    blocks: list[str] = []
    buf: list[str] = []

    def flush() -> None:
        if not buf:
            return
        if len(buf) == 1 and is_lead_line(buf[0]):
            blocks.append(f'<p class="lead">{esc(buf[0])}</p>')
        else:
            inner = "<br>".join(esc(line) for line in buf)
            blocks.append(f"<p>{inner}</p>")
        buf.clear()

    for line in lines:
        if not line.strip():
            flush()
            continue
        if is_section_heading(line):
            flush()
            blocks.append(f"<h2>{esc(line)}</h2>")
        elif is_notice_line(line):
            flush()
            blocks.append(f'<div class="notice">{esc(line)}</div>')
        else:
            buf.append(line)
    flush()
    return "\n".join(blocks)


def read_txt(path: Path) -> list[str]:
    return path.read_text(encoding="utf-8").splitlines()


def card_subtitle(date_line: str, lang: str) -> str:
    if lang == "en" and date_line.startswith("Effective Date:"):
        return "Effective " + date_line.removeprefix("Effective Date:").strip()
    return date_line


def build_document_page(cfg: dict) -> str:
    lines = read_txt(ASSETS / cfg["src"])
    title = lines[0].strip()
    date_line = lines[1].strip()
    body = parse_body(lines[2:])

    referrer = (
        '\n<meta name="referrer" content="no-referrer">'
        if "privacy" in cfg["out"]
        else ""
    )

    return f"""<!DOCTYPE html>
<html lang="{cfg["lang"]}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">{referrer}
<title>{cfg["page_title"]}</title>
<style>
{SHARED_CSS}
</style>
</head>
<body>
<div class="topbar">
  <a href="index.html"><span class="brand">Lumi Studio</span></a>
  <a href="{cfg["alt_href"]}">{cfg["alt_label"]}</a>
</div>
<div class="wrap">
  <h1>{esc(title)}</h1>
  <p class="effective-date">{esc(date_line)}</p>
  {body}
  <div class="footer">
    <p><a href="index.html">{esc(cfg["footer_back"])}</a></p>
  </div>
</div>
</body>
</html>
"""


def build_index() -> str:
    terms_en = read_txt(ASSETS / "terms_of_service.txt")
    terms_es = read_txt(ASSETS / "terms_of_service_es.txt")
    privacy_en = read_txt(ASSETS / "privacy_policy.txt")
    privacy_es = read_txt(ASSETS / "privacy_policy_es.txt")

    en_sub = card_subtitle(terms_en[1].strip(), "en")

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Lumi Studio — Legal</title>
<style>
{SHARED_CSS}{INDEX_EXTRA_CSS}
</style>
</head>
<body>
<div class="topbar">
  <span class="brand">Lumi Studio</span>
  <span>Legal</span>
</div>
<div class="wrap">
  <h1>Legal Documents</h1>
  <p class="effective-date">Documentos Legales</p>

  <div class="lang-section">
    <div class="lang-label">English</div>
    <div class="cards">
      <a class="card" href="terms.html">
        <div class="card-title">Terms of Service</div>
        <div class="card-sub">{esc(en_sub)}</div>
      </a>
      <a class="card" href="privacy.html">
        <div class="card-title">Privacy Policy</div>
        <div class="card-sub">{esc(card_subtitle(privacy_en[1].strip(), "en"))}</div>
      </a>
    </div>
  </div>

  <div class="lang-section">
    <div class="lang-label">Español</div>
    <div class="cards">
      <a class="card" href="terms-es.html">
        <div class="card-title">Términos del Servicio</div>
        <div class="card-sub">{esc(terms_es[1].strip())}</div>
      </a>
      <a class="card" href="privacy-es.html">
        <div class="card-title">Política de Privacidad</div>
        <div class="card-sub">{esc(privacy_es[1].strip())}</div>
      </a>
    </div>
  </div>

  <div class="footer">
    <p>Thunder Matrix, Inc. · <a href="mailto:customer@lumistudio.live">customer@lumistudio.live</a></p>
  </div>
</div>
</body>
</html>
"""


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    for cfg in DOCS:
        out_path = OUT / cfg["out"]
        out_path.write_text(build_document_page(cfg), encoding="utf-8")
        print(f"  wrote {out_path.relative_to(ROOT)}")
    index_path = OUT / "index.html"
    index_path.write_text(build_index(), encoding="utf-8")
    print(f"  wrote {index_path.relative_to(ROOT)}")
    print("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
