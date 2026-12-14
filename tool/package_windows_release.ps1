# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

<#
.SYNOPSIS
    Stages a complete, legally shippable Windows release directory.

.DESCRIPTION
    A Flutter Windows application is a directory, not a file. Publishing only
    hardline.exe produces a download that cannot start, because the engine DLL,
    the plugin DLLs and data\ (which carries icudtl.dat and the compiled Dart)
    all live beside it. This script copies the whole build output and adds the
    documents a release is required to carry:

      LICENSE                 the AGPL text
      THIRD_PARTY_NOTICES.md  every dependency and its own licence
      PRIVACY.md              what is stored and what is sent
      SOURCE.md               how to get the source for THIS binary
      README.txt              a short orientation for whoever unzips it

    SOURCE.md is copied with its version, tag and commit placeholders filled
    in, so the recipient of a binary can reach the exact commit it was built
    from. The script fails if any placeholder survives.

.PARAMETER Version
    Marketing version, e.g. 0.1.0 or 1.0.0-beta.1. Must match pubspec.yaml.

.PARAMETER Tag
    Git tag for this release, e.g. v0.1.0.

.PARAMETER SkipBuildCheck
    Package whatever is already in the build directory instead of insisting it
    was produced from a clean tree. For local dry runs only.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tool\package_windows_release.ps1 -Version 0.1.0 -Tag v0.1.0
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string] $Version,
    [Parameter(Mandatory = $true)] [string] $Tag,
    [switch] $SkipBuildCheck,
    [switch] $SkipInstaller
)

$ErrorActionPreference = 'Stop'

function Fail($message) {
    Write-Error $message
    exit 1
}

# ── Locate the repository root ───────────────────────────────────────────
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not (Test-Path 'pubspec.yaml')) {
    Fail 'pubspec.yaml not found. Run this from inside the repository.'
}

# ── Sanity: the version must be the one that was built ───────────────────
$pubspecVersion = (Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
$pubspecMarketing = $pubspecVersion.Split('+')[0]
if ($pubspecMarketing -ne $Version) {
    Fail "pubspec.yaml says $pubspecMarketing but -Version is $Version. They must match."
}

# SemVer, optionally with a pre-release suffix such as 1.0.0-beta.1. The
# installer's own version resource (VersionInfoVersion) accepts only dotted
# numbers, so it gets the numeric part; file names and the displayed version
# keep the suffix, which is what the in-app updater looks for. Caught here
# rather than by Inno, which fails after the whole build and stage have run.
if ($Version -notmatch '^\d+(\.\d+){1,3}(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?$') {
    Fail ("Version '$Version' is not a version Hardline can release: dotted " +
          'numbers, optionally followed by a pre-release suffix such as -beta.1.')
}
$numericVersion = $Version.Split('-')[0]

# ── Sanity: the tree the binary came from ────────────────────────────────
if (-not $SkipBuildCheck) {
    # write_build_info.dart runs immediately before the build and rewrites
    # lib/core/build_info.dart, which is tracked so that a fresh clone compiles
    # without running the tool first. The documented procedure therefore always
    # arrives here with that one file modified. Anything else dirty means the
    # binary does not correspond to a commit, which is the failure worth
    # catching.
    $dirty = @(& git status --porcelain -- . ':(exclude)lib/core/build_info.dart')
    if ($dirty.Count -gt 0) {
        Fail "Working tree is not clean:`r`n$($dirty -join "`r`n")`r`nRelease from a tagged, clean checkout, or pass -SkipBuildCheck for a dry run."
    }
    $headTag = & git describe --tags --exact-match HEAD 2>$null
    if ($LASTEXITCODE -ne 0 -or $headTag -ne $Tag) {
        Fail "HEAD is not tagged $Tag. Tag the commit you are releasing first."
    }
}

# Every text file this script reads is UTF-8 without a byte-order mark, and
# is read with this encoding explicitly. Windows PowerShell 5.1, which the
# release is packaged with, otherwise decodes a BOM-less file as the ANSI code
# page (Windows-1252), so each em dash in SOURCE.md came out as "â€”" in the
# 0.4.0 and 0.5.0 archives. Strict, so a file that is not valid UTF-8 stops
# the release instead of being shipped with replacement characters.
$utf8Strict = New-Object System.Text.UTF8Encoding $false, $true

$commit = (& git rev-parse HEAD).Trim()
if (-not $commit) { Fail 'Could not read the current commit.' }

# The About screen names the commit and tag it was stamped with, and that stamp
# is what a user follows back to the source. Checking it here is stronger than
# "is the tree clean": it catches a binary built before the tag was moved into
# place, or one left over from an earlier version entirely.
if (-not $SkipBuildCheck) {
    $stamp = [System.IO.File]::ReadAllText((Join-Path $root 'lib/core/build_info.dart'), $utf8Strict)
    $stampCommit = [regex]::Match($stamp, "buildCommit = '([^']*)'").Groups[1].Value
    $stampTag = [regex]::Match($stamp, "buildTag = '([^']*)'").Groups[1].Value
    if ($stampCommit -ne $commit) {
        Fail "build_info.dart names commit '$stampCommit' but HEAD is '$commit'. The binary would send users to the wrong source. Run: dart run tool/write_build_info.dart, then rebuild."
    }
    if ($stampTag -ne $Tag) {
        Fail "build_info.dart names tag '$stampTag' but this release is '$Tag'. Run: dart run tool/write_build_info.dart, then rebuild."
    }
}

# ── Inputs ───────────────────────────────────────────────────────────────
$buildDir = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path $buildDir)) {
    Fail "No build output at $buildDir. Run: flutter build windows --release"
}
if (-not (Test-Path (Join-Path $buildDir 'hardline.exe'))) {
    Fail "hardline.exe not found in $buildDir. Did the build succeed?"
}
if (-not (Test-Path (Join-Path $buildDir 'data'))) {
    Fail "data\ not found in $buildDir. The build output is incomplete."
}

foreach ($doc in @('LICENSE', 'THIRD_PARTY_NOTICES.md', 'PRIVACY.md', 'SOURCE.md')) {
    if (-not (Test-Path (Join-Path $root $doc))) {
        Fail "$doc is missing from the repository root. A release must carry it."
    }
}

# ── Verify the notices are current before shipping them ──────────────────
& dart run tool/generate_third_party_notices.dart --check
if ($LASTEXITCODE -ne 0) {
    Fail 'THIRD_PARTY_NOTICES.md is out of date with pubspec.lock.'
}

# ── Stage ────────────────────────────────────────────────────────────────
$name = "hardline-$Version-windows"
$dist = Join-Path $root 'dist'
$stage = Join-Path $dist $name

if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Write-Host "Copying the complete Windows runtime..."
Copy-Item -Path (Join-Path $buildDir '*') -Destination $stage -Recurse -Force

Write-Host "Adding release documents..."
Copy-Item (Join-Path $root 'LICENSE') $stage
Copy-Item (Join-Path $root 'THIRD_PARTY_NOTICES.md') $stage
Copy-Item (Join-Path $root 'PRIVACY.md') $stage

# Written without a byte-order mark. Windows PowerShell 5.1's `-Encoding utf8`
# emits one, and a BOM at the top of a text file a recipient may pipe through
# other tools is an avoidable surprise.
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

# SOURCE.md, with the placeholders resolved.
$source = [System.IO.File]::ReadAllText((Join-Path $root 'SOURCE.md'), $utf8Strict)
$source = $source.Replace('VERSION_PLACEHOLDER', $Version)
$source = $source.Replace('TAG_PLACEHOLDER', $Tag)
$source = $source.Replace('COMMIT_PLACEHOLDER', $commit)
[System.IO.File]::WriteAllText((Join-Path $stage 'SOURCE.md'), $source, $utf8NoBom)

# -cmatch, not -match: PowerShell's default comparison is case-insensitive, and
# the word "placeholder" appears in ordinary prose. Only the upper-case token
# form is the failure being guarded against.
if ($source -cmatch '_PLACEHOLDER') {
    Fail 'A placeholder survived in SOURCE.md. Do not publish this package.'
}

# "â€" is what any UTF-8 punctuation from U+2000 to U+20FF (dashes, quotes,
# ellipsis) turns into when its bytes are decoded as Windows-1252. It never
# occurs in the real text, so finding it means the file was misread again.
if ($source.Contains([string][char]0x00E2 + [char]0x20AC)) {
    # The message stays ASCII: this script has no BOM either, so 5.1 would
    # garble any non-ASCII literal in it.
    Fail 'SOURCE.md was decoded with the wrong encoding (mojibake U+00E2 U+20AC found). Do not publish this package.'
}

$readme = @"
Hardline $Version
An independent desktop client for the Matrix protocol.

Run hardline.exe from this folder. Keep the folder together: the DLLs and the
data\ directory beside the executable are part of the application, and it will
not start without them.

Copyright (C) 2026 Mein1337
Licensed under the GNU Affero General Public License, version 3 or later.
This program comes with ABSOLUTELY NO WARRANTY.

  LICENSE                 the full licence text
  THIRD_PARTY_NOTICES.md  the components this is built from, and their licences
  PRIVACY.md              what is stored locally, and what is sent where
  SOURCE.md               how to obtain the source code for THIS build

Source for this exact build:
  https://github.com/tMein1337/hardline/tree/$commit

Release page:
  https://github.com/tMein1337/hardline/releases/tag/$Tag

Hardline is not affiliated with, endorsed by, or sponsored by The Matrix.org
Foundation C.I.C. or by Google LLC.
"@
[System.IO.File]::WriteAllText((Join-Path $stage 'README.txt'), $readme, $utf8NoBom)

# ── Archive ──────────────────────────────────────────────────────────────
$zip = Join-Path $dist "$name.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Write-Host "Compressing..."
# Built entry by entry rather than with Compress-Archive, which on Windows
# PowerShell 5.1 writes Windows path separators into the entry names. The ZIP
# specification (APPNOTE 4.4.17.1) requires forward slashes; an archive using
# backslashes unpacks on Linux and macOS as a heap of files with backslashes
# in their names rather than as a directory tree.
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    $stageRoot = (Resolve-Path $stage).Path.TrimEnd('\')
    $prefix = Split-Path $stageRoot -Leaf
    foreach ($file in Get-ChildItem -Path $stageRoot -Recurse -File) {
        $relative = $file.FullName.Substring($stageRoot.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, $file.FullName, "$prefix/$relative",
            [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally {
    $archive.Dispose()
}

# ── Installer ────────────────────────────────────────────────────────────
# Built from the same staged directory as the archive, so the two downloads
# cannot drift apart: whatever was verified above is what both contain.
$setup = $null
if (-not $SkipInstaller) {
    $iscc = @(
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1

    if (-not $iscc) {
        Fail ('Inno Setup 6 not found. Install it from https://jrsoftware.org/isdl.php, ' +
              'or pass -SkipInstaller to produce only the portable archive.')
    }

    # ArchitecturesAllowed=x64compatible in hardline.iss needs 6.3 or newer.
    # An older ISCC fails with a message about an unrecognised value, which
    # reads like a mistake in the script rather than an out-of-date toolchain.
    #
    # The version cannot be read off ISCC.exe. It ships with no version
    # resource at all -- 6.7.3 reports 0.0.0.0 for ProductVersion, FileVersion
    # and both Raw variants -- so a numeric comparison against it parses 0.0
    # and aborts the release claiming the toolchain is too old on an install
    # that is current. The uninstall entry Inno Setup writes for itself does
    # carry the real version, so that is the fallback.
    #
    # Unresolvable is not the same as too old. When neither source answers,
    # warn and continue: ISCC's own error is then what surfaces, which is the
    # situation this guard exists to make legible. It was never the thing
    # keeping a bad build from shipping.
    $isccVersion = (Get-Item $iscc).VersionInfo.ProductVersion
    if ([string]::IsNullOrWhiteSpace($isccVersion) -or $isccVersion -eq '0.0.0.0') {
        $isccVersion = $null
        $uninstallKeys = @(
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
        )
        foreach ($key in $uninstallKeys) {
            if (-not (Test-Path $key)) { continue }
            try {
                $found = Get-ChildItem $key | ForEach-Object {
                    $entry = Get-ItemProperty $_.PSPath
                    if ($entry.DisplayName -like 'Inno Setup*') { $entry.DisplayVersion }
                } | Where-Object { $_ } | Select-Object -First 1
            } catch {
                $found = $null
            }
            if ($found) { $isccVersion = $found; break }
        }
    }

    if (-not $isccVersion) {
        Write-Warning ('Could not determine the Inno Setup version. If the build fails on ' +
                       'ArchitecturesAllowed, the installed Inno Setup is older than 6.3.')
    } elseif ($isccVersion -match '^(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        if ($major -lt 6 -or ($major -eq 6 -and $minor -lt 3)) {
            Fail ("Inno Setup $isccVersion is too old. hardline.iss uses " +
                  'ArchitecturesAllowed=x64compatible, which needs 6.3 or later.')
        }
    }

    Write-Host 'Building the installer...'
    & $iscc /Q "/DMyAppVersion=$Version" "/DMyAppNumericVersion=$numericVersion" "/DRepoRoot=$root" "/DStageDir=$stage" `
        "/DOutputDir=$dist" (Join-Path $root 'tool\hardline.iss')
    if ($LASTEXITCODE -ne 0) { Fail 'Inno Setup failed to build the installer.' }

    $setup = Join-Path $dist "hardline-$Version-windows-setup.exe"
    if (-not (Test-Path $setup)) {
        Fail "Inno Setup reported success but $setup was not produced."
    }
}

# ── Checksums ────────────────────────────────────────────────────────────
$sums = Join-Path $dist 'SHA256SUMS.txt'
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
$exeHash = (Get-FileHash (Join-Path $stage 'hardline.exe') -Algorithm SHA256).Hash.ToLower()
$sumLines = @(
    "$hash  $name.zip",
    "$exeHash  $name/hardline.exe"
)
if ($setup) {
    $setupHash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
    $sumLines += "$setupHash  $(Split-Path $setup -Leaf)"
}
[System.IO.File]::WriteAllLines($sums, $sumLines, $utf8NoBom)

Write-Host ''
Write-Host "Staged:    $stage"
Write-Host "Archive:   $zip"
if ($setup) { Write-Host "Installer: $setup" }
Write-Host "Checksums: $sums"
Write-Host ''
Write-Host "  $name.zip"
Write-Host "  SHA-256: $hash"
Write-Host ''
Write-Host 'Still to do by hand:'
Write-Host '  1. Authenticode-sign and timestamp hardline.exe, the archive and'
Write-Host '     the installer - an unsigned installer draws a harsher SmartScreen'
Write-Host '     warning than an unsigned application does.'
Write-Host '  2. Re-run the checksums after signing - signing changes the file.'
Write-Host '  3. Attach the source archive to the same release page, with a'
Write-Host '     "Source code for this release" link beside the binary.'
Write-Host '  4. Test the archive on a clean Windows machine.'
