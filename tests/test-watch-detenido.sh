#!/usr/bin/env bash
# Pruebas de `pj-trio watch`: detección working -> idle sostenido (estado_real=detenido).
# El stub de herdr avanza un ciclo por cada `workspace list` (una corrida de fleet)
# y toma el estado del PM de una secuencia, así los ciclos no dependen del reloj.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

unset PJ_TRIO_IDLE_CYCLES
pj="$tmp/HR-IDLE"
git init -q "$pj"
echo 'proyecto: HR-IDLE' > "$pj/proyecto.yml"
mkdir -p "$pj/.trio/ravn-trio-50"
ahora="$(date --iso-8601=seconds)"
cat > "$pj/.trio/ravn-trio-50/status.json" <<EOF
{"ticket":"ravn-trio-50","estado":"en-curso","paso":"wk","owner":"pm-ravn-trio-50","heartbeat_at":"$ahora","timestamp":"$ahora"}
EOF

mkdir -p "$tmp/bin"
cat > "$tmp/bin/herdr" <<EOF
#!/usr/bin/env bash
ciclo_f="$tmp/ciclo"
seq_f="$tmp/secuencia"
case "\${1:-} \${2:-}" in
  "workspace list")
    n=\$(( \$(cat "\$ciclo_f" 2>/dev/null || echo 0) + 1 ))
    echo "\$n" > "\$ciclo_f"
    echo '{"result":{"workspaces":[{"workspace_id":"w50","label":"trio HR-IDLE/ravn-trio#50"}]}}'
    ;;
  "agent list")
    echo '{"result":{"agents":[]}}'
    ;;
  "agent get")
    n=\$(cat "\$ciclo_f" 2>/dev/null || echo 1)
    # Con secuencia_wk, el WK sigue la suya y el resto la del PM.
    [[ "\${3:-}" == wk-* && -f "\${seq_f}_wk" ]] && seq_f="\${seq_f}_wk"
    st="\$(sed -n "\${n}p" "\$seq_f")"
    [[ -n "\$st" ]] || st="\$(tail -n 1 "\$seq_f")"
    echo "{\"result\":{\"agent\":{\"name\":\"\${3:-}\",\"agent_status\":\"\$st\",\"workspace_id\":\"w50\",\"pane_id\":\"w50:p1\"}}}"
    ;;
  "agent read")
    for i in \$(seq 1 30); do echo "linea \$i del panel \${3:-}"; done
    ;;
  "notification show")
    echo "\$*" >> "$tmp/notif.log"
    ;;
  *)
    exit 1
    ;;
esac
EOF
cat > "$tmp/bin/inotifywait" <<'EOF'
#!/usr/bin/env bash
sleep 0.1
exit 2
EOF
chmod +x "$tmp/bin/herdr" "$tmp/bin/inotifywait"

correr_watch() {
  local timeout="$2"
  local -a seq
  read -ra seq <<<"$1"
  printf '%s\n' "${seq[@]}" > "$tmp/secuencia"
  rm -f "$tmp/ciclo" "$tmp/notif.log"
  rc=0
  out="$(PATH="$tmp/bin:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout "$timeout" --json)" || rc=$?
}

# 1. working -> idle -> idle (default PJ_TRIO_IDLE_CYCLES=2): evento detenido con la cola del panel.
correr_watch "working idle idle" 30
[[ "$rc" -eq 0 ]] || fallo "debía despertar con detenido (rc=$rc): $out"
jq -e '.status == "changed" and .events[0].clave == "ravn-trio-50" and .events[0].estado_real == "detenido"' <<<"$out" >/dev/null \
  || fallo "evento detenido ausente: $out"
[[ "$(cat "$tmp/ciclo")" -eq 3 ]] || fallo "detenido debía salir en el ciclo 3 (2 idle tras working), salió en $(cat "$tmp/ciclo")"
cola="$(jq -r '.events[0].tail' <<<"$out")"
[[ "$(wc -l <<<"$cola")" -eq 20 ]] || fallo "la cola del panel debía tener 20 líneas: $cola"
grep -q 'linea 30 del panel' <<<"$cola" || fallo "la cola no trae la última línea: $cola"
grep -q 'linea 10 del panel' <<<"$cola" && fallo "la cola trae más de 20 líneas: $cola"
grep -qF 'pj-trio watch: ravn-trio-50 (detenido)' "$tmp/notif.log" || fallo "no notificó detenido: $(cat "$tmp/notif.log" 2>/dev/null)"

# 2. Un solo ciclo idle entre working (pausa pasajera): no dispara.
correr_watch "working idle working idle working idle working idle working" 5
[[ "$rc" -eq 124 ]] || fallo "un solo ciclo idle no debía disparar (rc=$rc): $out"

# 3. idle inicial (antes de working): no dispara.
correr_watch "idle idle idle idle idle" 4
[[ "$rc" -eq 124 ]] || fallo "idle inicial sin working previo no debía disparar (rc=$rc): $out"

# 4. PJ_TRIO_IDLE_CYCLES=3: working + 2 idle no alcanza; el 3er idle sí.
printf '%s\n' working idle idle idle > "$tmp/secuencia"
rm -f "$tmp/ciclo"
rc=0
out="$(PATH="$tmp/bin:$PATH" PJ_TRIO_WATCH_INTERVAL=1 PJ_TRIO_IDLE_CYCLES=3 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout 30 --json)" || rc=$?
[[ "$rc" -eq 0 ]] || fallo "con PJ_TRIO_IDLE_CYCLES=3 debía disparar al 3er idle (rc=$rc): $out"
[[ "$(cat "$tmp/ciclo")" -eq 4 ]] || fallo "con PJ_TRIO_IDLE_CYCLES=3 debía salir en el ciclo 4, salió en $(cat "$tmp/ciclo")"

# 5. idle con avance de heartbeat_at entre ciclos: no es un freno.
printf '%s\n' working idle idle idle idle > "$tmp/secuencia"
rm -f "$tmp/ciclo"
cat > "$tmp/bin/inotifywait" <<EOF
#!/usr/bin/env bash
sleep 0.1
hb="\$(date -d "+\$(cat "$tmp/ciclo") seconds" --iso-8601=seconds)"
jq --arg hb "\$hb" '.heartbeat_at = \$hb' "$pj/.trio/ravn-trio-50/status.json" > "$tmp/st.json"
mv "$tmp/st.json" "$pj/.trio/ravn-trio-50/status.json"
exit 2
EOF
rc=0
out="$(PATH="$tmp/bin:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout 4 --json)" || rc=$?
[[ "$rc" -eq 124 ]] || fallo "idle con heartbeat avanzando no debía disparar (rc=$rc): $out"

# 6. Paso wk: PM done esperando a su WK que sigue working (#92). No hay detenido.
printf '%s\n' working 'done' 'done' 'done' 'done' 'done' > "$tmp/secuencia"
printf '%s\n' working working working working working working > "$tmp/secuencia_wk"
cat > "$tmp/bin/inotifywait" <<'EOF'
#!/usr/bin/env bash
sleep 0.1
exit 2
EOF
chmod +x "$tmp/bin/inotifywait"
ahora="$(date --iso-8601=seconds)"
cat > "$pj/.trio/ravn-trio-50/status.json" <<EOF
{"ticket":"ravn-trio-50","estado":"en-curso","paso":"wk","owner":"pm-ravn-trio-50","heartbeat_at":"$ahora","timestamp":"$ahora"}
EOF
rm -f "$tmp/ciclo"
rc=0
out="$(PATH="$tmp/bin:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout 5 --json)" || rc=$?
[[ "$rc" -eq 124 ]] || fallo "PM done con WK working no debía dar detenido (rc=$rc): $out"

# 7. Paso wk: el WK de verdad idle (aunque el PM siga done) sí da detenido, con la cola del WK.
printf '%s\n' working idle idle > "$tmp/secuencia_wk"
rm -f "$tmp/ciclo"
rc=0
out="$(PATH="$tmp/bin:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout 30 --json)" || rc=$?
[[ "$rc" -eq 0 ]] || fallo "WK idle sostenido debía dar detenido (rc=$rc): $out"
jq -e '.events[0].estado_real == "detenido" and .events[0].active_agent == "wk-ravn-trio-50"' <<<"$out" >/dev/null \
  || fallo "evento detenido del WK ausente: $out"
[[ "$(cat "$tmp/ciclo")" -eq 3 ]] || fallo "detenido del WK debía salir en el ciclo 3, salió en $(cat "$tmp/ciclo")"
grep -q 'linea 30 del panel wk-ravn-trio-50' <<<"$(jq -r '.events[0].tail' <<<"$out")" || fallo "la cola no es la del WK: $out"
rm -f "$tmp/secuencia_wk"

echo "OK watch detenido"
