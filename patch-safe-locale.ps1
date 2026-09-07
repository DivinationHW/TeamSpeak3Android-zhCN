param(
    [Parameter(Mandatory = $true)]
    [string]$InputApk,
    [Parameter(Mandatory = $true)]
    [string]$OutputDex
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
    $entry = $zip.GetEntry('classes.dex')
    if (-not $entry) { throw 'classes.dex not found' }
    $stream = $entry.Open()
    try {
        $memory = [IO.MemoryStream]::new()
        $stream.CopyTo($memory)
        $dex = $memory.ToArray()
    } finally { $stream.Dispose() }
} finally { $zip.Dispose() }

$stringCount = [BitConverter]::ToUInt32($dex, 0x38)
$stringIdsOffset = [BitConverter]::ToUInt32($dex, 0x3c)
$strings = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
for ($i = 0; $i -lt $stringCount; $i++) {
    $dataOffset = [BitConverter]::ToUInt32($dex, $stringIdsOffset + (4 * $i))
    $position = $dataOffset
    $utf16Length = Read-Uleb $dex ([ref]$position)
    $dataStart = $position
    while ($position -lt $dex.Length -and $dex[$position] -ne 0) { $position++ }
    if ($position -ge $dex.Length) { throw 'Invalid DEX string terminator' }
    $text = [Text.Encoding]::UTF8.GetString($dex, $dataStart, $position - $dataStart)
    $strings[$text] = [pscustomobject]@{ Index = $i; Value = $text }
}

if (-not $strings.ContainsKey('pl')) { throw 'The original language code string pl was not found' }
if (-not $strings.ContainsKey('zh')) { throw 'The original DEX does not contain a reusable zh string' }
$plIndex = [uint32]$strings['pl'].Index
$zhIndex = [uint32]$strings['zh'].Index

# const-string (format 21c) stores a 16-bit string_id index in code_unit + 1.
# The original app has one code reference to the Polish locale code. Require
# exactly one match so an unrelated string reference is never modified.
$hits = [Collections.Generic.List[int]]::new()
for ($offset = 0; $offset -le $dex.Length - 4; $offset++) {
    if ($dex[$offset] -eq 0x1a -and [BitConverter]::ToUInt16($dex, $offset + 2) -eq $plIndex) {
        [void]$hits.Add($offset)
    }
}
if ($hits.Count -ne 1) {
    throw "Expected exactly one const-string reference to pl, found $($hits.Count)"
}

$hit = $hits[0]
$newIndexBytes = [BitConverter]::GetBytes([uint16]$zhIndex)
$dex[$hit + 2] = $newIndexBytes[0]
$dex[$hit + 3] = $newIndexBytes[1]
Write-Host "Patched one locale const-string: pl string_id $plIndex -> zh string_id $zhIndex at 0x$('{0:X8}' -f $hit)"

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
Write-U32 $dex 8 $checksum

$outParent = Split-Path -Parent $OutputDex
if ($outParent -and -not (Test-Path -LiteralPath $outParent)) { New-Item -ItemType Directory -Path $outParent -Force | Out-Null }
[IO.File]::WriteAllBytes([IO.Path]::GetFullPath($OutputDex), $dex)
Write-Host ('DEX checksum: 0x{0:X8}' -f $checksum)
Write-Host "Wrote safe locale-patched DEX: $OutputDex"
