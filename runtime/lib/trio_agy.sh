#!/usr/bin/env bash

# Espera de agente listo antes del arranque.
# shellcheck disable=SC2034,SC2154 # Globals are shared by runtime/scripts/start.

# La confianza de carpetas la gestiona la workstation (trustedWorkspaces de agy);
# pj-trio no la escribe: solo detecta el diálogo, avisa y espera una tecla.

trio_notificar() {
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -u critical "ravn-trio" "$*" || true
    fi
    print_warn "$*" >&2
}

# _trio_pausa_manual <agente>: pausa interactiva sin timeout. Lee una tecla del
# tty del usuario (TRIO_READY_TTY permite apuntar esa entrada a otra parte en
# las pruebas) y continúa con cualquier pulsación, sin re-chequear la pantalla.
# Abre el fd del tty antes de avisar: sin entrada de dónde leer la tecla no
# anuncia la pausa (cae al sondeo del llamador).
# 0 si llegó la tecla; 1 si no hay entrada de dónde leerla.
_trio_pausa_manual() {
    local agente="$1" tty="${TRIO_READY_TTY:-/dev/tty}" fd
    if ! { exec {fd}<"$tty"; } 2>/dev/null; then
        print_error "no pude leer una tecla de ${tty}; sigo sin la pausa manual." >&2
        return 1
    fi
    print_warn "${agente}: esperando una tecla tuya (Enter) para continuar..." >&2
    if ! { read -rn1 -u "$fd"; } 2>/dev/null; then
        exec {fd}<&-
        print_error "no pude leer una tecla de ${tty}; sigo sin la pausa manual." >&2
        return 1
    fi
    exec {fd}<&-
    return 0
}

# esperar_agente_listo <agente> [<pane_id>]: 0 si quedó idle (o done) con
# interactive_ready=true y el prompt `>` visible (cursor: sin exigir el `>`, que
# cursor-agent no muestra) sin diálogo de confianza (o si
# el usuario pulsó una tecla sobre el diálogo); 1 si venció el timeout sin
# diálogo (o sin entrada de dónde leer la tecla).
# Espera reactiva con `herdr agent wait --until idle --until done --until blocked`
# (el diálogo de confianza sale como blocked) y confirma con `herdr agent get`
# (agent_status + interactive_ready) y `herdr agent read` (pantalla).
esperar_agente_listo() {
    local agente="$1" fallback_pane="${2:-}"
    local -a herdr_cmd=(herdr)
    [[ -n "${herdr_session:-}" ]] && herdr_cmd+=(--session "$herdr_session")
    local timeout="${TRIO_READY_TIMEOUT:-180}" intervalo="${TRIO_READY_INTERVAL:-2}"
    local tramo_ms="${TRIO_READY_WAIT_SLICE_MS:-10000}"
    local inicio=$SECONDS avisado=0 pausa=1 agent_json estado interactive_ready kind_agente pantalla target restante_ms
    while (( SECONDS - inicio < timeout )); do
        target="$agente"
        if [[ -n "$fallback_pane" ]] && ! "${herdr_cmd[@]}" agent get "$target" >/dev/null 2>&1; then
            target="$fallback_pane"
        fi
        pantalla="$("${herdr_cmd[@]}" agent read "$target" 2>/dev/null | tail -n 60 || true)"
        if grep -qiE 'trust (the contents of )?this (project|folder)|Yes, I trust this folder' <<<"$pantalla"; then
            if [[ "$avisado" -eq 0 ]]; then
                trio_notificar "${agente}: agy pide confiar en la carpeta. Aceptá el diálogo en herdr y pulsá Enter para continuar."
                avisado=1
            fi
            if [[ "$pausa" -eq 1 ]] && _trio_pausa_manual "$agente"; then
                return 0
            fi
            # Sin tty de dónde leer la tecla: como antes, sondeo hasta el timeout.
            pausa=0
        else
            restante_ms=$(( (timeout - (SECONDS - inicio)) * 1000 ))
            (( restante_ms < tramo_ms )) || restante_ms="$tramo_ms"
            (( restante_ms > 0 )) || restante_ms=1
            "${herdr_cmd[@]}" agent wait "$target" --until idle --until "done" --until blocked --timeout "$restante_ms" >/dev/null 2>&1 || true
            pantalla="$("${herdr_cmd[@]}" agent read "$target" 2>/dev/null | tail -n 60 || true)"
            agent_json="$("${herdr_cmd[@]}" agent get "$target" 2>/dev/null || true)"
            estado="$(jq -r '.result.agent.agent_status // .result.agent.status // .result.status // empty' <<<"$agent_json" 2>/dev/null || true)"
            interactive_ready="$(jq -r '.result.agent.interactive_ready // .result.interactive_ready // false' <<<"$agent_json" 2>/dev/null || true)"
            kind_agente="$(jq -r '.result.agent.agent // empty' <<<"$agent_json" 2>/dev/null || true)"
            if [[ ("$estado" == idle || "$estado" == "done") && "$interactive_ready" == true ]]; then
                # agy: exige la línea `>` sola. cursor-agent nunca la muestra (su
                # prompt es `→ Plan, search, build anything`): basta interactive_ready
                # sin diálogo de confianza en pantalla.
                if grep -qE '^[[:space:]]*>[[:space:]]*$' <<<"$pantalla"; then
                    return 0
                fi
                if [[ "$kind_agente" == cursor ]] \
                    && ! grep -qiE 'trust (the contents of )?this (project|folder)|Yes, I trust this folder' <<<"$pantalla"; then
                    return 0
                fi
            fi
        fi
        sleep "$intervalo"
    done
    return 1
}
