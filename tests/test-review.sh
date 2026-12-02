#!/usr/bin/env bash
# Pruebas de `pj-trio review`: auditoría RV ad-hoc en un workspace efímero.
# - prompt temporal fuera de .trio/ (el árbol git del proyecto queda intacto)
# - arranque en 2 pasos (agent start sin prompt posicional + agent prompt)
# - espera en 2 pasos con herdr agent wait (working, luego idle/done/blocked)
# - veredicto leído de GitHub (stub gh) y autocierre del workspace
# - --no-wait, --keep-workspace y --kind; registro en help, dispatch, completion e instalación
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

export PJ_TRIO_CONFIG="$aqui/trio.conf.example"
export TRIO_SHARE_DIR="$tmp/no-share" TRIO_PANE_SETTLE_SECS=0 TRIO_READY_INTERVAL=0 TRIO_READY_TIMEOUT=2
export TMPDIR="$tmp/tmpdir"
mkdir -p "$TMPDIR"

pj="$tmp/HR-DEMO"
miembro="$tmp/miembro-repo"
git init -q -b main "$pj"
git -C "$pj" config user.name t && git -C "$pj" config user.email t@t
echo 'proyecto: HR-DEMO' > "$pj/proyecto.yml"
git -C "$pj" add proyecto.yml && git -C "$pj" commit -q -m init
git init -q -b main "$miembro"
git -C "$miembro" remote add origin "https://github.com/robert-flo/miembro-repo.git"

mkdir -p "$tmp/bin"
cat > "$tmp/bin/herdr" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/herdr.log"
case "${1:-} ${2:-}" in
  "workspace list") echo '{"result":{"workspaces":[]}}' ;;
  "workspace create") echo '{"result":{"workspace":{"workspace_id":"w9"},"tab":{"tab_id":"w9:t1"},"root_pane":{"pane_id":"w9:p1"}}}' ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  "pane get") echo '{"result":{"pane":{}}}' ;;
  "agent start")
    if [[ " $* " == *"Lee y segui"* ]]; then echo "prompt posicional en agent start" >&2; exit 1; fi
    touch "$STUB_DIR/started"
    kind=agy; prev=""
    for a in "$@"; do [[ "$prev" == "--kind" ]] && kind="$a"; prev="$a"; done
    echo "$kind" > "$STUB_DIR/kind"
    echo "{\"result\":{\"agent\":{\"name\":\"${3:-}\",\"agent_status\":\"idle\",\"interactive_ready\":true}}}" ;;
  "agent get")
    [[ -f "$STUB_DIR/started" ]] || exit 1
    echo "{\"result\":{\"agent\":{\"agent\":\"$(cat "$STUB_DIR/kind")\",\"name\":\"${3:-}\",\"agent_status\":\"idle\",\"interactive_ready\":true,\"pane_id\":\"w9:p1\"}}}" ;;
  # Pantalla real de herdr 0.9.5: cursor-agent nunca muestra una línea '>' sola.
  "agent read")
    if [[ "$(cat "$STUB_DIR/kind" 2>/dev/null)" == cursor ]]; then
      printf '  Cursor Agent\n\n  → Plan, search, build anything\n'
    else
      echo ">"
    fi ;;
  "agent wait")
    if [[ " $* " == *" --until working "* ]]; then
      echo '{"result":{"agent":{"agent_status":"working"}}}'
    else
      echo '{"result":{"agent":{"agent_status":"done"}}}'
    fi ;;
  *) echo '{"result":{"ok":true}}' ;;
esac
STUB
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gh.log"
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  cat <<'JSON'
{"url":"https://github.com/robert-flo/miembro-repo/pull/77","headRefName":"issue/70-demo","comments":[
 {"body":"BLOQUEO viejo: falta test","url":"https://github.com/robert-flo/miembro-repo/pull/77#issuecomment-1","createdAt":"2026-11-30T10:00:00Z"},
 {"body":"Comentario suelto","url":"https://github.com/robert-flo/miembro-repo/pull/77#issuecomment-2","createdAt":"2026-11-30T11:00:00Z"},
 {"body":"APRUEBO abc1234\n\nTodo verde.","url":"https://github.com/robert-flo/miembro-repo/pull/77#issuecomment-3","createdAt":"2026-11-30T12:00:00Z"}
]}
JSON
  exit 0
fi
exit 1
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/bin/cursor-agent"
chmod +x "$tmp/bin/"*

nuevo_stub() { export STUB_DIR="$tmp/$1"; mkdir -p "$STUB_DIR"; }
estado_git() { git -C "$pj" status --porcelain --untracked-files=all; }
antes="$(estado_git)"

# 1. Default: espera en 2 pasos, imprime el veredicto de GitHub y cierra el workspace.
nuevo_stub s1
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" 2>&1)" || fallo "review falló: $out"
log="$STUB_DIR/herdr.log"
grep -qF "workspace create --cwd $miembro --label rv HR-DEMO/miembro-repo#77 --no-focus" "$log" \
  || fallo "no creó el workspace efímero 'rv HR-DEMO/miembro-repo#77': $(cat "$log")"
grep -qF 'pane rename w9:p1 RV-77' "$log" || fallo "el único panel no se llama RV-77: $(cat "$log")"
[[ "$(grep -c '^tab create' "$log")" -eq 0 ]] || fallo "el workspace efímero debe tener un solo panel RV"
start_line="$(grep '^agent start ' "$log" || true)"
grep -qE '^agent start rv-miembro-repo-pr77 --kind agy --pane w9:p1 -- --dangerously-skip-permissions --agent RV-HR-DEMO --add-dir '"$pj"'$' <<<"$start_line" \
  || fallo "arranque agy inesperado (sin --dangerously-skip-permissions o con prompt posicional): $start_line"
prompt_line="$(grep '^agent prompt ' "$log" || true)"
[[ -n "$prompt_line" ]] || fallo "no entregó el prompt con herdr agent prompt: $(cat "$log")"
prompt_file="$(sed -nE 's/.*instrucciones de auditoría del archivo ([^ ]+).*/\1/p' <<<"$prompt_line")"
[[ -n "$prompt_file" ]] || fallo "el agent prompt no apunta al archivo de auditoría: $prompt_line"
[[ "$prompt_file" != "$pj"/* ]] || fallo "el prompt temporal quedó dentro del proyecto: $prompt_file"
[[ "$prompt_file" == "$TMPDIR"/* ]] || fallo "el prompt temporal no está en el directorio temporal: $prompt_file"
[[ ! -e "$prompt_file" ]] || fallo "con espera, el prompt temporal debe limpiarse al salir: $prompt_file"
[[ ! -e "$pj/.trio" ]] || fallo "review no debe crear .trio/ en el proyecto"
[[ "$(estado_git)" == "$antes" ]] || fallo "review modificó el árbol git del proyecto: $(estado_git)"
# Antes del prompt solo puede haber la espera de agente listo; después, los 2 pasos y el cierre.
orden="$(sed -n '/^agent start /,$p' "$log" | sed -n '/^agent prompt /,$p' | grep -E '^(agent start|agent prompt|agent wait|workspace close)' | cut -d' ' -f1-2 | tr '\n' ',')"
[[ "$orden" == "agent prompt,agent wait,agent wait,workspace close," ]] \
  || fallo "secuencia inesperada tras el arranque (prompt, wait working, wait idle, close): $orden"
grep -qE '^agent start ' <(sed -n '1,/^agent prompt /p' "$log") || fallo "el agent start debe ir antes del agent prompt"
grep -qE '^agent wait rv-miembro-repo-pr77 --until working( |$)' "$log" || fallo "falta el paso 1: agent wait --until working"
grep -qE '^agent wait rv-miembro-repo-pr77 --until idle --until done --until blocked( |$)' "$log" \
  || fallo "falta el paso 2: agent wait --until idle --until done --until blocked"
grep -qx 'workspace close w9' "$log" || fallo "no cerró el workspace efímero: $(cat "$log")"
grep -q 'APRUEBO abc1234' <<<"$out" || fallo "no imprimió el último veredicto: $out"
grep -qF 'issuecomment-3' <<<"$out" || fallo "no imprimió el link del veredicto: $out"
grep -q 'BLOQUEO viejo' <<<"$out" && fallo "imprimió un veredicto viejo en vez del último: $out"
grep -qF 'pr view 77 -R robert-flo/miembro-repo' "$STUB_DIR/gh.log" || fallo "no consultó el PR en GitHub: $(cat "$STUB_DIR/gh.log")"

# 2. --no-wait: arranca y entrega el prompt, sin esperar ni cerrar; el prompt queda para el RV.
nuevo_stub s2
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" --no-wait 2>&1)" || fallo "review --no-wait falló: $out"
log="$STUB_DIR/herdr.log"
grep -q '^agent prompt ' "$log" || fallo "--no-wait debe entregar el prompt"
sed -n '/^agent prompt /,$p' "$log" | grep -q '^agent wait' && fallo "--no-wait no debe esperar la revisión: $(cat "$log")"
grep -q '^workspace close' "$log" && fallo "--no-wait no debe cerrar el workspace"
prompt_file="$(sed -nE 's/.*instrucciones de auditoría del archivo ([^ ]+).*/\1/p' <<<"$(grep '^agent prompt ' "$log")")"
[[ -f "$prompt_file" ]] || fallo "--no-wait debe conservar el prompt para el RV: $prompt_file"
grep -qF 'ravn-wt create -N' "$prompt_file" || fallo "el prompt no pide worktree efímero con ravn-wt create -N"
grep -qF -- '-b rv/77' "$prompt_file" || fallo "el prompt no usa la rama local rv/77"
grep -qF 'branch -D rv/77' "$prompt_file" || fallo "el prompt no limpia la rama local rv/77"
grep -qF 'worktree remove' "$prompt_file" || fallo "el prompt no limpia el worktree"
grep -q 'APRUEBO' "$prompt_file" || fallo "el prompt no pide veredicto APRUEBO"
grep -q 'BLOQUEO' "$prompt_file" || fallo "el prompt no pide veredicto BLOQUEO"
grep -qF 'gh pr comment 77 -R robert-flo/miembro-repo' "$prompt_file" || fallo "el prompt no pide el veredicto en GitHub"
grep -qiE '\b(agy|cursor)\b' "$prompt_file" && fallo "el prompt debe nombrar solo roles, no plataformas"
grep -qF 'No toques .trio/' "$prompt_file" || fallo "el prompt debe prohibir tocar .trio/"
grep -q 'w9' <<<"$out" || fallo "--no-wait debe informar el workspace: $out"
[[ "$(estado_git)" == "$antes" ]] || fallo "review --no-wait modificó el árbol git del proyecto"

# 3. --keep-workspace: espera e imprime el veredicto, pero deja el workspace abierto.
nuevo_stub s3
out="$(PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" --keep-workspace 2>&1)" || fallo "review --keep-workspace falló: $out"
log="$STUB_DIR/herdr.log"
[[ "$(sed -n '/^agent prompt /,$p' "$log" | grep -c '^agent wait')" -eq 2 ]] || fallo "--keep-workspace debe esperar en 2 pasos"
grep -q '^workspace close' "$log" && fallo "--keep-workspace no debe cerrar el workspace"
grep -q 'APRUEBO abc1234' <<<"$out" || fallo "--keep-workspace debe imprimir el veredicto: $out"

# 4. --kind cursor: arranque sin prompt posicional; la regla rv va en el agent prompt.
nuevo_stub s4
# La pantalla del stub es la real de cursor-agent (sin línea '>'): antes del fix
# de esperar_agente_listo esto vencía el timeout y review salía con 1.
out4="$(PATH="$tmp/bin:$PATH" TRIO_READY_TIMEOUT=3 TRIO_READY_INTERVAL=0 "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" --kind cursor 2>&1)" \
  || fallo "review --kind cursor falló con la pantalla real de cursor-agent: $out4"
grep -q 'APRUEBO abc1234' <<<"$out4" || fallo "review --kind cursor debe imprimir el veredicto: $out4"
log="$STUB_DIR/herdr.log"
grep -qE '^agent start rv-miembro-repo-pr77 --kind cursor --pane w9:p1 -- --yolo --trust --workspace '"$miembro"' --add-dir '"$pj"'$' "$log" \
  || fallo "arranque cursor inesperado: $(grep '^agent start' "$log")"
grep -qF "agent prompt rv-miembro-repo-pr77 @$pj/.cursor/rules/rv-hr-demo.mdc Lee y segui" "$log" \
  || fallo "cursor: el agent prompt no lleva la regla rv: $(grep '^agent prompt' "$log")"

# 5. Validaciones: --repo obligatorio, PR numérico, --kind válido.
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 >/dev/null 2>&1 && fallo "sin --repo debía fallar"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" abc --repo "$miembro" >/dev/null 2>&1 && fallo "PR no numérico debía fallar"
PATH="$tmp/bin:$PATH" "$aqui/pj-trio" review "$pj" 77 --repo "$miembro" --kind otro >/dev/null 2>&1 && fallo "--kind inválido debía fallar"

# 6. Registro: help, dispatch por alias, completion e instalación.
help_out="$("$aqui/pj-trio" help)"
grep -qE '^ +review ' <<<"$help_out" || fallo "pj-trio help no lista review"
rhelp="$("$aqui/pj-trio" review --help)"
grep -qF -- '--keep-workspace' <<<"$rhelp" || fallo "review --help no documenta --keep-workspace"
rhelp_alias="$("$aqui/pj-trio" rev --help)"
grep -qF -- '--no-wait' <<<"$rhelp_alias" || fallo "el alias rev no despacha a review"
comp_cmd="$(bash -c 'source "'"$aqui"'/runtime/completion/pj-trio.bash"; COMP_WORDS=(pj-trio ""); COMP_CWORD=1; _pj_trio_completion; printf "%s\n" "${COMPREPLY[@]}"')"
grep -qx 'review' <<<"$comp_cmd" || fallo "completion no ofrece review"
comp_opt="$(bash -c 'source "'"$aqui"'/runtime/completion/pj-trio.bash"; COMP_WORDS=(pj-trio review --); COMP_CWORD=2; _pj_trio_completion; printf "%s\n" "${COMPREPLY[@]}"')"
for o in --repo --kind --no-wait --keep-workspace; do
  grep -qx -- "$o" <<<"$comp_opt" || fallo "completion de review sin $o: $comp_opt"
done
dest="$tmp/dest"
make -s -C "$aqui" DESTDIR="$dest" install >/dev/null
test -x "$dest/usr/share/ravn/trio/runtime/scripts/review" || fallo "make install no instaló el módulo review"
"$dest/usr/share/ravn/trio/pj-trio" review --help >/dev/null || fallo "pj-trio instalado no despacha review"

echo "OK review"
