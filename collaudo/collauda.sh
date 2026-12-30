#!/bin/bash
# Collaudo automatico: esegue index.html con un finto Firebase in Chrome senza finestra.
# Uso (dalla cartella del progetto):  ./collaudo/collauda.sh        → esito + prove fallite
#                                     ./collaudo/collauda.sh -v     → tutte le prove
# Non tocca il database vero. Esce con codice 1 se una prova fallisce.
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
PROG="$(dirname "$DIR")"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
OUT="$(mktemp -d)"
trap 'pkill -f "$OUT/profilo" 2>/dev/null; rm -rf "$OUT"' EXIT

cp "$DIR/fake-firebase.js" "$DIR/dati-iniziali.js" "$DIR/scenari.js" "$OUT/"
python3 - "$PROG/index.html" "$OUT/app.html" <<'PY' || exit 2
import re, sys
h = open(sys.argv[1], encoding='utf-8').read()
tags = re.findall(r'<script src="https://www\.gstatic\.com/firebasejs/[^"]+"></script>\n?', h)
assert len(tags) == 4, f'script Firebase trovati: {len(tags)} (attesi 4)'
h = h.replace(tags[0], '<script src="fake-firebase.js"></script>\n<script src="dati-iniziali.js"></script>\n', 1)
for t in tags[1:]:
    h = h.replace(t, '', 1)
h = h.replace('</body>', '<pre id="e2e-risultati"></pre><pre id="e2e-pdf" style="display:none"></pre><pre id="e2e-fatture" style="display:none"></pre>\n<script src="cassa-src.js"></script>\n<script src="scenari.js"></script>\n</body>', 1)
open(sys.argv[2], 'w', encoding='utf-8').write(h)
# Pagina del collaboratore (cassa.html): la apre scenari.js in un riquadro con il Firebase finto del gestionale
# (window.__firebaseCollab, con le regole della console) e il codice del link in window.__cassaHash
import json, os
c = open(os.path.join(os.path.dirname(sys.argv[1]), 'cassa.html'), encoding='utf-8').read()
tags = re.findall(r'<script src="https://www\.gstatic\.com/firebasejs/[^"]+"></script>\n?', c)
assert len(tags) == 2, f'cassa.html: script Firebase trovati {len(tags)} (attesi 2)'
c = c.replace(tags[0], '<script>window.addEventListener("error", e => parent.__errori.push("cassa.html: " + (e.message || "errore") + " @ riga " + e.lineno)); window.addEventListener("unhandledrejection", e => parent.__errori.push("cassa.html promise: " + ((e.reason && e.reason.message) || e.reason))); window.firebase = parent.__firebaseCollab;</script>\n', 1).replace(tags[1], '', 1)
assert c.count('const LINK = location.hash;') == 1
c = c.replace('const LINK = location.hash;', 'const LINK = parent.__cassaHash;')
open(os.path.join(os.path.dirname(sys.argv[2]), 'cassa-src.js'), 'w', encoding='utf-8').write('window.__cassaHtml = ' + json.dumps(c) + ';\n')
PY

# Chrome scrive la pagina finale ma poi non si chiude: lo fermiamo appena il file è completo (max 150 s)
perl -e '
  my ($limite, $file, @cmd) = @ARGV;
  my $pid = fork;
  if (!$pid) { open STDERR, ">", "/dev/null"; exec @cmd; exit 1 }
  for (1 .. $limite) {
    sleep 1;
    if (open my $f, "<", $file) { local $/; my $c = <$f>; if (defined $c && $c =~ m{</html>}i) { sleep 1; last } }
  }
  kill 9, $pid; waitpid $pid, 0; exit 0
' 150 "$OUT/dom.html" "$CHROME" --headless=new --disable-gpu --no-first-run --no-default-browser-check \
  --disable-extensions --disable-component-update --use-mock-keychain --user-data-dir="$OUT/profilo" \
  --window-size=1512,900 --virtual-time-budget=150000 --dump-dom "file://$OUT/app.html" > "$OUT/dom.html"

python3 - "$OUT/dom.html" "${1:-}" "$DIR" <<'PY'
import re, sys, html, json, os, subprocess, tempfile
dom = open(sys.argv[1], encoding='utf-8', errors='replace').read()
m = re.search(r'<pre id="e2e-risultati">(.*?)</pre>', dom, re.S)
testo = html.unescape(m.group(1)).strip() if m else ''
if not testo:
    print('NESSUN RISULTATO: gli scenari non sono arrivati in fondo (errore di caricamento o di sintassi?)')
    sys.exit(1)
righe = testo.split('\n')
# Fatture elettroniche prodotte dalle prove (v238): controllo con lo schema ufficiale dell'Agenzia delle Entrate (xmllint, senza rete)
mf = re.search(r'<pre id="e2e-fatture"[^>]*>(.*?)</pre>', dom, re.S)
fatture = json.loads(html.unescape(mf.group(1))) if mf and mf.group(1).strip() else {}
xsd = os.path.join(sys.argv[3], 'fatturapa', 'FatturaPA_v1.2.2.xsd')
ko = 0
with tempfile.TemporaryDirectory() as td:
    for nome, xml in sorted(fatture.items()):
        f = os.path.join(td, os.path.basename(nome))
        open(f, 'w', encoding='utf-8').write(xml)
        r = subprocess.run(['xmllint', '--noout', '--nonet', '--schema', xsd, f], capture_output=True, text=True)
        if r.returncode == 0:
            righe.append('OK       Fattura ' + nome + ': conforme allo schema dell\'Agenzia delle Entrate')
        else:
            ko += 1
            righe.append('FALLITO  Fattura ' + nome + ' NON conforme allo schema: ' + ' | '.join(l for l in r.stderr.strip().split('\n') if 'fails to validate' not in l)[:800])
if not fatture:
    ko += 1
    righe.append('FALLITO  Nessuna fattura elettronica da controllare con lo schema dell\'Agenzia')
if ko:
    righe[0] = 'ESITO: ' + str(ko) + ' prove FALLITE sulle fatture elettroniche (' + righe[0].replace('ESITO: ', '') + ')'
print('\n'.join(righe if sys.argv[2] == '-v' else [r for r in righe if not r.startswith('OK ')]))
sys.exit(1 if 'FALLITE' in righe[0] else 0)
PY
