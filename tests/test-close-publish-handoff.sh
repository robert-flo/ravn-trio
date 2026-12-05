#!/usr/bin/env bash
# close reintenta publish-handoff si la clave está dirty; si falla, avisa y cierra igual.
# needs-roberto sigue sin cerrar. Prompts OS/PM mencionan publish-handoff en hecho/needs-roberto.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export TRIO_ROOT="$aqui"
export TRIO_RUNTIME_DIR="$aqui/runtime"
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME="Roberto Flores"
export GIT_AUTHOR_EMAIL="25asab015@ujmd.edu.sv"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

# --- Prompts: publish-handoff en hecho / needs-roberto; sin Commit+push ahí ---
for f in "$aqui/trio-os-prompt.md" "$aqui/trio-pm-prompt.md"; do
  grep -qF 'pj-trio publish-handoff' "$f" || fallo "$f no menciona pj-trio publish-handoff"
done
# En cierres hecho/needs-roberto del OS no debe quedar el patrón viejo.
os_cierre="$(sed -n '/Si califica para auto-merge/,/^## Fallos/p' "$aqui/trio-os-prompt.md")"
grep -qF 'pj-trio publish-handoff' <<<"$os_cierre" || fallo "OS auto-merge/needs-roberto sin publish-handoff"
grep -qF 'Commit + push del meta-repo' <<<"$os_cierre" \
  && fallo "OS todavía dice Commit + push en el cierre: $os_cierre"
pm_cierre="$(sed -n '/Merge humano/,/^## Fallos/p' "$aqui/trio-pm-prompt.md")"
grep -qF 'pj-trio publish-handoff' <<<"$pm_cierre" || fallo "PM needs-roberto/hecho sin publish-handoff"
grep -qF 'Commit + push del meta-repo' <<<"$pm_cierre" \
  && fallo "PM todavía dice Commit + push en cierre/needs-roberto"

# Kickoffs derivados también nombran publish-handoff.
pj_ko="$tmp/pj-ko"
mi_ko="$tmp/mi-ko"
git init -q "$pj_ko"
git init -q "$mi_ko"
k_os="$(PJ_TRIO_CONFIG="$aqui/trio.conf.example" TRIO_SHARE_DIR="$tmp/noexiste" \
  "$aqui/pj-trio" --print-kickoff "$pj_ko" 42 --repo "$mi_ko" --oneshot)"
grep -qF 'pj-trio publish-handoff' <<<"$k_os" || fallo "kickoff oneshot sin publish-handoff"
grep -q '{{TICKET_KEY}}' <<<"$k_os" && fallo "kickoff oneshot dejó {{TICKET_KEY}} sin sustituir"
k_pm="$(PJ_TRIO_CONFIG="$aqui/trio.conf.example" TRIO_SHARE_DIR="$tmp/noexiste" \
  "$aqui/pj-trio" --print-kickoff "$pj_ko" 42 --repo "$mi_ko")"
grep -qF 'pj-trio publish-handoff' <<<"$k_pm" || fallo "kickoff PM sin publish-handoff"

# --- close: publish falla → warning + cierra igual ---
pj="$tmp/HR-DEMO"
git init -q -b main "$pj"
echo 'proyecto: HR-DEMO' >"$pj/proyecto.yml"
# Sin remoto: publish-handoff falla al resolver origin/HEAD.
mkdir -p "$pj/.trio/ravn-trio-124"
cat >"$pj/.trio/ravn-trio-124/status.json" <<'EOF'
{"ticket":"ravn-trio-124","estado":"hecho","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/201"}
EOF
echo dirty >"$pj/.trio/ravn-trio-124/HANDOFF.md"

mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  case "$3" in
    *"/pull/201") echo '{"state":"MERGED","mergedAt":"2026-11-30T12:00:00Z"}' ;;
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
    echo '{"result":{"workspaces":[{"workspace_id":"w7","label":"trio HR-DEMO/ravn-trio#124"}]}}'
    ;;
  "workspace close")
    echo '{"result":{"ok":true}}'
    ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/herdr"
export HERDR_LOG="$tmp/herdr.log"

: >"$HERDR_LOG"
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 2>&1)" \
  || fallo "close debía completar aunque publish falle: $out"
grep -qi 'publish-handoff falló' <<<"$out" || fallo "faltaba warning de publish fallido: $out"
grep -qx 'workspace close w7' "$HERDR_LOG" || fallo "debía cerrar el workspace tras publish fallido: $(cat "$HERDR_LOG")"

# --- close: limpio → sin intento fallido ruidoso; cierra igual ---
# Commitear el handoff en main para que no esté dirty vs HEAD (sin origin: publish
# compara origin/HEAD; sin remoto sale dirty path… Usamos un bare).
rm -rf "$pj"
git init -q --bare "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$pj"
(
  cd "$pj"
  git checkout -q -b main
  echo 'proyecto: HR-DEMO' >proyecto.yml
  mkdir -p .trio/ravn-trio-124
  echo '{"ticket":"ravn-trio-124","estado":"hecho","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/201"}' \
    >.trio/ravn-trio-124/status.json
  echo handoff >.trio/ravn-trio-124/HANDOFF.md
  git add .
  git commit -q -m init
  git push -q -u origin main
  git -C "$tmp/remote.git" symbolic-ref HEAD refs/heads/main
)
# Ampliar stub gh para repo view (publish limpio no lo necesita, pero por si acaso).
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${GH_LOG:-/dev/null}"
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  echo '{"state":"MERGED","mergedAt":"2026-11-30T12:00:00Z"}'
  exit 0
fi
if [[ "${1:-} ${2:-}" == "repo view" ]]; then
  echo '{"nameWithOwner":"acme/HR-DEMO"}'
  exit 0
fi
if [[ "${1:-} ${2:-}" == "pr create" || "${1:-} ${2:-}" == "pr merge" ]]; then
  echo "https://github.com/acme/HR-DEMO/pull/999"
  exit 0
fi
exit 1
STUB
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
: >"$GH_LOG"
: >"$HERDR_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 >/dev/null 2>&1 \
  || fallo "close con handoff limpio debía salir 0"
grep -q 'pr create' "$GH_LOG" && fallo "limpio no debía abrir PR de handoff: $(cat "$GH_LOG")"
grep -qx 'workspace close w7' "$HERDR_LOG" || fallo "limpio debía cerrar workspace: $(cat "$HERDR_LOG")"

# --- needs-roberto: rechaza antes de publish (sin herdr close) ---
cat >"$pj/.trio/ravn-trio-124/status.json" <<'EOF'
{"ticket":"ravn-trio-124","estado":"needs-roberto","paso":"merge","pr":"https://github.com/acme/ravn-trio/pull/201"}
EOF
# Dejar dirty para que, si close llegara a publish, se notaría.
echo extra >>"$pj/.trio/ravn-trio-124/HANDOFF.md"
: >"$HERDR_LOG"
: >"$GH_LOG"
if PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 >/dev/null 2>&1; then
  fallo "needs-roberto debía rechazar el close"
fi
grep -q 'workspace close' "$HERDR_LOG" && fallo "needs-roberto no debe cerrar workspace"
grep -q 'pr create' "$GH_LOG" && fallo "needs-roberto no debe publicar via close"

# --- --dry-run menciona publish-handoff ---
cat >"$pj/.trio/ravn-trio-124/status.json" <<'EOF'
{"ticket":"ravn-trio-124","estado":"hecho","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/201"}
EOF
dry="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" close "$pj" ravn-trio-124 --dry-run)"
grep -qF '[dry-run] pj-trio publish-handoff' <<<"$dry" || fallo "--dry-run sin publish-handoff: $dry"

echo "OK close publish-handoff"
