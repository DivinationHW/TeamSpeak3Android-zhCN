[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string]$InputApk,
    [Parameter(Mandatory = $true)] [string]$OutputApk,
    [Parameter(Mandatory = $true)] [string]$Keystore,
    [Parameter(Mandatory = $true)] [string]$KeyAlias,
    [string]$BuildToolsDir,
    [string]$ExpectedSignerSha256
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'apk-packaging.ps1')
$inputPath = (Resolve-Path -LiteralPath $InputApk).Path
$keyPath = (Resolve-Path -LiteralPath $Keystore).Path
$outputPath = [IO.Path]::GetFullPath($OutputApk)
if ([string]::Equals($inputPath, $outputPath, [StringComparison]::OrdinalIgnoreCase)) { throw 'Output APK must differ from input APK' }
if ([string]::Equals($keyPath, $outputPath, [StringComparison]::OrdinalIgnoreCase)) { throw 'Output APK must not overwrite the signing keystore' }
$zipalign = Get-AndroidBuildTool 'zipalign' $BuildToolsDir
$apksigner = Get-AndroidBuildTool 'apksigner' $BuildToolsDir
$parent = Split-Path -Parent $outputPath
New-Item -ItemType Directory -Path $parent -Force | Out-Null
$tempDir = Join-Path $parent ('.sign-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir | Out-Null
try {
    $aligned = Join-Path $tempDir 'aligned.apk'
    $signed = Join-Path $tempDir 'signed.apk'
    & $zipalign -P 16 -f 4 $inputPath $aligned
    if ($LASTEXITCODE -ne 0) { throw 'zipalign failed' }

    $signArgs = @('sign', '--ks', $keyPath, '--ks-key-alias', $KeyAlias,
        '--v1-signing-enabled', 'true', '--v2-signing-enabled', 'true',
        '--v3-signing-enabled', 'true', '--v4-signing-enabled', 'false')
    # Prefer interactive prompts. For automation, keep passwords in environment variables, not in argv or source control.
    if (Test-Path Env:APK_KEYSTORE_PASSWORD) { $signArgs += @('--ks-pass', 'env:APK_KEYSTORE_PASSWORD') }
    if (Test-Path Env:APK_KEY_PASSWORD) { $signArgs += @('--key-pass', 'env:APK_KEY_PASSWORD') }
    $signArgs += @('--out', $signed, $aligned)
    & $apksigner @signArgs
    if ($LASTEXITCODE -ne 0) { throw 'apksigner signing failed' }
    Test-ApkPackaging $signed $BuildToolsDir $ExpectedSignerSha256
    Move-Item -LiteralPath $signed -Destination $outputPath -Force
    Write-Host "Signed and verified APK: $outputPath"
    Get-FileHash -Algorithm SHA256 -LiteralPath $outputPath
} finally {
    Remove-Item -LiteralPath $tempDir -Recurse -Force
}
