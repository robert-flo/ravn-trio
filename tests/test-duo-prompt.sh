#!/usr/bin/env bash
# Pruebas estáticas del prompt del dúo (#102): flujo del PM de punta a punta,
# /codebase-design una vez por spec, revisión en línea sin subagentes, regla de
# merge de dos condiciones, cierre; sin marcadores sin resolver.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export PATH="/usr/bin:/bin"
fallo() { echo "FALLO: $*" >&2; exit 1; }

git init -q "$tmp/HR-CLAVIS"
git -C "$tmp/HR-CLAVIS" remote add origin "https://github.com/robert-flo/HR-CLAVIS.git"
git init -q "$tmp/miembro"
git -C "$tmp/miembro" remote add origin "https://github.com/robert-flo/miembro.git"

# gh simulado: el ticket 98 es un spec (etiqueta spec y título); el resto no.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
if [[ "\$*" == *"--json labels"* ]]; then
  if [[ "\$*" == *"98 -R"* ]]; then echo spec; fi
  exit 0
fi
if [[ "\$*" == *"--json title"* ]]; then
  if [[ "\$*" == *"98 -R"* ]]; then echo "Spec de prueba"; fi
  exit 0
fi
exit 1
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

# 1. Dúo por defecto con spec: el flujo completo.
k="$("$aqui/pj-trio" --print-kickoff "$tmp/HR-CLAVIS" 98 --repo "$tmp/miembro")"
grep -q '{{' <<<"$k" && fallo "quedan placeholders en el kickoff del dúo"
grep -qF 'Modo dúo:' <<<"$k" || fallo "falta la apertura literal Modo dúo:"
grep -q '/codebase-design' <<<"$k" || fallo "falta /codebase-design (diseño del spec)"
grep -qF 'Flujo de spec' <<<"$k" || fallo "falta el flujo de spec"
grep -qF 'specs/98-<slug>' <<<"$k" || fallo "falta la rama del spec"
grep -qF 'Flujo de ticket' <<<"$k" || fallo "falta el flujo de ticket suelto"
grep -qF 'Flujo de ticket (suelto)' <<<"$k" || fallo "falta el flujo de ticket suelto"
grep -qF 'two-way' <<<"$k" || fallo "falta la regla de merge (two-way)"
grep -qF 'Blast Radius: Low' <<<"$k" || fallo "falta la regla de merge (Blast Radius: Low)"
grep -qF -- '--match-head-commit' <<<"$k" || fallo "falta --match-head-commit en la regla de merge"
grep -qF 'ready-to-merge' <<<"$k" || fallo "falta ready-to-merge cuando la regla no se cumple"
grep -qF 'needs-roberto' <<<"$k" || fallo "falta needs-roberto"
grep -qF 'gh pr comment' <<<"$k" || fallo "falta la revisión publicada como comentario del PR"
grep -qF 'eje de estándares' <<<"$k" || fallo "falta el eje de estándares en la revisión"
grep -qF 'eje de spec' <<<"$k" || fallo "falta el eje de spec en la revisión"
grep -qF 'workspace close' <<<"$k" || fallo "falta el cierre del workspace"
grep -qF 'mergeá vos tu sub-PR' <<<"$k" || fallo "falta que el OS mergea su sub-PR"
grep -qF 'comprobá vos el merge en GitHub' <<<"$k" \
  || fallo "falta la comprobación del merge del sub-PR antes del siguiente"
grep -qF 'os.md' <<<"$k" || fallo "falta os.md como entrega del OS"
if grep -q 'Spec Code Reviewer' <<<"$k"; then fallo "el dúo no debe nombrar subagentes"; fi
if grep -q '/code-review' <<<"$k"; then fallo "el dúo no debe usar /code-review"; fi
if grep -q '{{AGENTE_WK}}\|{{AGENTE_RV}}' <<<"$k"; then fallo "el dúo no debe despachar a WK ni RV"; fi
if grep -qE 'Sos (WK|RV)' <<<"$k"; then fallo "el dúo nombra roles del trío"; fi
if [[ "$(grep -c 'Modo dúo:' <<<"$k")" -lt 2 ]]; then fallo "el encargo al OS debe abrir con Modo dúo: en ambos flujos"; fi

# 2. Ticket suelto en dúo: sin diseño, con revisión y merge.
k2="$("$aqui/pj-trio" --print-kickoff "$tmp/HR-CLAVIS" 42 --repo "$tmp/miembro")"
grep -q '{{' <<<"$k2" && fallo "quedan placeholders en el kickoff dúo de un trivial"
grep -qF '(Sin paso de diseño.)' <<<"$k2" || fallo "un trivial debe saltar el diseño"
grep -qF 'Modo dúo:' <<<"$k2" || fallo "el encargo del trivial debe abrir con Modo dúo:"
grep -qF -- '--match-head-commit' <<<"$k2" || fallo "el trivial debe mergear con la regla de dos condiciones"

# 3. --kind cursor: el prefijo de reglas del OS queda resuelto.
k3="$("$aqui/pj-trio" --print-kickoff --kind cursor "$tmp/HR-CLAVIS" 42 --repo "$tmp/miembro")"
grep -q '{{' <<<"$k3" && fallo "quedan placeholders en el kickoff dúo con cursor"
grep -q '.cursor/rules/' <<<"$k3" || fallo "el OS en cursor no carga su prefijo de reglas"

# 4. --hard con spec: el trío suma el diseño antes de despachar al WK, sin cambiar lo demás.
kh="$("$aqui/pj-trio" --print-kickoff --hard "$tmp/HR-CLAVIS" 98 --repo "$tmp/miembro")"
grep -q '{{' <<<"$kh" && fallo "quedan placeholders en el kickoff del trío"
grep -q '/codebase-design' <<<"$kh" || fallo "--hard spec: falta /codebase-design antes de despachar"
grep -q '/implement-spec' <<<"$kh" || fallo "--hard spec: el injerto del WK cambió"
grep -qF 'APRUEBO' <<<"$kh" || fallo "--hard: desapareció el flujo de revisión del RV"

# 5. El diseño va antes de despachar: orden en el texto del dúo.
pos_dis="$(grep -bo '/codebase-design' <<<"$k" | head -1 | cut -d: -f1)"
pos_enc="$(grep -bo 'Modo dúo: sub-issue' <<<"$k" | head -1 | cut -d: -f1)"
[[ -n "$pos_dis" && -n "$pos_enc" && "$pos_dis" -lt "$pos_enc" ]] \
  || fallo "el diseño debe aparecer antes del primer encargo al OS"

echo "OK duo prompt"
