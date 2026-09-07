# TeamSpeak 3 Android 简体中文补丁

这是针对 TeamSpeak 3 Android 3.4.9（versionCode 333）的非官方简体中文本地化补丁。

## 当前状态

- 语言资源：834 条，已完成占位符和 HTML 标签一致性检查。
- 语言选择：将系统中文（`zh`）映射到中文语言资源。
- 原生语音、服务器连接、账号和网络逻辑未修改。
- APK 需要使用本地密钥重新签名，因此不能直接覆盖 Google Play 安装的官方版本。
- 本机未连接 Android 设备，尚未完成 `adb` 实机启动测试。

## 使用范围与免责声明

本项目只适用于已经合法取得 TeamSpeak 3 Android 的用户进行个人本地化使用。TeamSpeak 名称、图标、应用代码和相关资源归其权利人所有；本项目不是 TeamSpeak 官方项目，也不授予任何再分发权。

仓库默认不包含原始 APK、反编译产物、签名私钥或翻译缓存。请仅对自己合法取得的 APK 使用这些脚本，并自行确认所在地区的法律和软件许可要求。

## 构建环境

- Windows PowerShell
- Java JDK 17 或更高版本
- jadx（仅用于反编译和构建后检查）

## 构建步骤

1. 将自己合法取得的 APK 复制为仓库根目录的 `TeamSpeak.apk`。
2. 使用 jadx 或安卓反编译工具，将 APK 输出到 `TeamSpeak-decompiled`。
3. 准备中文语言文件：

   `TeamSpeak-decompiled/resources/assets/lang/lang_zh.xml`

4. 生成保守版语言映射补丁：

   ```powershell
   .\patch-safe-locale.ps1 `
     -InputApk .\TeamSpeak.apk `
     -OutputDex .\build\classes-safe.dex
   ```

5. 使用原语言文件槽位重建 APK：

   ```powershell
   .\rebuild-apk.ps1 `
     -InputApk .\TeamSpeak.apk `
     -OutputApk .\build\TeamSpeak-3.4.9-zhCN-unsigned.apk `
     -PatchedDex .\build\classes-safe.dex `
     -ChineseLanguageFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml `
     -LanguageAssetName assets/lang/lang_PL.xml `
     -ReplaceExistingLanguageAsset
   ```

6. 使用自己的密钥签名：

   ```powershell
   jarsigner `
     -keystore .\your-release.keystore `
     -signedjar .\build\TeamSpeak-3.4.9-zhCN.apk `
     .\build\TeamSpeak-3.4.9-zhCN-unsigned.apk `
     your-alias
   ```

7. 检查语言资源和 DEX 完整性：

   ```powershell
   .\verify-safe-apk.ps1 `
     -ApkFile .\build\TeamSpeak-3.4.9-zhCN.apk `
     -LanguageFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml

   .\audit-zh.ps1 `
     -EnglishFile .\TeamSpeak-decompiled\resources\assets\lang\lang_eng.xml `
     -ChineseFile .\TeamSpeak-decompiled\resources\assets\lang\lang_zh.xml
   ```

## 文件说明

- `patch-safe-locale.ps1`：只修改语言代码指令，保留原始 DEX 字符串池布局。
- `rebuild-apk.ps1`：替换 DEX 和语言资源并生成未签名 APK。
- `verify-safe-apk.ps1`：检查两份 DEX、语言资源和 JAR 签名。
- `audit-zh.ps1`：检查条目数量、乱码、占位符和 HTML 标签。
- `TeamSpeak-zhCN-build-report.md`：当前构建的结构分析、调用流程和校验记录。

## 安装提示

这是个人签名的旁加载 APK。安装前请备份数据；如果无法覆盖官方版本，请先卸载官方版本。Google Play 更新可能覆盖本地化版本。
