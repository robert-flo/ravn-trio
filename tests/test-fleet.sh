#!/usr/bin/env bash
# Pruebas de `pj-trio fleet`: tabla, --json, --activos, alias fl y degradación sin herdr.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

# Proyecto temporal con 4 estados distintos en .trio/*/status.json
pj="$tmp/HR-DEMO"
git init -q "$pj"
cat > "$pj/proyecto.yml" <<'EOF'
proyecto: HR-DEMO
EOF

mkdir -p \
  "$pj/.trio/ravn-trio-10" \
  "$pj/.trio/ravn-trio-11" \
  "$pj/.trio/ravn-trio-12" \
  "$pj/.trio/13"

cat > "$pj/.trio/ravn-trio-10/status.json" <<'EOF'
{
  "ticket": "ravn-trio-10",
  "estado": "hecho",
  "paso": "cierre",
  "timestamp": "2026-11-17T08:00:00-06:00",
  "pr": "https://github.com/o/r/pull/10",
  "head": "aaa1111",
  "merge_danger": "two-way / Low"
}
EOF

cat > "$pj/.trio/ravn-trio-11/status.json" <<'EOF'
{
  "ticket": "ravn-trio-11",
  "estado": "en-curso",
  "paso": "wk",
  "timestamp": "2026-11-17T09:00:00-06:00",
  "pr": "https://github.com/o/r/pull/11",
  "head": "bbb2222"
}
EOF

cat > "$pj/.trio/ravn-trio-12/status.json" <<'EOF'
{
  "ticket": "ravn-trio-12",
  "estado": "needs-roberto",
  "paso": "merge",
  "timestamp": "2026-11-17T09:30:00-06:00",
  "pr": "https://github.com/o/r/pull/12",
  "head": "ccc3333",
  "merge_danger": "two-way / High"
}
EOF

# Ticket hecho pero con workspace aún abierto en herdr (debe aparecer en --activos)
cat > "$pj/.trio/13/status.json" <<'EOF'
{
  "ticket": "13",
  "estado": "hecho",
  "paso": "cierre",
  "timestamp": "2026-11-17T09:45:00-06:00"
}
EOF

# Stub de herdr
mkdir -p "$tmp/bin_herdr"
cat > "$tmp/bin_herdr/herdr" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "workspace list")
    cat <<'JSON'
{"id":"cli:workspace:list","result":{"workspaces":[
  {"workspace_id":"w2","label":"trio HR-DEMO/ravn-trio#11"},
  {"workspace_id":"w3","label":"trio HR-DEMO/ravn-trio#12"},
  {"workspace_id":"w4","label":"trio HR-DEMO#13"}
]}}
JSON
    ;;
  "agent get")
    case "${3:-}" in
      pm-ravn-trio-11)
        echo '{"id":"cli:agent:get","result":{"agent":{"name":"pm-ravn-trio-11","agent_status":"running","workspace_id":"w2"}}}'
        ;;
      pm-ravn-trio-12)
        echo '{"id":"cli:agent:get","result":{"agent":{"name":"pm-ravn-trio-12","agent_status":"idle","workspace_id":"w3"}}}'
        ;;
      *)
        exit 1
        ;;
    esac
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$tmp/bin_herdr/herdr"

# 1. Salida tabla por defecto y alias fl
tabla="$(PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet "$pj")"
grep -q 'Fleet — HR-DEMO (4)' <<<"$tabla" || fallo "encabezado tabla inesperado: $tabla"
grep -q 'ravn-trio-10' <<<"$tabla" || fallo "falta ravn-trio-10 en tabla"
grep -q 'ravn-trio-11' <<<"$tabla" || fallo "falta ravn-trio-11 en tabla"
grep -q 'two-way / High' <<<"$tabla" || fallo "falta merge_danger en tabla"

tabla_alias="$(PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fl "$pj")"
[[ "$tabla" == "$tabla_alias" ]] || fallo "alias fl difiere de fleet"

# 2. --json completo con los 10 campos requeridos
json_all="$(PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet "$pj" --json)"
jq -e 'length == 4' <<<"$json_all" >/dev/null || fallo "esperaba 4 elementos en --json: $json_all"
jq -e '
  (.[] | select(.clave == "ravn-trio-10") |
    .ticket == "ravn-trio-10" and .estado == "hecho" and .paso == "cierre" and
    .pm_herdr_status == "cerrado" and .workspace_id == "" and
    .pr == "https://github.com/o/r/pull/10" and .head == "aaa1111" and
    .merge_danger == "two-way / Low" and .timestamp == "2026-11-17T08:00:00-06:00")
  and
  (.[] | select(.clave == "ravn-trio-11") |
    .pm_herdr_status == "running" and .workspace_id == "w2")
  and
  (.[] | select(.clave == "ravn-trio-12") |
    .estado == "needs-roberto" and .pm_herdr_status == "idle" and .workspace_id == "w3")
' <<<"$json_all" >/dev/null || fallo "campos JSON incorrectos: $json_all"

# 3. --activos filtra en-curso, needs-roberto o workspace abierto
json_act="$(PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet "$pj" --activos --json)"
jq -e 'length == 3' <<<"$json_act" >/dev/null || fallo "--activos esperaba 3 elementos: $json_act"
if jq -e '.[] | select(.clave == "ravn-trio-10")' <<<"$json_act" >/dev/null; then
  fallo "ravn-trio-10 (hecho sin workspace) no debía aparecer en --activos"
fi
jq -e '.[] | select(.clave == "13" and .workspace_id == "w4")' <<<"$json_act" >/dev/null \
  || fallo "ticket 13 con workspace abierto debía aparecer en --activos"

# 4. Degradación limpia sin herdr en PATH
mkdir -p "$tmp/bin_noherdr"
for cmd in bash sh dirname basename realpath cat date jq sed awk tr sha1sum cut grep head tput; do
  if bin_path="$(command -v "$cmd" 2>/dev/null)"; then
    ln -sf "$bin_path" "$tmp/bin_noherdr/$cmd"
  fi
done

json_noherdr="$(PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet "$pj" --json)"
jq -e 'length == 4 and all(.[]; .pm_herdr_status == "unavailable" and .workspace_id == "")' <<<"$json_noherdr" >/dev/null \
  || fallo "degradación sin herdr falló: $json_noherdr"

# 5. Proyecto sin .trio
pj_vacio="$tmp/HR-VACIO"
git init -q "$pj_vacio"
json_vacio="$(PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet "$pj_vacio" --json)"
jq -e '. == []' <<<"$json_vacio" >/dev/null || fallo "proyecto vacío debía devolver []: $json_vacio"

# 6. Sin <proyecto>: el Home Repo sale del cwd (o de un ancestro).
json_cwd="$(cd "$pj" && PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet --json)"
[[ "$json_cwd" == "$json_all" ]] || fallo "fleet sin args en el Home Repo debía igualar a la ruta: $json_cwd"
json_sub="$(cd "$pj/.trio/ravn-trio-11" && PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet --activos --json)"
[[ "$json_sub" == "$json_act" ]] || fallo "fleet --activos desde un subdirectorio debía igualar al argumento: $json_sub"
# .trio/ sin proyecto.yml también calza si el directorio es HR-* o pj-*.
pj_solo_trio="$tmp/HR-SOLO-TRIO"
git init -q "$pj_solo_trio"
mkdir -p "$pj_solo_trio/.trio"
json_solo="$(cd "$pj_solo_trio" && PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet --json)"
jq -e '. == []' <<<"$json_solo" >/dev/null || fallo "HR-* con solo .trio/ debía resolver: $json_solo"

# 7. Fuera de un Home Repo, o ambiguo, pide <proyecto>.
rc=0
err="$(cd "$tmp" && PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet --json 2>&1)" || rc=$?
[[ "$rc" -ne 0 ]] || fallo "fuera de un Home Repo fleet debía fallar"
grep -q '<proyecto>' <<<"$err" || fallo "el error debía pedir <proyecto>: $err"
pj_amb="$tmp/HR-UNO"
mkdir -p "$pj_amb"
printf 'proyecto: "HR-DOS"\n' > "$pj_amb/proyecto.yml"
rc=0
err="$(cd "$pj_amb" && PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet 2>&1)" || rc=$?
[[ "$rc" -ne 0 ]] || fallo "nombre HR-* distinto de proyecto: debía ser ambiguo"
grep -q '<proyecto>' <<<"$err" || fallo "el ambiguo debía pedir <proyecto>: $err"

# 8. Con argumento, el cwd no importa.
json_explicito="$(cd / && PATH="$tmp/bin_noherdr" "$aqui/pj-trio" fleet "$pj" --json)"
[[ "$json_explicito" == "$json_noherdr" ]] || fallo "con <proyecto> el cwd no debía cambiar el resultado"

# 9. Ayuda y completion: <proyecto> opcional y nombres HR-*/pj-*.
"$aqui/pj-trio" fleet --help | grep -q 'Si se omite' \
  || fallo "pj-trio fleet --help debe decir que <proyecto> se puede omitir"
comp_out="$(PJ_TRIO_ROOTS="$tmp" bash -c '
  source "'"$aqui"'/runtime/completion/pj-trio.bash"
  COMP_WORDS=(pj-trio fleet "")
  COMP_CWORD=2
  _pj_trio_completion
  printf "%s\n" "${COMPREPLY[@]}"
')"
grep -qx -- '--activos' <<<"$comp_out" || fallo "completion de fleet debe incluir --activos: $comp_out"
grep -qx -- '--json' <<<"$comp_out" || fallo "completion de fleet debe incluir --json: $comp_out"
grep -qx -- 'HR-DEMO' <<<"$comp_out" || fallo "completion de fleet debe incluir HR-DEMO: $comp_out"

# 10. Cruce herdr + worktree git: vivo, sin-cuota, colgado, muerto, trabado y step inferido.
pj_real="$tmp/HR-REAL"
mkdir -p "$pj_real/.trio/ravn-trio-20" \
  "$pj_real/.trio/ravn-trio-21" \
  "$pj_real/.trio/ravn-trio-22" \
  "$pj_real/.trio/ravn-trio-23" \
  "$pj_real/.trio/ravn-trio-24"
git init -q "$pj_real"
cat > "$pj_real/proyecto.yml" <<'EOF'
proyecto: HR-REAL
EOF

# Worktree git temporal con 1 commit adelante de main para ravn-trio-20 (vivo + step=commits)
wt_base="$tmp/wt-origin"
git init -q --initial-branch=main "$wt_base"
git -C "$wt_base" config user.name "Test"
git -C "$wt_base" config user.email "test@example.com"
echo "init" > "$wt_base/a.txt"
git -C "$wt_base" add a.txt && git -C "$wt_base" commit -qm "init"

wt_20="$tmp/wt-20"
git clone -q "$wt_base" "$wt_20"
git -C "$wt_20" config user.name "Test"
git -C "$wt_20" config user.email "test@example.com"
git -C "$wt_20" checkout -qb "issue/20-vivo"
echo "cambio" > "$wt_20/b.txt"
git -C "$wt_20" add b.txt && git -C "$wt_20" commit -qm "feat: avance"

# Worktree sin commits extra para ravn-trio-21 (step=worktree)
wt_21="$tmp/wt-21"
git clone -q "$wt_base" "$wt_21"
git -C "$wt_21" checkout -qb "issue/21-cuota"

now_iso="$(date --iso-8601=seconds)"
old_iso="2020-01-01T00:00:00-06:00"

cat > "$pj_real/.trio/ravn-trio-20/status.json" <<EOF
{"ticket":"ravn-trio-20","estado":"en-curso","paso":"wk","owner":"wk-ravn-trio-20","note":"avanzando","heartbeat_at":"$now_iso","worktree":"$wt_20","timestamp":"$now_iso"}
EOF
cat > "$pj_real/.trio/ravn-trio-21/status.json" <<EOF
{"ticket":"ravn-trio-21","estado":"en-curso","paso":"wk","owner":"wk-ravn-trio-21","heartbeat_at":"$now_iso","worktree":"$wt_21","timestamp":"$now_iso"}
EOF
cat > "$pj_real/.trio/ravn-trio-22/status.json" <<EOF
{"ticket":"ravn-trio-22","estado":"en-curso","paso":"wk","owner":"wk-ravn-trio-22","heartbeat_at":"$old_iso","timestamp":"$old_iso"}
EOF
cat > "$pj_real/.trio/ravn-trio-23/status.json" <<EOF
{"ticket":"ravn-trio-23","estado":"en-curso","paso":"rv","owner":"rv-ravn-trio-23","heartbeat_at":"$now_iso","timestamp":"$now_iso"}
EOF
cat > "$pj_real/.trio/ravn-trio-24/status.json" <<EOF
{"ticket":"ravn-trio-24","estado":"blocked","paso":"wk","note":"falta token","heartbeat_at":"$now_iso","timestamp":"$now_iso"}
EOF

mkdir -p "$tmp/bin_herdr_real"
cat > "$tmp/bin_herdr_real/herdr" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "workspace list")
    cat <<'JSON'
{"id":"cli:workspace:list","result":{"workspaces":[
  {"workspace_id":"w20","label":"trio HR-REAL/ravn-trio#20"},
  {"workspace_id":"w21","label":"trio HR-REAL/ravn-trio#21"},
  {"workspace_id":"w22","label":"trio HR-REAL/ravn-trio#22"},
  {"workspace_id":"w23","label":"trio HR-REAL/ravn-trio#23"},
  {"workspace_id":"w24","label":"trio HR-REAL/ravn-trio#24"}
]}}
JSON
    ;;
  "agent list")
    cat <<'JSON'
{"id":"cli:agent:list","result":{"agents":[
  {"name":"pm-ravn-trio-20","agent_status":"idle","workspace_id":"w20"},
  {"name":"wk-ravn-trio-20","agent_status":"running","workspace_id":"w20"},
  {"name":"pm-ravn-trio-21","agent_status":"idle","workspace_id":"w21"},
  {"name":"wk-ravn-trio-21","agent_status":"running","workspace_id":"w21"},
  {"name":"pm-ravn-trio-22","agent_status":"idle","workspace_id":"w22"},
  {"name":"wk-ravn-trio-22","agent_status":"running","workspace_id":"w22"},
  {"name":"pm-ravn-trio-23","agent_status":"idle","workspace_id":"w23"},
  {"name":"pm-ravn-trio-24","agent_status":"idle","workspace_id":"w24"}
]}}
JSON
    ;;
  "agent get")
    case "${3:-}" in
      wk-ravn-trio-20) echo '{"result":{"agent":{"name":"wk-ravn-trio-20","agent_status":"running","workspace_id":"w20"}}}' ;;
      wk-ravn-trio-21) echo '{"result":{"agent":{"name":"wk-ravn-trio-21","agent_status":"running","workspace_id":"w21"}}}' ;;
      wk-ravn-trio-22) echo '{"result":{"agent":{"name":"wk-ravn-trio-22","agent_status":"running","workspace_id":"w22"}}}' ;;
      rv-ravn-trio-23) echo '{"result":{"agent":{"name":"rv-ravn-trio-23","agent_status":"exited","workspace_id":"w23"}}}' ;;
      pm-ravn-trio-*)  echo '{"result":{"agent":{"name":"'"${3:-}"'","agent_status":"idle","workspace_id":"w20"}}}' ;;
      *) exit 1 ;;
    esac
    ;;
  "agent read")
    case "${3:-}" in
      wk-ravn-trio-21) echo "Error 429: rate limit exceeded, please retry later" ;;
      *) echo "working normally..." ;;
    esac
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$tmp/bin_herdr_real/herdr"

json_real="$(PATH="$tmp/bin_herdr_real:$PATH" "$aqui/pj-trio" fleet "$pj_real" --json)"
jq -e '
  (.[] | select(.clave == "ravn-trio-20") |
    .estado_real == "vivo" and .step == "commits" and .owner == "wk-ravn-trio-20" and
    .note == "avanzando" and .heartbeat_at != "")
  and
  (.[] | select(.clave == "ravn-trio-21") |
    .estado_real == "sin-cuota" and .step == "worktree")
  and
  (.[] | select(.clave == "ravn-trio-22") |
    .estado_real == "colgado")
  and
  (.[] | select(.clave == "ravn-trio-23") |
    .estado_real == "muerto")
  and
  (.[] | select(.clave == "ravn-trio-24") |
    .estado_real == "trabado" and .note == "falta token")
' <<<"$json_real" >/dev/null || fallo "estado_real o step incorrectos en --json: $json_real"

tabla_real="$(PATH="$tmp/bin_herdr_real:$PATH" "$aqui/pj-trio" fleet "$pj_real")"
grep -q 'sin-cuota' <<<"$tabla_real" || fallo "tabla no muestra estado_real sin-cuota: $tabla_real"
grep -q 'commits' <<<"$tabla_real" || fallo "tabla no muestra step commits: $tabla_real"

# 10b. Cuota de agy (texto literal) y agente dueño del paso en --json (#92).
cuota_agy_1='⚠ Individual quota reached. Please upgrade your subscription to increase your limits.'
cuota_agy_2='Resets in 3h56m30s.'
pj_agy="$tmp/HR-AGY"
mkdir -p "$pj_agy/.trio"/ravn-trio-{40,41,42,43,44}
git init -q "$pj_agy"
echo 'proyecto: HR-AGY' > "$pj_agy/proyecto.yml"
for n in 40 41 42 43 44; do
  paso=wk; hb="$now_iso"
  [[ "$n" == 41 ]] && hb="$old_iso"
  [[ "$n" == 43 ]] && paso=rv
  cat > "$pj_agy/.trio/ravn-trio-$n/status.json" <<EOF
{"ticket":"ravn-trio-$n","estado":"en-curso","paso":"$paso","owner":"$paso-ravn-trio-$n","heartbeat_at":"$hb","timestamp":"$hb"}
EOF
done

mkdir -p "$tmp/bin_herdr_agy"
cat > "$tmp/bin_herdr_agy/herdr" <<EOF
#!/usr/bin/env bash
case "\${1:-} \${2:-}" in
  "workspace list")
    echo '{"result":{"workspaces":[{"workspace_id":"w40","label":"trio HR-AGY/ravn-trio#40"},{"workspace_id":"w41","label":"trio HR-AGY/ravn-trio#41"},{"workspace_id":"w42","label":"trio HR-AGY/ravn-trio#42"},{"workspace_id":"w43","label":"trio HR-AGY/ravn-trio#43"},{"workspace_id":"w44","label":"trio HR-AGY/ravn-trio#44"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent get")
    case "\${3:-}" in
      pm-ravn-trio-*) echo '{"result":{"agent":{"name":"'"\${3:-}"'","agent_status":"done","workspace_id":"w40"}}}' ;;
      wk-ravn-trio-4[0-2]) echo '{"result":{"agent":{"name":"'"\${3:-}"'","agent_status":"working","workspace_id":"w40"}}}' ;;
      wk-ravn-trio-44) echo '{"result":{"agent":{"name":"wk-ravn-trio-44","agent_status":"idle","workspace_id":"w44"}}}' ;;
      rv-ravn-trio-43) echo '{"result":{"agent":{"name":"rv-ravn-trio-43","agent_status":"idle","workspace_id":"w43"}}}' ;;
      *) exit 1 ;;
    esac
    ;;
  "agent read")
    case "\${3:-}" in
      wk-ravn-trio-40|wk-ravn-trio-41) printf '%s\n%s\n' '$cuota_agy_1' '$cuota_agy_2' ;;
      wk-ravn-trio-42) printf '%s\n' '⚠ INDIVIDUAL QUOTA REACHED. Please upgrade your subscription.' ;;
      *) echo "working normally..." ;;
    esac
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin_herdr_agy/herdr"

json_agy="$(PATH="$tmp/bin_herdr_agy:$PATH" "$aqui/pj-trio" fleet "$pj_agy" --json --no-gh)"
# Campos nuevos: estado herdr y nombre del agente dueño del paso.
jq -e '
  (.[] | select(.clave == "ravn-trio-43") |
    .active_agent_target == "rv-ravn-trio-43" and .active_herdr_status == "idle" and .pm_herdr_status == "done" and .estado_real == "vivo")
  and
  (.[] | select(.clave == "ravn-trio-44") |
    .active_agent_target == "wk-ravn-trio-44" and .active_herdr_status == "idle" and .pm_herdr_status == "done")
' <<<"$json_agy" >/dev/null || fallo "faltan active_agent_target/active_herdr_status en --json: $json_agy"
# Los campos existentes siguen ahí.
jq -e 'all(.[]; has("clave") and has("ticket") and has("estado") and has("estado_real") and has("paso") and has("step") and has("owner") and has("pm_agent") and has("pm_herdr_status") and has("workspace_id") and has("session") and has("heartbeat_at") and has("note") and has("worktree") and has("branch") and has("last_commit") and has("pr") and has("head") and has("merge_danger") and has("timestamp"))' <<<"$json_agy" >/dev/null \
  || fallo "--json perdió campos existentes: $json_agy"
# Cuota de agy: sin-cuota con latido fresco (40) o vencido (41); Resets in opcional (42 sin él).
jq -e '
  (.[] | select(.clave == "ravn-trio-40") | .estado_real == "sin-cuota" and .quota_resets_in == "3h56m30s")
  and
  (.[] | select(.clave == "ravn-trio-41") | .estado_real == "sin-cuota" and .quota_resets_in == "3h56m30s")
  and
  (.[] | select(.clave == "ravn-trio-42") | .estado_real == "sin-cuota" and .quota_resets_in == "")
  and
  (.[] | select(.clave == "ravn-trio-43" or .clave == "ravn-trio-44") | .quota_resets_in == "")
' <<<"$json_agy" >/dev/null || fallo "cuota de agy no da sin-cuota / quota_resets_in en --json: $json_agy"

# El patrón de agy se aplica siempre aunque el trio.conf del usuario pise TRIO_QUOTA_PATTERNS.
conf_propio="$tmp/trio-propio.conf"
printf 'TRIO_QUOTA_PATTERNS="mi-cuota-propia"\n' > "$conf_propio"
json_agy_conf="$(PJ_TRIO_CONFIG="$conf_propio" PATH="$tmp/bin_herdr_agy:$PATH" "$aqui/pj-trio" fleet "$pj_agy" --json --no-gh)"
jq -e '(.[] | select(.clave == "ravn-trio-40") | .estado_real == "sin-cuota" and .quota_resets_in == "3h56m30s")
  and (.[] | select(.clave == "ravn-trio-43") | .estado_real == "vivo")' <<<"$json_agy_conf" >/dev/null \
  || fallo "con TRIO_QUOTA_PATTERNS propio el patrón de agy debía seguir aplicando: $json_agy_conf"

# 11. Cruce GitHub (gh): pr-abierto, en-review, mergeado -> terminado, y --no-gh / hecho omiten gh.
pj_gh="$tmp/HR-GH"
mkdir -p \
  "$pj_gh/.trio/ravn-trio-30" \
  "$pj_gh/.trio/ravn-trio-31" \
  "$pj_gh/.trio/ravn-trio-32" \
  "$pj_gh/.trio/ravn-trio-33" \
  "$pj_gh/.trio/ravn-trio-34"
git init -q "$pj_gh"
git -C "$pj_gh" remote add origin "https://github.com/o/HR-GH.git"
cat > "$pj_gh/proyecto.yml" <<'EOF'
proyecto: HR-GH
EOF

cat > "$pj_gh/.trio/ravn-trio-30/status.json" <<EOF
{"ticket":"ravn-trio-30","estado":"en-curso","paso":"wk","pr":"https://github.com/o/ravn-trio/pull/30","timestamp":"$now_iso"}
EOF
cat > "$pj_gh/.trio/ravn-trio-31/status.json" <<EOF
{"ticket":"ravn-trio-31","estado":"en-curso","paso":"rv","pr":"https://github.com/o/ravn-trio/pull/31","timestamp":"$now_iso"}
EOF
cat > "$pj_gh/.trio/ravn-trio-32/status.json" <<EOF
{"ticket":"ravn-trio-32","estado":"en-curso","paso":"merge","pr":"https://github.com/o/ravn-trio/pull/32","timestamp":"$now_iso"}
EOF
cat > "$pj_gh/.trio/ravn-trio-33/status.json" <<EOF
{"ticket":"ravn-trio-33","estado":"hecho","paso":"cierre","pr":"https://github.com/o/ravn-trio/pull/33","timestamp":"$now_iso"}
EOF
cat > "$pj_gh/.trio/ravn-trio-34/status.json" <<EOF
{"ticket":"ravn-trio-34","estado":"en-curso","paso":"merge","pr":"https://github.com/o/ravn-trio/pull/34","timestamp":"$now_iso"}
EOF

mkdir -p "$tmp/bin_gh"
gh_log="$tmp/gh_calls.log"
cat > "$tmp/bin_gh/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$gh_log"
case "\${1:-} \${2:-}" in
  "pr view")
    case "\${3:-}" in
      30) echo '{"state":"OPEN","reviewDecision":"","statusCheckRollup":[]}' ;;
      31) echo '{"state":"OPEN","reviewDecision":"REVIEW_REQUIRED","statusCheckRollup":[]}' ;;
      32|34) echo '{"state":"MERGED","reviewDecision":"APPROVED","statusCheckRollup":[]}' ;;
      *) exit 1 ;;
    esac
    ;;
  "issue view")
    case "\${3:-}" in
      32) echo '{"state":"CLOSED"}' ;;
      *) echo '{"state":"OPEN"}' ;;
    esac
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin_gh/gh"

: > "$gh_log"
json_gh="$(PATH="$tmp/bin_gh:$tmp/bin_noherdr" "$aqui/pj-trio" fleet "$pj_gh" --json)"
jq -e '
  (.[] | select(.clave == "ravn-trio-30") | .step == "pr-abierto")
  and
  (.[] | select(.clave == "ravn-trio-31") | .step == "en-review")
  and
  (.[] | select(.clave == "ravn-trio-32") | .step == "mergeado" and .estado_real == "terminado")
  and
  (.[] | select(.clave == "ravn-trio-34") | .step == "mergeado" and .estado_real != "terminado")
' <<<"$json_gh" >/dev/null || fallo "cruce gh incorrecto: $json_gh"

if grep -qE '(^| )33( |$)' "$gh_log"; then
  fallo "no debía consultar gh para ticket hecho (33): $(cat "$gh_log")"
fi

: > "$gh_log"
PATH="$tmp/bin_gh:$tmp/bin_noherdr" "$aqui/pj-trio" fleet "$pj_gh" --no-gh --json >/dev/null
if [[ -s "$gh_log" ]]; then
  fallo "--no-gh no debía invocar gh: $(cat "$gh_log")"
fi

comp_gh="$(PJ_TRIO_ROOTS="$tmp" bash -c '
  source "'"$aqui"'/runtime/completion/pj-trio.bash"
  COMP_WORDS=(pj-trio fleet "")
  COMP_CWORD=2
  _pj_trio_completion
  printf "%s\n" "${COMPREPLY[@]}"
')"
grep -qx -- '--no-gh' <<<"$comp_gh" || fallo "completion de fleet debe incluir --no-gh: $comp_gh"

# Agente vivo sin name en el workspace (arranque cursor inline, herdr 0.9.5):
# fleet lo encuentra por workspace/pane y nunca reporta estado_real=muerto.
pj_sn="$tmp/HR-SINNAME"
git init -q "$pj_sn"
echo 'proyecto: HR-SINNAME' > "$pj_sn/proyecto.yml"
mkdir -p "$pj_sn/.trio/ravn-trio-40" "$pj_sn/.trio/ravn-trio-41"
ahora_sn="$(date --iso-8601=seconds)"
for n in 40 41; do
  cat > "$pj_sn/.trio/ravn-trio-${n}/status.json" <<EOF
{"ticket":"ravn-trio-${n}","estado":"en-curso","paso":"pm","timestamp":"$ahora_sn","heartbeat_at":"$ahora_sn"}
EOF
done
mkdir -p "$tmp/bin_sinname"
cat > "$tmp/bin_sinname/herdr" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "workspace list")
    echo '{"result":{"workspaces":[{"workspace_id":"w40","label":"trio HR-SINNAME/ravn-trio#40"},{"workspace_id":"w41","label":"trio HR-SINNAME/ravn-trio#41"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[{"name":"","agent":"cursor","agent_status":"working","workspace_id":"w40","pane_id":"w40:p1"},{"agent":"cursor","agent_status":"idle","workspace_id":"w41","pane_id":"w41:p1"}]}}'
    ;;
  "pane list")
    echo '{"result":{"panes":[]}}'
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$tmp/bin_sinname/herdr"
json_sn="$(PATH="$tmp/bin_sinname:$PATH" "$aqui/pj-trio" fleet "$pj_sn" --json --no-gh)"
jq -e '
  (.[] | select(.clave == "ravn-trio-40") | .estado_real == "vivo" and .owner == "w40:p1")
  and (.[] | select(.clave == "ravn-trio-41") | .estado_real == "vivo" and .owner == "w41:p1")
' <<<"$json_sn" >/dev/null || fallo "agente vivo sin name clasificado como no vivo: $json_sn"

echo "OK fleet"
