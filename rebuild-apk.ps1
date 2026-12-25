[CmdletBinding(DefaultParameterSetName = 'Patch')]
param(
    [Parameter(Mandatory = $true)]
    [string]$InputApk,
    [Parameter(Mandatory = $true)]
    [string]$OutputApk,
    [Parameter(Mandatory = $true, ParameterSetName = 'Patch')]
    [string]$PatchedDex,
    [Parameter(Mandatory = $true, ParameterSetName = 'Patch')]
    [string]$ChineseLanguageFile,
    [Parameter(ParameterSetName = 'Patch')]
    [string]$PatchedDex2,
    [Parameter(ParameterSetName = 'Patch')]
    [string]$LanguageAssetName = 'assets/lang/lang_zh.xml',
    [Parameter(ParameterSetName = 'Patch')]
    [switch]$ReplaceExistingLanguageAsset,
    [Parameter(Mandatory = $true, ParameterSetName = 'Repack')]
    [switch]$RepackOnly
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$inputPath = (Resolve-Path $InputApk).Path
$outputPath = [IO.Path]::GetFullPath($OutputApk)
if ([string]::Equals($inputPath, $outputPath, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Output APK must be different from the input APK'
}
$dexBytes = $null
$dex2Bytes = $null
$langBytes = $null
if (-not $RepackOnly) {
    $dexBytes = [IO.File]::ReadAllBytes((Resolve-Path $PatchedDex).Path)
    if ($PatchedDex2) { $dex2Bytes = [IO.File]::ReadAllBytes((Resolve-Path $PatchedDex2).Path) }
    $langBytes = [IO.File]::ReadAllBytes((Resolve-Path $ChineseLanguageFile).Path)
}

$outParent = Split-Path -Parent $outputPath
if ($outParent -and -not (Test-Path -LiteralPath $outParent)) { New-Item -ItemType Directory -Path $outParent -Force | Out-Null }
if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }

$inputZip = [IO.Compression.ZipFile]::OpenRead($inputPath)
$outputZip = [IO.Compression.ZipFile]::Open($outputPath, [IO.Compression.ZipArchiveMode]::Create)
try {
    $replacedLanguageAsset = $false
    foreach ($sourceEntry in $inputZip.Entries) {
        # Strip every previous JAR signer, not just CERT.*; preserve other META-INF metadata.
        if ($sourceEntry.FullName -match '^META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC)|SIG-[^/]+)$') { continue }
        # Android 11+ requires a stored, 4-byte aligned resources.arsc. zipalign performs alignment later.
        $compression = [IO.Compression.CompressionLevel]::Optimal
        if ($sourceEntry.FullName -eq 'resources.arsc' -or $sourceEntry.FullName -match '^lib/[^/]+/[^/]+\.so$') {
            $compression = [IO.Compression.CompressionLevel]::NoCompression
        }
        $targetEntry = $outputZip.CreateEntry($sourceEntry.FullName, $compression)
        $targetStream = $targetEntry.Open()
        try {
            if (-not $RepackOnly -and $sourceEntry.FullName -eq 'classes.dex') {
                $targetStream.Write($dexBytes, 0, $dexBytes.Length)
            } elseif ($sourceEntry.FullName -eq 'classes2.dex' -and $null -ne $dex2Bytes) {
                $targetStream.Write($dex2Bytes, 0, $dex2Bytes.Length)
            } elseif ($ReplaceExistingLanguageAsset -and $sourceEntry.FullName -eq $LanguageAssetName) {
                $targetStream.Write($langBytes, 0, $langBytes.Length)
                $replacedLanguageAsset = $true
            } else {
                $sourceStream = $sourceEntry.Open()
                try { $sourceStream.CopyTo($targetStream) } finally { $sourceStream.Dispose() }
            }
        } finally { $targetStream.Dispose() }
    }
    if (-not $RepackOnly -and -not $replacedLanguageAsset) {
        $langEntry = $outputZip.CreateEntry($LanguageAssetName, [IO.Compression.CompressionLevel]::Optimal)
        $langStream = $langEntry.Open()
        try { $langStream.Write($langBytes, 0, $langBytes.Length) } finally { $langStream.Dispose() }
    }
} finally {
    $outputZip.Dispose()
    $inputZip.Dispose()
}
Write-Host "Rebuilt unsigned APK: $OutputApk"
