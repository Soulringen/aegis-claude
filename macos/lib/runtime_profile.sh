# macos/lib/runtime_profile.sh
# Darwin Target Discovery (resolving Homebrew/npm/local symlinks safely),
# Single-Quoted POSIX Wrapper, zsh/bash/fish Managed Block with Paired-Marker Guard,
# Protected Claude.app Launcher, and macOS Host Timezone & NTP (systemsetup + com.apple.timed).

sq_escape() {
  # Escapes string for safe embedding inside '...' in POSIX sh: ' -> '\''
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
}

resolve_real_file() {
  # Resolves symlinks to the underlying target path; succeeds only if target is a regular executable file
  local p="$1"
  [ -e "$p" ] || return 1
  local resolved=""
  if have perl; then
    resolved="$(perl -MCwd=realpath -e 'my $r = realpath($ARGV[0]); print $r if defined $r;' "$p" 2>/dev/null || true)"
  elif [ -n "$PY" ]; then
    resolved="$("$PY" -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$p" 2>/dev/null || true)"
  elif [ ! -L "$p" ]; then
    resolved="$p"
  else
    resolved="$(readlink "$p" 2>/dev/null || true)"
    case "$resolved" in
      /*) ;;
      *) resolved="$(dirname "$p")/$resolved" ;;
    esac
  fi
  [ -n "$resolved" ] && [ -f "$resolved" ] && [ -x "$resolved" ] || return 1
  printf '%s' "$resolved"
}

is_aegis_wrapper_script() {
  local f="$1"
  [ -f "$f" ] || return 1
  local sz
  sz="$(wc -c < "$f" 2>/dev/null || echo 999999)"
  [ "$sz" -le 65536 ] || return 1
  head -n 5 "$f" 2>/dev/null | grep -Eq '# (aegis|agenthaven)-runtime-profile-v1'
}

discover_macos_target() {
  # discover_macos_target <name> (Section 3.1: PATH + ~/.local/bin + ~/.claude/local + Homebrew + npm-global)
  local target_name="$1"
  local search_dirs=()
  local old_ifs="$IFS"
  IFS=":"
  for d in ${PATH:-}; do
    [ -n "$d" ] && search_dirs+=("${d%/}")
  done
  IFS="$old_ifs"

  for fb in \
    "$HOME_DIR/.local/bin" \
    "$HOME_DIR/.claude/local" \
    "/opt/homebrew/bin" \
    "/usr/local/bin" \
    "$HOME_DIR/.npm-global/bin"; do
    search_dirs+=("$fb")
  done

  local d cand real_target
  for d in "${search_dirs[@]}"; do
    [ "$d" = "$RUNTIME_BIN" ] && continue
    cand="$d/$target_name"
    [ -e "$cand" ] || continue
    # Verify cand (even if Homebrew/npm symlink!) points to an existing regular executable file
    real_target="$(resolve_real_file "$cand" || true)"
    [ -n "$real_target" ] || continue
    if is_aegis_wrapper_script "$cand" || is_aegis_wrapper_script "$real_target"; then
      continue
    fi
    printf '%s' "$cand"
    return 0
  done
  return 1
}

detect_local_claude_version() {
  local pkg
  for pkg in \
    "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/package.json" \
    "/usr/local/lib/node_modules/@anthropic-ai/claude-code/package.json" \
    "$HOME_DIR/.npm-global/lib/node_modules/@anthropic-ai/claude-code/package.json" \
    "$HOME_DIR/.claude/local/node_modules/@anthropic-ai/claude-code/package.json"; do
    if [ -f "$pkg" ] && [ ! -L "$pkg" ]; then
      local ver
      ver="$(run_js_or_py_json_get "$pkg" "version")"
      if [ -n "$ver" ]; then
        printf '%s' "$ver"
        return 0
      fi
    fi
  done
  printf ''
}

count_running_claude_procs() {
  if [ -x /bin/ps ]; then
    /bin/ps -axo comm=,args= 2>/dev/null | grep -Ei '(^|/)(Claude|claude)([[:space:]]|$)|@anthropic-ai/claude-code' | grep -Ev 'aegis-claude|reset-claude-identity|grep' | wc -l | tr -d ' '
  else
    printf '0'
  fi
}

generate_posix_preflight_script() {
  # Standalone zero-dependency POSIX /bin/sh pre-flight Kill-Switch saved to ~/.aegis-claude/runtime/preflight.sh
  cat <<'AEGIS_PREFLIGHT_EOF'
#!/bin/sh
# aegis-preflight-guard-v1
set -u

MODE="${1:-cli}"
APP_NAME="${2:-Claude}"

HOME_DIR="${HOME:-}"
HOME_DIR="${HOME_DIR%/}"
AEGIS_HOME="${AEGIS_CLAUDE_HOME:-$HOME_DIR/.aegis-claude}"
AEGIS_HOME="${AEGIS_HOME%/}"
PROF_FILE="$AEGIS_HOME/runtime/profile.json"
UI_FILE="$AEGIS_HOME/state/ui.json"

json_str() {
  local f="$1" k="$2"
  [ -f "$f" ] && [ ! -L "$f" ] || { printf ''; return 0; }
  sed -n "s/.*\"$k\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$f" 2>/dev/null | head -n 1
}

json_bool() {
  local f="$1" k="$2"
  [ -f "$f" ] && [ ! -L "$f" ] || { printf ''; return 0; }
  sed -n "s/.*\"$k\"[[:space:]]*:[[:space:]]*\([a-z]*\).*/\1/p" "$f" 2>/dev/null | head -n 1
}

UI_LANG="$(json_str "$UI_FILE" "lang" | tr '[:upper:]' '[:lower:]')"
case "$UI_LANG" in
  ru|en) ;;
  *)
    case "${LANG:-}" in
      ru*|uk*|be*|kk*) UI_LANG="ru" ;;
      *)
        if [ -x /usr/bin/defaults ]; then
          al="$(/usr/bin/defaults read -g AppleLanguages 2>/dev/null | head -n 3 | tr '[:upper:]' '[:lower:]')"
          case "$al" in
            *ru*|*uk*|*be*|*kk*) UI_LANG="ru" ;;
            *) UI_LANG="en" ;;
          esac
        else
          UI_LANG="en"
        fi
        ;;
    esac
    ;;
esac

tr_pf() {
  if [ "$UI_LANG" = "ru" ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

is_blocked_cc() {
  case "$1" in
    RU|BY|CN|IR|KP|SY|CU) return 0 ;;
    *) return 1 ;;
  esac
}

claude_app_running() {
  if [ -x /bin/ps ]; then
    /bin/ps -axo comm= 2>/dev/null | grep -Eq '(^|/)Claude$' && return 0
  fi
  return 1
}

block_and_exit() {
  local reason_ru="$1" reason_en="$2" fix_ru="$3" fix_en="$4"
  local reason fix tray_warn=""
  reason="$(tr_pf "$reason_ru" "$reason_en")"
  fix="$(tr_pf "$fix_ru" "$fix_en")"
  if claude_app_running; then
    tray_warn="$(tr_pf \
      "Внимание: приложение Claude.app сейчас запущено в фоне — сразу закройте его (Cmd+Q)!" \
      "Warning: Claude.app is currently running in the background — quit it (Cmd+Q) immediately!")"
  fi

  local hdr lbl_why lbl_fix
  hdr="$(tr_pf "[ОШИБКА] Запуск $APP_NAME остановлен защитой Aegis (Kill-Switch)" "[ERROR] $APP_NAME launch blocked by Aegis Kill-Switch")"
  lbl_why="$(tr_pf "         Причина:     " "        Reason:      ")"
  lbl_fix="$(tr_pf "         Что сделать: " "        How to fix:  ")"
  printf '\n%s\n%s%s\n%s%s\n' "$hdr" "$lbl_why" "$reason" "$lbl_fix" "$fix" >&2
  [ -n "$tray_warn" ] && printf '         %s\n' "$tray_warn" >&2
  printf '\n' >&2

  if [ "$MODE" = "gui" ] && [ -x /usr/bin/osascript ]; then
    local osa_title osa_msg
    osa_title="$(tr_pf "Aegis Claude — Запуск $APP_NAME заблокирован" "Aegis Claude — $APP_NAME Launch Blocked")"
    osa_msg="$reason

$(tr_pf "Что сделать:" "Action:") $fix"
    [ -n "$tray_warn" ] && osa_msg="$osa_msg

$tray_warn"
    AEGIS_OSA_TITLE="$osa_title" AEGIS_OSA_MSG="$osa_msg" \
      /usr/bin/osascript -e 'display alert (system attribute "AEGIS_OSA_TITLE") message (system attribute "AEGIS_OSA_MSG") as critical' >/dev/null 2>&1 || true
  fi
  exit 78
}

# Detect live macOS system proxy (scutil --proxy + environment fallback)
LIVE_PX_CFG=0
LIVE_HTTP=""
LIVE_HTTPS=""

fmt_hp() {
  local sch="$1" h="$2" p="$3"
  case "$h" in ''|*[[:space:]/@]*) printf ''; return ;; esac
  case "$p" in ''|*[!0-9]*) printf ''; return ;; esac
  if [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then printf ''; return; fi
  case "$h" in
    *:*) printf '%s://[%s]:%s' "$sch" "$h" "$p" ;;
    *)   printf '%s://%s:%s' "$sch" "$h" "$p" ;;
  esac
}

if [ -x /usr/sbin/scutil ]; then
  sc="$(/usr/sbin/scutil --proxy 2>/dev/null || true)"
  http_en="$(printf '%s\n' "$sc" | awk -F':' '/HTTPEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  http_h="$(printf '%s\n' "$sc" | awk -F':' '/HTTPProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  http_p="$(printf '%s\n' "$sc" | awk -F':' '/HTTPPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  https_en="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  https_h="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  https_p="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  socks_en="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  socks_h="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  socks_p="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  [ "$http_en" = "1" ] && LIVE_HTTP="$(fmt_hp "http" "$http_h" "$http_p")"
  [ "$https_en" = "1" ] && LIVE_HTTPS="$(fmt_hp "http" "$https_h" "$https_p")"
  if [ -z "$LIVE_HTTPS" ] && [ -n "$LIVE_HTTP" ]; then LIVE_HTTPS="$LIVE_HTTP"; fi
  if [ -z "$LIVE_HTTP" ] && [ -n "$LIVE_HTTPS" ]; then LIVE_HTTP="$LIVE_HTTPS"; fi
  if [ -z "$LIVE_HTTPS" ] && [ "$socks_en" = "1" ]; then
    LIVE_HTTP="$(fmt_hp "socks5" "$socks_h" "$socks_p")"
    LIVE_HTTPS="$LIVE_HTTP"
  fi
fi

if [ -z "$LIVE_HTTPS" ]; then
  env_px="${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-${ALL_PROXY:-${all_proxy:-}}}}}}"
  if [ -n "$env_px" ]; then
    LIVE_HTTP="$env_px"
    LIVE_HTTPS="$env_px"
  fi
fi
[ -n "$LIVE_HTTPS" ] && LIVE_PX_CFG=1

ROUTE_MODE="$(json_str "$PROF_FILE" "network_policy" | tr '[:upper:]' '[:lower:]')"
case "$ROUTE_MODE" in
  direct|system) ;;
  *) if [ "$LIVE_PX_CFG" -eq 1 ]; then ROUTE_MODE="system"; else ROUTE_MODE="direct"; fi ;;
esac

EXPECTED_CC="$(json_str "$PROF_FILE" "observed_country" | tr '[:lower:]' '[:upper:]')"
NET_VERIFIED_PF="$(json_bool "$PROF_FILE" "network_verified")"
EXPECTED_TZ="$(json_str "$PROF_FILE" "timezone")"
[ -z "$EXPECTED_TZ" ] && EXPECTED_TZ="UTC"
REQ_SYS_PX="$(json_bool "$PROF_FILE" "system_proxy_required")"

if [ "$NET_VERIFIED_PF" != "true" ] || is_blocked_cc "$EXPECTED_CC"; then
  EXPECTED_CC=""
fi
case "$EXPECTED_CC" in
  [A-Z][A-Z]) ;;
  *) EXPECTED_CC="" ;;
esac

if [ "$ROUTE_MODE" = "system" ] && [ "$REQ_SYS_PX" = "true" ] && [ "$LIVE_PX_CFG" -ne 1 ] && [ -z "${AEGIS_MOCK_TRACE_V4:-}" ]; then
  block_and_exit \
    "Системный прокси выключен — клиент VPN не активен." \
    "The system proxy is off — your VPN client is not active." \
    "Включите свой VPN / FlClash перед запуском Claude." \
    "Turn on your VPN / FlClash before launching Claude."
fi

CURL_BIN="/usr/bin/curl"
[ -x "$CURL_BIN" ] || CURL_BIN="$(command -v curl 2>/dev/null || true)"
if [ -z "$CURL_BIN" ] && [ -z "${AEGIS_MOCK_TRACE_V4:-}" ]; then
  block_and_exit \
    "Не найден системный curl — невозможно проверить безопасность маршрута." \
    "System curl is missing — cannot verify route safety." \
    "Проверьте системные утилиты macOS." \
    "Verify macOS system utilities."
fi

pf_curl() {
  if [ "$ROUTE_MODE" = "direct" ]; then
    env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u http_proxy -u https_proxy -u all_proxy NO_PROXY='*' no_proxy='*' \
      "$CURL_BIN" -q --silent --show-error --proto '=https' --tlsv1.2 "$@" 2>/dev/null
  elif [ "$LIVE_PX_CFG" -eq 1 ]; then
    HTTP_PROXY="$LIVE_HTTP" HTTPS_PROXY="$LIVE_HTTPS" NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1" \
      "$CURL_BIN" -q --silent --show-error --proto '=https' --tlsv1.2 "$@" 2>/dev/null
  else
    "$CURL_BIN" -q --silent --show-error --proto '=https' --tlsv1.2 "$@" 2>/dev/null
  fi
}

# Phase 1: Parallel IPv4 + IPv6 Cloudflare Trace (zero Anthropic contact if VPN is off!)
V4_RAW=""
V6_RAW=""
if [ -n "${AEGIS_MOCK_TRACE_V4:-}" ] || [ -n "${AEGIS_MOCK_TRACE_V6:-}" ]; then
  [ "${AEGIS_MOCK_TRACE_V4:-}" != "__FAIL__" ] && V4_RAW="${AEGIS_MOCK_TRACE_V4:-}"
  [ "${AEGIS_MOCK_TRACE_V6:-}" != "__FAIL__" ] && V6_RAW="${AEGIS_MOCK_TRACE_V6:-}"
else
  TMP_PF="$(mktemp -d "${TMPDIR:-/tmp}/aegis-pf.XXXXXX")"
  trap 'rm -rf "$TMP_PF"' EXIT INT TERM
  (
    pf_curl --fail --connect-timeout 4 --max-time 6 --user-agent "AegisClaude/2.0" "https://cloudflare.com/cdn-cgi/trace" > "$TMP_PF/v4" \
      || pf_curl --fail --connect-timeout 3 --max-time 5 --user-agent "AegisClaude/2.0" "https://1.1.1.1/cdn-cgi/trace" > "$TMP_PF/v4" \
      || true
  ) &
  PID4=$!
  (
    pf_curl --fail --ipv6 --connect-timeout 2 --max-time 3 --user-agent "AegisClaude/2.0" "https://cloudflare.com/cdn-cgi/trace" > "$TMP_PF/v6" || true
  ) &
  PID6=$!
  wait "$PID4" 2>/dev/null || true
  wait "$PID6" 2>/dev/null || true
  [ -f "$TMP_PF/v4" ] && V4_RAW="$(cat "$TMP_PF/v4")"
  [ -f "$TMP_PF/v6" ] && V6_RAW="$(cat "$TMP_PF/v6")"
  rm -rf "$TMP_PF"
  trap - EXIT INT TERM
fi

V4_IP="$(printf '%s\n' "$V4_RAW" | sed -n 's/^ip=//p' | head -n 1 | tr -d '\r')"
V4_LOC="$(printf '%s\n' "$V4_RAW" | sed -n 's/^loc=//p' | head -n 1 | tr -d '\r' | tr '[:lower:]' '[:upper:]')"
V6_IP="$(printf '%s\n' "$V6_RAW" | sed -n 's/^ip=//p' | head -n 1 | tr -d '\r')"
V6_LOC="$(printf '%s\n' "$V6_RAW" | sed -n 's/^loc=//p' | head -n 1 | tr -d '\r' | tr '[:lower:]' '[:upper:]')"

if [ -z "$V4_IP" ]; then
  block_and_exit \
    "Нет связи через прокси / сеть недоступна (прокси не отвечает)." \
    "Proxy or network is unreachable (the proxy did not respond)." \
    "Проверьте, что FlClash запущен, прокси активен и есть доступ в интернет." \
    "Make sure FlClash is running, your proxy is active, and the internet is reachable."
fi

if [ -z "$V4_LOC" ] || is_blocked_cc "$V4_LOC"; then
  BAD_LOC="${V4_LOC:-UNKNOWN}"
  EXP_RU=""
  EXP_EN=""
  if [ -n "$EXPECTED_CC" ]; then
    EXP_RU=" (ожидалась страна: $EXPECTED_CC)"
    EXP_EN=" (expected: $EXPECTED_CC)"
  fi
  block_and_exit \
    "VPN / FlClash выключен или пропускает трафик напрямую — текущий выход: ${BAD_LOC}${EXP_RU}." \
    "VPN / FlClash is off or leaking direct traffic — current exit country: ${BAD_LOC}${EXP_EN}." \
    "Включите FlClash (режим Правила + TUN) и повторите запуск." \
    "Turn on FlClash (Rule + TUN mode) and try again."
fi

if [ -n "$EXPECTED_CC" ] && [ "$V4_LOC" != "$EXPECTED_CC" ]; then
  block_and_exit \
    "Страна выхода изменилась: сейчас $V4_LOC, а профиль защиты настроен под $EXPECTED_CC (TZ=$EXPECTED_TZ)." \
    "Exit country changed: currently $V4_LOC, while Runtime Guard is configured for $EXPECTED_CC (TZ=$EXPECTED_TZ)." \
    "Включите свой основной прокси ($EXPECTED_CC) во FlClash. Если вы сменили прокси постоянно — обновите профиль в Aegis Claude → пункт [2]." \
    "Switch back to your primary proxy ($EXPECTED_CC) in FlClash, or update Runtime Guard via option [2] in Aegis Claude."
fi

if [ -n "$V6_IP" ]; then
  if [ -z "$V6_LOC" ] || is_blocked_cc "$V6_LOC" || [ "$V6_LOC" != "$V4_LOC" ]; then
    BAD_V6="${V6_LOC:-UNKNOWN}"
    block_and_exit \
      "Обнаружена утечка IPv6: трафик IPv6 выходит через $BAD_V6 (основной IPv4: $V4_LOC)." \
      "IPv6 leak detected: IPv6 traffic exits via $BAD_V6 (main IPv4: $V4_LOC)." \
      "Включите режим TUN / VPN во FlClash или отключите IPv6 в настройках сети." \
      "Enable TUN / VPN mode in FlClash or disable IPv6 in network settings."
  fi
fi

# Phase 2: Keyless Anthropic gate probe (0 tokens, no credentials sent)
HTTP_CODE="000"
if [ -n "${AEGIS_MOCK_ANTHROPIC_CODE:-}" ]; then
  HTTP_CODE="$AEGIS_MOCK_ANTHROPIC_CODE"
else
  ANT_OUT="$(pf_curl \
    --connect-timeout 5 --max-time 8 \
    --request POST \
    --header "content-type: application/json" \
    --header "anthropic-version: 2023-06-01" \
    --data "{}" \
    --output - \
    --write-out "\n__http_status__:%{http_code}" \
    --url "https://api.anthropic.com/v1/messages" || true)"
  HTTP_CODE="$(printf '%s\n' "$ANT_OUT" | sed -n 's/^__http_status__:\([0-9][0-9][0-9]\)$/\1/p' | tail -n 1)"
  [ -z "$HTTP_CODE" ] && HTTP_CODE="000"
fi

if [ "$HTTP_CODE" = "403" ]; then
  block_and_exit \
    "Выходной IP ($V4_LOC) заблокирован шлюзом Anthropic (HTTP 403 Request not allowed)." \
    "Current exit IP ($V4_LOC) is blocked by the Anthropic gateway (HTTP 403 Request not allowed)." \
    "Не входите с этого IP — замените прокси и проверьте маршрут через пункт [1] в Aegis Claude." \
    "Do not sign in from this IP — switch to a clean proxy and verify via option [1] in Aegis Claude."
fi

case "$HTTP_CODE" in
  200|201|202|204|400|401|409|422|429) ;;
  *)
    if [ "$HTTP_CODE" = "000" ]; then
      CODE_NOTE_RU="таймаут соединения"
      CODE_NOTE_EN="connection timeout"
    else
      CODE_NOTE_RU="HTTP $HTTP_CODE"
      CODE_NOTE_EN="HTTP $HTTP_CODE"
    fi
    block_and_exit \
      "Нет стабильного доступа к api.anthropic.com через прокси ($CODE_NOTE_RU)." \
      "Cannot reach api.anthropic.com reliably through the proxy ($CODE_NOTE_EN)." \
      "Проверьте работу прокси во FlClash и повторите запуск." \
      "Check your proxy status in FlClash and try again."
    ;;
esac

exit 0
AEGIS_PREFLIGHT_EOF
}

ensure_macos_preflight_script() {
  mkdir -p "$RUNTIME_DIR"
  local pf="$RUNTIME_DIR/preflight.sh"
  generate_posix_preflight_script | write_atomic "$pf"
  chmod 0755 "$pf"
}

resolve_browser_lang_profile() {
  # resolve_browser_lang_profile <country_code> <timezone> -> prints "<primary_lang>|<icu_locale>|<accept_languages>"
  local cc tz
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
  tz="$(printf '%s' "${2:-}" | tr -d '[:space:]')"
  case "$cc" in
    [A-Z][A-Z]) ;;
    *) cc="" ;;
  esac
  case "$cc" in
    RU|BY|CN|IR|KP|SY|CU) cc="" ;;
  esac
  if [ -z "$cc" ] && [ -n "$tz" ]; then
    case "$tz" in
      Europe/Berlin|Europe/Busingen) cc="DE" ;;
      Europe/Amsterdam)              cc="NL" ;;
      Europe/Warsaw)                 cc="PL" ;;
      Europe/Paris)                  cc="FR" ;;
      Europe/London)                 cc="GB" ;;
      Europe/Dublin)                 cc="IE" ;;
      Europe/Madrid|Atlantic/Canary) cc="ES" ;;
      Europe/Rome)                   cc="IT" ;;
      Europe/Helsinki)               cc="FI" ;;
      Europe/Stockholm)              cc="SE" ;;
      Europe/Oslo)                   cc="NO" ;;
      Europe/Copenhagen)             cc="DK" ;;
      Europe/Zurich)                 cc="CH" ;;
      Europe/Vienna)                 cc="AT" ;;
      Europe/Brussels)               cc="BE" ;;
      Europe/Luxembourg)             cc="LU" ;;
      Europe/Prague)                 cc="CZ" ;;
      Europe/Bratislava)             cc="SK" ;;
      Europe/Budapest)               cc="HU" ;;
      Europe/Bucharest)              cc="RO" ;;
      Europe/Sofia)                  cc="BG" ;;
      Europe/Athens)                 cc="GR" ;;
      Asia/Nicosia)                  cc="CY" ;;
      Europe/Lisbon)                 cc="PT" ;;
      Europe/Tallinn)                cc="EE" ;;
      Europe/Riga)                   cc="LV" ;;
      Europe/Vilnius)                cc="LT" ;;
      Europe/Zagreb)                 cc="HR" ;;
      Europe/Ljubljana)              cc="SI" ;;
      Europe/Belgrade)               cc="RS" ;;
      Europe/Istanbul)               cc="TR" ;;
      Europe/Kyiv|Europe/Kiev)       cc="UA" ;;
      Asia/Almaty|Asia/Qyzylorda|Asia/Aqtobe|Asia/Aqtau) cc="KZ" ;;
      Asia/Tbilisi)                  cc="GE" ;;
      Asia/Yerevan)                  cc="AM" ;;
      Asia/Baku)                     cc="AZ" ;;
      Asia/Jerusalem|Asia/Tel_Aviv)  cc="IL" ;;
      Asia/Dubai)                    cc="AE" ;;
      Asia/Riyadh)                   cc="SA" ;;
      Asia/Tokyo)                    cc="JP" ;;
      Asia/Seoul)                    cc="KR" ;;
      Asia/Taipei)                   cc="TW" ;;
      Asia/Singapore)                cc="SG" ;;
      Asia/Hong_Kong)                cc="HK" ;;
      Asia/Kolkata|Asia/Calcutta)    cc="IN" ;;
      Asia/Bangkok)                  cc="TH" ;;
      Asia/Ho_Chi_Minh|Asia/Saigon)  cc="VN" ;;
      Asia/Jakarta)                  cc="ID" ;;
      Asia/Kuala_Lumpur)             cc="MY" ;;
      Asia/Manila)                   cc="PH" ;;
      Australia/*)                   cc="AU" ;;
      Pacific/Auckland)              cc="NZ" ;;
      America/Toronto|America/Vancouver|America/Montreal|America/Edmonton|America/Winnipeg|America/Halifax) cc="CA" ;;
      America/Sao_Paulo)             cc="BR" ;;
      America/Mexico_City)           cc="MX" ;;
      America/Argentina/*|America/Buenos_Aires) cc="AR" ;;
      America/Santiago)              cc="CL" ;;
      America/Bogota)                cc="CO" ;;
      America/Lima)                  cc="PE" ;;
      Africa/Johannesburg)           cc="ZA" ;;
      America/*)                     cc="US" ;;
    esac
  fi

  local prim="en-US" acc="en-US,en"
  case "$cc" in
    US) prim="en-US"; acc="en-US,en" ;;
    GB) prim="en-GB"; acc="en-GB,en-US,en" ;;
    CA) prim="en-CA"; acc="en-CA,en-US,en" ;;
    AU) prim="en-AU"; acc="en-AU,en-US,en" ;;
    NZ) prim="en-NZ"; acc="en-NZ,en-US,en" ;;
    IE) prim="en-IE"; acc="en-IE,en-GB,en-US,en" ;;
    SG) prim="en-SG"; acc="en-SG,en-US,en" ;;
    HK) prim="en-HK"; acc="en-HK,en-GB,en-US,en,zh-HK" ;;
    IN) prim="en-IN"; acc="en-IN,en-US,en" ;;
    PH) prim="en-PH"; acc="en-PH,en-US,en" ;;
    ZA) prim="en-ZA"; acc="en-ZA,en-US,en" ;;
    DE) prim="de-DE"; acc="de-DE,de,en-US,en" ;;
    AT) prim="de-AT"; acc="de-AT,de,en-US,en" ;;
    CH) prim="de-CH"; acc="de-CH,de,fr-CH,en-US,en" ;;
    NL) prim="nl-NL"; acc="nl-NL,nl,en-US,en" ;;
    BE) prim="nl-BE"; acc="nl-BE,fr-BE,nl,fr,en-US,en" ;;
    FR) prim="fr-FR"; acc="fr-FR,fr,en-US,en" ;;
    LU) prim="fr-LU"; acc="fr-LU,de-LU,fr,de,en-US,en" ;;
    ES) prim="es-ES"; acc="es-ES,es,en-US,en" ;;
    MX) prim="es-MX"; acc="es-MX,es,en-US,en" ;;
    AR) prim="es-AR"; acc="es-AR,es,en-US,en" ;;
    CL) prim="es-CL"; acc="es-CL,es,en-US,en" ;;
    CO) prim="es-CO"; acc="es-CO,es,en-US,en" ;;
    PE) prim="es-PE"; acc="es-PE,es,en-US,en" ;;
    PT) prim="pt-PT"; acc="pt-PT,pt,en-US,en" ;;
    BR) prim="pt-BR"; acc="pt-BR,pt,en-US,en" ;;
    IT) prim="it-IT"; acc="it-IT,it,en-US,en" ;;
    PL) prim="pl-PL"; acc="pl-PL,pl,en-US,en" ;;
    CZ) prim="cs-CZ"; acc="cs-CZ,cs,en-US,en" ;;
    SK) prim="sk-SK"; acc="sk-SK,sk,en-US,en" ;;
    HU) prim="hu-HU"; acc="hu-HU,hu,en-US,en" ;;
    RO) prim="ro-RO"; acc="ro-RO,ro,en-US,en" ;;
    BG) prim="bg-BG"; acc="bg-BG,bg,en-US,en" ;;
    GR) prim="el-GR"; acc="el-GR,el,en-US,en" ;;
    CY) prim="el-CY"; acc="el-CY,el,en-GB,en" ;;
    FI) prim="fi-FI"; acc="fi-FI,fi,sv-FI,en-US,en" ;;
    SE) prim="sv-SE"; acc="sv-SE,sv,en-US,en" ;;
    NO) prim="nb-NO"; acc="nb-NO,nb,no,en-US,en" ;;
    DK) prim="da-DK"; acc="da-DK,da,en-US,en" ;;
    IS) prim="is-IS"; acc="is-IS,is,en-US,en" ;;
    EE) prim="et-EE"; acc="et-EE,et,en-US,en" ;;
    LV) prim="lv-LV"; acc="lv-LV,lv,en-US,en" ;;
    LT) prim="lt-LT"; acc="lt-LT,lt,en-US,en" ;;
    HR) prim="hr-HR"; acc="hr-HR,hr,en-US,en" ;;
    SI) prim="sl-SI"; acc="sl-SI,sl,en-US,en" ;;
    RS) prim="sr-RS"; acc="sr-RS,sr,en-US,en" ;;
    UA) prim="uk-UA"; acc="uk-UA,uk,en-US,en" ;;
    KZ) prim="kk-KZ"; acc="kk-KZ,kk,en-US,en" ;;
    GE) prim="ka-GE"; acc="ka-GE,ka,en-US,en" ;;
    AM) prim="hy-AM"; acc="hy-AM,hy,en-US,en" ;;
    AZ) prim="az-AZ"; acc="az-AZ,az,en-US,en" ;;
    TR) prim="tr-TR"; acc="tr-TR,tr,en-US,en" ;;
    IL) prim="he-IL"; acc="he-IL,he,en-US,en" ;;
    AE) prim="ar-AE"; acc="ar-AE,ar,en-US,en" ;;
    SA) prim="ar-SA"; acc="ar-SA,ar,en-US,en" ;;
    JP) prim="ja-JP"; acc="ja-JP,ja,en-US,en" ;;
    KR) prim="ko-KR"; acc="ko-KR,ko,en-US,en" ;;
    TW) prim="zh-TW"; acc="zh-TW,zh,en-US,en" ;;
    TH) prim="th-TH"; acc="th-TH,th,en-US,en" ;;
    VN) prim="vi-VN"; acc="vi-VN,vi,en-US,en" ;;
    ID) prim="id-ID"; acc="id-ID,id,en-US,en" ;;
    MY) prim="ms-MY"; acc="ms-MY,ms,en-US,en" ;;
  esac
  local icu
  icu="$(printf '%s' "$prim" | tr '-' '_')"
  printf '%s|%s|%s' "$prim" "$icu" "$acc"
}

seed_macos_desktop_webrtc_preferences() {
  # Ensures Electron/Chromium Preferences in ~/Library/Application Support/Claude/Preferences enforces disable_non_proxied_udp
  local claude_dir="$HOME_DIR/Library/Application Support/Claude"
  [ -d "$claude_dir" ] && [ ! -L "$claude_dir" ] || return 0
  have perl || return 0
  if [ -x /bin/ps ] && /bin/ps -axo comm= 2>/dev/null | grep -Eq '(^|/)Claude$'; then
    return 0
  fi
  perl -e '
    my ($p) = @ARGV;
    exit 0 if -l $p;
    my $wfrag = qq("webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false});
    my $raw = "";
    if (-f $p && open(my $fh, "<:raw", $p)) { local $/; $raw = <$fh>; close($fh); }
    my $tr = $raw; $tr =~ s/^\s+|\s+$//g;
    my $up = $raw;
    if (!length($tr) || substr($tr, 0, 1) ne "{" || $tr eq "{}") {
      $up = "{$wfrag}";
    } elsif ($up =~ s/"webrtc"\s*:\s*\{[^{}]*\}/$wfrag/) {
    } elsif ($up =~ /"webrtc"\s*:\s*\{/) {
      if (!($up =~ s/"ip_handling_policy"\s*:\s*"[^"]*"/"ip_handling_policy":"disable_non_proxied_udp"/g)) {
        $up =~ s/"webrtc"\s*:\s*\{/"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false,/;
      }
    } else {
      $up =~ s/\{/\{$wfrag,/;
    }
    if ($up ne $raw) {
      my $tmp = "$p.aegis.$$";
      if (open(my $ofh, ">:raw", $tmp)) { print $ofh $up; close($ofh); rename($tmp, $p) or unlink($tmp); }
    }
  ' "$claude_dir/Preferences" 2>/dev/null || true
}

seed_macos_browser_preferences() {
  # Surgically updates Default/Preferences intl.accept_languages + webrtc.ip_handling_policy when the isolated browser is not actively running
  local prof_dir="$1" accept_langs="$2"
  [ -n "$prof_dir" ] || return 0
  have perl || return 0
  perl -MIO::Socket::INET -e '
    my ($prof_dir, $accept_langs) = @ARGV;
    my $port_file = "$prof_dir/DevToolsActivePort";
    if (-f $port_file && !-l $port_file && open(my $pf, "<", $port_file)) {
      my $l1 = <$pf>; my $l2 = <$pf>; close($pf);
      if (defined $l1 && defined $l2) {
        $l1 =~ s/\s+//g; $l2 =~ s/\s+//g;
        if ($l1 =~ /^\d+$/ && $l2 =~ m{^/devtools/}) {
          my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => int($l1), Proto => "tcp", Timeout => 0.25);
          if ($s) {
            syswrite($s, "GET /json/version HTTP/1.1\r\nHost: 127.0.0.1:$l1\r\nConnection: close\r\n\r\n");
            my $b = ""; sysread($s, $b, 2048); close($s);
            exit 0 if $b =~ /HTTP\/1\.1\s+200/ && $b =~ /webSocketDebuggerUrl/;
          }
        }
      }
    }
    mkdir $prof_dir unless -d $prof_dir;
    my $def = "$prof_dir/Default";
    mkdir $def unless -d $def;
    my $p = "$def/Preferences";
    exit 0 if -l $p;
    $accept_langs =~ s/[^A-Za-z0-9,_-]//g;
    $accept_langs = "en-US,en" unless length($accept_langs);
    my $ifrag = qq("intl":{"accept_languages":"$accept_langs","selected_languages":"$accept_langs"});
    my $wfrag = qq("webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false});
    my $fresh = qq({$ifrag,$wfrag});
    my $raw = "";
    if (-f $p && open(my $fh, "<:raw", $p)) {
      local $/; $raw = <$fh>; close($fh);
    }
    my $tr = $raw; $tr =~ s/^\s+|\s+$//g;
    my $up = $raw;
    if (!length($tr) || substr($tr, 0, 1) ne "{" || $tr eq "{}") {
      $up = $fresh;
    } else {
      my $had = ($up =~ s/"accept_languages"\s*:\s*"[^"]*"/"accept_languages":"$accept_langs"/g);
      $up =~ s/"selected_languages"\s*:\s*"[^"]*"/"selected_languages":"$accept_langs"/g;
      if (!$had) {
        if ($up =~ s/"intl"\s*:\s*\{\s*\}/$ifrag/) {
        } elsif ($up =~ s/"intl"\s*:\s*\{/"intl":{"accept_languages":"$accept_langs","selected_languages":"$accept_langs",/) {
        } else {
          $up =~ s/\{/\{$ifrag,/;
        }
      }
      if ($up =~ s/"webrtc"\s*:\s*\{[^{}]*\}/$wfrag/) {
      } elsif ($up =~ /"webrtc"\s*:\s*\{/) {
        if (!($up =~ s/"ip_handling_policy"\s*:\s*"[^"]*"/"ip_handling_policy":"disable_non_proxied_udp"/g)) {
          $up =~ s/"webrtc"\s*:\s*\{/"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false,/;
        }
      } else {
        $up =~ s/\{/\{$wfrag,/;
      }
    }
    if ($up ne $raw) {
      my $tmp = "$p.aegis.$$";
      if (open(my $ofh, ">:raw", $tmp)) {
        print $ofh $up; close($ofh);
        rename($tmp, $p) or unlink($tmp);
      }
    }
  ' "$prof_dir" "$accept_langs" 2>/dev/null || true
}

generate_posix_browser_guard_script() {
  # Standalone zero-dependency POSIX /bin/sh + stock /usr/bin/perl CDP Blink/ICU Timezone & Locale Guard
  # saved to ~/.aegis-claude/runtime/browser-guard.sh
  cat <<'AEGIS_BROWSER_GUARD_EOF'
#!/bin/sh
# aegis-browser-guard-v1
set -u

BROWSER_BIN="${1:-}"
PROFILE_DIR="${2:-}"
TARGET_URL="${3:-https://check.aigis.help/}"
OVERRIDE_TZ="${4:-}"
OVERRIDE_CC="${5:-}"
EXTRA_FLAGS="${6:-}"
ATTACH_ONLY="${AEGIS_BROWSER_ATTACH_ONLY:-0}"
if [ "${7:-}" = "--attach-only" ]; then ATTACH_ONLY=1; fi

[ -n "$BROWSER_BIN" ] && [ -x "$BROWSER_BIN" ] || exit 1
[ -n "$PROFILE_DIR" ] || exit 1
[ -n "$TARGET_URL" ] || TARGET_URL="https://check.aigis.help/"

HOME_DIR="${HOME:-}"
HOME_DIR="${HOME_DIR%/}"
AEGIS_HOME="${AEGIS_CLAUDE_HOME:-$HOME_DIR/.aegis-claude}"
AEGIS_HOME="${AEGIS_HOME%/}"
RUNTIME_DIR="$AEGIS_HOME/runtime"
PROF_FILE="$RUNTIME_DIR/profile.json"
PID_FILE="$RUNTIME_DIR/browser-guard.pid"

mkdir -p "$PROFILE_DIR" "$RUNTIME_DIR"

json_str() {
  local f="$1" k="$2"
  [ -f "$f" ] && [ ! -L "$f" ] || { printf ''; return 0; }
  sed -n "s/.*\"$k\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$f" 2>/dev/null | head -n 1
}

is_valid_tz() {
  local t="$1"
  [ -n "$t" ] || return 1
  case "$t" in
    *..*|Europe/Moscow|Europe/Minsk|Europe/Kaliningrad|Europe/Samara|Europe/Volgograd|Asia/Yekaterinburg|Asia/Omsk|Asia/Novosibirsk|Asia/Krasnoyarsk|Asia/Irkutsk|Asia/Yakutsk|Asia/Vladivostok|Asia/Shanghai|Asia/Urumqi|Asia/Tehran|Asia/Pyongyang)
      return 1 ;;
  esac
  printf '%s' "$t" | grep -Eq '^[A-Za-z0-9/_+-]{2,64}$'
}

fallback_tz_by_cc() {
  case "$1" in
    NL) printf 'Europe/Amsterdam' ;;
    DE) printf 'Europe/Berlin' ;;
    FR) printf 'Europe/Paris' ;;
    GB) printf 'Europe/London' ;;
    IE) printf 'Europe/Dublin' ;;
    PL) printf 'Europe/Warsaw' ;;
    FI) printf 'Europe/Helsinki' ;;
    SE) printf 'Europe/Stockholm' ;;
    NO) printf 'Europe/Oslo' ;;
    DK) printf 'Europe/Copenhagen' ;;
    CH) printf 'Europe/Zurich' ;;
    AT) printf 'Europe/Vienna' ;;
    BE) printf 'Europe/Brussels' ;;
    ES) printf 'Europe/Madrid' ;;
    IT) printf 'Europe/Rome' ;;
    PT) printf 'Europe/Lisbon' ;;
    CZ) printf 'Europe/Prague' ;;
    SK) printf 'Europe/Bratislava' ;;
    HU) printf 'Europe/Budapest' ;;
    RO) printf 'Europe/Bucharest' ;;
    BG) printf 'Europe/Sofia' ;;
    GR) printf 'Europe/Athens' ;;
    LT) printf 'Europe/Vilnius' ;;
    LV) printf 'Europe/Riga' ;;
    EE) printf 'Europe/Tallinn' ;;
    UA) printf 'Europe/Kyiv' ;;
    TR) printf 'Europe/Istanbul' ;;
    IL) printf 'Asia/Jerusalem' ;;
    AE) printf 'Asia/Dubai' ;;
    SA) printf 'Asia/Riyadh' ;;
    SG) printf 'Asia/Singapore' ;;
    JP) printf 'Asia/Tokyo' ;;
    KR) printf 'Asia/Seoul' ;;
    TW) printf 'Asia/Taipei' ;;
    HK) printf 'Asia/Hong_Kong' ;;
    IN) printf 'Asia/Kolkata' ;;
    KZ) printf 'Asia/Almaty' ;;
    US) printf 'America/New_York' ;;
    CA) printf 'America/Toronto' ;;
    BR) printf 'America/Sao_Paulo' ;;
    MX) printf 'America/Mexico_City' ;;
    AR) printf 'America/Argentina/Buenos_Aires' ;;
    AU) printf 'Australia/Sydney' ;;
    NZ) printf 'Pacific/Auckland' ;;
    *)  printf 'UTC' ;;
  esac
}

resolve_lang_tuple() {
  local cc="$1" tz="$2"
  case "$cc" in
    RU|BY|CN|IR|KP|SY|CU) cc="" ;;
  esac
  if [ -z "$cc" ] && [ -n "$tz" ]; then
    case "$tz" in
      Europe/Berlin|Europe/Busingen) cc="DE" ;;
      Europe/Amsterdam)              cc="NL" ;;
      Europe/Warsaw)                 cc="PL" ;;
      Europe/Paris)                  cc="FR" ;;
      Europe/London)                 cc="GB" ;;
      Europe/Dublin)                 cc="IE" ;;
      Europe/Madrid|Atlantic/Canary) cc="ES" ;;
      Europe/Rome)                   cc="IT" ;;
      Europe/Helsinki)               cc="FI" ;;
      Europe/Stockholm)              cc="SE" ;;
      Europe/Oslo)                   cc="NO" ;;
      Europe/Copenhagen)             cc="DK" ;;
      Europe/Zurich)                 cc="CH" ;;
      Europe/Vienna)                 cc="AT" ;;
      Europe/Brussels)               cc="BE" ;;
      Europe/Luxembourg)             cc="LU" ;;
      Europe/Prague)                 cc="CZ" ;;
      Europe/Bratislava)             cc="SK" ;;
      Europe/Budapest)               cc="HU" ;;
      Europe/Bucharest)              cc="RO" ;;
      Europe/Sofia)                  cc="BG" ;;
      Europe/Athens)                 cc="GR" ;;
      Asia/Nicosia)                  cc="CY" ;;
      Europe/Lisbon)                 cc="PT" ;;
      Europe/Tallinn)                cc="EE" ;;
      Europe/Riga)                   cc="LV" ;;
      Europe/Vilnius)                cc="LT" ;;
      Europe/Zagreb)                 cc="HR" ;;
      Europe/Ljubljana)              cc="SI" ;;
      Europe/Belgrade)               cc="RS" ;;
      Europe/Istanbul)               cc="TR" ;;
      Europe/Kyiv|Europe/Kiev)       cc="UA" ;;
      Asia/Almaty|Asia/Qyzylorda|Asia/Aqtobe|Asia/Aqtau) cc="KZ" ;;
      Asia/Tbilisi)                  cc="GE" ;;
      Asia/Yerevan)                  cc="AM" ;;
      Asia/Baku)                     cc="AZ" ;;
      Asia/Jerusalem|Asia/Tel_Aviv)  cc="IL" ;;
      Asia/Dubai)                    cc="AE" ;;
      Asia/Riyadh)                   cc="SA" ;;
      Asia/Tokyo)                    cc="JP" ;;
      Asia/Seoul)                    cc="KR" ;;
      Asia/Taipei)                   cc="TW" ;;
      Asia/Singapore)                cc="SG" ;;
      Asia/Hong_Kong)                cc="HK" ;;
      Asia/Kolkata|Asia/Calcutta)    cc="IN" ;;
      Asia/Bangkok)                  cc="TH" ;;
      Asia/Ho_Chi_Minh|Asia/Saigon)  cc="VN" ;;
      Asia/Jakarta)                  cc="ID" ;;
      Asia/Kuala_Lumpur)             cc="MY" ;;
      Asia/Manila)                   cc="PH" ;;
      Australia/*)                   cc="AU" ;;
      Pacific/Auckland)              cc="NZ" ;;
      America/Toronto|America/Vancouver|America/Montreal|America/Edmonton|America/Winnipeg|America/Halifax) cc="CA" ;;
      America/Sao_Paulo)             cc="BR" ;;
      America/Mexico_City)           cc="MX" ;;
      America/Argentina/*|America/Buenos_Aires) cc="AR" ;;
      America/Santiago)              cc="CL" ;;
      America/Bogota)                cc="CO" ;;
      America/Lima)                  cc="PE" ;;
      Africa/Johannesburg)           cc="ZA" ;;
      America/*)                     cc="US" ;;
    esac
  fi
  local prim="en-US" acc="en-US,en"
  case "$cc" in
    US) prim="en-US"; acc="en-US,en" ;;
    GB) prim="en-GB"; acc="en-GB,en-US,en" ;;
    CA) prim="en-CA"; acc="en-CA,en-US,en" ;;
    AU) prim="en-AU"; acc="en-AU,en-US,en" ;;
    NZ) prim="en-NZ"; acc="en-NZ,en-US,en" ;;
    IE) prim="en-IE"; acc="en-IE,en-GB,en-US,en" ;;
    SG) prim="en-SG"; acc="en-SG,en-US,en" ;;
    HK) prim="en-HK"; acc="en-HK,en-GB,en-US,en,zh-HK" ;;
    IN) prim="en-IN"; acc="en-IN,en-US,en" ;;
    PH) prim="en-PH"; acc="en-PH,en-US,en" ;;
    ZA) prim="en-ZA"; acc="en-ZA,en-US,en" ;;
    DE) prim="de-DE"; acc="de-DE,de,en-US,en" ;;
    AT) prim="de-AT"; acc="de-AT,de,en-US,en" ;;
    CH) prim="de-CH"; acc="de-CH,de,fr-CH,en-US,en" ;;
    NL) prim="nl-NL"; acc="nl-NL,nl,en-US,en" ;;
    BE) prim="nl-BE"; acc="nl-BE,fr-BE,nl,fr,en-US,en" ;;
    FR) prim="fr-FR"; acc="fr-FR,fr,en-US,en" ;;
    LU) prim="fr-LU"; acc="fr-LU,de-LU,fr,de,en-US,en" ;;
    ES) prim="es-ES"; acc="es-ES,es,en-US,en" ;;
    MX) prim="es-MX"; acc="es-MX,es,en-US,en" ;;
    AR) prim="es-AR"; acc="es-AR,es,en-US,en" ;;
    CL) prim="es-CL"; acc="es-CL,es,en-US,en" ;;
    CO) prim="es-CO"; acc="es-CO,es,en-US,en" ;;
    PE) prim="es-PE"; acc="es-PE,es,en-US,en" ;;
    PT) prim="pt-PT"; acc="pt-PT,pt,en-US,en" ;;
    BR) prim="pt-BR"; acc="pt-BR,pt,en-US,en" ;;
    IT) prim="it-IT"; acc="it-IT,it,en-US,en" ;;
    PL) prim="pl-PL"; acc="pl-PL,pl,en-US,en" ;;
    CZ) prim="cs-CZ"; acc="cs-CZ,cs,en-US,en" ;;
    SK) prim="sk-SK"; acc="sk-SK,sk,en-US,en" ;;
    HU) prim="hu-HU"; acc="hu-HU,hu,en-US,en" ;;
    RO) prim="ro-RO"; acc="ro-RO,ro,en-US,en" ;;
    BG) prim="bg-BG"; acc="bg-BG,bg,en-US,en" ;;
    GR) prim="el-GR"; acc="el-GR,el,en-US,en" ;;
    CY) prim="el-CY"; acc="el-CY,el,en-GB,en" ;;
    FI) prim="fi-FI"; acc="fi-FI,fi,sv-FI,en-US,en" ;;
    SE) prim="sv-SE"; acc="sv-SE,sv,en-US,en" ;;
    NO) prim="nb-NO"; acc="nb-NO,nb,no,en-US,en" ;;
    DK) prim="da-DK"; acc="da-DK,da,en-US,en" ;;
    IS) prim="is-IS"; acc="is-IS,is,en-US,en" ;;
    EE) prim="et-EE"; acc="et-EE,et,en-US,en" ;;
    LV) prim="lv-LV"; acc="lv-LV,lv,en-US,en" ;;
    LT) prim="lt-LT"; acc="lt-LT,lt,en-US,en" ;;
    HR) prim="hr-HR"; acc="hr-HR,hr,en-US,en" ;;
    SI) prim="sl-SI"; acc="sl-SI,sl,en-US,en" ;;
    RS) prim="sr-RS"; acc="sr-RS,sr,en-US,en" ;;
    UA) prim="uk-UA"; acc="uk-UA,uk,en-US,en" ;;
    KZ) prim="kk-KZ"; acc="kk-KZ,kk,en-US,en" ;;
    GE) prim="ka-GE"; acc="ka-GE,ka,en-US,en" ;;
    AM) prim="hy-AM"; acc="hy-AM,hy,en-US,en" ;;
    AZ) prim="az-AZ"; acc="az-AZ,az,en-US,en" ;;
    TR) prim="tr-TR"; acc="tr-TR,tr,en-US,en" ;;
    IL) prim="he-IL"; acc="he-IL,he,en-US,en" ;;
    AE) prim="ar-AE"; acc="ar-AE,ar,en-US,en" ;;
    SA) prim="ar-SA"; acc="ar-SA,ar,en-US,en" ;;
    JP) prim="ja-JP"; acc="ja-JP,ja,en-US,en" ;;
    KR) prim="ko-KR"; acc="ko-KR,ko,en-US,en" ;;
    TW) prim="zh-TW"; acc="zh-TW,zh,en-US,en" ;;
    TH) prim="th-TH"; acc="th-TH,th,en-US,en" ;;
    VN) prim="vi-VN"; acc="vi-VN,vi,en-US,en" ;;
    ID) prim="id-ID"; acc="id-ID,id,en-US,en" ;;
    MY) prim="ms-MY"; acc="ms-MY,ms,en-US,en" ;;
  esac
  printf '%s|%s|%s' "$prim" "$(printf '%s' "$prim" | tr '-' '_')" "$acc"
}

LIVE_PX_CFG=0
LIVE_HTTP=""
LIVE_HTTPS=""
fmt_url() {
  local sch="$1" h="$2" p="$3"
  case "$h" in ""|*[[:space:]/@]*) printf ''; return ;; esac
  case "$p" in ""|*[!0-9]*) printf ''; return ;; esac
  if [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then printf ''; return; fi
  case "$h" in
    *:*) printf '%s://[%s]:%s' "$sch" "$h" "$p" ;;
    *)   printf '%s://%s:%s' "$sch" "$h" "$p" ;;
  esac
}
if [ -x /usr/sbin/scutil ]; then
  SC_OUT="$(/usr/sbin/scutil --proxy 2>/dev/null || true)"
  H_EN="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  H_HO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  H_PO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  S_EN="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  S_HO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  S_PO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/HTTPSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  K_EN="$(printf '%s\n' "$SC_OUT" | awk -F':' '/SOCKSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  K_HO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/SOCKSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  K_PO="$(printf '%s\n' "$SC_OUT" | awk -F':' '/SOCKSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
  [ "$H_EN" = "1" ] && LIVE_HTTP="$(fmt_url "http" "$H_HO" "$H_PO")"
  [ "$S_EN" = "1" ] && LIVE_HTTPS="$(fmt_url "http" "$S_HO" "$S_PO")"
  if [ -z "$LIVE_HTTPS" ] && [ -n "$LIVE_HTTP" ]; then LIVE_HTTPS="$LIVE_HTTP"; fi
  if [ -z "$LIVE_HTTP" ] && [ -n "$LIVE_HTTPS" ]; then LIVE_HTTP="$LIVE_HTTPS"; fi
  if [ -z "$LIVE_HTTPS" ] && [ "$K_EN" = "1" ]; then
    LIVE_SOCKS="$(fmt_url "socks5" "$K_HO" "$K_PO")"
    LIVE_HTTP="$LIVE_SOCKS"
    LIVE_HTTPS="$LIVE_SOCKS"
  fi
fi
if [ -z "$LIVE_HTTPS" ]; then
  ENV_PX="${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-${ALL_PROXY:-${all_proxy:-}}}}}}"
  if [ -n "$ENV_PX" ]; then
    LIVE_HTTP="$ENV_PX"
    LIVE_HTTPS="$ENV_PX"
  fi
fi
[ -n "$LIVE_HTTPS" ] && LIVE_PX_CFG=1

EFF_TZ="$OVERRIDE_TZ"
EFF_CC="$(printf '%s' "$OVERRIDE_CC" | tr '[:lower:]' '[:upper:]')"
EFF_LOC="en_US.UTF-8"
ROUTE_MODE="direct"
[ "$LIVE_PX_CFG" -eq 1 ] && ROUTE_MODE="system"

if [ "${AEGIS_IGNORE_SAVED_PROFILE:-0}" != "1" ] && [ -f "$PROF_FILE" ]; then
  SAVED_POL="$(json_str "$PROF_FILE" "network_policy" | tr '[:upper:]' '[:lower:]')"
  case "$SAVED_POL" in system|direct) ROUTE_MODE="$SAVED_POL" ;; esac
  SAVED_LOC="$(json_str "$PROF_FILE" "locale")"
  [ -n "$SAVED_LOC" ] && EFF_LOC="$SAVED_LOC"
  if [ -z "$EFF_TZ" ]; then
    CAND_TZ="$(json_str "$PROF_FILE" "timezone")"
    is_valid_tz "$CAND_TZ" && EFF_TZ="$CAND_TZ"
  fi
  if [ -z "$EFF_CC" ]; then
    CAND_CC="$(json_str "$PROF_FILE" "observed_country" | tr '[:lower:]' '[:upper:]')"
    case "$CAND_CC" in [A-Z][A-Z]) EFF_CC="$CAND_CC" ;; esac
  fi
fi

CURL_BIN="/usr/bin/curl"
[ -x "$CURL_BIN" ] || CURL_BIN="$(command -v curl 2>/dev/null || true)"
quick_curl() {
  [ -n "$CURL_BIN" ] || return 1
  if [ "$ROUTE_MODE" = "direct" ]; then
    env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u http_proxy -u https_proxy -u all_proxy NO_PROXY='*' no_proxy='*' \
      "$CURL_BIN" -q --silent --fail --proto '=https' --tlsv1.2 --connect-timeout 3 --max-time 5 --user-agent "AegisClaude/2.0" "$1" 2>/dev/null
  elif [ "$LIVE_PX_CFG" -eq 1 ]; then
    HTTP_PROXY="$LIVE_HTTP" HTTPS_PROXY="$LIVE_HTTPS" NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1" \
      "$CURL_BIN" -q --silent --fail --proto '=https' --tlsv1.2 --connect-timeout 3 --max-time 5 --user-agent "AegisClaude/2.0" "$1" 2>/dev/null
  else
    "$CURL_BIN" -q --silent --fail --proto '=https' --tlsv1.2 --connect-timeout 3 --max-time 5 --user-agent "AegisClaude/2.0" "$1" 2>/dev/null
  fi
}

if ! is_valid_tz "$EFF_TZ" || { [ "$EFF_TZ" = "UTC" ] && [ -z "$EFF_CC" ]; }; then
  GEO_RAW="$(quick_curl "https://reallyfreegeoip.org/json/" || true)"
  if [ -n "$GEO_RAW" ]; then
    G_CC="$(printf '%s\n' "$GEO_RAW" | sed -n 's/.*"country_code"[[:space:]]*:[[:space:]]*"\([A-Za-z][A-Za-z]\)".*/\1/p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
    G_TZ="$(printf '%s\n' "$GEO_RAW" | sed -n 's/.*"time_zone"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    case "$G_CC" in
      RU|BY|CN|IR|KP|SY|CU|"") ;;
      *)
        [ -z "$EFF_CC" ] && EFF_CC="$G_CC"
        is_valid_tz "$G_TZ" && EFF_TZ="$G_TZ"
        ;;
    esac
  fi
  if ! is_valid_tz "$EFF_TZ" || [ -z "$EFF_CC" ]; then
    CF_RAW="$(quick_curl "https://cloudflare.com/cdn-cgi/trace" || true)"
    C_LOC="$(printf '%s\n' "$CF_RAW" | sed -n 's/^loc=//p' | head -n 1 | tr -d '\r' | tr '[:lower:]' '[:upper:]')"
    case "$C_LOC" in
      RU|BY|CN|IR|KP|SY|CU|"") ;;
      [A-Z][A-Z])
        [ -z "$EFF_CC" ] && EFF_CC="$C_LOC"
        if ! is_valid_tz "$EFF_TZ" || [ "$EFF_TZ" = "UTC" ]; then
          EFF_TZ="$(fallback_tz_by_cc "$C_LOC")"
        fi
        ;;
    esac
  fi
fi

if ! is_valid_tz "$EFF_TZ"; then
  if [ -n "$EFF_CC" ]; then EFF_TZ="$(fallback_tz_by_cc "$EFF_CC")"; else EFF_TZ="UTC"; fi
fi

LANG_TUPLE="$(resolve_lang_tuple "$EFF_CC" "$EFF_TZ")"
PRIMARY_LANG="${LANG_TUPLE%%|*}"
REST_TUPLE="${LANG_TUPLE#*|}"
ICU_LOCALE="${REST_TUPLE%%|*}"
ACCEPT_LANGS="${REST_TUPLE#*|}"

export TZ="$EFF_TZ"
export LANG="$EFF_LOC"
export LC_ALL="$EFF_LOC"
export LC_MESSAGES="$EFF_LOC"
export AEGIS_RUNTIME_PROFILE=1

if [ "$ROUTE_MODE" = "direct" ]; then
  unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy
elif [ "$LIVE_PX_CFG" -eq 1 ]; then
  export HTTP_PROXY="$LIVE_HTTP"
  export HTTPS_PROXY="$LIVE_HTTPS"
fi

launch_browser_cmd() {
  local open_url="$1"
  set -- \
    --new-window \
    "--user-data-dir=$PROFILE_DIR" \
    --remote-debugging-port=0 \
    --disable-blink-features=AutomationControlled \
    --no-first-run \
    --no-default-browser-check \
    --lang=en-US \
    "--accept-lang=$ACCEPT_LANGS" \
    --force-webrtc-ip-handling-policy=disable_non_proxied_udp \
    --enforce-webrtc-ip-permission-check
  if [ "$ROUTE_MODE" = "system" ] && [ "$LIVE_PX_CFG" -eq 1 ] && [ -n "$LIVE_HTTPS" ]; then
    set -- "$@" "--proxy-server=$LIVE_HTTPS" "--proxy-bypass-list=localhost,127.0.0.1,::1"
  fi
  if [ -n "$EXTRA_FLAGS" ]; then
    # shellcheck disable=SC2086
    set -- "$@" $EXTRA_FLAGS
  fi
  set -- "$@" "$open_url"
  "$BROWSER_BIN" "$@" >/dev/null 2>&1 </dev/null &
  LAST_BR_PID=$!
}

PERL_BIN="/usr/bin/perl"
[ -x "$PERL_BIN" ] || PERL_BIN="$(command -v perl 2>/dev/null || true)"
if [ -z "$PERL_BIN" ]; then
  launch_browser_cmd "$TARGET_URL"
  exit 0
fi

# Check if DevToolsActivePort is currently alive
DEVTOOLS_ALIVE=0
if "$PERL_BIN" -MIO::Socket::INET -e '
  my ($prof_dir) = @ARGV;
  my $pf_path = "$prof_dir/DevToolsActivePort";
  exit 1 unless -f $pf_path && !-l $pf_path;
  open my $pf, "<", $pf_path or exit 1;
  my $l1 = <$pf>; my $l2 = <$pf>; close $pf;
  exit 1 unless defined $l1 && defined $l2;
  $l1 =~ s/\s+//g; $l2 =~ s/\s+//g;
  exit 1 unless $l1 =~ /^\d+$/ && $l2 =~ m{^/devtools/};
  my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => int($l1), Proto => "tcp", Timeout => 0.25) or exit 1;
  syswrite($s, "GET /json/version HTTP/1.1\r\nHost: 127.0.0.1:$l1\r\nConnection: close\r\n\r\n");
  my $b = ""; sysread($s, $b, 2048); close $s;
  exit(($b =~ /HTTP\/1\.1\s+200/ && $b =~ /webSocketDebuggerUrl/) ? 0 : 1);
' "$PROFILE_DIR" 2>/dev/null; then
  DEVTOOLS_ALIVE=1
fi

GUARD_ALIVE=0
if [ -f "$PID_FILE" ] && [ ! -L "$PID_FILE" ]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null | tr -d '[:space:]')"
  case "$OLD_PID" in
    ''|*[!0-9]*) ;;
    *)
      if kill -0 "$OLD_PID" 2>/dev/null; then
        GUARD_ALIVE=1
      fi
      ;;
  esac
fi

if [ "$GUARD_ALIVE" -eq 1 ]; then
  if [ "$ATTACH_ONLY" != "1" ]; then
    launch_browser_cmd "$TARGET_URL"
  fi
  exit 0
fi

start_perl_cdp_daemon() {
  local mode="$1" br_pid="$2"
  "$PERL_BIN" - "$mode" "$PROFILE_DIR" "$EFF_TZ" "$ICU_LOCALE" "$TARGET_URL" "$BROWSER_BIN" "$br_pid" "$PID_FILE" >/dev/null 2>&1 </dev/null <<'AEGIS_PERL_CDP_EOF' &
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use MIME::Base64 qw(encode_base64);
use JSON::PP qw(encode_json decode_json);

my ($mode, $prof_dir, $tz, $icu_loc, $target_url, $browser_bin, $br_pid, $pid_file) = @ARGV;
eval { chdir("/"); };
eval { require POSIX; POSIX::setsid(); };

my $my_pid = $$;
if (defined $pid_file && length($pid_file) && !-l $pid_file) {
  if (open my $pfh, ">", "$pid_file.tmp.$my_pid") {
    print $pfh "$my_pid\n";
    close $pfh;
    rename "$pid_file.tmp.$my_pid", $pid_file;
  }
}

sub cleanup_pid {
  return unless defined $pid_file && -f $pid_file && !-l $pid_file;
  if (open my $rfh, "<", $pid_file) {
    my $cur = <$rfh>; close $rfh;
    $cur = "" unless defined $cur;
    $cur =~ s/\s+//g;
    unlink $pid_file if $cur eq "$my_pid";
  }
}
$SIG{INT}  = sub { cleanup_pid(); exit 0; };
$SIG{TERM} = sub { cleanup_pid(); exit 0; };
END { cleanup_pid(); }

sub probe_endpoint {
  my $port_file = "$prof_dir/DevToolsActivePort";
  return () unless -f $port_file && !-l $port_file;
  open my $pf, "<", $port_file or return ();
  my $l1 = <$pf>; my $l2 = <$pf>;
  close $pf;
  return () unless defined $l1 && defined $l2;
  $l1 =~ s/\s+//g; $l2 =~ s/\s+//g;
  return () unless $l1 =~ /^\d+$/ && $l2 =~ m{^/devtools/};
  my $p = int($l1);
  return () if $p < 1 || $p > 65535;
  my $ts = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => $p, Proto => "tcp", Timeout => 0.25);
  return () unless $ts;
  syswrite($ts, "GET /json/version HTTP/1.1\r\nHost: 127.0.0.1:$p\r\nConnection: close\r\n\r\n");
  my $sel = IO::Select->new($ts);
  my $resp = "";
  if ($sel->can_read(0.3)) {
    sysread($ts, $resp, 2048);
  }
  close $ts;
  return () unless $resp =~ m{HTTP/1\.1\s+200} && $resp =~ /webSocketDebuggerUrl/;
  return ($p, $l2);
}

sub fallback_open {
  return unless $mode eq "cold" && length($target_url) && $target_url ne "about:blank";
  my $pid = fork();
  if (defined $pid && $pid == 0) {
    open STDIN,  "<", "/dev/null";
    open STDOUT, ">", "/dev/null";
    open STDERR, ">", "/dev/null";
    exec($browser_bin, "--user-data-dir=$prof_dir", $target_url);
    exit 0;
  }
}

my ($port, $ws_path);
for (1..250) {
  ($port, $ws_path) = probe_endpoint();
  last if $port && $ws_path;
  select(undef, undef, undef, 0.03);
}

if (!$port || !$ws_path) {
  fallback_open();
  exit 0;
}

my $sock = IO::Socket::INET->new(
  PeerAddr => "127.0.0.1",
  PeerPort => $port,
  Proto    => "tcp",
  Timeout  => 3
);
if (!$sock) {
  fallback_open();
  exit 0;
}
binmode($sock);

my $key_bytes = join("", map { chr(int(rand(256))) } 1..16);
my $sec_key = encode_base64($key_bytes, "");
my $req = "GET $ws_path HTTP/1.1\r\n"
        . "Host: 127.0.0.1:$port\r\n"
        . "Upgrade: websocket\r\n"
        . "Connection: Upgrade\r\n"
        . "Sec-WebSocket-Key: $sec_key\r\n"
        . "Sec-WebSocket-Version: 13\r\n\r\n";
if (!syswrite($sock, $req)) {
  fallback_open();
  exit 0;
}

my $hs_sel = IO::Select->new($sock);
my $rbuf = "";
while (index($rbuf, "\r\n\r\n") < 0) {
  if (!$hs_sel->can_read(3.0)) {
    fallback_open();
    exit 0;
  }
  my $chunk = "";
  my $n = sysread($sock, $chunk, 4096);
  if (!$n) {
    fallback_open();
    exit 0;
  }
  $rbuf .= $chunk;
  if (length($rbuf) > 32768) {
    fallback_open();
    exit 0;
  }
}
my $hdr_end = index($rbuf, "\r\n\r\n");
my $hdr = substr($rbuf, 0, $hdr_end);
if ($hdr !~ m{^HTTP/1\.1\s+101\b}i) {
  fallback_open();
  exit 0;
}
$rbuf = substr($rbuf, $hdr_end + 4);

sub read_exact {
  my ($need) = @_;
  while (length($rbuf) < $need) {
    my $chunk = "";
    my $n = sysread($sock, $chunk, 65536);
    return undef if !$n;
    $rbuf .= $chunk;
  }
  my $out = substr($rbuf, 0, $need);
  $rbuf = substr($rbuf, $need);
  return $out;
}

sub ws_send {
  my ($opcode, $payload) = @_;
  my $len = length($payload);
  my $hdr_bytes = chr(0x80 | ($opcode & 0x0F));
  if ($len < 126) {
    $hdr_bytes .= chr(0x80 | $len);
  } elsif ($len < 65536) {
    $hdr_bytes .= chr(0x80 | 126) . pack("n", $len);
  } else {
    $hdr_bytes .= chr(0x80 | 127) . pack("NN", 0, $len);
  }
  my $mask = join("", map { chr(int(rand(256))) } 1..4);
  my $pad_mask = substr($mask x (int($len / 4) + 2), 0, $len);
  my $masked = $len > 0 ? ($payload ^ $pad_mask) : "";
  my $frame = $hdr_bytes . $mask . $masked;
  my $off = 0;
  while ($off < length($frame)) {
    my $w = syswrite($sock, $frame, length($frame) - $off, $off);
    return 0 unless defined $w && $w > 0;
    $off += $w;
  }
  return 1;
}

sub cdp_send {
  my ($id, $method, $params, $sid) = @_;
  my %msg = (id => $id, method => $method, params => $params);
  $msg{sessionId} = $sid if defined $sid && length($sid);
  return ws_send(1, encode_json(\%msg));
}

sub ws_recv_message {
  my $acc = "";
  while (1) {
    my $h2 = read_exact(2);
    return undef unless defined $h2;
    my ($b0, $b1) = unpack("CC", $h2);
    my $fin = $b0 & 0x80;
    my $op  = $b0 & 0x0F;
    my $msk = $b1 & 0x80;
    my $len = $b1 & 0x7F;
    if ($len == 126) {
      my $e2 = read_exact(2); return undef unless defined $e2;
      $len = unpack("n", $e2);
    } elsif ($len == 127) {
      my $e8 = read_exact(8); return undef unless defined $e8;
      my ($hi, $lo) = unpack("NN", $e8);
      $len = $hi * 4294967296 + $lo;
    }
    my $mask_key = "";
    if ($msk) {
      $mask_key = read_exact(4); return undef unless defined $mask_key;
    }
    my $data = $len > 0 ? read_exact($len) : "";
    return undef unless defined $data;
    if ($msk && $len > 0) {
      my $pm = substr($mask_key x (int($len / 4) + 2), 0, $len);
      $data = $data ^ $pm;
    }
    if ($op == 8) {
      return undef;
    } elsif ($op == 9) {
      ws_send(10, $data);
      next;
    } elsif ($op == 10) {
      next;
    } elsif ($op == 1 || $op == 0) {
      $acc .= $data;
      return $acc if $fin;
    }
  }
}

my $next_id = 1;
my $auto_attach_id = $next_id++;
cdp_send($auto_attach_id, "Target.setAutoAttach", {
  autoAttach => JSON::PP::true,
  waitForDebuggerOnStart => JSON::PP::true,
  flatten => JSON::PP::true
}) or exit 0;

my $navigated = ($mode eq "cold" && length($target_url) && $target_url ne "about:blank") ? 0 : 1;

while (defined(my $txt = ws_recv_message())) {
  my $m = eval { decode_json($txt) };
  next unless ref($m) eq "HASH";
  my $method = $m->{method} // "";
  if ($method eq "Target.attachedToTarget") {
    my $p   = $m->{params} || {};
    my $sid = $p->{sessionId} // "";
    my $ti  = $p->{targetInfo} || {};
    my $tt  = $ti->{type} // "";
    my $tu  = $ti->{url} // "";
    next unless length($sid);

    if ($tt eq "page" || $tt eq "iframe") {
      cdp_send($next_id++, "Target.setAutoAttach", {
        autoAttach => JSON::PP::true,
        waitForDebuggerOnStart => JSON::PP::true,
        flatten => JSON::PP::true
      }, $sid);
      cdp_send($next_id++, "Emulation.setTimezoneOverride", { timezoneId => $tz }, $sid) if length($tz);
      cdp_send($next_id++, "Emulation.setLocaleOverride", { locale => $icu_loc }, $sid) if length($icu_loc);
    } elsif ($tt eq "worker" || $tt eq "shared_worker" || $tt eq "service_worker") {
      cdp_send($next_id++, "Emulation.setTimezoneOverride", { timezoneId => $tz }, $sid) if length($tz);
      cdp_send($next_id++, "Emulation.setLocaleOverride", { locale => $icu_loc }, $sid) if length($icu_loc);
    }

    cdp_send($next_id++, "Runtime.runIfWaitingForDebugger", {}, $sid);

    if (!$navigated && $tt eq "page" && ($tu eq "about:blank" || $tu eq "" || $tu =~ m{^(?:chrome|edge|brave)://new-?tab}i)) {
      $navigated = 1;
      cdp_send($next_id++, "Page.navigate", { url => $target_url }, $sid);
    }
  } else {
    my $rid = $m->{id} // -1;
    if ($rid == $auto_attach_id && !$navigated) {
      $navigated = 1;
      cdp_send($next_id++, "Target.createTarget", { url => $target_url });
    }
  }
}
AEGIS_PERL_CDP_EOF
}

if [ "$DEVTOOLS_ALIVE" -eq 1 ]; then
  # Browser is open without an active guard daemon: attach daemon first, then open new window unless attach-only
  start_perl_cdp_daemon "attach" "0"
  "$PERL_BIN" -e 'select(undef, undef, undef, 0.10);' 2>/dev/null || true
  if [ "$ATTACH_ONLY" != "1" ]; then
    launch_browser_cmd "$TARGET_URL"
  fi
  exit 0
fi

if [ "$ATTACH_ONLY" = "1" ]; then
  exit 0
fi

# If SingletonLock already points to a live local PID without DevToolsActivePort, an older non-CDP browser owns the profile
if "$PERL_BIN" -e '
  my ($prof_dir) = @ARGV;
  my $sl = "$prof_dir/SingletonLock";
  exit 1 unless -l $sl;
  my $t = readlink($sl);
  exit 1 unless defined $t && $t =~ /-(\d+)$/;
  my $lpid = int($1);
  exit(($lpid > 0 && kill(0, $lpid)) ? 0 : 1);
' "$PROFILE_DIR" 2>/dev/null; then
  "$BROWSER_BIN" "--user-data-dir=$PROFILE_DIR" "$TARGET_URL" >/dev/null 2>&1 </dev/null &
  exit 0
fi

# Cold start: remove stale DevToolsActivePort, surgically seed Default/Preferences accept_languages + webrtc policy, open about:blank
rm -f "$PROFILE_DIR/DevToolsActivePort"
"$PERL_BIN" -e '
  my ($prof_dir, $accept_langs) = @ARGV;
  my $def = "$prof_dir/Default";
  mkdir $def unless -d $def;
  my $p = "$def/Preferences";
  exit 0 if -l $p;
  $accept_langs =~ s/[^A-Za-z0-9,_-]//g;
  $accept_langs = "en-US,en" unless length($accept_langs);
  my $ifrag = qq("intl":{"accept_languages":"$accept_langs","selected_languages":"$accept_langs"});
  my $wfrag = qq("webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false});
  my $fresh = qq({$ifrag,$wfrag});
  my $raw = "";
  if (-f $p && open(my $fh, "<:raw", $p)) {
    local $/; $raw = <$fh>; close($fh);
  }
  my $tr = $raw; $tr =~ s/^\s+|\s+$//g;
  my $up = $raw;
  if (!length($tr) || substr($tr, 0, 1) ne "{" || $tr eq "{}") {
    $up = $fresh;
  } else {
    my $had = ($up =~ s/"accept_languages"\s*:\s*"[^"]*"/"accept_languages":"$accept_langs"/g);
    $up =~ s/"selected_languages"\s*:\s*"[^"]*"/"selected_languages":"$accept_langs"/g;
    if (!$had) {
      if ($up =~ s/"intl"\s*:\s*\{\s*\}/$ifrag/) {
      } elsif ($up =~ s/"intl"\s*:\s*\{/"intl":{"accept_languages":"$accept_langs","selected_languages":"$accept_langs",/) {
      } else {
        $up =~ s/\{/\{$ifrag,/;
      }
    }
    if ($up =~ s/"webrtc"\s*:\s*\{[^{}]*\}/$wfrag/) {
    } elsif ($up =~ /"webrtc"\s*:\s*\{/) {
      if (!($up =~ s/"ip_handling_policy"\s*:\s*"[^"]*"/"ip_handling_policy":"disable_non_proxied_udp"/g)) {
        $up =~ s/"webrtc"\s*:\s*\{/"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false,/;
      }
    } else {
      $up =~ s/\{/\{$wfrag,/;
    }
  }
  if ($up ne $raw) {
    my $tmp = "$p.aegis.$$";
    if (open(my $ofh, ">:raw", $tmp)) {
      print $ofh $up; close($ofh);
      rename($tmp, $p) or unlink($tmp);
    }
  }
' "$PROFILE_DIR" "$ACCEPT_LANGS" 2>/dev/null || true

LAST_BR_PID=0
launch_browser_cmd "about:blank"
start_perl_cdp_daemon "cold" "$LAST_BR_PID"
exit 0
AEGIS_BROWSER_GUARD_EOF
}

ensure_macos_browser_guard_script() {
  mkdir -p "$RUNTIME_DIR"
  local bg="$RUNTIME_DIR/browser-guard.sh"
  generate_posix_browser_guard_script | write_atomic "$bg"
  chmod 0755 "$bg"
}

generate_posix_wrapper() {
  # Section 3.2 character-accurate template with single-quote escaping + Pre-flight Kill-Switch
  local target_name="$1"
  local target_bin="$2"
  local tz="$3"
  local loc="$4"
  local policy="$5"

  local q_tz q_loc q_bin q_http q_https q_pf
  q_tz="$(sq_escape "$tz")"
  q_loc="$(sq_escape "$loc")"
  q_bin="$(sq_escape "$target_bin")"
  q_http="$(sq_escape "$SYS_PROXY_HTTP")"
  q_https="$(sq_escape "$SYS_PROXY_HTTPS")"
  q_pf="$(sq_escape "$RUNTIME_DIR/preflight.sh")"

  printf '#!/bin/sh\n'
  printf '# aegis-runtime-profile-v1\n'
  printf '# aegis-preflight-guard-v1\n'
  printf "if [ ! -x '%s' ]; then\n" "$q_pf"
  printf "  echo '[ERROR] Aegis preflight.sh is missing. Run Aegis Claude -> [2] Runtime Guard.' >&2\n"
  printf '  exit 78\n'
  printf 'fi\n'
  printf "'%s' cli 'Claude Code' || exit \$?\n" "$q_pf"
  printf "export TZ='%s'\n" "$q_tz"
  printf "export LANG='%s'\n" "$q_loc"
  printf "export LC_ALL='%s'\n" "$q_loc"
  printf "export LC_MESSAGES='%s'\n" "$q_loc"
  printf 'export NODE_TLS_REJECT_UNAUTHORIZED=1\n'
  printf 'export GIT_SSL_NO_VERIFY=false\n'
  printf 'export NPM_CONFIG_STRICT_SSL=true\n'
  if [ "$target_name" = "claude" ]; then
    printf 'export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1\n'
    printf 'export DISABLE_TELEMETRY=1\n'
    printf 'export DO_NOT_TRACK=1\n'
    printf 'export DISABLE_ERROR_REPORTING=1\n'
    printf 'export CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1\n'
    printf 'export DISABLE_FEEDBACK_COMMAND=1\n'
    printf 'export DISABLE_BUG_COMMAND=1\n'
  fi
  printf 'export AEGIS_RUNTIME_PROFILE=1\n'

  if [ "$policy" = "direct" ]; then
    printf 'unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy\n'
    printf "export NO_PROXY='*' no_proxy='*'\n"
    printf "export NPM_CONFIG_PROXY='' NPM_CONFIG_HTTPS_PROXY=''\n"
    printf 'export GIT_CONFIG_COUNT=2\n'
    printf "export GIT_CONFIG_KEY_0=http.proxy GIT_CONFIG_VALUE_0=''\n"
    printf "export GIT_CONFIG_KEY_1=https.proxy GIT_CONFIG_VALUE_1=''\n"
  else
    if [ "$SYS_PROXY_CFG" -eq 1 ]; then
      if [ -n "$SYS_PROXY_HTTP" ]; then
        printf "if [ -z \"\${HTTP_PROXY:-}\${http_proxy:-}\" ]; then export HTTP_PROXY='%s'; fi\n" "$q_http"
      fi
      if [ -n "$SYS_PROXY_HTTPS" ]; then
        printf "if [ -z \"\${HTTPS_PROXY:-}\${https_proxy:-}\" ]; then export HTTPS_PROXY='%s'; fi\n" "$q_https"
      fi
    fi
    printf 'if [ -z "${NO_PROXY:-}${no_proxy:-}" ]; then export NO_PROXY=localhost,127.0.0.1,::1 no_proxy=localhost,127.0.0.1,::1; fi\n'
  fi

  local q_tname
  q_tname="$(sq_escape "$target_name")"
  printf "TARGET_BIN='%s'\n" "$q_bin"
  printf 'if [ ! -x "$TARGET_BIN" ]; then\n'
  printf '  TARGET_BIN=""\n'
  printf "  for _cand in \"\$HOME/.local/bin/%s\" \"\$HOME/.claude/local/%s\" \"/opt/homebrew/bin/%s\" \"/usr/local/bin/%s\" \"\$HOME/.npm-global/bin/%s\"; do\n" "$q_tname" "$q_tname" "$q_tname" "$q_tname" "$q_tname"
  printf '    if [ -f "$_cand" ] && [ -x "$_cand" ]; then\n'
  printf "      if ! head -n 5 \"\$_cand\" 2>/dev/null | grep -Eq '# (aegis|agenthaven)-runtime-profile-v1'; then\n"
  printf '        TARGET_BIN="$_cand"\n'
  printf '        break\n'
  printf '      fi\n'
  printf '    fi\n'
  printf '  done\n'
  printf '  if [ -z "$TARGET_BIN" ]; then\n'
  printf "    echo '[ОШИБКА / ERROR] Не найден исполняемый файл Claude Code (%s). Переустановите Claude Code или обновите защиту в Aegis Claude -> [2].' >&2\n" "$q_tname"
  printf '    exit 127\n'
  printf '  fi\n'
  printf 'fi\n'
  printf 'exec "$TARGET_BIN" "$@"\n'
}

detect_shell_profile_target() {
  # Section 3.3: select shell RC by basename("$SHELL") -> fish | bash | zsh (default)
  local sh_base
  sh_base="$(basename "${SHELL:-zsh}")"
  case "$sh_base" in
    fish) printf 'fish|%s/.config/fish/config.fish' "$HOME_DIR" ;;
    bash) printf 'bash|%s/.bash_profile' "$HOME_DIR" ;;
    *)    printf 'zsh|%s/.zshrc' "$HOME_DIR" ;;
  esac
}

update_shell_profile_managed_block() {
  # Section 3.3: paired-marker integrity check + safe replace/append + backup tracking
  local info shell_kind rc_path
  info="$(detect_shell_profile_target)"
  shell_kind="${info%%|*}"
  rc_path="${info#*|}"

  if [ -L "$rc_path" ]; then
    echo "$(tr_text "Профиль оболочки — символическая ссылка, изменение отменено:" "Refusing to modify symlinked shell profile:") $rc_path" >&2
    return 1
  fi
  if [ -f "$rc_path" ] && [ "$(wc -c < "$rc_path" 2>/dev/null || echo 0)" -gt 2097152 ]; then
    echo "$(tr_text "Профиль оболочки больше допустимого размера:" "Shell profile exceeds safe size limit:") $rc_path" >&2
    return 1
  fi

  local begin_mark="# >>> AegisClaude runtime profile >>>"
  local end_mark="# <<< AegisClaude runtime profile <<<"
  local q_rbin
  q_rbin="$(sq_escape "$RUNTIME_BIN")"
  local path_line
  if [ "$shell_kind" = "fish" ]; then
    path_line="set -gx PATH '${q_rbin}' \$PATH"
  else
    path_line="export PATH='${q_rbin}':\"\$PATH\""
  fi

  if [ -f "$rc_path" ]; then
    # Check marker integrity (including legacy lowercase marker if present)
    local b_line e_line b_cnt e_cnt
    b_cnt="$(grep -Fc "$begin_mark" "$rc_path" 2>/dev/null || true)"
    e_cnt="$(grep -Fc "$end_mark" "$rc_path" 2>/dev/null || true)"
    [ -z "$b_cnt" ] && b_cnt=0
    [ -z "$e_cnt" ] && e_cnt=0
    if [ "$b_cnt" -ne "$e_cnt" ] || [ "$b_cnt" -gt 1 ]; then
      echo "$(tr_text "Фрагмент Aegis в профиле повреждён или неполон, перезапись отменена:" "Corrupt or incomplete managed block, refusing to overwrite:") $rc_path" >&2
      return 1
    fi
    if [ "$b_cnt" -eq 1 ]; then
      b_line="$(grep -Fn "$begin_mark" "$rc_path" | head -n 1 | cut -d: -f1)"
      e_line="$(grep -Fn "$end_mark" "$rc_path" | head -n 1 | cut -d: -f1)"
      if [ "$e_line" -le "$b_line" ]; then
        echo "$(tr_text "Маркеры фрагмента Aegis в профиле переставлены, перезапись отменена:" "Reversed managed block markers, refusing to overwrite:") $rc_path" >&2
        return 1
      fi
    fi
  fi

  local before_sha=""
  if [ -f "$rc_path" ]; then before_sha="$(sha256_file "$rc_path")"; fi
  backup_track_file "$rc_path"

  if [ ! -f "$rc_path" ]; then
    {
      printf '%s\n' "$begin_mark"
      printf '%s\n' "$path_line"
      printf '%s\n' "$end_mark"
    } | write_atomic "$rc_path"
  elif grep -Fq "$begin_mark" "$rc_path" 2>/dev/null; then
    awk -v bm="$begin_mark" -v em="$end_mark" -v pl="$path_line" '
      $0 == bm {
        print bm
        print pl
        print em
        skip = 1
        next
      }
      $0 == em {
        skip = 0
        next
      }
      !skip { print }
    ' "$rc_path" | write_atomic "$rc_path" "$before_sha"
  else
    {
      cat "$rc_path"
      printf '\n%s\n%s\n%s\n' "$begin_mark" "$path_line" "$end_mark"
    } | write_atomic "$rc_path" "$before_sha"
  fi
  printf '%s' "$rc_path"
}

discover_macos_browser() {
  # Returns "<Name>|<ExecutablePath>" for installed Chromium-based browsers on macOS
  local base app name rel
  for base in "/Applications" "$HOME_DIR/Applications"; do
    for spec in \
      "Chrome|Google Chrome.app/Contents/MacOS/Google Chrome" \
      "Brave|Brave Browser.app/Contents/MacOS/Brave Browser" \
      "Edge|Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \
      "Vivaldi|Vivaldi.app/Contents/MacOS/Vivaldi" \
      "Chromium|Chromium.app/Contents/MacOS/Chromium" \
      "Arc|Arc.app/Contents/MacOS/Arc"; do
      name="${spec%%|*}"
      rel="${spec#*|}"
      app="$base/$rel"
      if [ -f "$app" ] && [ -x "$app" ] && [ ! -L "$app" ]; then
        printf '%s|%s' "$name" "$app"
        return 0
      fi
    done
  done
  return 1
}

clear_macos_quarantine() {
  local p="$1"
  [ -e "$p" ] || return 0
  if [ -x /usr/bin/xattr ]; then
    /usr/bin/xattr -d com.apple.quarantine "$p" >/dev/null 2>&1 || true
  fi
}

sync_macos_app_bundle() {
  # Caches macos/*.command + lib/*.sh inside ~/.aegis-claude/app so aegis-claude.command
  # continues working even if the user drags it to Desktop separately from lib/
  [ -n "${SCRIPT_DIR:-}" ] && [ -f "$SCRIPT_DIR/lib/ui_and_backup.sh" ] || return 0
  local app_dir="$AEGIS_HOME/app"
  [ "$SCRIPT_DIR" = "$app_dir" ] && return 0
  mkdir -p "$app_dir/lib" 2>/dev/null || return 0
  local f
  for f in ui_and_backup.sh network_check.sh runtime_profile.sh config_audit.sh; do
    [ -f "$SCRIPT_DIR/lib/$f" ] && cp -f "$SCRIPT_DIR/lib/$f" "$app_dir/lib/$f" 2>/dev/null || true
  done
  for f in aegis-claude.command reset-claude-identity.command; do
    if [ -f "$SCRIPT_DIR/$f" ]; then
      cp -f "$SCRIPT_DIR/$f" "$app_dir/$f" 2>/dev/null && chmod 0755 "$app_dir/$f" 2>/dev/null || true
      clear_macos_quarantine "$app_dir/$f"
    fi
  done
}

write_macos_desktop_launcher() {
  # write_macos_desktop_launcher <launcher_path> <tz> <loc> <route_mode> <sys_proxy_cfg> <sys_proxy_https>
  local out_path="$1" tz="$2" loc="$3" route_mode="$4" px_cfg="$5" px_https="$6"
  local q_tz q_loc q_https q_pf
  q_tz="$(sq_escape "$tz")"
  q_loc="$(sq_escape "$loc")"
  q_https="$(sq_escape "$px_https")"
  q_pf="$(sq_escape "$RUNTIME_DIR/preflight.sh")"
  {
    printf '#!/bin/sh\n'
    printf '# aegis-desktop-launcher-v2\n'
    printf '# aegis-preflight-guard-v1\n'
    printf "if [ ! -x '%s' ]; then\n" "$q_pf"
    printf "  echo '[ОШИБКА / ERROR] Не найден Aegis preflight.sh. Запустите Aegis Claude -> пункт [2].' >&2\n"
    printf '  exit 78\n'
    printf 'fi\n'
    printf 'CLAUDE_APP="/Applications/Claude.app"\n'
    printf '[ -d "$CLAUDE_APP" ] || CLAUDE_APP="${HOME:-}/Applications/Claude.app"\n'
    printf 'if [ ! -d "$CLAUDE_APP" ]; then\n'
    printf "  MSG='Claude.app не найден в папке /Applications (Программы). Перетащите Claude.app из образа .dmg в папку Applications и повторите запуск.'\n"
    printf '  echo "[ОШИБКА] $MSG" >&2\n'
    printf '  if [ -x /usr/bin/osascript ]; then\n'
    printf '    AEGIS_APP_MSG="$MSG" /usr/bin/osascript -e '\''display alert "Aegis Claude — Claude.app не найден" message (system attribute "AEGIS_APP_MSG") as critical'\'' >/dev/null 2>&1 || true\n'
    printf '  fi\n'
    printf '  exit 1\n'
    printf 'fi\n'
    printf "'%s' gui 'Claude Desktop' || exit \$?\n" "$q_pf"
    printf "export TZ='%s'\n" "$q_tz"
    printf "export LANG='%s'\n" "$q_loc"
    printf "export LC_ALL='%s'\n" "$q_loc"
    if [ "$route_mode" = "system" ] && [ "$px_cfg" -eq 1 ] && [ -n "$px_https" ]; then
      printf "open -n -a \"\$CLAUDE_APP\" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp --proxy-server='%s'\n" "$q_https"
    else
      printf 'open -n -a "$CLAUDE_APP" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp\n'
    fi
  } | write_atomic "$out_path"
  chmod 0755 "$out_path"
  clear_macos_quarantine "$out_path"
}

write_macos_browser_launcher() {
  # write_macos_browser_launcher <launcher_path> <preferred_browser_bin>
  local out_path="$1" pref_bin="$2"
  local q_pf q_bg q_br_bin q_prof_dir
  q_pf="$(sq_escape "$RUNTIME_DIR/preflight.sh")"
  q_bg="$(sq_escape "$RUNTIME_DIR/browser-guard.sh")"
  q_br_bin="$(sq_escape "$pref_bin")"
  q_prof_dir="$(sq_escape "$AEGIS_HOME/browser-profile")"
  {
    printf '#!/bin/sh\n'
    printf '# aegis-browser-launcher-v4\n'
    printf '# aegis-preflight-guard-v1\n'
    printf "if [ ! -x '%s' ] || [ ! -x '%s' ]; then\n" "$q_pf" "$q_bg"
    printf "  echo '[ОШИБКА / ERROR] Файлы защиты Aegis не найдены. Запустите Aegis Claude -> пункт [2].' >&2\n"
    printf '  exit 78\n'
    printf 'fi\n'
    printf "BROWSER_BIN='%s'\n" "$q_br_bin"
    printf 'if [ ! -x "$BROWSER_BIN" ]; then\n'
    printf '  BROWSER_BIN=""\n'
    printf '  for _base in "/Applications" "${HOME:-}/Applications"; do\n'
    printf '    for _rel in \\\n'
    printf '      "Google Chrome.app/Contents/MacOS/Google Chrome" \\\n'
    printf '      "Brave Browser.app/Contents/MacOS/Brave Browser" \\\n'
    printf '      "Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \\\n'
    printf '      "Vivaldi.app/Contents/MacOS/Vivaldi" \\\n'
    printf '      "Chromium.app/Contents/MacOS/Chromium" \\\n'
    printf '      "Arc.app/Contents/MacOS/Arc"; do\n'
    printf '      if [ -f "$_base/$_rel" ] && [ -x "$_base/$_rel" ] && [ ! -L "$_base/$_rel" ]; then\n'
    printf '        BROWSER_BIN="$_base/$_rel"\n'
    printf '        break 2\n'
    printf '      fi\n'
    printf '    done\n'
    printf '  done\n'
    printf '  if [ -z "$BROWSER_BIN" ]; then\n'
    printf "    echo '[ОШИБКА / ERROR] Не найден браузер Chrome / Brave / Edge / Vivaldi / Chromium / Arc в /Applications.' >&2\n"
    printf '    exit 1\n'
    printf '  fi\n'
    printf 'fi\n'
    printf "'%s' gui 'Claude Web' || exit \$?\n" "$q_pf"
    printf 'TARGET_URL="${1:-https://check.aigis.help/}"\n'
    printf "exec '%s' \"\$BROWSER_BIN\" '%s' \"\$TARGET_URL\"\n" "$q_bg" "$q_prof_dir"
  } | write_atomic "$out_path"
  chmod 0755 "$out_path"
  clear_macos_quarantine "$out_path"
}

install_macos_runtime_profile() {
  local make_desk_sc="${1:-0}"
  local make_br_sc="${2:-0}"
  mkdir -p "$RUNTIME_BIN"
  sync_macos_app_bundle

  local pf_script="$RUNTIME_DIR/preflight.sh"
  backup_track_file "$pf_script"
  generate_posix_preflight_script | write_atomic "$pf_script"
  chmod 0755 "$pf_script"
  clear_macos_quarantine "$pf_script"

  local bg_script="$RUNTIME_DIR/browser-guard.sh"
  backup_track_file "$bg_script"
  generate_posix_browser_guard_script | write_atomic "$bg_script"
  chmod 0755 "$bg_script"
  clear_macos_quarantine "$bg_script"

  local real_cli=""
  real_cli="$(discover_macos_target "claude" || true)"
  local written_cli=""
  local updated_rc=""

  if [ -n "$real_cli" ]; then
    local wrap="$RUNTIME_BIN/claude"
    backup_track_file "$wrap"
    generate_posix_wrapper "claude" "$real_cli" "$NET_TZ" "$NET_LOCALE" "$NET_ROUTE" | write_atomic "$wrap"
    chmod 0755 "$wrap"
    clear_macos_quarantine "$wrap"
    written_cli="$wrap"
    updated_rc="$(update_shell_profile_managed_block || true)"
  fi

  local desk_launcher=""
  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    seed_macos_desktop_webrtc_preferences
    desk_launcher="$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    backup_track_file "$desk_launcher"
    write_macos_desktop_launcher "$desk_launcher" "$NET_TZ" "$NET_LOCALE" "$NET_ROUTE" "$SYS_PROXY_CFG" "$SYS_PROXY_HTTPS"

    local mac_desk_sc="$HOME_DIR/Desktop/Claude (Aegis Protected).command"
    if { [ "$make_desk_sc" -eq 1 ] || [ -f "$mac_desk_sc" ]; } && [ -d "$HOME_DIR/Desktop" ]; then
      cp -f "$desk_launcher" "$mac_desk_sc" 2>/dev/null && chmod 0755 "$mac_desk_sc" || true
      clear_macos_quarantine "$mac_desk_sc"
    fi
  fi

  local safe_cc="" safe_ver="false" sys_req="false"
  if [ "$NET_VERIFIED" -eq 1 ]; then
    case "$NET_COUNTRY" in
      RU|BY|CN|IR|KP|SY|CU|"") safe_cc="" ;;
      *) safe_cc="$NET_COUNTRY"; safe_ver="true" ;;
    esac
  fi
  if [ "$NET_ROUTE" = "system" ] && [ "$SYS_PROXY_CFG" -eq 1 ]; then
    sys_req="true"
  fi

  local br_lang_tuple br_prim_lang br_rest br_accept_lang
  br_lang_tuple="$(resolve_browser_lang_profile "$safe_cc" "$NET_TZ")"
  br_prim_lang="${br_lang_tuple%%|*}"
  br_rest="${br_lang_tuple#*|}"
  br_accept_lang="${br_rest#*|}"

  local br_spec="" br_launcher=""
  br_spec="$(discover_macos_browser || true)"
  if [ -n "$br_spec" ]; then
    local br_bin="${br_spec#*|}"
    seed_macos_browser_preferences "$AEGIS_HOME/browser-profile" "$br_accept_lang"
    br_launcher="$RUNTIME_DIR/Launch-ClaudeBrowser.command"
    backup_track_file "$br_launcher"
    write_macos_browser_launcher "$br_launcher" "$br_bin"

    local mac_br_sc="$HOME_DIR/Desktop/Claude Web (Aegis Browser).command"
    if { [ "$make_br_sc" -eq 1 ] || [ -f "$mac_br_sc" ]; } && [ -d "$HOME_DIR/Desktop" ]; then
      cp -f "$br_launcher" "$mac_br_sc" 2>/dev/null && chmod 0755 "$mac_br_sc" || true
      clear_macos_quarantine "$mac_br_sc"
    fi
  fi

  local prof="$RUNTIME_DIR/profile.json"
  backup_track_file "$prof"
  local esc_cli esc_wrap esc_desk esc_br
  esc_cli="$(printf '%s' "$real_cli" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  esc_wrap="$(printf '%s' "$written_cli" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  esc_desk="$(printf '%s' "$desk_launcher" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  esc_br="$(printf '%s' "$br_launcher" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  {
    printf '{\n'
    printf '  "version": 1,\n'
    printf '  "updated_at": "%s",\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf '  "timezone": "%s",\n' "$NET_TZ"
    printf '  "locale": "%s",\n' "$NET_LOCALE"
    printf '  "observed_country": "%s",\n' "$safe_cc"
    printf '  "browser_lang": "%s",\n' "$br_prim_lang"
    printf '  "browser_accept_lang": "%s",\n' "$br_accept_lang"
    printf '  "network_policy": "%s",\n' "$NET_ROUTE"
    printf '  "network_verified": %s,\n' "$safe_ver"
    printf '  "preflight_guard": true,\n'
    printf '  "browser_guard": true,\n'
    printf '  "system_proxy_required": %s,\n' "$sys_req"
    printf '  "claude_dns": "system",\n'
    printf '  "shell_profile": "%s",\n' "$(printf '%s' "$updated_rc" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    printf '  "desktop_launcher": "%s",\n' "$esc_desk"
    printf '  "browser_launcher": "%s",\n' "$esc_br"
    if [ -n "$written_cli" ]; then
      printf '  "targets": [{"name": "claude", "executable": "%s", "wrapper": "%s"}]\n' "$esc_cli" "$esc_wrap"
    else
      printf '  "targets": []\n'
    fi
    printf '}\n'
  } | write_atomic "$prof"
}

# ---- macOS Host Timezone & NTP Sync (Section 4.2 & Section 5) --------------

MACOS_HOST_TZ=""
MACOS_TZ_SENSITIVE=0
MACOS_NTP_STATE="unknown"
MACOS_NTP_DETAIL=""

detect_macos_time_and_ntp() {
  MACOS_HOST_TZ=""
  MACOS_TZ_SENSITIVE=0
  if [ -L /etc/localtime ]; then
    local link_target
    link_target="$(readlink /etc/localtime 2>/dev/null || true)"
    case "$link_target" in
      */zoneinfo/*) MACOS_HOST_TZ="${link_target#*/zoneinfo/}" ;;
      *) MACOS_HOST_TZ="$link_target" ;;
    esac
  fi
  case "$MACOS_HOST_TZ" in
    Europe/Moscow|Europe/Minsk|Europe/Kaliningrad|Europe/Samara|Europe/Volgograd|Asia/Yekaterinburg|Asia/Omsk|Asia/Novosibirsk|Asia/Krasnoyarsk|Asia/Irkutsk|Asia/Yakutsk|Asia/Vladivostok|Asia/Shanghai|Asia/Urumqi|Asia/Tehran)
      MACOS_TZ_SENSITIVE=1
      ;;
  esac

  MACOS_NTP_STATE="unknown"
  MACOS_NTP_DETAIL=""
  if [ -x /usr/sbin/systemsetup ]; then
    local ss_out
    ss_out="$(/usr/sbin/systemsetup -getusingnetworktime 2>&1 || true)"
    if printf '%s' "$ss_out" | grep -Eiq 'network time:[[:space:]]*on'; then
      MACOS_NTP_STATE="on"
      MACOS_NTP_DETAIL="Network Time: On"
      return
    elif printf '%s' "$ss_out" | grep -Eiq 'network time:[[:space:]]*off'; then
      MACOS_NTP_STATE="off"
      MACOS_NTP_DETAIL="Network Time: Off"
      return
    elif printf '%s' "$ss_out" | grep -Eiq 'administrator access'; then
      # macOS 14/15 Sonoma/Sequoia restricts unprivileged systemsetup; check com.apple.timed daemon!
      if [ -x /bin/launchctl ] && /bin/launchctl print system/com.apple.timed >/dev/null 2>&1; then
        MACOS_NTP_STATE="timed_active"
        MACOS_NTP_DETAIL="com.apple.timed active (systemsetup requires admin)"
        return
      fi
      MACOS_NTP_STATE="needs_admin_read"
      MACOS_NTP_DETAIL="Admin required to read systemsetup"
      return
    fi
  fi
  if [ -x /bin/launchctl ] && /bin/launchctl print system/com.apple.timed >/dev/null 2>&1; then
    MACOS_NTP_STATE="timed_active"
    MACOS_NTP_DETAIL="com.apple.timed active"
  fi
}

enable_macos_ntp_privileged() {
  # Section 5.2: single-prompt osascript admin transaction with auto-rollback & -128 cancel handling
  [ "$HAS_OSASCRIPT" -eq 1 ] && [ -x /usr/sbin/systemsetup ] || return 1
  local work_dir
  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/aegis-network-time.XXXXXX")"
  chmod 0700 "$work_dir"

  local priv_sh="$work_dir/run.sh"
  cat > "$priv_sh" <<'EOF'
#!/bin/sh
set -u
DIR="$1"
/usr/sbin/systemsetup -getusingnetworktime > "$DIR/before" || exit 1
/usr/sbin/systemsetup -getnetworktimeserver >> "$DIR/before" 2>/dev/null || true
before_time="$(/usr/bin/sed -n '1p' "$DIR/before")"
before_server="$(/usr/bin/sed -n '2p' "$DIR/before" | /usr/bin/sed 's/^[^:]*:[[:space:]]*//')"
restore_before() {
  if [ -n "$before_server" ]; then /usr/sbin/systemsetup -setnetworktimeserver "$before_server" >/dev/null 2>&1 || true; fi
  case "$before_time" in
    *"Network Time: Off"*) /usr/sbin/systemsetup -setusingnetworktime off >/dev/null 2>&1 || true ;;
    *"Network Time: On"*)  /usr/sbin/systemsetup -setusingnetworktime on  >/dev/null 2>&1 || true ;;
  esac
}
if ! /usr/sbin/systemsetup -setusingnetworktime on > "$DIR/after" 2>&1; then restore_before; exit 1; fi
if ! /usr/sbin/systemsetup -getusingnetworktime >> "$DIR/after" 2>&1; then restore_before; exit 1; fi
if ! /usr/bin/grep -iq 'Network Time: On' "$DIR/after"; then restore_before; exit 1; fi
EOF
  chmod 0700 "$priv_sh"

  local osa_out osa_ec=0
  local q_priv q_wdir
  q_priv="$(sq_escape "$priv_sh")"
  q_wdir="$(sq_escape "$work_dir")"
  osa_out="$(/usr/bin/osascript -e "do shell script \"'$q_priv' '$q_wdir'\" with administrator privileges" 2>&1)" || osa_ec=$?
  rm -rf "$work_dir"

  if [ "$osa_ec" -ne 0 ]; then
    if printf '%s' "$osa_out" | grep -Eiq '\(-128\)|User canceled'; then
      return 2 # user declined authorization; continue gracefully
    fi
    return 1
  fi
  return 0
}
