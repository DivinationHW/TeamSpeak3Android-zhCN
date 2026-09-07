param(
    [Parameter(Mandatory = $true)]
    [string]$EnglishFile,
    [Parameter(Mandatory = $true)]
    [string]$ChineseFile
)

$ErrorActionPreference = 'Stop'

function Read-LanguageEntries([string]$Path) {
    $text = Get-Content -Raw -Encoding UTF8 -LiteralPath $Path
    $matches = [regex]::Matches($text, '(?s)<entry>.*?</entry>')
    $entries = @()
    foreach ($match in $matches) {
        $key = [regex]::Match($match.Value, '(?s)<key>(.*?)</key>')
        $value = [regex]::Match($match.Value, '(?s)<value>(.*?)</value>')
        if ($key.Success -and $value.Success) {
            $entries += [pscustomobject]@{
                Key = $key.Groups[1].Value
                Value = $value.Groups[1].Value
            }
        }
    }
    return $entries
}

function Get-Tokens([string]$Value) {
    return @([regex]::Matches($Value, '%\d+(?:\$)?[sdif]') | ForEach-Object Value | Sort-Object)
}

$english = Read-LanguageEntries $EnglishFile
$chinese = Read-LanguageEntries $ChineseFile
$englishByKey = @{}
foreach ($entry in $english) { $englishByKey[$entry.Key] = $entry.Value }

$same = @($chinese | Where-Object { $englishByKey[$_.Key] -eq $_.Value -and $_.Value -match '[A-Za-z]' })
$mojibake = @($chinese | Where-Object { $_.Value -match '�|Ã.|Â.|â.|å.|æ.|ç.|è.|é.|ê.|ë.|ì.|í.|î.|ï.|ð.|ñ.|ò.|ó.|ô.|õ.|ö.|÷.|ø.|ù.|ú.|û.|ü.|ý.|þ.|ÿ.' })
$artifacts = @($chinese | Where-Object { $_.Value -match 'ZZ|\bkeyevent\b|\bDashboard\b|\bTalk Power\b|\bPreset\b|房东|房主|maxfamily|Bugreport|取消推荐|再次挑战|下一頁|清楚|複製|傳送|英 \[|美 \[' })
$tokenMismatches = @()
$htmlMismatches = @()
foreach ($entry in $chinese) {
    $source = $englishByKey[$entry.Key]
    if ($null -eq $source) { continue }
    $sourceTokens = (Get-Tokens $source) -join '|'
    $targetTokens = (Get-Tokens $entry.Value) -join '|'
    if ($sourceTokens -ne $targetTokens) {
        $tokenMismatches += [pscustomobject]@{ Key = $entry.Key; Source = $source; Chinese = $entry.Value }
    }
    $sourceTags = @([regex]::Matches($source, '</?(?:p|strong|br)>') | ForEach-Object Value | Sort-Object)
    $targetTags = @([regex]::Matches($entry.Value, '</?(?:p|strong|br)>') | ForEach-Object Value | Sort-Object)
    if (($sourceTags -join '|') -ne ($targetTags -join '|')) {
        $htmlMismatches += [pscustomobject]@{ Key = $entry.Key; Source = $source; Chinese = $entry.Value }
    }
}

[pscustomobject]@{
    EnglishEntries = $english.Count
    UniqueEnglishKeys = @($english.Key | Sort-Object -Unique).Count
    ChineseEntries = $chinese.Count
    UniqueChineseKeys = @($chinese.Key | Sort-Object -Unique).Count
    ExactEnglishValues = $same.Count
    MojibakeValues = $mojibake.Count
    ArtifactValues = $artifacts.Count
    PlaceholderMismatches = $tokenMismatches.Count
    HtmlTagMismatches = $htmlMismatches.Count
} | Format-List

if ($same.Count) { Write-Output '--- exact English values ---'; $same | Format-Table -Wrap -AutoSize }
if ($mojibake.Count) { Write-Output '--- mojibake values ---'; $mojibake | Format-Table -Wrap -AutoSize }
if ($artifacts.Count) { Write-Output '--- suspected translation artifacts ---'; $artifacts | Format-Table -Wrap -AutoSize }
if ($tokenMismatches.Count) { Write-Output '--- placeholder mismatches ---'; $tokenMismatches | Format-Table -Wrap -AutoSize }
if ($htmlMismatches.Count) { Write-Output '--- HTML tag mismatches ---'; $htmlMismatches | Format-Table -Wrap -AutoSize }

if ($english.Count -ne $chinese.Count -or @($chinese.Key | Sort-Object -Unique).Count -ne @($english.Key | Sort-Object -Unique).Count -or $tokenMismatches.Count -or $htmlMismatches.Count -or $mojibake.Count -or $artifacts.Count) {
    exit 2
}
