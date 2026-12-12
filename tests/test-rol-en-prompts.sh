#!/usr/bin/env bash
# Prueba sin herdr real (#122): la primera línea de cada prompt que pj-trio
# manda a un agente nombra el rol. Cubre el kickoff del PM, el del OS (oneshot),
# la auditoría RV ad-hoc (review --no-wait) y el relevo de resume (--print-resume).
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export TRIO_SHARE_DIR="$tmp/no-share" TRIO_OVERRIDE_DIR="$tmp/no-zt"
export TRIO_PANE_SETTLE_SECS="0" TRIO_READY_TIMEOUT="2" TRIO_READY_INTERVAL="0"
export PATH="/usr/bin:/bin"

pj="$tmp/HR-DEMO"
miembro="$tmp/miembro-repo"
git init -q "$pj"
git -C "$pj" config user.name "Test"
git -C "$pj" config user.email "test@example.com"
cat > "$pj/proyecto.yml" <<'PYEOF'
proyecto: HR-DEMO
repos:
  - repo: "robert-flo/miembro-repo"
    dir: "../miembro-repo"
PYEOF
git -C "$pj" add proyecto.yml
git -C "$pj" commit -q -m init
git init -q "$miembro"

# 1. PM: el kickoff del trío.
k="$("$aqui/pj-trio" --print-kickoff "$pj" 42 --repo "$miembro")"
head -n1 <<<"$k" | grep -qE '^Carril: .+ — Prompt para PM$' \
  || fallo "el kickoff del PM no abre con el rol: $(head -n1 <<<"$k")"

# 2. OS: el kickoff del oneshot.
k="$("$aqui/pj-trio" --print-kickoff --oneshot "$pj" 42 --repo "$miembro")"
head -n1 <<<"$k" | grep -qE '^Carril: .+ — Prompt para OS$' \
  || fallo "el kickoff del OS no abre con el rol: $(head -n1 <<<"$k")"

# 3. RV: la auditoría ad-hoc (--no-wait conserva el prompt en disco).
export TMPDIR="$tmp/tmpdir"
mkdir -p "$TMPDIR" "$tmp/bin"
cat > "$tmp/bin/herdr" <<'PYEOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "workspace list") echo '{"result":{"workspaces":[]}}' ;;
  "workspace create") echo '{"result":{"workspace":{"workspace_id":"w9"},"tab":{"tab_id":"w9:t1"},"root_pane":{"pane_id":"w9:p1"}}}' ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  "pane get") echo '{"result":{"pane":{}}}' ;;
  "agent start") echo '{"result":{"agent":{"name":"rv","agent_status":"idle","interactive_ready":true}}}' ;;
  "agent get") echo '{"result":{"agent":{"agent":"agy","name":"rv","agent_status":"idle","interactive_ready":true,"pane_id":"w9:p1"}}}' ;;
  "agent read") echo ">" ;;
  *) echo '{"ok":true}' ;;
esac
PYEOF
chmod +x "$tmp/bin/herdr"
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" --no-wait 2>&1)" \
  || fallo "review --no-wait falló: $out"
prompt_file="$(sed -nE 's/^.*Prompt: ([^ ]+\.md)\..*/\1/p' <<<"$out")"
[[ -n "$prompt_file" && -f "$prompt_file" ]] || fallo "--no-wait no dejó el prompt en disco: $out"
head -n1 "$prompt_file" | grep -qE '^Carril: .+ — Prompt para RV$' \
  || fallo "el prompt de RV no abre con el rol: $(head -n1 "$prompt_file")"

# 4. WK: el relevo de resume (--print-resume).
wt="$pj/repos/miembro-repo/230-demo"
mkdir -p "$pj/.trio/miembro-repo-230" "$miembro" "$wt"
git -C "$miembro" config user.name "Test"
git -C "$miembro" config user.email "test@example.com"
git -C "$miembro" remote add origin "https://github.com/robert-flo/miembro-repo.git"
echo "hola" > "$miembro/README.md"
git -C "$miembro" add README.md
git -C "$miembro" commit -q -m init
git -C "$miembro" worktree add -q -b issue/230-demo "$wt" HEAD
cat > "$pj/.trio/miembro-repo-230/HANDOFF.md" <<'PYEOF'
- Hecho: esqueleto del comando.
PYEOF
cat > "$pj/.trio/miembro-repo-230/kickoff.md" <<'PYEOF'
Kickoff original del ticket 230.
PYEOF
cat > "$tmp/bin/gh" <<'PYEOF'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  echo '{"number":77,"url":"https://github.com/robert-flo/miembro-repo/pull/77","state":"OPEN","title":"PR demo 230","reviewDecision":"REVIEW_REQUIRED","headRefName":"issue/230-demo"}'
  exit 0
fi
exit 1
PYEOF
chmod +x "$tmp/bin/gh"
now_iso="$(date --iso-8601=seconds)"
past_iso="$(date -d "-30 minutes" --iso-8601=seconds)"
cat > "$pj/.trio/miembro-repo-230/status.json" <<PYEOF
{
  "ticket": "miembro-repo-230",
  "estado": "en-curso",
  "paso": "wk",
  "owner": "wk-miembro-repo-230",
  "worktree": "$wt",
  "pr": "https://github.com/robert-flo/miembro-repo/pull/77",
  "heartbeat_at": "$now_iso",
  "lease_expires_at": "$past_iso",
  "timestamp": "$now_iso"
}
PYEOF
unset PJ_TRIO_CONFIG
k="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" resume "$pj" 230 --repo "$miembro" --print-resume)"
head -n1 <<<"$k" | grep -qE '^Carril: .+ — Prompt para WK$' \
  || fallo "el relevo del WK no abre con el rol: $(head -n1 <<<"$k")"

echo "OK"
