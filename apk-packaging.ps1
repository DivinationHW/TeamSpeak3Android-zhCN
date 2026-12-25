# Shared Android APK packaging checks. Dot-source from the release scripts.
function Get-AndroidBuildTool([string]$Name, [string]$BuildToolsDir) {
    if ($BuildToolsDir) {
        foreach ($extension in @('', '.exe', '.bat', '.cmd')) {
            $candidate = Join-Path $BuildToolsDir ($Name + $extension)
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return (Resolve-Path -LiteralPath $candidate).Path }
        }
        throw "Android SDK Build Tools executable '$Name' not found in $BuildToolsDir"
    }
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw "Install Android SDK Build Tools 35+ and pass -BuildToolsDir or add its directory to PATH ($Name missing)." }
    return $command.Source
}

function Test-ApkPackaging([string]$ApkPath, [string]$BuildToolsDir, [string]$ExpectedSignerSha256) {
    $aapt = Get-AndroidBuildTool 'aapt' $BuildToolsDir
    $zipalign = Get-AndroidBuildTool 'zipalign' $BuildToolsDir
    $apksigner = Get-AndroidBuildTool 'apksigner' $BuildToolsDir

    # zipalign only checks stored entries, so check the required compression method separately.
    $listing = @(& $aapt l -v $ApkPath)
    if ($LASTEXITCODE -ne 0) { throw 'aapt APK entry listing failed' }
    $resources = @($listing | Where-Object { $_ -match '\sresources\.arsc\s*$' })
    if ($resources.Count -ne 1 -or $resources[0] -notmatch '^\s*\d+\s+Stored\s+\d+') {
        throw 'resources.arsc must occur exactly once and use ZIP Stored (no compression)'
    }
    & $zipalign -c -P 16 4 $ApkPath
    if ($LASTEXITCODE -ne 0) { throw 'zipalign validation failed' }

    # Use the manifest minSdkVersion; do not override it to hide legacy-device failures.
    $verification = @(& $apksigner verify --verbose --print-certs $ApkPath 2>&1)
    $verifyExitCode = $LASTEXITCODE
    $verification | ForEach-Object { Write-Host $_ }
    $verificationText = $verification -join "`n"
    if ($verifyExitCode -ne 0) { throw "apksigner verification failed ($verifyExitCode)" }
    foreach ($version in @('v1', 'v2')) {
        if ($verificationText -notmatch "(?m)^Verified using $version scheme \([^\r\n]*\): true\s*$") { throw "APK is missing verified $version signature" }
    }
    if ($ExpectedSignerSha256) {
        $expected = ($ExpectedSignerSha256 -replace '[:\s]', '').ToLowerInvariant()
        if ($expected -notmatch '^[0-9a-f]{64}$') { throw 'ExpectedSignerSha256 must be a SHA-256 certificate digest' }
        $signers = [regex]::Matches($verificationText, '(?m)^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})\s*$')
        if ($signers.Count -ne 1 -or $signers[0].Groups[1].Value.ToLowerInvariant() -ne $expected) {
            throw 'Signing certificate differs from the expected release certificate; do not publish as an in-place update.'
        }
    }
}
