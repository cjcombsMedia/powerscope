<#
.SYNOPSIS
    The one check for the Windows app: lint, build and test. Run it before every commit. Exits non-zero
    on the first failure.

.DESCRIPTION
    1. Lint: every PowerShell script parses, and every JSON file is valid.
    2. Build: the Windows solution in Release for x64, with every analyzer warning treated as an error.
    3. Test: the core tests (MSTest on Microsoft.Testing.Platform), with a hard 5-minute limit.
    4. Render: the card, settings, tray icons and genie frames are drawn offscreen (no window), which
       fails if any drawing code throws.
    No signing, no install, no prompts. ./check.sh runs this same script on Windows.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    $env:PATH = "$env:ProgramFiles\dotnet;$env:PATH"
}

function Step([string]$name, [scriptblock]$action) {
    Write-Host "==> $name" -ForegroundColor Cyan
    & $action
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        Write-Host "FAILED: $name (exit $LASTEXITCODE)" -ForegroundColor Red
        exit $LASTEXITCODE
    }
}

Step 'Lint PowerShell scripts' {
    $bad = 0
    Get-ChildItem -Recurse -Include *.ps1 -File | Where-Object { $_.FullName -notmatch '\\(bin|obj|artifacts|android)\\' } | ForEach-Object {
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$errors)
        foreach ($e in $errors) {
            Write-Host "  $($_.Name):$($e.Extent.StartLineNumber) $($e.Message)" -ForegroundColor Red
            $bad++
        }
    }
    if ($bad) { exit 1 }
    $global:LASTEXITCODE = 0
}

Step 'Lint JSON' {
    $bad = 0
    Get-ChildItem -Path windows, . -Depth 4 -Include *.json -File | Where-Object { $_.FullName -notmatch '\\(bin|obj|artifacts|TestResults|android|PowerScope\\Resources)\\' } | ForEach-Object {
        try { Get-Content $_.FullName -Raw | ConvertFrom-Json | Out-Null }
        catch { Write-Host "  $($_.Name): $($_.Exception.Message)" -ForegroundColor Red; $bad++ }
    }
    if ($bad) { exit 1 }
    $global:LASTEXITCODE = 0
}

Step 'Build (Release, x64, warnings are errors)' {
    dotnet build windows/PowerScope.Windows.slnx -c Release -p:Platform=x64 -nologo -v:quiet
}

Step 'Test' {
    dotnet test --project windows/tests/PowerScope.Core.Tests/PowerScope.Core.Tests.csproj -c Release --no-build -- --timeout 300s
}

Step 'Render offscreen' {
    $out = Join-Path $PSScriptRoot 'windows\artifacts\check-render'
    $exe = Get-ChildItem -Path windows/src/PowerScope/bin -Recurse -Filter PowerScope.exe | Where-Object { $_.FullName -like '*\Release\*' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $exe) { Write-Host '  PowerScope.exe not found' -ForegroundColor Red; exit 1 }
    $p = Start-Process $exe.FullName -ArgumentList '--debug-render', "`"$out`"" -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0) { exit $p.ExitCode }
    if (-not (Test-Path (Join-Path $out 'card-charging-dark.png'))) { Write-Host '  no render written' -ForegroundColor Red; exit 1 }
    $global:LASTEXITCODE = 0
}

Write-Host 'All checks passed.' -ForegroundColor Green
