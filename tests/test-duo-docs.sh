#!/usr/bin/env bash
# Pruebas estáticas de la documentación del dúo (#105): README, AGENTS.md y el
# plugin de herdr mencionan trio-duo-prompt.md / el dúo y la versión subió.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fallo() { echo "FALLO: $*" >&2; exit 1; }

# 1. README: dúo, --hard, --oneshot, modo, PJ_TRIO_DUO_PROMPT y el prompt en el árbol.
r="$aqui/README.md"
grep -q 'trio-duo-prompt.md' "$r" || fallo "el README no lista trio-duo-prompt.md"
grep -q 'PJ_TRIO_DUO_PROMPT' "$r" || fallo "el README no documenta PJ_TRIO_DUO_PROMPT"
grep -q '"modo": "duo"' "$r" || fallo "el README no documenta el campo modo"
for pal in '\-\-hard' '\-\-oneshot' 'dúo'; do
  grep -q "$pal" "$r" || fallo "el README no menciona $pal"
done
if grep -q 'TRIO_MODO' "$r"; then fallo "el README promete TRIO_MODO"; fi
if ! grep -q '"modo": "hard"' "$r"; then fallo "el README no documenta modo hard"; fi

# 2. AGENTS.md: el prompt instalado y la regla de solo roles.
a="$aqui/AGENTS.md"
grep -q 'trio-duo-prompt.md' "$a" || fallo "AGENTS.md no lista trio-duo-prompt.md"
grep -q 'nombran solo roles (PM, OS, WK, RV)' "$a" || fallo "AGENTS.md perdió la regla de solo roles"

# 3. Plugin: descripción con dúo y trío, new-trio abre el dúo, y la versión subió.
pl="$aqui/herdr-plugin.toml"
grep -q 'Dúo PM/OS' "$pl" || fallo "la descripción del plugin no menciona el dúo"
grep -q -- '--hard' "$pl" || fallo "la descripción del plugin no menciona el trío"
grep -qF 'Abre el dúo del ticket' "$pl" || fallo "la acción new-trio no queda como el dúo por defecto"
ver_nueva="$(grep -P '^version = ' "$pl" | cut -d'"' -f2)"
[[ "$ver_nueva" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fallo "versión inválida: $ver_nueva"
if git -C "$aqui" rev-parse -q --verify origin/main >/dev/null 2>&1; then
  ver_main="$(git -C "$aqui" show origin/main:herdr-plugin.toml | grep -P '^version = ' | cut -d'"' -f2)"
  [[ "$ver_nueva" != "$ver_main" ]] || fallo "la versión no cambió respecto de la rama base ($ver_main)"
fi

echo "OK docs duó"
