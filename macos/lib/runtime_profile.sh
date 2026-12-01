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

generate_posix_wrapper() {
  # Section 3.2 character-accurate template with single-quote escaping
  local target_name="$1"
  local target_bin="$2"
  local tz="$3"
  local loc="$4"
  local policy="$5"

  local q_tz q_loc q_bin q_http q_https
  q_tz="$(sq_escape "$tz")"
  q_loc="$(sq_escape "$loc")"
  q_bin="$(sq_escape "$target_bin")"
  q_http="$(sq_escape "$SYS_PROXY_HTTP")"
  q_https="$(sq_escape "$SYS_PROXY_HTTPS")"

  printf '#!/bin/sh\n'
  printf '# aegis-runtime-profile-v1\n'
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

  local q_tz q_loc q_https
  q_tz="$(sq_escape "$NET_TZ")"
  q_loc="$(sq_escape "$NET_LOCALE")"
  q_https="$(sq_escape "$SYS_PROXY_HTTPS")"

  local desk_launcher=""
  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    desk_launcher="$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    backup_track_file "$desk_launcher"
    {
      printf '#!/bin/sh\n'
      printf '# aegis-desktop-launcher-v1\n'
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
    printf '  "observed_country": "%s",\n' "$NET_COUNTRY"
    printf '  "network_policy": "%s",\n' "$NET_ROUTE"
    printf '  "network_verified": %s,\n' "$([ "$NET_VERIFIED" -eq 1 ] && echo true || echo false)"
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
