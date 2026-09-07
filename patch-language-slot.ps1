param(
    [Parameter(Mandatory = $true)]
    [string]$InputApk,
    [Parameter(Mandatory = $true)]
    [string]$OutputDex,
    [string]$DexEntry = 'classes.dex',
    [switch]$AllowMissingTargets
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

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

function Write-U32([byte[]]$Bytes, [int]$Offset, [uint32]$Value) {
    $encoded = [BitConverter]::GetBytes($Value)
    for ($i = 0; $i -lt 4; $i++) { $Bytes[$Offset + $i] = $encoded[$i] }
}

$zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path $InputApk).Path)
try {
    $entry = $zip.GetEntry($DexEntry)
    if (-not $entry) { throw "$DexEntry not found" }
    $stream = $entry.Open()
    try {
        $memory = New-Object IO.MemoryStream
        $stream.CopyTo($memory)
        $dex = $memory.ToArray()
    } finally { $stream.Dispose() }
} finally { $zip.Dispose() }

$stringCount = [BitConverter]::ToUInt32($dex, 0x38)
$stringIdsOffset = [BitConverter]::ToUInt32($dex, 0x3c)
# DEX string IDs are case-sensitive. A normal PowerShell hashtable is not,
# which would incorrectly make "Input" collide with the internal "input"
# string (and similarly for Error/error and Warning/warning).
$found = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
for ($i = 0; $i -lt $stringCount; $i++) {
    $dataOffset = [BitConverter]::ToUInt32($dex, $stringIdsOffset + (4 * $i))
    $position = $dataOffset
    $utf16Length = Read-Uleb $dex ([ref]$position)
    $dataStart = $position
    while ($position -lt $dex.Length -and $dex[$position] -ne 0) { $position++ }
    if ($position -ge $dex.Length) { throw 'Invalid DEX string terminator' }
    $text = [Text.Encoding]::UTF8.GetString($dex, $dataStart, $position - $dataStart)
    # Keep the complete pool in a lookup so the same patcher can update
    # strings from either DEX file, including UI literals outside the
    # language loader's classes.
    $found[$text] = [pscustomobject]@{
        Index = $i; Offset = $dataOffset; Utf16Length = $utf16Length
        DataStart = $dataStart; ByteLength = $position - $dataStart
    }
}

$replacements = [ordered]@{
    'Polski' = '中文'
    'pl' = 'zh'
    'lang_PL.xml' = 'lang_zh.xml'
    # These are accessibility labels, dialogs, and debug-settings labels
    # that bypass the language dictionary in the original application.
    'Bookmark List' = '书签列表'
    'Identity List' = '身份列表'
    'Input' = '输入'
    'requested User integrations' = '已请求用户集成'
    'requested User badges' = '已请求用户徽章'
    'Warning' = '警告'
    'Error' = '错误'
    'Update ' = '更新 '
    "`nPlay Store version: " = 'Google Play 版本：'
    'Advanced Settings' = '高级设置'
    'Use LA min version debug url' = '使用 LA 调试 URL'
    'If checked system uses http://versions.teamspeak.com/testthewest-ts3-client-2 for license agreement check.' = '勾选后使用测试 URL 检查许可协议。'
    'not set' = '未设置'
    'Reset 24h License check' = '重置 24h 许可证检查'
    'Clear License version' = '清除许可证版本'
    'Clear License URL/Version' = '清除许可证 URL/版本'
    'Show first start screen again' = '再次显示首次启动界面'
    'Do you want to display the first start screen again? You will be logged out and need to restart the app' = '是否要再次显示首次启动界面？您将退出登录，并需要重启应用。'
    'Resets the "already displayed first start screen" flag' = '重置“已显示首次启动界面”标记'
    'File transfer logging' = '文件传输日志'
    'Enables / disables file transfer logging (For logfiles)' = '启用/禁用文件传输日志'
    'Integrations logging' = '集成日志'
    'Enables / disables integration logging (For logfiles)' = '启用/禁用集成日志'
    'Failed to update debug log: ' = '更新调试日志失败：'
    ' Checkbox' = ' 复选框'
    "Clear last agreed license version.`nCurrent agreed version: not set" = "清除上次同意的许可证版本。`n当前版本：未设置"
    "Clears the last timestamp to trigger a new update.`nCurrent timestamp: not set" = "清除上次时间戳以触发更新。`n当前时间戳：未设置"
    "Clears the last saved license URL.`nCurrent license URL: not set" = "清除上次保存的许可证 URL。`n当前许可证 URL：未设置"
    "Clears the last timestamp to trigger a new update on app start.`nCurrent timestamp: " = "清除上次时间戳以触发更新。`n当前时间戳："
    "Clears last agreed license version.`nCurrent agreed version: " = "清除上次同意的许可证版本。`n当前版本："
    "Clears the last saved license URL and the agreed version.`nCurrent license URL: " = "清除上次保存的许可证 URL 和同意的版本。`n当前许可证 URL："
}

# A DEX string_data_item is length-prefixed and normally cannot be enlarged
# in place. Keep short replacements in their original slot; for a longer
# Chinese replacement, append one new string_data_item and retarget its
# string_id. The old item is left untouched, so no code offsets are moved.
$extra = [IO.MemoryStream]::new()
$appendedCount = 0
foreach ($old in $replacements.Keys) {
    if (-not $found.ContainsKey($old)) {
        if ($AllowMissingTargets) {
            Write-Host "$old (not present in this DEX; skipped)"
            continue
        }
        throw "Target DEX string not found: $old"
    }
    $info = $found[$old]
    $new = $replacements[$old]
    $newBytes = [Text.Encoding]::UTF8.GetBytes($new)
    $newUtf16Length = $new.Length
    if ($newUtf16Length -gt 0x7f) { throw "Unexpected long replacement: $new" }
    if ($newBytes.Length -le $info.ByteLength) {
        $dex[$info.Offset] = [byte]$newUtf16Length
        for ($j = 0; $j -lt $newBytes.Length; $j++) { $dex[$info.DataStart + $j] = $newBytes[$j] }
        for ($j = $newBytes.Length; $j -lt $info.ByteLength; $j++) { $dex[$info.DataStart + $j] = 0 }
        Write-Host "$old -> $new (string index $($info.Index), in place)"
    } else {
        $newOffset = [uint32]($dex.Length + $extra.Position)
        if ($newUtf16Length -le 0x7f) { $extra.WriteByte([byte]$newUtf16Length) } else { throw "Unexpected long replacement: $new" }
        $extra.Write($newBytes, 0, $newBytes.Length)
        $extra.WriteByte(0)
        Write-U32 $dex ($stringIdsOffset + (4 * $info.Index)) $newOffset
        $appendedCount++
        Write-Host "$old -> $new (string index $($info.Index), appended at 0x$('{0:X8}' -f $newOffset))"
    }
}

if ($extra.Length -gt 0) {
    $oldLength = $dex.Length
    $combined = New-Object byte[] ($oldLength + [int]$extra.Length)
    [Buffer]::BlockCopy($dex, 0, $combined, 0, $oldLength)
    $extraBytes = $extra.ToArray()
    [Buffer]::BlockCopy($extraBytes, 0, $combined, $oldLength, $extraBytes.Length)
    $dex = $combined
    Write-U32 $dex 0x20 ([uint32]$dex.Length)
    $dataSize = [BitConverter]::ToUInt32($dex, 0x70)
    Write-U32 $dex 0x70 ([uint32]($dataSize + $extraBytes.Length))
    Write-Host "Appended $appendedCount enlarged string_data_item(s): $($extraBytes.Length) bytes"
}

# DEX has its own SHA-1 signature and Adler-32 checksum. Recompute both so
# Android's class loader accepts the patched bytecode before APK signing.
$sha1 = [Security.Cryptography.SHA1]::Create()
try { $digest = $sha1.ComputeHash($dex, 32, $dex.Length - 32) } finally { $sha1.Dispose() }
for ($i = 0; $i -lt 20; $i++) { $dex[12 + $i] = $digest[$i] }
$adlerA = 1
$adlerB = 0
for ($i = 12; $i -lt $dex.Length; $i++) {
    $adlerA = ($adlerA + $dex[$i]) % 65521
    $adlerB = ($adlerB + $adlerA) % 65521
}
$checksum = [uint32]((([uint64]$adlerB -shl 16) -bor [uint64]$adlerA) -band 0xffffffff)
$checksumBytes = [BitConverter]::GetBytes($checksum)
for ($i = 0; $i -lt 4; $i++) { $dex[8 + $i] = $checksumBytes[$i] }
Write-Host ('Updated DEX SHA-1 and Adler-32: 0x{0:X8}' -f $checksum)

$extra.Dispose()
$outParent = Split-Path -Parent $OutputDex
if ($outParent -and -not (Test-Path -LiteralPath $outParent)) { New-Item -ItemType Directory -Path $outParent -Force | Out-Null }
[IO.File]::WriteAllBytes([IO.Path]::GetFullPath($OutputDex), $dex)
Write-Host "Wrote patched DEX: $OutputDex"
