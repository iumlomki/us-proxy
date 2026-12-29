# us-proxy

在独立 VPS 上用 Docker 部署 Shadowsocks Rust。Mac、Windows 和 iPhone 共用一个节点，使用 TCP/UDP 8389 和 `chacha20-ietf-poly1305`。

**部署会暂停全机的 APT 自动更新，包括安全补丁，并尝试暂停 Snap 自动刷新。** 请安排手动维护，或在部署后恢复原有更新策略。

## 首次使用：创建 GitHub 只读令牌

打开 [GitHub Fine-grained Token 创建页](https://github.com/settings/personal-access-tokens/new)，使用仓库所有者账号填写以下选项。

| 选项 | 设置 |
| --- | --- |
| Token name | `vps-deploy` |
| Expiration | 按需设置，建议不超过 90 天 |
| Resource owner | `iumlomki` |
| Repository access | 选择 **Only select repositories**，仅勾选 `iumlomki/us-proxy` |
| Permissions → Repository permissions → Contents | **Read-only**，其余保持默认 |

点击 **Generate token**，将令牌保存在密码管理器中。只在可信 VPS 的隐藏输入提示中粘贴令牌。不要将它写入脚本、命令行或仓库。令牌过期后重新生成即可，已部署的节点不依赖令牌运行。

## 新 VPS 一键部署

支持使用 systemd 的 Debian 12、13 和 Ubuntu 22.04、24.04，架构为 amd64 或 arm64。用 **root** 登录 VPS，复制下面整个代码块执行。看到提示后粘贴 Token 并按回车，输入时屏幕不会显示字符。

命令默认通过 ipify 检测出口 IPv4。如果服务器使用 NAT 或有多个公网地址，请先确认入站端口映射，并将下方 `IP=""` 改为实际可连接的公网 IPv4。每次运行都会从私有仓库的 `main` 分支下载并以 root 身份执行最新脚本。

```bash
bash <<'DEPLOY'
set -euo pipefail
set +x
umask 077
[[ $EUID == 0 ]] || { echo "请先切换到 root 用户"; exit 1; }

if ! command -v curl >/dev/null || [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
    apt-get update </dev/null
    apt-get install -y curl ca-certificates </dev/null
fi

IP=""
if [[ -z $IP ]]; then
    IP=$(curl -q -4fsS --max-time 15 https://api.ipify.org)
fi
[[ $IP =~ ^([0-9]{1,3}[.]){3}[0-9]{1,3}$ ]] || { echo "请手动指定公网 IPv4"; exit 1; }
echo "节点地址 $IP"

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
unset TOKEN
read -rsp "请输入 GitHub Token: " TOKEN </dev/tty
echo
[[ -n $TOKEN ]] || { echo "Token 不能为空"; exit 1; }

printf 'Authorization: Bearer %s\n' "$TOKEN" |
    curl -q -fsS --max-time 60 -H @- \
        -H 'Accept: application/vnd.github.raw+json' \
        'https://api.github.com/repos/iumlomki/us-proxy/contents/us-proxy.sh?ref=main' \
        -o "$TMP"
unset TOKEN

[[ -s $TMP ]] || { echo "下载内容为空"; exit 1; }
bash -n "$TMP"
install -m 700 "$TMP" /root/us-proxy.sh
bash /root/us-proxy.sh "$IP" </dev/tty
DEPLOY
```

下载返回 401 时检查令牌是否有效。遇到 403 或 404 时，检查仓库选择和 Contents 读取权限。也可以手动上传脚本到 VPS 的 `/root/us-proxy.sh`，执行 `bash /root/us-proxy.sh YOUR_PUBLIC_IPV4`，将占位符替换为公网 IPv4。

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
