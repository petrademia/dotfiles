# Windows Java package set via Scoop.
# Usage: irm https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/java-windows.ps1 | iex

$ErrorActionPreference = 'Continue'

if (!(Get-Command scoop -ErrorAction SilentlyContinue)) {
    Write-Host "Installing Scoop..." -ForegroundColor Yellow
    irm get.scoop.sh | iex
}

# Ignore global insteadOf (HTTPS -> SSH) so Scoop can clone public GitHub buckets.
$prevGitConfig = $env:GIT_CONFIG_GLOBAL
$emptyGitConfig = Join-Path $env:TEMP "dotfiles-empty.gitconfig"
if (!(Test-Path $emptyGitConfig)) { New-Item -ItemType File -Path $emptyGitConfig -Force | Out-Null }
$env:GIT_CONFIG_GLOBAL = $emptyGitConfig
try {
    foreach ($b in @('java', 'versions')) {
        scoop bucket add $b 6>$null | Out-Null
    }
    scoop update 6>$null | Out-Null
} finally {
    if ([string]::IsNullOrEmpty($prevGitConfig)) { Remove-Item Env:GIT_CONFIG_GLOBAL -ErrorAction SilentlyContinue }
    else { $env:GIT_CONFIG_GLOBAL = $prevGitConfig }
}

function Test-ScoopApp([string]$Name) {
    Test-Path (Join-Path $env:USERPROFILE "scoop\apps\$Name\current")
}

function Install-ScoopJdk([string]$Name) {
    scoop install $Name
    if (Test-ScoopApp $Name) { return $true }
    Write-Host "==> retry $Name (clear cache, no aria2)" -ForegroundColor Yellow
    scoop cache rm $Name 6>$null | Out-Null
    scoop install $Name
    Test-ScoopApp $Name
}

# Temurin/Zulu/Corretto/Liberica: 8/11/17/21/25. Microsoft: 11/17/21 + unversioned microsoft-jdk (Scoop's 25+ slot).
$packages = @(
    'temurin8-jdk', 'corretto8-jdk', 'zulu8-jdk', 'liberica8-jdk',
    'temurin11-jdk', 'corretto11-jdk', 'zulu11-jdk', 'liberica11-jdk', 'microsoft11-jdk',
    'temurin17-jdk', 'corretto17-jdk', 'zulu17-jdk', 'liberica17-jdk', 'microsoft17-jdk',
    'temurin21-jdk', 'corretto21-jdk', 'zulu21-jdk', 'liberica21-jdk', 'microsoft21-jdk',
    'temurin25-jdk', 'corretto25-jdk', 'zulu25-jdk', 'liberica25-jdk', 'microsoft-jdk'
)

# A fresh machine has no JAVA_HOME. Make the newest LTS the default there, but never replace a JDK that is already selected.
function Set-DefaultJdkIfUnset {
    $selected = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User')
    if ($selected -and (Test-Path -LiteralPath (Join-Path $selected 'bin\java.exe'))) { return }
    if (Test-ScoopApp 'temurin25-jdk') {
        scoop reset temurin25-jdk 6>$null | Out-Null
        Write-Host "==> default JDK: temurin25-jdk" -ForegroundColor DarkGray
    }
}

# Azul (Zulu) CDN rejects aria2 range requests and leaves a truncated zip that fails the hash check.
$outdated = @(scoop status 6>$null | ForEach-Object { $_.Name })
$pending = @($packages | Where-Object { -not (Test-ScoopApp $_) -or $_ -in $outdated })
if ($pending.Count -eq 0) {
    Set-DefaultJdkIfUnset
    Write-Host ""
    Write-Host "Done. installed=0 updated=0 skipped=$($packages.Count) failed=0" -ForegroundColor Green
    Write-Host "Switch JDKs:  jv <name>   (e.g. jv temurin25-jdk)"
    return
}

$prevAria = $null
try { $prevAria = scoop config aria2-enabled 6>$null } catch { }
scoop config aria2-enabled false 6>$null | Out-Null

# Every scoop install/update of a JDK points JAVA_HOME and PATH at itself, so the last one touched would
# win. Remember the JDK `jv` (scoop reset) had selected and select it again afterwards.
$activeJdk = $null
if ("$([Environment]::GetEnvironmentVariable('JAVA_HOME', 'User'))" -match '[\\/]apps[\\/]([^\\/]+)[\\/]current') { $activeJdk = $Matches[1] }

$ok = 0; $upd = 0; $skip = 0; $fail = 0
$updated = @()
try {
    foreach ($p in $packages) {
        if (Test-ScoopApp $p) {
            if ($p -notin $outdated) {
                Write-Host "==> skip $p (up to date)" -ForegroundColor DarkGray
                $skip++
                continue
            }
            Write-Host "==> Updating $p" -ForegroundColor Cyan
            scoop update $p
            if ($LASTEXITCODE -eq 0) {
                $updated += $p   # confirmed by one `scoop status` after the loop (it takes ~8s per call)
            } else {
                Write-Host "==> FAILED update $p (close running Java processes and re-run)" -ForegroundColor Red
                $fail++
            }
            continue
        }
        Write-Host "==> Installing $p" -ForegroundColor Cyan
        if (Install-ScoopJdk $p) {
            $ok++
        } else {
            Write-Host "==> FAILED $p" -ForegroundColor Red
            $fail++
        }
    }
} finally {
    if ($null -ne $prevAria -and "$prevAria" -ne "" -and "$prevAria" -ne "False") {
        scoop config aria2-enabled $prevAria 6>$null | Out-Null
    }
}

# Some failures (Defender blocking the download) still exit 0, so an update only counts if the app left the outdated list.
if ($updated.Count -gt 0) {
    $stillOutdated = @(scoop status 6>$null | ForEach-Object { $_.Name })
    foreach ($p in $updated) {
        if ($p -in $stillOutdated) {
            Write-Host "==> FAILED update $p (close running Java processes and re-run)" -ForegroundColor Red
            $fail++
        } else {
            $upd++
        }
    }
}

if ($activeJdk -and (Test-ScoopApp $activeJdk) -and ($ok + $upd) -gt 0) {
    scoop reset $activeJdk 6>$null | Out-Null
    Write-Host "==> active JDK kept: $activeJdk" -ForegroundColor DarkGray
}
Set-DefaultJdkIfUnset

Write-Host ""
Write-Host "Done. installed=$ok updated=$upd skipped=$skip failed=$fail" -ForegroundColor Green
Write-Host "Switch JDKs:  jv <name>   (e.g. jv temurin25-jdk)"
