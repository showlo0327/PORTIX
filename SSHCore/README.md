# PORTIX SSH Core

`SSHCore` 是 PORTIX 的独立 SSHv2 传输包，当前只负责协议与交互式 Shell，不改动
Bluetooth SPP、现有 UI 或 SQLite 数据。

## 当前范围

- SSHv2、TCP 直连、用户名/密码认证。
- 交互式 PTY Shell：`TERM=xterm`、窗口初始尺寸与 `window-change`。
- 原始 stdin/stdout/stderr 字节流、退出状态、主动断开和错误分类。
- 主机密钥 SHA-256 指纹计算与外部确认回调；核心不会默认信任未知密钥。
- 现代算法优先，同时追加网络设备兼容路径：
  - 主机/用户密钥：RSA `ssh-rsa`、Ed25519、ECDSA。
  - 密钥交换：X25519、`diffie-hellman-group14-sha256`、
    `diffie-hellman-group14-sha1`。
  - 加密：AES-GCM、`aes128-ctr`。
  - MAC：兼容 AES-CTR 的 HMAC-SHA1/SHA-256/SHA-512。
- 密码只存在于内存和当前连接任务中，不出现在事件、日志或持久化数据中。

## 暂未包含

- keyboard-interactive、公钥认证、SSH Agent、跳板机和保存密码。
- AES-CBC、3DES、group1、group-exchange 等更老设备算法。
- 应用侧 UI、会话接线和 SQLite 配置持久化。

## 验证

```sh
swift test --disable-sandbox --package-path SSHCore
```

测试包含：模型校验、密码认证、错误密码、主机密钥拒绝、PTY Shell 收发、
窗口调整和主动断开。另已用本机 OpenSSH 验证
`ssh-rsa + diffie-hellman-group14-sha1 + aes128-ctr + hmac-sha1` 握手。

诊断真实设备时使用 `portix-ssh-probe`。密码通过 `PORTIX_SSH_PASSWORD` 传入；
未提供时在终端隐藏输入。

```sh
swift run --disable-sandbox --package-path SSHCore portix-ssh-probe \
  192.0.2.10 22 netadmin "display version"
```

首次诊断应先从设备侧核对 SSH 指纹，再通过 `PORTIX_SSH_EXPECTED_HOST_KEY`
传入 SHA-256 指纹或完整 OpenSSH 公钥。仅在受控的首次测试中可以显式设置
`PORTIX_SSH_TRUST_NEW_HOST_KEY=1`。
