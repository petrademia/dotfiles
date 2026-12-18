param([string]$Script, [string]$Work)
# Extracts two pieces from setup/windows.ps1 by AST and runs them against stubs: the exact-name Scoop
# check and the graphify install/update/current/failed reporting. Needs pwsh and a POSIX sh for the uv stub.
$ErrorActionPreference = 'Stop'
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tokens, [ref]$errors)
$fail = 0
function Check($label, $ok) { if ($ok) { "  ok    $label" } else { "  FAIL  $label"; $script:fail++ } }

# ---- 1. Test-ScoopAppInstalled
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-ScoopAppInstalled' }, $true)
Invoke-Expression $fn.Extent.Text
"Test-ScoopAppInstalled"
$root = Join-Path $Work 'scoop'
$sep = [System.IO.Path]::DirectorySeparatorChar
foreach ($name in 'git', 'github-cli-helper', 'goose') {
    New-Item -ItemType Directory -Force -Path (Join-Path $root "apps$sep$name$sep" "current") | Out-Null
}
"  (Join-Path gives: " + (Join-Path $root 'apps\git\current').Replace($Work, '<work>') + ")"
$env:SCOOP = $root
$env:SCOOP_GLOBAL = $null
Check "git (installed) is found"                       (Test-ScoopAppInstalled 'git')
Check "gh is NOT found although 'github-cli-helper' is installed"  (-not (Test-ScoopAppInstalled 'gh'))
Check "go is NOT found although 'goose' is installed"  (-not (Test-ScoopAppInstalled 'go'))
Check "bucket prefix extras/git is found"              (Test-ScoopAppInstalled 'extras/git')
Check "version suffix git@2.50 is found"               (Test-ScoopAppInstalled 'git@2.50')
Check "missing app is not found"                       (-not (Test-ScoopAppInstalled 'ripgrep'))
$globalRoot = Join-Path $Work 'scoop-global'
New-Item -ItemType Directory -Force -Path (Join-Path $globalRoot "apps$sep" "ripgrep$sep" "current") | Out-Null
$env:SCOOP_GLOBAL = $globalRoot
Check "an app under SCOOP_GLOBAL is found"             (Test-ScoopAppInstalled 'ripgrep')
# what the old substring match would have said, for contrast
$export = '{"buckets":[{"Name":"main","Source":"https://github.com/ScoopInstaller/Main"}],"apps":[{"Name":"7zip"}]}'
Check "old logic: 'git' matched 'github.com' in a bucket URL (the real collision)"  ($export -like '*git*')
Check "old logic: 'go' matched the installed 'goose'" ('7zip goose' -like '*go*')
Check "(gh is NOT a substring of github, so it was never at risk from URLs)" (-not ($export -like '*gh*'))

# ---- 2. Invoke-NativeWithTimeout (kills a stalled install, keeps output and exit code otherwise)
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-NativeWithTimeout' }, $true)
Invoke-Expression $fn.Extent.Text
"Invoke-NativeWithTimeout"
$pwshExe = (Get-Process -Id $PID).Path
function EncodedArgs($cmd) { @('-NoProfile', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))) }
$sw = [Diagnostics.Stopwatch]::StartNew()
$r = Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Start-Sleep -Seconds 60') 2 | Select-Object -Last 1
Check "a stalled command is killed at the timeout" ($r.TimedOut -and $r.Code -eq -1 -and $sw.Elapsed.TotalSeconds -lt 30)
$r = Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Write-Output hello; exit 3') 30 | Select-Object -Last 1
Check "a finished command keeps its exit code and output" ((-not $r.TimedOut) -and $r.Code -eq 3 -and $r.Text -match 'hello')
$o = @(Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Write-Output keep; Write-Output "No available upgrade found."') 30 '^No available' 6>&1)
$shown = ($o | Where-Object { $_ -is [Management.Automation.InformationRecord] } | ForEach-Object { "$_" }) -join ''
$r = $o | Where-Object { $_ -isnot [Management.Automation.InformationRecord] } | Select-Object -Last 1
Check "a hidden line is not echoed but stays in the captured text" (($shown -match 'keep') -and ($shown -notmatch 'No available') -and ($r.Text -match 'No available upgrade found'))
$sw = [Diagnostics.Stopwatch]::StartNew()
$r = Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Write-Output "Downloading https://example.test/x.exe"; Start-Sleep -Seconds 60') 60 '' -IdleSec 2 | Select-Object -Last 1
Check "a download that goes silent is killed on idle, not at the total limit" ($r.TimedOut -and $r.Reason -eq 'idle' -and $sw.Elapsed.TotalSeconds -lt 30)
$r = Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Write-Output "Downloading https://example.test/x.exe"; Write-Output "Successfully verified installer hash"; Start-Sleep -Seconds 5') 60 '' -IdleSec 2 | Select-Object -Last 1
Check "silence after the download finished (install phase) is not killed on idle" ((-not $r.TimedOut) -and $r.Code -eq 0)
$r = Invoke-NativeWithTimeout $pwshExe (EncodedArgs 'Start-Sleep -Seconds 60') 3 '' -IdleSec 2 | Select-Object -Last 1
Check "idle detection does not apply before any download starts (total limit still does)" ($r.TimedOut -and $r.Reason -eq 'total')

# ---- 2a. Get-JavaMajor (Java 8 reports itself as 1.8, which must read as 8)
if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-JavaMajor' }, $true)
    Invoke-Expression $fn.Extent.Text
    "Get-JavaMajor"
    foreach ($case in @(@('1.8.0_514', 8), @('11.0.33', 11), @('25.0.5', 25))) {
        $stub = Join-Path $Work "java-$($case[0]).cmd"
        "@echo off`r`necho openjdk version `"$($case[0])`" 1>&2`r`n" | Set-Content -Path $stub -NoNewline
        Check "java $($case[0]) reads as major $($case[1])" ((Get-JavaMajor $stub) -eq $case[1])
    }
}

# ---- 2a2. Update-GoogleCloudSdk (Updated when the version changes, Skipped when it does not, Failed on a nonzero exit)
if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-GoogleCloudSdk' }, $true)
    Invoke-Expression $fn.Extent.Text
    "Update-GoogleCloudSdk"
    $script:gres = @()
    function Add-SetupResult { param($Status, $Item) $script:gres += "$Status $Item" }
    $gbin = Join-Path $Work 'gbin'; New-Item -ItemType Directory -Force -Path $gbin | Out-Null
    $state = Join-Path $Work 'gcloud-version'
    $fakePython = Join-Path $Work 'bundled-python.exe'; Set-Content $fakePython 'x'
    @'
@echo off
if "%1"=="--version" ( type "%GCLOUD_STATE%" & exit /b 0 )
if "%2"=="copy-bundled-python" ( echo %GCLOUD_PYTHON_PATH% & exit /b 0 )
if "%GCLOUD_NEEDS_PYTHON%"=="1" if not defined CLOUDSDK_PYTHON ( echo ERROR: Cannot use bundled Python installation to update Google Cloud CLI in non-interactive mode. 1>&2 & exit /b 1 )
if "%GCLOUD_FAIL%"=="1" ( echo ERROR: no permission 1>&2 & exit /b 1 )
if "%GCLOUD_BUMP%"=="1" ( echo Google Cloud SDK 2.0.0> "%GCLOUD_STATE%" )
exit /b 0
'@ -replace "`r?`n", "`r`n" | Set-Content -Path (Join-Path $gbin 'gcloud.cmd')
    $env:PATH = "$gbin;$env:PATH"; $env:GCLOUD_STATE = $state; $env:GCLOUD_PYTHON_PATH = $fakePython
    function RunG($bump, $fail, $needsPython = '0') { "Google Cloud SDK 1.0.0" | Set-Content $state; $env:GCLOUD_BUMP = $bump; $env:GCLOUD_FAIL = $fail; $env:GCLOUD_NEEDS_PYTHON = $needsPython; $script:gres = @(); Update-GoogleCloudSdk *> $null; ($script:gres -join ',') }
    Check "gcloud version changes -> Updated" ((RunG '1' '0') -eq 'Updated Google Cloud SDK')
    Check "gcloud version same    -> Skipped" ((RunG '0' '0') -eq 'Skipped Google Cloud SDK')
    Check "gcloud update fails    -> Failed"  ((RunG '0' '1') -eq 'Failed Google Cloud SDK')
    Check "bundled Python refusal -> retried with CLOUDSDK_PYTHON, Updated" ((RunG '1' '0' '1') -eq 'Updated Google Cloud SDK')
    Check "CLOUDSDK_PYTHON is not left set after the retry" (-not $env:CLOUDSDK_PYTHON)
    $env:GCLOUD_BUMP = $null; $env:GCLOUD_FAIL = $null; $env:GCLOUD_NEEDS_PYTHON = $null
}

# ---- 2a3. Update-UvTools (one Updated entry per tool whose version changed)
if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
    foreach ($n in 'Get-UvToolVersions', 'Update-UvTools') {
        $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
        Invoke-Expression $fn.Extent.Text
    }
    "Update-UvTools"
    $ubin = Join-Path $Work 'ubin'; New-Item -ItemType Directory -Force -Path $ubin | Out-Null
    $ustate = Join-Path $Work 'uv-tools'
    @'
@echo off
if "%1 %2"=="tool list" ( type "%UV_STATE%" & exit /b 0 )
if "%UV_FAIL%"=="1" ( echo error: boom 1>&2 & exit /b 2 )
if "%UV_BUMP%"=="1" ( (echo browser-use v0.13.9& echo - bu& echo zai-cli v0.3.1& echo - zai)> "%UV_STATE%" )
exit /b 0
'@ -replace "`r?`n", "`r`n" | Set-Content -Path (Join-Path $ubin 'uv.cmd')
    $env:PATH = "$ubin;$env:PATH"; $env:UV_STATE = $ustate
    function RunU($bump, $fail) {
        "browser-use v0.13.8`r`n- bu`r`nzai-cli v0.3.1`r`n- zai`r`n" | Set-Content $ustate -NoNewline
        $env:UV_BUMP = $bump; $env:UV_FAIL = $fail; $script:gres = @(); Update-UvTools *> $null; ($script:gres -join ',')
    }
    "browser-use v0.13.8`r`n- bu`r`nzai-cli v0.3.1`r`n- zai`r`n" | Set-Content $ustate -NoNewline
    Check "tool list parses names and versions without the executable lines" ((Get-UvToolVersions)['browser-use'] -eq '0.13.8' -and (Get-UvToolVersions).Count -eq 2)
    Check "a tool whose version changed -> Updated by name" ((RunU '1' '0') -eq 'Updated browser-use')
    Check "no version changed          -> Skipped"           ((RunU '0' '0') -eq 'Skipped uv tools')
    Check "uv upgrade fails            -> Failed"            ((RunU '0' '1') -eq 'Failed uv tools')
    $env:UV_BUMP = $null; $env:UV_FAIL = $null
}

# ---- 2a4. install-only apps (Discord, Slack): never upgraded when present
$scriptText = Get-Content -Raw -LiteralPath $Script
$installOnlyBody = if ($scriptText -match '(?s)\$script:WingetInstallOnly = @\((.*?)\)') { $Matches[1] } else { '' }
Check "Slack is on the install-only list and Discord is not" (($installOnlyBody -match 'SlackTechnologies\.Slack') -and ($installOnlyBody -notmatch 'Discord\.Discord'))
$fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Install-WingetApps' }, $true)
Invoke-Expression $fn.Extent.Text
"Install-WingetApps (install-only)"
$script:WingetInstallOnly = @('Test.SelfUpdating')
$script:wingetCalled = $false
function Test-IsAdmin { $false }
function Add-SetupResult { param($Status, $Item) $script:gres += "$Status $Item" }
function Invoke-WingetWithRetry { param($Verb, $Id) $script:wingetCalled = $true; [pscustomobject]@{ Text = ''; Code = 0; TimedOut = $false; Reason = $null } }
function winget { $global:LASTEXITCODE = 0 }   # `winget list -e --id X` finds the package
$script:gres = @()
Install-WingetApps -Apps @('Test.SelfUpdating') *> $null
Check "an installed install-only app is skipped without any install or upgrade" (($script:gres -join ',') -eq 'Skipped Test.SelfUpdating' -and -not $script:wingetCalled)
Remove-Item function:winget

# ---- 2a5. apps whose installer restarts Windows run last, not with the other admin apps
foreach ($name in 'Get-DotfilesWingetAdminApps', 'Get-DotfilesWingetRestartLastApps') {
    $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $name }, $true)
    Invoke-Expression $fn.Extent.Text
}
"restart-last apps"
$script:WingetApps = @('A.First', 'Test.Restarts', 'B.Last')
$script:WingetDenylist = @()
$script:WingetRestartLast = @('Test.Restarts')
Check "the restarting app is left out of the normal admin list" ((@(Get-DotfilesWingetAdminApps) -join ',') -eq 'A.First,B.Last')
Check "the restarting app is the only one in the last-step list" ((@(Get-DotfilesWingetRestartLastApps) -join ',') -eq 'Test.Restarts')
Check "EA app is on the restart-last list in the real script" ($scriptText -match '(?s)\$script:WingetRestartLast = @\((.*?)\)' -and $Matches[1] -match 'ElectronicArts\.EADesktop')

# ---- 2b. Stop-ProcessesUsingFile (stops only the program named by the locked file)
if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Stop-ProcessesUsingFile' }, $true)
    Invoke-Expression $fn.Extent.Text
    "Stop-ProcessesUsingFile"
    $lockExe = Join-Path $Work 'dotfiles-lock-test.exe'
    Copy-Item (Join-Path $env:SystemRoot 'System32\ping.exe') $lockExe
    $target = Start-Process $lockExe -ArgumentList '-n', '60', '127.0.0.1' -PassThru -WindowStyle Hidden
    $bystander = Start-Process (Join-Path $env:SystemRoot 'System32\ping.exe') -ArgumentList '-n', '60', '127.0.0.1' -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 500
    $stoppedList = @(Stop-ProcessesUsingFile $lockExe)
    Check "the program named by the locked file is stopped" ($stoppedList.Count -eq 1 -and $target.HasExited)
    Check "a different program is left running" (-not $bystander.HasExited)
    Check "nothing is stopped when the program is not running" (@(Stop-ProcessesUsingFile $lockExe).Count -eq 0)
    $bystander | Stop-Process -Force -ErrorAction SilentlyContinue
}

# ---- 3. the graphify block
$if = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -match 'Get-Command uv' -and $n.Extent.Text -match 'graphifyBefore' }, $true) | Select-Object -First 1
$block = $if.Extent.Text
"graphify block"
$script:results = @()
function Add-SetupResult { param($Status, $Item) $script:results += "$Status $Item" }
$bin = Join-Path $Work 'bin'
New-Item -ItemType Directory -Force -Path $bin | Out-Null
if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
    # Windows cannot run an extensionless sh script; a .cmd stub is resolved through PATHEXT.
    @'
@echo off
set "list=%STUB_DIR%\uvlist"
if "%1 %2"=="tool list" goto list
if "%1 %2"=="tool install" goto install
exit /b 99
:list
if exist "%list%" type "%list%"
exit /b 0
:install
if defined STUB_FAIL exit /b 1
if defined STUB_UPGRADE_TO goto upgrade
if not exist "%list%" (echo graphifyy v0.9.92& echo - graphify) > "%list%"
exit /b 0
:upgrade
(echo graphifyy %STUB_UPGRADE_TO%& echo - graphify) > "%list%"
exit /b 0
'@ -replace "`r?`n", "`r`n" | Set-Content -Path (Join-Path $bin 'uv.cmd')   # cmd.exe needs CRLF
} else {
    $uv = Join-Path $bin 'uv'
    @'
#!/bin/sh
list="$STUB_DIR/uvlist"
case "$1 $2" in
  "tool list") [ -f "$list" ] && cat "$list"; exit 0 ;;
  "tool install")
    [ -z "$STUB_FAIL" ] || exit 1
    if [ -n "$STUB_UPGRADE_TO" ]; then printf 'graphifyy %s\n- graphify\n' "$STUB_UPGRADE_TO" > "$list"
    elif [ ! -f "$list" ]; then printf 'graphifyy v0.9.92\n- graphify\n' > "$list"; fi
    exit 0 ;;
esac
exit 99
'@ | Set-Content -Path $uv -NoNewline
    chmod +x $uv
}
$env:PATH = "$bin$([System.IO.Path]::PathSeparator)$env:PATH"
$env:STUB_DIR = $Work
$list = Join-Path $Work 'uvlist'
function Run-Graphify($installed, $upgradeTo, $failInstall) {
    $script:results = @()
    Remove-Item $list -ErrorAction SilentlyContinue
    if ($installed) { "graphifyy $installed`n- graphify" | Set-Content -Path $list }
    $env:STUB_UPGRADE_TO = $upgradeTo
    $env:STUB_FAIL = $failInstall
    Invoke-Expression $block | Out-Null
    return ($script:results -join ',')
}
Check "installed, same version  -> Skipped"   ((Run-Graphify 'v0.9.92' '' '') -eq 'Skipped graphifyy')
Check "installed, newer version -> Updated"   ((Run-Graphify 'v0.9.92' 'v0.9.93' '') -eq 'Updated graphifyy')
Check "not installed            -> Installed" ((Run-Graphify '' '' '') -eq 'Installed graphifyy')
Check "install fails            -> Failed"    ((Run-Graphify 'v0.9.92' '' '1') -eq 'Failed graphifyy')
# ---- Test-WingetUpgradeAvailable (stubbed winget)
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-WingetUpgradeAvailable' }, $true)
Invoke-Expression $fn.Extent.Text
"Test-WingetUpgradeAvailable"
function winget { if ($env:STUB_WINGET_OUTDATED -eq '1') { 'Name Id Version Available'; '---'; 'Discord Discord.Discord 1.0.9268 1.0.9269' } else { 'No installed package found matching input criteria.' } }
$env:STUB_WINGET_OUTDATED = '1'
Check "still-outdated package is reported"  (Test-WingetUpgradeAvailable 'Discord.Discord')
$env:STUB_WINGET_OUTDATED = '0'
Check "current package is not reported"     (-not (Test-WingetUpgradeAvailable 'Discord.Discord'))
# ---- Winget prefilter token sets
foreach ($name in 'ConvertTo-WingetTokenSet', 'Test-WingetTokenSetHas') {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
    Invoke-Expression $fn.Extent.Text
}
"Winget token sets"
$ellipsis = [string][char]0x2026
$outdated = ConvertTo-WingetTokenSet @(
    'Name Id Version Available',
    'UpNote 9.22.2 UpNote.UpNote 9.22.2 9.22.9',
    "Visual Studio Build Tools Microsoft.VisualStudio.2022.Bui$ellipsis 17.14.39 17.14.45")
Check "whole ID in the outdated listing is found"            (Test-WingetTokenSetHas $outdated 'UpNote.UpNote')
Check "ID behind a truncated token counts as possibly outdated" (Test-WingetTokenSetHas $outdated 'Microsoft.VisualStudio.2022.BuildTools')
Check "unrelated ID is not found"                            (-not (Test-WingetTokenSetHas $outdated 'Microsoft.VisualStudioCode'))
$installed = ConvertTo-WingetTokenSet @("Visual Studio Code Microsoft.VisualStudioCode 1.146.0", "Microsoft.Visual$ellipsis")
Check "installed set trusts only whole tokens"               ($installed.Whole.Contains('microsoft.visualstudiocode') -and -not $installed.Whole.Contains('Microsoft.VisualStudio.2022.BuildTools'))

# ---- npm status from the batched state
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-NpmPackageStatus' }, $true)
Invoke-Expression $fn.Extent.Text
"Get-NpmPackageStatus (batched state)"
$script:NpmState = @{ Installed = @('npm', 'wrangler'); Outdated = @('npm') }
Check "installed and outdated -> outdated" ((Get-NpmPackageStatus 'npm') -eq 'outdated')
Check "installed and current  -> current"  ((Get-NpmPackageStatus 'wrangler') -eq 'current')
Check "not installed          -> missing"  ((Get-NpmPackageStatus 'pnpm') -eq 'missing')
exit $fail
