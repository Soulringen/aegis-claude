#!/usr/bin/env bash
#
# Reset local Claude Desktop and Claude Code identity stores on macOS.
#
# Preview by default: it prints what it found and deletes nothing until you
# choose 1. The next launch recreates machineID, userID, ant-did, the device
# registry, telemetry salts, and the Chromium storage. Local chats and
# project memory (MEMORY.md) are kept.
#
# The Claude.app itself, macOS locale, timezone, public IP, and Safari/Chrome
# cookies for claude.ai are outside this script (use macos/aegis-claude.command
# for full network leak checks and process-scoped TZ/WebRTC isolation).
#
# Usage:
#   bash reset-claude-identity.command            # preview, then prompts 1/2
#   bash reset-claude-identity.command --apply    # delete without the prompt
#   bash reset-claude-identity.command --lang en  # UI language (ru|en); default: saved choice
#
# When launched from the main menu (AEGIS_FROM_MENU=1) the final "press Enter" pause is
# skipped because the menu shows its own prompt.

set -u

APPLY=0
REQ_LANG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --lang)
      shift
      REQ_LANG="${1:-}"
      ;;
    --lang=*) REQ_LANG="${1#--lang=}" ;;
  esac
  shift || true
done

HOME_DIR="${HOME:-}"
HOME_DIR="${HOME_DIR%/}"
if [ -z "$HOME_DIR" ] || [ ! -d "$HOME_DIR" ]; then
  echo "HOME is not set to a valid directory." >&2
  exit 1
fi

# ---- shared console UI (same header, glyphs, language as the main menu) ----

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${AEGIS_CLAUDE_HOME:-$HOME_DIR/.aegis-claude}"
STATE_DIR="${STATE_DIR%/}/state"
if [ -f "$SCRIPT_DIR/lib/ui_and_backup.sh" ]; then
  . "$SCRIPT_DIR/lib/ui_and_backup.sh"
else
  # Minimal fallback when this file was copied without macos/lib
  UI_LANG="ru"
  tr_text() { if [ "$UI_LANG" = "en" ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
  init_lang() {
    case "${1:-}" in
      ru|en) UI_LANG="$1"; return ;;
    esac
    local saved=""
    if [ -f "$STATE_DIR/ui-prefs.json" ] && [ ! -L "$STATE_DIR/ui-prefs.json" ]; then
      saved="$(sed -n 's/.*"lang"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$STATE_DIR/ui-prefs.json" 2>/dev/null | head -n 1)"
    fi
    case "$saved" in
      ru|en) UI_LANG="$saved" ;;
    esac
  }
  ESC="$(printf '\033')"
  C_RESET=""; C_ACCENT=""; C_ACCENT_B=""; C_OK=""; C_WARN=""; C_ERR=""; C_INFO=""; C_MUTED=""; C_BORDER=""; C_BOLD=""
  G_OK="✓"; G_WARN="⚠"; G_ERR="✗"; G_INFO="ℹ"; G_ACTIVE="●"; G_MUTED="○"; G_DOT="∙"
  ui_set_title() { :; }
  ui_header() { printf '\n  AEGIS CLAUDE v2.0  ·  %s  [%s]\n' "$(tr_text "Сброс локальных идентификаторов" "Local Identifier Reset")" "$UI_LANG"; }
  ui_section() { printf '\n  %s\n' "$1"; }
  ui_badge() {
    local g="$G_MUTED"
    case "$1" in ok) g="$G_OK" ;; warn) g="$G_WARN" ;; err) g="$G_ERR" ;; info) g="$G_INFO" ;; active) g="$G_ACTIVE" ;; esac
    printf '  %s %s: %s\n' "$g" "$2" "${3:-}"
  }
  ui_subitem() { printf '      · %s\n' "$1"; }
  ui_note() { printf '  %s\n' "$2"; }
  ru_plural() {
    local m10=$(( $1 % 10 )) m100=$(( $1 % 100 ))
    if [ "$m10" -eq 1 ] && [ "$m100" -ne 11 ]; then printf '%s' "$2"
    elif [ "$m10" -ge 2 ] && [ "$m10" -le 4 ] && { [ "$m100" -lt 12 ] || [ "$m100" -gt 14 ]; }; then printf '%s' "$3"
    else printf '%s' "$4"; fi
  }
  ui_read_key() {
    local k=""
    IFS= read -r k || return 1
    UI_KEY="$k"
    [ -n "$k" ] || UI_KEY="ENTER"
    return 0
  }
fi
init_lang "$REQ_LANG"

TMP_ROOT="${TMPDIR:-/tmp}"
TMP_ROOT="${TMP_ROOT%/}"
[ -n "$TMP_ROOT" ] || TMP_ROOT="/tmp"

CUSTOM_CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-}"
CUSTOM_CLAUDE_DIR="${CUSTOM_CLAUDE_DIR%/}"
if [ -n "$CUSTOM_CLAUDE_DIR" ]; then
  case "$CUSTOM_CLAUDE_DIR" in
    "$HOME_DIR"/*) CLAUDE_HOME="$CUSTOM_CLAUDE_DIR" ;;
    *) CLAUDE_HOME="$HOME_DIR/.claude" ;;
  esac
else
  CLAUDE_HOME="$HOME_DIR/.claude"
fi

APPSUP="$HOME_DIR/Library/Application Support/Claude"
APPSUP_3P="$HOME_DIR/Library/Application Support/Claude-3p"

# ---- helpers ---------------------------------------------------------------

have() { command -v "$1" >/dev/null 2>&1; }

HAS_OSASCRIPT=0
if have osascript; then HAS_OSASCRIPT=1; fi

PY=""
if [ "$HAS_OSASCRIPT" -eq 0 ]; then
  if ! have xcode-select || xcode-select -p >/dev/null 2>&1; then
    if have python3; then PY="python3"; elif have python; then PY="python"; fi
  fi
fi

sha256_str_prefix8() {
  local s="$1"
  if have shasum; then
    printf '%s' "$s" | shasum -a 256 | cut -c1-8
  elif have openssl; then
    printf '%s' "$s" | openssl dgst -sha256 | awk '{print $NF}' | cut -c1-8
  else
    printf ''
  fi
}

claude_keychain_service() {
  # Matches claude_credential_store_darwin.go:
  # Default: "Claude Code-credentials"
  # Custom CLAUDE_CONFIG_DIR: "Claude Code-credentials-<sha256(clean_dir)[:8]>"
  if [ -n "$CUSTOM_CLAUDE_DIR" ]; then
    local p8
    p8="$(sha256_str_prefix8 "$CUSTOM_CLAUDE_DIR")"
    if [ -n "$p8" ]; then
      printf 'Claude Code-credentials-%s' "$p8"
      return
    fi
  fi
  printf 'Claude Code-credentials'
}

probe_keychain_status() {
  local svc="$1"
  if ! have security; then
    printf 'unavailable'
    return
  fi
  # Without -w so macOS never prints the secret or prompts unnecessarily
  security find-generic-password -s "$svc" >/dev/null 2>&1
  local ec=$?
  case "$ec" in
    0)  printf 'present' ;;
    44) printf 'absent' ;;
    36) printf 'locked (interaction not allowed)' ;;
    *)  printf 'absent' ;;
  esac
}

json_get() {
  [ -f "$1" ] || { printf ''; return; }
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$1" "$2" <<'EOF' 2>/dev/null || true
ObjC.import('Foundation');
function run(argv) {
  try {
    var data = $.NSData.dataWithContentsOfFile(argv[0]);
    if (!data || data.length === 0) return '';
    var ns = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
    if (!ns) return '';
    var text = ObjC.unwrap(ns);
    if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
    var cur = JSON.parse(text);
    var parts = argv[1].split('.');
    for (var i = 0; i < parts.length; i++) {
      if (cur === null || typeof cur !== 'object') return '';
      cur = cur[parts[i]];
    }
    if (cur === undefined || cur === null || typeof cur === 'object') return '';
    return String(cur);
  } catch (e) {
    return '';
  }
}
EOF
  elif [ -n "$PY" ]; then
    "$PY" - "$1" "$2" <<'EOF' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8-sig") as f:
        cur = json.load(f)
    for part in sys.argv[2].split("."):
        if not isinstance(cur, dict):
            cur = None
            break
        cur = cur.get(part)
    print("" if cur is None or isinstance(cur, (dict, list)) else str(cur))
except Exception:
    print("")
EOF
  else
    local leaf="${2##*.}"
    sed -n "s/.*\"$leaf\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$1" | head -n 1
  fi
}

json_key_count() {
  [ -f "$1" ] || { printf ''; return; }
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$1" <<'EOF' 2>/dev/null || true
ObjC.import('Foundation');
function run(argv) {
  try {
    var data = $.NSData.dataWithContentsOfFile(argv[0]);
    if (!data || data.length === 0) return '';
    var ns = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
    if (!ns) return '';
    var text = ObjC.unwrap(ns);
    if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
    var obj = JSON.parse(text);
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return '';
    return String(Object.keys(obj).length);
  } catch (e) {
    return '';
  }
}
EOF
  elif [ -n "$PY" ]; then
    "$PY" - "$1" <<'EOF' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8-sig") as f:
        obj = json.load(f)
    print(str(len(obj)) if isinstance(obj, dict) else "")
except Exception:
    print("")
EOF
  else
    printf ''
  fi
}

clear_desktop_identity_fields() {
  local cfg_path="$1"
  [ -f "$cfg_path" ] && [ ! -L "$cfg_path" ] || return 0
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$cfg_path" <<'EOF' >/dev/null 2>&1
ObjC.import('Foundation');
function run(argv) {
  var p = argv[0];
  var uuidRe = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/;
  var data = $.NSData.dataWithContentsOfFile(p);
  if (!data || data.length === 0) throw new Error('unreadable');
  var ns = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  if (!ns) throw new Error('invalid utf8');
  var text = ObjC.unwrap(ns);
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
  var cfg = JSON.parse(text);
  if (cfg && typeof cfg === 'object' && cfg.preferences && typeof cfg.preferences === 'object' && !Array.isArray(cfg.preferences)) {
    var prefs = cfg.preferences;
    Object.keys(prefs).forEach(function(k) {
      if (k === 'remoteToolsDeviceName' || /ByAccount$/.test(k) || uuidRe.test(k)) {
        delete prefs[k];
      }
    });
    var ep = prefs.epitaxyPrefs;
    if (ep && typeof ep === 'object' && !Array.isArray(ep)) {
      var drop = {'dframe-code-sections': 1, 'epitaxy-serene-whistle-decided': 1, 'epitaxy-split-suggestion': 1};
      Object.keys(ep).forEach(function(k) {
        if (uuidRe.test(k) || drop[k]) {
          delete ep[k];
        }
      });
    }
  }
  var out = JSON.stringify(cfg, null, 2) + '\n';
  var outNs = $(out);
  if (!outNs.writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null)) {
    throw new Error('write failed');
  }
  return 'ok';
}
EOF
    return $?
  elif [ -n "$PY" ]; then
    "$PY" - "$cfg_path" <<'EOF' >/dev/null 2>&1
import json, os, re, sys, tempfile
p = os.path.abspath(sys.argv[1])
uuid_re = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
with open(p, encoding="utf-8-sig") as f:
    cfg = json.load(f)
prefs = cfg.get("preferences")
if isinstance(prefs, dict):
    for k in list(prefs.keys()):
        if k == "remoteToolsDeviceName" or k.endswith("ByAccount") or uuid_re.search(k):
            prefs.pop(k, None)
    ep = prefs.get("epitaxyPrefs")
    if isinstance(ep, dict):
        for k in list(ep.keys()):
            if uuid_re.search(k) or k in ("dframe-code-sections", "epitaxy-serene-whistle-decided", "epitaxy-split-suggestion"):
                ep.pop(k, None)
d = os.path.dirname(p)
fd, tmp = tempfile.mkstemp(prefix=".aegis-tmp-", dir=d)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as tf:
        json.dump(cfg, tf, ensure_ascii=False, indent=2)
        tf.write("\n")
        tf.flush()
        os.fsync(tf.fileno())
    os.replace(tmp, p)
except Exception:
    try: os.unlink(tmp)
    except OSError: pass
    raise
EOF
    return $?
  elif have node; then
    node - "$cfg_path" <<'EOF' >/dev/null 2>&1
const fs = require('fs');
const path = require('path');
const p = path.resolve(process.argv[2]);
const uuidRe = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/;
let text = fs.readFileSync(p, 'utf8');
if (text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
const cfg = JSON.parse(text);
if (cfg && typeof cfg === 'object' && cfg.preferences && typeof cfg.preferences === 'object' && !Array.isArray(cfg.preferences)) {
  const prefs = cfg.preferences;
  for (const k of Object.keys(prefs)) {
    if (k === 'remoteToolsDeviceName' || k.endsWith('ByAccount') || uuidRe.test(k)) delete prefs[k];
  }
  const ep = prefs.epitaxyPrefs;
  if (ep && typeof ep === 'object' && !Array.isArray(ep)) {
    const drop = new Set(['dframe-code-sections', 'epitaxy-serene-whistle-decided', 'epitaxy-split-suggestion']);
    for (const k of Object.keys(ep)) {
      if (uuidRe.test(k) || drop.has(k)) delete ep[k];
    }
  }
}
const tmp = path.join(path.dirname(p), `.aegis-tmp-${process.pid}-${Date.now()}`);
fs.writeFileSync(tmp, JSON.stringify(cfg, null, 2) + '\n', 'utf8');
fs.renameSync(tmp, p);
EOF
    return $?
  fi
  echo "$(tr_text "Не удалось изменить" "Could not edit") $cfg_path ($(tr_text "нет osascript, python или node" "no osascript, python, or node available"))"
  return 1
}

scan_third_party_claude_credentials() {
  # Read-only scan (Section 2.2): prints file paths only, never prints secret values
  local roots=(
    "$HOME_DIR/.config/opencode"
    "$HOME_DIR/.opencode"
    "$HOME_DIR/.config/openclaw"
    "$HOME_DIR/.cline"
    "$HOME_DIR/.continue"
    "$HOME_DIR/.roo"
    "$HOME_DIR/.config/goose"
    "$HOME_DIR/.aider.conf.yml"
    "$HOME_DIR/Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"
    "$HOME_DIR/Library/Application Support/Cursor/User/globalStorage/saoudrizwan.claude-dev"
  )
  local pat='anthropic.{0,80}(oauth|refresh[_-]?token|access[_-]?token|api[_-]?key)|(oauth|refresh[_-]?token|access[_-]?token).{0,80}anthropic'
  local r
  for r in "${roots[@]}"; do
    [ -e "$r" ] && [ ! -L "$r" ] || continue
    if [ -f "$r" ]; then
      if [ "$(wc -c < "$r" 2>/dev/null || echo 0)" -le 4194304 ]; then
        grep -Eil "$pat" "$r" 2>/dev/null || true
      fi
    elif [ -d "$r" ]; then
      find "$r" -maxdepth 3 -type f ! -type l -size -4096k -exec grep -Eil "$pat" {} + 2>/dev/null || true
    fi
  done
}

prefix() {
  local v="$1"
  v="${v//[$'\t\r\n ']/}"
  if [ -z "$v" ]; then printf '(empty)'; return; fi
  if [ "${#v}" -le 12 ]; then printf '%s' "$v"; return; fi
  printf '%s...%s' "${v:0:8}" "${v: -4}"
}

size_of() {
  if [ -e "$1" ]; then du -sh "$1" 2>/dev/null | cut -f1; else printf '-'; fi
}

pv() {
  # Masked identifier value for display
  local v
  v="$(prefix "$1")"
  if [ "$v" = "(empty)" ]; then tr_text "(пусто)" "(empty)"; else printf '%s' "$v"; fi
}

kc_human() {
  case "$1" in
    present)     tr_text "есть" "present" ;;
    absent)      tr_text "нет" "absent" ;;
    unavailable) tr_text "недоступно (нет утилиты security)" "unavailable (no security tool)" ;;
    locked*)     tr_text "заблокирована (доступ запрещён)" "locked (interaction not allowed)" ;;
    *)           printf '%s' "$1" ;;
  esac
}

mk_line() {
  # mk_line <label> <value> [present|absent]
  if [ "${3:-present}" = "absent" ]; then
    ui_badge muted "$1" "$2"
  else
    ui_badge active "$1" "$2"
  fi
}

show_markers() {
  local cli="$HOME_DIR/.claude.json" absent_txt
  absent_txt="$(tr_text "нет" "absent")"
  if [ -f "$cli" ]; then
    mk_line "machineID (CLI)" "$(pv "$(json_get "$cli" machineID)")"
    mk_line "userID (CLI)" "$(pv "$(json_get "$cli" userID)")"
    local acct_uuid
    acct_uuid="$(json_get "$cli" oauthAccount.accountUuid)"
    if [ -n "${acct_uuid//[$'\t\r\n ']/}" ]; then
      mk_line "$(tr_text "Аккаунт (CLI)" "Account (CLI)")" "$(pv "$acct_uuid")"
    else
      mk_line "$(tr_text "Аккаунт (CLI)" "Account (CLI)")" "$absent_txt" absent
    fi
  else
    mk_line ".claude.json (CLI)" "$(tr_text "файла нет" "file absent")" absent
  fi
  if [ -f "$CLAUDE_HOME/.claude.json" ]; then
    mk_line "machineID (.claude/)" "$(pv "$(json_get "$CLAUDE_HOME/.claude.json" machineID)")"
  fi
  if [ -f "$CLAUDE_HOME/policy-limits.json.stamp.json" ]; then
    mk_line "$(tr_text "Метка политики" "Policy stamp")" "$(pv "$(json_get "$CLAUDE_HOME/policy-limits.json.stamp.json" identity)")"
  fi
  local kc_svc kc_st
  kc_svc="$(claude_keychain_service)"
  kc_st="$(probe_keychain_status "$kc_svc")"
  if [ "$kc_st" = "present" ]; then
    mk_line "$(tr_text "Запись Keychain" "Keychain item")" "$(kc_human "$kc_st") ($kc_svc)"
  else
    mk_line "$(tr_text "Запись Keychain" "Keychain item")" "$(kc_human "$kc_st") ($kc_svc)" absent
  fi
  if [ -n "$CUSTOM_CLAUDE_DIR" ] && [ "$kc_svc" != "Claude Code-credentials" ]; then
    kc_st="$(probe_keychain_status "Claude Code-credentials")"
    if [ "$kc_st" = "present" ]; then
      mk_line "$(tr_text "Keychain (стандартная)" "Keychain (default)")" "$(kc_human "$kc_st") (Claude Code-credentials)"
    else
      mk_line "$(tr_text "Keychain (стандартная)" "Keychain (default)")" "$(kc_human "$kc_st") (Claude Code-credentials)" absent
    fi
  fi
  if [ -f "$APPSUP/ant-did" ]; then
    mk_line "ant-did" "$(pv "$(cat "$APPSUP/ant-did" 2>/dev/null)")"
  else
    mk_line "ant-did" "$absent_txt" absent
  fi
  if [ -f "$APPSUP/ant-device-registry.json" ]; then
    local reg_count
    reg_count="$(json_key_count "$APPSUP/ant-device-registry.json")"
    if [ -n "$reg_count" ]; then
      mk_line "$(tr_text "Реестр устройств" "Device registry")" "$(tr_text "записей" "entries"): $reg_count"
    else
      mk_line "$(tr_text "Реестр устройств" "Device registry")" "$(tr_text "есть" "present")"
    fi
  fi
  if [ -f "$APPSUP/remote-control-state.json" ]; then
    mk_line "telemetrySalt" "$(pv "$(json_get "$APPSUP/remote-control-state.json" telemetrySalt)")"
  fi
  if [ -f "$APPSUP/ccd-ids.json" ]; then
    mk_line "ccd salt" "$(pv "$(json_get "$APPSUP/ccd-ids.json" salt)")"
  fi
}

size_kb() {
  # Disk usage in KB (0 when missing)
  local k=""
  if [ -e "$1" ]; then k="$(du -sk "$1" 2>/dev/null | cut -f1)"; fi
  case "$k" in
    ''|*[!0-9]*) k=0 ;;
  esac
  printf '%s' "$k"
}

human_kb() {
  local kb="${1:-0}"
  case "$kb" in
    ''|*[!0-9]*) kb=0 ;;
  esac
  if [ "$kb" -lt 1024 ]; then
    printf '%s %s' "$kb" "$(tr_text "КБ" "KB")"
  else
    awk -v k="$kb" -v mb="$(tr_text "МБ" "MB")" -v gb="$(tr_text "ГБ" "GB")" \
      'BEGIN { if (k < 1048576) printf "%.1f %s", k / 1024, mb; else printf "%.1f %s", k / 1048576, gb }'
  fi
}

items_word() {
  if [ "$UI_LANG" = "en" ]; then
    if [ "$1" -eq 1 ]; then printf '1 item'; else printf '%s items' "$1"; fi
  else
    printf '%s %s' "$1" "$(ru_plural "$1" "объект" "объекта" "объектов")"
  fi
}

# ---- build the target list -------------------------------------------------

TARGETS=()
add_target() {
  local p="$1"
  [ -e "$p" ] || return 0
  case "$p" in
    "$HOME_DIR"/*) : ;;
    "$TMP_ROOT"/*|/tmp/*) : ;;
    *) return 0 ;;
  esac
  local existing
  if [ "${#TARGETS[@]}" -gt 0 ]; then
    for existing in "${TARGETS[@]}"; do
      [ "$existing" = "$p" ] && return 0
    done
  fi
  TARGETS+=("$p")
}

# CLI (~/.claude or $CLAUDE_CONFIG_DIR): identity, telemetry, policy stamps and caches
for n in \
  ".claude.json" ".credentials.json" ".last-cleanup" \
  "backups" "cache" "ide" "session-env" "telemetry" "shell-snapshots" "statsig" "debug" \
  "policy-limits.json" "policy-limits.json.stamp.json" "remote-settings.json"; do
  add_target "$CLAUDE_HOME/$n"
done
for f in "$CLAUDE_HOME"/.claude.json.*; do add_target "$f"; done

# CLI config + its backups / temp copies
add_target "$HOME_DIR/.claude.json"
for f in "$HOME_DIR"/.claude.json.*; do add_target "$f"; done

# Desktop app (~/Library/Application Support/Claude): identity + salts + account-scoped stores
for n in \
  "ant-did" "ant-device-registry.json" "ant-device-key-generation.json" \
  "remote-control-state.json" "ccd-ids.json" "ccd-session-presets.json" "ccd-session-secrets" \
  "config.json" "config.json.journal" "plan-usage-history.json" \
  "buddy-tokens.json" "ssh-remote-server-state.json" \
  "cowork-enabled-cli-ops.json" "cowork-memory-resets.json" "cowork-clientdata-cache.json" \
  "cowork-deletion-outbox.json" "cowork-gb-cache.json" "cowork-plugin-mcp-shadow.json" \
  "cowork-policy-limits-cache.json" "cowork-wipe-record.json" "cowork_account_settings.json" "cowork_settings.json" \
  "extensions-blocklist.json" "mcp-user-tool-toggles.json" "git-worktrees.json" \
  "memory-migration-state.json" "remote-session-spaces.json" "restored-ids.json" \
  "local-session-state.json" "local-sessions.json" "states-10m.json" "stats-cache.json" \
  "projects-sent-to-a-session-host.json" "msal-cache.json" "msal_token_cache.json" "tokens.json" \
  "window-state.json" "design" \
  "spaces-present" "rpm" "plugin-list" "git-shadow" "pending-uploads" "preview-last-frames" "side-session-notes" \
  "Preferences" "Local State" "DIPS" "DIPS-wal" "SharedStorage" "SharedStorage-wal" \
  "InterestGroups" "InterestGroups-wal" "declarative_performance_observer.db" \
  "declarative_performance_observer.db-journal" "fcache"; do
  add_target "$APPSUP/$n"
done
for f in "$APPSUP"/config.json.corrupt-* "$APPSUP"/memory-migration-state.json.corrupt-*; do
  add_target "$f"
done

# Desktop Chromium storage
for n in \
  "Network" "Local Storage" "Session Storage" "IndexedDB" "WebStorage" "shared_proto_db" \
  "sentry" "logs" "Cache" "Code Cache" "GPUCache" "GPUPersistentCache" "GrShaderCache" "ShaderCache" \
  "DawnGraphiteCache" "DawnWebGPUCache" \
  "blob_storage" "Crashpad" "Partitions" "File System" "VideoDecodeStats" "Shared Dictionary" \
  "Service Worker" "Storage"; do
  add_target "$APPSUP/$n"
done

# 3P data tree, logs and caches
add_target "$APPSUP_3P"
add_target "$HOME_DIR/Library/Logs/Claude"
add_target "$HOME_DIR/Library/Logs/Claude-3p"
add_target "$HOME_DIR/Library/Caches/claude-cli-nodejs"
add_target "$HOME_DIR/Library/Caches/Claude"
for d in "$HOME_DIR"/Library/Caches/com.anthropic.claude*; do add_target "$d"; done

# temp claude directories
for base in "$TMP_ROOT/claude" "/tmp/claude"; do
  if [ -d "$base" ]; then
    add_target "$base"
  fi
done

# isolated Aegis browser profile (cookies & localStorage ajs_anonymous_id for claude.ai)
AEGIS_HOME_DIR="${AEGIS_CLAUDE_HOME:-$HOME_DIR/.aegis-claude}"
AEGIS_HOME_DIR="${AEGIS_HOME_DIR%/}"
add_target "$AEGIS_HOME_DIR/browser-profile"

# ---- kept (chats & project memory) -----------------------------------------

KEPT=(
  "$CLAUDE_HOME/projects"
  "$CLAUDE_HOME/sessions"
  "$CLAUDE_HOME/file-history"
  "$CLAUDE_HOME/settings.json"
  "$APPSUP/claude-code-sessions"
  "$APPSUP/local-agent-mode-sessions"
)

# ---- report ----------------------------------------------------------------

STANDALONE=0
if [ "${AEGIS_FROM_MENU:-0}" != "1" ] && [ -t 0 ] && [ -t 1 ]; then STANDALONE=1; fi

finish() {
  # finish <exit_code>: pauses only when launched standalone (the main menu shows its own prompt)
  if [ "$STANDALONE" -eq 1 ] && [ "$APPLY" -ne 1 ]; then
    printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter, чтобы закрыть окно" "Press Enter to close the window")" "$C_RESET"
    read -r _ || true
    printf '\n'
  fi
  exit "$1"
}

display_path() {
  # Shortens $HOME to ~ for display only
  local h="$HOME_DIR/"
  case "$1" in
    "$h"*) printf '~/%s' "${1:${#h}}" ;;
    *) printf '%s' "$1" ;;
  esac
}

path_item() { printf '      %s· %s%s\n' "$C_MUTED" "$1" "$C_RESET"; }
step_line() { printf '  %s%s %s%s\n' "$C_MUTED" "$G_DOT" "$1" "$C_RESET"; }
warn_line() { printf '  %s%s %s%s\n' "$C_WARN" "$G_WARN" "$1" "$C_RESET"; }

target_category() {
  case "$1" in
    "$AEGIS_HOME_DIR/browser-profile"|"$AEGIS_HOME_DIR/browser-profile/"*) printf 'browser' ;;
    "$HOME_DIR/Library/Logs/"*|"$HOME_DIR/Library/Caches/"*) printf 'cache' ;;
    "$APPSUP"|"$APPSUP/"*|"$APPSUP_3P"|"$APPSUP_3P/"*) printf 'desktop' ;;
    "$HOME_DIR/"*) printf 'cli' ;;
    *) printf 'cache' ;;
  esac
}

category_label() {
  case "$1" in
    cli)     printf 'Claude Code (CLI)' ;;
    desktop) printf 'Claude Desktop' ;;
    cache)   tr_text "Кэш и журналы" "Caches & logs" ;;
    browser) tr_text "Браузер Aegis" "Aegis browser" ;;
  esac
}

[ "$STANDALONE" -eq 1 ] && ui_set_title
ui_header reset
printf '\n'
if [ "$APPLY" -eq 1 ]; then
  ui_note warn "$(tr_text "Режим удаления" "Delete mode")"
else
  ui_note info "$(tr_text "Режим просмотра: файлы будут удалены только после подтверждения" "Preview mode: nothing is deleted until you confirm")"
fi

ui_section "$(tr_text "Текущие идентификаторы" "Current identifiers")"
show_markers

ui_section "$(tr_text "Будет удалено" "Will be removed")"
TCAT=()
TKB=()
if [ "${#TARGETS[@]}" -eq 0 ]; then
  ui_badge muted "$(tr_text "Ничего" "Nothing")" "$(tr_text "Файлы идентификаторов не найдены" "No identifier files found")"
else
  for t in "${TARGETS[@]}"; do
    TCAT+=("$(target_category "$t")")
    TKB+=("$(size_kb "$t")")
  done
  total_kb=0
  for cat in cli desktop cache browser; do
    cnt=0
    sum=0
    i=0
    while [ "$i" -lt "${#TARGETS[@]}" ]; do
      if [ "${TCAT[$i]}" = "$cat" ]; then
        cnt=$((cnt + 1))
        sum=$((sum + TKB[$i]))
      fi
      i=$((i + 1))
    done
    [ "$cnt" -gt 0 ] || continue
    total_kb=$((total_kb + sum))
    ui_badge active "$(category_label "$cat")" "$(items_word "$cnt") · $(human_kb "$sum")"
    i=0
    while [ "$i" -lt "${#TARGETS[@]}" ]; do
      if [ "${TCAT[$i]}" = "$cat" ]; then
        path_item "$(display_path "${TARGETS[$i]}") ($(human_kb "${TKB[$i]}"))"
      fi
      i=$((i + 1))
    done
  done
  printf '  %s%s: %s · %s%s\n' "$C_BOLD" "$(tr_text "Всего" "Total")" "$(items_word "${#TARGETS[@]}")" "$(human_kb "$total_kb")" "$C_RESET"
fi

ui_section "$(tr_text "Будут остановлены" "Will be stopped")"
ui_badge info "Claude Desktop" "Claude.app"
ui_badge info "Claude Code (CLI)" "$(tr_text "процессы claude-code" "claude-code processes")"
ui_badge info "$(tr_text "Браузер Aegis" "Aegis browser")" "$(tr_text "только изолированный профиль Aegis" "only the isolated Aegis profile")"

ui_section "$(tr_text "Сохраняется" "Kept")"
ui_badge ok "$(tr_text "Диалоги и сессии" "Chats & sessions")" "$(tr_text "локальные диалоги, история файлов, settings.json" "local chats, file history, settings.json")"
kept_any=0
for k in "${KEPT[@]}"; do
  if [ -e "$k" ]; then
    kept_any=1
    path_item "$(display_path "$k") ($(human_kb "$(size_kb "$k")"))"
  fi
done
[ "$kept_any" -eq 0 ] && path_item "$(tr_text "на диске пока ничего нет" "none found on disk")"
ui_badge ok "MEMORY.md" "$(tr_text "память проектов остаётся на диске" "project memory stays on disk")"
ui_badge ok "Claude.app" "$(tr_text "само приложение не удаляется" "the app itself is not removed")"
ui_badge ok "$(tr_text "Система" "System")" "$(tr_text "язык, часовой пояс и IP-адрес macOS (защита сети — пункт [2] главного меню)" "macOS locale, timezone and IP (network guard: option [2] in the main menu)")"
ui_badge ok "$(tr_text "Основной браузер" "Main browser")" "$(tr_text "cookies claude.ai в Safari / Chrome" "claude.ai cookies in Safari / Chrome")"
ui_badge info "$(tr_text "Настройки Desktop" "Desktop config")" "claude_desktop_config.json — $(tr_text "редактируется, а не удаляется" "edited, not deleted")"

TP_HITS=()
while IFS= read -r tp_line; do
  [ -n "$tp_line" ] && TP_HITS+=("$tp_line")
done <<EOF
$(scan_third_party_claude_credentials)
EOF

if [ "${#TP_HITS[@]}" -gt 0 ]; then
  ui_section "$(tr_text "Сторонние AI-клиенты" "Third-party AI tools")"
  ui_badge warn "$(tr_text "Ключи Anthropic" "Anthropic keys")" \
    "$(tr_text "Найдены следы OAuth/API — не удаляются автоматически, проверьте вручную" "OAuth/API traces found — not deleted automatically, review manually")"
  for hit in "${TP_HITS[@]}"; do
    path_item "$(display_path "$hit")"
  done
fi

# ---- prompt ----------------------------------------------------------------

if [ "$APPLY" -ne 1 ]; then
  printf '\n'
  while true; do
    printf '  %s?%s %s%s%s ' "$C_ACCENT_B" "$C_RESET" "$C_BOLD" \
      "$(tr_text "Введите 1, чтобы удалить идентификаторы, или 2, чтобы выйти" "Type 1 to delete identifiers or 2 to exit")" "$C_RESET"
    if ! ui_read_key; then UI_KEY="2"; fi
    case "$UI_KEY" in
      1)
        printf '1\n'
        break
        ;;
      2|ENTER|ESC|q|Q|й|Й)
        printf '2\n'
        printf '  %s%s%s\n' "$C_MUTED" "$(tr_text "Выход без изменений." "Exited without changes.")" "$C_RESET"
        exit 0
        ;;
      *)
        printf '\n  %s%s%s\n' "$C_WARN" "$(tr_text "Нажмите 1 или 2." "Press 1 or 2.")" "$C_RESET"
        ;;
    esac
  done
fi

# ---- stop Claude -----------------------------------------------------------

ui_section "$(tr_text "Удаление" "Removing")"
step_line "$(tr_text "Остановка Claude…" "Stopping Claude…")"
osascript -e 'tell application "Claude" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -f 'Claude.app/Contents/MacOS/Claude' 2>/dev/null || true
pkill -f '@anthropic-ai/claude' 2>/dev/null || true
pkill -f 'claude-code' 2>/dev/null || true
pkill -f "$AEGIS_HOME_DIR/browser-profile" 2>/dev/null || true
sleep 2

# ---- delete ----------------------------------------------------------------

remove_target() {
  local p="$1"
  [ -e "$p" ] || [ -L "$p" ] || return 0
  if [ -L "$p" ]; then
    warn_line "$(tr_text "Пропущена символическая ссылка:" "Skipped symlink:") $(display_path "$p")"
    return 1
  fi
  rm -rf -- "$p"
  [ -e "$p" ] && return 1 || return 0
}

FAILED=()
if [ "${#TARGETS[@]}" -gt 0 ]; then
  for t in "${TARGETS[@]}"; do
    step_line "$(tr_text "Удаление" "Removing") $(display_path "$t")"
    remove_target "$t" || FAILED+=("$t")
  done
fi

if [ "${#FAILED[@]}" -gt 0 ]; then
  sleep 1
  RETRY=("${FAILED[@]}")
  FAILED=()
  for t in "${RETRY[@]}"; do
    if ! remove_target "$t"; then
      FAILED+=("$t")
      warn_line "$(tr_text "Не удалось удалить:" "Could not remove:") $(display_path "$t")"
    fi
  done
fi

# ---- edit claude_desktop_config.json atomically ----------------------------

CFG="$APPSUP/claude_desktop_config.json"
if [ -f "$CFG" ]; then
  step_line "$(tr_text "Правка" "Editing") claude_desktop_config.json"
  if ! clear_desktop_identity_fields "$CFG"; then
    FAILED+=("$CFG")
    warn_line "$(tr_text "Не удалось изменить:" "Could not edit:") $(display_path "$CFG")"
  fi
fi

# ---- Keychain login item (default + hashed CLAUDE_CONFIG_DIR service) ------

if have security; then
  KC_PRIMARY="$(claude_keychain_service)"
  step_line "$(tr_text "Удаление записи Keychain" "Removing Keychain item") ($KC_PRIMARY)"
  security delete-generic-password -s "$KC_PRIMARY" >/dev/null 2>&1 || true
  if [ "$KC_PRIMARY" != "Claude Code-credentials" ]; then
    security delete-generic-password -s "Claude Code-credentials" >/dev/null 2>&1 || true
  fi
  security delete-generic-password -l "Claude Code" >/dev/null 2>&1 || true
fi

# ---- result ----------------------------------------------------------------

ui_section "$(tr_text "Идентификаторы после сброса" "Identifiers after reset")"
show_markers

printf '\n'
if [ "${#FAILED[@]}" -eq 0 ]; then
  ui_note ok "$(tr_text "Готово. Локальные идентификаторы удалены." "Done. Local identifiers removed.")"
  finish 0
fi
ui_note err "$(tr_text "Не все файлы удалены. Полностью закройте Claude и повторите сброс." "Not all files were removed. Quit Claude completely and run the reset again.")"
for t in "${FAILED[@]}"; do
  printf '    %s%s%s\n' "$C_WARN" "$(display_path "$t")" "$C_RESET"
done
finish 2
