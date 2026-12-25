param(
    [Parameter(Mandatory = $true)]
    [string]$ApkFile,
    [Parameter(Mandatory = $true)]
    [string]$LanguageFile,
    [string]$BuildToolsDir,
    [string]$ExpectedSignerSha256
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'apk-packaging.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type @"
using System;
public static class DexValidation {
    public static bool BytesEqual(byte[] left, byte[] right) {
        if (left.Length != right.Length) return false;
        for (int i = 0; i < left.Length; i++) if (left[i] != right[i]) return false;
        return true;
    }
    public static uint Adler32(byte[] bytes, int offset) {
        uint a = 1, b = 0;
        for (int i = offset; i < bytes.Length; i++) {
            a = (a + bytes[i]) % 65521;
            b = (b + a) % 65521;
        }
        return (b << 16) | a;
    }
}
"@

function Read-BytesFromZip([IO.Compression.ZipArchive]$Zip, [string]$Name) {
    $entry = $Zip.GetEntry($Name)
    if (-not $entry) { throw "Missing APK entry: $Name" }
    $stream = $entry.Open()
    try {
        $memory = New-Object IO.MemoryStream
        $stream.CopyTo($memory)
        # The unary comma prevents PowerShell from enumerating millions of
        # individual bytes through the function pipeline.
        return ,$memory.ToArray()
    } finally { $stream.Dispose() }
}

function Read-Uleb([byte[]]$Bytes, [ref]$Position) {
    $value = 0
    $shift = 0
    do {
        if ($Position.Value -ge $Bytes.Length) { throw 'Invalid DEX string data' }
        $part = $Bytes[$Position.Value]
        $Position.Value++
        $value = $value -bor (($part -band 0x7f) -shl $shift)
        $shift += 7
    } while (($part -band 0x80) -ne 0)
    return $value
}

$apkPath = (Resolve-Path $ApkFile).Path
$expectedLanguage = [IO.File]::ReadAllBytes((Resolve-Path $LanguageFile).Path)
$zip = [IO.Compression.ZipFile]::OpenRead($apkPath)
try {
    $names = @($zip.Entries | ForEach-Object FullName)
    $duplicateNames = @($names | Group-Object | Where-Object Count -gt 1)
    # The supplied Play APK itself contains duplicate compressed resource
    # names. Preserve them, but the entries we replace/add must be unique.
    foreach ($requiredName in @('classes.dex', 'classes2.dex', 'assets/lang/lang_zh.xml')) {
        if (@($names | Where-Object { $_ -eq $requiredName }).Count -ne 1) {
            throw "Expected exactly one APK entry: $requiredName"
        }
    }
    $classes = Read-BytesFromZip $zip 'classes.dex'
    $classes2 = Read-BytesFromZip $zip 'classes2.dex'
    $embeddedLanguage = Read-BytesFromZip $zip 'assets/lang/lang_zh.xml'
    $signatureEntries = @($names | Where-Object { $_ -match '^META-INF/.+\.(SF|RSA|DSA|EC)$' })
    if (-not $signatureEntries.Count) { throw 'No APK signature entry found' }
} finally { $zip.Dispose() }

if (-not [DexValidation]::BytesEqual($expectedLanguage, $embeddedLanguage)) {
    throw 'Embedded lang_zh.xml differs from the audited workspace file'
}

function Test-Dex([byte[]]$Dex, [string]$Name) {
    if ([BitConverter]::ToUInt32($Dex, 0x20) -ne $Dex.Length) { throw "$Name file_size header mismatch" }
    $sha = [Security.Cryptography.SHA1]::Create()
    try { $digest = $sha.ComputeHash($Dex, 32, $Dex.Length - 32) } finally { $sha.Dispose() }
    $headerDigest = $Dex[12..31]
    if (-not [DexValidation]::BytesEqual($digest, $headerDigest)) { throw "$Name SHA-1 mismatch" }
    $actualAdler = [DexValidation]::Adler32($Dex, 12)
    $headerAdler = [BitConverter]::ToUInt32($Dex, 8)
    if ($actualAdler -ne $headerAdler) { throw "$Name Adler-32 mismatch" }
    return ('0x{0:X8}' -f $actualAdler)
}

$classesAdler = Test-Dex $classes 'classes.dex'
$classes2Adler = Test-Dex $classes2 'classes2.dex'

$langText = [Text.Encoding]::UTF8.GetString($embeddedLanguage)
$entryCount = [regex]::Matches($langText, '(?s)<entry>.*?</entry>').Count
if ($entryCount -ne 834) { throw "Unexpected Chinese entry count: $entryCount" }

function Read-DexStrings([byte[]]$Dex) {
    $stringCount = [BitConverter]::ToUInt32($Dex, 0x38)
    $stringIdsOffset = [BitConverter]::ToUInt32($Dex, 0x3c)
    $strings = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $stringCount; $i++) {
        $dataOffset = [BitConverter]::ToUInt32($Dex, $stringIdsOffset + (4 * $i))
        $position = $dataOffset
        [void](Read-Uleb $Dex ([ref]$position))
        $dataStart = $position
        while ($position -lt $Dex.Length -and $Dex[$position] -ne 0) { $position++ }
        [void]$strings.Add([Text.Encoding]::UTF8.GetString($Dex, $dataStart, $position - $dataStart))
    }
    return ,$strings.ToArray()
}

$classesStrings = Read-DexStrings $classes
$classes2Strings = Read-DexStrings $classes2
foreach ($needle in @('zh', 'lang_zh.xml', '中文', '书签列表', '身份列表', '输入', '已请求用户集成', '已请求用户徽章', '警告', '错误', '更新 ', 'Google Play 版本：', '高级设置', '未设置', '再次显示首次启动界面')) {
    if (-not (($classesStrings -contains $needle) -or ($classes2Strings -contains $needle))) {
        throw "Patched DEX string missing: $needle"
    }
}

Test-ApkPackaging $apkPath $BuildToolsDir $ExpectedSignerSha256

[pscustomobject]@{
    ApkBytes = (Get-Item -LiteralPath $apkPath).Length
    ClassesDexBytes = $classes.Length
    Classes2DexBytes = $classes2.Length
    LanguageBytes = $embeddedLanguage.Length
    LanguageEntries = $entryCount
    DuplicateResourceNameGroups = $duplicateNames.Count
    DexSha1Match = $true
    DexAdler32 = "$classesAdler, classes2=$classes2Adler"
    PatchedLanguageStrings = 'zh, lang_zh.xml, 中文'
    SignatureEntries = $signatureEntries -join ', '
    ApkSignerVerify = 'PASS (v1 + v2 or higher)'
    ZipAlignVerify = 'PASS (resources.arsc stored; 4-byte / 16 KiB alignment)'
} | Format-List
