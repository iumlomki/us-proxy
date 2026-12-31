# us-proxy

## 一键部署（已安装 curl）

以 root 登录 VPS 后复制执行。**部署会暂停 APT 自动安全更新。**

```bash
curl -q -fsS https://raw.githubusercontent.com/iumlomki/us-proxy/main/us-proxy.sh -o /root/us-proxy.sh && bash /root/us-proxy.sh
```

使用 [sing-box v1.14.12](https://github.com/SagerNet/sing-box/releases/tag/v1.14.12) 官方 Docker 镜像，按多架构 SHA-256 摘要锁定版本。Mac、Windows 和 iPhone 共享一个 **VLESS + REALITY + Vision** 节点。默认使用 TCP 443，无需注册域名或申请证书。安装会停止已识别的旧 Shadowsocks 容器，保留旧配置供回滚。

脚本会尝试暂停 Snap 自动刷新。请安排手动维护，或在部署后恢复原有更新策略。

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

## 部署前检查

- 确认公网 TCP 443 空闲且可达，并保留面板显示的 SSH 端口。脚本使用 Docker bridge 发布到全部 IPv4 接口。Docker 端口映射可能绕过 UFW，请核对云安全组。脚本不改 SSH 或云安全组。UDP 通过代理连接传输，无需开放 UDP 443。
- 初装需要保留原端口时，将最后的部署命令改为 `VLESS_PORT=8389 bash /root/us-proxy.sh`。重跑复用已保存的端口。已有网站占用 443 时，脚本不会停止该网站。
- 默认通过 ipify 获取出口 IPv4。NAT、多 IP 或查询失败时可用 `bash /root/us-proxy.sh YOUR_PUBLIC_IPV4` 指定入站地址。入站地址不可达时，协议迁移无法保证恢复连接。
- 默认使用 www.python.org 作为 REALITY 握手目标。VPS 必须能访问它。部署会检查证书、TLS 1.3 和 HTTP/2。目标站策略或可达性发生变化可能影响连接。
- 首次运行在 VPS 本地生成 UUID、REALITY 密钥对和 short ID。重跑复用凭据并重新导出客户端文件，同时再次应用暂停自动更新的策略。配置在 `/etc/personal-vless/`。客户端只用公钥，UUID 和节点链接也属于敏感信息。不要分享二维码、JSON、YAML、终端截图或密钥。

## 连接客户端

**Mac / Windows** 通过 SCP 下载脚本打印的 YAML，导入 Clash Verge Rev 的本地订阅并启用。选择规则模式、系统代理和 Exit → US-VPS。本地混合端口为 7897。下例在本机执行，替换 SSH 端口和 VPS 地址。

```bash
scp -P SSH_PORT root@VPS_IP:/etc/personal-vless/us-unified.yaml ./us-vless.yaml
curl -q -fsS --max-time 20 --proxy socks5h://127.0.0.1:7897 https://api.ipify.org
```

**iPhone** 在 Shadowrocket 首页扫描新二维码并选中新节点。旧 SS 节点无法沿用。已配置下文社区规则的用户可继续使用原规则。只需重新显示二维码时，在 VPS 上执行以下命令。

```bash
qrencode -8 -t ANSIUTF8 < /etc/personal-vless/node.txt
```

## 智能分流

分流在客户端生效。Clash Verge Rev 选择**规则模式**，Shadowrocket 的**全局路由选择「配置」**。全局代理模式会绕过这些规则。

| 匹配范围 | 默认策略 | 示例 |
| --- | --- | --- |
| 本机、常见局域网地址 | 直连 | localhost、192.168.x.x、局域网 IPv6 |
| AI | 代理 | ChatGPT、Claude、Gemini |
| GitHub | 代理 | GitHub、Raw、GHCR |
| Streaming | 代理 | YouTube、Netflix、Spotify |
| Google | 代理 | 搜索、Gmail、Google APIs |
| Apple、Microsoft | 直连 | iCloud、App Store、Office、Windows Update |
| China | 直连 | 常用大陆域名、.cn、国内域名集、已知大陆 IP |
| Other | 代理 | 其余流量 |

### 两端均使用社区规则

本仓库只配置规则来源、优先级和策略组。新版客户端直接从社区下载域名与 IP 数据，无需在本仓库增删域名。旧版使用的 `clash/rules/*.list` 仅保留兼容，已停止维护。切换一次到新版后即可跟随上游更新。

| 客户端 | 社区来源 | 更新方式 |
| --- | --- | --- |
| Clash Verge Rev | [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) 的 GeoSite、GeoIP | Mihomo 运行时每 24 小时检查 13 个规则集 |
| Shadowrocket | [Sukka](https://github.com/SukkaW/Surge) 的 AI 规则和 [blackmatrix7](https://github.com/blackmatrix7/ios_rule_script/tree/master/rule/Surge) 的局域网、服务分类及大陆域名和 IP 库 | 开启配置后台更新，建议间隔 1 天，实际运行时间取决于 iOS |

两端都优先匹配局域网和 AI，再匹配其他服务与中国大陆规则。未命中时默认走代理。分类由上游决定，同一服务可能跨多个类别，两端命中结果也可能不同。IP 规则使用 `no-resolve` 时不会为匹配 IP 额外解析域名。

Clash 的 Exit 默认选择 US-VPS，其他分组可切换 Exit 或 DIRECT。Shadowrocket 的 PROXY 使用首页选中的节点。首次加载时保持节点可用。上游变更域名和 IP 不用重新导入。若上游迁移地址、停止维护或客户端规则格式变更，可能需要更新配置。

### iPhone 导入 Shadowrocket 规则

请先添加上面的 VLESS 节点。已导入以下链接的用户，在配置页对 rules.conf 执行「更新配置」并重新「使用配置」，无需为规则再次扫码。首次下载 GitHub 文件时，可先通过该节点全局代理。复制以下原始文件链接：

```text
https://raw.githubusercontent.com/iumlomki/us-proxy/main/shadowrocket/rules.conf
```

1. 在「配置」页面点右上角「+」，选择从 URL 下载配置，粘贴链接。请勿在首页作为节点订阅添加。
2. 点下载的 `rules.conf`，选择「使用配置」，等待远程域名集加载完成。
3. 首页选择新 VLESS 节点，将「全局路由」切换为「配置」，重新连接。若启用了自定义模块，模块可能优先于文件规则。
4. 在「设置 → 自动更新 → 配置」中可按天更新，需允许 iOS 后台 App 刷新。也可以在配置页手动更新。远程更新会覆盖此文件的本地修改，原配置可保留用于回滚。

### 验证与维护

- 通过浏览器打开 https://api.ipify.org ，默认应显示 VPS 出口地址。再访问百度和 GitHub，在 Clash 连接详情或 Shadowrocket 代理日志中分别检查 DIRECT 与代理路径。只看出口 IP 不能验证全部分流规则。
- 在 Clash 的规则集页面确认 `community-ai`、`community-cn` 等已加载。在 Shadowrocket 中使用或编译配置可刷新外部规则。下载失败时检查 GitHub Raw 和 ruleset.skk.moe 能否访问。
- 客户端规则更新独立于 VPS 系统更新。已导入旧版静态规则的用户需要切换一次。不要公开含凭据的 YAML、二维码或节点链接。

## 迁移与回滚

在原服务器执行最前面的一键命令即可迁移。脚本核对容器名、挂载、启动参数和旧配置。默认先检查新容器端口映射和监听，再停止识别到的旧服务。选用 8389 时需要先释放旧端口，切换失败会尝试重启旧容器。监听检查不代表公网连通。旧容器和文件留作回滚，新安装只创建 sing-box。

```bash
docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
docker logs --tail 30 personal-vless
```

需要回滚时先执行 `docker stop personal-vless`，再执行脚本打印的 `docker start 旧容器名`，客户端切回旧配置。新装没有旧容器可恢复。

## 实现与测试

比较了 [Xray-core](https://github.com/XTLS/Xray-core) 和 [sing-box](https://github.com/SagerNet/sing-box)。选择依据是与现有 Mihomo 客户端的实际互通。脚本直接使用官方核心，无管理面板。客户端字段参考 [Mihomo VLESS 文档](https://wiki.metacubex.one/config/proxies/vless/)。

在仓库根目录执行以下可选测试。需要 Python 3、curl、可用的本地端口 28489 和 28797，以及能访问 Python 官网的网络。测试生成临时凭据，检查完整 YAML，再用单条代理规则验证 HTTPS 互通。测试不覆盖 Linux Docker、iOS 或公网入站。

```bash
SING_BOX=/absolute/path/to/sing-box MIHOMO=/absolute/path/to/mihomo python3 test-interop.py
```

## 管理自动更新

```bash
sudo bash /root/us-proxy.sh --updates-status
sudo bash /root/us-proxy.sh --pause-updates
sudo bash /root/us-proxy.sh --restore-updates
```

保留服务器上的 `/var/lib/personal-ss-updates/`，恢复时需要其中的记录。新部署使用固定摘要的容器镜像，更新镜像需单独维护。
