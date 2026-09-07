# TeamSpeak 3 Android 简体中文本地化补丁

这是针对 TeamSpeak 3 Android `3.4.9`（`versionCode 333`）的非官方简体中文本地化项目。项目提供中文语言资源、保守型语言映射补丁、APK 重建脚本以及完整性检查工具。

> 本项目与 TeamSpeak 官方无关。TeamSpeak 的名称、图标、应用程序代码和相关资源归其权利人所有。

## 项目状态

- 中文语言资源：834 条。
- 翻译审计：占位符和 HTML 标签匹配，未发现乱码或明显机翻残留。
- APK 包名：`com.teamspeak.ts3client`。
- 应用版本：`3.4.9`，`versionCode 333`。
- 最低 Android API：17；目标 Android API：35。
- 原生语音、服务器连接、账号、同步和网络通信逻辑未修改。

## 下载

正式构建请从 [GitHub Releases](https://github.com/DivinationHW/TeamSpeak3Android-zhCN/releases/latest) 下载：

`TeamSpeak-3.4.9-zhCN.apk`

### 支持架构

这是一个包含多个 ABI 的通用 APK，当前内置：

- `arm64-v8a`：64 位 ARM Android 手机和平板。
- `x86_64`：64 位 x86 Android 模拟器及兼容设备。

当前 APK 未内置 `armeabi-v7a`、`x86` 或 `riscv64` 原生库。安装前请确认设备架构兼容。

### 当前发布包校验

- 文件大小：`32,446,964` bytes
- SHA-256：`917DC4685692B6A4DD3453E16A0ED3686FEEC2ED68EDD526479380BF8536D40D`

## 安装说明

1. 备份 TeamSpeak 数据。
2. 从 Releases 下载 APK，并允许系统安装来自此来源的应用。
3. 如果无法覆盖 Google Play 版本，请先卸载官方版本，再安装本地化版本。
4. 本地化 APK 使用独立签名，不能与 Google Play 官方签名互相覆盖更新。

这是旁加载版本，Google Play 后续更新可能覆盖本地化版本。

## 从合法取得的 APK 构建

本项目默认不提交原始 APK、反编译目录、构建产物、翻译缓存或签名私钥。请使用自己合法取得的 `TeamSpeak.apk`。

### 环境要求

- Windows PowerShell
- Java JDK 17 或更高版本
- jadx：用于反编译和构建后检查

### 构建流程

1. 将原始安装包放在仓库根目录，并命名为 `TeamSpeak.apk`。
2. 使用 jadx 或安卓反编译工具输出到 `TeamSpeak-decompiled`。
3. 准备中文资源文件：

   `TeamSpeak-decompiled/resources/assets/lang/lang_zh.xml`

4. 生成保守型语言映射补丁：

   ```powershell
   .\patch-safe-locale.ps1 `
     -InputApk .\TeamSpeak.apk `
     -OutputDex .\build\classes-safe.dex
   ```

5. 重建未签名 APK，并把中文资源写入原语言文件槽位：

   ```powershell
   .\rebuild-apk.ps1 `
     -InputApk .\TeamSpeak.apk `
     -OutputApk .\build\TeamSpeak-3.4.9-zhCN-unsigned.apk `
     -PatchedDex .\build\classes-safe.dex `
     -ChineseLanguageFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml `
     -LanguageAssetName assets/lang/lang_PL.xml `
     -ReplaceExistingLanguageAsset
   ```

6. 使用你自己的发布密钥签名：

   ```powershell
   jarsigner `
     -keystore .\your-release.keystore `
     -signedjar .\build\TeamSpeak-3.4.9-zhCN.apk `
     .\build\TeamSpeak-3.4.9-zhCN-unsigned.apk `
     your-alias
   ```

7. 运行验证脚本：

   ```powershell
   .\verify-safe-apk.ps1 `
     -ApkFile .\build\TeamSpeak-3.4.9-zhCN.apk `
     -LanguageFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml

   .\audit-zh.ps1 `
     -EnglishFile .\TeamSpeak-decompiled\resources\assets\lang\lang_eng.xml `
     -ChineseFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml
   ```

## 目录说明

- `patch-safe-locale.ps1`：推荐使用的保守型语言映射补丁。
- `rebuild-apk.ps1`：替换 DEX 和语言资源，生成未签名 APK。
- `verify-safe-apk.ps1`：检查两份 DEX、资源一致性和 JAR 签名。
- `audit-zh.ps1`：检查条目数量、乱码、占位符和 HTML 标签。
- `apply-zh-overrides.ps1`、`translate-lang.ps1`：翻译资源处理工具。
- `TeamSpeak-zhCN-build-report.md`：构建分析、调用流程和校验记录。

## 已知限制

- 当前没有连接 Android 设备或模拟器，因此未完成 `adb` 实机启动测试。
- APK 使用个人签名，不能作为官方版本发布，也不能直接提交到 Google Play 覆盖原应用。
- TeamSpeak 服务端版本、Android 系统版本和设备 ABI 可能影响实际运行情况。

## 使用与再分发

请仅对自己合法取得的 TeamSpeak 3 Android 使用本项目，并自行确认所在地的版权、软件许可和再分发要求。公开发布的 APK 仅用于本项目授权范围内的本地化测试和个人使用；不提供 TeamSpeak 官方授权或再分发许可。
