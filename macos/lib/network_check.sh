# macos/lib/network_check.sh
# Darwin System Proxy (scutil --proxy), Hidden Proxy Audit, Dual-Route Cloudflare/Anthropic Probes,
# IPv6, Zero-Xcode-CLT Perl/Python RFC 5389 UDP STUN, scutil --dns + DNS Leak, IPAPI/WhatIsMyIP/Cymru,
# and HMAC-SHA256 Egress Stability.

SYS_PROXY_CFG=0
SYS_PROXY_HTTP=""
SYS_PROXY_HTTPS=""
SYS_PROXY_SOCKS=""
SYS_PROXY_PAC_ONLY=0
SYS_PROXY_SOCKS_ONLY=0
SYS_PROXY_DISPLAY=""

format_host_port_url() {
  local scheme="$1" host="$2" port="$3"
  case "$host" in
    *[[:space:]/@]*) printf ''; return ;;
  esac
  case "$port" in
    ''|*[!0-9]*) printf ''; return ;;
  esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then printf ''; return; fi
  case "$host" in
    *:*) printf '%s://[%s]:%s' "$scheme" "$host" "$port" ;;
    *)   printf '%s://%s:%s' "$scheme" "$host" "$port" ;;
  esac
}

detect_system_proxy() {
  SYS_PROXY_CFG=0
  SYS_PROXY_HTTP=""
  SYS_PROXY_HTTPS=""
  SYS_PROXY_SOCKS=""
  SYS_PROXY_PAC_ONLY=0
  SYS_PROXY_SOCKS_ONLY=0
  SYS_PROXY_DISPLAY=""

  if [ -x /usr/sbin/scutil ] || have scutil; then
    local sc
    sc="$(scutil --proxy 2>/dev/null || true)"
    local http_en http_host http_port https_en https_host https_port socks_en socks_host socks_port pac_en
    http_en="$(printf '%s\n' "$sc" | awk -F':' '/HTTPEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    http_host="$(printf '%s\n' "$sc" | awk -F':' '/HTTPProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    http_port="$(printf '%s\n' "$sc" | awk -F':' '/HTTPPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    https_en="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    https_host="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    https_port="$(printf '%s\n' "$sc" | awk -F':' '/HTTPSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    socks_en="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    socks_host="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSProxy /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    socks_port="$(printf '%s\n' "$sc" | awk -F':' '/SOCKSPort /{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"
    pac_en="$(printf '%s\n' "$sc" | awk -F':' '/ProxyAutoConfigEnable/{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}')"

    if [ "$http_en" = "1" ]; then
      SYS_PROXY_HTTP="$(format_host_port_url "http" "$http_host" "$http_port")"
    fi
    if [ "$https_en" = "1" ]; then
      SYS_PROXY_HTTPS="$(format_host_port_url "http" "$https_host" "$https_port")"
    fi
    if [ "$socks_en" = "1" ]; then
      SYS_PROXY_SOCKS="$(format_host_port_url "socks5" "$socks_host" "$socks_port")"
    fi
    if [ -z "$SYS_PROXY_HTTPS" ] && [ -n "$SYS_PROXY_HTTP" ]; then
      SYS_PROXY_HTTPS="$SYS_PROXY_HTTP"
    fi
    if [ -z "$SYS_PROXY_HTTP" ] && [ -n "$SYS_PROXY_HTTPS" ]; then
      SYS_PROXY_HTTP="$SYS_PROXY_HTTPS"
    fi
    if [ -z "$SYS_PROXY_HTTPS" ] && [ -n "$SYS_PROXY_SOCKS" ]; then
      SYS_PROXY_SOCKS_ONLY=1
      SYS_PROXY_HTTP="$SYS_PROXY_SOCKS"
      SYS_PROXY_HTTPS="$SYS_PROXY_SOCKS"
    fi
    if [ -z "$SYS_PROXY_HTTPS" ] && [ "$pac_en" = "1" ]; then
      SYS_PROXY_PAC_ONLY=1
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

audit_hidden_proxies() {
  # Prints "location" lines (never prints credentials)
  local v val
  for v in HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NPM_CONFIG_PROXY NPM_CONFIG_HTTPS_PROXY; do
    eval "val=\${$v:-}"
    [ -n "$val" ] && printf 'env:%s\n' "$v"
  done
  local f
  for f in \
    "$HOME_DIR/.gitconfig" \
    "$HOME_DIR/.config/git/config" \
    "$HOME_DIR/.npmrc" \
    "$HOME_DIR/.zshrc" \
    "$HOME_DIR/.zprofile" \
    "$HOME_DIR/.zshenv" \
    "$HOME_DIR/.bashrc" \
    "$HOME_DIR/.bash_profile" \
    "$HOME_DIR/.profile" \
    "$HOME_DIR/.config/fish/config.fish"; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    awk '
      /^[ \t]*#/ || /^[ \t]*;/ { next }
      tolower($0) ~ /(https?-proxy|http_proxy|https_proxy|all_proxy)[ \t]*=|^[ \t]*proxy[ \t]*=|set[ \t]+-x[ \t]+(http_proxy|https_proxy|all_proxy)[ \t]+/ {
        printf "%s:%d\n", FILENAME, FNR
      }
    ' "$f" 2>/dev/null || true
  done
}

PROXY_PORTS_EXPOSED=0
PROXY_PORTS_CLASH_7890=0
PROXY_PORTS_NUMS=""
PROXY_PORTS_SUMMARY=""

audit_local_proxy_ports() {
  # Fast local TCP LISTEN scan for fingerprinted default proxy ports (7890/7891/7897 Clash, 10808/10809 v2rayN, 2080/2081 NekoBox).
  # Uses /usr/sbin/netstat -an -p tcp on macOS so root-owned TUN helper daemons (FlClashCore/mihomo) are detected without sudo.
  PROXY_PORTS_EXPOSED=0
  PROXY_PORTS_CLASH_7890=0
  PROXY_PORTS_NUMS=""
  PROXY_PORTS_SUMMARY=""

  local raw_ports=""
  if [ "${AEGIS_MOCK_LISTEN_PORTS+x}" = "x" ]; then
    raw_ports="$(printf '%s\n' "$AEGIS_MOCK_LISTEN_PORTS" | tr ', ' '\n\n')"
  elif [ -x /usr/sbin/netstat ]; then
    raw_ports="$(/usr/sbin/netstat -an -p tcp 2>/dev/null | awk '
      /LISTEN/ {
        ep = $4
        sub(/^.*[.:]/, "", ep)
        if (ep ~ /^(7890|7891|7897|10808|10809|2080|2081)$/) print ep
      }
    ')"
  elif have ss; then
    raw_ports="$(ss -tln 2>/dev/null | awk '
      /LISTEN/ {
        ep = $4
        sub(/^.*[.:]/, "", ep)
        if (ep ~ /^(7890|7891|7897|10808|10809|2080|2081)$/) print ep
      }
    ')"
  elif have netstat; then
    raw_ports="$(netstat -an 2>/dev/null | awk '
      /LISTEN/ {
        ep = $4
        sub(/^.*[.:]/, "", ep)
        if (ep ~ /^(7890|7891|7897|10808|10809|2080|2081)$/) print ep
      }
    ')"
  elif have perl; then
    raw_ports="$(perl -MIO::Socket::INET -e '
      for my $p (7890, 7891, 7897, 10808, 10809, 2080, 2081) {
        my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => $p, Proto => "tcp", Timeout => 0.08);
        if ($s) { close $s; print "$p\n"; }
      }
    ' 2>/dev/null || true)"
  fi

  local p label
  for p in 7890 7891 7897 10808 10809 2080 2081; do
    if printf '%s\n' "$raw_ports" | grep -Fxq "$p" 2>/dev/null; then
      PROXY_PORTS_EXPOSED=1
      [ "$p" = "7890" ] && PROXY_PORTS_CLASH_7890=1
      case "$p" in
        7890)  label="7890 (Clash / FlClash)" ;;
        7891)  label="7891 (Clash SOCKS)" ;;
        7897)  label="7897 (Clash Verge)" ;;
        10808) label="10808 (v2rayN / Xray)" ;;
        10809) label="10809 (v2rayN HTTP)" ;;
        2080)  label="2080 (NekoBox / Sing-box)" ;;
        2081)  label="2081 (NekoBox HTTP)" ;;
      esac
      if [ -z "$PROXY_PORTS_NUMS" ]; then
        PROXY_PORTS_NUMS="$p"
        PROXY_PORTS_SUMMARY="$label"
      else
        PROXY_PORTS_NUMS="$PROXY_PORTS_NUMS, $p"
        PROXY_PORTS_SUMMARY="$PROXY_PORTS_SUMMARY, $label"
      fi
    fi
  done
}

configured_macos_dns_count() {
  if [ -x /usr/sbin/scutil ] || have scutil; then
    scutil --dns 2>/dev/null | awk '/nameserver\[[0-9]+\][ \t]*:/{gsub(/%[a-zA-Z0-9]+/,"",$3); print $3}' | sort -u | wc -l | tr -d ' '
  else
    printf '0'
  fi
}

# ---- Network check state ---------------------------------------------------

LAST_NET_CHECKED=0
NET_ROUTE="direct"
NET_VERIFIED=0
NET_MASKED_IP="(none)"
NET_COUNTRY=""
NET_COLO=""
NET_ANTHROPIC_DETAIL=""
NET_DIRECT_DETAIL=""
NET_SYSTEM_DETAIL="not_configured"
NET_TZ="UTC"
NET_LOCALE="en_US.UTF-8"
NET_DISAGREE=0
NET_GEO_COUNTRY=""
NET_IPV6_STATUS="not_available"
NET_IPV6_COUNTRY=""
NET_STUN_STATUS="not_available"
NET_STUN_MASKED=""
NET_DNS_STATUS="unavailable"
NET_DNS_COUNTRY=""
NET_DNS_MASKED=""
NET_DNS_SERVERS_COUNT="0"
NET_TYPE="unknown"
NET_ASN=""
NET_ORG=""
NET_IS_TOR=0
NET_IS_ABUSER=0
NET_PROXY_SPLIT=0
NET_STABILITY="first_observation"
NET_PREV_COUNTRY=""

run_darwin_curl() {
  local mode="$1"
  shift
  local curl_bin="/usr/bin/curl"
  [ -x "$curl_bin" ] || curl_bin="curl"
  if [ "$mode" = "direct" ]; then
    env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u http_proxy -u https_proxy -u all_proxy NO_PROXY='*' no_proxy='*' \
      "$curl_bin" -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
  else
    if [ "$SYS_PROXY_CFG" -eq 1 ]; then
      HTTP_PROXY="$SYS_PROXY_HTTP" HTTPS_PROXY="$SYS_PROXY_HTTPS" NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1" \
        "$curl_bin" -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
    else
      "$curl_bin" -q --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 5 --max-time 10 "$@" 2>/dev/null
    fi
  fi
}

fetch_cf_trace() {
  local mode="$1" v6="${2:-0}"
  local extra=()
  [ "$v6" -eq 1 ] && extra+=("--ipv6")
  run_darwin_curl "$mode" --fail \
    --header "Accept: text/plain" \
    --header "Cache-Control: no-store" \
    --user-agent "AegisClaude/network-diagnostic" \
    "${extra[@]+"${extra[@]}"}" \
    "https://cloudflare.com/cdn-cgi/trace" || true
}

probe_anthropic_darwin() {
  local mode="$1"
  local out code
  out="$(run_darwin_curl "$mode" \
    --request POST \
    --header "content-type: application/json" \
    --header "anthropic-version: 2023-06-01" \
    --data "{}" \
    --output - \
    --write-out "\n__http_status__:%{http_code}" \
    --url "https://api.anthropic.com/v1/messages" || true)"
  code="$(printf '%s\n' "$out" | sed -n 's/^__http_status__:\([0-9][0-9][0-9]\)$/\1/p' | tail -n 1)"
  [ -z "$code" ] && code="000"
  if [ "$code" = "403" ] && printf '%s' "$out" | grep -Eiq 'Request not allowed'; then
    printf '403:Request not allowed'
  else
    printf '%s' "$code"
  fi
}

is_anthropic_allowed() {
  local c="${1%%:*}"
  case "$c" in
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
    IE) printf 'Europe/Dublin' ;;
    PL) printf 'Europe/Warsaw' ;;
    FI) printf 'Europe/Helsinki' ;;
    SE) printf 'Europe/Stockholm' ;;
    CH) printf 'Europe/Zurich' ;;
    AT) printf 'Europe/Vienna' ;;
    ES) printf 'Europe/Madrid' ;;
    IT) printf 'Europe/Rome' ;;
    TR) printf 'Europe/Istanbul' ;;
    AE) printf 'Asia/Dubai' ;;
    SG) printf 'Asia/Singapore' ;;
    JP) printf 'Asia/Tokyo' ;;
    KR) printf 'Asia/Seoul' ;;
    HK) printf 'Asia/Hong_Kong' ;;
    IN) printf 'Asia/Kolkata' ;;
    KZ) printf 'Asia/Almaty' ;;
    US) printf 'America/New_York' ;;
    CA) printf 'America/Toronto' ;;
    AU) printf 'Australia/Sydney' ;;
    NZ) printf 'Pacific/Auckland' ;;
    *)  printf 'UTC' ;;
  esac
}

classify_network_org() {
  local org_lc
  org_lc="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$org_lc" in
    *amazon*|*azure*|*cloud*|*digitalocean*|*linode*|*vultr*|*ovh*|*hetzner*|*host*|*datacenter*|*"data center"*|*colo*|*choopa*|*oracle*|*leaseweb*|*contabo*|*melbicom*|*aeza*|*selectel*|*vps*|*vds*|*server*)
      printf 'datacenter'
      ;;
    *mobile*|*wireless*|*cellular*)
      printf 'mobile'
      ;;
    "")
      printf 'unknown'
      ;;
    *)
      printf 'isp'
      ;;
  esac
}

lookup_cymru_asn() {
  # lookup_cymru_asn <ipv4> -> prints "AS12345|CC|Org Name"
  local ip="$1"
  case "$ip" in
    [0-9]*.[0-9]*.[0-9]*.[0-9]*) ;;
    *) return 1 ;;
  esac
  local rev
  rev="$(printf '%s' "$ip" | awk -F. '{printf "%s.%s.%s.%s.origin.asn.cymru.com", $4, $3, $2, $1}')"
  local line=""
  if have dig; then
    line="$(dig +short +time=2 +tries=1 TXT "$rev" 2>/dev/null | tr -d '"' | head -n 1)"
  elif have nslookup; then
    line="$(nslookup -type=txt "$rev" 2>/dev/null | sed -n 's/.*"\([^"]*\)".*/\1/p' | head -n 1)"
  fi
  [ -n "$line" ] || return 1
  local asn cc org=""
  asn="$(printf '%s' "$line" | awk -F'|' '{gsub(/[ \t]/,"",$1); print $1}' | awk '{print $1}')"
  cc="$(printf '%s' "$line" | awk -F'|' '{gsub(/[ \t]/,"",$3); print $3}')"
  if [ -n "$asn" ] && have dig; then
    local asline
    asline="$(dig +short +time=2 +tries=1 TXT "AS${asn}.asn.cymru.com" 2>/dev/null | tr -d '"' | head -n 1)"
    org="$(printf '%s' "$asline" | awk -F'|' '{gsub(/^[ \t]+|[ \t]+$/,"",$5); print $5}')"
  fi
  [ -n "$asn" ] && printf 'AS%s|%s|%s' "$asn" "$cc" "$org"
}

probe_udp_stun() {
  # Prints "<status>|<masked_ip>" without needing Xcode CLT (uses /usr/bin/perl first, then $PY)
  local expected_ip="$1"
  local found_ip=""
  if have perl; then
    found_ip="$(perl -MIO::Socket::INET -e '
      my $sock = IO::Socket::INET->new(Proto => "udp", PeerAddr => "stun.l.google.com", PeerPort => 19302);
      exit 0 unless $sock;
      my $tx = ""; $tx .= chr(int(rand(256))) for 1..12;
      my $pkt = pack("nnN", 0x0001, 0, 0x2112A442) . $tx;
      $sock->send($pkt) or exit 0;
      my $rin = ""; vec($rin, fileno($sock), 1) = 1;
      exit 0 unless select($rin, undef, undef, 3.0);
      my $resp = ""; $sock->recv($resp, 1500);
      exit 0 if length($resp) < 20;
      my ($t, $l, $mc) = unpack("nnN", substr($resp, 0, 8));
      exit 0 unless $t == 0x0101 && $mc == 0x2112A442 && substr($resp, 8, 12) eq $tx;
      my $off = 20; my $fb = "";
      while ($off + 4 <= length($resp)) {
        my ($at, $al) = unpack("nn", substr($resp, $off, 4));
        last if $off + 4 + $al > length($resp);
        my $v = substr($resp, $off + 4, $al);
        if ($at == 0x0020 && $al >= 8 && ord(substr($v, 1, 1)) == 1) {
          my @b = unpack("C4", substr($v, 4, 4));
          my @m = (0x21, 0x12, 0xA4, 0x42);
          print join(".", map { $b[$_] ^ $m[$_] } 0..3);
          exit 0;
        } elsif ($at == 0x0001 && $al >= 8 && ord(substr($v, 1, 1)) == 1) {
          $fb = join(".", unpack("C4", substr($v, 4, 4)));
        }
        $off += 4 + (($al + 3) & ~3);
      }
      print $fb if $fb;
    ' 2>/dev/null || true)"
  elif [ -n "$PY" ]; then
    found_ip="$("$PY" - <<'EOF' 2>/dev/null || true
import os, socket, struct
tx = os.urandom(12)
pkt = struct.pack("!HHI", 0x0001, 0, 0x2112A442) + tx
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3.0)
try:
    s.sendto(pkt, ("stun.l.google.com", 19302))
    d, _ = s.recvfrom(1500)
    if len(d) >= 20 and d[0:2] == b"\x01\x01" and d[4:8] == b"\x21\x12\xa4\x42" and d[8:20] == tx:
        off = 20
        while off + 4 <= len(d):
            at, al = struct.unpack("!HH", d[off:off+4])
            v = d[off+4:off+4+al]
            if at == 0x0020 and al >= 8 and v[1] == 1:
                mc = b"\x21\x12\xa4\x42"
                print(".".join(str(v[4+i] ^ mc[i]) for i in range(4)))
                break
            off += 4 + ((al + 3) & ~3)
finally:
    s.close()
EOF
    )"
  fi

  if [ -z "$found_ip" ]; then
    printf 'not_available|'
  elif [ "$found_ip" = "$expected_ip" ]; then
    printf 'same_as_https|%s' "$(mask_ip "$found_ip")"
  else
    printf 'different_from_https|%s' "$(mask_ip "$found_ip")"
  fi
}

check_ip_stability_hmac() {
  # check_ip_stability_hmac <raw_ip> <country> <persist_0_or_1>
  local raw_ip="$1" cc="$2" persist="${3:-0}"
  NET_STABILITY="first_observation"
  NET_PREV_COUNTRY=""
  [ -n "$raw_ip" ] && have openssl || return 0

  local key_file="$STATE_DIR/network-fingerprint.key"
  local obs_file="$STATE_DIR/network-observation.json"
  local key_hex=""

  if [ -f "$key_file" ] && [ ! -L "$key_file" ]; then
    key_hex="$(cat "$key_file" 2>/dev/null | tr -d '[:space:]')"
  fi
  if [ "${#key_hex}" -lt 64 ]; then
    [ "$persist" -eq 1 ] || return 0
    mkdir -p "$STATE_DIR"
    key_hex="$(openssl rand -hex 32)"
    printf '%s\n' "$key_hex" | write_atomic "$key_file"
    chmod 600 "$key_file" 2>/dev/null || true
  fi

  local norm_ip fp
  norm_ip="$(printf '%s' "$raw_ip" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  fp="$(printf '%s' "$norm_ip" | openssl dgst -sha256 -mac HMAC -macopt "hexkey:$key_hex" 2>/dev/null | awk '{print $NF}')"
  if [ -z "$fp" ]; then
    fp="$(printf '%s' "$norm_ip" | openssl dgst -sha256 -hmac "$key_hex" 2>/dev/null | awk '{print $NF}')"
  fi
  [ -n "$fp" ] || return 0

  if [ -f "$obs_file" ] && [ ! -L "$obs_file" ]; then
    local prev_fp prev_cc
    prev_fp="$(run_js_or_py_json_get "$obs_file" "fingerprint")"
    prev_cc="$(run_js_or_py_json_get "$obs_file" "country_code")"
    NET_PREV_COUNTRY="$prev_cc"
    if [ -n "$prev_fp" ]; then
      if [ "$prev_fp" = "$fp" ]; then
        NET_STABILITY="same_egress_as_previous_observation"
      else
        NET_STABILITY="egress_changed_since_previous_observation"
      fi
    fi
  fi

  if [ "$persist" -eq 1 ]; then
    mkdir -p "$STATE_DIR"
    printf '{\n  "fingerprint": "%s",\n  "country_code": "%s",\n  "observed_at": "%s"\n}\n' \
      "$fp" "$cc" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" | write_atomic "$obs_file"
    chmod 600 "$obs_file" 2>/dev/null || true
  fi
}

run_full_network_check() {
  local persist="${1:-0}"
  ui_progress_step 1 "Маршрут к Cloudflare и Anthropic" "Cloudflare & Anthropic route"
  detect_system_proxy
  NET_DNS_SERVERS_COUNT="$(configured_macos_dns_count)"

  local sys_trace="" dir_trace="" sys_ip="" sys_loc="" dir_ip="" dir_loc=""
  if [ "$SYS_PROXY_CFG" -eq 1 ]; then
    sys_trace="$(fetch_cf_trace system 0)"
    sys_ip="$(printf '%s\n' "$sys_trace" | sed -n 's/^ip=//p' | head -n 1)"
    sys_loc="$(printf '%s\n' "$sys_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
  fi
  dir_trace="$(fetch_cf_trace direct 0)"
  dir_ip="$(printf '%s\n' "$dir_trace" | sed -n 's/^ip=//p' | head -n 1)"
  dir_loc="$(printf '%s\n' "$dir_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"

  NET_PROXY_SPLIT=0
  if [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$sys_ip" ] && [ -n "$dir_ip" ] && [ "$sys_ip" != "$dir_ip" ]; then
    NET_PROXY_SPLIT=1
  fi

  local sys_probe="not_configured" dir_probe=""
  if [ "$SYS_PROXY_CFG" -eq 1 ]; then
    sys_probe="$(probe_anthropic_darwin system)"
    NET_SYSTEM_DETAIL="HTTP $sys_probe"
  fi
  dir_probe="$(probe_anthropic_darwin direct)"
  NET_DIRECT_DETAIL="HTTP $dir_probe"

  local chosen="direct" chosen_trace="$dir_trace" chosen_probe="$dir_probe"
  if [ "$ROUTE_PREF" = "system" ]; then
    chosen="system"; chosen_trace="$sys_trace"; chosen_probe="$sys_probe"
  elif [ "$ROUTE_PREF" = "direct" ]; then
    chosen="direct"
  else
    if [ "$SYS_PROXY_CFG" -eq 1 ] && is_anthropic_allowed "$sys_probe"; then
      chosen="system"; chosen_trace="$sys_trace"; chosen_probe="$sys_probe"
    elif is_anthropic_allowed "$dir_probe"; then
      chosen="direct"; chosen_trace="$dir_trace"; chosen_probe="$dir_probe"
    elif [ "$SYS_PROXY_CFG" -eq 1 ] && [ -n "$sys_ip" ]; then
      chosen="system"; chosen_trace="$sys_trace"; chosen_probe="$sys_probe"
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
  if is_anthropic_allowed "$chosen_probe"; then
    NET_VERIFIED=1
    NET_ANTHROPIC_DETAIL="HTTP ${chosen_probe%%:*}"
  else
    NET_VERIFIED=0
    NET_ANTHROPIC_DETAIL="HTTP $chosen_probe"
  fi

  # Reputation: primary ipapi.is -> fallback whatismyip.ai -> fallback Team Cymru DNS
  ui_progress_step 2 "Репутация IP и ASN" "IP & ASN reputation"
  NET_TYPE="unknown"; NET_ASN=""; NET_ORG=""; NET_IS_TOR=0; NET_IS_ABUSER=0
  local rep_tz="" rep_cc=""
  if [ -n "$eg_ip" ]; then
    local rep_json
    rep_json="$(run_darwin_curl "$chosen" --header "Accept: application/json" --url "https://api.ipapi.is/?q=$eg_ip" || true)"
    if [ -n "$rep_json" ]; then
      rep_tz="$(parse_json_str "$rep_json" "location.timezone")"
      [ -z "$rep_tz" ] && rep_tz="$(parse_json_str "$rep_json" "timezone")"
      rep_cc="$(parse_json_str "$rep_json" "location.country_code" | tr '[:lower:]' '[:upper:]')"
      local raw_asn raw_org raw_type is_dc is_tor is_ab
      raw_asn="$(parse_json_str "$rep_json" "asn.asn")"
      raw_org="$(parse_json_str "$rep_json" "asn.org")"
      raw_type="$(parse_json_str "$rep_json" "asn.type" | tr '[:upper:]' '[:lower:]')"
      if [ -z "$raw_asn" ] && [ -z "$raw_org" ]; then
        local compact_asn
        compact_asn="$(parse_json_str "$rep_json" "asn")"
        case "$compact_asn" in
          AS*)
            NET_ASN="${compact_asn%% *}"
            NET_ORG="${compact_asn#* }"
            ;;
          *) NET_ORG="$compact_asn" ;;
        esac
      else
        [ -n "$raw_asn" ] && NET_ASN="AS$raw_asn"
        NET_ORG="$raw_org"
      fi
      is_dc="$(parse_json_str "$rep_json" "is_datacenter")"
      is_tor="$(parse_json_str "$rep_json" "is_tor")"
      is_ab="$(parse_json_str "$rep_json" "is_abuser")"
      [ "$is_tor" = "true" ] && NET_IS_TOR=1
      [ "$is_ab" = "true" ] && NET_IS_ABUSER=1
      if [ "$is_dc" = "true" ] || [ "$raw_type" = "hosting" ]; then
        NET_TYPE="datacenter"
      else
        NET_TYPE="$(classify_network_org "$NET_ORG")"
      fi
    fi

    if [ "$NET_TYPE" = "unknown" ]; then
      local fb_json
      fb_json="$(run_darwin_curl "$chosen" --url "https://whatismyip.ai/api/ip" || true)"
      if [ -n "$fb_json" ]; then
        NET_ASN="$(parse_json_str "$fb_json" "asn")"
        NET_ORG="$(parse_json_str "$fb_json" "org")"
        [ -z "$NET_ORG" ] && NET_ORG="$(parse_json_str "$fb_json" "isp")"
        local fb_host
        fb_host="$(parse_json_str "$fb_json" "isHosting")"
        if [ "$fb_host" = "true" ]; then NET_TYPE="datacenter"; else NET_TYPE="$(classify_network_org "$NET_ORG")"; fi
      fi
    fi

    if [ "$NET_TYPE" = "unknown" ]; then
      local cym
      cym="$(lookup_cymru_asn "$eg_ip" || true)"
      if [ -n "$cym" ]; then
        NET_ASN="${cym%%|*}"
        local rest="${cym#*|}"
        [ -z "$rep_cc" ] && rep_cc="${rest%%|*}"
        NET_ORG="${rest#*|}"
        NET_TYPE="$(classify_network_org "$NET_ORG")"
      fi
    fi
  fi

  # Two-factor region & IANA TZ
  ui_progress_step 3 "Регион, часовой пояс и IPv6" "Region, timezone & IPv6"
  local geo_json geo_cc geo_tz
  geo_json="$(run_darwin_curl "$chosen" --url "https://reallyfreegeoip.org/json/" || true)"
  geo_cc="$(parse_json_str "$geo_json" "country_code" | tr '[:lower:]' '[:upper:]')"
  geo_tz="$(parse_json_str "$geo_json" "time_zone")"
  if ! printf '%s' "$geo_cc" | grep -Eq '^[A-Z]{2}$'; then
    if printf '%s' "$rep_cc" | grep -Eq '^[A-Z]{2}$'; then geo_cc="$rep_cc"; else geo_cc=""; fi
  fi
  NET_GEO_COUNTRY="$geo_cc"

  NET_DISAGREE=0
  if [ -n "$eg_loc" ] && [ -n "$geo_cc" ] && [ "$eg_loc" != "$geo_cc" ]; then
    NET_DISAGREE=1
    NET_TZ="UTC"
    NET_LOCALE="en_US.UTF-8"
  else
    local cand_tz="$geo_tz"
    [ -z "$cand_tz" ] && cand_tz="$rep_tz"
    if printf '%s' "$cand_tz" | grep -Eq '^[A-Za-z0-9/_+-]{2,64}$' && ! printf '%s' "$cand_tz" | grep -Fq '..'; then
      NET_TZ="$cand_tz"
    else
      NET_TZ="$(country_fallback_tz "$eg_loc")"
    fi
    case "$eg_loc" in
      RU|BY|CN|IR|KP|SY|CU) NET_TZ="UTC"; NET_LOCALE="en_US.UTF-8" ;;
      *)
        case "$NET_TZ" in
          Europe/Moscow|Europe/Minsk|Europe/Kaliningrad|Europe/Samara|Europe/Volgograd|Asia/Yekaterinburg|Asia/Omsk|Asia/Novosibirsk|Asia/Krasnoyarsk|Asia/Irkutsk|Asia/Yakutsk|Asia/Vladivostok|Asia/Shanghai|Asia/Urumqi|Asia/Tehran|Asia/Pyongyang)
            NET_TZ="UTC"
            ;;
        esac
        NET_LOCALE="$(country_to_locale "$eg_loc")"
        ;;
    esac
  fi

  # IPv6 leak check
  local v6_trace v6_ip v6_loc
  v6_trace="$(fetch_cf_trace "$chosen" 1)"
  v6_ip="$(printf '%s\n' "$v6_trace" | sed -n 's/^ip=//p' | head -n 1)"
  v6_loc="$(printf '%s\n' "$v6_trace" | sed -n 's/^loc=//p' | head -n 1 | tr '[:lower:]' '[:upper:]')"
  NET_IPV6_COUNTRY="$v6_loc"
  if [ -z "$v6_ip" ]; then
    NET_IPV6_STATUS="not_available"
  elif [ "$v6_ip" = "$eg_ip" ] && [ "$v6_loc" = "$eg_loc" ]; then
    NET_IPV6_STATUS="same_as_https"
  elif [ "$v6_loc" = "$eg_loc" ]; then
    NET_IPV6_STATUS="same_country_dualstack"
  else
    NET_IPV6_STATUS="different_from_https"
  fi

  # UDP STUN
  ui_progress_step 4 "UDP STUN и DNS" "UDP STUN & DNS"
  if [ -n "$eg_ip" ]; then
    local stun_res
    stun_res="$(probe_udp_stun "$eg_ip")"
    NET_STUN_STATUS="${stun_res%%|*}"
    NET_STUN_MASKED="${stun_res#*|}"
  fi

  # DNS leak check (o-o.myaddr.l.google.com TXT + resolver country check)
  local dns_ip=""
  if have dig; then
    dns_ip="$(dig +short +time=2 +tries=1 TXT o-o.myaddr.l.google.com 2>/dev/null | tr -d '"' | grep -Ev '^edns' | head -n 1)"
  elif have nslookup; then
    dns_ip="$(nslookup -type=txt o-o.myaddr.l.google.com 2>/dev/null | sed -n 's/.*"\([0-9a-fA-F:.]*\)".*/\1/p' | head -n 1)"
  fi
  if [ -n "$dns_ip" ]; then
    NET_DNS_MASKED="$(mask_ip "$dns_ip")"
    local dns_cc=""
    local dns_cym
    dns_cym="$(lookup_cymru_asn "$dns_ip" || true)"
    if [ -n "$dns_cym" ]; then
      local rpart="${dns_cym#*|}"
      dns_cc="${rpart%%|*}"
    fi
    NET_DNS_COUNTRY="$dns_cc"
    if [ -n "$dns_cc" ] && [ -n "$eg_loc" ]; then
      if [ "$dns_cc" = "$eg_loc" ]; then
        NET_DNS_STATUS="same_country"
      elif printf '%s' "$dns_cc" | grep -Eq '^(RU|BY|CN|IR)$' && ! printf '%s' "$eg_loc" | grep -Eq '^(RU|BY|CN|IR)$'; then
        NET_DNS_STATUS="country_mismatch"
      else
        NET_DNS_STATUS="different_country_non_blocked"
      fi
    else
      NET_DNS_STATUS="observed"
    fi
  else
    NET_DNS_STATUS="unavailable"
  fi

  check_ip_stability_hmac "$eg_ip" "$eg_loc" "$persist"
  LAST_NET_CHECKED=1
}
