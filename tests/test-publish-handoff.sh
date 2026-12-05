#!/usr/bin/env bash
# Pruebas de `pj-trio publish-handoff`: versiona solo `.trio/<clave>/` vía
# rama trio/<clave>, PR a la default y squash merge con --match-head-commit.
# Sucio → merge; limpio → no-op; sibling dirty → intacto; sin Co-authored-by.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

# El entorno de la máquina puede exportar TRIO_* hacia /usr/share; forzá el checkout.
export TRIO_ROOT="$aqui"
export TRIO_RUNTIME_DIR="$aqui/runtime"
export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME="Roberto Flores"
export GIT_AUTHOR_EMAIL="25asab015@ujmd.edu.sv"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

# Meta-repo con remoto bare (fetch+push locales). El slug de GitHub lo
# resuelve el fallback `gh repo view` del comando (stub abajo).
git init -q --bare "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$tmp/HR-DEMO"
pj="$tmp/HR-DEMO"
(
  cd "$pj"
  git checkout -q -b main
  echo 'proyecto: HR-DEMO' > proyecto.yml
  git add proyecto.yml
  git commit -q -m "init"
  git push -q -u origin main
  git -C "$tmp/remote.git" symbolic-ref HEAD refs/heads/main
)

mkdir -p "$tmp/bin"
GH_LOG="$tmp/gh.log"
export GH_LOG
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "${1:-} ${2:-}" in
  "pr create")
    echo "https://github.com/acme/HR-DEMO/pull/501"
    exit 0
    ;;
  "pr merge")
    exit 0
    ;;
  "repo view")
    # Fallback de slug cuando origin no es GitHub (remoto bare del harness).
    echo '{"nameWithOwner":"acme/HR-DEMO","name":"HR-DEMO","defaultBranchRef":{"name":"main"}}'
    exit 0
    ;;
esac
exit 1
STUB
chmod +x "$tmp/bin/gh"

handoff_clave() {
  local clave="$1"
  mkdir -p "$pj/.trio/$clave"
  cat >"$pj/.trio/$clave/status.json" <<EOF
{"ticket":"$clave","estado":"hecho","paso":"cierre","pr":"https://github.com/acme/ravn-trio/pull/1"}
EOF
  echo "handoff $clave" >"$pj/.trio/$clave/HANDOFF.md"
}

# --- 1. Dirty → rama, commit acotado, PR create + merge con flags correctas ---
handoff_clave ravn-trio-109
: >"$GH_LOG"
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-109 2>&1)" \
  || fallo "dirty debía publicar: $out"

# Rama y commit en el remoto (el comando borra la rama local tras el merge).
git -C "$tmp/remote.git" rev-parse --verify refs/heads/trio/ravn-trio-109 >/dev/null 2>&1 \
  || fallo "faltaba la rama remota trio/ravn-trio-109"
git -C "$pj" fetch -q origin trio/ravn-trio-109:refs/remotes/origin/trio/ravn-trio-109 2>/dev/null \
  || git -C "$pj" fetch -q origin
ref109=origin/trio/ravn-trio-109

# Solo .trio/ravn-trio-109 en el commit (no proyecto.yml nuevo ni siblings)
tree="$(git -C "$pj" ls-tree -r --name-only "$ref109")"
grep -qx '.trio/ravn-trio-109/status.json' <<<"$tree" || fallo "faltaba status.json en el commit: $tree"
grep -qx '.trio/ravn-trio-109/HANDOFF.md' <<<"$tree" || fallo "faltaba HANDOFF.md en el commit: $tree"
# El commit de la rama debe incluir solo paths bajo esa clave
diff_paths="$(git -C "$pj" diff --name-only origin/main..."$ref109")"
grep -q '^\.trio/ravn-trio-109/' <<<"$diff_paths" || fallo "el diff no tocó la clave: $diff_paths"
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  [[ "$p" == .trio/ravn-trio-109/* ]] || fallo "path ajeno en el commit: $p"
done <<<"$diff_paths"

# gh pr create y merge con squash + delete-branch + match-head-commit; sin --admin / force
grep -q 'pr create' "$GH_LOG" || fallo "no llamó gh pr create: $(cat "$GH_LOG")"
grep -q 'pr merge' "$GH_LOG" || fallo "no llamó gh pr merge: $(cat "$GH_LOG")"
merge_line="$(grep 'pr merge' "$GH_LOG" | tail -n1)"
grep -q -- '--squash' <<<"$merge_line" || fallo "merge sin --squash: $merge_line"
grep -q -- '--delete-branch' <<<"$merge_line" || fallo "merge sin --delete-branch: $merge_line"
grep -q -- '--match-head-commit' <<<"$merge_line" || fallo "merge sin --match-head-commit: $merge_line"
grep -qE -- '--admin|push --force|push -f' "$GH_LOG" && fallo "usó --admin o force: $(cat "$GH_LOG")"

# Sin Co-authored-by / trailers de agente en el commit del handoff
msg="$(git -C "$pj" log -1 --format=%B "$ref109")"
grep -qiE 'Co-authored-by|agente:|CursorAgent|Cursor' <<<"$msg" \
  && fallo "commit con atribución de agente: $msg"

# --- 2. Limpio → exit 0, sin PR vacío ---
# Simular clave ya en main (igual al working tree).
(
  cd "$pj"
  git checkout -q main
  # Traer el contenido de la rama de handoff a main (como tras un squash merge).
  git checkout -q "$ref109" -- .trio/ravn-trio-109
  git add .trio/ravn-trio-109
  git commit -q -m "simular merge handoff"
  git push -q origin main
)
: >"$GH_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-109 >/dev/null 2>&1 \
  || fallo "limpio debía salir 0"
[[ ! -s "$GH_LOG" ]] || fallo "limpio no debe llamar a gh: $(cat "$GH_LOG")"

# --- 3. Sibling dirty → intacto (no entra al commit) ---
handoff_clave ravn-trio-110
mkdir -p "$pj/.trio/otro-999"
echo "wip sibling" >"$pj/.trio/otro-999/WIP.md"
: >"$GH_LOG"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-110 >/dev/null 2>&1 \
  || fallo "con sibling dirty debía publicar la clave 110"

git -C "$pj" fetch -q origin
diff110="$(git -C "$pj" diff --name-only origin/main...origin/trio/ravn-trio-110)"
grep -q '^\.trio/ravn-trio-110/' <<<"$diff110" || fallo "faltaba 110 en el commit: $diff110"
grep -q 'otro-999' <<<"$diff110" && fallo "incluyó el sibling otro-999: $diff110"
# Sibling sigue dirty / untracked en el working tree
[[ -f "$pj/.trio/otro-999/WIP.md" ]] || fallo "se borró el sibling WIP"
git -C "$pj" status --porcelain -- .trio/otro-999 | grep -q . \
  || fallo "el sibling debía seguir dirty/untracked"

# --- 4. Resolución por número corto (como close) ---
: >"$GH_LOG"
mkdir -p "$pj/.trio/ravn-trio-111"
echo '{"ticket":"ravn-trio-111","estado":"hecho"}' >"$pj/.trio/ravn-trio-111/status.json"
echo "n111" >"$pj/.trio/ravn-trio-111/note.md"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" publish-handoff "$pj" 111 >/dev/null 2>&1 \
  || fallo "con número 111 debía resolver ravn-trio-111"
git -C "$tmp/remote.git" rev-parse --verify refs/heads/trio/ravn-trio-111 >/dev/null 2>&1 \
  || fallo "con número no creó trio/ravn-trio-111"

# --- 5. Dirty tracked (archivo ya en main, editado) + identidad fija pese a env de agente ---
(
  cd "$pj"
  git checkout -q main
  git fetch -q origin
  git merge --ff-only -q origin/main || true
  git checkout -q origin/trio/ravn-trio-111 -- .trio/ravn-trio-111
  git add .trio/ravn-trio-111
  git commit -q -m "simular 111 en main"
  git push -q origin main
  echo "tracked edit" >> .trio/ravn-trio-111/note.md
)
: >"$GH_LOG"
out5="$(PATH="$tmp/bin:$PATH" \
  GIT_AUTHOR_NAME="CursorAgent" GIT_AUTHOR_EMAIL="agent@example.com" \
  GIT_COMMITTER_NAME="CursorAgent" GIT_COMMITTER_EMAIL="agent@example.com" \
  "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-111 2>&1)" \
  || fallo "dirty tracked debía publicar: $out5"
git -C "$pj" fetch -q origin
ident="$(git -C "$pj" log -1 --format='%an <%ae>' origin/trio/ravn-trio-111)"
[[ "$ident" == "Roberto Flores <25asab015@ujmd.edu.sv>" ]] \
  || fallo "debía forzar identidad Roberto, got: $ident"
grep -q 'tracked edit' <<<"$(git -C "$pj" show origin/trio/ravn-trio-111:.trio/ravn-trio-111/note.md)" \
  || fallo "no preservó la edición tracked"

# --- 6. Fallo post-rm (antes de checkout -B): el handoff dirty NO se pierde ---
marker="MARKER-NO-PERDER-112"
mkdir -p "$pj/.trio/ravn-trio-112"
echo '{"ticket":"ravn-trio-112","estado":"hecho"}' >"$pj/.trio/ravn-trio-112/status.json"
echo "$marker" >"$pj/.trio/ravn-trio-112/HANDOFF.md"
if PATH="$tmp/bin:$PATH" PJ_TRIO_PUBLISH_FAIL_AFTER_RM=1 \
  "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-112 >/dev/null 2>&1; then
  fallo "con FAIL_AFTER_RM debía salir != 0"
fi
[[ -f "$pj/.trio/ravn-trio-112/HANDOFF.md" ]] \
  || fallo "tras fallo post-rm desapareció .trio/ravn-trio-112/HANDOFF.md"
grep -qx "$marker" "$pj/.trio/ravn-trio-112/HANDOFF.md" \
  || fallo "tras fallo post-rm el contenido del handoff no coincidía"
# Sibling de pruebas previas sigue intacto si existía
[[ -f "$pj/.trio/otro-999/WIP.md" ]] || true

# --- 7. Commit OK + PR create falla: la clave queda visible en el working tree ---
mkdir -p "$pj/.trio/ravn-trio-113"
echo '{"ticket":"ravn-trio-113","estado":"hecho"}' >"$pj/.trio/ravn-trio-113/status.json"
echo "visible-after-pr-fail" >"$pj/.trio/ravn-trio-113/KEEP.md"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "${1:-} ${2:-}" in
  "pr create")
    echo "simulated pr create failure" >&2
    exit 1
    ;;
  "pr merge")
    exit 0
    ;;
  "repo view")
    echo '{"nameWithOwner":"acme/HR-DEMO","name":"HR-DEMO","defaultBranchRef":{"name":"main"}}'
    exit 0
    ;;
esac
exit 1
STUB
chmod +x "$tmp/bin/gh"
: >"$GH_LOG"
(cd "$pj" && git checkout -q main 2>/dev/null || true)
if PATH="$tmp/bin:$PATH" "$aqui/pj-trio" publish-handoff "$pj" ravn-trio-113 >/dev/null 2>&1; then
  fallo "con pr create fallido debía salir != 0"
fi
[[ -f "$pj/.trio/ravn-trio-113/KEEP.md" ]] \
  || fallo "tras fallo de PR create no quedó visible .trio/ravn-trio-113/KEEP.md"
grep -qx 'visible-after-pr-fail' "$pj/.trio/ravn-trio-113/KEEP.md" \
  || fallo "tras fallo de PR create el contenido no coincidía"

echo "OK publish-handoff"
