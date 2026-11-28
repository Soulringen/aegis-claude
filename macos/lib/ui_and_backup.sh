# macos/lib/ui_and_backup.sh
# ANSI 24-bit Console UI, JXA/Python JSON helpers, Atomic FS & Transactional SHA-256 Backups.
# Compatible with stock macOS /bin/bash 3.2 (set -u).

have() { command -v "$1" >/dev/null 2>&1; }

HAS_OSASCRIPT=0
if have osascript; then HAS_OSASCRIPT=1; fi

PY=""
if ! have xcode-select || xcode-select -p >/dev/null 2>&1; then
  if have python3; then PY="python3"; elif have python; then PY="python"; fi
fi

UI_LANG="en"
init_lang() {
  local req="${1:-}"
  if [ "$req" = "ru" ] || [ "$req" = "en" ]; then
    UI_LANG="$req"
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
  local sys_loc="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
  if [ -z "$sys_loc" ] && have defaults; then
    sys_loc="$(defaults read -g AppleLocale 2>/dev/null || true)"
  fi
  case "$sys_loc" in
    ru*|uk*|be*|kk*) UI_LANG="ru" ;;
    *) UI_LANG="en" ;;
  esac
}

toggle_lang() {
  if [ "$UI_LANG" = "ru" ]; then UI_LANG="en"; else UI_LANG="ru"; fi
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  if [ ! -L "$STATE_DIR/ui-prefs.json" ]; then
    printf '{"lang":"%s"}\n' "$UI_LANG" | write_atomic "$STATE_DIR/ui-prefs.json" 2>/dev/null || true
  fi
}

tr_text() {
  if [ "$UI_LANG" = "en" ]; then printf '%s' "$2"; else printf '%s' "$1"; fi
}

USE_COLOR=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then USE_COLOR=1; fi

ESC="$(printf '\033')"
C_RESET=""; C_ACCENT=""; C_ACCENT_B=""; C_OK=""; C_WARN=""; C_ERR=""; C_INFO=""; C_MUTED=""; C_BORDER=""; C_BOLD=""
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
    sub="$(tr_text "Защита среды, сети и ID Claude" "Identity, Network & Runtime Guard")"
  fi
  local badge="[$(printf '%s' "$UI_LANG" | tr '[:lower:]' '[:upper:]')]"
  if [ "${#sub}" -gt 37 ]; then
    sub="${sub:0:37}"
  fi
  local pad_len=$((38 - ${#sub}))
  [ "$pad_len" -lt 1 ] && pad_len=1
  local pad_spaces
  pad_spaces="$(printf '%*s' "$pad_len" '')"
  printf '\n'
  printf '  %s╭────────────────────────────────────────────────────────────────────╮%s\n' "$C_BORDER" "$C_RESET"
  printf '  %s│%s  %sAEGIS CLAUDE v2.0%s  %s·%s  %s%s%s%s%s%s%s  %s│%s\n' \
    "$C_BORDER" "$C_RESET" "$C_ACCENT_B" "$C_RESET" "$C_MUTED" "$C_RESET" "$C_BOLD" "$sub" "$C_RESET" "$pad_spaces" "$C_MUTED" "$badge" "$C_RESET" "$C_BORDER" "$C_RESET"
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
      printf '%s.xx.xx.%s' "${ip%%.*}" "${ip##*.}"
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
  elif have sha256sum; then
    sha256sum "$1" | awk '{print $1}'
  elif have openssl; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  fi
}

write_atomic() {
  # write_atomic <target_path> [expected_before_sha256] (reads content from stdin)
  local target="$1"
  local expected_sha="${2:-}"
  local dir
  dir="$(dirname "$target")"
  mkdir -p "$dir"
  if [ -L "$dir" ] || [ -L "$target" ] || [ -d "$target" ]; then
    echo "Refusing symlink or directory target: $target" >&2
    return 1
  fi
  if [ -n "$expected_sha" ] && [ -f "$target" ]; then
    local curr_sha
    curr_sha="$(sha256_file "$target" || true)"
    if [ "$curr_sha" != "$expected_sha" ]; then
      echo "$target changed after inspection (TOCTOU mismatch)" >&2
      return 1
    fi
  fi
  local rnd="${RANDOM:-0}"
  local tmp="$dir/.aegis-tmp-$$-$rnd"
  cat > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$target"
}

run_js_or_py_json_get() {
  # run_js_or_py_json_get <file> <dot.key>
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
  elif have node; then
    node -e '
      const fs=require("fs");
      try {
        let t=fs.readFileSync(process.argv[1],"utf8");
        if(t.charCodeAt(0)===0xFEFF) t=t.slice(1);
        let c=JSON.parse(t);
        for(const p of process.argv[2].split(".")) c=(c&&typeof c==="object")?c[p]:undefined;
        console.log(c===undefined||c===null||typeof c==="object"?"":String(c));
      } catch(e){ console.log(""); }
    ' "$file" "$keypath" 2>/dev/null || true
  fi
}

parse_json_str() {
  # parse_json_str <json_string> <dot.key>
  [ -n "${1:-}" ] || { printf ''; return; }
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
  elif have node; then
    node -e '
      try {
        let c=JSON.parse(process.argv[1]);
        for(const p of process.argv[2].split(".")) c=(c&&typeof c==="object")?c[p]:undefined;
        console.log(c===undefined||c===null||typeof c==="object"?"":String(c));
      } catch(e){ console.log(""); }
    ' "$1" "$2" 2>/dev/null || true
  fi
}

# ---- Transactional Backups (manifest.json + 000.data + 000.after.data) -----

BACKUP_CUR_ID=""
BACKUP_CUR_DIR=""

backup_begin() {
  local reason="${1:-repair}"
  local hex
  if have openssl; then
    hex="$(openssl rand -hex 4 2>/dev/null || printf '%04x%04x' $$ "${RANDOM:-0}")"
  else
    hex="$(printf '%04x%04x' $$ "${RANDOM:-0}")"
  fi
  BACKUP_CUR_ID="$(date -u '+%Y%m%dT%H%M%SZ')-$hex"
  BACKUP_CUR_DIR="$BACKUPS_DIR/$BACKUP_CUR_ID"
  mkdir -p "$BACKUP_CUR_DIR"
  : > "$BACKUP_CUR_DIR/.entries.tsv"
  printf '%s' "$reason" > "$BACKUP_CUR_DIR/.reason"
}

backup_track_file() {
  # File-backed ledger so tracking works reliably even inside $(...) subshells
  local p="$1"
  [ -n "$BACKUP_CUR_DIR" ] || return 0
  if [ -L "$p" ]; then
    echo "Refusing to back up symlink: $p" >&2
    return 1
  fi
  local ledger="$BACKUP_CUR_DIR/.entries.tsv"
  if [ -f "$ledger" ] && awk -F'\t' -v target="$p" '$4 == target { found=1 } END { exit !found }' "$ledger" 2>/dev/null; then
    return 0
  fi
  local idx=0
  if [ -f "$ledger" ]; then
    idx="$(wc -l < "$ledger" | tr -d ' ')"
  fi
  local slot
  slot="$(printf '%03d' "$idx")"
  if [ -f "$p" ]; then
    local bsha
    bsha="$(sha256_file "$p")"
    cp -p "$p" "$BACKUP_CUR_DIR/${slot}.data"
    printf '%d\ttrue\t%s\t%s\n' "$idx" "$bsha" "$p" >> "$ledger"
  else
    printf '%d\tfalse\tnone\t%s\n' "$idx" "$p" >> "$ledger"
  fi
}

backup_seal() {
  [ -n "$BACKUP_CUR_DIR" ] || return 1
  local reason="repair"
  [ -f "$BACKUP_CUR_DIR/.reason" ] && reason="$(cat "$BACKUP_CUR_DIR/.reason")"
  local ledger="$BACKUP_CUR_DIR/.entries.tsv"
  local created_at
  created_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  local total=0
  [ -f "$ledger" ] && total="$(wc -l < "$ledger" | tr -d ' ')"

  {
    printf '{\n'
    printf '  "id": "%s",\n' "$BACKUP_CUR_ID"
    printf '  "reason": "%s",\n' "$reason"
    printf '  "created_at": "%s",\n' "$created_at"
    printf '  "sealed": true,\n'
    printf '  "entries": [\n'
    local row_num=0
    if [ -f "$ledger" ] && [ "$total" -gt 0 ]; then
      while IFS=$'\t' read -r idx ex bsha p; do
        [ "$bsha" = "none" ] && bsha=""
        row_num=$((row_num + 1))
        local slot
        slot="$(printf '%03d' "$idx")"
        local aex="false" asha=""
        if [ -f "$p" ] && [ ! -L "$p" ]; then
          aex="true"
          asha="$(sha256_file "$p")"
          cp -p "$p" "$BACKUP_CUR_DIR/${slot}.after.data"
        fi
        local comma=","
        [ "$row_num" -eq "$total" ] && comma=""
        local esc_p
        esc_p="$(printf '%s' "$p" | sed 's/\\/\\\\/g; s/"/\\"/g')"
        printf '    {"index": %d, "path": "%s", "existed": %s, "before_sha256": "%s", "after_exists": %s, "after_sha256": "%s"}%s\n' \
          "$idx" "$esc_p" "$ex" "$bsha" "$aex" "$asha" "$comma"
      done < "$ledger"
    fi
    printf '  ]\n'
    printf '}\n'
  } | write_atomic "$BACKUP_CUR_DIR/manifest.json"
  rm -f "$BACKUP_CUR_DIR/.reason" "$ledger"
}

backup_restore() {
  local req_id="${1:-latest}"
  local do_apply="${2:-0}"
  local do_force="${3:-0}"

  if [ ! -d "$BACKUPS_DIR" ]; then
    ui_badge info "Restore" "$(tr_text "Сохранённых точек отката пока нет" "No backups found yet")"
    return 0
  fi

  local chosen_dir=""
  if [ -z "$req_id" ] || [ "$req_id" = "latest" ]; then
    for d in $(ls -1dt "$BACKUPS_DIR"/* 2>/dev/null || true); do
      if [ -f "$d/manifest.json" ] && grep -Eq '"sealed":[[:space:]]*true' "$d/manifest.json" 2>/dev/null; then
        chosen_dir="$d"
        break
      fi
    done
  else
    for d in "$BACKUPS_DIR"/"$req_id"*; do
      if [ -d "$d" ] && [ -f "$d/manifest.json" ] && grep -Eq '"sealed":[[:space:]]*true' "$d/manifest.json" 2>/dev/null; then
        chosen_dir="$d"
        break
      fi
    done
  fi

  if [ -z "$chosen_dir" ]; then
    ui_badge err "Restore" "$(tr_text "Точка отката не найдена" "Backup not found"): $req_id"
    return 2
  fi

  local b_id
  b_id="$(basename "$chosen_dir")"
  ui_badge info "$(tr_text "Выбран бэкап" "Selected Backup")" "$b_id"

  local mfile="$chosen_dir/manifest.json"
  local entry_lines=() eline
  while IFS= read -r eline; do
    [ -n "$eline" ] && entry_lines+=("$eline")
  done <<EOF
$(grep -E '"index":[[:space:]]*[0-9]+' "$mfile" 2>/dev/null || true)
EOF

  if [ "${#entry_lines[@]}" -eq 0 ]; then
    ui_badge info "Restore" "$(tr_text "В манифесте нет изменённых файлов" "No file entries in manifest")"
    return 0
  fi

  # Pre-flight verification of backup integrity and post-repair modifications
  local row idx ex bsha aex asha p slot curr_sha
  for row in "${entry_lines[@]}"; do
    idx="$(printf '%s' "$row" | sed -n 's/.*"index":[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
    p="$(printf '%s' "$row" | sed -n 's/.*"path":[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')"
    ex="$(printf '%s' "$row" | sed -n 's/.*"existed":[[:space:]]*\(true\|false\).*/\1/p')"
    bsha="$(printf '%s' "$row" | sed -n 's/.*"before_sha256":[[:space:]]*"\([^"]*\)".*/\1/p')"
    aex="$(printf '%s' "$row" | sed -n 's/.*"after_exists":[[:space:]]*\(true\|false\).*/\1/p')"
    asha="$(printf '%s' "$row" | sed -n 's/.*"after_sha256":[[:space:]]*"\([^"]*\)".*/\1/p')"
    slot="$(printf '%03d' "$idx")"

    if [ "$ex" = "true" ]; then
      local dpath="$chosen_dir/${slot}.data"
      if [ ! -f "$dpath" ] || [ "$(sha256_file "$dpath")" != "$bsha" ]; then
        ui_badge err "Restore" "Corrupt backup data for $p"
        return 2
      fi
    fi

    if [ "$do_force" -ne 1 ]; then
      local ex_now="false"
      [ -f "$p" ] && ex_now="true"
      if [ "$aex" != "$ex_now" ]; then
        ui_badge err "Restore" "$(tr_text "Файл изменён вручную после починки (добавьте --force):" "File modified after repair (pass --force):") $p"
        return 2
      fi
      if [ "$ex_now" = "true" ]; then
        curr_sha="$(sha256_file "$p")"
        if [ "$curr_sha" != "$asha" ]; then
          ui_badge err "Restore" "$(tr_text "Файл изменён вручную после починки (добавьте --force):" "File modified after repair (pass --force):") $p"
          return 2
        fi
      fi
    fi

    if [ "$do_apply" -ne 1 ]; then
      printf '      %s· %s%s\n' "$C_MUTED" "$p" "$C_RESET"
    fi
  done

  if [ "$do_apply" -ne 1 ]; then
    ui_badge info "Restore" "$(tr_text "Режим предпросмотра (добавьте --apply для восстановления)" "Preview mode (pass --apply to restore)")"
    return 0
  fi

  # Apply atomic rollback in pure POSIX shell
  for row in "${entry_lines[@]}"; do
    idx="$(printf '%s' "$row" | sed -n 's/.*"index":[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
    p="$(printf '%s' "$row" | sed -n 's/.*"path":[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')"
    ex="$(printf '%s' "$row" | sed -n 's/.*"existed":[[:space:]]*\(true\|false\).*/\1/p')"
    slot="$(printf '%03d' "$idx")"
    if [ "$ex" = "true" ]; then
      cat "$chosen_dir/${slot}.data" | write_atomic "$p" || return 2
    else
      if [ -f "$p" ] && [ ! -L "$p" ]; then
        rm -f "$p"
      fi
    fi
  done

  ui_badge ok "Restore" "$(tr_text "Исходное состояние полностью восстановлено!" "Original state restored successfully!")"
  return 0
}
