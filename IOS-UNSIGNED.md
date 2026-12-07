# iOS 未签名 IPA · 社区构建说明

> 本文件由第三方构建者添加，**不是** DS Bot 官方文档，也不代表原作者立场。
> 上游项目：**[Fei-Craft/DS-Bot](https://github.com/Fei-Craft/DS-Bot)** · 许可证 **Apache-2.0**

---

## 这是什么

上游项目 `Fei-Craft/DS-Bot` 的 `mobile/`（Expo + React Native 手机客户端）在 **v0.4.7** 版本上的
**未签名 iOS 设备包（arm64 IPA)**。

官方 Release 只发布 Windows / macOS / Linux / Android，**没有 iOS 产物**（其 README 说明 iOS 需自行构建）。
本仓库只是把这条构建链路跑通，补上一个可用的未签名 IPA，方便有企业签名证书的人重签后自用。

## 我改了什么

**Android / iOS 应用源码：零修改。**

相对 tag `v0.4.7`，本仓库只新增了构建相关文件：

| 文件 | 作用 |
|---|---|
| `.github/workflows/ios-unsigned.yml` | GitHub Actions 工作流，在 `macos-26` 上构建未签名设备包 |
| `mobile/scripts/ios-unsigned.sh` | 导出脚本：prebuild → pod install → archive → 手打 `Payload/` 成 IPA |
| `mobile/scripts/exportOptions-unsigned.plist` | 给需要 ExportOptions 的重签工具备用 |

新增分支 `ios-build` 是基于 `v0.4.7` 的一个构建分支，只多加了上面的脚本。

## 产物

| 项 | 值 |
|---|---|
| 文件 | `DSBot-unsigned.ipa` |
| 版本 | 0.4.7（build 1） |
| Bundle ID | `io.github.fei2411.dsbot` |
| 最低系统 | iOS 16.4 |
| 架构 | arm64（纯设备架构，不含模拟器切片） |
| 签名 | **无**（无 `_CodeSignature`、无 `embedded.mobileprovision`） |
| 编译环境 | Xcode 26.6 / macOS runner |

**SHA-256**：见 Release 页面或 `manifest.txt`。

## 怎么用

1. 下载 `DSBot-unsigned.ipa`
2. 用你自己的签名证书（企业签 / 自签工具）重签
3. 安装到设备
4. 电脑端 DS Bot：**设置 → Connect → Phone** → 开启手机访问 → 显示二维码 → 手机扫码配对

> 未经重签的包**无法直接安装**，这是 iOS 的机制，不是包坏了。

## 关于权限说明字段

上游 `mobile/app.json` 的 `ios.infoPlist` 里没有 `NS*UsageDescription`，而 `expo-image-picker`
和 `expo-local-authentication` 只在依赖里、没有注册进 `plugins`。直接构建会缺少两个必需的说明字段，
导致：

- 修改 Bot 头像时闪退（缺 `NSPhotoLibraryUsageDescription`）
- 使用 Face ID 解锁时闪退（缺 `NSFaceIDUsageDescription`）

`ios-unsigned.sh` 在打包前用 `plutil` 补写这三个键并做断言校验，脚本改动仅限产物生成阶段，
不涉及应用逻辑。

## 已知限制（上游现状，非本构建引入）

- **没有推送通知**：iOS 侧通知/后台任务原生模块为空实现，App 需手动刷新
- 应用内自动更新在 iOS 不适用（iOS 不允许侧载安装应用包）
- 手机端是**瘦客户端**：模型推理与工具执行都在电脑端，电脑必须保持运行

## 隐私与安全

- 本仓库与构建产物**不包含任何 API Key、令牌、证书或个人信息**
- 构建在 GitHub Actions 的公开仓库 runner 上完成，未使用任何仓库 Secret
- 产物内不含硬编码的外部服务地址（除上游自身使用的 Expo CDN、`dsbot.app` 等公开域名）
- 本仓库**没有添加任何数据上报逻辑**

## 免责声明

- 本项目**非** DS Bot 官方发布，原作者不知情、不背书、不承担支持责任
- 二进制由公开源码编译而成，请自行评估风险；企业签名证书由使用者自行提供
- 若上游发布官方 iOS 版本，请优先使用官方版本
- 本构建遵循上游 **Apache-2.0** 许可证，保留原始 `LICENSE` 与 `NOTICE`

## 复现构建

1. Fork 本仓库，或直接在本仓库执行
2. Actions → **iOS unsigned IPA** → Run workflow
3. 输入 `ref`（默认 `ios-build`，即基于 v0.4.7 的构建分支）
4. 完成后下载 artifact `DSBot-unsigned-ipa`
