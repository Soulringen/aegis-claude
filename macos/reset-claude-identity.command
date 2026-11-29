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

set -u

APPLY=0
for arg in "$@"; do
  case "$arg" in
    --apply) APPLY=1 ;;
  esac
done

HOME_DIR="${HOME:-}"
HOME_DIR="${HOME_DIR%/}"
if [ -z "$HOME_DIR" ] || [ ! -d "$HOME_DIR" ]; then
  echo "HOME is not set to a valid directory." >&2
  exit 1
fi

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
  echo "Could not edit $cfg_path (no osascript, python, or node available)"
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

show_markers() {
  local cli="$HOME_DIR/.claude.json"
  if [ -f "$cli" ]; then
    printf '  CLI machineID : %s\n' "$(prefix "$(json_get "$cli" machineID)")"
    printf '  CLI userID    : %s\n' "$(prefix "$(json_get "$cli" userID)")"
    local acct_uuid
    acct_uuid="$(json_get "$cli" oauthAccount.accountUuid)"
    if [ -n "${acct_uuid//[$'\t\r\n ']/}" ]; then
      printf '  CLI account   : %s\n' "$(prefix "$acct_uuid")"
    else
      printf '  CLI account   : absent\n'
    fi
  else
    printf '  CLI .claude.json: absent\n'
  fi
  if [ -f "$CLAUDE_HOME/.claude.json" ]; then
    printf '  .claude/.claude.json machineID: %s\n' "$(prefix "$(json_get "$CLAUDE_HOME/.claude.json" machineID)")"
  fi
  if [ -f "$CLAUDE_HOME/policy-limits.json.stamp.json" ]; then
    printf '  policy stamp  : %s\n' "$(prefix "$(json_get "$CLAUDE_HOME/policy-limits.json.stamp.json" identity)")"
  fi
  local kc_svc
  kc_svc="$(claude_keychain_service)"
  printf '  Keychain cred : %s (%s)\n' "$(probe_keychain_status "$kc_svc")" "$kc_svc"
  if [ -n "$CUSTOM_CLAUDE_DIR" ] && [ "$kc_svc" != "Claude Code-credentials" ]; then
    printf '  Keychain (def): %s (Claude Code-credentials)\n' "$(probe_keychain_status "Claude Code-credentials")"
  fi
  if [ -f "$APPSUP/ant-did" ]; then
    printf '  ant-did       : %s\n' "$(prefix "$(cat "$APPSUP/ant-did" 2>/dev/null)")"
  else
    printf '  ant-did       : absent\n'
  fi
  if [ -f "$APPSUP/ant-device-registry.json" ]; then
    local reg_count
    reg_count="$(json_key_count "$APPSUP/ant-device-registry.json")"
    if [ -n "$reg_count" ]; then
      printf '  device registry entries: %s\n' "$reg_count"
    else
      printf '  device registry: present\n'
    fi
  fi
  if [ -f "$APPSUP/remote-control-state.json" ]; then
    printf '  telemetrySalt : %s\n' "$(prefix "$(json_get "$APPSUP/remote-control-state.json" telemetrySalt)")"
  fi
  if [ -f "$APPSUP/ccd-ids.json" ]; then
    printf '  ccd salt      : %s\n' "$(prefix "$(json_get "$APPSUP/ccd-ids.json" salt)")"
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

echo
echo "Claude local identity reset (macOS)"
echo "-----------------------------------"
if [ "$APPLY" -eq 1 ]; then
  echo "Mode: APPLY (files will be deleted)"
else
  echo "Mode: PREVIEW (deletion starts only after you choose 1)"
fi

echo
echo "Current markers:"
show_markers

echo
echo "Targets:"
if [ "${#TARGETS[@]}" -eq 0 ]; then
  echo "  nothing found"
else
  for t in "${TARGETS[@]}"; do
    printf '  [%6s]  %s\n' "$(size_of "$t")" "$t"
  done
fi

echo
echo "Kept (local chats & project memory):"
kept_any=0
for k in "${KEPT[@]}"; do
  if [ -e "$k" ]; then kept_any=1; printf '  [%6s]  %s\n' "$(size_of "$k")" "$k"; fi
done
[ "$kept_any" -eq 0 ] && echo "  none found"

TP_HITS=()
while IFS= read -r tp_line; do
  [ -n "$tp_line" ] && TP_HITS+=("$tp_line")
done <<EOF
$(scan_third_party_claude_credentials)
EOF

if [ "${#TP_HITS[@]}" -gt 0 ]; then
  echo
  echo "WARNING — Anthropic OAuth/API traces found in third-party AI tools (not deleted automatically):"
  for hit in "${TP_HITS[@]}"; do
    printf '  [review] %s\n' "$hit"
  done
fi

echo
echo "Also left in place:"
echo "  Claude.app (the app itself)"
echo "  macOS locale, timezone, public IP (run aegis-claude.command for TZ/network guard)"
echo "  Safari/Chrome cookies for claude.ai"
echo "  claude_desktop_config.json will be edited atomically, not deleted"
echo
echo "Login and device IDs are removed. Local chat transcripts and project memory stay on disk."

# ---- prompt ----------------------------------------------------------------

if [ "$APPLY" -ne 1 ]; then
  echo
  while true; do
    printf 'Напишите 1, чтобы удалить идентификаторы, 2 чтобы выйти из программы: '
    if ! read -r answer; then answer=2; fi
    case "$answer" in
      1) break ;;
      2|"") echo "Выход из программы."; exit 0 ;;
      *) echo "Нужно 1 или 2." ;;
    esac
  done
fi

# ---- stop Claude -----------------------------------------------------------

echo
echo "Stopping Claude..."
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
    echo "SKIP symlink: $p"
    return 1
  fi
  rm -rf -- "$p"
  [ -e "$p" ] && return 1 || return 0
}

FAILED=()
if [ "${#TARGETS[@]}" -gt 0 ]; then
  for t in "${TARGETS[@]}"; do
    echo "Removing $t"
    remove_target "$t" || FAILED+=("$t")
  done
fi

if [ "${#FAILED[@]}" -gt 0 ]; then
  sleep 1
  RETRY=("${FAILED[@]}")
  FAILED=()
  for t in "${RETRY[@]}"; do
    remove_target "$t" || FAILED+=("$t")
  done
fi

# ---- edit claude_desktop_config.json atomically ----------------------------

CFG="$APPSUP/claude_desktop_config.json"
if [ -f "$CFG" ]; then
  echo "Editing claude_desktop_config.json"
  clear_desktop_identity_fields "$CFG" || FAILED+=("$CFG")
fi

# ---- Keychain login item (default + hashed CLAUDE_CONFIG_DIR service) ------

if have security; then
  KC_PRIMARY="$(claude_keychain_service)"
  security delete-generic-password -s "$KC_PRIMARY" >/dev/null 2>&1 || true
  if [ "$KC_PRIMARY" != "Claude Code-credentials" ]; then
    security delete-generic-password -s "Claude Code-credentials" >/dev/null 2>&1 || true
  fi
  security delete-generic-password -l "Claude Code" >/dev/null 2>&1 || true
fi

# ---- result ----------------------------------------------------------------

echo
echo "Markers after wipe:"
show_markers

echo
if [ "${#FAILED[@]}" -eq 0 ]; then
  echo "Все хорошо. Локальные идентификаторы удалены."
  exit 0
fi
echo "Still present:"
for t in "${FAILED[@]}"; do echo "  $t"; done
echo "Не все файлы удалились. Полностью закройте Claude и запустите этот файл ещё раз."
exit 2
