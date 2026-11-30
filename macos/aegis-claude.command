#!/usr/bin/env bash
#
# Aegis Claude v2.0 (macOS) — Identity Reset, Network Leak Diagnostic & Runtime Guard.
# Modular Darwin suite compatible with stock macOS /bin/bash 3.2 + built-in JXA & Perl.
# Zero external dependencies; never triggers the Xcode Command Line Tools popup.
#
# Usage:
#   bash macos/aegis-claude.command                                  # Interactive TUI
#   bash macos/aegis-claude.command --check --network                # Read-only check
#   bash macos/aegis-claude.command --check --network --json         # JSON report (IP suppressed)
#   bash macos/aegis-claude.command --repair --network --apply       # Enable Runtime Guard & hygiene
#   bash macos/aegis-claude.command --restore latest --apply         # Rollback via SHA-256 manifest

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-}"
HOME_DIR="${HOME_DIR%/}"
if [ -z "$HOME_DIR" ] || [ ! -d "$HOME_DIR" ]; then
  echo "HOME is not set to a valid directory." >&2
  exit 1
fi

AEGIS_HOME="${AEGIS_CLAUDE_HOME:-$HOME_DIR/.aegis-claude}"
AEGIS_HOME="${AEGIS_HOME%/}"
STATE_DIR="$AEGIS_HOME/state"
BACKUPS_DIR="$AEGIS_HOME/backups"
RUNTIME_DIR="$AEGIS_HOME/runtime"
RUNTIME_BIN="$RUNTIME_DIR/bin"

ACTION=""
WITH_NETWORK=0
ROUTE_PREF="auto"
PROJECT_DIR=""
REPAIR_TIME=0
DESKTOP_SHORTCUT=0
BROWSER_SHORTCUT=0
BROWSER_URL="https://claude.ai"
APPLY=0
FORCE=0
AS_JSON=0
RESTORE_ID=""
REQ_LANG=""

while [ $# -gt 0 ]; do
  case "$1" in
    --check) ACTION="check" ;;
    --repair) ACTION="repair" ;;
    --restore)
      ACTION="restore"
      shift
      RESTORE_ID="${1:-latest}"
      ;;
    --reset-identity) ACTION="reset" ;;
    --launch-desktop) ACTION="desktop" ;;
    --launch-browser) ACTION="browser" ;;
    --browser-url)
      shift
      BROWSER_URL="${1:-https://claude.ai}"
      ;;
    --network) WITH_NETWORK=1 ;;
    --desktop-shortcut) DESKTOP_SHORTCUT=1 ;;
    --browser-shortcut) BROWSER_SHORTCUT=1 ;;
    --repair-time) REPAIR_TIME=1 ;;
    --route)
      shift
      ROUTE_PREF="${1:-auto}"
      ;;
    --project)
      shift
      PROJECT_DIR="${1:-}"
      ;;
    --apply) APPLY=1 ;;
    --force) FORCE=1 ;;
    --json) AS_JSON=1 ;;
    --lang)
      shift
      REQ_LANG="${1:-}"
      ;;
  esac
  shift || true
done

# Load modular Darwin libraries
. "$SCRIPT_DIR/lib/ui_and_backup.sh"
. "$SCRIPT_DIR/lib/network_check.sh"
. "$SCRIPT_DIR/lib/runtime_profile.sh"
. "$SCRIPT_DIR/lib/config_audit.sh"

init_lang "$REQ_LANG"

render_network_report() {
  ui_section "$(tr_text "Сетевой выход и доступность Anthropic" "Network Egress & Anthropic Route")"
  if [ "$NET_VERIFIED" -eq 1 ]; then
    ui_badge ok "$(tr_text "Маршрут к Anthropic" "Anthropic API Route")" \
      "$(tr_text "Разрешён" "Allowed") ($NET_ANTHROPIC_DETAIL) · $(printf '%s' "$NET_ROUTE" | tr '[:lower:]' '[:upper:]') · $NET_COUNTRY ($NET_COLO) · IP: $NET_MASKED_IP"
  else
    ui_badge err "$(tr_text "Маршрут к Anthropic" "Anthropic API Route")" \
      "$(tr_text "Заблокирован / Недоступен" "Blocked / Unreachable") ($NET_ANTHROPIC_DETAIL · Direct: $NET_DIRECT_DETAIL · System: $NET_SYSTEM_DETAIL)"
  fi

  if [ "$NET_PROXY_SPLIT" -eq 1 ]; then
    ui_badge warn "$(tr_text "Режим VPN / Прокси" "VPN / Proxy Mode")" \
      "$(tr_text "Прокси-режим без TUN (обязательна изоляция System!)" "Proxy-only split without TUN (System policy required!)")"
  elif [ "$SYS_PROXY_PAC_ONLY" -eq 1 ]; then
    ui_badge warn "macOS PAC Proxy" \
      "$(tr_text "Включён только PAC Auto-Config — CLI без поддержки PAC пойдут напрямую" "PAC-only proxy active — CLI tools without PAC support bypass it")"
  elif [ "$SYS_PROXY_CFG" -eq 1 ]; then
    ui_badge info "$(tr_text "Системный прокси" "System Proxy")" "$SYS_PROXY_DISPLAY"
  fi

  if [ "$NET_DISAGREE" -eq 1 ]; then
    ui_badge warn "$(tr_text "Сверка региона" "Region Consistency")" \
      "Cloudflare=$NET_COUNTRY != GeoIP=$NET_GEO_COUNTRY (split-routing! Fallback TZ=UTC)"
  else
    ui_badge ok "$(tr_text "Профиль региона" "Regional Profile")" "TZ=$NET_TZ · Locale=$NET_LOCALE"
  fi

  local asn_label="${NET_ASN}${NET_ORG:+ $NET_ORG}"
  if [ "$NET_IS_TOR" -eq 1 ] || [ "$NET_IS_ABUSER" -eq 1 ]; then
    ui_badge err "$(tr_text "Репутация IP / ASN" "IP / ASN Reputation")" \
      "$(tr_text "Высокий риск блокировки (Tor / Abuse)" "High ban risk (Tor / Abuser)")${asn_label:+ · $asn_label}"
  elif [ "$NET_TYPE" = "datacenter" ]; then
    ui_badge warn "$(tr_text "Репутация IP / ASN" "IP / ASN Reputation")" \
      "$(tr_text "Хостинг / Дата-центр — резидентский ISP безопаснее" "Datacenter / Hosting — residential ISP is safer")${asn_label:+ · $asn_label}"
  elif [ "$NET_TYPE" = "isp" ] || [ "$NET_TYPE" = "mobile" ]; then
    ui_badge ok "$(tr_text "Репутация IP / ASN" "IP / ASN Reputation")" \
      "$(tr_text "Чистый тип сети" "Clean network type") ($(printf '%s' "$NET_TYPE" | tr '[:lower:]' '[:upper:]'))${asn_label:+ · $asn_label}"
  else
    ui_badge muted "$(tr_text "Репутация IP / ASN" "IP / ASN Reputation")" "$(tr_text "Не удалось определить ASN" "ASN lookup unavailable")"
  fi

  case "$NET_STABILITY" in
    same_egress_as_previous_observation)
      ui_badge ok "$(tr_text "Стабильность IP" "Egress Stability")" "$(tr_text "IP стабилен с прошлой проверки" "Same egress IP as previous check")"
      ;;
    egress_changed_since_previous_observation)
      ui_badge warn "$(tr_text "Стабильность IP" "Egress Stability")" \
        "$(tr_text "Выходной IP изменился с прошлой проверки" "Egress IP changed since previous check")${NET_PREV_COUNTRY:+ ($NET_PREV_COUNTRY -> $NET_COUNTRY)}"
      ;;
    *)
      ui_badge info "$(tr_text "Стабильность IP" "Egress Stability")" "$(tr_text "Первое наблюдение (сырой IP не пишется на диск)" "First observation (raw IP never stored on disk)")"
      ;;
  esac

  ui_section "$(tr_text "Проверка утечек (IPv6 · UDP WebRTC · DNS)" "Leak Audit (IPv6 · UDP WebRTC · DNS)")"
  case "$NET_IPV6_STATUS" in
    not_available)
      ui_badge ok "IPv6 Egress" "$(tr_text "Отключён / не маршрутизируется (утечки нет)" "Not routed (no IPv6 leak)")"
      ;;
    same_as_https|same_country_dualstack)
      ui_badge ok "IPv6 Egress" "$(tr_text "Совпадает со страной выхода" "Matches egress country") ($NET_IPV6_COUNTRY)"
      ;;
    *)
      ui_badge err "IPv6 Egress" "$(tr_text "УТЕЧКА IPv6!" "IPv6 LEAK!") ($NET_IPV6_COUNTRY != $NET_COUNTRY)"
      ;;
  esac

  case "$NET_STUN_STATUS" in
    not_available)
      ui_badge ok "UDP / WebRTC (STUN)" "$(tr_text "Прямой UDP закрыт (утечки нет)" "Direct UDP blocked (no leak)")"
      ;;
    same_as_https)
      ui_badge ok "UDP / WebRTC (STUN)" "$(tr_text "Завёрнут в VPN-туннель" "Routed via VPN tunnel") ($NET_STUN_MASKED)"
      ;;
    *)
      ui_badge warn "UDP / WebRTC (STUN)" "$(tr_text "UDP идёт мимо прокси! Запускайте Claude.app через пункт [3]" "UDP bypasses proxy! Launch Claude.app via Protected Mode [3]") ($NET_STUN_MASKED)"
      ;;
  esac

  case "$NET_DNS_STATUS" in
    same_country)
      ui_badge ok "System DNS" "$(tr_text "Резолвер в стране выхода" "Resolver matches egress country") ($NET_DNS_COUNTRY · $NET_DNS_MASKED · scutil:$NET_DNS_SERVERS_COUNT)"
      ;;
    country_mismatch)
      ui_badge err "System DNS" "$(tr_text "УТЕЧКА DNS! Резолвер в" "DNS LEAK! Resolver in") $NET_DNS_COUNTRY ($NET_DNS_MASKED)"
      ;;
    different_country_non_blocked|observed)
      ui_badge info "System DNS" "$(tr_text "Проверен резолвер" "Resolver checked") (${NET_DNS_COUNTRY:+$NET_DNS_COUNTRY · }$NET_DNS_MASKED · scutil:$NET_DNS_SERVERS_COUNT)"
      ;;
    *)
      ui_badge muted "System DNS" "$(tr_text "TXT-проверка резолвера недоступна" "Resolver TXT probe unavailable")"
      ;;
  esac
}

render_local_audit() {
  ui_section "$(tr_text "Локальная среда macOS, NTP, MCP и конфиги" "Local macOS Environment, NTP, MCP & Configs")"

  local real_cli claude_ver running_cnt
  real_cli="$(discover_macos_target "claude" || true)"
  claude_ver="$(detect_local_claude_version)"
  running_cnt="$(count_running_claude_procs)"

  if [ -f "$RUNTIME_DIR/profile.json" ]; then
    local ptz ppol
    ptz="$(run_js_or_py_json_get "$RUNTIME_DIR/profile.json" "timezone")"
    ppol="$(run_js_or_py_json_get "$RUNTIME_DIR/profile.json" "network_policy")"
    ui_badge ok "Runtime Profile (CLI)" "Active · TZ=${ptz:-UTC} · Policy=${ppol:-direct}${claude_ver:+ · Claude v$claude_ver} (procs:$running_cnt)"
  else
    ui_badge muted "Runtime Profile (CLI)" "$(tr_text "Не включён" "Not enabled")${real_cli:+ · CLI: $real_cli}${claude_ver:+ (v$claude_ver)}"
  fi

  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    local lready="no"
    [ -x "$RUNTIME_DIR/Launch-ClaudeDesktop.command" ] && lready="yes"
    ui_badge "$([ "$lready" = "yes" ] && echo ok || echo info)" "Claude.app (Desktop)" \
      "$(tr_text "Установлен · Защищённый лаунчер:" "Installed · Protected launcher:") $lready"
  fi

  detect_macos_time_and_ntp
  case "$MACOS_NTP_STATE" in
    on|timed_active)
      ui_badge ok "$(tr_text "Синхронизация NTP" "macOS Clock (NTP)")" "$MACOS_NTP_DETAIL"
      ;;
    off)
      ui_badge warn "$(tr_text "Синхронизация NTP" "macOS Clock (NTP)")" "$(tr_text "Выключена (Network Time: Off) — может ломать TLS/OAuth" "Disabled (Network Time: Off) — may break TLS/OAuth")"
      ;;
    *)
      ui_badge info "$(tr_text "Синхронизация NTP" "macOS Clock (NTP)")" "${MACOS_NTP_DETAIL:-unknown}"
      ;;
  esac

  if [ "$MACOS_TZ_SENSITIVE" -eq 1 ]; then
    if [ -f "$RUNTIME_DIR/profile.json" ]; then
      ui_badge info "$(tr_text "Часовой пояс macOS" "macOS Timezone")" "$MACOS_HOST_TZ ($(tr_text "перекрыт в Runtime Profile" "masked by Runtime Profile"))"
    else
      ui_badge warn "$(tr_text "Часовой пояс macOS" "macOS Timezone")" "$MACOS_HOST_TZ — $(tr_text "виден Node.js/Electron без Runtime Profile!" "visible to Node.js/Electron without Runtime Profile!")"
    fi
  else
    ui_badge ok "$(tr_text "Часовой пояс macOS" "macOS Timezone")" "${MACOS_HOST_TZ:-unknown}"
  fi

  local hp_list=() hp_line
  while IFS= read -r hp_line; do
    [ -n "$hp_line" ] && hp_list+=("$hp_line")
  done <<EOF
$(audit_hidden_proxies)
EOF
  if [ "${#hp_list[@]}" -eq 0 ]; then
    ui_badge ok "$(tr_text "Скрытые прокси" "Hidden Proxy Configs")" "$(tr_text "Чисто (.gitconfig / .npmrc / rc)" "Clean (.gitconfig / .npmrc / shell rc)")"
  else
    ui_badge warn "$(tr_text "Скрытые прокси" "Hidden Proxy Configs")" "Found: ${#hp_list[@]}"
    local h
    for h in "${hp_list[@]}"; do
      printf '      %s· %s%s\n' "$C_MUTED" "$h" "$C_RESET"
    done
  fi

  run_macos_config_audit
  if [ "${#CFG_ISSUES[@]}" -eq 0 ]; then
    ui_badge ok "$(tr_text "Конфиги & MCP Аудит" "Configs & MCP Audit")" "$(tr_text "Проверено файлов:" "Checked files:") $CFG_SCANNED_COUNT · Healthy"
  else
    local iss sev msg
    for iss in "${CFG_ISSUES[@]}"; do
      sev="${iss%%|*}"
      msg="${iss#*|}"
      msg="${msg#*|}"
      ui_badge "$sev" "Config / MCP Audit" "$msg"
    done
  fi

  local tp_hits=() tp
  while IFS= read -r tp; do
    [ -n "$tp" ] && tp_hits+=("$tp")
  done <<EOF
$(scan_third_party_oauth_macos)
EOF
  if [ "${#tp_hits[@]}" -gt 0 ]; then
    ui_badge warn "3rd-Party OAuth" "$(tr_text "Найдены следы ключей Anthropic в сторонних клиентах:" "Anthropic OAuth/API traces in 3rd-party clients:") ${#tp_hits[@]}"
  fi
}

do_check() {
  if [ "$AS_JSON" -eq 1 ]; then
    [ "$WITH_NETWORK" -eq 1 ] && run_full_network_check 0
    detect_macos_time_and_ntp
    run_macos_config_audit
    printf '{"version":"2.0.0","ip_address_suppressed":true,"route":"%s","verified":%s,"country":"%s","colo":"%s","masked_ip":"%s","timezone":"%s","locale":"%s","ipv6":"%s","stun":"%s","dns":"%s","network_type":"%s","asn":"%s","stability":"%s","host_tz":"%s","ntp":"%s","config_issues":%d}\n' \
      "$NET_ROUTE" "$([ "$NET_VERIFIED" -eq 1 ] && echo true || echo false)" "$NET_COUNTRY" "$NET_COLO" "$NET_MASKED_IP" "$NET_TZ" "$NET_LOCALE" \
      "$NET_IPV6_STATUS" "$NET_STUN_STATUS" "$NET_DNS_STATUS" "$NET_TYPE" "$NET_ASN" "$NET_STABILITY" "$MACOS_HOST_TZ" "$MACOS_NTP_STATE" "${#CFG_ISSUES[@]}"
    return 0
  fi

  ui_header "$(tr_text "Полная диагностика среды и утечек" "Full Environment & Leak Diagnostic")"
  if [ "$WITH_NETWORK" -eq 1 ]; then
    printf '\n  %s◌ %s%s\n' "$C_MUTED" "$(tr_text "Проверка маршрутов Cloudflare, Anthropic API, IPv6, STUN, DNS и ASN..." "Probing Cloudflare, Anthropic API, IPv6, STUN, DNS & ASN...")" "$C_RESET"
    run_full_network_check 0
    render_network_report
  else
    printf '\n  %sℹ %s%s\n' "$C_MUTED" "$(tr_text "Сетевые пробы пропущены (добавьте --network для полной проверки)." "Live network probes skipped (pass --network for full check).")" "$C_RESET"
  fi
  render_local_audit
}

do_repair() {
  local interactive="${1:-0}"
  ui_header "$(tr_text "Настройка защиты среды (Runtime Guard & Hygiene)" "Configure Runtime Guard & Config Hygiene")"
  printf '\n  %s◌ %s%s\n' "$C_MUTED" "$(tr_text "Анализ маршрута и среды macOS..." "Analyzing route & macOS environment...")" "$C_RESET"
  run_full_network_check "$APPLY"
  render_network_report
  render_local_audit

  local do_apply="$APPLY"
  local do_ntp="$REPAIR_TIME"
  local do_desk_sc="$DESKTOP_SHORTCUT"
  local do_br_sc="$BROWSER_SHORTCUT"
  local br_spec=""
  br_spec="$(discover_macos_browser || true)"

  if [ "$interactive" -eq 1 ] && [ "$APPLY" -ne 1 ]; then
    printf '\n  %s? %s [Y/n]: %s' "$C_ACCENT_B" "$(tr_text "Применить защиту Runtime Profile и гигиену конфигов (с Backup)?" "Apply Runtime Profile & config hygiene (creates SHA-256 Backup)?")" "$C_RESET"
    local ans="y"
    read -r ans || ans="n"
    case "$ans" in
      ""|y|Y|1) do_apply=1 ;;
      *) printf '  %s%s%s\n' "$C_MUTED" "$(tr_text "Отменено без изменений." "Canceled without changes.")" "$C_RESET"; return 0 ;;
    esac
    if [ -n "$br_spec" ] && [ -d "$HOME_DIR/Desktop" ] && [ "$do_br_sc" -ne 1 ]; then
      printf '  %s? %s [Y/n]: %s' "$C_ACCENT_B" "$(tr_text "Создать отдельный ярлык «Claude Web (Aegis Browser)» на Рабочем столе?" "Create a 'Claude Web (Aegis Browser)' launcher on your Desktop?")" "$C_RESET"
      local br_ans="y"
      read -r br_ans || br_ans="n"
      case "$br_ans" in
        ""|y|Y|1) do_br_sc=1 ;;
      esac
    fi
    if [ "$MACOS_NTP_STATE" = "off" ]; then
      printf '  %s? %s [y/N]: %s' "$C_ACCENT_B" "$(tr_text "Включить системную синхронизацию времени NTP (запрос пароля macOS)?" "Enable macOS Network Time sync (prompts for admin password)?")" "$C_RESET"
      local ntp_ans="n"
      read -r ntp_ans || ntp_ans="n"
      case "$ntp_ans" in
        y|Y|1) do_ntp=1 ;;
      esac
    fi
  fi

  if [ "$do_apply" -ne 1 ]; then
    printf '\n  %sℹ %s%s\n' "$C_INFO" "$(tr_text "Режим PREVIEW: ничего не изменено. Добавьте --apply для записи." "PREVIEW mode: nothing modified. Pass --apply to commit.")" "$C_RESET"
    return 0
  fi

  # Persist HMAC observation if we were in interactive mode (where APPLY started as 0)
  [ "$APPLY" -eq 1 ] || run_full_network_check 1
  backup_begin "runtime-guard"
  install_macos_runtime_profile "$do_desk_sc" "$do_br_sc"
  local fixed_cnt
  fixed_cnt="$(repair_macos_configs)"
  backup_seal

  if [ "$do_ntp" -eq 1 ] && [ "$FORCE" -ne 1 ]; then
    if enable_macos_ntp_privileged; then
      ui_badge ok "macOS NTP" "$(tr_text "Синхронизация времени включена" "Network Time enabled")"
    fi
  fi

  ui_section "$(tr_text "Готово" "Protection Applied")"
  ui_badge ok "Backup ID" "$BACKUP_CUR_ID"
  ui_badge ok "Runtime Profile" "TZ=$NET_TZ · $NET_LOCALE · Policy=$NET_ROUTE"
  [ "$do_br_sc" -eq 1 ] && ui_badge ok "Browser Shortcut" "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command"
  [ "$fixed_cnt" -gt 0 ] && ui_badge ok "Configs Healed" "$fixed_cnt file(s) updated"
  return 0
}

launch_protected_desktop_macos() {
  if [ -x "$RUNTIME_DIR/Launch-ClaudeDesktop.command" ]; then
    "$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    ui_badge ok "Claude Desktop" "$(tr_text "Запущен с защитой TZ/Locale и WebRTC UDP" "Launched with TZ/Locale & WebRTC UDP protection")"
  elif [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    TZ="UTC" LANG="en_US.UTF-8" open -n -a "Claude" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp
    ui_badge ok "Claude Desktop" "$(tr_text "Запущен с базовой защитой WebRTC UDP" "Launched with WebRTC UDP protection")"
  else
    ui_badge err "Claude Desktop" "$(tr_text "Claude.app не найден в /Applications" "Claude.app not found in /Applications")"
    return 1
  fi
}

launch_protected_browser_macos() {
  if [ -x "$RUNTIME_DIR/Launch-ClaudeBrowser.command" ]; then
    "$RUNTIME_DIR/Launch-ClaudeBrowser.command" "$BROWSER_URL"
    ui_badge ok "Aegis Browser" "$(tr_text "Открыт с изолированными cookies/LocalStorage, TZ и защитой WebRTC UDP" "Opened with isolated cookies/LocalStorage, TZ & WebRTC UDP guard")"
    printf '  %sℹ %s%s\n' "$C_MUTED" "$(tr_text "При сбросе идентификаторов [5] профиль этого браузера очищается автоматически, не затрагивая ваш основной браузер." "Running ID Reset [5] wipes this profile automatically without touching your personal browser.")" "$C_RESET"
    return 0
  fi
  local br_spec=""
  br_spec="$(discover_macos_browser || true)"
  if [ -n "$br_spec" ]; then
    local br_name="${br_spec%%|*}"
    local br_bin="${br_spec#*|}"
    mkdir -p "$AEGIS_HOME/browser-profile"
    TZ="UTC" LANG="en_US.UTF-8" "$br_bin" --user-data-dir="$AEGIS_HOME/browser-profile" --no-first-run --no-default-browser-check --lang=en-US --force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check "$BROWSER_URL" >/dev/null 2>&1 &
    ui_badge ok "Aegis Browser ($br_name)" "$(tr_text "Открыт изолированный профиль для claude.ai" "Opened isolated profile for claude.ai")"
    return 0
  fi
  ui_badge err "Aegis Browser" "$(tr_text "Не найден Chrome, Brave, Edge, Vivaldi или Arc в /Applications" "No Chromium browser (Chrome, Brave, Edge, Arc) found in /Applications")"
  return 1
}

# ---- Non-interactive CLI Dispatch ------------------------------------------

case "$ACTION" in
  check)
    do_check
    exit $?
    ;;
  repair)
    do_repair 0
    exit $?
    ;;
  restore)
    ui_header "$(tr_text "Откат изменений из транзакционного бэкапа" "Restore from Transactional Backup")"
    printf '\n'
    backup_restore "$RESTORE_ID" "$APPLY" "$FORCE"
    exit $?
    ;;
  reset)
    if [ "$APPLY" -eq 1 ]; then
      exec bash "$SCRIPT_DIR/reset-claude-identity.command" --apply
    else
      exec bash "$SCRIPT_DIR/reset-claude-identity.command"
    fi
    ;;
  desktop)
    ui_header
    printf '\n'
    launch_protected_desktop_macos
    exit $?
    ;;
  browser)
    ui_header
    printf '\n'
    launch_protected_browser_macos
    exit $?
    ;;
esac

# ---- Interactive TUI Loop --------------------------------------------------

SEL=0
while true; do
  clear 2>/dev/null || printf '\n\n'
  ui_header
  printf '\n'
  if [ -f "$RUNTIME_DIR/profile.json" ]; then
    ptz="$(run_js_or_py_json_get "$RUNTIME_DIR/profile.json" "timezone")"
    ppol="$(run_js_or_py_json_get "$RUNTIME_DIR/profile.json" "network_policy")"
    ui_badge active "Runtime Guard" "Active (TZ=${ptz:-UTC} · Policy=${ppol:-direct})"
  else
    ui_badge muted "Runtime Guard" "$(tr_text "Выключена — выберите [2] для настройки" "Inactive — choose [2] to enable")"
  fi
  if [ "$LAST_NET_CHECKED" -eq 1 ]; then
    ui_badge "$([ "$NET_VERIFIED" -eq 1 ] && echo ok || echo err)" "Anthropic Route" "$NET_COUNTRY ($NET_COLO) · $NET_ANTHROPIC_DETAIL · IPv6:$NET_IPV6_STATUS · UDP:$NET_STUN_STATUS"
  fi

  printf '\n  %s────────────────────────────────────────────────────────────────────%s\n' "$C_BORDER" "$C_RESET"
  M0="$(tr_text "Полная диагностика сети, утечек и среды" "Full Network, Leak & Environment Diagnostic")"
  M1="$(tr_text "Включить защиту среды и ярлыки (Runtime Guard)" "Enable Runtime Guard & Create Shortcuts")"
  M2="$(tr_text "Запустить Claude Desktop в защищённом режиме" "Launch Claude Desktop (Protected Mode)")"
  M3="$(tr_text "Открыть чистый изолированный браузер для Claude (claude.ai)" "Open Clean Isolated Browser for Claude (claude.ai)")"
  M4="$(tr_text "Сбросить локальные ID Claude (+ профиль Aegis-браузера)" "Reset Local Claude IDs (+ Aegis Browser Profile)")"
  M5="$(tr_text "Откатить изменения из бэкапа (Restore)" "Restore from Transactional Backup")"
  M6="$(tr_text "Выход" "Exit")"

  idx=0
  for label in "$M0" "$M1" "$M2" "$M3" "$M4" "$M5" "$M6"; do
    num=$((idx + 1))
    if [ "$idx" -eq "$SEL" ]; then
      printf '  %s❯ [%d] %s%s\n' "$C_ACCENT_B" "$num" "$label" "$C_RESET"
    else
      printf '    [%d] %s\n' "$num" "$label"
    fi
    idx=$((idx + 1))
  done
  printf '  %s────────────────────────────────────────────────────────────────────%s\n' "$C_BORDER" "$C_RESET"
  printf '  %s%s%s\n' "$C_MUTED" "$(tr_text "[↑/↓] Навигация · [Enter] Выбор · [1..7] Быстро · [L] Рус/Eng · [Q] Выход" "[↑/↓] Navigate · [Enter] Select · [1..7] Quick · [L] Eng/Рус · [Q] Quit")" "$C_RESET"

  IFS= read -rsn1 key || exit 0
  if [ "$key" = "$ESC" ]; then
    IFS= read -rsn2 -t 1 rest || rest=""
    case "$rest" in
      "[A") SEL=$(( (SEL + 6) % 7 )) ;;
      "[B") SEL=$(( (SEL + 1) % 7 )) ;;
    esac
    continue
  fi

  action_pick=""
  case "$key" in
    "") action_pick="$SEL" ;;
    1) action_pick=0 ;;
    2) action_pick=1 ;;
    3) action_pick=2 ;;
    4) action_pick=3 ;;
    5) action_pick=4 ;;
    6) action_pick=5 ;;
    7|q|Q) printf '\n'; exit 0 ;;
    l|L) toggle_lang; continue ;;
  esac

  case "$action_pick" in
    0)
      SEL=0; clear 2>/dev/null || true
      WITH_NETWORK=1 do_check
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    1)
      SEL=1; clear 2>/dev/null || true
      do_repair 1
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    2)
      SEL=2; clear 2>/dev/null || true
      ui_header
      printf '\n'
      launch_protected_desktop_macos || true
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    3)
      SEL=3; clear 2>/dev/null || true
      ui_header
      printf '\n'
      launch_protected_browser_macos || true
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    4)
      SEL=4; clear 2>/dev/null || true
      bash "$SCRIPT_DIR/reset-claude-identity.command"
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    5)
      SEL=5; clear 2>/dev/null || true
      ui_header "$(tr_text "Откат изменений из транзакционного бэкапа" "Restore from Transactional Backup")"
      printf '\n'
      if backup_restore "latest" 0 "$FORCE"; then
        printf '\n  %s? %s [y/N]: %s' "$C_ACCENT_B" "$(tr_text "Подтвердить восстановление из этого бэкапа?" "Confirm restore from this backup?")" "$C_RESET"
        read -r yn || yn="n"
        case "$yn" in
          y|Y|1) backup_restore "latest" 1 "$FORCE" ;;
        esac
      fi
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    6)
      printf '\n'
      exit 0
      ;;
  esac
done
