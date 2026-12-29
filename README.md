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
