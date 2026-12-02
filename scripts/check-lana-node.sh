#!/usr/bin/env bash
# Auftrags-ID: A-20261201-FLEET-AUDIT (P0, nur lesen)
# Prueft Lana Core und das lokale Modell auf dem aktuellen Linux-Knoten.
# - Hostnamen werden ohne Gross-/Kleinschreibung verglichen (Carpuncle-server == carpuncle-server).
# - Lebendpruefung des Modells ueber /v1/models: llama_cpp.server (Python) hat kein /health,
#   ein 404 dort ist kein Ausfall und wird nur als Hinweis gemeldet.
# - Chattest ueber Core /llm/chat, falls die Route existiert, sonst direkt am Modell
#   (/v1/chat/completions). <think>...</think>-Bloecke werden vor der Auswertung entfernt.
# Aendert nichts. Exitcode 0 = alle Pruefungen PASS, 1 = mindestens ein FAIL, 2 = falscher Knoten.
set -u

knoten=$(hostname -s | tr '[:upper:]' '[:lower:]')
case "$knoten" in
  carpuncle-cloud|carpuncle-server|carpuncle-vps|carpuncle-laptop) ;;
  *) echo "NICHT AUSGEFUEHRT - unbekannter Knoten: $(hostname -s)"; exit 2 ;;
esac

core=${LANA_CORE_URL:-http://127.0.0.1:8030}
modell=${LANA_MODEL_URL:-http://127.0.0.1:8080}
erwartet=LANA_CORE_MODEL_OK
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fehler=0

# Liefert den HTTP-Code; der Antwortkoerper landet in der angegebenen Datei.
abfrage() {
  local ausgabe=$1; shift
  : > "$ausgabe"
  curl -q -sS --noproxy '*' -o "$ausgabe" -w '%{http_code}' "$@" 2>/dev/null || true
}

# Entfernt <think>-Bloecke und liest den Antworttext aus gaengigen Feldern.
antworttext() {
  python3 - "$1" <<'PY'
import json, re, sys
roh = open(sys.argv[1], encoding="utf-8", errors="replace").read()
try:
    d = json.loads(roh)
except ValueError:
    d = roh
if isinstance(d, dict):
    if d.get("choices"):
        c = d["choices"][0]
        d = (c.get("message") or {}).get("content") or c.get("text") or ""
    else:
        d = d.get("response") or d.get("text") or d.get("content") or d.get("answer") or json.dumps(d)
print(re.sub(r"<think>.*?</think>", "", str(d), flags=re.S).strip())
PY
}

echo "Knoten: $knoten ($(hostname -s))"

code=$(abfrage "$tmp/core" -m 5 "$core/health")
if [ "$code" = 200 ]; then
  echo "PASS Lana Core /health: HTTP 200 $(head -c 200 "$tmp/core")"
else
  echo "FAIL Lana Core /health: HTTP ${code:-000}"; fehler=1
fi

code=$(abfrage "$tmp/models" -m 5 "$modell/v1/models")
if [ "$code" = 200 ]; then
  modelle=$(python3 -c 'import json,sys; print(",".join(m.get("id","?") for m in json.load(open(sys.argv[1])).get("data",[])))' "$tmp/models" 2>/dev/null)
  echo "PASS Modell /v1/models: HTTP 200, Modelle: ${modelle:-unbekannt}"
else
  echo "FAIL Modell /v1/models: HTTP ${code:-000}"; fehler=1
fi
code=$(abfrage "$tmp/mhealth" -m 5 "$modell/health")
[ "$code" = 200 ] || echo "INFO Modell /health: HTTP ${code:-000} (llama_cpp.server bietet kein /health; Lebendpruefung ist /v1/models)"

prompt="Antworte exakt mit $erwartet. /no_think"
code=$(abfrage "$tmp/chat" -m 190 -H 'Content-Type: application/json' \
  --data-binary "{\"prompt\":\"$prompt\",\"max_tokens\":256,\"temperature\":0.0}" "$core/llm/chat")
weg="Core /llm/chat"
if [ "$code" = 404 ]; then
  echo "INFO Core /llm/chat: HTTP 404 (Route in dieser Core-Version nicht vorhanden), teste direkt am Modell"
  modell_id=${modelle%%,*}
  code=$(abfrage "$tmp/chat" -m 190 -H 'Content-Type: application/json' \
    --data-binary "{\"model\":\"${modell_id:-default}\",\"messages\":[{\"role\":\"user\",\"content\":\"$prompt\"}],\"max_tokens\":256,\"temperature\":0.0}" \
    "$modell/v1/chat/completions")
  weg="Modell /v1/chat/completions"
fi
if [ "$code" = 200 ]; then
  text=$(antworttext "$tmp/chat")
  if [ "$text" = "$erwartet" ]; then
    echo "PASS Chattest ueber $weg: \"$text\" (<think>-Block entfernt)"
  else
    echo "FAIL Chattest ueber $weg: unerwartete Antwort \"$(printf '%s' "$text" | head -c 120)\""; fehler=1
  fi
else
  echo "FAIL Chattest ueber $weg: HTTP ${code:-000}"; fehler=1
fi

if [ "$fehler" = 0 ]; then echo "status=PASS | changes_applied=false | secrets_printed=false"; else echo "status=FAIL | changes_applied=false | secrets_printed=false"; fi
exit "$fehler"
