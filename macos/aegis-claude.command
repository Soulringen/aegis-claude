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
#   bash macos/aegis-claude.command --repair --network --apply       # Enable Runtime Guard & fix configs
#   bash macos/aegis-claude.command --restore latest --apply         # Restore via SHA-256 manifest
#   bash macos/aegis-claude.command --lang en                        # UI language (ru|en)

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
BROWSER_URL="https://check.aigis.help/"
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
      BROWSER_URL="${1:-https://check.aigis.help/}"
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

# Load modular Darwin libraries (with automatic fallback to ~/.aegis-claude/app/lib if dragged separately)
AEGIS_LIB_DIR=""
AEGIS_RESET_SCRIPT="$SCRIPT_DIR/reset-claude-identity.command"
if [ -f "$SCRIPT_DIR/lib/ui_and_backup.sh" ] && [ -f "$SCRIPT_DIR/lib/runtime_profile.sh" ]; then
  AEGIS_LIB_DIR="$SCRIPT_DIR/lib"
elif [ -f "$AEGIS_HOME/app/lib/ui_and_backup.sh" ] && [ -f "$AEGIS_HOME/app/lib/runtime_profile.sh" ]; then
  AEGIS_LIB_DIR="$AEGIS_HOME/app/lib"
  [ -f "$AEGIS_RESET_SCRIPT" ] || AEGIS_RESET_SCRIPT="$AEGIS_HOME/app/reset-claude-identity.command"
else
  printf '\n[ОШИБКА / ERROR] Не найдена папка библиотек macos/lib рядом с aegis-claude.command.\n' >&2
  printf 'Не перетаскивайте файл aegis-claude.command отдельно от папки macos/ — запускайте его из распакованного архива:\n' >&2
  printf '  cd ~/Downloads/aegis-claude-main && bash macos/aegis-claude.command\n\n' >&2
  if [ -t 0 ] && [ -t 1 ]; then
    printf 'Нажмите Enter, чтобы закрыть окно / Press Enter to close...' >&2
    read -r _ || true
  fi
  exit 1
fi

. "$AEGIS_LIB_DIR/ui_and_backup.sh"
. "$AEGIS_LIB_DIR/network_check.sh"
. "$AEGIS_LIB_DIR/runtime_profile.sh"
. "$AEGIS_LIB_DIR/config_audit.sh"

# Keep ~/.aegis-claude/app synced whenever running from a full folder after initial setup
if [ -d "$AEGIS_HOME" ] && [ "$AEGIS_LIB_DIR" = "$SCRIPT_DIR/lib" ]; then
  sync_macos_app_bundle
fi

init_lang "$REQ_LANG"

# ---- Small presentation helpers ---------------------------------------------

upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

join_dot() {
  # join_dot <part> [part...]: joins the non-empty parts with " · "
  local out="" p
  for p in "$@"; do
    [ -n "$p" ] || continue
    if [ -z "$out" ]; then out="$p"; else out="$out · $p"; fi
  done
  printf '%s' "$out"
}

profile_field() {
  # Reads a string field from our own runtime/profile.json (cheap sed path, JXA/Python fallback)
  local f="$RUNTIME_DIR/profile.json" v=""
  if [ ! -f "$f" ] || [ -L "$f" ]; then
    printf ''
    return 0
  fi
  v="$(sed -n "s/^[[:space:]]*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$f" 2>/dev/null | head -n 1)"
  [ -n "$v" ] || v="$(run_js_or_py_json_get "$f" "$1")"
  printf '%s' "$v"
}

runtime_bin_in_path() {
  case ":${PATH:-}:" in
    *":$RUNTIME_BIN:"*) return 0 ;;
  esac
  return 1
}

CFG_H_DESC=""
CFG_H_FILE=""
cfg_issue_human() {
  # cfg_issue_human <code> <message>: sets CFG_H_DESC (translated) and CFG_H_FILE (source path)
  local code="$1" msg="$2" desc paren="" name="" rest var src
  case "$code" in
    claude.base_url_suspicious) msg="${msg% — risk of session/code interception}" ;;
  esac
  desc="$msg"
  CFG_H_FILE=""
  case "$code" in
    config.symlink|config.too_large)
      CFG_H_FILE="${msg#*: }"; desc="${msg%%: *}" ;;
    config.permissions)
      rest="${msg#* on }"; CFG_H_FILE="${rest% (will chmod go-w)}"; desc="Group/world writable permissions (will chmod go-w)" ;;
    configuration.endpoint_credentials)
      rest="${msg#Embedded credentials in }"; var="${rest%% \(*}"; src="${rest#* \(}"; src="${src%\)}"
      CFG_H_FILE="$src"; desc="Embedded credentials in $var" ;;
    settings.process_tls_disabled) ;;
    *)
      case "$msg" in
        *" in "*) CFG_H_FILE="${msg##* in }"; desc="${msg% in *}" ;;
      esac
      ;;
  esac
  case "$desc" in
    *"("*")"*) paren="${desc#*\(}"; paren="${paren%\)*}" ;;
  esac
  case "$desc" in
    *\"*\"*) name="${desc#*\"}"; name="${name%%\"*}" ;;
  esac
  CFG_H_DESC="$desc"
  if [ "$code" = "claude.base_url_suspicious" ]; then
    CFG_H_DESC="$desc — risk of session/code interception"
  fi
  [ "$UI_LANG" = "ru" ] || return 0
  case "$code" in
    settings.tls_disabled)          CFG_H_DESC="Проверка TLS отключена (NODE_TLS_REJECT_UNAUTHORIZED=0)" ;;
    settings.process_tls_disabled)  CFG_H_DESC="NODE_TLS_REJECT_UNAUTHORIZED=0 в окружении текущего процесса" ;;
    settings.cli_telemetry_enabled) CFG_H_DESC="Фоновая телеметрия Claude Code ещё не отключена" ;;
    mcp.auto_approve_all)          CFG_H_DESC="Все MCP-серверы проекта одобряются автоматически (enableAllProjectMcpServers=true)" ;;
    settings.hooks_disabled)       CFG_H_DESC="Все хуки отключены (disableAllHooks=true)" ;;
    settings.overbroad_allow)      CFG_H_DESC="Слишком широкое разрешение ($paren)" ;;
    settings.permissions_bypassed) CFG_H_DESC="Включён режим bypassPermissions" ;;
    mcp.dynamic_command)           CFG_H_DESC="MCP-сервер «$name» запускает динамическую команду shell/eval" ;;
    mcp.broad_filesystem_scope)    CFG_H_DESC="MCP-сервер файловой системы «$name» открывает слишком широкий доступ ($paren)" ;;
    mcp.insecure_http)             CFG_H_DESC="MCP-сервер «$name» использует незашифрованный HTTP ($paren)" ;;
    config.invalid_json)           CFG_H_DESC="Некорректный JSON" ;;
    config.symlink)                CFG_H_DESC="Файл настроек — символическая ссылка, пропущен" ;;
    config.too_large)              CFG_H_DESC="Файл настроек больше 4 МБ, пропущен" ;;
    config.permissions)            CFG_H_DESC="Файл доступен для записи группе или всем (будет выполнено chmod go-w)" ;;
    configuration.endpoint_invalid)
      var="${desc#Malformed }"; var="${var% URL}"
      CFG_H_DESC="Некорректный адрес в $var" ;;
    configuration.endpoint_credentials)
      CFG_H_DESC="В адрес $var встроены учётные данные" ;;
    configuration.endpoint_insecure) CFG_H_DESC="Незашифрованный HTTP-адрес API ($paren)" ;;
    claude.base_url_suspicious)    CFG_H_DESC="Подозрительный публичный ретранслятор ($paren) — риск перехвата сессии и кода" ;;
    claude.custom_relay)           CFG_H_DESC="Собственный HTTPS-ретранслятор API ($paren)" ;;
    shell.anthropic_env)           CFG_H_DESC="Переопределён ANTHROPIC_BASE_URL" ;;
  esac
  return 0
}

# ---- Reports ----------------------------------------------------------------

render_network_report() {
  local lbl route_up where
  route_up="$(upper "$NET_ROUTE")"
  where="$NET_COUNTRY"
  [ -n "$NET_COLO" ] && where="$where ($NET_COLO)"

  ui_section "$(tr_text "Сеть и доступность Anthropic" "Network & Anthropic Route")"
  lbl="$(tr_text "Маршрут к Anthropic" "Anthropic route")"
  if [ "$NET_VERIFIED" -eq 1 ]; then
    ui_badge ok "$lbl" "$(tr_text "Доступен" "Allowed") ($NET_ANTHROPIC_DETAIL) · $(join_dot "$route_up" "$where" "IP: $NET_MASKED_IP")"
  else
    local sys_d="$NET_SYSTEM_DETAIL" st_txt
    [ "$sys_d" = "not_configured" ] && sys_d="$(tr_text "не настроен" "not configured")"
    case "$NET_ANTHROPIC_DETAIL" in
      *403*)    st_txt="$(tr_text "Заблокирован" "Blocked")" ;;
      *" 000"*) st_txt="$(tr_text "Недоступен" "Unreachable")" ;;
      *)        st_txt="$(tr_text "Заблокирован или недоступен" "Blocked or unreachable")" ;;
    esac
    ui_badge err "$lbl" "$st_txt ($NET_ANTHROPIC_DETAIL · $(tr_text "напрямую" "direct"): $NET_DIRECT_DETAIL · $(tr_text "системный прокси" "system proxy"): $sys_d)"
    ui_advice_tr "Маршрут к Anthropic заблокирован или недоступен" "The Anthropic route is blocked or unreachable" \
      "Смените сервер VPN и повторите проверку [1]" "Switch VPN server and re-run check [1]"
  fi

  if [ "$NET_PROXY_SPLIT" -eq 1 ]; then
    ui_badge warn "$(tr_text "Режим VPN" "VPN mode")" \
      "$(tr_text "Только системный прокси, без TUN — Claude нужен маршрут SYSTEM" "System proxy only, no TUN — Claude needs the SYSTEM route")"
    ui_advice_tr "VPN работает только как системный прокси" "The VPN works only as a system proxy" \
      "Включите защиту среды [2] — она направит Claude через системный прокси" "Enable Runtime Guard [2] to route Claude via the system proxy"
  elif [ "$SYS_PROXY_PAC_ONLY" -eq 1 ]; then
    ui_badge warn "$(tr_text "PAC-прокси macOS" "macOS PAC proxy")" \
      "$(tr_text "Включена только автонастройка PAC — CLI без поддержки PAC идут напрямую" "PAC-only proxy — CLI tools without PAC support bypass it")"
    ui_advice_tr "Включена только автонастройка прокси (PAC)" "Only a PAC auto-config proxy is set" \
      "Включите в VPN режим TUN или ручной HTTP-прокси" "Enable TUN mode or a manual HTTP proxy in your VPN"
  elif [ "$SYS_PROXY_CFG" -eq 1 ]; then
    ui_badge info "$(tr_text "Системный прокси" "System proxy")" "$SYS_PROXY_DISPLAY"
  fi

  if [ "$NET_DISAGREE" -eq 1 ]; then
    ui_badge warn "$(tr_text "Сверка региона" "Region check")" \
      "Cloudflare: $NET_COUNTRY ≠ GeoIP: $NET_GEO_COUNTRY — $(tr_text "раздельная маршрутизация, используется TZ=UTC" "split routing, falling back to TZ=UTC")"
    ui_advice_tr "Регион Cloudflare и GeoIP не совпадают" "Cloudflare and GeoIP regions differ" \
      "Проверьте правила раздельной маршрутизации в клиенте VPN" "Check split-routing rules in your VPN client"
  else
    ui_badge ok "$(tr_text "Профиль региона" "Regional profile")" "TZ=$NET_TZ · $(tr_text "локаль" "locale") $NET_LOCALE"
  fi

  local asn_label="${NET_ASN}${NET_ORG:+ $NET_ORG}" rep_lbl
  rep_lbl="$(tr_text "Репутация IP / ASN" "IP / ASN reputation")"
  if [ "$NET_IS_TOR" -eq 1 ] || [ "$NET_IS_ABUSER" -eq 1 ]; then
    ui_badge err "$rep_lbl" "$(tr_text "Высокий риск блокировки (Tor / abuse)" "High ban risk (Tor / abuse)")${asn_label:+ · $asn_label}"
    ui_advice_tr "IP-адрес отмечен как Tor / abuse" "The IP address is flagged as Tor / abuse" \
      "Смените сервер VPN" "Switch VPN server"
  elif [ "$NET_TYPE" = "datacenter" ]; then
    ui_badge warn "$rep_lbl" "$(tr_text "IP-адрес дата-центра — резидентный IP надёжнее" "Datacenter IP — a residential IP is safer")${asn_label:+ · $asn_label}"
    ui_advice_tr "IP-адрес принадлежит дата-центру" "The IP address belongs to a datacenter" \
      "По возможности используйте резидентный IP" "Prefer a residential IP if possible"
  elif [ "$NET_TYPE" = "isp" ]; then
    ui_badge ok "$rep_lbl" "$(tr_text "Резидентный провайдер" "Residential ISP")${asn_label:+ · $asn_label}"
  elif [ "$NET_TYPE" = "mobile" ]; then
    ui_badge ok "$rep_lbl" "$(tr_text "Мобильный оператор" "Mobile carrier")${asn_label:+ · $asn_label}"
  else
    ui_badge muted "$rep_lbl" "$(tr_text "Не удалось определить ASN" "ASN lookup unavailable")"
  fi

  local stab_lbl
  stab_lbl="$(tr_text "Стабильность IP" "IP stability")"
  case "$NET_STABILITY" in
    same_egress_as_previous_observation)
      ui_badge ok "$stab_lbl" "$(tr_text "IP-адрес не менялся с прошлой проверки" "Same IP as the previous check")"
      ;;
    egress_changed_since_previous_observation)
      ui_badge warn "$stab_lbl" \
        "$(tr_text "Выходной IP сменился с прошлой проверки" "Egress IP changed since the previous check")${NET_PREV_COUNTRY:+ ($NET_PREV_COUNTRY → $NET_COUNTRY)}"
      ui_advice_tr "Выходной IP сменился с прошлой проверки" "The egress IP changed since the previous check" \
        "Убедитесь, что VPN не переключает серверы автоматически" "Make sure the VPN does not auto-switch servers"
      ;;
    *)
      ui_badge info "$stab_lbl" "$(tr_text "Первая проверка (реальный IP-адрес не сохраняется на диск)" "First check (the real IP address is never stored on disk)")"
      ;;
  esac

  ui_section "$(tr_text "Проверка утечек (IPv6 · UDP WebRTC · DNS)" "Leak check (IPv6 · UDP WebRTC · DNS)")"
  case "$NET_IPV6_STATUS" in
    not_available)
      ui_badge ok "IPv6" "$(tr_text "Отключён — утечки нет" "Off — no leak")"
      ;;
    same_as_https)
      ui_badge ok "IPv6" "$(tr_text "Через VPN" "Via VPN")${NET_IPV6_COUNTRY:+ ($NET_IPV6_COUNTRY)}"
      ;;
    same_country_dualstack)
      ui_badge ok "IPv6" "$(tr_text "Тот же регион" "Same region")${NET_IPV6_COUNTRY:+ ($NET_IPV6_COUNTRY)}"
      ;;
    *)
      ui_badge err "IPv6" "$(tr_text "УТЕЧКА IPv6" "IPv6 LEAK") ($NET_IPV6_COUNTRY ≠ $NET_COUNTRY)"
      ui_advice_tr "Утечка IPv6" "IPv6 leak" \
        "Отключите IPv6 в системе или включите режим TUN в VPN" "Disable IPv6 or enable TUN mode in your VPN"
      ;;
  esac

  case "$NET_STUN_STATUS" in
    not_available)
      ui_badge ok "UDP / WebRTC (STUN)" "$(tr_text "Прямой UDP закрыт — утечки нет" "Direct UDP blocked — no leak")"
      ;;
    same_as_https)
      ui_badge ok "UDP / WebRTC (STUN)" "$(tr_text "Через VPN" "Via VPN") ($NET_STUN_MASKED)"
      ;;
    *)
      ui_badge warn "UDP / WebRTC (STUN)" "$(tr_text "Трафик UDP идёт в обход прокси" "UDP traffic bypasses the proxy") ($NET_STUN_MASKED)"
      ui_advice_tr "Трафик UDP проходит в обход прокси" "UDP traffic bypasses the proxy" \
        "Запускайте Claude Desktop через пункт [3]" "Launch Claude Desktop via option [3]"
      ;;
  esac

  local dns_srv
  dns_srv="$(tr_text "серверов" "servers"): $NET_DNS_SERVERS_COUNT"
  case "$NET_DNS_STATUS" in
    same_country)
      ui_badge ok "DNS" "$(tr_text "Совпадает со страной выхода" "Matches the egress country") ($(join_dot "$NET_DNS_COUNTRY" "$NET_DNS_MASKED" "$dns_srv"))"
      ;;
    country_mismatch)
      ui_badge err "DNS" "$(tr_text "УТЕЧКА DNS: резолвер в стране" "DNS LEAK: resolver in") $NET_DNS_COUNTRY ($NET_DNS_MASKED)"
      ui_advice_tr "Утечка DNS" "DNS leak" \
        "Включите TUN / Fake-IP или DNS-over-HTTPS в VPN" "Enable TUN / Fake-IP or DNS-over-HTTPS in your VPN"
      ;;
    different_country_non_blocked)
      ui_badge info "DNS" "$(tr_text "Глобальный резолвер" "Global resolver") ($(join_dot "$NET_DNS_COUNTRY" "$NET_DNS_MASKED" "$dns_srv"))"
      ;;
    observed)
      ui_badge info "DNS" "$(tr_text "Резолвер проверен" "Resolver verified") ($(join_dot "$NET_DNS_MASKED" "$dns_srv"))"
      ;;
    *)
      ui_badge muted "DNS" "$(tr_text "Проверка резолвера недоступна" "Resolver check unavailable")"
      ;;
  esac
}

render_local_audit() {
  ui_section "$(tr_text "Локальная среда macOS, NTP, MCP и настройки" "Local macOS Environment, NTP, MCP & Settings")"

  local real_cli claude_ver running_cnt has_profile=0
  real_cli="$(discover_macos_target "claude" || true)"
  claude_ver="$(detect_local_claude_version)"
  running_cnt="$(count_running_claude_procs)"
  [ -f "$RUNTIME_DIR/profile.json" ] && has_profile=1

  if [ "$has_profile" -eq 1 ]; then
    local ptz ppol pcc det has_pf=0 rt_lbl="Runtime Profile (CLI)"
    [ -z "$real_cli" ] && [ ! -x "$RUNTIME_BIN/claude" ] && rt_lbl="Runtime Profile"
    ptz="$(profile_field timezone)"
    ppol="$(profile_field network_policy)"
    pcc="$(profile_field observed_country)"
    [ -x "$RUNTIME_DIR/preflight.sh" ] && grep -Fq '"preflight_guard": true' "$RUNTIME_DIR/profile.json" 2>/dev/null && has_pf=1
    if [ "$has_pf" -eq 1 ]; then
      if [ "$rt_lbl" = "Runtime Profile" ]; then
        det="$(join_dot "$(tr_text "Включён для Desktop и браузера" "On for Desktop & browser")" "Kill-Switch${pcc:+ ($pcc)}" "TZ=${ptz:-UTC}" "$(tr_text "маршрут" "route") $(upper "${ppol:-direct}")")"
      else
        det="$(join_dot "$(tr_text "Включён" "On")" "Kill-Switch${pcc:+ ($pcc)}" "TZ=${ptz:-UTC}" "$(tr_text "маршрут" "route") $(upper "${ppol:-direct}")" "${claude_ver:+Claude v$claude_ver}" "$(tr_text "процессов" "processes"): $running_cnt")"
      fi
    else
      det="$(join_dot "$(tr_text "Включён без Kill-Switch" "Active without Kill-Switch")" "TZ=${ptz:-UTC}" "$(tr_text "маршрут" "route") $(upper "${ppol:-direct}")")"
    fi
    if [ -n "$real_cli" ] && [ ! -x "$RUNTIME_BIN/claude" ]; then
      ui_badge warn "Runtime Profile (CLI)" "$det · $(tr_text "CLI установлен после настройки — повторите [2]" "CLI installed after setup — re-run [2]")"
      ui_advice_tr "Консольный Claude Code не обёрнут защитой" "Claude Code CLI is not wrapped yet" \
        "Повторите пункт [2], чтобы защитить вызовы claude в терминале" "Re-run option [2] to protect claude in Terminal"
    elif [ -x "$RUNTIME_BIN/claude" ] && ! runtime_bin_in_path; then
      ui_badge warn "Runtime Profile (CLI)" "$det · $(tr_text "не активен в PATH этого терминала" "not active in this terminal's PATH")"
      ui_advice_tr "Runtime Profile создан, но не активен в PATH" "Runtime Profile exists but is not active in PATH" \
        "Перезапустите терминал; если не помогло — повторите пункт [2]" "Restart the terminal; if it persists, re-run option [2]"
    elif [ "$has_pf" -ne 1 ]; then
      ui_badge warn "$rt_lbl" "$det"
      ui_advice_tr "Профиль защиты создан без предпускового Kill-Switch" "Runtime Profile was created without the pre-flight Kill-Switch" \
        "Повторите пункт [2], чтобы блокировать запуск Claude без прокси" "Re-run option [2] to block Claude launches when VPN is off"
    else
      ui_badge ok "$rt_lbl" "$det"
    fi
  else
    local cli_disp=""
    [ -n "$real_cli" ] && cli_disp=" · CLI: $(ui_short_path "$real_cli")"
    ui_badge muted "Runtime Profile (CLI)" "$(tr_text "Не включён" "Not enabled")$cli_disp${claude_ver:+ (v$claude_ver)}"
  fi

  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    if [ -x "$RUNTIME_DIR/Launch-ClaudeDesktop.command" ]; then
      ui_badge ok "Claude.app (Desktop)" "$(tr_text "Установлен · защищённый сценарий запуска готов" "Installed · protected launcher ready")"
    else
      ui_badge info "Claude.app (Desktop)" "$(tr_text "Установлен · защищённого сценария запуска нет — выберите [2]" "Installed · no protected launcher yet — choose [2]")"
    fi
  fi

  detect_macos_time_and_ntp
  local ntp_lbl
  ntp_lbl="$(tr_text "Синхронизация времени" "Time sync (NTP)")"
  case "$MACOS_NTP_STATE" in
    on)
      ui_badge ok "$ntp_lbl" "$(tr_text "Включена" "On") (Network Time: On)"
      ;;
    timed_active)
      ui_badge ok "$ntp_lbl" "$(tr_text "Служба com.apple.timed активна" "com.apple.timed service is active")"
      ;;
    off)
      ui_badge warn "$ntp_lbl" "$(tr_text "Выключена (Network Time: Off) — может нарушать TLS и вход в аккаунт" "Off (Network Time: Off) — may break TLS and sign-in")"
      ui_advice_tr "Синхронизация времени выключена" "Time sync is off" \
        "Включите синхронизацию времени в настройках системы или через пункт [2]" "Enable time sync in system settings or via option [2]"
      ;;
    needs_admin_read)
      ui_badge info "$ntp_lbl" "$(tr_text "Для проверки нужны права администратора" "Admin rights are required to read this setting")"
      ;;
    *)
      ui_badge info "$ntp_lbl" "$(tr_text "Не удалось определить" "Unknown")"
      ;;
  esac

  local tz_lbl tz_val
  tz_lbl="$(tr_text "Часовой пояс macOS" "macOS timezone")"
  tz_val="$MACOS_HOST_TZ"
  [ -n "$tz_val" ] || tz_val="$(tr_text "н/д" "n/a")"
  if [ "$MACOS_TZ_SENSITIVE" -eq 1 ]; then
    if [ "$has_profile" -eq 1 ]; then
      ui_badge info "$tz_lbl" "$tz_val ($(tr_text "скрыт защитой среды" "masked by Runtime Guard"))"
    else
      ui_badge warn "$tz_lbl" "$tz_val — $(tr_text "виден приложениям Node.js/Electron без защиты среды" "visible to Node.js/Electron apps without Runtime Guard")"
      ui_advice_tr "Часовой пояс ОС виден приложению" "The OS timezone is visible to apps" \
        "Включите защиту среды [2]" "Enable Runtime Guard [2]"
    fi
  else
    ui_badge ok "$tz_lbl" "$tz_val"
  fi

  local hp_list=() hp_line hp_lbl
  hp_lbl="$(tr_text "Скрытые прокси" "Hidden proxies")"
  while IFS= read -r hp_line; do
    [ -n "$hp_line" ] && hp_list+=("$hp_line")
  done <<EOF
$(audit_hidden_proxies)
EOF
  if [ "${#hp_list[@]}" -eq 0 ]; then
    ui_badge ok "$hp_lbl" "$(tr_text "Не найдены (.gitconfig / .npmrc / rc-файлы)" "None (.gitconfig / .npmrc / shell rc)")"
  else
    ui_badge warn "$hp_lbl" "$(tr_text "Найдено" "Found"): ${#hp_list[@]}"
    local h
    for h in "${hp_list[@]}"; do
      ui_subitem "$(ui_short_path "$h")"
    done
    ui_advice_tr "Найдены прокси в .gitconfig / .npmrc" "Proxies found in .gitconfig / .npmrc" \
      "Включите защиту среды [2] — она изолирует их для Claude" "Enable Runtime Guard [2] to isolate them"
  fi

  audit_local_proxy_ports
  local pp_lbl
  pp_lbl="$(tr_text "Порты прокси (TCP)" "Local proxy ports")"
  if [ "$PROXY_PORTS_EXPOSED" -eq 0 ]; then
    ui_badge ok "$pp_lbl" "$(tr_text "Стандартные порты (7890, 10808, 2080) не открыты" "Default proxy ports (7890, 10808, 2080) not listening")"
  else
    ui_badge warn "$pp_lbl" "$(tr_text "Открыт стандартный порт: $PROXY_PORTS_SUMMARY — виден при проверке TCP-портов ОС" "Default port listening: $PROXY_PORTS_SUMMARY — visible to OS TCP port scans")"
    if [ "$PROXY_PORTS_CLASH_7890" -eq 1 ]; then
      ui_advice_tr \
        "Открыт стандартный локальный порт $PROXY_PORTS_SUMMARY — порт 7890 помечается проверками как маркер Clash" \
        "Default local port $PROXY_PORTS_SUMMARY is listening — port 7890 is fingerprinted as Clash" \
        "Смените порт в клиенте прокси (во FlClash: Настройки → Сеть → Порт / Mixed Port, например на 27894) и при необходимости повторите [2]" \
        "Change the local port in your proxy client (in FlClash: Settings → Network → Mixed Port, e.g. to 27894) and re-run [2] if needed"
    else
      ui_advice_tr \
        "Открыт стандартный локальный порт прокси: $PROXY_PORTS_SUMMARY" \
        "Default local proxy port is listening: $PROXY_PORTS_SUMMARY" \
        "Смените порт в клиенте прокси на нестандартный (например 27894) и при необходимости повторите [2]" \
        "Change the local port in your proxy client to a non-default port (e.g. 27894) and re-run [2] if needed"
    fi
  fi

  run_macos_config_audit
  local cfg_lbl
  cfg_lbl="$(tr_text "Аудит настроек" "Config audit")"
  if [ "${#CFG_ISSUES[@]}" -eq 0 ]; then
    ui_badge ok "$cfg_lbl" "$(tr_text "Проверено файлов: $CFG_SCANNED_COUNT · замечаний нет" "Files checked: $CFG_SCANNED_COUNT · no issues")"
  else
    local iss sev code msg det
    for iss in "${CFG_ISSUES[@]}"; do
      sev="${iss%%|*}"
      msg="${iss#*|}"
      code="${msg%%|*}"
      msg="${msg#*|}"
      cfg_issue_human "$code" "$msg"
      det="$CFG_H_DESC"
      [ -n "$CFG_H_FILE" ] && det="$det · $(tr_text "Файл" "File"): $(ui_short_path "$CFG_H_FILE")"
      ui_badge "$sev" "$cfg_lbl" "$det"
      if [ "$sev" = "warn" ] || [ "$sev" = "err" ]; then
        ui_advice "$CFG_H_DESC" "$(tr_text "Включите защиту среды [2] — она исправит настройки" "Enable Runtime Guard [2] to fix the settings")"
      fi
    done
  fi

  local tp_hits=() tp
  while IFS= read -r tp; do
    [ -n "$tp" ] && tp_hits+=("$tp")
  done <<EOF
$(scan_third_party_oauth_macos)
EOF
  if [ "${#tp_hits[@]}" -gt 0 ]; then
    ui_badge warn "$(tr_text "Сторонние клиенты" "3rd-party clients")" \
      "$(tr_text "Найдены следы ключей Anthropic (OAuth/API):" "Anthropic OAuth/API traces found:") ${#tp_hits[@]}"
    for tp in "${tp_hits[@]}"; do
      ui_subitem "$(ui_short_path "$tp")"
    done
    ui_advice_tr "Найдены ключи Anthropic в сторонних клиентах" "Anthropic keys found in 3rd-party clients" \
      "Проверьте эти клиенты и при необходимости удалите ключи вручную" "Review those clients and remove the keys manually if needed"
  fi
}

run_network_check_with_progress() {
  # Same probes as run_full_network_check; only adds the [n/4] progress lines and elapsed time
  local persist="${1:-0}" t0="$SECONDS"
  printf '\n'
  UI_PROGRESS=1
  run_full_network_check "$persist"
  UI_PROGRESS=0
  ui_progress_done "$((SECONDS - t0))"
}

do_check() {
  if [ "$AS_JSON" -eq 1 ]; then
    [ "$WITH_NETWORK" -eq 1 ] && run_full_network_check 0
    detect_macos_time_and_ntp
    audit_local_proxy_ports
    run_macos_config_audit
    printf '{"version":"2.0.0","ip_address_suppressed":true,"route":"%s","verified":%s,"country":"%s","colo":"%s","masked_ip":"%s","timezone":"%s","locale":"%s","ipv6":"%s","stun":"%s","dns":"%s","network_type":"%s","asn":"%s","stability":"%s","host_tz":"%s","ntp":"%s","proxy_ports_exposed":%s,"exposed_proxy_ports":"%s","config_issues":%d}\n' \
      "$NET_ROUTE" "$([ "$NET_VERIFIED" -eq 1 ] && echo true || echo false)" "$NET_COUNTRY" "$NET_COLO" "$NET_MASKED_IP" "$NET_TZ" "$NET_LOCALE" \
      "$NET_IPV6_STATUS" "$NET_STUN_STATUS" "$NET_DNS_STATUS" "$NET_TYPE" "$NET_ASN" "$NET_STABILITY" "$MACOS_HOST_TZ" "$MACOS_NTP_STATE" \
      "$([ "$PROXY_PORTS_EXPOSED" -eq 1 ] && echo true || echo false)" "$PROXY_PORTS_NUMS" "${#CFG_ISSUES[@]}"
    return 0
  fi

  ui_header check
  ui_count_begin
  if [ "$WITH_NETWORK" -eq 1 ]; then
    run_network_check_with_progress 0
    render_network_report
  else
    printf '\n'
    ui_note info "$(tr_text "Сетевые проверки пропущены (добавьте --network для полной диагностики)." "Live network probes skipped (pass --network for the full check).")"
  fi
  render_local_audit
  ui_verdict
}

do_repair() {
  local interactive="${1:-0}"
  ui_header repair
  run_network_check_with_progress "$APPLY"
  render_network_report
  render_local_audit

  local do_apply="$APPLY"
  local do_ntp="$REPAIR_TIME"
  local do_desk_sc="$DESKTOP_SHORTCUT"
  local do_br_sc="$BROWSER_SHORTCUT"
  local br_spec=""
  br_spec="$(discover_macos_browser || true)"

  if [ "$interactive" -eq 1 ] && [ "$APPLY" -ne 1 ]; then
    printf '\n'
    local def_ans="y" prompt_txt
    if [ "$NET_VERIFIED" -eq 1 ]; then
      prompt_txt="$(tr_text "Включить защиту среды, Kill-Switch и исправить настройки? Будет создана резервная копия." "Enable Runtime Guard, Kill-Switch and fix settings? A backup is created first.")"
    else
      def_ans="n"
      prompt_txt="$(tr_text "Маршрут к Anthropic сейчас НЕ работает. Всё равно сохранить черновой профиль защиты?" "The Anthropic route is NOT working right now. Save a draft protection profile anyway?")"
    fi
    if ui_confirm "$prompt_txt" "$def_ans"; then
      do_apply=1
    else
      ui_note info "$(tr_text "Отменено, изменений нет." "Canceled, nothing changed.")"
      return 0
    fi
    if { [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; } && [ -d "$HOME_DIR/Desktop" ] && [ "$do_desk_sc" -ne 1 ]; then
      if ui_confirm "$(tr_text "Создать на Рабочем столе ярлык «Claude (Aegis Protected)»?" "Create a 'Claude (Aegis Protected)' shortcut on your Desktop?")" y; then
        do_desk_sc=1
      fi
    fi
    if [ -n "$br_spec" ] && [ -d "$HOME_DIR/Desktop" ] && [ "$do_br_sc" -ne 1 ]; then
      if ui_confirm "$(tr_text "Создать на Рабочем столе ярлык «Claude Web (Aegis Browser)»?" "Create a 'Claude Web (Aegis Browser)' shortcut on your Desktop?")" y; then
        do_br_sc=1
      fi
    fi
    if [ "$MACOS_NTP_STATE" = "off" ]; then
      if ui_confirm "$(tr_text "Включить синхронизацию времени macOS? Потребуется пароль администратора." "Enable macOS network time sync? Requires the admin password.")" n; then
        do_ntp=1
      fi
    fi
  fi

  if [ "$do_apply" -ne 1 ]; then
    printf '\n'
    ui_note info "$(tr_text "Режим просмотра: ничего не изменено. Добавьте --apply, чтобы применить." "Preview mode: nothing changed. Pass --apply to commit.")"
    return 0
  fi

  # Persist HMAC observation if we were in interactive mode (where APPLY started as 0)
  [ "$APPLY" -eq 1 ] || run_full_network_check 1
  backup_begin "runtime-guard"
  install_macos_runtime_profile "$do_desk_sc" "$do_br_sc"
  local fixed_cnt
  fixed_cnt="$(repair_macos_configs)"
  backup_seal

  ui_section "$(tr_text "Защита включена" "Protection Applied")"
  if [ "$do_ntp" -eq 1 ] && [ "$FORCE" -ne 1 ]; then
    if enable_macos_ntp_privileged; then
      ui_badge ok "$(tr_text "Синхронизация времени" "Time sync (NTP)")" "$(tr_text "Включена" "Enabled")"
    fi
  fi
  ui_badge ok "$(tr_text "Резервная копия" "Backup ID")" "$BACKUP_CUR_ID"
  ui_badge ok "Runtime Profile" "Kill-Switch · TZ=$NET_TZ · $(tr_text "локаль" "locale") $NET_LOCALE · $(tr_text "маршрут" "route") $(upper "$NET_ROUTE")"
  if [ "$do_desk_sc" -eq 1 ] && [ -f "$HOME_DIR/Desktop/Claude (Aegis Protected).command" ]; then
    ui_badge ok "$(tr_text "Ярлык Desktop" "Desktop shortcut")" "$HOME_DIR/Desktop/Claude (Aegis Protected).command"
  fi
  if [ "$do_br_sc" -eq 1 ]; then
    local br_lt br_pl
    br_lt="$(resolve_browser_lang_profile "$NET_COUNTRY" "$NET_TZ")"
    br_pl="${br_lt%%|*}"
    ui_badge ok "$(tr_text "Ярлык браузера" "Browser shortcut")" "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command (TZ=$NET_TZ, $br_pl)"
  fi
  [ "$fixed_cnt" -gt 0 ] && ui_badge ok "$(tr_text "Исправлены настройки" "Configs healed")" "$(tr_text "Обновлено файлов: $fixed_cnt" "$fixed_cnt file(s) updated")"
  return 0
}

launch_protected_desktop_macos() {
  local claude_app="/Applications/Claude.app"
  [ -d "$claude_app" ] || claude_app="$HOME_DIR/Applications/Claude.app"
  if [ ! -d "$claude_app" ]; then
    ui_badge err "Claude Desktop" "$(tr_text "Claude.app не найден в /Applications (перетащите Claude.app в папку Программы)" "Claude.app not found in /Applications (drag Claude.app into Applications)")"
    return 1
  fi

  ensure_macos_preflight_script
  printf '  %s…%s %s\n' "$C_MUTED" "$C_RESET" "$(tr_text "Проверка прокси, региона выхода и отсутствия утечек IPv6…" "Checking proxy, exit country, and IPv6 leak safety…")"
  if ! "$RUNTIME_DIR/preflight.sh" cli "Claude Desktop"; then
    ui_badge err "Kill-Switch" "$(tr_text "Запуск Claude Desktop остановлен для защиты от утечки IP" "Claude Desktop launch stopped to prevent an IP leak")"
    return 78
  fi
  seed_macos_desktop_webrtc_preferences

  detect_system_proxy
  local ptz ploc ppol
  ptz="$(profile_field timezone)"
  ploc="$(profile_field locale)"
  ppol="$(profile_field network_policy)"
  [ -z "$ptz" ] && ptz="UTC"
  [ -z "$ploc" ] && ploc="en_US.UTF-8"
  if [ "$ppol" != "system" ] && [ "$ppol" != "direct" ]; then
    if [ "$SYS_PROXY_CFG" -eq 1 ]; then ppol="system"; else ppol="direct"; fi
  fi

  local desk_launcher="$RUNTIME_DIR/Launch-ClaudeDesktop.command"
  if [ ! -f "$desk_launcher" ] || ! grep -Fq "aegis-desktop-launcher-v2" "$desk_launcher" 2>/dev/null; then
    write_macos_desktop_launcher "$desk_launcher" "$ptz" "$ploc" "$ppol" "$SYS_PROXY_CFG" "$SYS_PROXY_HTTPS"
    if [ -f "$HOME_DIR/Desktop/Claude (Aegis Protected).command" ]; then
      cp -f "$desk_launcher" "$HOME_DIR/Desktop/Claude (Aegis Protected).command" 2>/dev/null && chmod 0755 "$HOME_DIR/Desktop/Claude (Aegis Protected).command" || true
      clear_macos_quarantine "$HOME_DIR/Desktop/Claude (Aegis Protected).command"
    fi
  fi

  if [ "$ppol" = "system" ] && [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$SYS_PROXY_HTTPS" ]; then
    TZ="$ptz" LANG="$ploc" LC_ALL="$ploc" open -n -a "$claude_app" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp --proxy-server="$SYS_PROXY_HTTPS"
  else
    TZ="$ptz" LANG="$ploc" LC_ALL="$ploc" open -n -a "$claude_app" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp
  fi
  ui_badge ok "Claude Desktop" "$(tr_text "Маршрут проверен · запущен с TZ=$ptz и блокировкой утечки WebRTC UDP" "Route verified · launched with TZ=$ptz and WebRTC UDP leak block")"
  if [ ! -f "$RUNTIME_DIR/profile.json" ]; then
    ui_note info "$(tr_text "Чтобы закрепить часовой пояс страны прокси и Kill-Switch в PATH, выполните пункт [2]." "Run option [2] to persist your proxy timezone and CLI Kill-Switch.")"
  fi
  return 0
}

launch_protected_browser_macos() {
  local lbl br_spec=""
  lbl="$(tr_text "Изолированный браузер" "Isolated browser")"
  br_spec="$(discover_macos_browser || true)"
  if [ -z "$br_spec" ]; then
    ui_badge err "$lbl" "$(tr_text "Не найден Chrome, Brave, Edge, Vivaldi, Chromium или Arc в /Applications" "No Chromium browser (Chrome, Brave, Edge, Vivaldi, Chromium, Arc) found in /Applications")"
    return 1
  fi

  ensure_macos_preflight_script
  ensure_macos_browser_guard_script
  printf '  %s…%s %s\n' "$C_MUTED" "$C_RESET" "$(tr_text "Проверка прокси, региона выхода и отсутствия утечек IPv6…" "Checking proxy, exit country, and IPv6 leak safety…")"
  if ! "$RUNTIME_DIR/preflight.sh" cli "Claude Web"; then
    ui_badge err "Kill-Switch" "$(tr_text "Запуск браузера остановлен для защиты от утечки IP" "Browser launch stopped to prevent an IP leak")"
    return 78
  fi

  local br_name="${br_spec%%|*}"
  local br_bin="${br_spec#*|}"
  local ptz pcc tz_lbl lang_lbl
  ptz="$(profile_field timezone)"
  pcc="$(profile_field observed_country)"

  # Auto-upgrade Launch-ClaudeBrowser.command (and Desktop shortcut if present) to v4 BrowserGuard
  local br_launcher="$RUNTIME_DIR/Launch-ClaudeBrowser.command"
  if [ ! -f "$br_launcher" ] || ! grep -Fq "aegis-browser-launcher-v4" "$br_launcher" 2>/dev/null; then
    write_macos_browser_launcher "$br_launcher" "$br_bin"
    if [ -f "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command" ]; then
      cp -f "$br_launcher" "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command" 2>/dev/null && chmod 0755 "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command" || true
      clear_macos_quarantine "$HOME_DIR/Desktop/Claude Web (Aegis Browser).command"
    fi
  fi

  if [ -f "$RUNTIME_DIR/profile.json" ] && [ -n "$ptz" ]; then
    local l_tup
    l_tup="$(resolve_browser_lang_profile "$pcc" "$ptz")"
    tz_lbl="$ptz"
    lang_lbl="${l_tup%%|*}"
  else
    tz_lbl="auto (GeoIP)"
    lang_lbl="auto (GeoIP)"
  fi

  mkdir -p "$AEGIS_HOME/browser-profile"
  "$RUNTIME_DIR/browser-guard.sh" "$br_bin" "$AEGIS_HOME/browser-profile" "$BROWSER_URL"
  ui_badge ok "$lbl" "$br_name · $(tr_text "маршрут проверен · отдельные cookies · TZ=$tz_lbl · язык $lang_lbl · защита WebRTC UDP" "route verified · separate cookies · TZ=$tz_lbl · lang $lang_lbl · WebRTC UDP guard")"
  ui_note info "$(tr_text "Сначала откроется проверка https://check.aigis.help/ — убедитесь, что замечаний нет, затем перейдите на claude.ai в этом же окне. Cookies этого окна сохраняются между запусками и обновлениями Aegis; очищаются только при сбросе идентификаторов [5]." "The https://check.aigis.help/ checker opens first: make sure it shows no issues, then go to claude.ai in the same window. Cookies in this window persist across launches and Aegis updates; only Reset [5] wipes them.")"
  return 0
}

do_restore_interactive() {
  ui_header restore
  local ids=() id n=0
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    ids+=("$id")
    n=$((n + 1))
    [ "$n" -ge 9 ] && break
  done <<EOF
$(backup_list_ids)
EOF

  if [ "$n" -eq 0 ]; then
    printf '\n'
    ui_badge info "$(tr_text "Восстановление" "Restore")" "$(tr_text "Резервных копий пока нет — они создаются пунктом [2]" "No backups yet — option [2] creates them")"
    return 0
  fi

  ui_section "$(tr_text "Резервные копии" "Backups")"
  local i=0
  while [ "$i" -lt "$n" ]; do
    printf '  %s[%d]%s %s\n' "$C_ACCENT_B" "$((i + 1))" "$C_RESET" "$(backup_describe "${ids[$i]}")"
    i=$((i + 1))
  done

  printf '\n  %s?%s %s ' "$C_ACCENT_B" "$C_RESET" \
    "$(tr_text "Выберите копию [1–$n] · Enter — последняя · Esc — отмена:" "Choose a backup [1–$n] · Enter = latest · Esc = cancel:")"
  local pick=""
  while [ -z "$pick" ]; do
    if ! ui_read_key; then pick="cancel"; break; fi
    case "$UI_KEY" in
      ENTER) pick=1 ;;
      ESC|q|Q|й|Й) pick="cancel" ;;
      [1-9]) if [ "$UI_KEY" -le "$n" ]; then pick="$UI_KEY"; fi ;;
      *) ;;
    esac
  done
  if [ "$pick" = "cancel" ]; then
    printf '%s%s%s\n' "$C_MUTED" "$(tr_text "Отмена" "Canceled")" "$C_RESET"
    return 0
  fi
  printf '%s\n\n' "$pick"

  local sel_id="${ids[$((pick - 1))]}"
  if backup_restore "$sel_id" 0 "$FORCE" 1; then
    printf '\n'
    if ui_confirm "$(tr_text "Восстановить файлы из этой резервной копии?" "Restore files from this backup?")" n; then
      printf '\n'
      backup_restore "$sel_id" 1 "$FORCE" 1 || true
    fi
  fi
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
    ui_header restore
    printf '\n'
    backup_restore "$RESTORE_ID" "$APPLY" "$FORCE" 0
    exit $?
    ;;
  reset)
    if [ "$APPLY" -eq 1 ]; then
      exec bash "$AEGIS_RESET_SCRIPT" --apply --lang "$UI_LANG"
    else
      exec bash "$AEGIS_RESET_SCRIPT" --lang "$UI_LANG"
    fi
    ;;
  desktop)
    ui_header desktop
    printf '\n'
    launch_protected_desktop_macos
    exit $?
    ;;
  browser)
    ui_header browser
    printf '\n'
    launch_protected_browser_macos
    exit $?
    ;;
esac

# ---- Interactive TUI: dashboard (cheap local checks only) ---------------------

DASH_DIRTY=1
DASH_GUARD=0
DASH_GUARD_PF=0
DASH_GUARD_CC=""
DASH_GUARD_TZ=""
DASH_GUARD_ROUTE=""
DASH_CFG_PROBLEMS=0

dash_collect() {
  # Local-only probes: scutil proxy, profile.json, NTP/timezone, config audit. No network calls.
  detect_system_proxy
  DASH_GUARD=0
  DASH_GUARD_PF=0
  DASH_GUARD_CC=""
  DASH_GUARD_TZ=""
  DASH_GUARD_ROUTE=""
  if [ -f "$RUNTIME_DIR/profile.json" ]; then
    DASH_GUARD=1
    DASH_GUARD_TZ="$(profile_field timezone)"
    DASH_GUARD_ROUTE="$(profile_field network_policy)"
    DASH_GUARD_CC="$(profile_field observed_country)"
    if [ -x "$RUNTIME_DIR/preflight.sh" ] && grep -Fq '"preflight_guard": true' "$RUNTIME_DIR/profile.json" 2>/dev/null; then
      DASH_GUARD_PF=1
    fi
  fi
  detect_macos_time_and_ntp
  audit_local_proxy_ports
  run_macos_config_audit
  DASH_CFG_PROBLEMS=0
  if [ "${#CFG_ISSUES[@]}" -gt 0 ]; then
    local iss
    for iss in "${CFG_ISSUES[@]}"; do
      case "$iss" in
        warn\|*|err\|*) DASH_CFG_PROBLEMS=$((DASH_CFG_PROBLEMS + 1)) ;;
      esac
    done
  fi
  DASH_DIRTY=0
}

dash_render() {
  local lbl det st parts
  # 1. Anthropic route
  lbl="$(tr_text "Сеть Anthropic" "Anthropic route")"
  if [ "$LAST_NET_CHECKED" -eq 1 ]; then
    if [ "$NET_VERIFIED" -eq 1 ]; then
      parts="$(upper "$NET_ROUTE")"
      [ -n "$NET_COUNTRY" ] && parts="$NET_COUNTRY · $parts"
      case "$NET_TYPE" in
        isp|mobile|datacenter) parts="$parts · $(upper "$NET_TYPE")" ;;
      esac
      ui_badge ok "$lbl" "$(tr_text "Доступен" "Allowed") ($parts)"
    else
      case "$NET_ANTHROPIC_DETAIL" in
        *403*) ui_badge err "$lbl" "$(tr_text "Заблокирован" "Blocked")" ;;
        *)     ui_badge err "$lbl" "$(tr_text "Недоступен" "Unreachable")" ;;
      esac
    fi
  else
    det="$(tr_text "Не проверено — выберите [1]" "Not checked — choose [1]")"
    [ "$SYS_PROXY_CFG" -eq 1 ] && det="$det · $(tr_text "прокси" "proxy") $SYS_PROXY_DISPLAY"
    ui_badge info "$lbl" "$det"
  fi

  # 2. Traffic leaks
  lbl="$(tr_text "Утечки трафика" "Traffic leaks")"
  if [ "$LAST_NET_CHECKED" -eq 1 ]; then
    st="ok"
    case "$NET_STUN_STATUS" in
      not_available|same_as_https) ;;
      *) st="warn" ;;
    esac
    if [ "$NET_IPV6_STATUS" = "different_from_https" ] || [ "$NET_DNS_STATUS" = "country_mismatch" ]; then st="err"; fi
    ui_badge "$st" "$lbl" "IPv6: $(net_ipv6_human "$NET_IPV6_STATUS") · UDP: $(net_udp_human "$NET_STUN_STATUS") · DNS: $(net_dns_human "$NET_DNS_STATUS")"
  else
    ui_badge muted "$lbl" "$(tr_text "Не проверено" "Not checked")"
  fi

  # 3. Runtime Guard
  lbl="$(tr_text "Защита Runtime" "Runtime Guard")"
  if [ "$DASH_GUARD" -eq 1 ] && [ "$DASH_GUARD_PF" -eq 1 ]; then
    ui_badge ok "$lbl" "$(tr_text "Включена" "On") (Kill-Switch${DASH_GUARD_CC:+ · $DASH_GUARD_CC} · TZ=${DASH_GUARD_TZ:-UTC} · $(upper "${DASH_GUARD_ROUTE:-direct}"))"
  elif [ "$DASH_GUARD" -eq 1 ]; then
    ui_badge warn "$lbl" "$(tr_text "Нужно обновление [2] для включения Kill-Switch" "Re-run [2] to enable Kill-Switch")"
  else
    ui_badge muted "$lbl" "$(tr_text "Выключена — выберите [2]" "Off — choose [2]")"
  fi

  # 4. Environment
  local oks="" probs=""
  lbl="$(tr_text "Параметры среды" "Environment")"
  case "$MACOS_NTP_STATE" in
    on|timed_active) oks="$(tr_text "NTP в норме" "NTP OK")" ;;
    off)             probs="$(tr_text "NTP выключен" "NTP off")" ;;
    *)               oks="$(tr_text "NTP: н/д" "NTP: n/a")" ;;
  esac
  if [ "$PROXY_PORTS_EXPOSED" -eq 1 ]; then
    probs="$(join_dot "$probs" "$(tr_text "порт прокси $PROXY_PORTS_NUMS" "proxy port $PROXY_PORTS_NUMS")")"
  fi
  if [ "$DASH_CFG_PROBLEMS" -gt 0 ]; then
    probs="$(join_dot "$probs" "$(tr_text "есть замечания к настройкам" "settings have issues")")"
  else
    oks="$(join_dot "$oks" "$(tr_text "конфигурация проверена" "config verified")")"
  fi
  if [ "$MACOS_TZ_SENSITIVE" -eq 1 ] && [ "$DASH_GUARD" -ne 1 ]; then
    probs="$(join_dot "$probs" "$(tr_text "пояс ОС виден приложению" "OS timezone visible to apps")")"
  elif [ "$DASH_GUARD" -eq 1 ]; then
    oks="$(join_dot "$oks" "$(tr_text "пояс ОС изолирован" "OS timezone isolated")")"
  else
    oks="$(join_dot "$oks" "$(tr_text "пояс ОС в норме" "OS timezone OK")")"
  fi
  if [ -n "$probs" ]; then
    ui_badge warn "$lbl" "$probs"
  else
    ui_badge ok "$lbl" "$oks"
  fi
}

# ---- Interactive TUI: menu (redrawn in place on arrow keys) -------------------

MENU_L=()
MENU_H=()
MENU_FOOT=""
MENU_LINES=0

menu_texts() {
  MENU_L=(
    "$(tr_text "Полная диагностика сети, утечек и среды" "Full network, leak & environment check")"
    "$(tr_text "Включить защиту среды и создать ярлыки (Runtime Guard)" "Enable Runtime Guard & create shortcuts")"
    "$(tr_text "Запустить Claude Desktop в защищённом режиме" "Launch Claude Desktop in protected mode")"
    "$(tr_text "Открыть изолированный браузер для claude.ai" "Open isolated browser for claude.ai")"
    "$(tr_text "Сбросить локальные идентификаторы Claude" "Reset local Claude identifiers")"
    "$(tr_text "Восстановить из резервной копии (Restore)" "Restore from backup")"
    "$(tr_text "Выход" "Exit")"
  )
  MENU_H=(
    "$(tr_text "Проверяет маршрут к Anthropic, IPv6, UDP STUN, DNS, ASN и конфигурацию без изменений в системе" "Checks the Anthropic route, IPv6, UDP STUN, DNS, ASN and configs without changing anything")"
    "$(tr_text "Включает Kill-Switch против запуска без VPN, изолирует TZ/прокси и создаёт ярлыки Desktop и браузера" "Enables Kill-Switch against unproxied launches, isolates TZ/proxy, and creates Desktop & browser shortcuts")"
    "$(tr_text "Проверяет прокси перед стартом + часовой пояс региона VPN и блокировка утечки WebRTC UDP" "Verifies proxy before launch + VPN-matched timezone and WebRTC UDP leak block")"
    "$(tr_text "Проверяет прокси перед стартом + отдельный профиль без cookies личного браузера (очищается в [5])" "Verifies proxy before launch + separate profile without personal browser cookies (wiped in [5])")"
    "$(tr_text "Удаляет machineID, ant-did, соли, профиль браузера Aegis и изолирует прошлые сессии проектов в архив (MEMORY.md сохраняется)" "Removes machineID, ant-did, salts & Aegis browser profile, and archives old project sessions (MEMORY.md stays)")"
    "$(tr_text "Возвращает исходный PATH и файлы настроек с проверкой SHA-256" "Restores the original PATH and config files (SHA-256 verified)")"
    ""
  )
  MENU_FOOT="$(tr_text "[↑/↓] Навигация · [Enter] Выбрать · [1–7] Быстрый выбор · [L] Рус/Eng · [Esc] Выход" "[↑/↓] Navigate · [Enter] Select · [1–7] Quick select · [L] Eng/Рус · [Esc] Quit")"
}

menu_draw() {
  # Prints the menu block and records its height in MENU_LINES for in-place redraws
  local lines=0 i=0 j num row width
  width=$((UI_COLS - 4))
  [ "$width" -gt "$UI_BOX_W" ] && width="$UI_BOX_W"
  [ "$width" -lt 30 ] && width=30
  printf '\n'
  ui_rule
  lines=2
  while [ "$i" -lt 7 ]; do
    num=$((i + 1))
    if [ "$i" -eq "$SEL" ]; then
      row="$(ui_trunc "$G_POINTER [$num] ${MENU_L[$i]}" "$UI_BOX_W")"
      printf '  %s' "$C_HL"
      ui_pad "$row" "$UI_BOX_W"
      printf '%s\n' "$C_RESET"
    else
      row="$(ui_trunc "  [$num] ${MENU_L[$i]}" "$UI_BOX_W")"
      printf '  %s\n' "$row"
    fi
    lines=$((lines + 1))
    i=$((i + 1))
  done
  ui_rule
  lines=$((lines + 1))
  ui_wrap "${MENU_H[$SEL]}" "$width"
  j=0
  while [ "$j" -lt "${#UI_WRAP_LINES[@]}" ]; do
    printf '  %s%s%s\n' "$C_MUTED" "${UI_WRAP_LINES[$j]}" "$C_RESET"
    lines=$((lines + 1))
    j=$((j + 1))
  done
  printf '\n'
  lines=$((lines + 1))
  width=$((UI_COLS - 4))
  [ "$width" -lt 30 ] && width=30
  ui_wrap "$MENU_FOOT" "$width"
  j=0
  while [ "$j" -lt "${#UI_WRAP_LINES[@]}" ]; do
    printf '  %s%s%s\n' "$C_MUTED" "${UI_WRAP_LINES[$j]}" "$C_RESET"
    lines=$((lines + 1))
    j=$((j + 1))
  done
  MENU_LINES="$lines"
}

ui_set_title
trap 'ui_cursor_show' EXIT
trap 'ui_cursor_show; printf "\n"; exit 130' INT TERM
UI_RESIZED=0
trap 'UI_RESIZED=1' WINCH

SEL=0
NEED_FULL=1
CAN_PARTIAL=0
while true; do
  if [ "$NEED_FULL" -eq 1 ] || [ "$UI_RESIZED" -eq 1 ] || [ "$CAN_PARTIAL" -eq 0 ]; then
    UI_RESIZED=0
    ui_refresh_cols
    CAN_PARTIAL=0
    if [ -t 1 ] && [ "$UI_COLS" -ge 72 ]; then CAN_PARTIAL=1; fi
    menu_texts
    clear 2>/dev/null || printf '\n\n'
    ui_header main
    [ "$DASH_DIRTY" -eq 1 ] && dash_collect
    printf '\n'
    dash_render
    menu_draw
    NEED_FULL=0
  else
    # Arrow keys: move up over the previous menu block, clear to end of screen, redraw only the menu
    printf '\033[%dA\r\033[J' "$MENU_LINES"
    menu_draw
  fi
  ui_cursor_hide

  if ! ui_read_key; then
    ui_cursor_show
    printf '\n'
    exit 0
  fi

  action_pick=""
  case "$UI_KEY" in
    UP)            SEL=$(( (SEL + 6) % 7 )) ;;
    DOWN)          SEL=$(( (SEL + 1) % 7 )) ;;
    ENTER)         action_pick="$SEL" ;;
    1|2|3|4|5|6|7) action_pick=$((UI_KEY - 1)) ;;
    ESC|q|Q|й|Й)   action_pick=6 ;;
    l|L|д|Д)       toggle_lang; NEED_FULL=1 ;;
    *) ;;
  esac
  [ -n "$action_pick" ] || continue

  ui_cursor_show
  if [ "$action_pick" -eq 6 ]; then
    printf '\n'
    exit 0
  fi

  SEL="$action_pick"
  clear 2>/dev/null || true
  case "$action_pick" in
    0)
      WITH_NETWORK=1 do_check
      DASH_DIRTY=1
      ;;
    1)
      do_repair 1
      DASH_DIRTY=1
      ;;
    2)
      ui_header desktop
      printf '\n'
      launch_protected_desktop_macos || true
      ;;
    3)
      ui_header browser
      printf '\n'
      launch_protected_browser_macos || true
      ;;
    4)
      AEGIS_FROM_MENU=1 bash "$AEGIS_RESET_SCRIPT" --lang "$UI_LANG" || true
      DASH_DIRTY=1
      ;;
    5)
      do_restore_interactive
      DASH_DIRTY=1
      ;;
  esac
  ui_pause_menu
  NEED_FULL=1
done
