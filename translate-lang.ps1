param(
    [Parameter(Mandatory = $true)]
    [string]$InputFile,
    [Parameter(Mandatory = $true)]
    [string]$OutputFile,
    [string]$CacheFile = '.\translation-cache.json',
    [int]$Limit = 0,
    [int]$DelayMs = 180,
    [int]$ThrottleLimit = 8
)

$ErrorActionPreference = 'Stop'

function Escape-Xml([string]$Value) {
    # The Android client reads this file with a regex rather than an XML
    # parser, so HTML/XML entities would be shown literally in the UI.
    return [System.Net.WebUtility]::HtmlDecode($Value)
}

function Get-Translation([string]$Value) {
    $plain = [System.Net.WebUtility]::HtmlDecode($Value)
    if ([string]::IsNullOrWhiteSpace($plain)) { return $plain }

    # Keep protocol/UI formatting intact while translating the human text.
    $tokens = @{}
    $masked = $plain
    $patterns = @(
        '%\d+\$[a-zA-Z]',
        'https?://[^\s]+|www\.[^\s]+',
        '\\[nrt,]'
    )
    $tokenIndex = 0
    foreach ($pattern in $patterns) {
        foreach ($match in [regex]::Matches($masked, $pattern)) {
            $token = "ZZTOKEN$tokenIndexZZ"
            $tokens[$token] = $match.Value
            $masked = $masked.Replace($match.Value, $token)
            $tokenIndex++
        }
    }

    # Identifiers, protocol constants, and already-translated values need no request.
    if ($masked -notmatch '[A-Za-z]' -or
        $masked -match '^(AGC|BT|CPU|DNS|FTP|HTTP|HTTPS|ID|IP|Java|NONE|PTT|TCP|UDP|URL|XML|openSL)$') {
        return $plain
    }
    if ($masked.Length -gt 480) {
        return $plain
    }

    $url = 'https://api.mymemory.translated.net/get?q=' +
        [uri]::EscapeDataString($masked) + '&langpair=en|zh-CN'
    $translated = $null
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 20 -UserAgent 'Mozilla/5.0'
            $translated = ((ConvertFrom-Json $response.Content).responseData.translatedText)
            if ($translated) { break }
        } catch {
            if ($attempt -eq 4) { return $plain }
            Start-Sleep -Seconds ([math]::Min(20, [math]::Pow(2, $attempt)))
        }
    }
    if (-not $translated) { return $plain }
    $translated = [System.Net.WebUtility]::HtmlDecode([string]$translated)
    foreach ($token in $tokens.Keys) {
        $translated = $translated.Replace($token, $tokens[$token])
    }
    return $translated
}

$cache = @{}
if (Test-Path -LiteralPath $CacheFile) {
    try {
        $cachedObject = Get-Content -Raw -Encoding UTF8 -LiteralPath $CacheFile | ConvertFrom-Json
        foreach ($property in $cachedObject.PSObject.Properties) {
            $cache[$property.Name] = [string]$property.Value
        }
    } catch {
        Write-Warning "Ignoring unreadable translation cache: $CacheFile"
    }
}

$xml = Get-Content -Raw -Encoding UTF8 -LiteralPath $InputFile
$matches = [regex]::Matches($xml, '(?s)<value>(.*?)</value>')
$allValues = [System.Collections.Generic.List[string]]::new()
$seen = @{}
foreach ($match in $matches) {
    $plain = [System.Net.WebUtility]::HtmlDecode($match.Groups[1].Value)
    if (-not $seen.ContainsKey($plain)) {
        $seen[$plain] = $true
        $allValues.Add($plain)
    }
}

$toTranslate = @($allValues | Where-Object { -not $cache.ContainsKey($_) })
if ($Limit -gt 0) { $toTranslate = @($toTranslate | Select-Object -First $Limit) }
Write-Host "Preparing $($matches.Count) entries; $($toTranslate.Count) new values to translate with throttle $ThrottleLimit..."

# Run requests concurrently. The service is slow per request, while a small
# throttle keeps the total run time practical without flooding the endpoint.
$newPairs = @($toTranslate | ForEach-Object -Parallel {
    $plain = $_
    $masked = $plain
    $tokens = @{}
    $patterns = @('%\d+\$[a-zA-Z]', 'https?://[^\s]+|www\.[^\s]+', '\\[nrt,]')
    $tokenIndex = 0
    foreach ($pattern in $patterns) {
        foreach ($match in [regex]::Matches($masked, $pattern)) {
            $token = "ZZTOKEN$tokenIndex`ZZ"
            $tokens[$token] = $match.Value
            $masked = $masked.Replace($match.Value, $token)
            $tokenIndex++
        }
    }
    $translated = $plain
    if ($masked -match '[A-Za-z]' -and
        $masked -notmatch '^(AGC|BT|CPU|DNS|FTP|HTTP|HTTPS|ID|IP|Java|NONE|PTT|TCP|UDP|URL|XML|openSL)$' -and
        $masked.Length -le 480) {
        $url = 'https://api.mymemory.translated.net/get?q=' +
            [uri]::EscapeDataString($masked) + '&langpair=en|zh-CN'
        for ($attempt = 1; $attempt -le 4; $attempt++) {
            try {
                $response = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 20 -UserAgent 'Mozilla/5.0'
                $candidate = ((ConvertFrom-Json $response.Content).responseData.translatedText)
                if ($candidate) {
                    $translated = [System.Net.WebUtility]::HtmlDecode([string]$candidate)
                    break
                }
            } catch {
                if ($attempt -lt 4) { Start-Sleep -Seconds ([math]::Min(20, [math]::Pow(2, $attempt))) }
            }
        }
        foreach ($token in $tokens.Keys) { $translated = $translated.Replace($token, $tokens[$token]) }
    }
    if ($using:DelayMs -gt 0) { Start-Sleep -Milliseconds $using:DelayMs }
    [pscustomobject]@{ Plain = $plain; Translated = $translated }
} -ThrottleLimit $ThrottleLimit)

foreach ($pair in $newPairs) { $cache[$pair.Plain] = $pair.Translated }

$builder = New-Object Text.StringBuilder
$lastIndex = 0
foreach ($match in $matches) {
    [void]$builder.Append($xml.Substring($lastIndex, $match.Index - $lastIndex))
    $plain = [System.Net.WebUtility]::HtmlDecode($match.Groups[1].Value)
    $translated = if ($cache.ContainsKey($plain)) { $cache[$plain] } else { $plain }
    [void]$builder.Append('<value>' + (Escape-Xml $translated) + '</value>')
    $lastIndex = $match.Index + $match.Length
}
[void]$builder.Append($xml.Substring($lastIndex))
$result = $builder.ToString()

# Repair the few cases where a public MT engine drops a format token or
# damages a protocol URL/list separator. These values are runtime-sensitive.
$result = $result.Replace('<value>你想删除</value>', '<value>是否要删除 %1$s？</value>')
$result = $result.Replace('<value>使用联系人\,否则允许，使用联系人\,否则拒绝，拒绝所有人</value>', '<value>使用联系人\,否则允许,使用联系人\,否则拒绝,拒绝所有人</value>')
$brokenShare = '<value>您受邀加入%1$s ！ \nZTOKEN7ZZZTS3server://%2$s? password = %3$s\n\nZhttp://www.teamspeak.com/invite/ZZTOKEN1ZZ/?password=ZZTOKEN2ZZ\n\nYou可以在http://www.teamspeak.com/上免费下载TeamSpeak 3</value>'
$fixedShare = '<value>您受邀加入 %1$s！\n\nts3server://%2$s?password=%3$s\n\nhttp://www.teamspeak.com/invite/%2$s/?password=%3$s\n\n您可以从 http://www.teamspeak.com/ 免费下载 TeamSpeak 3</value>'
$result = $result.Replace($brokenShare, $fixedShare)
$result = $result.Replace('<lng>English</lng>', '<lng>Simplified Chinese</lng>')
$result = $result.Replace('<translator>TeamSpeak Systems GmbH</translator>', '<translator>简体中文（基于 TeamSpeak Android 3.4.9）</translator>')
$parent = Split-Path -Parent $OutputFile
if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
}
$outputFullPath = [System.IO.Path]::GetFullPath($OutputFile)
[System.IO.File]::WriteAllText($outputFullPath, $result, (New-Object Text.UTF8Encoding($false)))
$cache | ConvertTo-Json -Depth 2 | Set-Content -Encoding UTF8 -LiteralPath $CacheFile
Write-Host "Wrote $($matches.Count) entries to $OutputFile ($($newPairs.Count) new translations)."
