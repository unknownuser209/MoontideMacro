# Builds dist\MoontideMacro-v<version>.zip from the tracked program files.
# Run from anywhere:  powershell -NoProfile -File tools\make_release.ps1
# It only writes under dist\ : it does NOT push, tag or publish anything.
# The version is Brand.Version in the COMMITTED lib\Brand.ahk (bump and commit it before building).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# Read from HEAD, the commit the zip packs (git archive below). Bug hunt
# 2026-11-27: the working copy's version named the zip, so a bump not yet
# committed (the pre-commit hook runs 30+ min) gave a v<new> zip holding the
# old Brand.Version, and the updater offered it again after every install.
$brand = (git show HEAD:lib/Brand.ahk) -join "`n"
if ($LASTEXITCODE -ne 0) { throw 'git show HEAD:lib/Brand.ahk failed' }
if ($brand -notmatch 'static Version := "([^"]+)"') { throw 'Brand.Version not found in lib\Brand.ahk (HEAD)' }
$version = $Matches[1]
$work = Get-Content -Raw (Join-Path $root 'lib\Brand.ahk')
if (($work -match 'static Version := "([^"]+)"') -and ($Matches[1] -ne $version)) {
    throw "lib\Brand.ahk says $($Matches[1]) but HEAD has $($version): commit the version bump first"
}

# Never shipped: settings, per-user state, logs, dev tooling, tests and docs.
# The tracked data defaults ARE shipped (routes recorded with VIP, the empty
# calibration + the 2560x1440 preset, default quests / merchants / potions /
# biomes): a fresh install needs them, and the updater never overwrites a
# user's own copy (Updater.Protected).
$exclude = @(
    '^settings\.ini$', '^logs/', '^exports/', '^imported/', '^backup/', '^dist/', '^update_tmp/',
    '^\.harness/', '^\.claude/', '^\.superpowers/', '^tests/', '^docs/', '^private/',
    # the owner's Discord bot and dev-only helpers (publish.sh drops them from the public repo too)
    '^discord_bot/', '^dev/',
    # Discord Control: a separate file on the GitHub release (players drop it in plugins\)
    '^addons/',
    '^\.gitattributes$', '^\.gitignore$',
    # only the plugins readme and example ship: never a player's plugins or plugins/.loaded
    '^plugins/(?!README\.txt$|example_plugin\.ahk\.txt$)',
    '^data/auras_had\.txt$', '^data/[^/]*state[^/]*\.json$',
    '^data/(potion_usage\.json|last_biome\.txt|minions_routes\.json|auras_learnt\.json|aura_hints\.json)$',
    '^data/(stats\.json|summary_last\.txt|schedule_state\.txt|update_skip\.txt|whatsnew\.json)$'
)

# file names as they are (2026-11-30: the Ado song pictures have Japanese
# names; git quoted them with octal escapes and Test-Path threw "Illegal characters")
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$files = @(git -c core.quotepath=off ls-files) | Where-Object {
    $f = $_
    -not ($exclude | Where-Object { $f -match $_ })
}
if ($files -notcontains 'Vesper.ahk') { throw 'Vesper.ahk is not tracked; refusing to build' }

# Build from the COMMITTED files (git archive HEAD), never the working copy:
# the owner's local settings / data edits must not leak into a release.
$src = Join-Path ([System.IO.Path]::GetTempPath()) ("moontide_release_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $src | Out-Null
# a zip, not a tar: Windows tar.exe read the Japanese file names (UTF-8) in
# the OEM code page and the song pictures went missing (2026-11-30)
$headZip = Join-Path ([System.IO.Path]::GetTempPath()) ("moontide_head_" + [guid]::NewGuid().ToString('N') + ".zip")
git archive --format=zip -o $headZip HEAD
if ($LASTEXITCODE -ne 0) { throw 'git archive failed' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($headZip, $src)
Remove-Item $headZip

# What is not released (private\, the owner's file plugins) comes out, as in the public repo
# (tools\strip_private.py); only files still there are packed.
& python -I (Join-Path $root 'tools\strip_private.py') $src
if ($LASTEXITCODE -ne 0) { throw 'strip_private.py failed' }
$files = @($files | Where-Object { Test-Path -LiteralPath (Join-Path $src $_) })

$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist "MoontideMacro-v$version.zip"
if (Test-Path $zip) { Remove-Item $zip }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$arc = [System.IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    foreach ($f in $files) {
        # forward slashes inside the zip, files at the zip root (Vesper.ahk on top)
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $arc, (Join-Path $src $f), $f, [System.IO.Compression.CompressionLevel]::Optimal)
    }
    # MoontideMacro.exe: AutoHotkey v2 itself (signed by its authors), renamed
    # so it runs MoontideMacro.ahk next to it: players install nothing. Its
    # license ships beside it.
    $ahk = Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'
    $lic = Join-Path $env:ProgramFiles 'AutoHotkey\license.txt'
    if (-not (Test-Path $ahk)) { throw "AutoHotkey v2 not found at $ahk (needed for MoontideMacro.exe)" }
    if ($files -notcontains 'MoontideMacro.ahk') { throw 'MoontideMacro.ahk is not tracked; refusing to build' }
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $arc, $ahk, 'MoontideMacro.exe', [System.IO.Compression.CompressionLevel]::Optimal)
    if (-not (Test-Path $lic)) { throw "AutoHotkey's license.txt not found at $lic (it must ship with MoontideMacro.exe)" }
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $arc, $lic, 'AutoHotkey license.txt', [System.IO.Compression.CompressionLevel]::Optimal)
} finally {
    $arc.Dispose()
    Remove-Item -Recurse -Force $src -ErrorAction SilentlyContinue
}

Write-Host "Version : $version"
Write-Host "Files   : $($files.Count)"
Write-Host "Zip     : $zip"
Write-Host "Next    : create a GitHub release tagged v$version and attach this zip (nothing was published)."
