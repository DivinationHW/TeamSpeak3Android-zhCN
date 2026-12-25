# TeamSpeak Android 3.4.9 简体中文补丁

## r2 打包兼容性修复（2026-12-25）

- 旧包的 `resources.arsc` 使用 Deflate 且未按 4 字节对齐；APK 只有 v1 签名。Android 11+ 对目标 SDK 35 的应用拒绝此种打包。原包的 v1 SHA-384 算法也未通过 `apksigner` 对 API 17–20 的验证。
- r2 从旧公开发行包重打包，移除旧签名，`resources.arsc`、原生库使用 Stored，`zipalign -P 16 -f 4` 后使用 `apksigner` 签名并校验 v1/v2/v3。
- 验证结果：Android SDK Build Tools 35.0.0 `apksigner verify --verbose --print-certs`、`zipalign -c -P 16 4`、`verify-safe-apk.ps1` 通过；min SDK 17 / target SDK 35；arm64-v8a / x86_64；834 条语言资源及 DEX 校验值未变化。2227 个非签名 ZIP 条目的解压内容 SHA-256 全部一致。
- r2 文件：`TeamSpeak-3.4.9-zhCN-r2.apk`（52,552,956 bytes），SHA-256：`2EB64CD9EA4A3EBF1FA5CC641CDCB9C17E7BFC15FE8A027C804969E735E5C4C7`。
- r2 签名证书 SHA-256：`4A99A2EA43A7A8F4B33BC0AB23A6BF1530E5DD37848D963C7017D9154AB9C8B3`。旧签名密钥不可解锁，经维护者确认更换签名。**不能覆盖安装旧签名版或官方版**，须备份后卸载旧版再安装。后续 r2 更新必须复用此签名身份。
- 未执行实机/模拟器安装或启动；静态签名/打包门禁通过，不将其误称为实机运行测试。

## 旧发行包（历史记录）

### 产物

- `build/TeamSpeak-3.4.9-zhCN.apk`：已签名的旁加载 APK（32,446,964 bytes）。
- `TeamSpeak-decompiled/`：jadx 反编译输出。
- `TeamSpeak-decompiled/resources/assets/lang/lang_zh.xml`：834 条中文语言资源。

## 实现摘要

- 原 APK 包名：`com.teamspeak.ts3client`，版本：`3.4.9`（versionCode `333`）。
- APK ABI：`arm64-v8a`、`x86_64`；未包含 `armeabi-v7a`、`x86` 或 `riscv64` 原生库。
- 主入口：`com.teamspeak.ts3client.StartGUIFragment`；应用类：`Ts3Application`。
- 语言加载器：`p016b5.C1421c`，从 `assets/lang/*.xml` 读取键值并合并到英文基础字典。
- 语言枚举原本没有中文；将现有 `pl` 语言代码引用改为 `zh`，并把中文语言资源写入原有的 `assets/lang/lang_PL.xml` 槽位，避免改动 DEX 字符串池布局。
- 中文语言资源覆盖 834 条条目；可见界面文本由语言包加载，保留原生 TeamSpeak 通信、账号、语音和服务器逻辑。
- `libteamspeak_client.so`、网络、账号、语音和服务器连接逻辑未修改。

## 校验

- 英文/中文条目数量：`834 / 834`（去重键 `833 / 833`，原文件本身有一个重复键）。
- 翻译审计：乱码 `0`、占位符不匹配 `0`、HTML 标签不匹配 `0`、机翻残留 `0`；仅保留品牌名 `myTeamSpeak`。
- DEX SHA-1 与 Adler-32：`classes.dex` 为 `0x34178095`，`classes2.dex` 为 `0x0B00194C`，文件头和实际内容匹配；APK 内置 `assets/lang/lang_PL.xml` 与审计文件一致。
- JAR/APK v1 签名验证：通过；SHA-256：`917DC4685692B6A4DD3453E16A0ED3686FEEC2ED68EDD526479380BF8536D40D`。
- 从最终 APK 重新运行 jadx 后确认语言映射为 `zh → lang_PL.xml`；安全补丁保留了原 DEX 字符串池、偏移和第二份 DEX，仅修改一处语言代码指令。
- 尚未在实体 Android 设备或模拟器上安装测试（本机没有 `adb`）。

## API 扫描摘要

未发现 Retrofit、OkHttp 或 Volley API。TeamSpeak 服务器通信主要由 `libteamspeak_client.so` 和 JNI 完成；Java 层存在用于许可协议、更新和 WebView 内容的 `HttpURLConnection`/URL 调用。

## 调用流程摘要

- 启动：`StartGUIFragment` → `Ts3Application` → `C1421c.m5737k`，先加载英文基础字典，再按系统语言合并 `zh` 字典。
- 语言设置：`C2982t0` 显示语言选项 → `ViewOnClickListenerC2972r0` 保存 `zh` → `C1421c.m5737k` 重新加载语言资源。
- 服务器/语音：界面与 `ConnectionBackground` → JNI `Ts3Jni` → `libteamspeak_client.so`；本次未修改这条链路。
- 同步、许可、更新等辅助功能由对应 Java/JNI 服务处理；本次只替换 UI 文本和语言映射。

## 旁加载注意事项

这是个人本地化构建，不是 TeamSpeak 官方签名版本。Android 通常不会允许它覆盖 Play 商店原版；请先备份数据，必要时卸载原版后安装。Play 商店更新也可能覆盖此版本。
