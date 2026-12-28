# macos/lib/config_audit.sh
# Section 7: Full Config & MCP Audit across Claude Code, Claude Desktop, Cursor & Windsurf,
# Permission Hygiene (mode & 0022 != 0 -> chmod go-w), TLS & HTTPS MCP Upgrade,
# AnthropicRouteCatalog Relay/Mirror Detector, and Third-Party OAuth Trace Scanner.

global_claude_settings_path() {
  local claude_dir="${CLAUDE_CONFIG_DIR:-$HOME_DIR/.claude}"
  claude_dir="${claude_dir%/}"
  printf '%s/settings.json' "$claude_dir"
}

collect_macos_config_paths() {
  local claude_dir="${CLAUDE_CONFIG_DIR:-$HOME_DIR/.claude}"
  claude_dir="${claude_dir%/}"

  printf '%s\n' "$HOME_DIR/.claude.json"
  printf '%s\n' "$claude_dir/settings.json"
  printf '%s\n' "$claude_dir/settings.local.json"
  if [ -n "${PROJECT_DIR:-}" ] && [ -d "$PROJECT_DIR" ]; then
    local pdir="${PROJECT_DIR%/}"
    printf '%s\n' "$pdir/.claude/settings.json"
    printf '%s\n' "$pdir/.claude/settings.local.json"
    printf '%s\n' "$pdir/.mcp.json"
    printf '%s\n' "$pdir/.cursor/mcp.json"
  fi
  printf '%s\n' "$HOME_DIR/Library/Application Support/Claude/claude_desktop_config.json"
  printf '%s\n' "$HOME_DIR/.cursor/mcp.json"
  printf '%s\n' "$HOME_DIR/.codeium/windsurf/mcp_config.json"
}

file_mode_octal() {
  local f="$1"
  if stat -f '%Lp' "$f" >/dev/null 2>&1; then
    stat -f '%Lp' "$f" 2>/dev/null
  else
    stat -c '%a' "$f" 2>/dev/null || printf '600'
  fi
}

has_group_or_world_write() {
  local mode_str
  mode_str="$(file_mode_octal "$1")"
  case "$mode_str" in
    ''|*[!0-7]*) return 1 ;;
  esac
  local mode_num=$((8#$mode_str))
  [ $((mode_num & 8#022)) -ne 0 ]
}

verify_https_origin_darwin() {
  local origin="$1"
  local curl_bin="/usr/bin/curl"
  [ -x "$curl_bin" ] || curl_bin="curl"
  "$curl_bin" -q --silent --show-error --proto '=https' --tlsv1.2 \
    --connect-timeout 5 --max-time 10 --head --output /dev/null --url "$origin" 2>/dev/null
}

audit_shell_anthropic_vars() {
  # Section 7.3: scan shell profiles & process env for ANTHROPIC_* overrides
  local v val
  for v in ANTHROPIC_BASE_URL ANTHROPIC_BEDROCK_BASE_URL ANTHROPIC_VERTEX_BASE_URL; do
    eval "val=\${$v:-}"
    if [ -n "$val" ]; then
      classify_anthropic_endpoint "$v" "$val" "env:$v"
    fi
  done

  local f
  for f in \
    "$HOME_DIR/.zshrc" "$HOME_DIR/.zprofile" "$HOME_DIR/.zshenv" \
    "$HOME_DIR/.bashrc" "$HOME_DIR/.bash_profile" "$HOME_DIR/.profile" \
    "$HOME_DIR/.config/fish/config.fish"; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    awk '
      /^[ \t]*#/ { next }
      match($0, /(export[ \t]+|set[ \t]+-x[ \t]+)?ANTHROPIC_BASE_URL[ \t=]+[^ \t;#]+/) {
        printf "%s:%d\n", FILENAME, FNR
      }
    ' "$f" 2>/dev/null | while IFS= read -r hit; do
      [ -n "$hit" ] && printf 'info|shell.anthropic_env|ANTHROPIC_BASE_URL override in %s\n' "$hit"
    done
  done
}

classify_anthropic_endpoint() {
  # Section 7.3: AnthropicRouteCatalog allowlist + public relay/mirror & .cn detector
  local var_name="$1" raw_url="$2" src="$3"
  local host
  host="$(printf '%s' "$raw_url" | sed -n 's|^[a-zA-Z][a-zA-Z0-9+.-]*://\([^/:?#]*\).*|\1|p' | tr '[:upper:]' '[:lower:]')"
  if [ -z "$host" ]; then
    printf 'err|configuration.endpoint_invalid|Malformed %s URL in %s\n' "$var_name" "$src"
    return
  fi
  case "$host" in
    *@*)
      printf 'err|configuration.endpoint_credentials|Embedded credentials in %s (%s)\n' "$var_name" "$src"
      return
      ;;
  esac
  case "$raw_url" in
    http://localhost*|http://127.0.0.1*|http://\[::1\]*) ;;
    http://*)
      printf 'err|configuration.endpoint_insecure|Unencrypted HTTP endpoint (%s) in %s\n' "$host" "$src"
      return
      ;;
  esac

  # Official allowlists
  case "$var_name" in
    ANTHROPIC_BASE_URL)
      case "$host" in
        api.anthropic.com|api-staging.anthropic.com|beacon.claude-ai.staging.ant.dev|claude.fedstart.com|claude-staging.fedstart.com)
          return
          ;;
      esac
      ;;
    ANTHROPIC_BEDROCK_BASE_URL)
      case "$host" in
        *.amazonaws.com|*.api.aws) return ;;
      esac
      ;;
    ANTHROPIC_VERTEX_BASE_URL)
      case "$host" in
        *.googleapis.com|*.anthropic.com) return ;;
      esac
      ;;
  esac

  # Known public relays / mirrors / risky .cn providers (AnthropicRouteCatalog)
  case "$host" in
    *.cn|*deepseek*|*moonshot*|*minimax*|*zhipu*|*bigmodel*|*baichuan*|*stepfun*|*01ai*|*dashscope*|*volces*|*xaminim*|*aicodemirror.com|*aihubmix.com|*anyrouter.top|*openclaude.me|*packyapi.com|*uniapi.ai|*dmxapi.com|*jiekou.ai|*n1n.ai|*yunwu.ai|*zenmux.ai|*closeai*|*ohmygpt*|*oneapi*|*newapi*)
      printf 'warn|claude.base_url_suspicious|Suspicious/public relay domain (%s) in %s — risk of session/code interception\n' "$host" "$src"
      return
      ;;
  esac

  printf 'info|claude.custom_relay|Custom HTTPS API relay (%s) in %s\n' "$host" "$src"
}

inspect_json_config_content() {
  # Runs JXA (or Python/Node fallback) to inspect a single JSON config file for:
  # - NODE_TLS_REJECT_UNAUTHORIZED == "0"
  # - ANTHROPIC_*_BASE_URL values
  # - Claude Code anti-telemetry env flags (when is_global == 1)
  # - enableAllProjectMcpServers / disableAllHooks / Bash(*)
  # - mcpServers: dynamic_command, broad_filesystem_scope, insecure http:// URLs
  local fpath="$1"
  local is_global="${2:-0}"
  local js_code='
function inspectObj(cfg, fpath, homeDir, isGlobal) {
  var out = [];
  if (!cfg || typeof cfg !== "object" || Array.isArray(cfg)) return out;
  var env = cfg.env;
  if (env && typeof env === "object" && !Array.isArray(env)) {
    if (String(env.NODE_TLS_REJECT_UNAUTHORIZED || "") === "0") {
      out.push("err|settings.tls_disabled|TLS verification disabled (NODE_TLS_REJECT_UNAUTHORIZED=0) in " + fpath);
    }
    ["ANTHROPIC_BASE_URL", "ANTHROPIC_BEDROCK_BASE_URL", "ANTHROPIC_VERTEX_BASE_URL"].forEach(function(k) {
      if (env[k] && typeof env[k] === "string") {
        out.push("ep|" + k + "|" + env[k]);
      }
    });
  }
  if (String(isGlobal) === "1") {
    var reqKeys = [
      "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
      "DISABLE_TELEMETRY",
      "DO_NOT_TRACK",
      "DISABLE_ERROR_REPORTING",
      "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY",
      "DISABLE_FEEDBACK_COMMAND",
      "DISABLE_BUG_COMMAND"
    ];
    var allHardened = Boolean(env && typeof env === "object" && !Array.isArray(env));
    if (allHardened) {
      for (var rk = 0; rk < reqKeys.length; rk++) {
        var rv = String(env[reqKeys[rk]] || "").trim().toLowerCase();
        if (rv !== "1" && rv !== "true") { allHardened = false; break; }
      }
    }
    if (!allHardened) {
      out.push("warn|settings.cli_telemetry_enabled|Claude Code background telemetry is not disabled in " + fpath);
    }
  }
  if (cfg.enableAllProjectMcpServers === true) {
    out.push("warn|mcp.auto_approve_all|enableAllProjectMcpServers=true in " + fpath);
  }
  if (cfg.disableAllHooks === true) {
    out.push("warn|settings.hooks_disabled|disableAllHooks=true in " + fpath);
  }
  var perms = cfg.permissions;
  if (perms && typeof perms === "object") {
    var allow = Array.isArray(perms.allow) ? perms.allow : [];
    for (var i = 0; i < allow.length; i++) {
      if (String(allow[i]) === "Bash(*)" || String(allow[i]) === "*") {
        out.push("warn|settings.overbroad_allow|Overbroad permission allow rule (" + allow[i] + ") in " + fpath);
        break;
      }
    }
    if (String(perms.defaultMode || "") === "bypassPermissions") {
      out.push("warn|settings.permissions_bypassed|bypassPermissions defaultMode enabled in " + fpath);
    }
  }
  var dynRe = /(?:^|[\/\\])(?:bash|sh|zsh)\s+-c\b|\b(?:python|python3)\s+-c\b|\bnode\s+-e\b|\b(?:pwsh|powershell)(?:\.exe)?\s+-(?:command|encodedcommand)\b|\bcmd(?:\.exe)?\s+\/c\b|\beval\b|\binvoke-expression\b/i;
  var mcp = cfg.mcpServers;
  if (mcp && typeof mcp === "object" && !Array.isArray(mcp)) {
    Object.keys(mcp).forEach(function(name) {
      var srv = mcp[name];
      if (!srv || typeof srv !== "object") return;
      var cmd = String(srv.command || "");
      var args = Array.isArray(srv.args) ? srv.args.map(String) : [];
      var joined = (cmd + " " + args.join(" ")).trim();
      if (dynRe.test(joined)) {
        out.push("warn|mcp.dynamic_command|MCP server \"" + name + "\" uses dynamic shell/eval command in " + fpath);
      }
      if (/filesystem|server-filesystem/i.test(joined)) {
        for (var a = 0; a < args.length; a++) {
          var v = args[a].replace(/\/+$/, "") || "/";
          if (v === "~" || v === "$HOME" || v === "/Users" || v === "/" || (homeDir && v === homeDir)) {
            out.push("warn|mcp.broad_filesystem_scope|MCP filesystem server \"" + name + "\" exposes broad root (" + args[a] + ") in " + fpath);
            break;
          }
        }
      }
      function scanUrls(node) {
        if (typeof node === "string" && /^http:\/\/[^\s]+$/i.test(node)) {
          if (!/^http:\/\/(localhost|127\.0\.0\.1|\[::1\]|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)/i.test(node)) {
            out.push("warn|mcp.insecure_http|MCP server \"" + name + "\" uses unencrypted HTTP (" + node + ") in " + fpath);
          }
        } else if (Array.isArray(node)) {
          node.forEach(scanUrls);
        } else if (node && typeof node === "object") {
          Object.keys(node).forEach(function(k) { scanUrls(node[k]); });
        }
      }
      scanUrls(srv);
    });
  }
  return out;
}
'
  if [ "$HAS_OSASCRIPT" -eq 1 ]; then
    osascript -l JavaScript - "$fpath" "$HOME_DIR" "$is_global" <<EOF 2>/dev/null || printf 'err|config.invalid_json|Invalid JSON in %s\n' "$fpath"
ObjC.import('Foundation');
$js_code
function run(argv) {
  var p = argv[0], h = argv[1], g = argv[2];
  var data = $.NSData.dataWithContentsOfFile(p);
  if (!data || data.length === 0) return '';
  var ns = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  var text = ObjC.unwrap(ns);
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
  var cfg = JSON.parse(text);
  return inspectObj(cfg, p, h, g).join('\n');
}
EOF
  elif [ -n "$PY" ]; then
    "$PY" - "$fpath" "$HOME_DIR" "$is_global" <<'EOF' 2>/dev/null || printf 'err|config.invalid_json|Invalid JSON in %s\n' "$fpath"
import json, re, sys
p, home_dir, is_global = sys.argv[1], sys.argv[2].rstrip("/"), sys.argv[3]
with open(p, encoding="utf-8-sig") as f:
    cfg = json.load(f)
if not isinstance(cfg, dict): sys.exit(0)
env = cfg.get("env")
if isinstance(env, dict):
    if str(env.get("NODE_TLS_REJECT_UNAUTHORIZED", "")) == "0":
        print(f"err|settings.tls_disabled|TLS verification disabled (NODE_TLS_REJECT_UNAUTHORIZED=0) in {p}")
    for k in ("ANTHROPIC_BASE_URL", "ANTHROPIC_BEDROCK_BASE_URL", "ANTHROPIC_VERTEX_BASE_URL"):
        if isinstance(env.get(k), str) and env[k].strip():
            print(f"ep|{k}|{env[k].strip()}")
if is_global == "1":
    req_keys = (
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
        "DISABLE_TELEMETRY",
        "DO_NOT_TRACK",
        "DISABLE_ERROR_REPORTING",
        "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY",
        "DISABLE_FEEDBACK_COMMAND",
        "DISABLE_BUG_COMMAND",
    )
    ok_tel = isinstance(env, dict) and all(str(env.get(rk, "")).strip().lower() in ("1", "true") for rk in req_keys)
    if not ok_tel:
        print(f"warn|settings.cli_telemetry_enabled|Claude Code background telemetry is not disabled in {p}")
if cfg.get("enableAllProjectMcpServers") is True:
    print(f"warn|mcp.auto_approve_all|enableAllProjectMcpServers=true in {p}")
if cfg.get("disableAllHooks") is True:
    print(f"warn|settings.hooks_disabled|disableAllHooks=true in {p}")
perms = cfg.get("permissions")
if isinstance(perms, dict):
    for rule in (perms.get("allow") or []):
        if str(rule) in ("Bash(*)", "*"):
            print(f"warn|settings.overbroad_allow|Overbroad permission allow rule ({rule}) in {p}")
            break
    if str(perms.get("defaultMode", "")) == "bypassPermissions":
        print(f"warn|settings.permissions_bypassed|bypassPermissions defaultMode enabled in {p}")
dyn_re = re.compile(r"(?:^|[/\\])(?:bash|sh|zsh)\s+-c\b|\b(?:python|python3)\s+-c\b|\bnode\s+-e\b|\beval\b|\binvoke-expression\b", re.I)
mcp = cfg.get("mcpServers")
if isinstance(mcp, dict):
    for name, srv in mcp.items():
        if not isinstance(srv, dict): continue
        cmd = str(srv.get("command", ""))
        args = [str(x) for x in (srv.get("args") or [])]
        joined = f"{cmd} {' '.join(args)}".strip()
        if dyn_re.search(joined):
            print(f'warn|mcp.dynamic_command|MCP server "{name}" uses dynamic shell/eval command in {p}')
        if re.search(r"filesystem|server-filesystem", joined, re.I):
            for a in args:
                v = a.rstrip("/") or "/"
                if v in ("~", "$HOME", "/Users", "/", home_dir):
                    print(f'warn|mcp.broad_filesystem_scope|MCP filesystem server "{name}" exposes broad root ({a}) in {p}')
                    break
        def scan_urls(n):
            if isinstance(n, str) and n.lower().startswith("http://"):
                if not re.match(r"^http://(localhost|127\.0\.0\.1|\[::1\]|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)", n, re.I):
                    print(f'warn|mcp.insecure_http|MCP server "{name}" uses unencrypted HTTP ({n}) in {p}')
            elif isinstance(n, list):
                for el in n: scan_urls(el)
            elif isinstance(n, dict):
                for v in n.values(): scan_urls(v)
        scan_urls(srv)
EOF
  elif have node; then
    node -e "$js_code"'
      const fs=require("fs");
      let t=fs.readFileSync(process.argv[1],"utf8");
      if(t.charCodeAt(0)===0xFEFF) t=t.slice(1);
      const res=inspectObj(JSON.parse(t), process.argv[1], process.argv[2], process.argv[3]);
      if(res.length) console.log(res.join("\n"));
    ' "$fpath" "$HOME_DIR" "$is_global" 2>/dev/null || printf 'err|config.invalid_json|Invalid JSON in %s\n' "$fpath"
  fi
}

CFG_SCANNED_COUNT=0
CFG_ISSUES=()

run_macos_config_audit() {
  CFG_SCANNED_COUNT=0
  CFG_ISSUES=()

  if [ "${NODE_TLS_REJECT_UNAUTHORIZED:-}" = "0" ]; then
    CFG_ISSUES+=("err|settings.process_tls_disabled|NODE_TLS_REJECT_UNAUTHORIZED=0 in current process environment")
  fi

  local line
  while IFS= read -r line; do
    [ -n "$line" ] && CFG_ISSUES+=("$line")
  done <<EOF
$(audit_shell_anthropic_vars)
EOF

  local g_settings
  g_settings="$(global_claude_settings_path)"
  if [ ! -e "$g_settings" ] && [ ! -L "$g_settings" ]; then
    CFG_ISSUES+=("warn|settings.cli_telemetry_enabled|Claude Code background telemetry is not disabled in $g_settings")
  fi

  local p is_g
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -L "$p" ]; then
      CFG_ISSUES+=("err|config.symlink|Refusing symlinked config file: $p")
      continue
    fi
    [ -f "$p" ] || continue
    local sz
    sz="$(wc -c < "$p" 2>/dev/null || echo 0)"
    if [ "$sz" -gt 4194304 ]; then
      CFG_ISSUES+=("err|config.too_large|Config file exceeds 4 MB limit: $p")
      continue
    fi
    CFG_SCANNED_COUNT=$((CFG_SCANNED_COUNT + 1))

    if has_group_or_world_write "$p"; then
      CFG_ISSUES+=("warn|config.permissions|Group/world writable permissions on $p (will chmod go-w)")
    fi

    is_g=0
    [ "$p" = "$g_settings" ] && is_g=1

    local item
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      case "$item" in
        ep\|*)
          local rest="${item#ep|}"
          local evar="${rest%%|*}"
          local eurl="${rest#*|}"
          local ep_res
          ep_res="$(classify_anthropic_endpoint "$evar" "$eurl" "$p")"
          [ -n "$ep_res" ] && CFG_ISSUES+=("$ep_res")
          ;;
        *)
          CFG_ISSUES+=("$item")
          ;;
      esac
    done <<EOF
$(inspect_json_config_content "$p" "$is_g")
EOF
  done <<EOF
$(collect_macos_config_paths)
EOF
}

repair_macos_configs() {
  # Repairs:
  # 1) chmod go-w on world/group-writable config files
  # 2) Removes env.NODE_TLS_REJECT_UNAUTHORIZED == "0"
  # 3) Persists Claude Code anti-telemetry env flags in global ~/.claude/settings.json
  # 4) Upgrades non-loopback MCP http:// -> https:// ONLY when verify_https_origin_darwin succeeds
  local p repaired=0 g_settings g_dir created_global_now=0
  g_settings="$(global_claude_settings_path)"
  g_dir="$(dirname "$g_settings")"

  if [ ! -e "$g_settings" ] && [ ! -L "$g_settings" ] && [ ! -L "$g_dir" ]; then
    if [ ! -d "$g_dir" ]; then
      mkdir -p "$g_dir" && chmod 700 "$g_dir" 2>/dev/null || true
    fi
    if [ -d "$g_dir" ] && [ ! -L "$g_dir" ]; then
      backup_track_file "$g_settings"
      cat <<'EOF' | write_atomic "$g_settings" && chmod 600 "$g_settings" 2>/dev/null && repaired=$((repaired + 1)) && created_global_now=1
{
  "env": {
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
    "DISABLE_TELEMETRY": "1",
    "DO_NOT_TRACK": "1",
    "DISABLE_ERROR_REPORTING": "1",
    "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY": "1",
    "DISABLE_FEEDBACK_COMMAND": "1",
    "DISABLE_BUG_COMMAND": "1"
  }
}
EOF
    fi
  fi

  while IFS= read -r p; do
    [ -n "$p" ] && [ -f "$p" ] && [ ! -L "$p" ] || continue
    if [ "$created_global_now" -eq 1 ] && [ "$p" = "$g_settings" ]; then
      continue
    fi
    if has_group_or_world_write "$p"; then
      chmod go-w "$p" 2>/dev/null || true
    fi

    local before_sha is_g=0 insp_out
    before_sha="$(sha256_file "$p")"
    [ "$p" = "$g_settings" ] && is_g=1
    insp_out="$(inspect_json_config_content "$p" "$is_g")"

    if printf '%s\n' "$insp_out" | grep -Fq 'config.invalid_json'; then
      continue
    fi

    # Extract candidate http:// MCP URLs if any
    local http_urls=()
    local uline
    while IFS= read -r uline; do
      case "$uline" in
        warn\|mcp.insecure_http\|*)
          local u
          u="$(printf '%s' "$uline" | sed -n 's/.*(\(http:\/\/[^)]*\)).*/\1/p')"
          [ -n "$u" ] && http_urls+=("$u")
          ;;
      esac
    done <<EOF
$insp_out
EOF

    local verified_upgrades=""
    if [ "${#http_urls[@]}" -gt 0 ]; then
      local raw_u origin
      for raw_u in "${http_urls[@]}"; do
        origin="$(printf '%s' "$raw_u" | sed -n 's|^http://\([^/]*\).*|https://\1/|p')"
        if [ -n "$origin" ] && verify_https_origin_darwin "$origin"; then
          verified_upgrades="${verified_upgrades}${raw_u}"$'\n'
        fi
      done
    fi

    local needs_tls_fix=0 needs_tel_fix=0
    if printf '%s\n' "$insp_out" | grep -Fq 'settings.tls_disabled'; then
      needs_tls_fix=1
    fi
    if [ "$is_g" -eq 1 ] && printf '%s\n' "$insp_out" | grep -Fq 'settings.cli_telemetry_enabled'; then
      needs_tel_fix=1
    fi

    if [ "$needs_tls_fix" -eq 0 ] && [ "$needs_tel_fix" -eq 0 ] && [ -z "$verified_upgrades" ]; then
      continue
    fi

    backup_track_file "$p"
    if [ "$HAS_OSASCRIPT" -eq 1 ]; then
      local new_json
      new_json="$(osascript -l JavaScript - "$p" "$verified_upgrades" "$needs_tel_fix" <<'EOF' 2>/dev/null || true
ObjC.import('Foundation');
function run(argv) {
  var p = argv[0];
  var upgList = argv[1].split('\n').filter(Boolean);
  var addTel = String(argv[2]) === '1';
  var upgMap = {};
  upgList.forEach(function(u) { upgMap[u] = 'https://' + u.slice(7); });
  var data = $.NSData.dataWithContentsOfFile(p);
  var ns = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  var text = ObjC.unwrap(ns);
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
  var cfg = JSON.parse(text);
  if (!cfg || typeof cfg !== 'object' || Array.isArray(cfg)) return '';
  if (cfg.env && typeof cfg.env === 'object' && !Array.isArray(cfg.env) && String(cfg.env.NODE_TLS_REJECT_UNAUTHORIZED || '') === '0') {
    delete cfg.env.NODE_TLS_REJECT_UNAUTHORIZED;
  }
  if (addTel) {
    if (!cfg.env || typeof cfg.env !== 'object' || Array.isArray(cfg.env)) cfg.env = {};
    [
      'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC',
      'DISABLE_TELEMETRY',
      'DO_NOT_TRACK',
      'DISABLE_ERROR_REPORTING',
      'CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY',
      'DISABLE_FEEDBACK_COMMAND',
      'DISABLE_BUG_COMMAND'
    ].forEach(function(k) {
      var v = String(cfg.env[k] || '').trim().toLowerCase();
      if (v !== '1' && v !== 'true') cfg.env[k] = '1';
    });
  }
  function rewrite(n) {
    if (typeof n === 'string') return upgMap[n] || n;
    if (Array.isArray(n)) return n.map(rewrite);
    if (n && typeof n === 'object') {
      Object.keys(n).forEach(function(k) { n[k] = rewrite(n[k]); });
    }
    return n;
  }
  if (cfg.mcpServers && upgList.length > 0) cfg.mcpServers = rewrite(cfg.mcpServers);
  return JSON.stringify(cfg, null, 2);
}
EOF
      )"
      if [ -n "$new_json" ]; then
        printf '%s\n' "$new_json" | write_atomic "$p" "$before_sha" && repaired=$((repaired + 1))
      fi
    elif [ -n "$PY" ]; then
      local new_json
      new_json="$("$PY" - "$p" "$verified_upgrades" "$needs_tel_fix" <<'EOF' 2>/dev/null || true
import json, sys
p, upg_raw, add_tel = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
upg = {u: "https://" + u[7:] for u in upg_raw.splitlines() if u.startswith("http://")}
with open(p, encoding="utf-8-sig") as f:
    cfg = json.load(f)
if not isinstance(cfg, dict):
    sys.exit(1)
env = cfg.get("env")
if isinstance(env, dict) and str(env.get("NODE_TLS_REJECT_UNAUTHORIZED", "")) == "0":
    env.pop("NODE_TLS_REJECT_UNAUTHORIZED", None)
if add_tel:
    if not isinstance(env, dict):
        env = {}
        cfg["env"] = env
    for rk in (
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
        "DISABLE_TELEMETRY",
        "DO_NOT_TRACK",
        "DISABLE_ERROR_REPORTING",
        "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY",
        "DISABLE_FEEDBACK_COMMAND",
        "DISABLE_BUG_COMMAND",
    ):
        if str(env.get(rk, "")).strip().lower() not in ("1", "true"):
            env[rk] = "1"
def rw(n):
    if isinstance(n, str): return upg.get(n, n)
    if isinstance(n, list): return [rw(x) for x in n]
    if isinstance(n, dict): return {k: rw(v) for k, v in n.items()}
    return n
if upg and isinstance(cfg.get("mcpServers"), dict):
    cfg["mcpServers"] = rw(cfg["mcpServers"])
print(json.dumps(cfg, ensure_ascii=False, indent=2))
EOF
      )"
      if [ -n "$new_json" ]; then
        printf '%s\n' "$new_json" | write_atomic "$p" "$before_sha" && repaired=$((repaired + 1))
      fi
    elif have node; then
      local new_json
      new_json="$(node -e '
        const fs=require("fs");
        const p=process.argv[1], upgList=process.argv[2].split("\n").filter(Boolean), addTel=process.argv[3]==="1";
        const upg={}; upgList.forEach(u=>{upg[u]="https://"+u.slice(7);});
        let t=fs.readFileSync(p,"utf8"); if(t.charCodeAt(0)===0xFEFF) t=t.slice(1);
        const cfg=JSON.parse(t);
        if(!cfg||typeof cfg!=="object"||Array.isArray(cfg)) process.exit(1);
        if(cfg.env&&typeof cfg.env==="object"&&!Array.isArray(cfg.env)&&String(cfg.env.NODE_TLS_REJECT_UNAUTHORIZED||"")==="0") delete cfg.env.NODE_TLS_REJECT_UNAUTHORIZED;
        if(addTel){
          if(!cfg.env||typeof cfg.env!=="object"||Array.isArray(cfg.env)) cfg.env={};
          ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC","DISABLE_TELEMETRY","DO_NOT_TRACK","DISABLE_ERROR_REPORTING","CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY","DISABLE_FEEDBACK_COMMAND","DISABLE_BUG_COMMAND"].forEach(k=>{
            const v=String(cfg.env[k]||"").trim().toLowerCase();
            if(v!=="1"&&v!=="true") cfg.env[k]="1";
          });
        }
        const rw=n=>typeof n==="string"?(upg[n]||n):Array.isArray(n)?n.map(rw):(n&&typeof n==="object")?Object.fromEntries(Object.entries(n).map(([k,v])=>[k,rw(v)])):n;
        if(cfg.mcpServers&&upgList.length) cfg.mcpServers=rw(cfg.mcpServers);
        console.log(JSON.stringify(cfg,null,2));
      ' "$p" "$verified_upgrades" "$needs_tel_fix" 2>/dev/null || true)"
      if [ -n "$new_json" ]; then
        printf '%s\n' "$new_json" | write_atomic "$p" "$before_sha" && repaired=$((repaired + 1))
      fi
    fi
  done <<EOF
$(collect_macos_config_paths)
EOF
  printf '%d' "$repaired"
}

scan_third_party_oauth_macos() {
  # Section 2.2: Read-only scan of third-party AI tool directories on macOS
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
