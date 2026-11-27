<#
.SYNOPSIS
    Builds CJ's PowerScope for Windows from this checkout and installs it for the current user.

.DESCRIPTION
    Publishes a self-contained Release build (ReadyToRun), quits a running copy, copies the build to
    %LOCALAPPDATA%\Programs\CJ's PowerScope, adds a Start menu shortcut, writes an install receipt (the
    commit it was built from) and starts it. No administrator rights needed.

    -Pull first updates main from TANSTAFL (fast-forward only) and refuses to run over uncommitted
    changes or from a branch other than main.

.EXAMPLE
    .\install-windows.ps1
.EXAMPLE
    .\install-windows.ps1 -Pull
#>
[CmdletBinding()]
param(
    [switch]$Pull,
    [switch]$NoLaunch
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

$AppName = "CJ's PowerScope"
$AppId = 'com.cjcombs.powerscope'
$Remote = 'tanstafl'
$Project = 'windows/src/PowerScope/PowerScope.csproj'
$InstallDir = Join-Path $env:LOCALAPPDATA "Programs\$AppName"
$Exe = Join-Path $InstallDir 'PowerScope.exe'
$Shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk"
$ReceiptDir = Join-Path $env:LOCALAPPDATA 'CJ Apps\receipts'
$Arch = if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'x64' }

function Say([string]$text) { Write-Host "==> $text" -ForegroundColor Cyan }

# .NET SDK
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    $env:PATH = "$env:ProgramFiles\dotnet;$env:PATH"
}
$sdks = & dotnet --list-sdks 2>$null
if (-not ($sdks -match '^10\.')) {
    throw ".NET 10 SDK not found. Install it with:  winget install Microsoft.DotNet.SDK.10"
}
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'

if ($Pull) {
    Say "Updating main from TANSTAFL"
    if (git status --porcelain) {
        throw "This checkout has uncommitted changes. Commit or stash them, then run again."
    }
    $branch = git rev-parse --abbrev-ref HEAD
    if ($branch -ne 'main') {
        throw "This checkout is on '$branch', not main. Switch to main (git switch main), then run again."
    }
    git pull --ff-only $Remote main
    if ($LASTEXITCODE -ne 0) { throw "git pull from $Remote failed." }
}

$commit = git rev-parse --verify --quiet HEAD 2>$null
if ($LASTEXITCODE -ne 0 -or -not $commit) { $commit = $null }
$global:LASTEXITCODE = 0
$dirty = [bool](git status --porcelain 2>$null)
$shortCommit = if ($commit) { $commit.Substring(0, 7) } else { 'no commit' }

Say "Building $AppName (Release, $Arch)"
$out = Join-Path $PSScriptRoot "windows\artifacts\install-$Arch"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
dotnet publish $Project -c Release -r "win-$Arch" -p:Platform=$Arch -o $out -nologo -v:quiet
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }

$running = Get-Process -Name PowerScope -ErrorAction SilentlyContinue
if ($running) {
    Say "Quitting the running copy"
    $quitter = if (Test-Path $Exe) { $Exe } else { Join-Path $out 'PowerScope.exe' }
    Start-Process $quitter -ArgumentList '--quit' -Wait
    foreach ($p in $running) {
        if (-not $p.WaitForExit(10000)) { Stop-Process -Id $p.Id -Force }
    }
}

Say "Installing to $InstallDir"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
# Mirror the build: files from an older version that are no longer shipped are removed.
robocopy $out $InstallDir /MIR /NJH /NJS /NFL /NDL /NP /R:2 /W:1 | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copying the build failed (robocopy exit $LASTEXITCODE)." }
$global:LASTEXITCODE = 0

Say 'Adding the Start menu shortcut'
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($Shortcut)
$link.TargetPath = $Exe
$link.WorkingDirectory = $InstallDir
$link.IconLocation = "$Exe,0"
$link.Description = 'Power flowing into and out of this PC'
$link.Save()

# Keep "Launch at sign-in" pointing at this install if it is on.
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (Get-ItemProperty -Path $run -Name $AppName -ErrorAction SilentlyContinue) {
    Set-ItemProperty -Path $run -Name $AppName -Value "`"$Exe`""
}

Say 'Writing the install receipt'
New-Item -ItemType Directory -Force -Path $ReceiptDir | Out-Null
$version = (Get-Item $Exe).VersionInfo.ProductVersion
[ordered]@{
    bundleId    = $AppId
    name        = $AppName
    platform    = 'windows'
    version     = ($version -split '\+')[0]
    commit      = $commit
    dirty       = $dirty
    branch      = if ($commit) { git rev-parse --abbrev-ref HEAD 2>$null } else { $null }
    installedAt = (Get-Date).ToString('o')
    installPath = $InstallDir
    machine     = $env:COMPUTERNAME
} | ConvertTo-Json | Set-Content -Path (Join-Path $ReceiptDir "$AppId.json") -Encoding utf8

if (-not $NoLaunch) {
    Say "Starting $AppName"
    Start-Process $Exe
}
Write-Host "Installed $AppName $(($version -split '\+')[0]) from $shortCommit$(if ($dirty) { ' (with uncommitted changes)' })." -ForegroundColor Green
