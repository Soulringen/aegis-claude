#!/usr/bin/env bash
#
# Aegis Claude v2.0 (macOS) — Identity Reset, Network Leak Diagnostic & Runtime Guard.
# Compatible with stock macOS /bin/bash 3.2 + built-in JXA (osascript -l JavaScript).
# Zero external dependencies; never triggers the Xcode Command Line Tools popup.
#
# Usage:
#   bash macos/aegis-claude.command                          # Interactive TUI
#   bash macos/aegis-claude.command --check --network        # Read-only check
#   bash macos/aegis-claude.command --repair --network --apply
#   bash macos/aegis-claude.command --restore latest --apply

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
    --network) WITH_NETWORK=1 ;;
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

have() { command -v "$1" >/dev/null 2>&1; }

HAS_OSASCRIPT=0
if have osascript; then HAS_OSASCRIPT=1; fi

PY=""
if ! have xcode-select || xcode-select -p >/dev/null 2>&1; then
  if have python3; then PY="python3"; elif have python; then PY="python"; fi
fi

# ---- Language & ANSI UI ----------------------------------------------------

UI_LANG="en"
init_lang() {
  if [ "$REQ_LANG" = "ru" ] || [ "$REQ_LANG" = "en" ]; then
    UI_LANG="$REQ_LANG"
    return
  fi
  if [ -f "$STATE_DIR/ui-prefs.json" ] && [ ! -L "$STATE_DIR/ui-prefs.json" ]; then
    local saved
    saved="$(sed -n 's/.*"lang"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$STATE_DIR/ui-prefs.json" 2>/dev/null | head -n 1)"
    if [ "$saved" = "ru" ] || [ "$saved" = "en" ]; then
      UI_LANG="$saved"
      return
    fi
  fi
  local sys_loc="${LC_ALL:-${LANG:-}}"
  case "$sys_loc" in
    ru*|uk*|be*|kk*) UI_LANG="ru" ;;
    *)
      if have defaults; then
        local apple_loc
        apple_loc="$(defaults read -g AppleLocale 2>/dev/null || true)"
        case "$apple_loc" in
          ru*|uk*|be*|kk*) UI_LANG="ru" ;;
          *) UI_LANG="en" ;;
        esac
      fi
      ;;
  esac
}

toggle_lang() {
  if [ "$UI_LANG" = "ru" ]; then UI_LANG="en"; else UI_LANG="ru"; fi
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  if [ ! -L "$STATE_DIR/ui-prefs.json" ]; then
    printf '{"lang":"%s"}\n' "$UI_LANG" > "$STATE_DIR/ui-prefs.json" 2>/dev/null || true
  fi
}

tr_text() {
  if [ "$UI_LANG" = "en" ]; then printf '%s' "$2"; else printf '%s' "$1"; fi
}

USE_COLOR=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then USE_COLOR=1; fi

ESC="$(printf '\033')"
C_RESET=""
C_ACCENT=""
C_ACCENT_B=""
C_OK=""
C_WARN=""
C_ERR=""
C_INFO=""
C_MUTED=""
C_BORDER=""
C_BOLD=""

if [ "$USE_COLOR" -eq 1 ]; then
  C_RESET="${ESC}[0m"
  C_ACCENT="${ESC}[38;2;217;119;87m"
  C_ACCENT_B="${ESC}[1;38;2;228;138;107m"
  C_OK="${ESC}[38;2;63;185;80m"
  C_WARN="${ESC}[38;2;210;153;34m"
  C_ERR="${ESC}[38;2;248;81;73m"
  C_INFO="${ESC}[38;2;88;166;255m"
  C_MUTED="${ESC}[38;2;139;148;158m"
  C_BORDER="${ESC}[38;2;92;99;112m"
  C_BOLD="${ESC}[1;38;2;230;237;243m"
fi

ui_header() {
  local sub="${1:-}"
  if [ -z "$sub" ]; then
    sub="$(tr_text "Защита среды, сети и идентификаторов Claude" "Identity, Network & Runtime Guard for Claude")"
  fi
  local badge="[$(printf '%s' "$UI_LANG" | tr '[:lower:]' '[:upper:]')]"
  printf '\n'
  printf '  %s╭────────────────────────────────────────────────────────────────────╮%s\n' "$C_BORDER" "$C_RESET"
  printf '  %s│%s  %sAEGIS CLAUDE v2.0%s  %s·%s  %s%-36.36s%s %s%s%s  %s│%s\n' \
    "$C_BORDER" "$C_RESET" "$C_ACCENT_B" "$C_RESET" "$C_MUTED" "$C_RESET" "$C_BOLD" "$sub" "$C_RESET" "$C_MUTED" "$badge" "$C_RESET" "$C_BORDER" "$C_RESET"
  printf '  %s╰────────────────────────────────────────────────────────────────────╯%s\n' "$C_BORDER" "$C_RESET"
}

ui_section() {
  printf '\n  %s%s%s %s──────────────────────────────────────────────%s\n' "$C_ACCENT_B" "$1" "$C_RESET" "$C_BORDER" "$C_RESET"
}

ui_badge() {
  local st="$1" lbl="$2" det="${3:-}"
  local icon="○" col="$C_MUTED" det_col=""
  case "$st" in
    ok)     icon="✓"; col="$C_OK" ;;
    warn)   icon="⚠"; col="$C_WARN"; det_col="$C_WARN" ;;
    err)    icon="✗"; col="$C_ERR"; det_col="$C_ERR" ;;
    info)   icon="ℹ"; col="$C_INFO" ;;
    active) icon="●"; col="$C_ACCENT" ;;
  esac
  printf '  %s%s%s %s%-22s%s %s%s%s\n' "$col" "$icon" "$C_RESET" "$C_BOLD" "$lbl" "$C_RESET" "$det_col" "$det" "$C_RESET"
}

mask_ip() {
  local ip="${1:-}"
  case "$ip" in
    *.*.*.*)
      local a="${ip%%.*}"
      local d="${ip##*.}"
      printf '%s.xx.xx.%s' "$a" "$d"
      ;;
    *:*)
      printf '%s:xxxx:...:%s' "${ip%%:*}" "${ip##*:}"
      ;;
    "") printf '(none)' ;;
    *) printf 'masked' ;;
  esac
}

sha256_file() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  if have shasum; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif have openssl; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  fi
}

write_atomic() {
  # write_atomic <path> (reads content from stdin)
  local target="$1"
  local dir
  dir="$(dirname "$target")"
  mkdir -p "$dir"
  if [ -L "$dir" ] || [ -L "$target" ] || [ -d "$target" ]; then
    echo "Refusing unsafe target: $target" >&2
    return 1
  fi
  local tmp="$dir/.aegis-tmp-$$-$RANDOM"
  cat > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$target"
}

# ---- JSON helper (JXA primary, Python/Node fallback) -----------------------

jxa_or_py_json_get() {
  local file="$1" keypath="$2"
  [ -f "$file" ] && [ ! -L "$file" ] || { printf ''; return; }
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$file" "$keypath" <<'EOF' 2>/dev/null || true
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
  } catch (e) { return ''; }
}
EOF
  elif [ -n "$PY" ]; then
    "$PY" - "$file" "$keypath" <<'EOF' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8-sig") as f:
        cur = json.load(f)
    for p in sys.argv[2].split("."):
        cur = cur.get(p) if isinstance(cur, dict) else None
    print("" if cur is None or isinstance(cur, (dict, list)) else str(cur))
except Exception:
    print("")
EOF
  fi
}

parse_json_str() {
  # parse_json_str <json_text> <dot.key>
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$1" "$2" <<'EOF' 2>/dev/null || true
function run(argv) {
  try {
    var cur = JSON.parse(argv[0]);
    var parts = argv[1].split('.');
    for (var i = 0; i < parts.length; i++) {
      if (cur === null || typeof cur !== 'object') return '';
      cur = cur[parts[i]];
    }
    if (cur === undefined || cur === null || typeof cur === 'object') return '';
    return String(cur);
  } catch (e) { return ''; }
}
EOF
  elif [ -n "$PY" ]; then
    "$PY" - "$1" "$2" <<'EOF' 2>/dev/null || true
import json, sys
try:
    cur = json.loads(sys.argv[1])
    for p in sys.argv[2].split("."):
        cur = cur.get(p) if isinstance(cur, dict) else None
    print("" if cur is None or isinstance(cur, (dict, list)) else str(cur))
except Exception:
    print("")
EOF
  fi
}

# ---- System Proxy & Hidden Proxy Audit -------------------------------------

SYS_PROXY_CFG=0
SYS_PROXY_HTTP=""
SYS_PROXY_HTTPS=""
SYS_PROXY_DISPLAY=""

detect_system_proxy() {
  SYS_PROXY_CFG=0
  SYS_PROXY_HTTP=""
  SYS_PROXY_HTTPS=""
  SYS_PROXY_DISPLAY=""
  if have scutil; then
    local sc
    sc="$(scutil --proxy 2>/dev/null || true)"
    local http_en http_host http_port https_en https_host https_port socks_en socks_host socks_port
    http_en="$(printf '%s\n' "$sc" | awk '/HTTPEnable/{print $3; exit}')"
    http_host="$(printf '%s\n' "$sc" | awk '/HTTPProxy /{print $3; exit}')"
    http_port="$(printf '%s\n' "$sc" | awk '/HTTPPort /{print $3; exit}')"
    https_en="$(printf '%s\n' "$sc" | awk '/HTTPSEnable/{print $3; exit}')"
    https_host="$(printf '%s\n' "$sc" | awk '/HTTPSProxy /{print $3; exit}')"
    https_port="$(printf '%s\n' "$sc" | awk '/HTTPSPort /{print $3; exit}')"
    socks_en="$(printf '%s\n' "$sc" | awk '/SOCKSEnable/{print $3; exit}')"
    socks_host="$(printf '%s\n' "$sc" | awk '/SOCKSProxy /{print $3; exit}')"
    socks_port="$(printf '%s\n' "$sc" | awk '/SOCKSPort /{print $3; exit}')"

    if [ "$http_en" = "1" ] && [ -n "$http_host" ] && [ -n "$http_port" ]; then
      SYS_PROXY_HTTP="http://${http_host}:${http_port}"
    fi
    if [ "$https_en" = "1" ] && [ -n "$https_host" ] && [ -n "$https_port" ]; then
      SYS_PROXY_HTTPS="http://${https_host}:${https_port}"
    fi
    if [ -z "$SYS_PROXY_HTTPS" ] && [ -n "$SYS_PROXY_HTTP" ]; then
      SYS_PROXY_HTTPS="$SYS_PROXY_HTTP"
    fi
    if [ -z "$SYS_PROXY_HTTPS" ] && [ "$socks_en" = "1" ] && [ -n "$socks_host" ] && [ -n "$socks_port" ]; then
      SYS_PROXY_HTTP="socks5://${socks_host}:${socks_port}"
      SYS_PROXY_HTTPS="$SYS_PROXY_HTTP"
    fi
  fi

  if [ -z "$SYS_PROXY_HTTPS" ]; then
    local env_px="${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-${ALL_PROXY:-${all_proxy:-}}}}}}"
    if [ -n "$env_px" ]; then
      SYS_PROXY_HTTP="$env_px"
      SYS_PROXY_HTTPS="$env_px"
    fi
  fi

  if [ -n "$SYS_PROXY_HTTPS" ]; then
    SYS_PROXY_CFG=1
    SYS_PROXY_DISPLAY="$(printf '%s' "$SYS_PROXY_HTTPS" | sed 's|://[^@/]*@|://***@|')"
  fi
}

count_hidden_proxies() {
  local count=0
  for v in HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NPM_CONFIG_PROXY NPM_CONFIG_HTTPS_PROXY; do
    eval "val=\${$v:-}"
    [ -n "$val" ] && count=$((count + 1))
  done
  for f in "$HOME_DIR/.gitconfig" "$HOME_DIR/.config/git/config" "$HOME_DIR/.npmrc" "$HOME_DIR/.zshrc" "$HOME_DIR/.zprofile" "$HOME_DIR/.bashrc" "$HOME_DIR/.bash_profile"; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    if grep -Eiq '^[[:space:]]*(https?-proxy|proxy)[[:space:]]*=|(http_proxy|https_proxy|all_proxy)[[:space:]]*=' "$f" 2>/dev/null; then
      count=$((count + 1))
    fi
  done
  printf '%d' "$count"
}

# ---- Network Check ---------------------------------------------------------

LAST_NET_CHECKED=0
NET_ROUTE="direct"
NET_VERIFIED=0
NET_MASKED_IP="(none)"
NET_COUNTRY=""
NET_COLO=""
NET_ANTHROPIC_DETAIL=""
NET_TZ="UTC"
NET_LOCALE="en_US.UTF-8"
NET_DISAGREE=0
NET_IPV6_STATUS="not_available"
NET_STUN_STATUS="not_available"
NET_DNS_STATUS="unavailable"
NET_TYPE="unknown"
NET_ORG=""
NET_PROXY_SPLIT=0

run_curl_route() {
  local mode="$1"
  shift
  if [ "$mode" = "direct" ]; then
    env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u http_proxy -u https_proxy -u all_proxy NO_PROXY='*' no_proxy='*' \
      curl -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
  else
    if [ "$SYS_PROXY_CFG" -eq 1 ]; then
      HTTP_PROXY="$SYS_PROXY_HTTP" HTTPS_PROXY="$SYS_PROXY_HTTPS" NO_PROXY="127.0.0.1,localhost,::1" \
        curl -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
    else
      curl -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
    fi
  fi
}

probe_anthropic() {
  local mode="$1"
  local out code
  out="$(run_curl_route "$mode" --request POST --header "content-type: application/json" --header "anthropic-version: 2023-06-01" --data "{}" --write-out "\n__code__:%{http_code}" --url "https://api.anthropic.com/v1/messages" || true)"
  code="$(printf '%s\n' "$out" | sed -n 's/^__code__:\([0-9][0-9][0-9]\)$/\1/p' | tail -n 1)"
  [ -z "$code" ] && code="000"
  printf '%s' "$code"
}

is_anthropic_code_allowed() {
  case "$1" in
    400|401|409|422|429|200|201|202|204) return 0 ;;
    *) return 1 ;;
  esac
}

country_to_locale() {
  case "$1" in
    AU) printf 'en_AU.UTF-8' ;;
    CA) printf 'en_CA.UTF-8' ;;
    GB) printf 'en_GB.UTF-8' ;;
    HK) printf 'en_HK.UTF-8' ;;
    IE) printf 'en_IE.UTF-8' ;;
    IN) printf 'en_IN.UTF-8' ;;
    NZ) printf 'en_NZ.UTF-8' ;;
    PH) printf 'en_PH.UTF-8' ;;
    SG) printf 'en_SG.UTF-8' ;;
    ZA) printf 'en_ZA.UTF-8' ;;
    *)  printf 'en_US.UTF-8' ;;
  esac
}

country_fallback_tz() {
  case "$1" in
    NL) printf 'Europe/Amsterdam' ;;
    DE) printf 'Europe/Berlin' ;;
    FR) printf 'Europe/Paris' ;;
    GB) printf 'Europe/London' ;;
    US) printf 'America/New_York' ;;
    CA) printf 'America/Toronto' ;;
    SG) printf 'Asia/Singapore' ;;
    JP) printf 'Asia/Tokyo' ;;
    KR) printf 'Asia/Seoul' ;;
    FI) printf 'Europe/Helsinki' ;;
    SE) printf 'Europe/Stockholm' ;;
    PL) printf 'Europe/Warsaw' ;;
    *)  printf 'UTC' ;;
  esac
}

test_udp_stun_macos() {
  local expected_ip="$1"
  if [ -n "$PY" ]; then
    "$PY" - "$expected_ip" <<'EOF' 2>/dev/null || printf 'not_available'
import os, socket, struct, sys
exp = sys.argv[1].strip()
tx = os.urandom(12)
pkt = struct.pack("!HHI", 0x0001, 0, 0x2112A442) + tx
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3.0)
try:
    s.sendto(pkt, ("stun.l.google.com", 19302))
    data, _ = s.recvfrom(1500)
    if len(data) < 20 or data[4:8] != b"\x21\x12\xa4\x42" or data[8:20] != tx:
        print("not_available"); sys.exit(0)
    off = 20
    found = ""
    while off + 4 <= len(data):
        atype, alen = struct.unpack("!HH", data[off:off+4])
        val = data[off+4:off+4+alen]
        if atype == 0x0020 and alen >= 8 and val[1] == 1:
            mc = b"\x21\x12\xa4\x42"
            found = ".".join(str(val[4+i] ^ mc[i]) for i in range(4))
            break
        elif atype == 0x0001 and alen >= 8 and val[1] == 1:
            found = ".".join(str(val[4+i]) for i in range(4))
        off += 4 + ((alen + 3) & ~3)
    if not found:
        print("not_available")
    elif found == exp:
        print("same_as_https")
    else:
        print("different_from_https")
except Exception:
    print("not_available")
finally:
    s.close()
EOF
    return
  fi
  printf 'not_available'
}

run_network_check() {
  detect_system_proxy
  local sys_trace="" dir_trace="" sys_ip="" sys_loc="" dir_ip="" dir_loc=""
  if [ "$SYS_PROXY_CFG" -eq 1 ]; then
    sys_trace="$(run_curl_route system --url "https://cloudflare.com/cdn-cgi/trace" || true)"
    sys_ip="$(printf '%s\n' "$sys_trace" | sed -n 's/^ip=//p' | head -n 1)"
    sys_loc="$(printf '%s\n' "$sys_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
  fi
  dir_trace="$(run_curl_route direct --url "https://cloudflare.com/cdn-cgi/trace" || true)"
  dir_ip="$(printf '%s\n' "$dir_trace" | sed -n 's/^ip=//p' | head -n 1)"
  dir_loc="$(printf '%s\n' "$dir_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"

  NET_PROXY_SPLIT=0
  if [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$sys_ip" ] && [ -n "$dir_ip" ] && [ "$sys_ip" != "$dir_ip" ]; then
    NET_PROXY_SPLIT=1
  fi

  local sys_code="000" dir_code="000"
  if [ "$SYS_PROXY_CFG" -eq 1 ]; then sys_code="$(probe_anthropic system)"; fi
  dir_code="$(probe_anthropic direct)"

  local chosen="direct" chosen_trace="$dir_trace" chosen_code="$dir_code"
  if [ "$ROUTE_PREF" = "system" ]; then
    chosen="system"; chosen_trace="$sys_trace"; chosen_code="$sys_code"
  elif [ "$ROUTE_PREF" = "direct" ]; then
    chosen="direct"
  else
    if [ "$SYS_PROXY_CFG" -eq 1 ] && is_anthropic_code_allowed "$sys_code"; then
      chosen="system"; chosen_trace="$sys_trace"; chosen_code="$sys_code"
    elif is_anthropic_code_allowed "$dir_code"; then
      chosen="direct"; chosen_trace="$dir_trace"; chosen_code="$dir_code"
    elif [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$sys_ip" ]; then
      chosen="system"; chosen_trace="$sys_trace"; chosen_code="$sys_code"
    fi
  fi

  NET_ROUTE="$chosen"
  local eg_ip eg_loc eg_colo
  eg_ip="$(printf '%s\n' "$chosen_trace" | sed -n 's/^ip=//p' | head -n 1)"
  eg_loc="$(printf '%s\n' "$chosen_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
  eg_colo="$(printf '%s\n' "$chosen_trace" | sed -n 's/^colo=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"

  NET_COUNTRY="$eg_loc"
  NET_COLO="$eg_colo"
  NET_MASKED_IP="$(mask_ip "$eg_ip")"
  if is_anthropic_code_allowed "$chosen_code"; then
    NET_VERIFIED=1
    NET_ANTHROPIC_DETAIL="HTTP $chosen_code"
  elif [ "$chosen_code" = "403" ]; then
    NET_VERIFIED=0
    NET_ANTHROPIC_DETAIL="HTTP 403 Blocked"
  else
    NET_VERIFIED=0
    NET_ANTHROPIC_DETAIL="HTTP $chosen_code"
  fi

  # GeoIP & IPAPI reputation
  local geo_json rep_json geo_cc geo_tz rep_tz rep_type rep_org
  geo_json="$(run_curl_route "$chosen" --url "https://reallyfreegeoip.org/json/" || true)"
  geo_cc="$(parse_json_str "$geo_json" "country_code" | tr '[:lower:]' '[:upper:]')"
  geo_tz="$(parse_json_str "$geo_json" "time_zone")"

  if [ -n "$eg_ip" ]; then
    rep_json="$(run_curl_route "$chosen" --header "Accept: application/json" --url "https://api.ipapi.is/?q=$eg_ip" || true)"
    rep_tz="$(parse_json_str "$rep_json" "location.timezone")"
    [ -z "$rep_tz" ] && rep_tz="$(parse_json_str "$rep_json" "timezone")"
    rep_type="$(parse_json_str "$rep_json" "asn.type" | tr '[:upper:]' '[:lower:]')"
    rep_org="$(parse_json_str "$rep_json" "asn.org")"
    [ -z "$rep_org" ] && rep_org="$(parse_json_str "$rep_json" "asn")"
    local is_dc
    is_dc="$(parse_json_str "$rep_json" "is_datacenter")"
    if [ "$is_dc" = "true" ] || [ "$rep_type" = "hosting" ] || printf '%s' "$rep_org" | grep -Eiq 'amazon|azure|cloud|digitalocean|linode|vultr|ovh|hetzner|hosting|datacenter|colo|choopa|oracle|contabo|leaseweb|aeza'; then
      NET_TYPE="datacenter"
    elif [ -n "$rep_org" ]; then
      NET_TYPE="isp"
    fi
    NET_ORG="$rep_org"
  fi

  NET_DISAGREE=0
  if [ -n "$eg_loc" ] && [ -n "$geo_cc" ] && [ "$eg_loc" != "$geo_cc" ]; then
    NET_DISAGREE=1
    NET_TZ="UTC"
    NET_LOCALE="en_US.UTF-8"
  else
    local cand_tz="$geo_tz"
    [ -z "$cand_tz" ] && cand_tz="$rep_tz"
    if printf '%s' "$cand_tz" | grep -Eq '^[A-Za-z0-9/_+-]{2,64}$'; then
      NET_TZ="$cand_tz"
    else
      NET_TZ="$(country_fallback_tz "$eg_loc")"
    fi
    NET_LOCALE="$(country_to_locale "$eg_loc")"
  fi

  # IPv6 leak test
  local v6_trace v6_loc
  v6_trace="$(run_curl_route "$chosen" --ipv6 --url "https://cloudflare.com/cdn-cgi/trace" || true)"
  v6_loc="$(printf '%s\n' "$v6_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
  if [ -z "$v6_loc" ]; then
    NET_IPV6_STATUS="not_available"
  elif [ "$v6_loc" = "$eg_loc" ]; then
    NET_IPV6_STATUS="same_as_https"
  else
    NET_IPV6_STATUS="different_from_https"
  fi

  # UDP STUN
  if [ -n "$eg_ip" ]; then
    NET_STUN_STATUS="$(test_udp_stun_macos "$eg_ip")"
  fi

  # DNS leak
  local dns_ip=""
  if have nslookup; then
    dns_ip="$(nslookup -type=txt o-o.myaddr.l.google.com 2>/dev/null | sed -n 's/.*"\([0-9a-fA-F:.]*\)".*/\1/p' | head -n 1)"
  fi
  if [ -n "$dns_ip" ]; then
    NET_DNS_STATUS="observed ($dns_ip)"
    # mask raw DNS IP immediately
    NET_DNS_STATUS="observed ($(mask_ip "$dns_ip"))"
  else
    NET_DNS_STATUS="unavailable"
  fi

  LAST_NET_CHECKED=1
}

# ---- Runtime Profile & Transactional Backups -------------------------------

find_real_claude_cli() {
  local IFS=":"
  for d in $PATH "$HOME_DIR/.local/bin" "/opt/homebrew/bin" "/usr/local/bin" "$HOME_DIR/.npm-global/bin"; do
    [ -n "$d" ] || continue
    [ "${d%/}" = "$RUNTIME_BIN" ] && continue
    local cand="${d%/}/claude"
    [ -f "$cand" ] && [ -x "$cand" ] && [ ! -L "$cand" ] || continue
    if head -n 5 "$cand" 2>/dev/null | grep -Eq 'aegis-runtime-profile-v1|agenthaven-runtime-profile-v1'; then
      continue
    fi
    printf '%s' "$cand"
    return 0
  done
  return 1
}

apply_runtime_guard() {
  [ "$LAST_NET_CHECKED" -eq 1 ] || run_network_check
  local b_id
  b_id="$(date -u '+%Y%m%dT%H%M%SZ')-$$"
  local b_dir="$BACKUPS_DIR/$b_id"
  mkdir -p "$b_dir" "$RUNTIME_BIN"

  local zshrc="$HOME_DIR/.zshrc"
  if [ -f "$zshrc" ] && [ ! -L "$zshrc" ]; then
    cp -p "$zshrc" "$b_dir/zshrc.before"
    sha256_file "$zshrc" > "$b_dir/zshrc.before.sha256"
  fi

  local real_cli=""
  real_cli="$(find_real_claude_cli || true)"
  if [ -n "$real_cli" ]; then
    local wrap="$RUNTIME_BIN/claude"
    {
      echo "#!/bin/sh"
      echo "# aegis-runtime-profile-v1"
      echo "export TZ=\"$NET_TZ\""
      echo "export LANG=\"$NET_LOCALE\""
      echo "export LC_ALL=\"$NET_LOCALE\""
      echo "export LC_MESSAGES=\"$NET_LOCALE\""
      echo "export NODE_TLS_REJECT_UNAUTHORIZED=\"1\""
      echo "export GIT_SSL_NO_VERIFY=\"false\""
      echo "export NPM_CONFIG_STRICT_SSL=\"true\""
      echo "export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=\"1\""
      echo "export DISABLE_TELEMETRY=\"1\""
      echo "export DISABLE_ERROR_REPORTING=\"1\""
      echo "export DISABLE_BUG_COMMAND=\"1\""
      echo "export AEGIS_RUNTIME_PROFILE=\"1\""
      if [ "$NET_ROUTE" = "direct" ]; then
        echo "unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NPM_CONFIG_PROXY NPM_CONFIG_HTTPS_PROXY"
        echo "export NO_PROXY=\"*\""
        echo "export no_proxy=\"*\""
        echo "export GIT_CONFIG_COUNT=\"2\""
        echo "export GIT_CONFIG_KEY_0=\"http.proxy\""
        echo "export GIT_CONFIG_VALUE_0=\"\""
        echo "export GIT_CONFIG_KEY_1=\"https.proxy\""
        echo "export GIT_CONFIG_VALUE_1=\"\""
      else
        if [ "$SYS_PROXY_CFG" -eq 1 ]; then
          echo "export HTTP_PROXY=\"\${HTTP_PROXY:-$SYS_PROXY_HTTP}\""
          echo "export HTTPS_PROXY=\"\${HTTPS_PROXY:-$SYS_PROXY_HTTPS}\""
        fi
        echo "export NO_PROXY=\"127.0.0.1,localhost,::1\""
        echo "export no_proxy=\"127.0.0.1,localhost,::1\""
      fi
      echo "exec \"$real_cli\" \"\$@\""
    } | write_atomic "$wrap"
    chmod 0755 "$wrap"

    if [ ! -L "$zshrc" ]; then
      touch "$zshrc"
      if ! grep -Fq '# >>> aegis-claude runtime-profile >>>' "$zshrc" 2>/dev/null; then
        {
          cat "$zshrc"
          echo ""
          echo "# >>> aegis-claude runtime-profile >>>"
          echo "export PATH=\"$RUNTIME_BIN:\$PATH\""
          echo "# <<< aegis-claude runtime-profile <<<"
        } | write_atomic "$zshrc"
      fi
      sha256_file "$zshrc" > "$b_dir/zshrc.after.sha256"
    fi
  fi

  # Protected Claude Desktop launcher for macOS
  if [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    local desk_cmd="$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    {
      echo "#!/bin/sh"
      echo "# aegis-desktop-launcher-v1"
      echo "export TZ=\"$NET_TZ\""
      echo "export LANG=\"$NET_LOCALE\""
      echo "export LC_ALL=\"$NET_LOCALE\""
      if [ "$NET_ROUTE" = "system" ] && [ "$SYS_PROXY_CFG" -eq 1 ]; then
        echo "open -n -a \"Claude\" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp --proxy-server=\"$SYS_PROXY_HTTPS\""
      else
        echo "open -n -a \"Claude\" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp"
      fi
    } | write_atomic "$desk_cmd"
    chmod 0755 "$desk_cmd"
  fi

  {
    printf '{\n'
    printf '  "version": 1,\n'
    printf '  "updated_at": "%s",\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf '  "timezone": "%s",\n' "$NET_TZ"
    printf '  "locale": "%s",\n' "$NET_LOCALE"
    printf '  "observed_country": "%s",\n' "$NET_COUNTRY"
    printf '  "network_policy": "%s",\n' "$NET_ROUTE"
    printf '  "network_verified": %s\n' "$([ "$NET_VERIFIED" -eq 1 ] && echo true || echo false)"
    printf '}\n'
  } | write_atomic "$RUNTIME_DIR/profile.json"

  printf '{"id":"%s","sealed":true}\n' "$b_id" | write_atomic "$b_dir/manifest.json"
  ui_section "$(tr_text "Защита включена" "Protection Enabled")"
  ui_badge ok "Backup ID" "$b_id"
  ui_badge ok "Runtime Profile" "TZ=$NET_TZ · $NET_LOCALE · Policy=$NET_ROUTE"
}

restore_backup_macos() {
  local target_dir=""
  if [ -d "$BACKUPS_DIR" ]; then
    target_dir="$(ls -1dt "$BACKUPS_DIR"/* 2>/dev/null | head -n 1 || true)"
  fi
  if [ -z "$target_dir" ] || [ ! -f "$target_dir/manifest.json" ]; then
    ui_badge info "Restore" "$(tr_text "Точек отката пока нет" "No backups found")"
    return 0
  fi
  if [ "$APPLY" -ne 1 ]; then
    ui_badge info "Restore Preview" "$(basename "$target_dir") (--apply to restore)"
    return 0
  fi
  local zshrc="$HOME_DIR/.zshrc"
  if [ -f "$target_dir/zshrc.before" ] && [ ! -L "$zshrc" ]; then
    if [ "$FORCE" -ne 1 ] && [ -f "$target_dir/zshrc.after.sha256" ] && [ -f "$zshrc" ]; then
      local curr_sha exp_sha
      curr_sha="$(sha256_file "$zshrc")"
      exp_sha="$(cat "$target_dir/zshrc.after.sha256")"
      if [ "$curr_sha" != "$exp_sha" ]; then
        ui_badge err "Restore" "$zshrc changed after repair; pass --force to overwrite"
        return 2
      fi
    fi
    cat "$target_dir/zshrc.before" | write_atomic "$zshrc"
  fi
  rm -f "$RUNTIME_BIN/claude" "$RUNTIME_DIR/profile.json" "$RUNTIME_DIR/Launch-ClaudeDesktop.command"
  ui_badge ok "Restore" "$(tr_text "Исходное состояние восстановлено" "Original state restored")"
}

show_check_screen() {
  ui_header "$(tr_text "Полная диагностика среды и утечек" "Full Environment & Leak Diagnostic")"
  if [ "$WITH_NETWORK" -eq 1 ]; then
    printf '\n  %s◌ %s%s\n' "$C_MUTED" "$(tr_text "Проверка маршрутов Cloudflare, Anthropic API, IPv6, STUN и ASN..." "Probing Cloudflare, Anthropic API, IPv6, STUN & ASN...")" "$C_RESET"
    run_network_check
    ui_section "$(tr_text "Сетевой выход и Anthropic API" "Network Egress & Anthropic Route")"
    if [ "$NET_VERIFIED" -eq 1 ]; then
      ui_badge ok "Anthropic API" "$(tr_text "Разрешён" "Allowed") ($NET_ANTHROPIC_DETAIL · $NET_COUNTRY $NET_COLO · $NET_ROUTE · $NET_MASKED_IP)"
    else
      ui_badge err "Anthropic API" "$(tr_text "Заблокирован / Недоступен" "Blocked / Unreachable") ($NET_ANTHROPIC_DETAIL · $NET_COUNTRY)"
    fi
    ui_badge "$([ "$NET_DISAGREE" -eq 1 ] && echo warn || echo ok)" "Regional Profile" "TZ=$NET_TZ · Locale=$NET_LOCALE"
    ui_badge "$([ "$NET_TYPE" = "datacenter" ] && echo warn || echo ok)" "IP / ASN Type" "$NET_TYPE ${NET_ORG:+($NET_ORG)}"
    ui_badge "$([ "$NET_IPV6_STATUS" = "different_from_https" ] && echo err || echo ok)" "IPv6 Egress" "$NET_IPV6_STATUS"
    ui_badge "$([ "$NET_STUN_STATUS" = "different_from_https" ] && echo warn || echo ok)" "UDP / WebRTC (STUN)" "$NET_STUN_STATUS"
    ui_badge info "System DNS" "$NET_DNS_STATUS"
  fi

  ui_section "$(tr_text "Локальная среда macOS" "Local macOS Environment")"
  local sys_tz=""
  if [ -L /etc/localtime ]; then
    sys_tz="$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')"
  fi
  ui_badge info "macOS Timezone" "${sys_tz:-unknown}"
  local hp_count
  hp_count="$(count_hidden_proxies)"
  ui_badge "$([ "$hp_count" -eq 0 ] && echo ok || echo warn)" "Hidden Proxies" "Found: $hp_count"
  if [ -f "$RUNTIME_DIR/profile.json" ]; then
    local ptz
    ptz="$(jxa_or_py_json_get "$RUNTIME_DIR/profile.json" "timezone")"
    ui_badge active "Runtime Guard" "Active (TZ=${ptz:-UTC})"
  else
    ui_badge muted "Runtime Guard" "$(tr_text "Выключен" "Inactive")"
  fi
}

launch_protected_desktop_macos() {
  if [ -x "$RUNTIME_DIR/Launch-ClaudeDesktop.command" ]; then
    "$RUNTIME_DIR/Launch-ClaudeDesktop.command"
    ui_badge ok "Claude Desktop" "$(tr_text "Запущен с защитой TZ и WebRTC UDP" "Launched with TZ & WebRTC UDP protection")"
  elif [ -d "/Applications/Claude.app" ] || [ -d "$HOME_DIR/Applications/Claude.app" ]; then
    TZ="UTC" LANG="en_US.UTF-8" open -n -a "Claude" --args --force-webrtc-ip-handling-policy=disable_non_proxied_udp
    ui_badge ok "Claude Desktop" "$(tr_text "Запущен с базовой защитой WebRTC UDP" "Launched with WebRTC UDP protection")"
  else
    ui_badge err "Claude Desktop" "$(tr_text "Claude.app не найден в /Applications" "Claude.app not found in /Applications")"
  fi
}

init_lang

# ---- CLI Dispatch ----------------------------------------------------------

case "$ACTION" in
  check)
    if [ "$AS_JSON" -eq 1 ]; then
      [ "$WITH_NETWORK" -eq 1 ] && run_network_check
      printf '{"version":"2.0.0","ip_address_suppressed":true,"route":"%s","verified":%s,"country":"%s","timezone":"%s","ipv6":"%s","stun":"%s"}\n' \
        "$NET_ROUTE" "$([ "$NET_VERIFIED" -eq 1 ] && echo true || echo false)" "$NET_COUNTRY" "$NET_TZ" "$NET_IPV6_STATUS" "$NET_STUN_STATUS"
    else
      show_check_screen
    fi
    exit 0
    ;;
  repair)
    if [ "$APPLY" -eq 1 ]; then
      apply_runtime_guard
    else
      WITH_NETWORK=1 show_check_screen
      printf '\n  PREVIEW mode: pass --apply to write Runtime Profile.\n'
    fi
    exit 0
    ;;
  restore)
    restore_backup_macos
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
    launch_protected_desktop_macos
    exit 0
    ;;
esac

# ---- Interactive TUI -------------------------------------------------------

SEL=0
while true; do
  clear 2>/dev/null || printf '\n\n'
  ui_header
  printf '\n'
  if [ -f "$RUNTIME_DIR/profile.json" ]; then
    ptz="$(jxa_or_py_json_get "$RUNTIME_DIR/profile.json" "timezone")"
    ppol="$(jxa_or_py_json_get "$RUNTIME_DIR/profile.json" "network_policy")"
    ui_badge active "Runtime Guard" "Active (TZ=${ptz:-UTC} · Policy=${ppol:-direct})"
  else
    ui_badge muted "Runtime Guard" "$(tr_text "Выключена — выберите [2] для настройки" "Inactive — choose [2] to enable")"
  fi
  if [ "$LAST_NET_CHECKED" -eq 1 ]; then
    ui_badge "$([ "$NET_VERIFIED" -eq 1 ] && echo ok || echo err)" "Anthropic Route" "$NET_COUNTRY ($NET_COLO) · $NET_ANTHROPIC_DETAIL · IPv6:$NET_IPV6_STATUS · UDP:$NET_STUN_STATUS"
  fi

  printf '\n  %s────────────────────────────────────────────────────────────────────%s\n' "$C_BORDER" "$C_RESET"
  M0="$(tr_text "Полная диагностика сети, утечек и среды" "Full Network, Leak & Environment Diagnostic")"
  M1="$(tr_text "Включить защиту среды (Runtime Profile + Конфиги)" "Enable Runtime Guard (CLI + Desktop Protection)")"
  M2="$(tr_text "Запустить Claude Desktop в защищённом режиме" "Launch Claude Desktop (Protected Mode)")"
  M3="$(tr_text "Сбросить локальные идентификаторы Claude" "Reset Local Claude Device Identifiers")"
  M4="$(tr_text "Откатить изменения из бэкапа (Restore)" "Restore from Transactional Backup")"
  M5="$(tr_text "Выход" "Exit")"

  idx=0
  for label in "$M0" "$M1" "$M2" "$M3" "$M4" "$M5"; do
    num=$((idx + 1))
    if [ "$idx" -eq "$SEL" ]; then
      printf '  %s❯ [%d] %s%s\n' "$C_ACCENT_B" "$num" "$label" "$C_RESET"
    else
      printf '    [%d] %s\n' "$num" "$label"
    fi
    idx=$((idx + 1))
  done
  printf '  %s────────────────────────────────────────────────────────────────────%s\n' "$C_BORDER" "$C_RESET"
  printf '  %s%s%s\n' "$C_MUTED" "$(tr_text "[↑/↓] Навигация · [Enter] Выбор · [1..6] Быстро · [L] Рус/Eng · [Q] Выход" "[↑/↓] Navigate · [Enter] Select · [1..6] Quick · [L] Eng/Рус · [Q] Quit")" "$C_RESET"

  IFS= read -rsn1 key || exit 0
  if [ "$key" = "$ESC" ]; then
    IFS= read -rsn2 -t 1 rest || rest=""
    case "$rest" in
      "[A") SEL=$(( (SEL + 5) % 6 )) ;;
      "[B") SEL=$(( (SEL + 1) % 6 )) ;;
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
    6|q|Q) printf '\n'; exit 0 ;;
    l|L) toggle_lang; continue ;;
  esac

  case "$action_pick" in
    0)
      SEL=0; clear 2>/dev/null || true
      WITH_NETWORK=1 show_check_screen
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    1)
      SEL=1; clear 2>/dev/null || true
      WITH_NETWORK=1 show_check_screen
      printf '\n  %s? %s [Y/n]: %s' "$C_ACCENT_B" "$(tr_text "Применить защиту Runtime Profile (с точкой отката Backup)?" "Apply Runtime Profile protection (with Backup)?")" "$C_RESET"
      read -r yn || yn="n"
      case "$yn" in
        ""|y|Y|1) apply_runtime_guard ;;
      esac
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    2)
      SEL=2; clear 2>/dev/null || true
      ui_header
      printf '\n'
      launch_protected_desktop_macos
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    3)
      SEL=3; clear 2>/dev/null || true
      bash "$SCRIPT_DIR/reset-claude-identity.command"
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    4)
      SEL=4; clear 2>/dev/null || true
      ui_header
      printf '\n  %s? %s [y/N]: %s' "$C_ACCENT_B" "$(tr_text "Восстановить исходный ~/.zshrc и удалить обёртки из последнего бэкапа?" "Restore ~/.zshrc and remove wrappers from latest backup?")" "$C_RESET"
      read -r yn || yn="n"
      case "$yn" in
        y|Y|1) APPLY=1 restore_backup_macos; APPLY=0 ;;
      esac
      printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите Enter для возврата в меню..." "Press Enter to return to menu...")" "$C_RESET"
      read -r _ || true
      ;;
    5)
      printf '\n'
      exit 0
      ;;
  esac
done
