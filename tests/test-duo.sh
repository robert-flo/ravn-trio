#!/usr/bin/env bash
# Pruebas del dúo por defecto y --hard (#101): start, dry-run, --hard --oneshot
# rechazado, campo modo en status.json y sesión persistente del dúo.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export PJ_TRIO_PM_PROMPT="$aqui/trio-pm-prompt.md"
export PJ_TRIO_OS_PROMPT="$aqui/trio-os-prompt.md"
export PJ_TRIO_DUO_PROMPT="$aqui/trio-duo-prompt.md"
export TRIO_PANE_SETTLE_SECS=0 TRIO_READY_TIMEOUT=2 TRIO_READY_INTERVAL=0 TRIO_KICKOFF_VERIFY_SECS=0
export TRIO_SESSION_WAIT_RETRIES=10 TRIO_SESSION_WAIT_INTERVAL=0

pj="$tmp/HR-DEMO"
miembro="$tmp/miembro"
git init -q "$pj"
cat > "$pj/proyecto.yml" <<'EOF'
proyecto: HR-DEMO
EOF
git init -q "$miembro"

mkdir -p "$tmp/bin"
cat > "$tmp/bin/agy" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "agents" ]]; then
  printf 'PM-HR-DEMO\nWK-HR-DEMO\nRV-HR-DEMO\nOS-HR-DEMO\n'
fi
exit 0
STUB
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${GH_LOG:-/dev/null}"
exit 1
STUB
chmod +x "$tmp/bin/agy" "$tmp/bin/gh"

herdr_log="$tmp/herdr.log"
ws_state="$tmp/ws_state"
export HERDR_LOG="$herdr_log"
export STUB_DIR="$tmp/stub"
mkdir -p "$STUB_DIR"
cat > "$tmp/bin/herdr" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$HERDR_LOG"
session=""
if [[ "\${1:-}" == "--session" ]]; then
  session="\$2"
  shift 2
fi
case "\${1:-} \${2:-}" in
  "integration status")
    echo "agy: installed"
    ;;
  "workspace list")
    if [[ -f "$ws_state" ]]; then
      echo '{"result":{"workspaces":[{"workspace_id":"w24","label":"trio HR-DEMO/miembro#42"}]}}'
    else
      echo '{"result":{"workspaces":[]}}'
    fi
    ;;
  "workspace create")
    touch "$ws_state"
    echo '{"result":{"workspace":{"workspace_id":"w24"},"tab":{"tab_id":"t-root"},"root_pane":{"pane_id":"w24:p1"}}}'
    ;;
  "tab list")
    if [[ -f "$ws_state" ]]; then
      if [[ -f "$STUB_DIR/os_tab" ]]; then
        echo '{"result":{"tabs":[{"tab_id":"t-pm","label":"pm"},{"tab_id":"t-os","label":"os"}]}}'
      else
        echo '{"result":{"tabs":[{"tab_id":"t-pm","label":"pm"}]}}'
      fi
    else
      echo '{"result":{"tabs":[]}}'
    fi
    ;;
  "tab create")
    lbl=""
    args=("\$@")
    for ((i=0; i<\${#args[@]}; i++)); do
      [[ "\${args[\$i]}" == "--label" ]] && lbl="\${args[\$((i+1))]:-}"
    done
    echo "{\"result\":{\"tab\":{\"tab_id\":\"t-\${lbl:-x}\"},\"root_pane\":{\"pane_id\":\"w24:p-\${lbl:-x}\"}}}"
    ;;
  "tab rename"|"pane rename")
    echo '{"result":{"ok":true}}'
    ;;
  "pane list")
    echo '{"result":{"panes":[{"pane_id":"w24:p1","tab_id":"t-pm"},{"pane_id":"w24:p-os","tab_id":"t-os"}]}}'
    ;;
  "pane get")
    echo '{"result":{"pane":{}}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent start")
    name="\${3:-}"
    touch "\$STUB_DIR/agent_\${name}_ready"
    echo "{\"result\":{\"agent\":{\"name\":\"\$name\",\"interactive_ready\":true,\"agent_status\":\"idle\"}}}"
    ;;
  "agent get")
    target="\${3:-}"
    if [[ -f "\$STUB_DIR/agent_\${target}_ready" ]]; then
      echo "{\"result\":{\"agent\":{\"name\":\"\$target\",\"agent_status\":\"idle\",\"interactive_ready\":true,\"workspace_id\":\"w24\",\"pane_id\":\"w24:p1\"}}}"
    else
      echo '{"error":{"code":"agent_not_found"}}'
      exit 1
    fi
    ;;
  "agent read")
    echo ">"
    ;;
  "agent prompt")
    echo '{"result":{"ok":true}}'
    ;;
  "agent wait")
    echo '{"result":{"agent":{"agent_status":"working"}}}'
    ;;
  "notification show")
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
STUB
chmod +x "$tmp/bin/herdr"

# 1. Sin flags de modo: dúo (pm + os), sin WK ni RV, sesión persistente.
out="$(PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --dry-run "$pj" 42 --repo "$miembro" 2>&1)"
grep -q 'Kinds: PM=.agy. OS=.agy.' <<<"$out" || fallo "no reportó Kinds del dúo: $out"
grep -qF 'agent start "pm-miembro-42" --kind "agy" --pane "<id_pane_pm>"' <<<"$out" || fallo "falta agent start del PM: $out"
grep -qF 'agent start "os-miembro-42" --kind "agy" --pane "<id_pane_os>"' <<<"$out" || fallo "falta agent start del OS: $out"
grep -q -- '--dangerously-skip-permissions --agent "OS-HR-DEMO"' <<<"$out" \
  || fallo "el OS en agy debe llevar --dangerously-skip-permissions --agent OS-<proyecto>: $out"
grep -q -- '--dangerously-skip-permissions --agent "PM-HR-DEMO"' <<<"$out" \
  || fallo "el PM en agy debe llevar --dangerously-skip-permissions --agent PM-<proyecto>: $out"
grep -q 'tab rename "<id_tab_pm>" pm' <<<"$out" || fallo "falta tab pm: $out"
grep -q -- '--label os --no-focus' <<<"$out" || fallo "falta tab os: $out"
grep -q 'pane rename "<id_pane_os>" "OS-42"' <<<"$out" || fallo "falta pane OS-42: $out"
if grep -qE -- '--label (wk|rv)|agent start "(wk|rv)-|WK-42|RV-42' <<<"$out"; then
  fallo "el dúo arrancó WK o RV: $out"
fi
grep -q 'herdr session attach ' <<<"$out" || fallo "el dúo debe usar sesión persistente: $out"
if grep -qF 'Arranque ya enviado' <<<"$out"; then
  fallo "dry-run no debía decidir el reenvío"
fi
# 2. --dry-run --hard: el trío de siempre, sin OS ni sesión (no es spec).
out_hard="$(PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --dry-run --hard "$pj" 42 --repo "$miembro" 2>&1)"
grep -q 'Kinds: PM=.agy. WK=.agy. RV=.agy.' <<<"$out_hard" || fallo "--hard no reportó Kinds del trío: $out_hard"
grep -q -- '--label wk --no-focus' <<<"$out_hard" || fallo "--hard sin tab wk: $out_hard"
grep -q -- '--label rv --no-focus' <<<"$out_hard" || fallo "--hard sin tab rv: $out_hard"
grep -q 'agent start "wk-miembro-42"' <<<"$out_hard" || fallo "--hard sin agent start del WK: $out_hard"
grep -q 'agent start "rv-miembro-42"' <<<"$out_hard" || fallo "--hard sin agent start del RV: $out_hard"
grep -q 'pane rename "<id_pane_wk>" "WK-42"' <<<"$out_hard" || fallo "--hard sin pane WK-42: $out_hard"
if grep -qE -- '--label os|agent start "os-|OS-42' <<<"$out_hard"; then
  fallo "--hard arrancó el OS: $out_hard"
fi
if grep -q 'herdr session attach' <<<"$out_hard"; then
  fallo "--hard sin --spec no debía tener sesión persistente: $out_hard"
fi
grep -q 'herdr workspace focus <simulado>' <<<"$out_hard" || fallo "--hard sin sesión debía sugerir workspace focus: $out_hard"

# 3. --hard con --oneshot falla sin tocar herdr.
: > "$herdr_log"
if PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --hard --oneshot "$pj" 42 --repo "$miembro" 2>"$tmp/err_ho"; then
  fallo "--hard --oneshot debía fallar"
fi
grep -q -- '--hard' "$tmp/err_ho" || fallo "el error de --hard --oneshot no menciona --hard: $(cat "$tmp/err_ho")"
[[ ! -s "$herdr_log" ]] || fallo "--hard --oneshot tocó herdr antes de fallar: $(cat "$herdr_log")"

# 4. Arranque real del dúo: PM y OS en agy, sin WK ni RV, status.json con modo duo y sesión.
rm -rf "$STUB_DIR" "$ws_state" "$pj/.trio"
mkdir -p "$STUB_DIR"
: > "$herdr_log"
PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" "$pj" 42 --repo "$miembro" >/dev/null 2>&1
grep -qF 'agent start pm-miembro-42 --kind agy --pane w24:p1 -- --dangerously-skip-permissions --agent PM-HR-DEMO' "$herdr_log" \
  || fallo "dúo: el PM no arrancó como corresponde: $(cat "$herdr_log")"
grep -qF 'agent start os-miembro-42 --kind agy --pane w24:p-os -- --dangerously-skip-permissions --agent OS-HR-DEMO' "$herdr_log" \
  || fallo "dúo: el OS no arrancó como corresponde: $(cat "$herdr_log")"
if grep -qE 'agent start (wk|rv)-' "$herdr_log"; then
  fallo "dúo: arrancó WK o RV: $(cat "$herdr_log")"
fi
grep -qF 'agent prompt pm-miembro-42 Lee y segui al pie de la letra las instrucciones de arranque del archivo ' "$herdr_log" \
  || fallo "dúo: no envió el kickoff al PM: $(cat "$herdr_log")"
if grep -qE 'agent prompt os-' "$herdr_log"; then
  fallo "dúo: le envió el kickoff de PM al OS: $(cat "$herdr_log")"
fi
status_duo="$pj/.trio/miembro-42/status.json"
[[ -f "$status_duo" ]] || fallo "dúo: no escribió status.json"
jq -e '.modo == "duo"' "$status_duo" >/dev/null || fallo "dúo: status.json sin modo duo: $(cat "$status_duo")"
jq -e '.session == "spec-42"' "$status_duo" >/dev/null \
  || fallo "dúo: status.json sin la sesión persistente: $(cat "$status_duo")"

# 5. trio-status conserva el modo en escrituras posteriores y rechaza modos inválidos.
"$aqui/trio-status" "$pj/.trio/miembro-42" en-curso wk
jq -e '.modo == "duo" and .paso == "wk"' "$status_duo" >/dev/null || fallo "trio-status perdió el modo duo"
if "$aqui/trio-status" --dry-run --modo invalido "$pj/.trio/miembro-42" en-curso wk 2>/dev/null; then
  fallo "trio-status aceptó --modo invalido"
fi

# 6. Arranque real con --hard: trío completo y modo hard.
rm -rf "$STUB_DIR" "$ws_state" "$pj/.trio"
mkdir -p "$STUB_DIR"
: > "$herdr_log"
PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --hard "$pj" 42 --repo "$miembro" >/dev/null 2>&1
grep -qF 'agent start wk-miembro-42 --kind agy' "$herdr_log" || fallo "--hard: no arrancó el WK: $(cat "$herdr_log")"
grep -qF 'agent start rv-miembro-42 --kind agy' "$herdr_log" || fallo "--hard: no arrancó el RV: $(cat "$herdr_log")"
if grep -qE 'agent start os-' "$herdr_log"; then
  fallo "--hard: arrancó el OS: $(cat "$herdr_log")"
fi
jq -e '.modo == "hard"' "$pj/.trio/miembro-42/status.json" >/dev/null \
  || fallo "--hard: status.json sin modo hard: $(cat "$pj/.trio/miembro-42/status.json")"

# 7. status.json sin modo: trio-status no inventa uno y el archivo sigue válido.
mkdir -p "$pj/.trio/miembro-99"
printf '{"ticket":"miembro-99","estado":"en-curso","paso":"wk"}\n' > "$pj/.trio/miembro-99/status.json"
"$aqui/trio-status" "$pj/.trio/miembro-99" en-curso rv
if jq -e 'has("modo")' "$pj/.trio/miembro-99/status.json" >/dev/null; then
  fallo "trio-status inventó un modo: $(cat "$pj/.trio/miembro-99/status.json")"
fi

# 8. Idempotencia del dúo: reusa workspace y tabs pm/os sin duplicar nada.
rm -rf "$STUB_DIR"
mkdir -p "$STUB_DIR"
touch "$ws_state" "$STUB_DIR/os_tab"
: > "$herdr_log"
PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" "$pj" 42 --repo "$miembro" >/dev/null 2>&1
if grep -q 'workspace create' "$herdr_log"; then
  fallo "dúo: recreó el workspace en la segunda corrida: $(cat "$herdr_log")"
fi
if grep -q 'tab create' "$herdr_log"; then
  fallo "dúo: creó tabs en la segunda corrida: $(cat "$herdr_log")"
fi
grep -qF 'agent start pm-miembro-42 --kind agy --pane w24:p1' "$herdr_log" || fallo "dúo: no reusó el pane del PM: $(cat "$herdr_log")"
grep -qF 'agent start os-miembro-42 --kind agy --pane w24:p-os' "$herdr_log" || fallo "dúo: no reusó el pane del OS: $(cat "$herdr_log")"

# 9. Los roles de cada modo salen de un solo lugar (sin listas PM WK RV sueltas).
cuenta="$(grep -rn 'PM WK RV' "$aqui/runtime" | wc -l)"
[[ "$cuenta" -eq 1 ]] || fallo "hay $cuenta listas PM WK RV sueltas; deben salir de trio_roles_modo: $(grep -rn 'PM WK RV' "$aqui/runtime")"
grep -q 'trio_roles_modo' "$aqui/runtime/scripts/start" || fallo "start no usa trio_roles_modo"

# 10. El kickoff del dúo se renderiza desde trio-duo-prompt.md, sin marcadores.
k="$(PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --print-kickoff "$pj" 42 --repo "$miembro")"
if grep -q '{{' <<<"$k"; then
  fallo "quedan marcadores sin resolver en el kickoff del dúo"
fi
grep -q 'Sos el PM del dúo' <<<"$k" || fallo "el kickoff del dúo no viene de trio-duo-prompt.md"
k2="$(PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" kickoff "$pj" 42 --repo "$miembro")"
[[ "$k" == "$k2" ]] || fallo "el subcomando kickoff difiere de --print-kickoff en dúo"
k_hard="$(PATH="$tmp/bin:/usr/bin:/bin" "$aqui/pj-trio" --print-kickoff --hard "$pj" 42 --repo "$miembro")"
grep -q 'Sos el PM del trío' <<<"$k_hard" || fallo "--hard no renderiza trio-pm-prompt.md"
if grep -q 'Sos el PM del dúo' <<<"$k_hard"; then
  fallo "--hard renderizó el prompt del dúo"
fi

# 11. make install y el CI incluyen trio-duo-prompt.md.
grep -q 'trio-duo-prompt.md' "$aqui/Makefile" || fallo "make install no instala trio-duo-prompt.md"
grep -q 'trio-duo-prompt.md' "$aqui/.github/workflows/ci.yml" || fallo "el job install del CI no verifica trio-duo-prompt.md"
grep -q -- '--hard' "$aqui/runtime/commands.tsv" || fallo "commands.tsv sin --hard"

echo "OK dúo por defecto y --hard"
