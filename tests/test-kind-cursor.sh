#!/usr/bin/env bash
# Los patrones literales con backticks del prompt van entre comillas simples a propósito.
# shellcheck disable=SC2016
# Pruebas de --kind <agy|cursor> en pj-trio (start, --oneshot, --dry-run, --print-kickoff).
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

git init -q "$tmp/HR-DEMO"
git init -q "$tmp/miembro"
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export TRIO_SHARE_DIR="$tmp/noexiste"
export TRIO_SESSION_WAIT_RETRIES=2 TRIO_SESSION_WAIT_INTERVAL=0
export PATH="/usr/bin:/bin"

fallo() { echo "FALLO: $*" >&2; exit 1; }

# 1. --dry-run --kind cursor (trío con --repo)
out="$("$aqui/pj-trio" --dry-run --hard --kind cursor "$tmp/HR-DEMO" 89 --repo "$tmp/miembro" 2>&1)"
grep -q "Kinds: PM='cursor' WK='cursor' RV='cursor'" <<<"$out" || fallo "no reportó Kinds cursor: $out"

pm_line="$(grep 'herdr agent start "pm-miembro-89"' <<<"$out" || true)"
[[ -n "$pm_line" ]] || fallo "falta herdr agent start para pm-miembro-89"
grep -q -- '--kind "cursor"' <<<"$pm_line" || fallo "PM sin --kind cursor: $pm_line"
grep -q -- '--yolo --trust --workspace "'"$tmp"'/miembro" --add-dir "'"$tmp"'/HR-DEMO"' <<<"$pm_line" \
    || fallo "PM sin flags esperados: $pm_line"
# Arranque en 2 pasos (igual que agy): sin prompt posicional para que herdr
# registre el name; el arranque va después por herdr agent prompt.
if grep -qE '(\.cursor/rules/|--dangerously-skip-permissions)' <<<"$pm_line"; then
    fallo "PM cursor no debe llevar prompt posicional ni flags de agy: $pm_line"
fi
grep -qF "herdr agent prompt \"pm-miembro-89\" \"@$tmp/HR-DEMO/.cursor/rules/pm-trio-hr-demo.mdc Lee y segui al pie de la letra las instrucciones de arranque del archivo $tmp/HR-DEMO/.trio/miembro-89/kickoff.md\"" <<<"$out" \
    || fallo "PM sin arranque vía herdr agent prompt con pm-trio-hr-demo.mdc + kickoff: $out"

for rol in wk rv; do
    rline="$(grep "herdr agent start \"${rol}-miembro-89\"" <<<"$out" || true)"
    [[ -n "$rline" ]] || fallo "falta herdr agent start para ${rol}-miembro-89"
    grep -q -- '--kind "cursor"' <<<"$rline" || fallo "$rol sin --kind cursor: $rline"
    grep -q -- '--yolo --trust --workspace "'"$tmp"'/miembro" --add-dir "'"$tmp"'/HR-DEMO"' <<<"$rline" \
        || fallo "$rol sin flags esperados: $rline"
    if grep -qE '(\.cursor/rules/|--dangerously-skip-permissions)' <<<"$rline"; then
        fallo "$rol cursor no debe llevar prompt posicional ni flags de agy: $rline"
    fi
done


# 2. --dry-run --oneshot --kind cursor
out_os="$("$aqui/pj-trio" --dry-run --oneshot --kind cursor "$tmp/HR-DEMO" 89 --repo "$tmp/miembro" 2>&1)"
grep -q "Kinds: OS='cursor'" <<<"$out_os" || fallo "oneshot no reportó Kinds: OS='cursor'"
os_line="$(grep 'herdr agent start "os-miembro-89"' <<<"$out_os" || true)"
[[ -n "$os_line" ]] || fallo "falta herdr agent start para os-miembro-89"
grep -q -- '--kind "cursor"' <<<"$os_line" || fallo "OS sin --kind cursor: $os_line"
grep -q -- '--yolo --trust --workspace "'"$tmp"'/miembro" --add-dir "'"$tmp"'/HR-DEMO"' <<<"$os_line" \
    || fallo "OS sin flags esperados: $os_line"
if grep -qE '(\.cursor/rules/|--dangerously-skip-permissions)' <<<"$os_line"; then
    fallo "OS cursor no debe llevar prompt posicional ni flags de agy: $os_line"
fi
grep -qF "herdr agent prompt \"os-miembro-89\" \"@$tmp/HR-DEMO/.cursor/rules/os-hr-demo.mdc Lee y segui al pie de la letra las instrucciones de arranque del archivo $tmp/HR-DEMO/.trio/miembro-89/kickoff.md\"" <<<"$out_os" \
    || fallo "OS sin arranque vía herdr agent prompt con os-hr-demo.mdc + kickoff: $out_os"

# 2b. Kickoff de OS con --kind cursor: mismo prompt quirúrgico que en agy.
K="$("$aqui/pj-trio" --print-kickoff --oneshot --kind cursor "$tmp/HR-DEMO" 89 --repo "$tmp/miembro")"
grep -q '{{' <<<"$K" && fallo "quedan placeholders en kickoff OS cursor"
grep -q "agente oneshot (OS)" <<<"$K" || fallo "kickoff cursor --oneshot no es el prompt de OS"
grep -q "Door: two-way" <<<"$K" || fallo "kickoff OS cursor sin Door: two-way"
grep -q "Blast Radius: Low" <<<"$K" || fallo "kickoff OS cursor sin Blast Radius: Low"
grep -q "herdr workspace close" <<<"$K" && fallo "kickoff OS cursor cierra su workspace"
grep -q "branch -D issue/89-" <<<"$K" || fallo "kickoff OS cursor no borra la rama local"
K2="$("$aqui/pj-trio" kickoff --oneshot --kind cursor "$tmp/HR-DEMO" 89 --repo "$tmp/miembro")"
[[ "$K" == "$K2" ]] || fallo "kickoff --oneshot --kind cursor no coincide con --print-kickoff"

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

# 3. --kind agy explícito y default sin --kind (contrato agy intacto, incluso con PJ_TRIO_KIND=cursor)
out_agy="$("$aqui/pj-trio" --dry-run --hard --kind agy "$tmp/HR-DEMO" 89 --repo "$tmp/miembro" 2>&1)"
out_def="$(PJ_TRIO_KIND=cursor "$aqui/pj-trio" --dry-run --hard "$tmp/HR-DEMO" 89 --repo "$tmp/miembro" 2>&1)"
for o in "$out_agy" "$out_def"; do
    grep -q "Kinds: PM='agy' WK='agy' RV='agy'" <<<"$o" || fallo "regresión en Kinds agy"
    for rol_u in PM WK RV; do
        grep -q -- "--dangerously-skip-permissions --agent \"${rol_u}-HR-DEMO\"" <<<"$o" \
            || fallo "regresión en --dangerously-skip-permissions --agent ${rol_u}-HR-DEMO: $o"
    done
    if grep -qE -- 'herdr agent start .*(--yolo|--trust|--workspace)' <<<"$o"; then
        fallo "agy no debe imprimir flags de cursor"
    fi
done

# 4. --print-kickoff --kind cursor vs agy
k_cur="$("$aqui/pj-trio" --print-kickoff --hard --kind cursor "$tmp/HR-DEMO" 89 --repo "$tmp/miembro")"
grep -q '{{' <<<"$k_cur" && fallo "quedan placeholders en kickoff cursor"
grep -qF "herdr agent prompt wk-miembro-89 \"@$tmp/HR-DEMO/.cursor/rules/wk-hr-demo.mdc Sos WK del ticket #89." <<<"$k_cur" \
    || fallo "kickoff cursor sin prefijo de regla para WK"
grep -qF "herdr agent prompt rv-miembro-89 \"@$tmp/HR-DEMO/.cursor/rules/rv-hr-demo.mdc Sos RV del ticket #89." <<<"$k_cur" \
    || fallo "kickoff cursor sin prefijo de regla para RV"
grep -q -- '--timeout 600000' <<<"$k_cur" || fallo "kickoff cursor sin --timeout 600000"
grep -q 'wk.md' <<<"$k_cur" || fallo "kickoff cursor sin verificación de wk.md"
grep -q 'rv.md' <<<"$k_cur" || fallo "kickoff cursor sin verificación de rv.md"

k_agy="$("$aqui/pj-trio" --print-kickoff --hard --kind agy "$tmp/HR-DEMO" 89 --repo "$tmp/miembro")"
if grep -q '.cursor/rules/' <<<"$k_agy"; then
    fallo "kickoff agy no debe incluir rutas de .cursor/rules"
fi

# 5. --kind inválido falla rápido
if "$aqui/pj-trio" --dry-run --kind invalido "$tmp/HR-DEMO" 89 2>/dev/null; then
    fallo "aceptó --kind invalido"
fi

# 6. Sin --dry-run, falla rápido si falta cursor-agent (ni PATH ni mise) antes de tocar herdr
mkdir -p "$tmp/bin_no_cursor"
cat > "$tmp/bin_no_cursor/herdr" <<EOF
#!/bin/sh
echo "herdr_called" >> "$tmp/herdr_canary.log"
exit 99
EOF
cat > "$tmp/bin_no_cursor/mise" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$tmp/bin_no_cursor/herdr" "$tmp/bin_no_cursor/mise"
err_missing="$(PATH="$tmp/bin_no_cursor:/usr/bin:/bin" "$aqui/pj-trio" --kind cursor "$tmp/HR-DEMO" 89 2>&1 || true)"
grep -q 'cursor-agent' <<<"$err_missing" || fallo "no reportó falta de cursor-agent: $err_missing"
if [[ -s "$tmp/herdr_canary.log" ]]; then
    fallo "llamó a herdr antes de validar cursor-agent: $(cat "$tmp/herdr_canary.log")"
fi

# 7. Validación vía mise x cursor-agent pasa y avanza hasta herdr
mkdir -p "$tmp/bin_mise"
cp "$tmp/bin_no_cursor/herdr" "$tmp/bin_mise/herdr"
cat > "$tmp/bin_mise/mise" <<'EOF'
#!/bin/sh
if [ "$1" = "x" ] && [ "$2" = "cursor-agent" ]; then
    exit 0
fi
exit 1
EOF
chmod +x "$tmp/bin_mise/mise"
err_mise="$(PATH="$tmp/bin_mise:/usr/bin:/bin" "$aqui/pj-trio" --kind cursor "$tmp/HR-DEMO" 89 2>&1 || true)"
grep -q 'herdr_called' "$tmp/herdr_canary.log" || fallo "con mise x cursor-agent válido no avanzó a herdr: $err_mise"

# 8. Aserción estática (hallazgo real w1–w5, herdr 0.9.5: prompt inline en cursor
# deja al agente sin name): ningún builder del arranque vuelve a embeberlo.
if grep -rn 'trio_kickoff_inline\|kickoff_en_arranque' "$aqui/runtime"; then
    fallo "el runtime vuelve a embeber el arranque inline al iniciar cursor"
fi

echo "OK kind cursor"
