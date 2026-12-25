<#
.SYNOPSIS
  Builds the 32-bit and 64-bit ExifTool Windows packages (ZIP + Inno Setup installer)
  and publishes them as a GitHub release.

.DESCRIPTION
  Folders:
    work\   temporary: downloaded upstream ZIP, unpacked trees, selftest logs. Cleaned up per run.
    dist\   deliverables: package ZIPs, installers, exiftool_latest_version.txt.
  Per architecture: unpack the upstream release, assemble the package, run the bundled
  Perl selftest as a gate, build the ZIP and the installer, then delete the unpacked tree.
  The unpacked tree is kept in work\ if anything fails, so it can be inspected.
  Both architectures are built in parallel (one background job each, output in
  work\build_32.log and work\build_64.log) unless -Sequential is given.

  Publishing uses the GitHub REST API directly (no gh CLI). It needs a fine-grained
  personal access token limited to the one repository, with "Contents: Read and write",
  in the user environment variable EXIFTOOL_RELEASE_TOKEN.

  exiftool_latest_version.txt is only a pointer for a legacy web site, but not in the release

.PARAMETER Repo
  Target repository as owner/name, e.g. "foobar/exiftool-installer". Required unless -NoPublish.

.PARAMETER ZipPath
  Use this upstream source ZIP instead of downloading the latest tag.

.PARAMETER NoPublish
  Build only, never touch GitHub.

.PARAMETER Force
  Replace the assets of an existing release v<version> (the release is not recreated).

.PARAMETER Sequential
  Build the 32-bit package first and then the 64-bit one, instead of both at the same time.
  Useful for debugging, because the output is then not interleaved in the per-architecture logs.
#>
[CmdletBinding()]
param(
    [string]$Repo,
    [string]$ZipPath,
    [switch]$NoPublish,
    [switch]$Force,
    [switch]$Sequential     # build 32-bit, then 64-bit (default: both in parallel)
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$root  = $PSScriptRoot
$work  = Join-Path $root 'work'     # temporary files
$dist  = Join-Path $root 'dist'     # deliverables
$7z    = 'C:\Program Files\7-Zip\7z.exe'
$iscc  = 'C:\Program Files\Inno Setup 7\ISCC.exe'
$etf   = 'exiftool_files'           # hard coded in the exiftool.exe launcher
$api   = 'https://api.github.com'

# we remove files that are only in the GitHub archive, not in exiftool.org download
$githubOnly = @(
    'html\makernote_types.html', 'html\exiftool_pod.pdf', 'html\PhilHarveyInterview.pdf',
    'html\ExifTool.pdf', 'html\models.html', 'html\sample_images.html', 'html\Shift.pdf',
    'html\fix_corrupted_nef.html', 'html\examples.html', 'html\mistakes.html', 'html\dummies.html',
    'MANIFEST', 'pp_build_exe.args', 'perl-Image-ExifTool.spec', 'validate', 'Makefile.PL',
    'build_tag_lookup', 'META.json', 'META.yml'
)

function Invoke-Tool {
    param([string]$Exe, [string[]]$Arguments)
    & $Exe @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed with exit code $LASTEXITCODE" }
}

function Invoke-GitHub {
    param(
        [string]$Method,
        [string]$Uri,
        $Body = $null,
        [string]$InFile = $null
    )
    $p = @{
        Method          = $Method
        Uri             = $Uri
        Headers         = @{ Authorization = "Bearer $script:token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
        UseBasicParsing = $true
    }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json -Compress); $p.ContentType = 'application/json' }
    if ($InFile)         { $p.InFile = $InFile; $p.ContentType = 'application/octet-stream' }
    Invoke-RestMethod @p
}

# returns the release object for a tag, or $null if there is none.
# The tag lookup does not return drafts, so on 404 the release list is searched too.
function Get-Release {
    param([string]$Tag)
    try { return Invoke-GitHub -Method GET -Uri "$api/repos/$Repo/releases/tags/$Tag" }
    catch {
        if (-not ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404)) { throw }
    }
    $list = Invoke-GitHub -Method GET -Uri "$api/repos/$Repo/releases?per_page=30"
    return $list | Where-Object { $_.tag_name -eq $Tag } | Select-Object -First 1
}

# Returns the notes for one version from the upstream Changes file, as Markdown,
# or $null if the section is not found. Reads the file from the ZIP without unpacking.
function Get-UpstreamNotes {
    param([string]$Zip, [string]$Version)
    $text = (& $7z e -so $Zip "exiftool-$Version/Changes" 2>$null) -join "`n"
    $lines = $text -split "`r?`n"
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('- Version ' + [regex]::Escape($Version) + '\s*$')) { $start = $i + 1; break }
    }
    if ($start -lt 0) { return $null }

    $out = @()
    for ($i = $start; $i -lt $lines.Count; $i++) {
        $l = $lines[$i].TrimEnd()
        if ($l -match '^\S.*- Version \d') { break }     # next version header
        if ($l -match '^  - (.*)$')        { $out += "- $($Matches[1])" }
        elseif ($l -match '^    (\S.*)$') { $out += "  $($Matches[1])" }  # continuation line
        else                               { $out += $l }
    }
    $notes = ($out -join "`n").Trim()
    if (-not $notes) { return $null }
    return $notes
}

function Build-Arch {
    param([string]$arch)

    $ident = "$ver`_$arch"                          # e.g. 13.50_64
    $build = Join-Path $work "exiftool-$ident"      # the tree the ISS file packs (SourceDir)
    $tmp   = Join-Path $work "etbtmp_$arch"
    $pkg   = Join-Path $build $etf

    Write-Host "`n=== Building $ident ==="
    Remove-Item $build, $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $tmp | Out-Null
    Invoke-Tool $7z @('x', '-y', $ZipPath, "-o$tmp")

    New-Item -ItemType Directory -Path $build | Out-Null
    Move-Item (Join-Path $tmp "exiftool-$ver") $pkg
    Remove-Item $tmp -Recurse -Force

    foreach ($f in $githubOnly) {
        $p = Join-Path $pkg $f
        if (Test-Path $p) { Remove-Item $p -Force } else { Write-Warning "not in upstream archive: $f" }
    }
    Move-Item (Join-Path $pkg 'windows_exiftool') (Join-Path $pkg 'exiftool.pl')

    # add the Perl runtime and the selftest files (both archives contain exiftool_files\...)
    Invoke-Tool $7z @('x', '-y', (Join-Path $root "perl-5.32.1.1_$arch`_for_ExifTool.zip"), "-o$build")
    Invoke-Tool $7z @('x', '-y', (Join-Path $root 'Perl-5.32.1.1_selftest_files.zip'), "-o$build")

    Copy-Item (Join-Path $root "ExifTool$arch.exe") (Join-Path $build 'ExifTool.exe')
    Copy-Item (Join-Path $root 'readme_windows.txt') $pkg

    # --- selftest gate: runs with the bundled perl, the one that ships ---
    $log  = Join-Path $work "selftest_$arch.log"
    $perl = Join-Path $pkg 'perl.exe'
    Push-Location $pkg
    try {
        $ErrorActionPreference = 'Continue'   # perl writes to stderr; don't let that abort
        $env:HARNESS_OPTIONS = 'j2'           # Test::Harness runs two test files at once (~50 s -> ~35 s)
        & $perl selftest.pl 2>&1 | Tee-Object -FilePath $log | Out-Host
        Remove-Item Env:HARNESS_OPTIONS -ErrorAction SilentlyContinue
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
    } finally { Pop-Location }
    if ($code -ne 0) {
        throw "Selftest FAILED for $ident (exit code $code). Tree kept in '$pkg', log in '$log'."
    }
    Write-Host "Selftest passed ($ident)."

    # --- package ---
    $zipOut = Join-Path $dist "exiftool-$ident.zip"
    Remove-Item $zipOut -Force -ErrorAction SilentlyContinue
    Push-Location $work
    try { Invoke-Tool $7z @('a', $zipOut, ".\exiftool-$ident\*") } finally { Pop-Location }

    # /O overrides the OutputDir in the .iss; the .iss reads its SourceDir from work\
    Invoke-Tool $iscc @((Join-Path $root 'ExifTool.iss'), "/DVersion=$ver", "/DArch=$arch", "/O$dist")
    $installer = Join-Path $dist "ExifTool_install_$ident.exe"
    if (-not (Test-Path $installer)) { throw "Installer not found: $installer" }

    Remove-Item $build -Recurse -Force
    Write-Host "Done: $zipOut"
    Write-Host "Done: $installer"

    [pscustomobject]@{ Arch = $arch; Zip = $zipOut; Installer = $installer }
}

# ---------------------------------------------------------------- main

foreach ($tool in $7z, $iscc) {
    if (-not (Test-Path $tool)) { throw "Required tool not found: $tool" }
}

$script:token = $env:EXIFTOOL_RELEASE_TOKEN
if (-not $NoPublish) {
    if (-not $Repo)  { throw 'Publishing needs -Repo owner/name (or use -NoPublish).' }
    if (-not $token) { throw 'Set the user environment variable EXIFTOOL_RELEASE_TOKEN to a fine-grained token for this repository only (Contents: read and write).' }
}

New-Item -ItemType Directory -Force -Path $work, $dist | Out-Null

if (-not $ZipPath) {
    $tag = (Invoke-RestMethod "$api/repos/exiftool/exiftool/tags?per_page=1")[0].name
    if ($tag -notmatch '^\d+\.\d+$') { throw "Unexpected tag name: $tag" }
    $ZipPath = Join-Path $work "exiftool-$tag.zip"
    if (-not (Test-Path $ZipPath)) {
        Write-Host "Downloading ExifTool $tag ..."
        Invoke-WebRequest "https://github.com/exiftool/exiftool/archive/refs/tags/$tag.zip" -OutFile $ZipPath -UseBasicParsing
    }
}

# the version comes from the directory name inside the upstream archive
$listing = (& $7z l $ZipPath | Out-String)
$m = [regex]::Match($listing, 'exiftool-(\d+\.\d+)[\\/]')
if (-not $m.Success) { throw "No exiftool-x.xx directory found in $ZipPath" }
$ver = $m.Groups[1].Value
Write-Host "Upstream ExifTool version: $ver"

# release body: the upstream notes for this version, if found
$intro = "Windows packages for ExifTool $ver (32 and 64 bit). Upstream: https://exiftool.org/"
$notes = Get-UpstreamNotes -Zip $ZipPath -Version $ver
if ($notes) {
    $releaseBody = "$intro`n`n$notes"
} else {
    Write-Warning "No notes for $ver found in the upstream Changes file; using the standard text."
    $releaseBody = $intro
}

# is the release already there? (read-only check, only when we know the repo)
$existingRelease = $null
if ($Repo -and $token) { $existingRelease = Get-Release "v$ver" }
if ($existingRelease -and -not $NoPublish -and -not $Force) {
    $state = if ($existingRelease.draft) { 'is a draft (publish it on GitHub)' } else { 'exists' }
    Write-Host "Release v$ver $state. Nothing to do (use -Force to replace its assets)."
    exit 0
}

$results  = @()
$failures = @()
if ($Sequential) {
    foreach ($arch in '32', '64') {
        try { $results += Build-Arch $arch }
        catch { $failures += "$arch-bit: $($_.Exception.Message)"; Write-Error $_ -ErrorAction Continue }
    }
} else {
    # both architectures in parallel, one background job (separate process) each.
    # Jobs do not see this script's functions, so their source is passed as text.
    # This code is not for the faint-hearted but reduces build time from 102s to 62s on my system.
    $fnBuild  = "function Build-Arch {`n" + ${function:Build-Arch}.ToString() + "`n}"
    $fnInvoke = "function Invoke-Tool {`n" + ${function:Invoke-Tool}.ToString() + "`n}"
    $jobs = foreach ($arch in '32', '64') {
        Start-Job -Name "build$arch" -ArgumentList $arch, $ver, $ZipPath, $root, $work, $dist, $7z, $iscc, $etf, $githubOnly, $fnBuild, $fnInvoke -ScriptBlock {
            param($arch, $ver, $ZipPath, $root, $work, $dist, $7z, $iscc, $etf, $githubOnly, $fnBuild, $fnInvoke)
            $ErrorActionPreference = 'Stop'
            Invoke-Expression $fnInvoke
            Invoke-Expression $fnBuild
            # transcript keeps everything the build prints, one log per architecture
            Start-Transcript -Path (Join-Path $work "build_$arch.log") -Force | Out-Null
            try { Build-Arch $arch }
            finally { Stop-Transcript | Out-Null }
        }
    }
    $jobs | Wait-Job | Out-Null
    foreach ($j in $jobs) {
        $arch = $j.Name -replace '^build', ''
        if ($j.State -eq 'Completed') {
            $results += @(Receive-Job $j | Where-Object { $_ -is [pscustomobject] })
        } else {
            $failures += "$arch-bit: $($j.ChildJobs[0].JobStateInfo.Reason.Message)"
        }
        Write-Host "`n===== build output $arch-bit (work\build_$arch.log) ====="
        Get-Content (Join-Path $work "build_$arch.log") -ErrorAction SilentlyContinue | Out-Host
        Remove-Job $j
    }
}

if ($failures.Count -gt 0) {
    Write-Host "`nBUILD FAILED - nothing published:"
    $failures | ForEach-Object { Write-Host "  $_" }
    exit 1
}

# for the PmWiki site (not part of the release)
$verFile = Join-Path $dist 'exiftool_latest_version.txt'
Set-Content -Path $verFile -Value $ver -Encoding ASCII

if ($NoPublish) {
    Write-Host "`n-NoPublish: build complete, nothing published."
    exit 0
}

$assets = @()
foreach ($r in $results) { $assets += $r.Zip; $assets += $r.Installer }

if ($existingRelease) {
    # -Force: replace assets with the same name, keep the release itself
    $rel = $existingRelease
    $names = $assets | ForEach-Object { Split-Path -Leaf $_ }
    $old = Invoke-GitHub -Method GET -Uri "$api/repos/$Repo/releases/$($rel.id)/assets"
    foreach ($a in $old) {
        if ($names -contains $a.name) {
            Invoke-GitHub -Method DELETE -Uri "$api/repos/$Repo/releases/assets/$($a.id)"
        }
    }
} else {
    # created as a draft: nothing is public until it is published in the GitHub web UI
    $rel = Invoke-GitHub -Method POST -Uri "$api/repos/$Repo/releases" -Body @{
        tag_name = "v$ver"
        name     = "ExifTool $ver"
        body     = $releaseBody
        draft    = $true
    }
}

$uploadBase = $rel.upload_url -replace '\{.*$', ''
foreach ($f in $assets) {
    $leaf = Split-Path -Leaf $f
    Write-Host "Uploading $leaf"
    Invoke-GitHub -Method POST -Uri ($uploadBase + '?name=' + [uri]::EscapeDataString($leaf)) -InFile $f | Out-Null
}
if ($rel.draft) {
    Write-Host "`nDraft v$ver is ready in $Repo. Review the notes and assets, then publish it here:"
} else {
    Write-Host "`nAssets of v$ver replaced in $Repo (release was already published):"
}
Write-Host "  $($rel.html_url)"
