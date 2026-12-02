#!/usr/bin/env bash
# Pruebas de `pj-trio resume` (alias r): guarda de lease/estado, prompt de relevo, herdr y status.json.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export TRIO_SHARE_DIR="$tmp/no-share" TRIO_OVERRIDE_DIR="$tmp/no-zt"
export TRIO_PANE_SETTLE_SECS="0" TRIO_READY_TIMEOUT="2" TRIO_READY_INTERVAL="0"
unset PJ_TRIO_CONFIG TRIO_LEASE_MINUTES

# Meta-repo y repo miembro con worktree real
pj="$tmp/HR-DEMO"
miembro="$tmp/miembro-repo"
wt="$pj/repos/miembro-repo/230-demo"
mkdir -p "$pj/.trio/miembro-repo-230" "$miembro" "$wt"

git init -q "$pj"
git -C "$pj" config user.name "Test"
git -C "$pj" config user.email "test@example.com"
cat > "$pj/proyecto.yml" <<'EOF'
proyecto: HR-DEMO
repos:
  - repo: "robert-flo/miembro-repo"
    dir: "../miembro-repo"
EOF

git init -q "$miembro"
git -C "$miembro" config user.name "Test"
git -C "$miembro" config user.email "test@example.com"
git -C "$miembro" remote add origin "https://github.com/robert-flo/miembro-repo.git"
echo "hola" > "$miembro/README.md"
git -C "$miembro" add README.md
git -C "$miembro" commit -q -m "init"

git -C "$miembro" worktree add -q -b issue/230-demo "$wt" HEAD
echo "cambio-en-curso" >> "$wt/README.md"

cat > "$pj/.trio/miembro-repo-230/HANDOFF.md" <<'EOF'
- Hecho: esqueleto del comando.
- Falta: conectar pruebas con stubs.
- Siguiente: correr make check.
EOF

cat > "$pj/.trio/miembro-repo-230/kickoff.md" <<'EOF'
Kickoff original del ticket 230.
EOF

# Stubs de herdr y gh controlados por archivo de modo
mkdir -p "$tmp/bin"
herdr_log="$tmp/herdr.log"
mode_file="$tmp/herdr_mode"
echo "vivo" > "$mode_file"

cat > "$tmp/bin/herdr" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$herdr_log"
mode="\$(cat "$mode_file")"
case "\${1:-} \${2:-}" in
  "workspace list")
    if [[ "\$mode" == "no-ws" ]]; then
      echo '{"result":{"workspaces":[]}}'
    else
      echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"trio HR-DEMO/miembro-repo#230"}]}}'
    fi
    ;;
  "agent list")
    echo '{"result":{"agents":[{"name":"wk-miembro-repo-230","agent_status":"running","workspace_id":"w1","pane_id":"p2"}]}}'
    ;;
  "agent get")
    case "\$mode" in
      vivo)
        echo '{"result":{"agent":{"name":"wk-miembro-repo-230","agent_status":"running","interactive_ready":true,"workspace_id":"w1","pane_id":"p2"}}}'
        ;;
      sin-cuota|sin-cuota-agy)
        echo '{"result":{"agent":{"name":"wk-miembro-repo-230","agent_status":"idle","interactive_ready":true,"workspace_id":"w1","pane_id":"p2"}}}'
        ;;
      muerto)
        echo '{"result":{"agent":{"name":"wk-miembro-repo-230","agent_status":"exited","workspace_id":"w1","pane_id":"p2"}}}'
        ;;
      ready-agy)
        echo '{"result":{"agent":{"name":"wk-miembro-repo-230","agent_status":"idle","interactive_ready":true,"workspace_id":"w1","pane_id":"p2"}}}'
        ;;
      ready-cursor)
        echo '{"result":{"agent":{"agent":"cursor","name":"wk-miembro-repo-230","agent_status":"idle","interactive_ready":true,"workspace_id":"w1","pane_id":"p2_new"}}}'
        ;;
      *)
        exit 1
        ;;
    esac
    ;;
  "agent read")
    if [[ "\$mode" == "sin-cuota" ]]; then
      echo "Error 429: quota exceeded"
    elif [[ "\$mode" == "sin-cuota-agy" ]]; then
      echo '⚠ Individual quota reached. Please upgrade your subscription to increase your limits.'
      echo 'Resets in 3h56m30s.'
    elif [[ "\$mode" == "ready-agy" ]]; then
      echo ">"
    elif [[ "\$mode" == "ready-cursor" ]]; then
      # Pantalla real de cursor-agent en herdr 0.9.5: nunca una línea '>' sola.
      printf '  Cursor Agent\n\n  → Plan, search, build anything\n'
    else
      echo "working..."
    fi
    ;;
  "tab list")
    if [[ -f "$tmp/sin_tab_wk" ]]; then
      echo '{"result":{"tabs":[{"tab_id":"t1","label":"pm"}]}}'
    else
      echo '{"result":{"tabs":[{"tab_id":"t1","label":"pm"},{"tab_id":"t2","label":"wk"}]}}'
    fi
    ;;
  "pane list")
    echo '{"result":{"panes":[{"pane_id":"p1","tab_id":"t1"},{"pane_id":"p2","tab_id":"t2"}]}}'
    ;;
  "pane create")
    # herdr 0.9.5 no tiene \`pane create\`: sale con exit 2 (sintaxis inválida).
    echo "error: unrecognized subcommand 'create'" >&2
    exit 2
    ;;
  "pane split")
    echo '{"result":{"pane":{"pane_id":"p2_new"}}}'
    ;;
  "tab create")
    echo '{"result":{"tab":{"tab_id":"t_wk"},"root_pane":{"pane_id":"p_tab"}}}'
    ;;
  "workspace create")
    echo '{"result":{"workspace":{"workspace_id":"w_new"},"tab":{"tab_id":"t_new"},"root_pane":{"pane_id":"p_new"}}}'
    ;;
  "agent wait")
    if [[ "\$mode" == "ready-cursor" && " \$* " == *" --until working "* ]]; then
      echo '{"result":{"agent":{"agent_status":"working"}}}'
    else
      echo '{"ok":true}'
    fi
    ;;
  "pane close"|"pane rename"|"tab rename"|"agent start"|"agent prompt")
    echo '{"ok":true}'
    ;;
  *)
    echo '{"ok":true}'
    ;;
esac
EOF
chmod +x "$tmp/bin/herdr"

cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  echo '{"number":77,"url":"https://github.com/robert-flo/miembro-repo/pull/77","state":"OPEN","title":"PR demo 230","reviewDecision":"REVIEW_REQUIRED","headRefName":"issue/230-demo"}'
elif [[ "${1:-} ${2:-}" == "pr list" ]]; then
  echo '[{"number":77,"url":"https://github.com/robert-flo/miembro-repo/pull/77","state":"OPEN","title":"PR demo 230","reviewDecision":"REVIEW_REQUIRED","headRefName":"issue/230-demo"}]'
fi
EOF
chmod +x "$tmp/bin/gh"

future_iso="$(date -d "+30 minutes" --iso-8601=seconds)"
past_iso="$(date -d "-30 minutes" --iso-8601=seconds)"
now_iso="$(date --iso-8601=seconds)"

write_status() {
  local lease="$1"
  cat > "$pj/.trio/miembro-repo-230/status.json" <<EOF
{
  "ticket": "miembro-repo-230",
  "estado": "en-curso",
  "paso": "wk",
  "owner": "wk-miembro-repo-230",
  "worktree": "$wt",
  "pr": "https://github.com/robert-flo/miembro-repo/pull/77",
  "heartbeat_at": "$now_iso",
  "lease_expires_at": "$lease",
  "timestamp": "$now_iso"
}
EOF
}

# Las esperas de listo/working son reactivas; en los casos sin agente listo
# vencen rápido para no alargar la prueba.
export TRIO_READY_TIMEOUT=1 TRIO_READY_INTERVAL=0 TRIO_KICKOFF_VERIFY_SECS=1

# 1. --help y alias r
help_out="$("$aqui/pj-trio" resume --help)"
grep -qF -- '--print-resume' <<<"$help_out" || fallo "--help no documenta --print-resume"

# 2. Rechaza cuando estado_real == vivo y lease vigente sin --force
echo "vivo" > "$mode_file"
write_status "$future_iso"
if PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor 2>"$tmp/err_vivo"; then
  fallo "debió rechazar cuando estado_real == vivo sin --force"
fi
grep -qi "sigue vivo" "$tmp/err_vivo" || fallo "mensaje inesperado al rechazar vivo: $(cat "$tmp/err_vivo")"

# 3. --print-resume ensambla HANDOFF.md, status.json, contexto git, PR y kickoff.md
echo "sin-cuota" > "$mode_file"
prompt_out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" r "$pj" 230 --repo "$miembro" --kind cursor --print-resume)"
grep -qF -- 'esqueleto del comando' <<<"$prompt_out" || fallo "falta HANDOFF.md en prompt"
grep -qF -- 'miembro-repo-230' <<<"$prompt_out" || fallo "falta status.json en prompt"
grep -qF -- 'issue/230-demo' <<<"$prompt_out" || fallo "falta rama git en prompt"
grep -qF -- 'README.md' <<<"$prompt_out" || fallo "falta diff/status git en prompt"
grep -qF -- 'PR #77: PR demo 230 [OPEN]' <<<"$prompt_out" || fallo "falta estado del PR en prompt"
grep -qF -- 'Kickoff original del ticket 230.' <<<"$prompt_out" || fallo "falta kickoff.md en prompt"

# 4. Relevo inmediato en sin-cuota con --kind cursor, reemplaza panel en herdr y actualiza owner + lease_expires_at
cat > "$pj/.trio/miembro-repo-230/status.json" <<EOF
{
  "ticket": "miembro-repo-230",
  "estado": "en-curso",
  "paso": "wk",
  "owner": "pm-miembro-repo-230",
  "worktree": "$wt",
  "pr": "https://github.com/robert-flo/miembro-repo/pull/77",
  "heartbeat_at": "$now_iso",
  "lease_expires_at": "2020-01-01T00:00:00-06:00",
  "timestamp": "$now_iso"
}
EOF
: > "$herdr_log"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk >/dev/null
grep -qF -- 'pane split p2 --direction right --no-focus --cwd '"$miembro" "$herdr_log" \
  || fallo "no partió el pane viejo con pane split --cwd miembro: $(cat "$herdr_log")"
grep -qF -- 'pane close p2' "$herdr_log" || fallo "no cerró pane previo p2"
if grep -qF -- 'pane create' "$herdr_log"; then
  fallo "invocó pane create (no existe en herdr 0.9.5): $(cat "$herdr_log")"
fi
grep -qE "agent start wk-miembro-repo-230 --kind cursor --pane p2_new -- .*--workspace $miembro --add-dir $pj" "$herdr_log" \
  || fallo "no arrancó cursor con --workspace miembro y --add-dir meta-repo: $(cat "$herdr_log")"
jq -e '.owner == "wk-miembro-repo-230" and .lease_expires_at != "2020-01-01T00:00:00-06:00" and (.lease_expires_at // "") != ""' "$pj/.trio/miembro-repo-230/status.json" >/dev/null \
  || fallo "status.json no actualizó owner y lease_expires_at"

# 5. Relevo con lease vencido aunque herdr diga vivo (sin --force)
echo "vivo" > "$mode_file"
write_status "$past_iso"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor >/dev/null \
  || fallo "debió permitir relevo con lease vencido"

# 5b. Cuota literal de agy (#92) con lease vigente y latido fresco: procede sin --force.
echo "sin-cuota-agy" > "$mode_file"
write_status "$future_iso"
: > "$herdr_log"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk >/dev/null 2>"$tmp/err_agy" \
  || fallo "con estado_real=sin-cuota (texto de agy) debió proceder sin --force: $(cat "$tmp/err_agy")"
grep -qF -- 'agent start wk-miembro-repo-230 --kind cursor' "$herdr_log" \
  || fallo "no lanzó el relevo cursor con sin-cuota de agy: $(cat "$herdr_log")"

# 6. Relevo con --force cuando está vivo y lease vigente
echo "vivo" > "$mode_file"
write_status "$future_iso"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --force >/dev/null \
  || fallo "debió permitir relevo con --force"

# 7. Relevo cuando está muerto
echo "muerto" > "$mode_file"
write_status "$future_iso"
: > "$herdr_log"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk >/dev/null
grep -qF -- 'agent start wk-miembro-repo-230 --kind cursor' "$herdr_log" \
  || fallo "no lanzó relevo cuando estado_real == muerto"

# 8. Relevo cuando no hay workspace en herdr (crea workspace) con --kind agy
echo "no-ws" > "$mode_file"
write_status "$future_iso"
: > "$herdr_log"
# Tras workspace create, herdr pasa a ready-agy para que esperar_agente_listo + agent prompt pasen
mkdir -p "$tmp/bin_agy"
cat > "$tmp/bin_agy/herdr" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-} \${2:-}" == "workspace create" ]]; then
  echo "ready-agy" > "$mode_file"
fi
exec "$tmp/bin/herdr" "\$@"
EOF
chmod +x "$tmp/bin_agy/herdr"
PATH="$tmp/bin_agy:$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind agy --role wk >/dev/null
grep -qF -- 'workspace create --cwd '"$miembro" "$herdr_log" \
  || fallo "no creó workspace cuando faltaba: $(cat "$herdr_log")"
grep -qF -- 'agent start wk-miembro-repo-230 --kind agy --pane p_new -- --dangerously-skip-permissions --agent WK-HR-DEMO --add-dir '"$pj" "$herdr_log" \
  || fallo "no arrancó agy con --dangerously-skip-permissions, --agent y --add-dir: $(cat "$herdr_log")"
grep -qF -- 'agent prompt wk-miembro-repo-230' "$herdr_log" \
  || fallo "no envió prompt de relevo a agy: $(cat "$herdr_log")"

# 9. Sin tab del rol en el workspace abierto: crea la tab con tab create (sin pane split/create)
echo "muerto" > "$mode_file"
write_status "$future_iso"
touch "$tmp/sin_tab_wk"
: > "$herdr_log"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk >/dev/null
grep -qF -- 'tab create --workspace w1 --cwd '"$miembro"' --label wk --no-focus' "$herdr_log" \
  || fallo "no creó la tab wk faltante: $(cat "$herdr_log")"
grep -qF -- 'agent start wk-miembro-repo-230 --kind cursor --pane p_tab' "$herdr_log" \
  || fallo "no arrancó el agente en el pane de la tab nueva: $(cat "$herdr_log")"
if grep -qE -- 'pane (create|split)' "$herdr_log"; then
  fallo "no debía crear ni partir panes con la tab ausente: $(cat "$herdr_log")"
fi
rm -f "$tmp/sin_tab_wk"

# 10. --dry-run anuncia pane split + close (no pane create)
echo "muerto" > "$mode_file"
write_status "$future_iso"
dry_out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk --dry-run)"
grep -qF -- 'pane split' <<<"$dry_out" || fallo "--dry-run no anuncia pane split: $dry_out"
if grep -qF -- 'pane create' <<<"$dry_out"; then
  fallo "--dry-run todavía anuncia pane create: $dry_out"
fi
if grep -qF -- '--dangerously-skip-permissions' <<<"$dry_out"; then
  fallo "--dry-run --kind cursor no debe incluir --dangerously-skip-permissions: $dry_out"
fi
dry_agy="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind agy --role wk --dry-run)"
grep -qF -- '--kind "agy" --pane "<pane_id>" -- --dangerously-skip-permissions --agent WK-HR-DEMO --add-dir '"$pj" <<<"$dry_agy" \
  || fallo "--dry-run --kind agy no incluye --dangerously-skip-permissions: $dry_agy"

# 11. Aserción estática (hallazgo real en herdr 0.9.5: pane create sale con exit 2):
# ningún módulo del runtime vuelve a invocar `herdr pane create`.
if grep -rnE 'pane create' "$aqui/runtime" "$aqui/pj-trio"; then
  fallo "el runtime todavía invoca 'pane create', inexistente en herdr 0.9.5"
fi

# 12. Relevo cursor en 2 pasos (hallazgo real en herdr 0.9.5: con el prompt
# inline `agent start` tardó ~30 s y dejó "name": null). Ahora: agent start sin
# prompt posicional → esperar_agente_listo → agent prompt → agent wait --until working.
echo "muerto" > "$mode_file"
write_status "$future_iso"
: > "$herdr_log"
mkdir -p "$tmp/bin_cursor"
cat > "$tmp/bin_cursor/herdr" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-} \${2:-}" == "agent start" ]]; then
  echo "ready-cursor" > "$mode_file"
fi
exec "$tmp/bin/herdr" "\$@"
EOF
chmod +x "$tmp/bin_cursor/herdr"
PATH="$tmp/bin_cursor:$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --kind cursor --role wk >/dev/null \
  || fallo "relevo cursor en 2 pasos falló"
start_line="$(grep '^agent start wk-miembro-repo-230 --kind cursor' "$herdr_log" || true)"
[[ -n "$start_line" ]] || fallo "no arrancó cursor: $(cat "$herdr_log")"
[[ "$start_line" == *"--yolo --trust --workspace $miembro --add-dir $pj" ]] \
  || fallo "cursor no debe llevar prompt posicional en agent start: $start_line"
[[ "$start_line" != *"Lee y segui"* ]] || fallo "agent start todavía lleva el prompt inline: $start_line"
[[ "$start_line" != *"--dangerously-skip-permissions"* ]] || fallo "cursor no debe llevar --dangerously-skip-permissions: $start_line"
secuencia="$(grep -oE '^agent (start|wait|prompt)' "$herdr_log" | tr '\n' ',')"
[[ "$secuencia" == "agent start,agent wait,agent prompt,agent wait," ]] \
  || fallo "orden esperado start → wait listo → prompt → wait working; fue: $secuencia ($(cat "$herdr_log"))"
grep -qE '^agent wait wk-miembro-repo-230 --until idle --until done --until blocked ' "$herdr_log" \
  || fallo "no esperó a que cursor quede listo: $(cat "$herdr_log")"
grep -qE '^agent prompt wk-miembro-repo-230 @[^ ]*\.cursor/rules/[^ ]+ Lee y segui al pie de la letra las instrucciones de relevo del archivo ' "$herdr_log" \
  || fallo "el agent prompt de cursor no lleva la regla + relevo: $(grep '^agent prompt' "$herdr_log")"
grep -qE '^agent wait wk-miembro-repo-230 --until working --timeout [0-9]+$' "$herdr_log" \
  || fallo "no confirmó el arranque con agent wait --until working: $(cat "$herdr_log")"

# 13. Aserción estática: construir_args_relevo ya no embebe el prompt para cursor.
if sed -n '/^construir_args_relevo()/,/^}/p' "$aqui/runtime/scripts/resume" | grep -q 'Lee y segui'; then
  fallo "construir_args_relevo todavía manda el prompt inline en agent start"
fi

echo "OK resume"
