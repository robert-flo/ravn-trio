#!/usr/bin/env bash
# Los patrones literales con backticks del prompt van entre comillas simples a propósito.
# shellcheck disable=SC2016
# Pruebas de pj-trio con flag --oneshot: dry-run, kickoff, fleet y watch.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

git init -q "$tmp/pj-demo"
git init -q "$tmp/miembro"
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export PATH="/usr/bin:/bin"

fallo() { echo "FALLO: $*" >&2; exit 1; }

# 1. --dry-run con --oneshot
out="$("$aqui/pj-trio" --dry-run "$tmp/pj-demo" 42 --repo "$tmp/miembro" --oneshot 2>&1)"

grep -q 'herdr agent start "os-miembro-42"' <<<"$out" || fallo "nombre de agente OS incorrecto"
grep -q -- '--dangerously-skip-permissions --agent "OS-pj-demo"' <<<"$out" || fallo "OS con agy debe incluir --dangerously-skip-permissions y --agent OS-<proyecto>: $out"
grep -q 'herdr tab rename "<id_tab_os>" os' <<<"$out" || fallo "no renombró tab a os"
grep -q 'herdr pane rename "<id_pane_os>" "OS-42"' <<<"$out" || fallo "no renombró pane a OS-42"
grep -q 'Kinds: OS=' <<<"$out" || fallo "no reportó Kinds: OS="
if grep -qE 'herdr tab rename "<id_tab_pm>"|herdr tab create .* wk|herdr tab create .* rv' <<<"$out"; then
    fallo "oneshot creó tabs de wk/rv/pm"
fi
if grep -q 'agent start "pm-' <<<"$out" || grep -q 'agent start "wk-' <<<"$out" || grep -q 'agent start "rv-' <<<"$out"; then
    fallo "oneshot inició agentes pm/wk/rv"
fi
if grep -q -- 'herdr agent start "os-miembro-42".* -i ' <<<"$out"; then
    fallo "OS con agy no debe llevar -i al arrancar"
fi
grep -q 'herdr agent prompt "os-miembro-42" "Lee y segui al pie de la letra las instrucciones de arranque del archivo ' <<<"$out" || fallo "arranque vía herdr agent prompt para OS"

# 2. --print-kickoff con --oneshot
k="$("$aqui/pj-trio" --print-kickoff "$tmp/pj-demo" 42 --repo "$tmp/miembro" --oneshot)"
grep -q '{{' <<<"$k" && fallo "quedan placeholders en trio-os-prompt"
grep -q "agente oneshot (OS)" <<<"$k" || fallo "no es el prompt de OS"
grep -q "$tmp/pj-demo/.trio/miembro-42" <<<"$k" || fallo "carpeta de handoff errónea"
grep -q "os.md" <<<"$k" || fallo "falta referencia a os.md"
grep -q "Door: two-way" <<<"$k" || fallo "falta regla Door: two-way"
grep -q "Blast Radius: Low" <<<"$k" || fallo "falta regla Blast Radius: Low"
# Hallazgo real (w1–w5): el OS cerraba su propio workspace y colgaba
# `herdr agent wait`; el cierre lo hace el PM Orquestador con `pj-trio close`.
if grep -q "herdr workspace close" <<<"$k"; then
    fallo "el prompt de OS no debe cerrar su propio workspace (herdr workspace close)"
fi
grep -q "pj-trio close" <<<"$k" || fallo "el prompt de OS debe dejar el cierre del workspace a pj-trio close"
# Limpieza de la rama local tras borrar el worktree (sin ramas issue/* huérfanas en el bare).
linea_wt="$(grep -n 'worktree remove' <<<"$k" | head -n1 | cut -d: -f1)"
linea_br="$(grep -n 'branch -D issue/42-' <<<"$k" | head -n1 | cut -d: -f1)"
[[ -n "$linea_wt" && -n "$linea_br" ]] || fallo "el prompt de OS no borra la rama local tras worktree remove"
(( linea_br >= linea_wt )) || fallo "el borrado de la rama local debe ir después de worktree remove"
grep -qE "git -C [^ ]+ branch -D issue/42-<slug>" <<<"$k" || fallo "branch -D no apunta a la raíz de worktrees: $(grep 'branch -D' <<<"$k")"

K="$k"
# HR-CLAVIS / ravn-trio#88: OS quirúrgico, sin tdd ni /code-review ni subagentes.
if grep -qE 'Corré la skill `code-review`|`code-review` limpio|pasar code-review|y `tdd` si aplica|Prueba real' <<<"$K"; then
    fallo "el prompt de OS todavía instruye tdd, code-review o Prueba real"
fi
grep -q 'no uses subagentes de ningún tipo, no corras `/code-review` ni `tdd`' <<<"$K" || fallo "el prompt de OS no prohíbe subagentes, /code-review ni tdd"
grep -q 'target liviano del `Makefile`' <<<"$K" || fallo "falta nivel 1 de validación (Makefile)"
grep -q 'comando de verificación declarado en el ticket o en el onboarding' <<<"$K" || fallo "falta nivel 2 de validación (ticket/onboarding)"
grep -qE 'verificación mínima .*reportala en `## Evidence`' <<<"$K" || fallo "falta nivel 3 de validación reportado en ## Evidence"
grep -q 'ravn-wt create' <<<"$K" || fallo "falta worktree con ravn-wt"
grep -q 'sin trailers `Co-authored-by`' <<<"$K" || fallo "falta identidad git sin trailers"
grep -q 'needs-roberto' <<<"$K" || fallo "falta escalado a needs-roberto"
grep -q 'gh pr checks' <<<"$K" || fallo "falta espera de CI"
grep -q 'Nunca uses `push --force` ni `gh pr merge --admin`' <<<"$K" || fallo "falta prohibición de --force/--admin"

# 3. subcomando kickoff con --oneshot
k2="$("$aqui/pj-trio" kickoff "$tmp/pj-demo" 42 --repo "$tmp/miembro" --oneshot)"
[[ "$k" == "$k2" ]] || fallo "subcomando kickoff --oneshot no coincide con start --print-kickoff --oneshot"

# 4. Fleet y Watch reconocen agente os-*
pj_fleet="$tmp/HR-FLEET"
git init -q "$pj_fleet"
cat > "$pj_fleet/proyecto.yml" <<'EOF'
proyecto: HR-FLEET
EOF

mkdir -p "$pj_fleet/.trio/ravn-trio-53"
cat > "$pj_fleet/.trio/ravn-trio-53/status.json" <<'EOF'
{
  "ticket": "ravn-trio-53",
  "estado": "en-curso",
  "paso": "wk",
  "timestamp": "2026-11-17T12:00:00-06:00"
}
EOF

# Mock herdr con agente os-ravn-trio-53 (sin pm-*)
mkdir -p "$tmp/bin_herdr"
cat > "$tmp/bin_herdr/herdr" <<'EOF'
#!/bin/sh
if [ "$1" = "workspace" ] && [ "$2" = "list" ]; then
  cat <<'JSON'
{"result":{"workspaces":[{"workspace_id":"w-os-1","label":"trio HR-FLEET/ravn-trio#53"}]}}
JSON
  exit 0
fi
if [ "$1" = "agent" ] && [ "$2" = "get" ]; then
  name="$3"
  if [ "$name" = "os-ravn-trio-53" ]; then
    cat <<'JSON'
{"result":{"agent":{"name":"os-ravn-trio-53","agent_status":"running","workspace_id":"w-os-1"}}}
JSON
    exit 0
  fi
  echo '{"error":{"code":"agent_not_found"}}'
  exit 1
fi
exit 0
EOF
chmod +x "$tmp/bin_herdr/herdr"

json_fleet="$(PATH="$tmp/bin_herdr:$PATH" "$aqui/pj-trio" fleet "$pj_fleet" --json)"
jq -e '.[] | select(.clave == "ravn-trio-53") | .pm_herdr_status == "running" and .workspace_id == "w-os-1"' <<<"$json_fleet" >/dev/null \
  || fallo "fleet no resolvió agente os-trio-53: $json_fleet"

echo "OK oneshot"
