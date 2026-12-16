# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

<#
.SYNOPSIS
    Fails if a native binary of the Windows build lacks Control Flow Guard.

.DESCRIPTION
    Reads the PE header of every .exe and .dll under -Path and checks the
    IMAGE_DLLCHARACTERISTICS_GUARD_CF bit, which the linker sets for /guard:cf
    and which Windows needs before it enforces any of the checks. ASLR
    (dynamic base, high entropy) and DEP (NX compatible) are checked as well,
    so a build setting that drops them is caught too.

    Everything Hardline builds itself must have all four. A few files come
    prebuilt from upstream and cannot be given CFG in this build; they are
    listed in $prebuiltWithoutCfg with where they come from. They still need
    ASLR and DEP. A new file without CFG fails until it is either fixed or
    added to that list on purpose.

    Plain PE parsing rather than dumpbin, so it runs without a Visual Studio
    developer prompt. ASCII only: Windows PowerShell 5.1 reads a BOM-less
    script as Windows-1252.

.PARAMETER Path
    The build output or staged release directory,
    e.g. build\windows\x64\runner\Release.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tool\check_windows_cfg.ps1 -Path build\windows\x64\runner\Release
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string] $Path
)

$ErrorActionPreference = 'Stop'

# Prebuilt by upstream, shipped as they come. Revisit when one gains CFG
# (the script then says so) or when the source of the file changes.
$prebuiltWithoutCfg = @{
    'flutter_windows.dll' = 'the Flutter engine, prebuilt by Google with the SDK'
    'SDL2.dll'            = 'prebuilt, shipped inside the ogg_opus_player package'
    'sqlite3mc.dll'       = 'prebuilt, downloaded by the sqlite3 package build hook'
}

$IMAGE_DLLCHARACTERISTICS_HIGH_ENTROPY_VA = 0x0020
$IMAGE_DLLCHARACTERISTICS_DYNAMIC_BASE    = 0x0040
$IMAGE_DLLCHARACTERISTICS_NX_COMPAT       = 0x0100
$IMAGE_DLLCHARACTERISTICS_GUARD_CF        = 0x4000

function Get-DllCharacteristics([string] $file) {
    $stream = [System.IO.File]::OpenRead($file)
    try {
        $reader = New-Object System.IO.BinaryReader $stream
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw "$file is not a PE file (no MZ header)." }
        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { throw "$file is not a PE file (no PE signature)." }
        # COFF file header (20 bytes), then the optional header. Its
        # DllCharacteristics field is at offset 70 in both PE32 and PE32+.
        $optionalHeader = $peOffset + 4 + 20
        $stream.Position = $optionalHeader + 70
        return [int] $reader.ReadUInt16()
    } finally {
        $stream.Dispose()
    }
}

if (-not (Test-Path $Path)) {
    Write-Error "No directory at $Path."
    exit 1
}

$root = (Resolve-Path $Path).Path.TrimEnd('\')
$files = @(Get-ChildItem -Path $root -Recurse -File -Include '*.exe', '*.dll')
if ($files.Count -eq 0) {
    Write-Error "No .exe or .dll under $root."
    exit 1
}

$failures = @()
foreach ($file in $files | Sort-Object FullName) {
    $relative = $file.FullName.Substring($root.Length + 1)
    $flags = Get-DllCharacteristics $file.FullName

    $missing = @()
    if (-not ($flags -band $IMAGE_DLLCHARACTERISTICS_DYNAMIC_BASE))    { $missing += 'ASLR' }
    if (-not ($flags -band $IMAGE_DLLCHARACTERISTICS_HIGH_ENTROPY_VA)) { $missing += 'high-entropy ASLR' }
    if (-not ($flags -band $IMAGE_DLLCHARACTERISTICS_NX_COMPAT))       { $missing += 'DEP' }
    $hasCfg = [bool] ($flags -band $IMAGE_DLLCHARACTERISTICS_GUARD_CF)
    $known = $prebuiltWithoutCfg[$file.Name]

    if (-not $hasCfg -and -not $known) { $missing += 'CFG' }

    if ($missing.Count -gt 0) {
        Write-Host ("  FAIL  {0}: no {1}" -f $relative, ($missing -join ', '))
        $failures += $relative
    } elseif (-not $hasCfg) {
        Write-Host ("  --    {0}: no CFG, {1}" -f $relative, $known)
    } elseif ($known) {
        Write-Host ("  ok    {0} (now has CFG: remove it from the list in this script)" -f $relative)
    } else {
        Write-Host ("  ok    {0}" -f $relative)
    }
}

if ($failures.Count -gt 0) {
    Write-Error ("{0} binary file(s) lack CFG, ASLR or DEP. See windows/CMakeLists.txt and .cargo/config.toml." -f $failures.Count)
    exit 1
}
Write-Host ("All {0} binary files have CFG, ASLR and DEP, apart from the prebuilt ones listed." -f $files.Count)
