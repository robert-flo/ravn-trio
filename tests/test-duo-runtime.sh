#!/usr/bin/env bash
# Pruebas del dúo en fleet/watch/resume/close (#103): dueño del paso wk = OS y
# del paso rv (y del resto) = PM, campo modo en fleet --json, cuota del OS,
# relevo del OS/PM y cierre de sesión del dúo. Incluye un status.json sin modo.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fallo() { echo "FALLO: $*" >&2; exit 1; }
ahora="$(date --iso-8601=seconds)"

# ---------- fleet ----------
pj="$tmp/HR-DEMO"
git init -q "$pj"
echo 'proyecto: HR-DEMO' > "$pj/proyecto.yml"
for n in 51 52 53 54 55; do mkdir -p "$pj/.trio/ravn-trio-$n"; done
st() { # $1 clave, resto campos json
  local clave="$1"; shift
  printf '{"ticket":"%s","estado":"en-curso","timestamp":"%s","heartbeat_at":"%s",%s}\n' \
    "$clave" "$ahora" "$ahora" "$*"
}
st ravn-trio-51 '"paso":"wk","modo":"duo","owner":"pm-ravn-trio-51"' \
  > "$pj/.trio/ravn-trio-51/status.json"
st ravn-trio-52 '"paso":"rv","modo":"duo","owner":"pm-ravn-trio-52"' \
  > "$pj/.trio/ravn-trio-52/status.json"
st ravn-trio-53 '"paso":"wk","modo":"hard","owner":"pm-ravn-trio-53"' \
  > "$pj/.trio/ravn-trio-53/status.json"
st ravn-trio-54 '"paso":"wk","owner":"pm-ravn-trio-54"' \
  > "$pj/.trio/ravn-trio-54/status.json"
st ravn-trio-55 '"paso":"wk","modo":"duo","owner":"pm-ravn-trio-55"' \
  > "$pj/.trio/ravn-trio-55/status.json"

mkdir -p "$tmp/bin_f"
cat > "$tmp/bin_f/herdr" <<STUB
#!/usr/bin/env bash
case "\${1:-} \${2:-}" in
  "workspace list")
    echo '{"result":{"workspaces":[{"workspace_id":"w51","label":"trio HR-DEMO/ravn-trio#51"},{"workspace_id":"w52","label":"trio HR-DEMO/ravn-trio#52"},{"workspace_id":"w55","label":"trio HR-DEMO/ravn-trio#55"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent get")
    case "\${3:-}" in
      pm-ravn-trio-51) echo '{"result":{"agent":{"name":"pm-ravn-trio-51","agent_status":"done","workspace_id":"w51","pane_id":"w51:p1"}}}' ;;
      os-ravn-trio-51) echo '{"result":{"agent":{"name":"os-ravn-trio-51","agent_status":"running","workspace_id":"w51","pane_id":"w51:p-os"}}}' ;;
      pm-ravn-trio-52) echo '{"result":{"agent":{"name":"pm-ravn-trio-52","agent_status":"working","workspace_id":"w52","pane_id":"w52:p1"}}}' ;;
      os-ravn-trio-52) echo '{"result":{"agent":{"name":"os-ravn-trio-52","agent_status":"idle","workspace_id":"w52","pane_id":"w52:p-os"}}}' ;;
      os-ravn-trio-55) echo '{"result":{"agent":{"name":"os-ravn-trio-55","agent_status":"running","workspace_id":"w55","pane_id":"w55:p-os"}}}' ;;
      *) exit 1 ;;
    esac
    ;;
  "agent read")
    if [[ "\${3:-}" == "os-ravn-trio-55" ]]; then
      echo '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 3h56m30s.'
    else
      for i in \$(seq 1 40); do echo "linea \$i del panel"; done
    fi
    ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$tmp/bin_f/herdr"

json="$(PATH="$tmp/bin_f:$PATH" "$aqui/pj-trio" fleet "$pj" --json)"
jq -e 'length == 5' <<<"$json" >/dev/null || fallo "esperaba 5 claves en fleet --json: $json"
jq -e '.[] | select(.clave == "ravn-trio-51") |
  .modo == "duo" and .active_agent_target == "os-ravn-trio-51" and .active_herdr_status == "running"' \
  <<<"$json" >/dev/null || fallo "el paso wk del dúo no es del OS: $json"
jq -e '.[] | select(.clave == "ravn-trio-52") |
  .modo == "duo" and .active_agent_target == "pm-ravn-trio-52" and .active_herdr_status == "working"' \
  <<<"$json" >/dev/null || fallo "el paso rv del dúo no es del PM: $json"
jq -e '.[] | select(.clave == "ravn-trio-53") | .modo == "hard"' <<<"$json" >/dev/null \
  || fallo "fleet --json perdió el modo hard: $json"
jq -e '.[] | select(.clave == "ravn-trio-54") | has("modo") == false' <<<"$json" >/dev/null \
  || fallo "fleet --json inventó modo en un oneshot: $json"
jq -e '.[] | select(.clave == "ravn-trio-55") |
  .estado_real == "sin-cuota" and .quota_resets_in == "3h56m30s"' <<<"$json" >/dev/null \
  || fallo "la cuota del OS del dúo no se detectó: $json"

# ---------- watch: PM done esperando al OS no detiene; OS idle sí ----------
pj2="$tmp/HR-IDLE"
git init -q "$pj2"
echo 'proyecto: HR-IDLE' > "$pj2/proyecto.yml"
mkdir -p "$pj2/.trio/ravn-trio-60"
st ravn-trio-60 '"paso":"wk","modo":"duo","owner":"pm-ravn-trio-60"' \
  > "$pj2/.trio/ravn-trio-60/status.json"
mkdir -p "$tmp/bin_w"
cat > "$tmp/bin_w/herdr" <<STUB
#!/usr/bin/env bash
ciclo_f="$tmp/ciclo"
seq_f="$tmp/secuencia"
case "\${1:-} \${2:-}" in
  "workspace list")
    n=\$(( \$(cat "\$ciclo_f" 2>/dev/null || echo 0) + 1 ))
    echo "\$n" > "\$ciclo_f"
    echo '{"result":{"workspaces":[{"workspace_id":"w60","label":"trio HR-IDLE/ravn-trio#60"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent get")
    n=\$(cat "\$ciclo_f" 2>/dev/null || echo 1)
    s="\$(sed -n "\${n}p" "\$seq_f")"
    [[ -n "\$s" ]] || s="\$(tail -n 1 "\$seq_f")"
    echo "{\"result\":{\"agent\":{\"name\":\"\${3:-}\",\"agent_status\":\"\$s\",\"workspace_id\":\"w60\",\"pane_id\":\"w60:p1\"}}}"
    ;;
  "agent read")
    for i in \$(seq 1 30); do echo "linea \$i del panel"; done
    ;;
  "notification show")
    echo "\$*" >> "$tmp/notif.log"
    ;;
  *) exit 1 ;;
esac
STUB
cat > "$tmp/bin_w/inotifywait" <<'STUB'
#!/usr/bin/env bash
sleep 0.1
exit 2
STUB
chmod +x "$tmp/bin_w/herdr" "$tmp/bin_w/inotifywait"

correr_watch() {
  local timeout="$2"
  local -a seq
  read -ra seq <<<"$1"
  printf '%s\n' "${seq[@]}" > "$tmp/secuencia"
  rm -f "$tmp/ciclo" "$tmp/notif.log"
  rc=0
  out="$(PATH="$tmp/bin_w:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj2" --ticket ravn-trio-60 --timeout "$timeout" --json)" || rc=$?
}

correr_watch "working working working" 5
[[ "$rc" -eq 124 ]] || fallo "el PM done esperando al OS working no debía detener: $out"
correr_watch "working idle idle" 30
[[ "$rc" -eq 0 ]] || fallo "el OS idle del dúo debía disparar detenido (rc=$rc): $out"
jq -e '.status == "changed" and .events[0].clave == "ravn-trio-60" and .events[0].estado_real == "detenido"' \
  <<<"$out" >/dev/null || fallo "evento detenido ausente en el dúo: $out"

# ---------- resume ----------
pj3="$tmp/HR-RES"
miembro="$tmp/miembro-repo"
wt="$pj3/repos/miembro-repo/230-demo"
git init -q "$pj3"
git -C "$pj3" config user.name t; git -C "$pj3" config user.email t@t
cat > "$pj3/proyecto.yml" <<'EOF'
proyecto: HR-RES
repos:
  - repo: "robert-flo/miembro-repo"
    dir: "../miembro-repo"
EOF
git init -q "$miembro"
git -C "$miembro" config user.name t; git -C "$miembro" config user.email t@t
git -C "$miembro" remote add origin "https://github.com/robert-flo/miembro-repo.git"
echo hola > "$miembro/README.md"
git -C "$miembro" add README.md
git -C "$miembro" commit -q -m init
git -C "$miembro" worktree add -q -b issue/230-demo "$wt" HEAD
mkdir -p "$pj3/.trio/miembro-repo-230"
st miembro-repo-230 '"paso":"wk","modo":"duo","owner":"pm-miembro-repo-230","session":"230-duo-demo","worktree":"'"$wt"'"' \
  > "$pj3/.trio/miembro-repo-230/status.json"
printf -- '- Hecho: a.\n- Falta: b.\n- Siguiente: c.\n' > "$pj3/.trio/miembro-repo-230/HANDOFF.md"

mkdir -p "$tmp/bin_r"
cat > "$tmp/bin_r/herdr" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--session" ]]; then shift 2; fi
case "${1:-} ${2:-}" in
  "workspace list")
    echo '{"result":{"workspaces":[{"workspace_id":"w230","label":"trio HR-RES/miembro-repo#230"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent get")
    exit 1
    ;;
  "agent read")
    for i in $(seq 1 30); do echo "linea $i del panel"; done
    ;;
  *)
    exit 0
    ;;
esac
STUB
chmod +x "$tmp/bin_r/herdr"
chmod +x "$tmp/bin_r/herdr"

for rol in wk rv; do
  if PATH="$tmp/bin_r:$PATH" "$aqui/pj-trio" resume "$pj3" 230 --repo "$miembro" --role "$rol" >/dev/null 2>"$tmp/err_$rol"; then
    fallo "--role $rol debía fallar en un dúo"
  fi
  grep -q 'no hay WK ni RV' "$tmp/err_$rol" || fallo "el error de --role $rol no es claro: $(cat "$tmp/err_$rol")"
done
dry_os="$(PATH="$tmp/bin_r:$PATH" "$aqui/pj-trio" resume "$pj3" 230 --repo "$miembro" --role os --dry-run 2>&1)"
grep -qF 'agent start "os-miembro-repo-230"' <<<"$dry_os" || fallo "el relevo del dúo no arranca el OS: $dry_os"
grep -q 'tab os' <<<"$dry_os" || fallo "el relevo del OS no va a la pestaña os: $dry_os"
pr_os="$(PATH="$tmp/bin_r:$PATH" "$aqui/pj-trio" resume "$pj3" 230 --repo "$miembro" --role os --print-resume 2>&1)"
grep -q 'Hecho: a' <<<"$pr_os" || fallo "el relevo del OS no carga el HANDOFF: $pr_os"
grep -qF '**Rol:** OS' <<<"$pr_os" || fallo "el relevo del OS no dice su rol: $pr_os"
dry_pm="$(PATH="$tmp/bin_r:$PATH" "$aqui/pj-trio" resume "$pj3" 230 --repo "$miembro" --role pm --dry-run 2>&1)"
grep -qF 'agent start "pm-miembro-repo-230"' <<<"$dry_pm" || fallo "el relevo del PM falló: $dry_pm"

# ---------- close ----------
pj4="$tmp/HR-CLOSE"
git init -q "$pj4"
echo 'proyecto: HR-CLOSE' > "$pj4/proyecto.yml"
mkdir -p "$tmp/bin_c"
mkdir -p "$pj4/.trio/ravn-trio-70"
cat > "$tmp/bin_c/gh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  case "$3" in
    *"/pull/101") echo '{"state":"MERGED","mergedAt":"2026-12-01T12:00:00Z"}'; exit 0 ;;
    *"/pull/102") echo '{"state":"OPEN","mergedAt":null}'; exit 0 ;;
  esac
fi
exit 1
STUB
cat > "$tmp/bin_c/herdr" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$tmp/herdr_close.log"
case "\${1:-} \${2:-}" in
  "session list") echo '{"sessions":[{"name":"70-duo-demo","running":true}]}' ;;
  "session stop"|"session delete") exit 0 ;;
esac
STUB
chmod +x "$tmp/bin_c/gh" "$tmp/bin_c/herdr"

cat > "$pj4/.trio/ravn-trio-70/status.json" <<'EOF'
{
  "ticket": "ravn-trio-70",
  "estado": "hecho",
  "paso": "cierre",
  "modo": "duo",
  "session": "70-duo-demo",
  "pr": "https://github.com/acme/ravn-trio/pull/101"
}
EOF
: > "$tmp/herdr_close.log"
PATH="$tmp/bin_c:/usr/bin:/bin" "$aqui/pj-trio" close "$pj4" ravn-trio-70 >/dev/null
grep -q '^session stop 70-duo-demo$' "$tmp/herdr_close.log" || fallo "el dúo mergeado no detuvo su sesión: $(cat "$tmp/herdr_close.log")"
grep -q '^session delete 70-duo-demo$' "$tmp/herdr_close.log" || fallo "el dúo mergeado no borró su sesión: $(cat "$tmp/herdr_close.log")"

cat > "$pj4/.trio/ravn-trio-70/status.json" <<'EOF'
{
  "ticket": "ravn-trio-70",
  "estado": "en-curso",
  "paso": "merge",
  "modo": "duo",
  "session": "70-duo-demo",
  "pr": "https://github.com/acme/ravn-trio/pull/102"
}
EOF
: > "$tmp/herdr_close.log"
if PATH="$tmp/bin_c:/usr/bin:/bin" "$aqui/pj-trio" close "$pj4" ravn-trio-70 >/dev/null 2>&1; then
  fallo "el dúo con PR abierto debía conservar la sesión"
fi
grep -qE '^session (stop|delete)' "$tmp/herdr_close.log" \
  && fallo "con PR abierto no debía tocar la sesión: $(cat "$tmp/herdr_close.log")" || true

echo "OK duo runtime"
