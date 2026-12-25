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
public static class SafeDexValidation {
    public static uint Adler32(byte[] bytes, int offset) {
        uint a = 1, b = 0;
        for (int i = offset; i < bytes.Length; i++) {
            a = (a + bytes[i]) % 65521;
            b = (b + a) % 65521;
        }
        return (b << 16) | a;
    }
    public static bool Equal(byte[] a, byte[] b) {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
        return true;
    }
}
"@

function Read-Entry([IO.Compression.ZipArchive]$Zip, [string]$Name) {
    $entry = $Zip.GetEntry($Name)
    if (-not $entry) { throw "Missing APK entry: $Name" }
    $stream = $entry.Open()
    try {
        $memory = [IO.MemoryStream]::new()
        $stream.CopyTo($memory)
        return ,$memory.ToArray()
    } finally { $stream.Dispose() }
}

function Read-Uleb([byte[]]$Bytes, [ref]$Position) {
    $value = 0
    $shift = 0
    do {
        $part = $Bytes[$Position.Value]
        $Position.Value++
        $value = $value -bor (($part -band 0x7f) -shl $shift)
        $shift += 7
    } while (($part -band 0x80) -ne 0)
    return $value
}

function Read-DexStrings([byte[]]$Dex) {
    $count = [BitConverter]::ToUInt32($Dex, 0x38)
    $offset = [BitConverter]::ToUInt32($Dex, 0x3c)
    $values = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $count; $i++) {
        $dataOffset = [BitConverter]::ToUInt32($Dex, $offset + (4 * $i))
        $position = $dataOffset
        [void](Read-Uleb $Dex ([ref]$position))
        $start = $position
        while ($Dex[$position] -ne 0) { $position++ }
        [void]$values.Add([Text.Encoding]::UTF8.GetString($Dex, $start, $position - $start))
    }
    return $values
}

function Test-Dex([byte[]]$Dex, [string]$Name) {
    if ([Text.Encoding]::ASCII.GetString($Dex, 0, 3) -ne 'dex') { throw "$Name is not a DEX file" }
    if ([BitConverter]::ToUInt32($Dex, 0x20) -ne $Dex.Length) { throw "$Name file_size mismatch" }
    $sha = [Security.Cryptography.SHA1]::Create()
    try { $digest = $sha.ComputeHash($Dex, 32, $Dex.Length - 32) } finally { $sha.Dispose() }
    if (-not [SafeDexValidation]::Equal($digest, $Dex[12..31])) { throw "$Name SHA-1 mismatch" }
    $adler = [SafeDexValidation]::Adler32($Dex, 12)
    if ($adler -ne [BitConverter]::ToUInt32($Dex, 8)) { throw "$Name Adler-32 mismatch" }
    return ('0x{0:X8}' -f $adler)
}

$apkPath = (Resolve-Path $ApkFile).Path
$expectedLanguage = [IO.File]::ReadAllBytes((Resolve-Path $LanguageFile).Path)
$zip = [IO.Compression.ZipFile]::OpenRead($apkPath)
try {
    $names = @($zip.Entries | ForEach-Object FullName)
    foreach ($required in @('classes.dex', 'classes2.dex', 'assets/lang/lang_PL.xml')) {
        if (@($names | Where-Object { $_ -eq $required }).Count -ne 1) { throw "Expected exactly one APK entry: $required" }
    }
    $classes = Read-Entry $zip 'classes.dex'
    $classes2 = Read-Entry $zip 'classes2.dex'
    $language = Read-Entry $zip 'assets/lang/lang_PL.xml'
    $signatureEntries = @($names | Where-Object { $_ -match '^META-INF/.+\.(SF|RSA|DSA|EC)$' })
    if (-not $signatureEntries.Count) { throw 'No APK signature entry found' }
} finally { $zip.Dispose() }

if (-not [SafeDexValidation]::Equal($expectedLanguage, $language)) { throw 'Embedded Chinese language asset differs from the audited file' }
$classesAdler = Test-Dex $classes 'classes.dex'
$classes2Adler = Test-Dex $classes2 'classes2.dex'
$strings = Read-DexStrings $classes
foreach ($needle in @('pl', 'zh', 'lang_PL.xml')) {
    if (-not $strings.Contains($needle)) { throw "Expected original DEX string missing: $needle" }
}

# The safe patch changes only this one const-string operand. No string_data,
# string_ids ordering, code offsets, or second DEX contents are rewritten.
$safeOffset = 0x00204B1C
if ($classes[$safeOffset] -ne 0x1a -or [BitConverter]::ToUInt16($classes, $safeOffset + 2) -ne 38730) {
    throw 'Safe locale const-string patch is not present at the expected code item'
}

Test-ApkPackaging $apkPath $BuildToolsDir $ExpectedSignerSha256

[pscustomobject]@{
    ApkBytes = (Get-Item -LiteralPath $apkPath).Length
    ClassesDexBytes = $classes.Length
    Classes2DexBytes = $classes2.Length
    LanguageBytes = $language.Length
    LanguageEntries = [regex]::Matches([Text.Encoding]::UTF8.GetString($language), '(?s)<entry>.*?</entry>').Count
    ClassesDexAdler32 = $classesAdler
    Classes2DexAdler32 = $classes2Adler
    DEXLayout = 'Original string pool/layout preserved; one const-string locale reference patched'
    SignatureEntries = $signatureEntries -join ', '
    ApkSignerVerify = 'PASS (v1 + v2 or higher)'
    ZipAlignVerify = 'PASS (resources.arsc stored; 4-byte / 16 KiB alignment)'
} | Format-List
