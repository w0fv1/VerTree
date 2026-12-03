# Vertree 4.0.2

## Windows 11 右键菜单

- 将松散清单和所需资源暂存到当前用户的本地数据目录，修复从受保护的安装目录注册时遇到的问题。
- 通过 Windows 部署接口查询实际注册位置，以识别已注册的菜单，或发现需要重新绑定的旧安装路径。
- 松散清单注册已在开启开发者模式的 Windows 11 测试机上验证。关闭开发者模式时，松散清单能否注册仍由设备的 Windows 应用部署策略决定。首次配置注册失败时可使用传统菜单。

## 下载与升级

Windows x64 日常安装选择 `vertree-windows-x64-4.0.2-setup.exe`，也可选择 ZIP 便携版或 MSI。独立 MSIX 仅在发布时配置了签名证书的情况下提供。macOS 提供 Apple Silicon 构建，Linux 提供 x64 DEB、RPM 和归档包。下载后可用 `SHA256SUMS.txt` 校验文件。
