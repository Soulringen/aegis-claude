# macos/lib/ui_and_backup.sh
# ANSI 24-bit Console UI, JXA/Python JSON helpers, Atomic FS & Transactional SHA-256 Backups.
# Compatible with stock macOS /bin/bash 3.2 (set -u): no associative arrays, no mapfile,
# no fractional read timeouts, no ${var,,}. All column math is done by CHARACTER count.

have() { command -v "$1" >/dev/null 2>&1; }

# bash's printf pads by BYTES; ${#var} and ${var:o:l} count characters only when LC_CTYPE is UTF-8.
aegis_ensure_utf8_ctype() {
  local cm=""
  cm="$(locale charmap 2>/dev/null || true)"
  case "$cm" in
    UTF-8|utf-8|UTF8|utf8) return 0 ;;
  esac
  if [ -n "${LC_ALL:-}" ]; then
    export LC_ALL="en_US.UTF-8"
  else
    export LC_CTYPE="en_US.UTF-8"
  fi
}
aegis_ensure_utf8_ctype

HAS_OSASCRIPT=0
if have osascript; then HAS_OSASCRIPT=1; fi

PY=""
if ! have xcode-select || xcode-select -p >/dev/null 2>&1; then
  if have python3; then PY="python3"; elif have python; then PY="python"; fi
fi

UI_LANG="ru"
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
  UI_LANG="ru"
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
C_RESET=""; C_ACCENT=""; C_ACCENT_B=""; C_OK=""; C_WARN=""; C_ERR=""; C_INFO=""; C_MUTED=""; C_BORDER=""; C_BOLD=""; C_HL=""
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
  C_HL="${ESC}[1;38;2;255;255;255;48;2;68;46;39m"
fi

# Glyphs (macOS terminals always render the Unicode set)
G_OK="✓"; G_WARN="⚠"; G_ERR="✗"; G_INFO="ℹ"; G_ACTIVE="●"; G_MUTED="○"; G_POINTER="❯"; G_STEP="◌"; G_DOT="∙"

# ---- Layout primitives (character-accurate) --------------------------------

UI_BOX_W=68
UI_RULE=""
_ui_i=0
while [ "$_ui_i" -lt "$UI_BOX_W" ]; do UI_RULE="${UI_RULE}─"; _ui_i=$((_ui_i + 1)); done
unset _ui_i

UI_COLS=100
ui_refresh_cols() {
  local c=""
  if [ -t 1 ] && have tput; then c="$(tput cols 2>/dev/null || true)"; fi
  [ -n "$c" ] || c="${COLUMNS:-}"
  case "$c" in
    ''|*[!0-9]*) c=100 ;;
  esac
  [ "$c" -lt 40 ] && c=40
  UI_COLS="$c"
}
ui_refresh_cols

ui_pad() {
  # ui_pad <text> <width>: prints text right-padded with spaces to <width> characters
  local s="$1" n=$(( $2 - ${#1} ))
  printf '%s' "$s"
  if [ "$n" -gt 0 ]; then printf '%*s' "$n" ''; fi
}

ui_trunc() {
  # ui_trunc <text> <width>: cuts to <width> characters, ending with "…" when shortened
  local s="$1" w="$2"
  if [ "${#s}" -gt "$w" ]; then
    printf '%s…' "${s:0:$((w - 1))}"
  else
    printf '%s' "$s"
  fi
}

UI_WRAP_LINES=()
ui_wrap() {
  # ui_wrap <text> <width>: word-wraps on spaces into UI_WRAP_LINES (never splits a word)
  local text="$1" width="$2" line="" w
  UI_WRAP_LINES=()
  if [ "${#text}" -le "$width" ]; then
    UI_WRAP_LINES=("$text")
    return 0
  fi
  local words=()
  read -r -a words <<< "$text"
  local i=0 n=${#words[@]}
  while [ "$i" -lt "$n" ]; do
    w="${words[$i]}"
    if [ -z "$line" ]; then
      line="$w"
    elif [ $(( ${#line} + 1 + ${#w} )) -le "$width" ]; then
      line="$line $w"
    else
      UI_WRAP_LINES+=("$line")
      line="$w"
    fi
    i=$((i + 1))
  done
  if [ -n "$line" ]; then UI_WRAP_LINES+=("$line"); fi
  if [ "${#UI_WRAP_LINES[@]}" -eq 0 ]; then UI_WRAP_LINES=(""); fi
  return 0
}

ui_subtitle() {
  case "$1" in
    main)    tr_text "Защита среды, сети и ID Claude" "Runtime, Network & Identity Guard" ;;
    check)   tr_text "Диагностика сети и среды" "Network & Environment Check" ;;
    repair)  tr_text "Включение защиты среды" "Enable Runtime Guard" ;;
    desktop) tr_text "Защищённый запуск Claude Desktop" "Protected Claude Desktop Launch" ;;
    browser) tr_text "Изолированный браузер для Claude" "Isolated Browser for Claude" ;;
    reset)   tr_text "Сброс локальных идентификаторов" "Local Identifier Reset" ;;
    restore) tr_text "Восстановление из резервной копии" "Restore from Backup" ;;
    *)       printf '%s' "$1" ;;
  esac
}

ui_header() {
  # ui_header [main|check|repair|desktop|browser|reset|restore|<free text>]
  local sub badge pad
  sub="$(ui_subtitle "${1:-main}")"
  sub="$(ui_trunc "$sub" 34)"
  badge="[RU]"
  [ "$UI_LANG" = "en" ] && badge="[EN]"
  # inner width 68 = "  AEGIS CLAUDE v2.0  ·  " (24) + subtitle + pad (38) + badge (4) + "  " (2)
  pad=$((38 - ${#sub}))
  [ "$pad" -lt 1 ] && pad=1
  printf '\n'
  printf '  %s╭%s╮%s\n' "$C_BORDER" "$UI_RULE" "$C_RESET"
  printf '  %s│%s  %sAEGIS CLAUDE v2.0%s  %s·%s  %s%s%s%*s%s%s%s  %s│%s\n' \
    "$C_BORDER" "$C_RESET" "$C_ACCENT_B" "$C_RESET" "$C_MUTED" "$C_RESET" "$C_BOLD" "$sub" "$C_RESET" "$pad" '' "$C_MUTED" "$badge" "$C_RESET" "$C_BORDER" "$C_RESET"
  printf '  %s╰%s╯%s\n' "$C_BORDER" "$UI_RULE" "$C_RESET"
}

ui_section() {
  local t="$1" n
  n=$((66 - ${#t}))
  [ "$n" -lt 4 ] && n=4
  printf '\n  %s%s%s %s%s%s\n' "$C_ACCENT_B" "$t" "$C_RESET" "$C_BORDER" "${UI_RULE:0:$n}" "$C_RESET"
}

ui_rule() {
  printf '  %s%s%s\n' "$C_BORDER" "$UI_RULE" "$C_RESET"
}

# ---- Verdict counters (enabled only during a full check) -------------------

UI_COUNTING=0
UI_CNT_OK=0
UI_CNT_WARN=0
UI_CNT_ERR=0
UI_ADV_PROB=()
UI_ADV_FIX=()

ui_count_begin() {
  UI_COUNTING=1
  UI_CNT_OK=0; UI_CNT_WARN=0; UI_CNT_ERR=0
  UI_ADV_PROB=(); UI_ADV_FIX=()
}

ui_advice() {
  # ui_advice <problem> <fix>: queued for the verdict block (deduplicated by problem text)
  [ "$UI_COUNTING" -eq 1 ] || return 0
  local p="$1" f="$2" i=0
  while [ "$i" -lt "${#UI_ADV_PROB[@]}" ]; do
    [ "${UI_ADV_PROB[$i]}" = "$p" ] && return 0
    i=$((i + 1))
  done
  UI_ADV_PROB+=("$p")
  UI_ADV_FIX+=("$f")
}

ui_advice_tr() {
  # ui_advice_tr <ru_problem> <en_problem> <ru_fix> <en_fix>
  [ "$UI_COUNTING" -eq 1 ] || return 0
  ui_advice "$(tr_text "$1" "$2")" "$(tr_text "$3" "$4")"
}

ui_badge() {
  # ui_badge <ok|warn|err|info|active|muted> <label> [detail]
  local st="$1" lbl="$2" det="${3:-}"
  local icon="$G_MUTED" col="$C_MUTED" det_col="$C_MUTED"
  case "$st" in
    ok)     icon="$G_OK"; col="$C_OK"; det_col=""
            [ "$UI_COUNTING" -eq 1 ] && UI_CNT_OK=$((UI_CNT_OK + 1)) ;;
    warn)   icon="$G_WARN"; col="$C_WARN"; det_col="$C_WARN"
            [ "$UI_COUNTING" -eq 1 ] && UI_CNT_WARN=$((UI_CNT_WARN + 1)) ;;
    err)    icon="$G_ERR"; col="$C_ERR"; det_col="$C_ERR"
            [ "$UI_COUNTING" -eq 1 ] && UI_CNT_ERR=$((UI_CNT_ERR + 1)) ;;
    info)   icon="$G_INFO"; col="$C_INFO"; det_col="" ;;
    active) icon="$G_ACTIVE"; col="$C_ACCENT"; det_col="" ;;
  esac
  # Detail column = 2 (margin) + 1 (glyph) + 1 + 24 (label) + 1 = 29
  # Long labels always keep at least two spaces before the detail text.
  local lpad=$((24 - ${#lbl}))
  [ "$lpad" -lt 1 ] && [ "${#lbl}" -ge 24 ] && lpad=1
  [ "$lpad" -lt 0 ] && lpad=0
  local ind=$((4 + ${#lbl} + lpad + 1))
  local avail=$((UI_COLS - ind - 1))
  [ "$avail" -lt 24 ] && avail=24
  ui_wrap "$det" "$avail"
  printf '  %s%s%s %s%s%s%*s %s%s%s\n' "$col" "$icon" "$C_RESET" "$C_BOLD" "$lbl" "$C_RESET" "$lpad" '' "$det_col" "${UI_WRAP_LINES[0]}" "$C_RESET"
  local i=1
  while [ "$i" -lt "${#UI_WRAP_LINES[@]}" ]; do
    printf '%*s%s%s%s\n' "$ind" '' "$det_col" "${UI_WRAP_LINES[$i]}" "$C_RESET"
    i=$((i + 1))
  done
}

ui_subitem() {
  # Muted list item aligned under the badge detail column
  printf '%29s%s· %s%s\n' '' "$C_MUTED" "$1" "$C_RESET"
}

ui_short_path() {
  # Display-only: abbreviates the home directory prefix to "~"
  local h="${HOME_DIR:-}/"
  if [ "$h" != "/" ]; then
    case "$1" in
      "$h"*) printf '~/%s' "${1:${#h}}"; return 0 ;;
    esac
  fi
  printf '%s' "$1"
}

ui_note() {
  # ui_note <info|step|ok|warn|err> <text>: free-standing line with a glyph, wrapped with hanging indent
  local kind="$1" txt="$2" g="$G_INFO" col="$C_MUTED" tcol="$C_MUTED"
  case "$kind" in
    step) g="$G_STEP" ;;
    ok)   g="$G_OK"; col="$C_OK"; tcol="" ;;
    warn) g="$G_WARN"; col="$C_WARN"; tcol="$C_WARN" ;;
    err)  g="$G_ERR"; col="$C_ERR"; tcol="$C_ERR" ;;
    info) g="$G_INFO"; col="$C_INFO"; tcol="" ;;
  esac
  local avail=$((UI_COLS - 6))
  [ "$avail" -lt 30 ] && avail=30
  ui_wrap "$txt" "$avail"
  printf '  %s%s%s %s%s%s\n' "$col" "$g" "$C_RESET" "$tcol" "${UI_WRAP_LINES[0]}" "$C_RESET"
  local i=1
  while [ "$i" -lt "${#UI_WRAP_LINES[@]}" ]; do
    printf '    %s%s%s\n' "$tcol" "${UI_WRAP_LINES[$i]}" "$C_RESET"
    i=$((i + 1))
  done
}

ui_verdict() {
  ui_section "$(tr_text "Итог" "Summary")"
  local ok="$UI_CNT_OK" w="$UI_CNT_WARN" e="$UI_CNT_ERR" txt
  if [ "$w" -eq 0 ] && [ "$e" -eq 0 ]; then
    txt="$(tr_text "Все проверки пройдены ($ok)" "All checks passed ($ok)")"
    printf '  %s%s%s %s%s%s\n' "$C_OK" "$G_OK" "$C_RESET" "$C_BOLD" "$txt" "$C_RESET"
  elif [ "$e" -eq 0 ]; then
    txt="$(tr_text "Замечаний: $w · пройдено: $ok" "Warnings: $w · passed: $ok")"
    printf '  %s%s%s %s%s%s\n' "$C_WARN" "$G_WARN" "$C_RESET" "$C_BOLD" "$txt" "$C_RESET"
  else
    if [ "$w" -gt 0 ]; then
      txt="$(tr_text "Проблем: $e · замечаний: $w · пройдено: $ok" "Problems: $e · warnings: $w · passed: $ok")"
    else
      txt="$(tr_text "Проблем: $e · пройдено: $ok" "Problems: $e · passed: $ok")"
    fi
    printf '  %s%s%s %s%s%s\n' "$C_ERR" "$G_ERR" "$C_RESET" "$C_BOLD" "$txt" "$C_RESET"
  fi
  local n="${#UI_ADV_PROB[@]}" i=0 j num avail
  avail=$((UI_COLS - 10))
  [ "$avail" -lt 30 ] && avail=30
  while [ "$i" -lt "$n" ]; do
    num=$((i + 1))
    ui_wrap "${UI_ADV_PROB[$i]}" "$avail"
    printf '    %d. %s\n' "$num" "${UI_WRAP_LINES[0]}"
    j=1
    while [ "$j" -lt "${#UI_WRAP_LINES[@]}" ]; do
      printf '       %s\n' "${UI_WRAP_LINES[$j]}"
      j=$((j + 1))
    done
    ui_wrap "${UI_ADV_FIX[$i]}" "$avail"
    printf '       %s→%s %s\n' "$C_ACCENT" "$C_RESET" "${UI_WRAP_LINES[0]}"
    j=1
    while [ "$j" -lt "${#UI_WRAP_LINES[@]}" ]; do
      printf '         %s\n' "${UI_WRAP_LINES[$j]}"
      j=$((j + 1))
    done
    i=$((i + 1))
  done
  UI_COUNTING=0
}

# ---- Network check progress ([n/4] + elapsed seconds) ----------------------

UI_PROGRESS=0
ui_progress_step() {
  # ui_progress_step <n> <ru_text> <en_text>; silent unless UI_PROGRESS=1 (never in --json)
  [ "${UI_PROGRESS:-0}" -eq 1 ] || return 0
  local txt
  txt="$(tr_text "$2" "$3")"
  printf '  %s%s [%s/4] %s…%s\n' "$C_MUTED" "$G_STEP" "$1" "$txt" "$C_RESET"
}

ui_progress_done() {
  printf '  %s%s%s %s\n' "$C_OK" "$G_OK" "$C_RESET" "$(tr_text "Проверка завершена за $1 с" "Check finished in $1 s")"
}

# ---- Terminal & keyboard ----------------------------------------------------

ui_set_title() {
  if [ -t 1 ]; then printf '\033]0;%s\007' "Aegis Claude v2.0"; fi
}

ui_cursor_hide() { if [ -t 1 ]; then printf '\033[?25l'; fi; }
ui_cursor_show() { if [ -t 1 ]; then printf '\033[?25h'; fi; }

UI_KEY=""
ui_read_key() {
  # Reads one key press into UI_KEY: UP, DOWN, ENTER, ESC, RESIZE, OTHER or the typed character.
  # bash 3.2: read -t accepts integer seconds only; a lone ESC with no follow-up byte in 1 s is ESC.
  # Arrows are accepted in both "ESC [ A" and application-mode "ESC O A" forms.
  # Cyrillic keys arrive as two UTF-8 bytes on bash 3.2 (lead byte \xd0/\xd1): read one more.
  local k="" k2="" k3="" rc=0
  UI_KEY=""
  IFS= read -rsn1 k || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -gt 128 ]; then UI_KEY="RESIZE"; return 0; fi
    return 1
  fi
  if [ "$k" = "$ESC" ]; then
    if IFS= read -rsn1 -t 1 k2; then
      if [ "$k2" = "[" ] || [ "$k2" = "O" ]; then
        IFS= read -rsn1 -t 1 k3 || k3=""
        case "$k3" in
          A) UI_KEY="UP" ;;
          B) UI_KEY="DOWN" ;;
          *) UI_KEY="OTHER" ;;
        esac
      else
        UI_KEY="OTHER"
      fi
    else
      UI_KEY="ESC"
    fi
    return 0
  fi
  if [ -z "$k" ]; then
    UI_KEY="ENTER"
    return 0
  fi
  if [ "$k" = $'\xd0' ] || [ "$k" = $'\xd1' ]; then
    IFS= read -rsn1 -t 1 k2 || k2=""
    k="$k$k2"
  fi
  UI_KEY="$k"
  return 0
}

ui_confirm() {
  # ui_confirm <question> [y|n default]: single key, no Enter needed. Returns 0 for yes.
  # yes: y Y д Д н Н 1 · no: n N т Т 2 q Q й Й Esc · Enter: default · EOF: no
  local q="$1" def="${2:-n}" hint ans=""
  if [ "$def" = "y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
  printf '  %s?%s %s%s%s %s%s%s ' "$C_ACCENT_B" "$C_RESET" "$C_BOLD" "$q" "$C_RESET" "$C_MUTED" "$hint" "$C_RESET"
  while [ -z "$ans" ]; do
    if ! ui_read_key; then ans="n"; break; fi
    case "$UI_KEY" in
      ENTER) ans="$def" ;;
      y|Y|1|д|Д|н|Н) ans="y" ;;
      n|N|2|q|Q|т|Т|й|Й|ESC) ans="n" ;;
      *) ;;
    esac
  done
  if [ "$ans" = "y" ]; then
    printf '%s%s%s\n' "$C_OK" "$(tr_text "Да" "Yes")" "$C_RESET"
    return 0
  fi
  printf '%s%s%s\n' "$C_MUTED" "$(tr_text "Нет" "No")" "$C_RESET"
  return 1
}

ui_pause_menu() {
  printf '\n  %s%s%s' "$C_MUTED" "$(tr_text "Нажмите любую клавишу, чтобы вернуться в меню…" "Press any key to return to the menu…")" "$C_RESET"
  ui_read_key || true
  printf '\n'
}

# ---- Human-readable status words (never print raw codes) -------------------

net_ipv6_human() {
  case "$1" in
    not_available)          tr_text "отключён" "off" ;;
    same_as_https)          tr_text "через VPN" "via VPN" ;;
    same_country_dualstack) tr_text "тот же регион" "same region" ;;
    different_from_https)   tr_text "УТЕЧКА" "LEAK" ;;
    *)                      tr_text "н/д" "n/a" ;;
  esac
}

net_udp_human() {
  case "$1" in
    not_available) tr_text "закрыт" "blocked" ;;
    same_as_https) tr_text "через VPN" "via VPN" ;;
    *)             tr_text "в обход прокси" "bypasses proxy" ;;
  esac
}

net_dns_human() {
  case "$1" in
    same_country)                  tr_text "совпадает" "matches" ;;
    country_mismatch)              tr_text "УТЕЧКА" "LEAK" ;;
    different_country_non_blocked) tr_text "глобальный" "global" ;;
    observed)                      tr_text "проверен" "verified" ;;
    *)                             tr_text "н/д" "n/a" ;;
  esac
}

backup_reason_human() {
  case "$1" in
    runtime-guard)        tr_text "Защита среды" "Runtime Guard" ;;
    repair|config-repair) tr_text "Исправление настроек" "Config repair" ;;
    *)                    printf '%s' "$1" ;;
  esac
}

ru_plural() {
  # ru_plural <n> <one> <few> <many>
  local m10=$(( $1 % 10 )) m100=$(( $1 % 100 ))
  if [ "$m10" -eq 1 ] && [ "$m100" -ne 11 ]; then
    printf '%s' "$2"
  elif [ "$m10" -ge 2 ] && [ "$m10" -le 4 ] && { [ "$m100" -lt 12 ] || [ "$m100" -gt 14 ]; }; then
    printf '%s' "$3"
  else
    printf '%s' "$4"
  fi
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

backup_list_ids() {
  # Prints sealed backup IDs, newest first (IDs start with a sortable UTC timestamp)
  [ -d "$BACKUPS_DIR" ] || return 0
  local name
  ls -1 "$BACKUPS_DIR" 2>/dev/null | sort -r | while IFS= read -r name; do
    [ -n "$name" ] || continue
    if [ -f "$BACKUPS_DIR/$name/manifest.json" ] && grep -Eq '"sealed":[[:space:]]*true' "$BACKUPS_DIR/$name/manifest.json" 2>/dev/null; then
      printf '%s\n' "$name"
    fi
  done
}

backup_id_local_time() {
  # "20261129T043000Z-ab12cd34" -> local "29.11.2026 07:30" (RU) / "2026-11-29 07:30" (EN)
  local id="$1" ts="${1%%-*}" epoch="" out="" fmt
  case "$ts" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z) ;;
    *) printf '%s' "$id"; return 0 ;;
  esac
  if [ "$UI_LANG" = "en" ]; then fmt='+%Y-%m-%d %H:%M'; else fmt='+%d.%m.%Y %H:%M'; fi
  # BSD date (macOS): parse as UTC, print in local time
  epoch="$(date -j -u -f '%Y%m%dT%H%M%SZ' "$ts" '+%s' 2>/dev/null || true)"
  case "$epoch" in
    ''|*[!0-9]*) epoch="" ;;
  esac
  if [ -n "$epoch" ]; then out="$(date -r "$epoch" "$fmt" 2>/dev/null || true)"; fi
  # GNU date fallback
  if [ -z "$out" ] && date --version >/dev/null 2>&1; then
    out="$(date -d "${ts:0:4}-${ts:4:2}-${ts:6:2}T${ts:9:2}:${ts:11:2}:${ts:13:2}Z" "$fmt" 2>/dev/null || true)"
  fi
  if [ -z "$out" ]; then
    if [ "$UI_LANG" = "en" ]; then
      out="${ts:0:4}-${ts:4:2}-${ts:6:2} ${ts:9:2}:${ts:11:2} UTC"
    else
      out="${ts:6:2}.${ts:4:2}.${ts:0:4} ${ts:9:2}:${ts:11:2} UTC"
    fi
  fi
  printf '%s' "$out"
}

backup_describe() {
  # backup_describe <id> -> "29.11.2026 04:30 · Защита среды · 3 файла"
  local id="$1" mf="$BACKUPS_DIR/$1/manifest.json" reason="" cnt=0 files
  reason="$(sed -n 's/.*"reason":[[:space:]]*"\([^"]*\)".*/\1/p' "$mf" 2>/dev/null | head -n 1)"
  cnt="$(grep -c '"index":' "$mf" 2>/dev/null || true)"
  case "$cnt" in
    ''|*[!0-9]*) cnt=0 ;;
  esac
  if [ "$UI_LANG" = "en" ]; then
    if [ "$cnt" -eq 1 ]; then files="1 file"; else files="$cnt files"; fi
  else
    files="$cnt $(ru_plural "$cnt" "файл" "файла" "файлов")"
  fi
  printf '%s · %s · %s' "$(backup_id_local_time "$id")" "$(backup_reason_human "${reason:-repair}")" "$files"
}

backup_restore() {
  local req_id="${1:-latest}"
  local do_apply="${2:-0}"
  local do_force="${3:-0}"
  local from_menu="${4:-0}"
  local r_lbl
  r_lbl="$(tr_text "Восстановление" "Restore")"

  if [ ! -d "$BACKUPS_DIR" ]; then
    ui_badge info "$r_lbl" "$(tr_text "Резервных копий пока нет" "No backups found yet")"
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
    ui_badge err "$r_lbl" "$(tr_text "Резервная копия не найдена" "Backup not found"): $req_id"
    return 2
  fi

  local b_id
  b_id="$(basename "$chosen_dir")"
  ui_badge info "$(tr_text "Резервная копия" "Backup")" "$(backup_describe "$b_id")"
  ui_subitem "ID: $b_id"

  local mfile="$chosen_dir/manifest.json"
  local entry_lines=() eline
  while IFS= read -r eline; do
    [ -n "$eline" ] && entry_lines+=("$eline")
  done <<EOF
$(grep -E '"index":[[:space:]]*[0-9]+' "$mfile" 2>/dev/null || true)
EOF

  if [ "${#entry_lines[@]}" -eq 0 ]; then
    ui_badge info "$r_lbl" "$(tr_text "В резервной копии нет изменённых файлов" "No file entries in this backup")"
    return 0
  fi

  # Pre-flight verification of backup integrity and post-repair modifications
  local row idx ex bsha aex asha p slot curr_sha
  for row in "${entry_lines[@]}"; do
    idx="$(printf '%s' "$row" | sed -n 's/.*"index":[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
    p="$(printf '%s' "$row" | sed -n 's/.*"path":[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')"
    ex="$(printf '%s' "$row" | sed -n -E 's/.*"existed":[[:space:]]*(true|false).*/\1/p')"
    bsha="$(printf '%s' "$row" | sed -n 's/.*"before_sha256":[[:space:]]*"\([^"]*\)".*/\1/p')"
    aex="$(printf '%s' "$row" | sed -n -E 's/.*"after_exists":[[:space:]]*(true|false).*/\1/p')"
    asha="$(printf '%s' "$row" | sed -n 's/.*"after_sha256":[[:space:]]*"\([^"]*\)".*/\1/p')"
    slot="$(printf '%03d' "$idx")"

    if [ "$ex" = "true" ]; then
      local dpath="$chosen_dir/${slot}.data"
      if [ ! -f "$dpath" ] || [ "$(sha256_file "$dpath")" != "$bsha" ]; then
        ui_badge err "$r_lbl" "$(tr_text "Резервная копия повреждена (не совпадает SHA-256):" "Corrupt backup data (SHA-256 mismatch):") $p"
        return 2
      fi
    fi

    if [ "$do_force" -ne 1 ]; then
      local ex_now="false"
      [ -f "$p" ] && ex_now="true"
      if [ "$aex" != "$ex_now" ]; then
        ui_badge err "$r_lbl" "$(tr_text "Файл изменён вручную после исправления (добавьте --force):" "File modified after repair (pass --force):") $p"
        return 2
      fi
      if [ "$ex_now" = "true" ]; then
        curr_sha="$(sha256_file "$p")"
        if [ "$curr_sha" != "$asha" ]; then
          ui_badge err "$r_lbl" "$(tr_text "Файл изменён вручную после исправления (добавьте --force):" "File modified after repair (pass --force):") $p"
          return 2
        fi
      fi
    fi

    if [ "$do_apply" -ne 1 ]; then
      ui_subitem "$(ui_short_path "$p")"
    fi
  done

  if [ "$do_apply" -ne 1 ]; then
    if [ "$from_menu" -eq 1 ]; then
      ui_badge info "$r_lbl" "$(tr_text "Проверка SHA-256 пройдена · будут восстановлены файлы выше" "SHA-256 check passed · the files above will be restored")"
    else
      ui_badge info "$r_lbl" "$(tr_text "Режим просмотра: добавьте --apply, чтобы восстановить файлы" "Preview mode (pass --apply to restore)")"
    fi
    return 0
  fi

  # Apply the atomic restore in pure POSIX shell
  for row in "${entry_lines[@]}"; do
    idx="$(printf '%s' "$row" | sed -n 's/.*"index":[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
    p="$(printf '%s' "$row" | sed -n 's/.*"path":[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')"
    ex="$(printf '%s' "$row" | sed -n -E 's/.*"existed":[[:space:]]*(true|false).*/\1/p')"
    slot="$(printf '%03d' "$idx")"
    if [ "$ex" = "true" ]; then
      cat "$chosen_dir/${slot}.data" | write_atomic "$p" || return 2
    else
      if [ -f "$p" ] && [ ! -L "$p" ]; then
        rm -f "$p"
      fi
    fi
  done

  ui_badge ok "$r_lbl" "$(tr_text "Исходные файлы восстановлены" "Original state restored successfully")"
  return 0
}
