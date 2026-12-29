# us-proxy

在独立 VPS 上用 Docker 部署 Shadowsocks Rust。Mac、Windows 和 iPhone 共用一个节点，使用 TCP/UDP 8389 和 `chacha20-ietf-poly1305`。

**部署会暂停全机的 APT 自动更新，包括安全补丁，并尝试暂停 Snap 自动刷新。** 请安排手动维护，或在部署后恢复原有更新策略。

## 部署

支持使用 systemd 的 Debian 12、13 及 Ubuntu 22.04、24.04，架构为 amd64 或 arm64。将脚本上传到 VPS，在服务器上执行以下命令，把占位符换成公网 IPv4。

```bash
sudo bash us-proxy.sh YOUR_PUBLIC_IPV4
```

脚本按需安装系统依赖并启动 Docker。它不修改 SSH 端口或云安全组。请检查 TCP 和 UDP 8389 的入站规则，保留原有 SSH 管理入口。

- Shadowrocket 扫描终端二维码。
- Clash Verge Rev 导入脚本输出路径中的 YAML 文件，启用系统代理。本地混合端口为 7897。
- 二维码、节点链接、JSON 和 YAML 都包含密码。请勿提交到仓库或分享终端截图。

## 迁移与回滚

脚本优先复用已有的兼容 8389 节点和密码。确认目标容器监听 TCP 和 UDP 后，脚本会停止旧脚本管理的 8388 容器。监听检查无法验证公网连接，请在各设备重新测试。

如需回滚，使用脚本最后打印的 `docker start` 命令启动旧容器，并在客户端切回旧配置。

## 管理自动更新

```bash
sudo bash us-proxy.sh --updates-status
sudo bash us-proxy.sh --pause-updates
sudo bash us-proxy.sh --restore-updates
```

保留服务器上的 `/var/lib/personal-ss-updates/`，恢复时需要其中的记录。新部署使用固定摘要的容器镜像，更新镜像需单独维护。
