#!/usr/bin/env bash
# Debian 12/13 or Ubuntu 22.04/24.04, systemd, amd64/arm64. Use a dedicated VPS.
# sudo bash us-proxy.sh [PUBLIC_IPV4|--pause-updates|--updates-status|--restore-updates]
set -euo pipefail
[[ $EUID == 0 && $# -le 1 ]] || { echo 'Usage: sudo bash us-proxy.sh [PUBLIC_IPV4|--pause-updates|--updates-status|--restore-updates]'; exit 1; }
. /etc/os-release
case "$ID:$VERSION_ID" in
  debian:12|debian:13|ubuntu:22.04|ubuntu:24.04) ;;
  *) echo "Unsupported: $ID $VERSION_ID"; exit 1 ;;
esac
case "$(dpkg --print-architecture)" in
  amd64|arm64) ;;
  *) echo 'Requires amd64 or arm64'; exit 1 ;;
esac
[[ -d /run/systemd/system ]] || { echo 'Requires systemd'; exit 1; }
# System-wide policy. Only create our own override and masks, keep prior settings.
policy=/var/lib/personal-ss-updates
override=/etc/apt/apt.conf.d/zzzz-personal-ss
units=(apt-daily.timer apt-daily-upgrade.timer update-notifier-download.timer
       update-notifier-motd.timer motd-news.timer fwupd-refresh.timer
       apt-show-versions.timer apt-listbugs.timer apticron.timer)
apt_policy() {
  cat <<'APT'
APT::Periodic::Enable "0";
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::Unattended-Upgrade "0";
APT::Periodic::AutocleanInterval "0";
Unattended-Upgrade::Automatic-Reboot "false";
APT
}
update_status() {
  local unit
  apt-config dump | grep -Ei '^(APT::Periodic::|Unattended-Upgrade::Automatic-Reboot ")' || :
  for unit in "${units[@]}"; do
    systemctl show "$unit" -p Id -p LoadState -p ActiveState --value | paste -sd ' ' -
  done
  if command -v snap >/dev/null; then LC_ALL=C timeout 15 snap refresh --time || echo 'Check snapd manually'; fi
  echo 'Other timers to review (including maintenance jobs):'
  systemctl list-timers --all --no-pager
}
pause_updates() {
  local unit path state timing
  install -d -m 700 "$policy"
  if [[ -e $override || -L $override ]]; then
    [[ -f $policy/apt && ! -L $override ]] && apt_policy | cmp -s - "$override" || { echo "Conflicting override: $override"; return 1; }
  else
    touch "$policy/apt"
    apt_policy | (set -C; umask 022; cat > "$override")
  fi
  if ! apt-config dump | grep -Fx 'APT::Periodic::Enable "0";' >/dev/null; then
    echo 'APT policy overridden. Inspect apt-config dump.'; return 1
  fi
  for unit in "${units[@]}"; do
    state=$(systemctl show -p LoadState --value "$unit")
    case "$state" in not-found|masked) continue ;; loaded) ;; *) echo "Review $unit ($state)"; continue ;; esac
    path=/etc/systemd/system/$unit
    if [[ -e $path || -L $path ]]; then echo "Custom unit left intact: $unit"; continue; fi
    if systemctl is-active --quiet "$unit"; then touch "$policy/$unit.active"; fi
    touch "$policy/$unit"
    ln -s /dev/null "$path"
    systemctl stop "$unit"
  done
  systemctl daemon-reload
  if command -v snap >/dev/null && [[ ! -e $policy/snap ]]; then
    if ! timing=$(LC_ALL=C timeout 15 snap refresh --time); then
      echo 'WARNING: snapd unavailable. Snap refresh policy unchanged.'
    elif grep -Eq '^[[:space:]]*hold:' <<<"$timing"; then
      echo 'Existing Snap hold preserved. Check its expiration.'
    elif timeout 30 snap refresh --hold; then
      touch "$policy/snap"
    else
      echo 'WARNING: Snap hold failed. Review snap refresh --time.'
    fi
  fi
  echo 'Automatic APT security patches disabled system-wide. Schedule manual maintenance.'
  echo 'Use --updates-status to check or --restore-updates to undo.'
}
restore_updates() {
  local unit path
  [[ -d $policy ]] || { echo 'No saved policy.'; return 0; }
  if [[ -f $policy/apt ]]; then
    if [[ -L $override ]] || { [[ -e $override ]] && ! apt_policy | cmp -s - "$override"; }; then
      echo "Override changed, review $override before restoring."; return 1
    fi
    rm -f "$override" "$policy/apt"
  fi
  for unit in "${units[@]}"; do
    [[ -f $policy/$unit ]] || continue
    path=/etc/systemd/system/$unit
    if [[ $(readlink "$path" || :) == /dev/null ]]; then unlink "$path"; fi
  done
  systemctl daemon-reload
  for unit in "${units[@]}"; do
    [[ -f $policy/$unit ]] || continue
    if [[ -f $policy/$unit.active ]]; then systemctl start "$unit"; fi
    rm -f "$policy/$unit" "$policy/$unit.active"
  done
  if [[ -f $policy/snap ]]; then
    timeout 30 snap refresh --unhold
    rm -f "$policy/snap"
  fi
  rmdir "$policy"
  echo 'Removed update overrides. Previously active timers restarted.'
}
case "${1-}" in
  --updates-status) update_status; exit ;;
  --pause-updates) pause_updates; exit ;;
  --restore-updates) restore_updates; exit ;;
esac
ip=${1-}
if (( $# )); then
  [[ $ip =~ ^([0-9]{1,3}[.]){3}[0-9]{1,3}$ ]] || { echo 'Supply a public IPv4 or omit the argument'; exit 1; }
else
  if ! command -v curl >/dev/null || [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get --no-remove install -y curl ca-certificates
  fi
  ip=$(curl -q -4fsS --noproxy '*' --connect-timeout 5 --max-time 12 https://api.ipify.org) || {
    echo 'IPv4 lookup failed. Install curl and CA certificates or run: bash us-proxy.sh PUBLIC_IPV4' >&2
    exit 1
  }
fi
# SagerNet/sing-box v1.14.12, multi-platform index
image=ghcr.io/sagernet/sing-box@sha256:6b1addb0c697cf7b8eb6ae6ff10466bf75744dd09f486ec60eb48a5386ae9bbb
unset DOCKER_CONTEXT DOCKER_HOST
export DOCKER_HOST=unix:///var/run/docker.sock
packages=(util-linux python3 qrencode iproute2 ca-certificates curl)
if ! command -v docker >/dev/null; then
  packages+=(docker.io)
  if [[ $ID:$VERSION_ID == debian:13 ]]; then packages+=(docker-cli); fi
fi
missing=()
for pkg in "${packages[@]}"; do
  if [[ $(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || :) != 'install ok installed' ]]; then missing+=("$pkg"); fi
done
if (( ${#missing[@]} )); then
  apt-get -o DPkg::Lock::Timeout=180 update
DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 --no-remove install -y "${missing[@]}"
fi
python3 - "$ip" <<'IPCHECK'
import ipaddress, sys
try:
    addr = ipaddress.IPv4Address(sys.argv[1])
except ValueError:
    sys.exit("Invalid IPv4. Run: bash us-proxy.sh PUBLIC_IPV4")
if not addr.is_global or addr.is_multicast or addr.is_reserved:
    sys.exit("A public unicast IPv4 is required")
IPCHECK

systemctl enable --now docker
umask 077
name=personal-vless
dir=/etc/personal-vless
install -d -m 700 "$dir"
cd "$dir"
exec 9>.deploy.lock
flock -n 9 || { echo 'Deployment already running'; exit 1; }
docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"
opts=(--user 65532:65532 --cap-drop ALL --security-opt no-new-privileges --read-only)
# Generate credentials once, never pass private keys via command arguments.
if [[ ! -e config.json ]]; then
  [[ ! -e public.key ]] || { echo 'Incomplete key pair. Restore the saved configuration.'; exit 1; }
  trap 'rm -f .keys' EXIT
  if [[ ${VLESS_PORT:-443} == 443 && -n $(ss -H -lnt 'sport = :443') ]]; then
    echo 'TCP 443 busy. Free it or use VLESS_PORT=8389 on first installation.'
    exit 1
  fi
  docker run --rm --network none "${opts[@]}" "$image" generate reality-keypair > .keys
  python3 - <<'CREATE'
import json, secrets, uuid, re, os
from pathlib import Path
keys=dict(line.split(': ',1) for line in Path('.keys').read_text().splitlines() if ': ' in line)
private,public=keys['PrivateKey'],keys['PublicKey']
if not all(re.fullmatch(r'[\w-]{43}',k,re.ASCII) for k in (private,public)):
    raise SystemExit('Unexpected sing-box key format')
host='www.python.org'
port=int(os.environ.get('VLESS_PORT','443'))
if port not in (443,8389):
    raise SystemExit('VLESS_PORT must be 443 or 8389')
client=dict(uuid=str(uuid.uuid4()),flow='xtls-rprx-vision')
reality=dict(enabled=True,handshake=dict(server=host,server_port=443),
             private_key=private,short_id=[secrets.token_hex(8)])
inbound=dict(listen='0.0.0.0',listen_port=port,type='vless',users=[client],
             tls=dict(enabled=True,server_name=host,reality=reality))
config=dict(log=dict(level='warn'),inbounds=[inbound],outbounds=[dict(type='direct')],
    route=dict(rules=[dict(action='resolve'),dict(ip_is_private=True,action='reject')]))
Path('public.key').write_text(public)
Path('config.json').write_text(json.dumps(config,indent=2))
os.chmod('config.json',0o444) # bind-mounted for non-root sing-box, parent directory root-only
CREATE
  rm -f .keys
  trap - EXIT
fi
opts+=(-v "$dir/config.json:/config.json:ro")
docker run --rm --network none "${opts[@]}" "$image" check -c /config.json
python3 - "$ip" <<'EXPORT'
import json, sys, re, socket, ssl
from pathlib import Path
from urllib.parse import urlencode
ip=sys.argv[1]
inbound=json.loads(Path('config.json').read_text())['inbounds'][0]
client=inbound['users'][0]
r=inbound['tls']['reality']
host=inbound['tls']['server_name']
public=Path('public.key').read_text().strip()
if not re.fullmatch(r'[\w-]{43}',public,re.ASCII) or inbound['listen_port'] not in (443,8389) or r['handshake']['server']!=host:
    sys.exit('Unexpected key, port or target')
ctx=ssl.create_default_context()
ctx.minimum_version=ssl.TLSVersion.TLSv1_3
ctx.set_alpn_protocols(['h2'])
with socket.create_connection((host,443),timeout=10) as conn:
    with ctx.wrap_socket(conn,server_hostname=host) as tls:
        if tls.selected_alpn_protocol()!='h2':
            sys.exit('REALITY target missing HTTP/2')
port=inbound['listen_port']
uid,flow,sid=client['uuid'],client['flow'],r['short_id'][0]
query=urlencode(dict(encryption='none',security='reality',type='tcp',flow=flow,
                     sni=host,fp='chrome',pbk=public,sid=sid))
Path('node.txt').write_text(f'vless://{uid}@{ip}:{port}?{query}#US-VPS')
Path('us-unified.yaml').write_text(f"""mixed-port: 7897
allow-lan: false
mode: rule
log-level: warning
proxies:
  - name: US-VPS
    type: vless
    server: "{ip}"
    port: {port}
    uuid: "{uid}"
    network: tcp
    flow: {flow}
    udp: true
    packet-encoding: xudp
    tls: true
    servername: "{host}"
    client-fingerprint: chrome
    reality-opts:
      public-key: "{public}"
      short-id: "{sid}"
""")
EXPORT
# Embedded so a standalone copy can deploy without downloading a template.
cat >> us-unified.yaml <<'CLASH_RULES'
proxy-groups:
  - name: Exit
    type: select
    proxies: [US-VPS, DIRECT]
  - name: AI
    type: select
    proxies: [Exit, DIRECT]
  - name: GitHub
    type: select
    proxies: [Exit, DIRECT]
  - name: Streaming
    type: select
    proxies: [Exit, DIRECT]
  - name: Google
    type: select
    proxies: [Exit, DIRECT]
  - name: Apple
    type: select
    proxies: [DIRECT, Exit]
  - name: Microsoft
    type: select
    proxies: [DIRECT, Exit]
  - name: China
    type: select
    proxies: [DIRECT, Exit]
  - name: Other
    type: select
    proxies: [Exit, DIRECT]
rule-providers:
  community-private:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-private.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/private.list"
  community-private-ip:
    type: http
    behavior: ipcidr
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-private-ip.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/private.list"
  community-ai:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-ai.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/category-ai-!cn.list"
  community-github:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-github.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/github.list"
  community-youtube:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-youtube.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/youtube.list"
  community-netflix:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-netflix.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/netflix.list"
  community-disney:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-disney.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/disney.list"
  community-spotify:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-spotify.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/spotify.list"
  community-google:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-google.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/google.list"
  community-apple:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-apple.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/apple.list"
  community-microsoft:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-microsoft.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/microsoft.list"
  community-cn:
    type: http
    behavior: classical
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-cn.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/classical/cn.list"
  community-cn-ip:
    type: http
    behavior: ipcidr
    format: text
    interval: 86400
    proxy: US-VPS
    path: ./ruleset/community-cn-ip.list
    url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.list"
rules:
  - RULE-SET,community-private,DIRECT
  - RULE-SET,community-private-ip,DIRECT,no-resolve
  - RULE-SET,community-ai,AI
  - RULE-SET,community-github,GitHub
  - RULE-SET,community-youtube,Streaming
  - RULE-SET,community-netflix,Streaming
  - RULE-SET,community-disney,Streaming
  - RULE-SET,community-spotify,Streaming
  - RULE-SET,community-google,Google
  - RULE-SET,community-apple,Apple
  - RULE-SET,community-microsoft,Microsoft
  - RULE-SET,community-cn,China
  - RULE-SET,community-cn-ip,China,no-resolve
  - MATCH,Other
CLASH_RULES
port=$(python3 -c 'import json;print(json.load(open("config.json"))["inbounds"][0]["listen_port"])')
echo "Client endpoint: $ip:$port"
# Only migrate the previous project's recognized containers. Preserve them for rollback.
plan=$(python3 - "$name" "$image" <<'PLAN'
import json,sys,subprocess
from pathlib import Path
def docker(*args):
    return subprocess.check_output(['docker',*args],text=True)
name,image=sys.argv[1:]
names=docker('ps','-a','--format','{{.Names}}').splitlines()
for n in [name,'personal-ss','personal-ss-test','personal-ss-ios','personal-ss-8389']:
    if n not in names:
        continue
    obj=json.loads(docker('inspect',n))[0]
    sources=[m['Source'] for m in obj['Mounts'] if m['Destination']=='/config.json' and not m['RW']]
    if n==name:
        if (sources!=['/etc/personal-vless/config.json'] or obj['Config']['Image']!=image or
            (obj['Config'].get('Labels') or {}).get('us-proxy')!='reality'):
            sys.exit('Unexpected sing-box container or version. Review before replacing.')
        continue
    if not obj['State']['Running']:
        continue
    if (len(sources)!=1 or sources[0] not in ['/etc/'+d+'/config.json' for d in
        ('personal-ss','personal-ss-test','personal-ss-8389')] or
        obj['Path']!='/usr/bin/ssserver' or obj['Args']!=['-c','/config.json'] or
        obj['HostConfig']['NetworkMode']!='host'):
        sys.exit('Unrecognized container: '+n)
    c=json.loads(Path(sources[0]).read_text())
    if (c.get('server_port'),c.get('method')) not in [(8389,'chacha20-ietf-poly1305'),(8388,'aes-256-gcm')]:
        sys.exit('Unexpected old config: '+n)
    print(n)
PLAN
)
stopped=()
started=false
rollback() {
  local status=$?
  trap - EXIT
  if (( status != 0 )); then
    if [[ $started == true ]]; then docker stop "$name" || :; fi
    for old in "${stopped[@]}"; do docker start "$old" || echo "Check $old manually"; done
  fi
  exit "$status"
}
trap rollback EXIT
trap 'exit 1' INT TERM
stop_legacy() {
  local old
  for old in $plan; do
    stopped+=("$old")
    docker stop "$old"
    echo "Rollback after stopping $name: docker start $old"
  done
}
if [[ $port == 8389 ]]; then stop_legacy; fi
if [[ $(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null || :) != true ]]; then
  [[ -z $(ss -H -lnt "sport = :$port") ]] || { echo "TCP $port busy"; exit 1; }
  if docker container inspect "$name" >/dev/null 2>&1; then
    started=true
    docker start "$name"
  else
    started=true
    docker run -d --name "$name" --label us-proxy=reality --restart unless-stopped \
      --network bridge --sysctl net.ipv4.ip_unprivileged_port_start=443 -p "0.0.0.0:$port:$port/tcp" "${opts[@]}" --log-opt max-size=5m --log-opt max-file=2 \
      "$image" run -c /config.json
  fi
fi
check_node() {
  local pid
  pid=$(docker inspect -f '{{.State.Pid}}' "$name") || return 1
  [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
  cmp -s config.json "/proc/$pid/root/config.json" || return 1
  [[ $(docker port "$name" "$port/tcp") == "0.0.0.0:$port" ]] || return 1
  [[ -n $(nsenter -t "$pid" -n ss -H -lnt "sport = :$port") ]]
}
for attempt in {1..10}; do
  if check_node; then break; fi
  sleep 1
done
check_node || { echo 'sing-box failed to listen. Check docker logs personal-vless'; exit 1; }
if [[ $port == 443 ]]; then stop_legacy; fi
trap - EXIT INT TERM
echo "Shadowrocket rules: https://raw.githubusercontent.com/iumlomki/us-proxy/main/shadowrocket/rules.conf"
chmod 600 node.txt us-unified.yaml
owner=${SUDO_USER:-root}
home=$(getent passwd "$owner" | cut -d: -f6)

# Write as the login user when exporting outside /root.
if [[ $owner == root ]]; then
  dest=$(mktemp "$home/us-XXXXXXXX.yaml")
  cat us-unified.yaml > "$dest"
else
  dest=$(runuser -u "$owner" -- mktemp "$home/us-XXXXXXXX.yaml")
  runuser -u "$owner" -- tee "$dest" < us-unified.yaml >/dev/null
fi
echo "Download via SCP: $dest"
echo "VLESS + REALITY TCP $port listening. Keep this QR code private."
qrencode -8 -t ANSIUTF8 < node.txt
echo "Container: $name    Clash: $dir/us-unified.yaml    Shadowrocket: $dir/node.txt"
if command -v ufw >/dev/null; then ufw status; fi

# Apply after successful setup. No interruption of active package transactions.
pause_updates
