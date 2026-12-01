#!/usr/bin/env bash
# Prueba con stubs de herdr/notify-send: espera de agente listo y diálogo de confianza de agy.
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fallo() { echo "FALLO: $*" >&2; exit 1; }

mkdir -p "$tmp/bin"
# herdr stub: las primeras N lecturas muestran el diálogo de confianza; luego idle.
cat >"$tmp/bin/herdr" <<'STUB'
#!/usr/bin/env bash
c="$STUB_DIR/count"; n=$(cat "$c" 2>/dev/null || echo 0)
case "$1 $2" in
  "agent read") n=$((n+1)); echo "$n" >"$c"
     if (( n <= ${STUB_TRUST_READS:-0} )); then printf 'Do you trust the contents of this project?\n> Yes, I trust this folder\n'; else printf '%s\n' "${STUB_PROMPT:->}"; fi ;;
  "agent get") echo "{\"result\":{\"agent\":{\"agent\":\"${STUB_AGENT:-agy}\",\"agent_status\":\"${STUB_STATUS:-idle}\",\"interactive_ready\":${STUB_INTERACTIVE_READY:-true}}}}" ;;
  "agent wait") echo "$*" >>"$STUB_DIR/waits"
     echo "{\"result\":{\"agent\":{\"agent_status\":\"${STUB_STATUS:-idle}\"}}}" ;;
esac
STUB
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "$*" >>"$STUB_DIR/notify"\n' >"$tmp/bin/notify-send"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" STUB_DIR="$tmp" TRIO_READY_INTERVAL=0

# shellcheck disable=SC1091
source "$aqui/runtime/lib/presentation.sh"
# shellcheck disable=SC1091
source "$aqui/runtime/lib/trio_agy.sh"
export -f esperar_agente_listo trio_notificar print_warn print_error
declare -F _trio_pausa_manual >/dev/null 2>&1 && export -f _trio_pausa_manual

# tty de pruebas: fifo sin datos; si el código pide una tecla cuando no debe,
# se queda colgado y el timeout de la prueba lo mata.
mkfifo "$tmp/tty"

# 1. Control positivo: agente idle y sin diálogo → listo de una, sin pausa.
timeout 10 env TRIO_READY_TTY="$tmp/tty" bash -c 'esperar_agente_listo pm-x' 2>/dev/null \
  || fallo "idle directo debería estar listo sin pedir tecla"
[[ ! -f "$tmp/notify" ]] || fallo "no debería notificar sin diálogo"
# Espera reactiva: herdr agent wait por idle/done/blocked (sin sleeps fijos).
grep -qE '^agent wait pm-x --until idle --until done --until blocked --timeout [0-9]+$' "$tmp/waits" \
  || fallo "debería esperar con herdr agent wait --until idle --until done --until blocked: $(cat "$tmp/waits" 2>/dev/null)"

# 1b. done (idle sin ver) también es listo.
rm -f "$tmp/count" "$tmp/notify" "$tmp/waits"
timeout 10 env STUB_STATUS=done TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=2 bash -c 'esperar_agente_listo pm-x' 2>/dev/null \
  || fallo "done debería contar como listo"

# 2. Diálogo de confianza visible → aviso + pausa manual: sin tecla no avanza
#    solo (el timeout de 1 s no lo mata) y con la tecla continúa.
rm -f "$tmp/count" "$tmp/notify"
export TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 STUB_TRUST_READS=999
esperar_agente_listo pm-x >/dev/null 2>"$tmp/err" & pid=$!
sleep 2
# El job muerto queda zombie hasta el wait: kill -0 seguiría respondiendo.
estado_ps="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
[[ "$estado_ps" == *Z* || -z "$estado_ps" ]] \
  && fallo "con diálogo debería seguir esperando la tecla, no vencer solo"
# El wait queda acotado: una regresión que tras la tecla re-entre en la pausa
# (o vuelva a sondear) debe hacer fallar la prueba, no colgar el job.
reads_tecla="$(cat "$tmp/count")"
printf '\n' >"$tmp/tty"
listo=0
for _ in $(seq 1 50); do
    estado_ps="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
    [[ -z "$estado_ps" || "$estado_ps" == *Z* ]] && { listo=1; break; }
    sleep 0.1
done
[[ "$listo" -eq 1 ]] || {
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    fallo "tras la tecla debería continuar, no re-entrar en la pausa"
}
wait "$pid" || fallo "tras la tecla debería continuar"
# Tras la tecla no hay más sondeos (ni re-lecturas del diálogo) ni otra pausa.
[[ "$(cat "$tmp/count")" -eq "$reads_tecla" ]] || fallo "tras la tecla no se debería volver a sondear"
[[ "$(grep -c "esperando una tecla" "$tmp/err")" -eq 1 ]] || fallo "la pausa debería avisar una sola vez"
[[ "$(wc -l <"$tmp/notify")" -eq 1 ]] || fallo "debería notificar una sola vez"
grep -q "pm-x" "$tmp/notify" || fallo "el aviso debería nombrar al agente"
grep -qi "enter" "$tmp/err" || fallo "la pausa debería pedir Enter"
unset TRIO_READY_TTY TRIO_READY_TIMEOUT STUB_TRUST_READS

# 3. Sin diálogo y sin idle: no toca la pausa y vence al timeout como antes.
rm -f "$tmp/count" "$tmp/notify"
rc3=0
timeout 10 env STUB_STATUS=working TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 \
  bash -c 'esperar_agente_listo pm-x' 2>/dev/null || rc3=$?
[[ "$rc3" -eq 1 ]] || fallo "sin idle debería vencer al timeout (rc=$rc3)"

# 4. Diálogo pero sin tty de dónde leer la tecla: no se cuelga; sondea y vence.
rm -f "$tmp/count"
rc4=0
timeout 10 env STUB_TRUST_READS=999 TRIO_READY_TTY="$tmp/no-existe" TRIO_READY_TIMEOUT=1 \
  bash -c 'esperar_agente_listo pm-x' 2>"$tmp/err4" || rc4=$?
[[ "$rc4" -ne 124 ]] || fallo "sin tty no debería colgarse"
# Sin tty cae al sondeo: anuncia que no puede leer la tecla y no promete la pausa.
grep -q "no pude leer" "$tmp/err4" || fallo "sin tty debería avisar que no puede leer la tecla"
grep -q "esperando una tecla" "$tmp/err4" && fallo "sin tty no debería anunciar la pausa"
# 5. idle con interactive_ready=false: no retorna 0, vence al timeout.
rm -f "$tmp/count"
rc5=0
timeout 10 env STUB_STATUS=idle STUB_INTERACTIVE_READY=false TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 \
  bash -c 'esperar_agente_listo pm-x' 2>/dev/null || rc5=$?
[[ "$rc5" -eq 1 ]] || fallo "con interactive_ready=false no debería retornar 0 (rc=$rc5)"

# 6. idle con interactive_ready=true pero sin prompt '>' en pantalla: no retorna 0, vence al timeout.
rm -f "$tmp/count"
rc6=0
timeout 10 env STUB_STATUS=idle STUB_INTERACTIVE_READY=true STUB_PROMPT="Cargando interfaz..." TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 \
  bash -c 'esperar_agente_listo pm-x' 2>/dev/null || rc6=$?
[[ "$rc6" -eq 1 ]] || fallo "sin prompt '>' en pantalla no debería retornar 0 (rc=$rc6)"

# Hallazgo del run real (herdr 0.9.5, PR #85): cursor-agent queda idle con
# interactive_ready=true en ~8 s, pero su pantalla es `  → Plan, search, build
# anything` y nunca una línea `>` sola. Exigirle el `>` lo dejaba en timeout.
pantalla_cursor='  → Plan, search, build anything'

# 7. cursor idle + interactive_ready con la pantalla real → listo, sin pausa.
rm -f "$tmp/count" "$tmp/notify"
rc7=0
timeout 10 env STUB_AGENT=cursor STUB_STATUS=idle STUB_INTERACTIVE_READY=true STUB_PROMPT="$pantalla_cursor" \
  TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=2 bash -c 'esperar_agente_listo rv-ravn-trio-pr85' 2>/dev/null || rc7=$?
[[ "$rc7" -eq 0 ]] || fallo "cursor idle+interactive_ready con '→ Plan, search, build anything' debería estar listo (rc=$rc7)"
[[ ! -f "$tmp/notify" ]] || fallo "cursor sin diálogo no debería notificar"

# 8. cursor con interactive_ready=false: no basta la pantalla, vence al timeout.
rm -f "$tmp/count"
rc8=0
timeout 10 env STUB_AGENT=cursor STUB_STATUS=idle STUB_INTERACTIVE_READY=false STUB_PROMPT="$pantalla_cursor" \
  TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 bash -c 'esperar_agente_listo rv-x' 2>/dev/null || rc8=$?
[[ "$rc8" -eq 1 ]] || fallo "cursor con interactive_ready=false no debería retornar 0 (rc=$rc8)"

# 9. cursor con diálogo de confianza en pantalla: sigue avisando y no da listo solo.
rm -f "$tmp/count" "$tmp/notify"
rc9=0
timeout 10 env STUB_AGENT=cursor STUB_TRUST_READS=999 TRIO_READY_TTY="$tmp/no-existe" TRIO_READY_TIMEOUT=1 \
  bash -c 'esperar_agente_listo rv-x' 2>/dev/null || rc9=$?
[[ "$rc9" -eq 1 ]] || fallo "cursor con diálogo de confianza no debería dar listo (rc=$rc9)"
[[ -f "$tmp/notify" ]] || fallo "cursor con diálogo de confianza debería notificar"

# 10. agy conserva el chequeo del '>': la pantalla de cursor no le alcanza.
rm -f "$tmp/count"
rc10=0
timeout 10 env STUB_AGENT=agy STUB_STATUS=idle STUB_INTERACTIVE_READY=true STUB_PROMPT="$pantalla_cursor" \
  TRIO_READY_TTY="$tmp/tty" TRIO_READY_TIMEOUT=1 bash -c 'esperar_agente_listo pm-x' 2>/dev/null || rc10=$?
[[ "$rc10" -eq 1 ]] || fallo "agy sin línea '>' no debería retornar 0 (rc=$rc10)"

# 11. Aserción estática: la regla de listo distingue cursor por .result.agent.agent
#     y el '>' sigue exigido para agy.
grep -qF '.result.agent.agent' "$aqui/runtime/lib/trio_agy.sh" \
  || fallo "esperar_agente_listo debe leer .result.agent.agent para distinguir cursor"
grep -qF "'^[[:space:]]*>[[:space:]]*\$'" "$aqui/runtime/lib/trio_agy.sh" \
  || fallo "esperar_agente_listo debe conservar el chequeo del prompt '>' para agy"

echo "OK espera de agente"
