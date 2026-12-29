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
# Official v1.25.0 multi-platform index. Review upstream before upgrading.
image=ghcr.io/shadowsocks/ssserver-rust@sha256:22240c07d8ce3a36421ede770bd775dcc5fc56d5d829943196957b05452dc36f
unset DOCKER_CONTEXT DOCKER_HOST
export DOCKER_HOST=unix:///var/run/docker.sock
packages=(python3 qrencode iproute2 ca-certificates curl)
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
echo "Client endpoint: $ip:8389"
systemctl enable --now docker
umask 077
# Reuse the known 8389 node, including the original test container after rename.
# Do not overwrite an old configuration or adopt an unrelated container.
selection=$(python3 - <<'PY'
import json, subprocess, sys
from pathlib import Path
def docker(*args):
    return subprocess.check_output(['docker', *args], text=True)
def check(condition, message):
    if not condition:
        sys.exit(message)
base=Path('/etc/personal-ss')
dirs=[base,Path('/etc/personal-ss-test'),Path('/etc/personal-ss-8389')]
configs={}
for d in dirs:
    p=d/'config.json'
    check(not d.is_symlink() and not p.is_symlink(), f'Unexpected symlink: {p}')
    if p.exists():
        configs[d]=json.loads(p.read_text())
def matches(c):
    return (c.get('server_port')==8389 and c.get('method')=='chacha20-ietf-poly1305'
            and c.get('mode')=='tcp_and_udp' and isinstance(c.get('password'),str)
            and bool(c['password']))
names=set(docker('ps','-a','--format','{{.Names}}').splitlines())
active=[]
old='none'
for name in ['personal-ss','personal-ss-test','personal-ss-ios','personal-ss-8389']:
    if name not in names:
        continue
    obj=json.loads(docker('inspect',name))[0]
    sources=[Path(m['Source']) for m in obj['Mounts'] if m['Destination']=='/config.json' and not m['RW']]
    check(len(sources)==1 and sources[0].name=='config.json' and
          sources[0].parent in configs and obj['Path']=='/usr/bin/ssserver' and
          obj['Args']==['-c','/config.json'] and obj['HostConfig']['NetworkMode']=='host',
          'Unexpected container: '+name)
    d=sources[0].parent
    c=configs[d]
    if matches(c):
        active.append((name,d))
    else:
        check(name=='personal-ss' and d==base and c.get('server_port')==8388
              and c.get('method')=='aes-256-gcm' and
              (obj['Config'].get('Labels') or {}).get('personal-ss')=='managed',
              'Unrecognized existing configuration: '+name)
        old=name
check(len(active)<=1,'Multiple 8389 containers found. No changes made.')
if active:
    name,d=active[0]
    action='reuse'
else:
    candidates=[d for d,c in configs.items() if matches(c)]
    check(len(candidates)<=1,'Multiple saved 8389 configurations. Review before proceeding.')
    name='personal-ss' if 'personal-ss' not in names else 'personal-ss-8389'
    d=candidates[0] if candidates else (base if base not in configs else dirs[2])
    check(d not in configs or matches(configs[d]),'Refusing to overwrite '+str(d))
    action='create'
print(name,d,action,old)
PY
)
read -r name dir action old <<<"$selection"
install -d -m 700 "$dir"
cd "$dir"
if [[ $action == reuse ]]; then
  docker update --restart unless-stopped "$name" >/dev/null
  if [[ $(docker inspect -f '{{.State.Running}}' "$name") != true ]]; then docker start "$name"; fi
else
  [[ -z $(ss -H -lntu 'sport = :8389') ]] || { echo 'Port 8389 is busy'; exit 1; }
  docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"
  if [[ ! -e config.json ]]; then
    python3 - <<'PY'
import json,secrets,string,os
password=''.join(secrets.choice(string.ascii_letters+string.digits) for _ in range(32))
with open('config.json','x') as f:
    json.dump(dict(server='0.0.0.0',server_port=8389,method='chacha20-ietf-poly1305',
                   password=password,mode='tcp_and_udp'),f)
    os.fchmod(f.fileno(),0o444) # restricted parent, read-only bind
PY
  fi
  docker run -d --name "$name" --label personal-ss=managed --restart unless-stopped \
    --network host --user 65534:65534 --cap-drop ALL --security-opt no-new-privileges \
    --read-only -v "$dir/config.json:/config.json:ro" --log-opt max-size=5m --log-opt max-file=2 \
    --entrypoint /usr/bin/ssserver "$image" -c /config.json
fi
check_node() {
  local pid
  pid=$(docker inspect -f '{{.State.Pid}}' "$name") || return 1
  [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
  cmp -s config.json "/proc/$pid/root/config.json" || return 1
  [[ $(ss -H -lntp 'sport = :8389') == *"pid=$pid,"* &&
     $(ss -H -lnup 'sport = :8389') == *"pid=$pid,"* ]]
}
for attempt in {1..10}; do
  if check_node; then break; fi
  sleep 1
done
if ! check_node; then
  echo "Could not verify TCP/UDP 8389 for $name. Old container left intact."
  docker logs --tail 15 "$name"
  exit 1
fi
python3 - "$ip" <<'PY'
import base64,json,sys
ip=sys.argv[1]
cfg=json.load(open('config.json'))
pwd=cfg['password']
method=cfg['method']
token=base64.urlsafe_b64encode(f'{method}:{pwd}'.encode()).decode().rstrip('=')
with open('node.txt','w') as f:
    print(f'ss://{token}@{ip}:8389#US-VPS',file=f,end='')
with open('us-unified.yaml','w') as f:
    print(f"""mixed-port: 7897
allow-lan: false
mode: rule
log-level: warning
proxies:
  - name: US-VPS
    type: ss
    server: "{ip}"
    port: 8389
    cipher: {method}
    password: {json.dumps(pwd)}
    udp: true
""",file=f,end='')
PY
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
  cn-direct:
    type: http
    behavior: domain
    format: yaml
    interval: 86400
    path: ./ruleset/us-cn-direct.yaml
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/direct.txt
  cn-cncidr:
    type: http
    behavior: ipcidr
    format: yaml
    interval: 86400
    path: ./ruleset/us-cn-cncidr.yaml
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/cncidr.txt
rules:
  - DOMAIN-SUFFIX,localhost,DIRECT
  - DOMAIN-SUFFIX,local,DIRECT
  - DOMAIN-SUFFIX,lan,DIRECT
  - DOMAIN-SUFFIX,home.arpa,DIRECT
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve
  - IP-CIDR6,::1/128,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - IP-CIDR6,fe80::/10,DIRECT,no-resolve
  - DOMAIN-SUFFIX,openai.com,AI
  - DOMAIN-SUFFIX,chatgpt.com,AI
  - DOMAIN-SUFFIX,oaistatic.com,AI
  - DOMAIN-SUFFIX,oaiusercontent.com,AI
  - DOMAIN-SUFFIX,openaiassets.com,AI
  - DOMAIN-SUFFIX,codex.com,AI
  - DOMAIN-SUFFIX,anthropic.com,AI
  - DOMAIN-SUFFIX,claude.ai,AI
  - DOMAIN-SUFFIX,claude.com,AI
  - DOMAIN-SUFFIX,claudeusercontent.com,AI
  - DOMAIN-SUFFIX,gemini.google.com,AI
  - DOMAIN-SUFFIX,aistudio.google.com,AI
  - DOMAIN-SUFFIX,generativelanguage.googleapis.com,AI
  - DOMAIN-SUFFIX,copilot.microsoft.com,AI
  - DOMAIN-SUFFIX,githubcopilot.com,AI
  - DOMAIN-SUFFIX,copilot.github.com,AI
  - DOMAIN-SUFFIX,github.com,GitHub
  - DOMAIN-SUFFIX,github.io,GitHub
  - DOMAIN-SUFFIX,githubassets.com,GitHub
  - DOMAIN-SUFFIX,githubusercontent.com,GitHub
  - DOMAIN-SUFFIX,github.dev,GitHub
  - DOMAIN-SUFFIX,githubapp.com,GitHub
  - DOMAIN-SUFFIX,ghcr.io,GitHub
  - DOMAIN-SUFFIX,githubstatus.com,GitHub
  - DOMAIN-SUFFIX,youtube.com,Streaming
  - DOMAIN-SUFFIX,youtube-nocookie.com,Streaming
  - DOMAIN-SUFFIX,youtu.be,Streaming
  - DOMAIN-SUFFIX,ytimg.com,Streaming
  - DOMAIN-SUFFIX,googlevideo.com,Streaming
  - DOMAIN-SUFFIX,ggpht.com,Streaming
  - DOMAIN-SUFFIX,netflix.com,Streaming
  - DOMAIN-SUFFIX,netflix.net,Streaming
  - DOMAIN-SUFFIX,nflxvideo.net,Streaming
  - DOMAIN-SUFFIX,nflximg.net,Streaming
  - DOMAIN-SUFFIX,nflxext.com,Streaming
  - DOMAIN-SUFFIX,nflxso.net,Streaming
  - DOMAIN-SUFFIX,disneyplus.com,Streaming
  - DOMAIN-SUFFIX,disney-plus.net,Streaming
  - DOMAIN-SUFFIX,dssott.com,Streaming
  - DOMAIN-SUFFIX,bamgrid.com,Streaming
  - DOMAIN-SUFFIX,spotify.com,Streaming
  - DOMAIN-SUFFIX,scdn.co,Streaming
  - DOMAIN-SUFFIX,google.com,Google
  - DOMAIN-SUFFIX,google.com.hk,Google
  - DOMAIN-SUFFIX,googleapis.com,Google
  - DOMAIN-SUFFIX,googleusercontent.com,Google
  - DOMAIN-SUFFIX,gstatic.com,Google
  - DOMAIN-SUFFIX,google.co.jp,Google
  - DOMAIN-SUFFIX,google.dev,Google
  - DOMAIN-SUFFIX,googlesource.com,Google
  - DOMAIN-SUFFIX,googlemail.com,Google
  - DOMAIN-SUFFIX,gmail.com,Google
  - DOMAIN-SUFFIX,gvt1.com,Google
  - DOMAIN-SUFFIX,gvt2.com,Google
  - DOMAIN-SUFFIX,google.cn,Google
  - DOMAIN-SUFFIX,recaptcha.net,Google
  - DOMAIN-SUFFIX,apple.com,Apple
  - DOMAIN-SUFFIX,apple.com.cn,Apple
  - DOMAIN-SUFFIX,icloud.com,Apple
  - DOMAIN-SUFFIX,icloud.com.cn,Apple
  - DOMAIN-SUFFIX,icloud-content.com,Apple
  - DOMAIN-SUFFIX,mzstatic.com,Apple
  - DOMAIN-SUFFIX,apple-cloudkit.com,Apple
  - DOMAIN-SUFFIX,apple-dns.net,Apple
  - DOMAIN-SUFFIX,cdn-apple.com,Apple
  - DOMAIN-SUFFIX,aaplimg.com,Apple
  - DOMAIN-SUFFIX,microsoft.com,Microsoft
  - DOMAIN-SUFFIX,microsoftonline.com,Microsoft
  - DOMAIN-SUFFIX,microsoft.net,Microsoft
  - DOMAIN-SUFFIX,office.com,Microsoft
  - DOMAIN-SUFFIX,office365.com,Microsoft
  - DOMAIN-SUFFIX,live.com,Microsoft
  - DOMAIN-SUFFIX,outlook.com,Microsoft
  - DOMAIN-SUFFIX,bing.com,Microsoft
  - DOMAIN-SUFFIX,windows.com,Microsoft
  - DOMAIN-SUFFIX,windowsupdate.com,Microsoft
  - DOMAIN-SUFFIX,windows.net,Microsoft
  - DOMAIN-SUFFIX,msn.com,Microsoft
  - DOMAIN-SUFFIX,microsoftedge.net,Microsoft
  - DOMAIN-SUFFIX,cn,China
  - DOMAIN-SUFFIX,中国,China
  - DOMAIN-SUFFIX,baidu.com,China
  - DOMAIN-SUFFIX,bdstatic.com,China
  - DOMAIN-SUFFIX,qq.com,China
  - DOMAIN-SUFFIX,gtimg.com,China
  - DOMAIN-SUFFIX,weixin.com,China
  - DOMAIN-SUFFIX,wechat.com,China
  - DOMAIN-SUFFIX,alipay.com,China
  - DOMAIN-SUFFIX,taobao.com,China
  - DOMAIN-SUFFIX,tmall.com,China
  - DOMAIN-SUFFIX,alicdn.com,China
  - DOMAIN-SUFFIX,jd.com,China
  - DOMAIN-SUFFIX,360buyimg.com,China
  - DOMAIN-SUFFIX,bilibili.com,China
  - DOMAIN-SUFFIX,bilivideo.com,China
  - DOMAIN-SUFFIX,hdslb.com,China
  - DOMAIN-SUFFIX,douyin.com,China
  - DOMAIN-SUFFIX,zhihu.com,China
  - DOMAIN-SUFFIX,weibo.com,China
  - DOMAIN-SUFFIX,sina.com.cn,China
  - DOMAIN-SUFFIX,163.com,China
  - DOMAIN-SUFFIX,cmbchina.com,China
  - DOMAIN-SUFFIX,icbc.com.cn,China
  - RULE-SET,cn-direct,China
  - RULE-SET,cn-cncidr,China,no-resolve
  - MATCH,Other
CLASH_RULES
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
echo "TCP/UDP 8389 listening. Keep this QR code private."
qrencode -8 -t ANSIUTF8 < node.txt
echo "Container: $name    Clash: $dir/us-unified.yaml    Shadowrocket: $dir/node.txt"
if command -v ufw >/dev/null; then ufw status; fi

# Apply after successful setup. No interruption of active package transactions.
pause_updates


# Stop only the original managed 8388 node. Keep it for rollback.
if [[ $old != none ]] && [[ $(docker inspect -f '{{.State.Running}}' "$old") == true ]]; then
  check_node || { echo '8389 check failed. Leaving old node running.'; exit 1; }
  docker stop "$old"
  echo "Stopped legacy 8388. Rollback: docker start $old"
fi
