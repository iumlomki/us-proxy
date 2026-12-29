# us-proxy

## 一键部署（已安装 curl）

以 root 登录 VPS 后复制执行。**部署会暂停 APT 自动安全更新。**

```bash
curl -q -fsS https://raw.githubusercontent.com/iumlomki/us-proxy/main/us-proxy.sh -o /root/us-proxy.sh && bash /root/us-proxy.sh
```

在独立 VPS 上用 Docker 部署 Shadowsocks Rust。Mac、Windows 和 iPhone 共用一个节点，使用 TCP/UDP 8389 和 `chacha20-ietf-poly1305`。

脚本还会尝试暂停 Snap 自动刷新。 请安排手动维护，或在部署后恢复原有更新策略。

## 完整部署（未安装 curl 或缺少 CA 证书）

适用于运行 systemd 的 Debian 12、13 和 Ubuntu 22.04、24.04，支持 amd64 和 arm64。以 root 登录 VPS，复制下方整段命令。公开下载无需 GitHub 账号或 Token。

```bash
(
  set -eu
  if ! command -v curl >/dev/null || [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get --no-remove install -y curl ca-certificates
  fi
  tmp=$(mktemp)
  trap 'rm -f "$tmp"' EXIT
  curl -q -fsS --max-time 60 https://raw.githubusercontent.com/iumlomki/us-proxy/main/us-proxy.sh -o "$tmp"
  test -s "$tmp"
  bash -n "$tmp"
  install -m 700 "$tmp" /root/us-proxy.sh
  bash /root/us-proxy.sh
)
```

命令下载并以 root 权限执行 main 分支的最新脚本。语法检查无法验证脚本来源或行为。需要先审阅时，去掉最后一行 `bash /root/us-proxy.sh` 再下载。

### 需要输入什么？

- 独立公网 IPv4 服务器默认无需输入。脚本通过 HTTPS 请求 ipify 获取出口 IPv4，新装自动生成随机密码，重跑会复用已有兼容配置。
- 使用 NAT、多公网 IP 或无法访问 ipify 时，把上面最后一行部署命令改成 `bash /root/us-proxy.sh YOUR_PUBLIC_IPV4`，用真实入站 IPv4 替换占位符。手动指定会跳过 ipify。请确保公网 TCP 和 UDP 8389 映射到这台 VPS 的相同端口。
- 部署完成后无需再下载，直接运行 `bash /root/us-proxy.sh` 可以重新导出配置，也会重新应用暂停自动更新的设置。

## 连接客户端

脚本按需安装系统依赖并启动 Docker。它不修改 SSH 端口或云安全组。请检查 TCP 和 UDP 8389 的入站规则，保留原有 SSH 管理入口。

- Shadowrocket 扫描终端二维码。
- Clash Verge Rev 导入脚本输出路径中的 YAML 文件，启用系统代理。本地混合端口为 7897。
- 二维码、节点链接、JSON 和 YAML 都包含密码。请勿提交到仓库或分享终端截图。

## 智能分流

分流在客户端生效。Clash Verge Rev 选择**规则模式**，Shadowrocket 的**全局路由选择「配置」**。全局代理模式会绕过这些规则。

| 匹配范围 | 默认策略 | 示例 |
| --- | --- | --- |
| 本机、常见局域网地址 | 直连 | localhost、192.168.x.x、局域网 IPv6 |
| AI | 代理 | ChatGPT、Codex、Claude、Gemini、Copilot |
| GitHub | 代理 | GitHub、Raw、GHCR |
| Streaming | 代理 | YouTube、Netflix、Spotify |
| Google | 代理 | 搜索、Gmail、Google APIs |
| Apple、Microsoft | 直连 | iCloud、App Store、Office、Windows Update |
| China | 直连 | 常用大陆域名、.cn、国内域名集、已知大陆 IP |
| Other | 代理 | 其余流量 |

分类基于域名和 IP，同一应用可能连接多类服务。AI 规则优先于厂商通用域名。大陆 IP 规则使用 `no-resolve`，不会为识别地区额外解析未知域名。未被域名库覆盖且没有可用 IP 的请求走 Other。局域网 IP 规则同样只匹配已知地址。

Clash 的 Exit 默认选择 US-VPS，其他分组可独立选择 Exit 或 DIRECT。Shadowrocket 的 PROXY 使用首页选中的节点，在代理分组中可切换 DIRECT 或 PROXY。广告拦截默认不启用。

### 已有 Mac 或 Windows 节点

新部署直接导入脚本生成的 `us-unified.yaml`。旧版脚本导出的文件可在本机更新，无需重新部署或上传密码。以下命令适用于 Mac 下载目录中的原版 `us-unified.yaml`（单节点 US-VPS）。保留原文件，新文件保存为 `us-smart.yaml`。

```bash
(
  set -eu
  umask 077
  cd "$HOME/Downloads"
  grep -q '^proxy-groups:' us-unified.yaml
  grep -q '^  - name: US-VPS$' us-unified.yaml
  tmp=$(mktemp ./us-smart.XXXXXXXX)
  trap 'rm -f "$tmp"' EXIT
  sed '/^proxy-groups:/,$d' us-unified.yaml > "$tmp"
  curl -q -fsS --max-time 60 https://raw.githubusercontent.com/iumlomki/us-proxy/main/clash/config-template.yaml >> "$tmp"
  grep -q '^  - MATCH,Other$' "$tmp"
  mv "$tmp" us-smart.yaml
)
```

1. 打开 Clash Verge Rev 的「订阅」，从本地文件导入并启用新 YAML。Windows 可直接使用同一份文件，请通过可信方式传输。
2. 打开系统代理，选择「规则」，确认 Exit 选中 US-VPS。首次加载需要联网下载规则集。
3. 如需回滚，切回原订阅。仓库中的 [Clash 规则模板](clash/config-template.yaml) 不含节点，不能单独作为订阅使用。

### iPhone 导入 Shadowrocket 规则

保留首页已有可用节点。首次下载 GitHub 文件时，可先通过该节点全局代理。复制以下原始文件链接：

```text
https://raw.githubusercontent.com/iumlomki/us-proxy/main/shadowrocket/rules.conf
```

1. 在「配置」页面点右上角「+」，选择从 URL 下载配置，粘贴链接。请勿在首页作为节点订阅添加。
2. 点下载的 `rules.conf`，选择「使用配置」，等待远程域名集加载完成。
3. 首页选择原节点，将「全局路由」切换为「配置」，重新连接。若启用了自定义模块，模块可能优先于文件规则。
4. 在「设置 → 自动更新 → 配置」中可按天更新，需允许 iOS 后台 App 刷新。也可以在配置页手动更新。远程更新会覆盖此文件的本地修改，原配置可保留用于回滚。

### 验证与维护

- 通过浏览器打开 https://api.ipify.org ，默认应显示 VPS 出口地址。再访问百度和 GitHub，在 Clash 连接详情或 Shadowrocket 代理日志中分别检查 DIRECT 与代理路径。只看出口 IP 不能验证全部分流规则。
- Clash 每 24 小时检查 [Loyalsoldier](https://github.com/Loyalsoldier/clash-rules) 的 direct 和 cncidr 集合。Shadowrocket 使用 [ChinaMax 域名集](https://github.com/blackmatrix7/ios_rule_script/tree/master/rule/Surge/ChinaMax) 和本地 GeoIP 库。两端的第三方数据覆盖范围可能不同。规则下载失败时，检查客户端日志与 GitHub Raw 可达性。
- 客户端规则更新独立于 VPS 系统更新。Clash 本地 YAML 的内置分类和分组变更需要重新导入。不要公开含密码的 YAML、二维码或节点链接。

## 迁移与回滚

脚本优先复用已有的兼容 8389 节点和密码。确认目标容器监听 TCP 和 UDP 后，脚本会停止旧脚本管理的 8388 容器。监听检查无法验证公网连接，请在各设备重新测试。

如需回滚，使用脚本最后打印的 `docker start` 命令启动旧容器，并在客户端切回旧配置。

## 管理自动更新

```bash
sudo bash /root/us-proxy.sh --updates-status
sudo bash /root/us-proxy.sh --pause-updates
sudo bash /root/us-proxy.sh --restore-updates
```

保留服务器上的 `/var/lib/personal-ss-updates/`，恢复时需要其中的记录。新部署使用固定摘要的容器镜像，更新镜像需单独维护。
