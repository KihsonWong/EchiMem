# 随声记

一款面向 iOS 17 及以上 iPhone 的中文语音记事 App。打开 `EchoMemo.xcodeproj` 即可查看源码和两个测试用例。无需配置第三方服务、账号系统或 API 密钥。

## 试用

| 操作 | 示例 |
| --- | --- |
| 选「记一件事」，点麦克风 | 我把护照放在书柜第二层了。 |
| 说完等约 2.4 秒，或点停止 | 识别完成后自动保存，记录上会显示「已保存」。 |
| 选「问一问」，点麦克风 | 护照放哪儿了？ |
| 查看或听取回答 | App 引用保存时间和原话。没查到时会提示换个关键词。 |

每次录音最长 55 秒，按「取消录音」可丢弃这次输入。点击右上方的扬声器可切换本次使用时的自动朗读。记录右上方的「…」可用于朗读、编辑或删除。没有语音权限也可以通过键盘输入。

App 提供两个 Siri 快捷指令。在已启用中文 Siri 的 iPhone 上，可以尝试说「用随声记记一件事」或「问问随声记」，再按 Siri 的提示说出内容。两条指令均要求设备已解锁。也可以在系统「快捷指令」中查看对应操作。

电脑上可以用浏览器直接打开 [Tests/Preview.html](Tests/Preview.html)，点击「填入示例」和「保存」，再切换到「问一问」并填入示例提问。页面使用 App 随附的同一份检索代码。试用数据仅保留在当前页面，刷新即清空，不会导入手机。请保留项目的目录结构。

## 没有 Mac 时，用 Windows 和 GitHub Actions 试装

本项目已附带 `.github/workflows/ios.yml`。GitHub 云端的 macOS 机器负责编译，Windows 上的第三方工具 AltServer 负责为自己的 iPhone 签名和安装。首次推送创建 `main` 分支时自动编译，之后可手动运行。私有仓库使用 GitHub Actions 的账号额度，运行前可查看账户的 Billing 页面。

1. 如果已在本地配置好远端 `origin` 指向 `KihsonWong/EchiMem`，在项目根目录运行 `git push -u origin main`。如果远端已有提交导致推送被拒绝，请先检查远端历史，避免强制推送。仅上传 ZIP 文件无法启动工作流。
2. 在仓库的 **Actions → Build EchoMemo IPA** 查看首次编译。之后如需重新编译，点击 **Run workflow**，选 `main` 后运行。看不到按钮时检查 `.github/workflows/ios.yml` 是否位于默认分支，以及仓库是否启用了 Actions。
3. 成功后进入该次运行的 **Artifacts**，下载 `EchoMemo-unsigned` 并解压一层，得到 `EchoMemo-unsigned.ipa`。文件保留 7 天。如果构建失败，在失败步骤查找第一条 `error:`。工作流会验证中文检索、编译真机版本并打包，不会运行模拟器或自动发布。
4. 在 Windows 按 AltStore Classic 的 Windows 指南准备 Apple 的 iTunes、iCloud 和 AltServer。打开 AltServer，用 USB 连接并解锁 iPhone，按提示信任电脑。按住 **Shift** 点击系统托盘里的 AltServer 图标，选 **Sideload .ipa…**、自己的 iPhone 和刚生成的 IPA。按本机工具的提示进行 Apple 账户认证。仅在信任该第三方工具时使用它，不要把密码或验证码放入仓库或发给别人。
5. 在 iPhone 的「设置 → 通用 → VPN 与设备管理」中按需信任自己的开发者身份，在「设置 → 隐私与安全性 → 开发者模式」中启用并按提示重新启动。打开「随声记」，允许麦克风与语音识别，再测试 Siri 和语音记事。

免费账户的签名有效期为 7 天。保留电脑上的 IPA 并使用相同账户定期重新签名安装，无代码改动时通常无需重新编译。请勿先删除手机上的 App，以免丢失本机记录。工作流使用仓库 ID 生成稳定的应用标识，换仓库或签名账户可能导致系统将它识别为另一个 App。

如果不希望使用第三方签名工具，可以加入 Apple Developer Program，使用支持 Apple 分发签名的云端构建服务上传到 App Store Connect，再通过 TestFlight 内部测试安装。这需要另行配置签名，上述未签名包无法直接提交。

## 有 Mac 时，用 Xcode 在 iPhone 上运行

1. 把整个项目文件夹复制到 Mac，使用支持目标 iPhone 系统版本的 Xcode 打开 `EchoMemo.xcodeproj`，选择 `EchoMemo` 方案。
2. 在 Xcode 里登录 Apple 账户。选中 `EchoMemo` 应用目标，在 **Signing & Capabilities** 中保留自动签名，选择自己的 Team，把 `com.example.EchoMemo` 改为自己的唯一 Bundle Identifier。
3. 连接 iPhone，按设备提示完成信任和开发者模式设置。在 Xcode 里选该设备，按 `⌘R` 构建并运行。
4. 第一次在 App 内点麦克风时，允许语音识别和麦克风权限。实测时请记一条记录，关闭 App 再打开，确认仍能问到原文。

## 数据和检索范围

- `MemoryBook.swift` 将转写文字、UUID 和记录时间原子写入应用私有的 `Application Support/memories.json`，启用 iOS 完整文件保护。读取失败时会拒绝覆盖原文件。App 没有自建云同步，系统备份取决于设备设置。卸载 App 会删除本机数据。
- `Voice.swift` 使用 Apple Speech 识别普通话，设备支持时要求本机识别，否则音频可能发给 Apple 处理。App 不保存录音。Siri 交互遵循系统设置。查询时 App 不把历史记录发给第三方模型。
- `Recall.js` 由系统 JavaScriptCore 在本机执行。按关键词、部分常见同义词、中文问句和日期检索，完整命中优先，同等匹配按保存时间从新到旧排列。多个结果最多朗读前三条，界面显示全部。记录中的「明天」始终相对于记录当天，编辑不会更改原始日期。
- 「昨天记了什么」按保存时间查询，「今天有什么安排」查内容中写明日期的记录。支持前天到后天以及 `12月16日` 等数字日期。复杂改写、隐含关系、跨多条记录推理、同音错字和模糊时间可能查不到或误匹配。可直接问「护照」「生日」等关键词。App 不会自动设置日历提醒。

## 验证

在项目目录执行 `node Tests/recall.test.cjs` 可运行中文检索回归测试，无需安装 npm 包。Node 仅用于开发测试。

在 Xcode 中选择 iOS 模拟器，按 `⌘U` 运行 `EchoMemoTests`。测试涵盖保存、重载、检索、编辑、删除，以及文件损坏时防止覆盖。真机还应核对授权拒绝后的键盘输入、取消录音、重新启动后的查询、自动朗读开关、Siri 调用和来电中断。
