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
    printf 'export DISABLE_ERROR_REPORTING=1\n'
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

  printf "exec '%s' \"\$@\"\n" "$q_bin"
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

install_macos_runtime_profile() {
  local make_desk_sc="${1:-0}"
  local make_br_sc="${2:-0}"
  mkdir -p "$RUNTIME_BIN"
  local pf_script="$RUNTIME_DIR/preflight.sh"
  backup_track_file "$pf_script"
  generate_posix_preflight_script | write_atomic "$pf_script"
  chmod 0755 "$pf_script"

  local real_cli=""
  real_cli="$(discover_macos_target "claude" || true)"
  local written_cli=""
  local updated_rc=""

  if [ -n "$real_cli" ]; then
    local wrap="$RUNTIME_BIN/claude"
    backup_track_file "$wrap"
    generate_posix_wrapper "claude" "$real_cli" "$NET_TZ" "$NET_LOCALE" "$NET_ROUTE" | write_atomic "$wrap"
    chmod 0755 "$wrap"
    written_cli="$wrap"
    updated_rc="$(update_shell_profile_managed_block || true)"
  fi

  local q_tz q_loc q_https q_pf
  q_tz="$(sq_escape "$NET_TZ")"
  q_loc="$(sq_escape "$NET_LOCALE")"
  q_https="$(sq_escape "$SYS_PROXY_HTTPS")"
  q_pf="$(sq_escape "$RUNTIME_DIR/preflight.sh")"

  local desk_launcher=""
  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    desk_launcher="$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    backup_track_file "$desk_launcher"
    {
      printf '#!/bin/sh\n'
      printf '# aegis-desktop-launcher-v1\n'
      printf '# aegis-preflight-guard-v1\n'
      printf "if [ ! -x '%s' ]; then\n" "$q_pf"
      printf "  echo '[ERROR] Aegis preflight.sh missing. Re-run Aegis Claude [2].' >&2\n"
      printf '  exit 78\n'
      printf 'fi\n'
      printf "'%s' gui 'Claude Desktop' || exit \$?\n" "$q_pf"
      printf "export TZ='%s'\n" "$q_tz"
      printf "export LANG='%s'\n" "$q_loc"
      printf "export LC_ALL='%s'\n" "$q_loc"
      if [ "$NET_ROUTE" = "system" ] && [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$SYS_PROXY_HTTPS" ]; then
        printf "open -n -a 'Claude' --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp --proxy-server='%s'\n" "$q_https"
      else
        printf "open -n -a 'Claude' --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp\n"
      fi
    } | write_atomic "$desk_launcher"
    chmod 0755 "$desk_launcher"

    if [ "$make_desk_sc" -eq 1 ] && [ -d "$HOME_DIR/Desktop" ]; then
      local mac_desk_sc="$HOME_DIR/Desktop/Claude (Aegis Protected).command"
      cp -f "$desk_launcher" "$mac_desk_sc" 2>/dev/null && chmod 0755 "$mac_desk_sc" || true
    fi
  fi

  local br_spec="" br_launcher=""
  br_spec="$(discover_macos_browser || true)"
  if [ -n "$br_spec" ]; then
    local br_bin="${br_spec#*|}"
    local q_br_bin q_prof_dir
    q_br_bin="$(sq_escape "$br_bin")"
    q_prof_dir="$(sq_escape "$AEGIS_HOME/browser-profile")"
    br_launcher="$RUNTIME_DIR/Launch-ClaudeBrowser.command"
    backup_track_file "$br_launcher"
    {
      printf '#!/bin/sh\n'
      printf '# aegis-browser-launcher-v1\n'
      printf '# aegis-preflight-guard-v1\n'
      printf "if [ ! -x '%s' ]; then\n" "$q_pf"
      printf "  echo '[ERROR] Aegis preflight.sh missing. Re-run Aegis Claude [2].' >&2\n"
      printf '  exit 78\n'
      printf 'fi\n'
      printf "'%s' gui 'Claude Web' || exit \$?\n" "$q_pf"
      printf "export TZ='%s'\n" "$q_tz"
      printf "export LANG='%s'\n" "$q_loc"
      printf "export LC_ALL='%s'\n" "$q_loc"
      printf "mkdir -p '%s'\n" "$q_prof_dir"
      printf 'TARGET_URL="${1:-https://claude.ai}"\n'
      if [ "$NET_ROUTE" = "system" ] && [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$SYS_PROXY_HTTPS" ]; then
        printf "'%s' --user-data-dir='%s' --no-first-run --no-default-browser-check --lang=en-US --force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check --proxy-server='%s' --proxy-bypass-list='localhost,127.0.0.1,::1' \"\$TARGET_URL\" >/dev/null 2>&1 &\n" "$q_br_bin" "$q_prof_dir" "$q_https"
      else
        printf "'%s' --user-data-dir='%s' --no-first-run --no-default-browser-check --lang=en-US --force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check \"\$TARGET_URL\" >/dev/null 2>&1 &\n" "$q_br_bin" "$q_prof_dir"
      fi
    } | write_atomic "$br_launcher"
    chmod 0755 "$br_launcher"

    if [ "$make_br_sc" -eq 1 ] && [ -d "$HOME_DIR/Desktop" ]; then
      local mac_br_sc="$HOME_DIR/Desktop/Claude Web (Aegis Browser).command"
      cp -f "$br_launcher" "$mac_br_sc" 2>/dev/null && chmod 0755 "$mac_br_sc" || true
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
    printf '  "network_policy": "%s",\n' "$NET_ROUTE"
    printf '  "network_verified": %s,\n' "$safe_ver"
    printf '  "preflight_guard": true,\n'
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
