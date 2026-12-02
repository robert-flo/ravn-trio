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
    st="\$(sed -n "\${n}p" "\$seq_f")"
    [[ -n "\$st" ]] || st="\$(tail -n 1 "\$seq_f")"
    echo "{\"result\":{\"agent\":{\"name\":\"\${3:-}\",\"agent_status\":\"\$st\",\"workspace_id\":\"w50\",\"pane_id\":\"w50:p1\"}}}"
    ;;
  "agent read")
    for i in \$(seq 1 30); do echo "linea \$i del panel"; done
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

# --- #92: «detenido» con el estado del agente que tiene el paso (wk/rv/os) ---
# Stub con secuencias separadas: pm-* lee secuencia_pm; wk-/rv-/os-* leen secuencia_ag.
cuota_agy_1='⚠ Individual quota reached. Please upgrade your subscription to increase your limits.'
cuota_agy_2='Resets in 3h56m30s.'
mkdir -p "$tmp/bin_paso"
cat > "$tmp/bin_paso/herdr" <<EOF
#!/usr/bin/env bash
ciclo_f="$tmp/ciclo"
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
    seq_f="$tmp/secuencia_ag"
    [[ "\${3:-}" == pm-* ]] && seq_f="$tmp/secuencia_pm"
    st="\$(sed -n "\${n}p" "\$seq_f")"
    [[ -n "\$st" ]] || st="\$(tail -n 1 "\$seq_f")"
    echo "{\"result\":{\"agent\":{\"name\":\"\${3:-}\",\"agent_status\":\"\$st\",\"workspace_id\":\"w50\",\"pane_id\":\"w50:p1\"}}}"
    ;;
  "agent read")
    if [[ "\${3:-}" == pm-* ]]; then
      echo "cola del PM"
    elif [[ -f "$tmp/panel_cuota" ]]; then
      printf '%s\n%s\n' '$cuota_agy_1' '$cuota_agy_2'
    else
      for i in \$(seq 1 30); do echo "linea \$i del panel"; done
    fi
    ;;
  "notification show")
    echo "\$*" >> "$tmp/notif.log"
    ;;
  *)
    exit 1
    ;;
esac
EOF
cp "$tmp/bin/inotifywait" "$tmp/bin_paso/inotifywait"
cat > "$tmp/bin_paso/inotifywait" <<'EOF'
#!/usr/bin/env bash
sleep 0.1
exit 2
EOF
chmod +x "$tmp/bin_paso/herdr" "$tmp/bin_paso/inotifywait"

poner_paso() {
  jq --arg p "$1" --arg hb "${2:-$(date --iso-8601=seconds)}" '.paso = $p | .heartbeat_at = $hb | .timestamp = $hb' \
    "$pj/.trio/ravn-trio-50/status.json" > "$tmp/st.json"
  mv "$tmp/st.json" "$pj/.trio/ravn-trio-50/status.json"
}
correr_paso() { # <paso> <seq_pm> <seq_ag> <timeout> [cuota] [hb]
  poner_paso "$1" "${6:-}"
  read -ra _spm <<<"$2"; read -ra _sag <<<"$3"
  printf '%s\n' "${_spm[@]}" > "$tmp/secuencia_pm"
  printf '%s\n' "${_sag[@]}" > "$tmp/secuencia_ag"
  rm -f "$tmp/ciclo" "$tmp/notif.log" "$tmp/panel_cuota"
  [[ -z "${5:-}" ]] || : > "$tmp/panel_cuota"
  rc=0
  out="$(PATH="$tmp/bin_paso:$PATH" PJ_TRIO_WATCH_INTERVAL=1 "$aqui/pj-trio" watch "$pj" --ticket ravn-trio-50 --timeout "$4" --json)" || rc=$?
}

# 6. PM done/idle esperando a su WK en working: no hay «detenido» aunque pasen más de IDLE_CYCLES ciclos.
correr_paso wk "working done done done done done" "working working working working working working" 6
[[ "$rc" -eq 124 ]] || fallo "PM done con WK working no debía dar detenido (rc=$rc): $out"

# 7. WK realmente idle (el PM sigue working): detenido tras IDLE_CYCLES ciclos, sin cambio de paso ni de latido.
correr_paso wk "working working working working working" "working idle idle idle idle" 30
[[ "$rc" -eq 0 ]] || fallo "WK idle real debía dar detenido (rc=$rc): $out"
jq -e '.events[0].estado_real == "detenido"' <<<"$out" >/dev/null || fallo "WK idle real: evento detenido ausente: $out"
jq -e '(.events[0].tail | contains("linea 30 del panel")) and (.events[0].tail | contains("cola del PM") | not)' <<<"$out" >/dev/null \
  || fallo "detenido del WK debía traer la cola del WK, no la del PM: $out"
[[ "$(cat "$tmp/ciclo")" -eq 3 ]] || fallo "WK idle: detenido debía salir en el ciclo 3, salió en $(cat "$tmp/ciclo")"

# 8. Paso rv: decide el RV, no el PM.
correr_paso rv "working done done done done done" "working working working working working working" 6
[[ "$rc" -eq 124 ]] || fallo "PM done con RV working no debía dar detenido (rc=$rc): $out"
correr_paso rv "working working working working working" "working idle idle idle idle" 30
[[ "$rc" -eq 0 ]] || fallo "RV idle real debía dar detenido (rc=$rc): $out"
jq -e '.events[0].estado_real == "detenido"' <<<"$out" >/dev/null || fallo "RV idle real: evento detenido ausente: $out"

# 9. Paso os: decide el OS.
correr_paso os "working done done done done done" "working working working working working working" 6
[[ "$rc" -eq 124 ]] || fallo "PM done con OS working no debía dar detenido (rc=$rc): $out"
correr_paso os "working working working working working" "working idle idle idle idle" 30
[[ "$rc" -eq 0 ]] || fallo "OS idle real debía dar detenido (rc=$rc): $out"
jq -e '.events[0].estado_real == "detenido"' <<<"$out" >/dev/null || fallo "OS idle real: evento detenido ausente: $out"

# 10. Otros pasos: sigue decidiendo el estado del PM.
correr_paso merge "working idle idle idle idle" "working working working working working" 30
[[ "$rc" -eq 0 ]] || fallo "paso merge con PM idle debía dar detenido (rc=$rc): $out"
jq -e '.events[0].estado_real == "detenido"' <<<"$out" >/dev/null || fallo "paso merge: evento detenido ausente: $out"

# 11. sin-cuota (texto literal de agy) gana sobre detenido (latido fresco) y sobre colgado (latido vencido).
for hb in "" "2020-01-01T00:00:00-06:00"; do
  correr_paso wk "working working working working" "working idle idle idle" 30 cuota "$hb"
  [[ "$rc" -eq 0 ]] || fallo "cuota de agy debía despertar a watch (hb='$hb', rc=$rc): $out"
  jq -e '.events[0].estado_real == "sin-cuota" and .events[0].quota_resets_in == "3h56m30s"' <<<"$out" >/dev/null \
    || fallo "cuota de agy debía dar evento sin-cuota con quota_resets_in (hb='$hb'): $out"
  jq -e '(.events[0].tail | contains("Individual quota reached")) and (.events[0].tail | contains("cola del PM") | not)' <<<"$out" >/dev/null \
    || fallo "sin-cuota debía traer la cola del agente con la cuota (hb='$hb'): $out"
  jq -e 'any(.events[]; .estado_real == "detenido") | not' <<<"$out" >/dev/null || fallo "sin-cuota no debía convivir con detenido: $out"
  grep -qF 'pj-trio watch: ravn-trio-50 (sin-cuota)' "$tmp/notif.log" || fallo "no notificó sin-cuota: $(cat "$tmp/notif.log" 2>/dev/null)"
  grep -qF '3h56m30s' "$tmp/notif.log" || fallo "la notificación de sin-cuota debía incluir el tiempo de reinicio: $(cat "$tmp/notif.log" 2>/dev/null)"
done
rm -f "$tmp/panel_cuota"

echo "OK watch detenido"
