param(
    [Parameter(Mandatory = $true)]
    [string]$InputApk,
    [Parameter(Mandatory = $true)]
    [string]$OutputApk,
    [Parameter(Mandatory = $true)]
    [string]$PatchedDex,
    [Parameter(Mandatory = $true)]
    [string]$ChineseLanguageFile,
    [string]$PatchedDex2,
    [string]$LanguageAssetName = 'assets/lang/lang_zh.xml',
    [switch]$ReplaceExistingLanguageAsset
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$inputPath = (Resolve-Path $InputApk).Path
$outputPath = [IO.Path]::GetFullPath($OutputApk)
if ([string]::Equals($inputPath, $outputPath, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Output APK must be different from the input APK'
}
$dexBytes = [IO.File]::ReadAllBytes((Resolve-Path $PatchedDex).Path)
$dex2Bytes = $null
if ($PatchedDex2) { $dex2Bytes = [IO.File]::ReadAllBytes((Resolve-Path $PatchedDex2).Path) }
$langBytes = [IO.File]::ReadAllBytes((Resolve-Path $ChineseLanguageFile).Path)
$excluded = @('META-INF/CERT.SF', 'META-INF/CERT.RSA', 'META-INF/MANIFEST.MF')

$outParent = Split-Path -Parent $outputPath
if ($outParent -and -not (Test-Path -LiteralPath $outParent)) { New-Item -ItemType Directory -Path $outParent -Force | Out-Null }
if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }

$inputZip = [IO.Compression.ZipFile]::OpenRead($inputPath)
$outputZip = [IO.Compression.ZipFile]::Open($outputPath, [IO.Compression.ZipArchiveMode]::Create)
try {
    $replacedLanguageAsset = $false
    foreach ($sourceEntry in $inputZip.Entries) {
        if ($excluded -contains $sourceEntry.FullName) { continue }
        $targetEntry = $outputZip.CreateEntry($sourceEntry.FullName, [IO.Compression.CompressionLevel]::Optimal)
        $targetStream = $targetEntry.Open()
        try {
            if ($sourceEntry.FullName -eq 'classes.dex') {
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
    if (-not $replacedLanguageAsset) {
        $langEntry = $outputZip.CreateEntry($LanguageAssetName, [IO.Compression.CompressionLevel]::Optimal)
        $langStream = $langEntry.Open()
        try { $langStream.Write($langBytes, 0, $langBytes.Length) } finally { $langStream.Dispose() }
    }
} finally {
    $outputZip.Dispose()
    $inputZip.Dispose()
}
Write-Host "Rebuilt unsigned APK: $OutputApk"
