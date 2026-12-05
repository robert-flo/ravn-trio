#!/usr/bin/env bash
# Pruebas de `pj-trio close` sobre un ticket --oneshot (status.json sin .session):
# cierra el workspace del OS solo con PR MERGED y estado != needs-roberto;
# --dry-run no toca herdr; el cierre de sesiones --spec sigue igual (test-close-sesion.sh).
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export TRIO_ROOT="$aqui"
export TRIO_RUNTIME_DIR="$aqui/runtime"
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
pj="$tmp/HR-DEMO"
git init -q -b main "$pj"
echo 'proyecto: HR-DEMO' > "$pj/proyecto.yml"
mkdir -p "$tmp/bin" "$pj/.trio/ravn-trio-124"

cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  case "$3" in
    *"/pull/201") echo '{"state":"MERGED","mergedAt":"2026-11-30T12:00:00Z"}' ;;
    *"/pull/202") echo '{"state":"OPEN","mergedAt":null}' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
exit 1
STUB
cat >"$tmp/bin/herdr" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$HERDR_LOG"
case "${1:-} ${2:-}" in
  "workspace list")
    echo '{"result":{"workspaces":[{"workspace_id":"w7","label":"trio HR-DEMO/ravn-trio#124"},{"workspace_id":"w8","label":"trio HR-DEMO/otro#9"}]}}'
    ;;
  "workspace close")
    echo '{"result":{"ok":true}}'
    ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/herdr"
export HERDR_LOG="$tmp/herdr.log"

estado_oneshot() {
  cat > "$pj/.trio/ravn-trio-124/status.json" <<EOF
{"ticket":"ravn-trio-124","estado":"$1","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/$2"}
EOF
}

# 1. Oneshot hecho + PR MERGED: cierra su workspace (y nada de sesiones).
estado_oneshot hecho 201
: > "$HERDR_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 >/dev/null 2>&1 \
  || fallo "debía cerrar el workspace del oneshot mergeado"
grep -qx 'workspace close w7' "$HERDR_LOG" || fallo "no cerró el workspace w7 del oneshot: $(cat "$HERDR_LOG")"
grep -q '^session ' "$HERDR_LOG" && fallo "un oneshot no tiene sesión que detener: $(cat "$HERDR_LOG")"
grep -q 'w8' "$HERDR_LOG" && fallo "cerró un workspace ajeno: $(cat "$HERDR_LOG")"

# 1b. Clave corta (número) resuelve el mismo handoff.
: > "$HERDR_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" 124 >/dev/null 2>&1 || fallo "con el número debía resolver ravn-trio-124"
grep -qx 'workspace close w7' "$HERDR_LOG" || fallo "con el número no cerró w7: $(cat "$HERDR_LOG")"

# 2. --dry-run: muestra el cierre sin tocar herdr.
: > "$HERDR_LOG"
dry="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 --dry-run)"
grep -qF '[dry-run] pj-trio publish-handoff' <<<"$dry" || fallo "--dry-run no mostró publish-handoff: $dry"
grep -qF '[dry-run] herdr workspace close' <<<"$dry" || fallo "--dry-run no mostró workspace close: $dry"
grep -qF 'trio HR-DEMO/ravn-trio#124' <<<"$dry" || fallo "--dry-run no nombró el workspace: $dry"
[[ ! -s "$HERDR_LOG" ]] || fallo "--dry-run no debe invocar herdr: $(cat "$HERDR_LOG")"

# 3. needs-roberto: se rechaza y el workspace queda abierto.
estado_oneshot needs-roberto 201
: > "$HERDR_LOG"
if PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 >/dev/null 2>&1; then
  fallo "debía rechazar el cierre en needs-roberto"
fi
grep -q 'workspace close' "$HERDR_LOG" && fallo "en needs-roberto no debe cerrar el workspace"

# 4. PR sin merge: se rechaza y el workspace queda abierto.
estado_oneshot hecho 202
: > "$HERDR_LOG"
if PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 >/dev/null 2>&1; then
  fallo "debía rechazar el cierre con PR OPEN"
fi
grep -q 'workspace close' "$HERDR_LOG" && fallo "con PR OPEN no debe cerrar el workspace"

# 5. Sin workspace abierto: sale limpio sin cerrar nada.
cat > "$pj/.trio/ravn-trio-124/status.json" <<'EOF'
{"ticket":"ravn-trio-124","estado":"hecho","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/201"}
EOF
mv "$pj/.trio/ravn-trio-124" "$pj/.trio/ravn-trio-125"
: > "$HERDR_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-125 >/dev/null 2>&1 || fallo "sin workspace abierto debía salir limpio"
grep -q 'workspace close' "$HERDR_LOG" && fallo "sin workspace abierto no debe cerrar nada"

echo "OK close oneshot"
