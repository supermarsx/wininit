# ============================================================================
# WinInit DevScript: Packager
# Creates a distributable zip/folder of WinInit ready for deployment
# Usage: .\devscripts\package.ps1 [-OutputDir <path>] [-Version <semver>]
# ============================================================================

param(
    [string]$OutputDir = "$PSScriptRoot\..\dist",
    [string]$Version   = ""
)

$ErrorActionPreference = "Stop"

# Auto-detect version from VERSION, then git tag, then date
if (-not $Version) {
    $versionFile = Join-Path $PSScriptRoot "..\VERSION"
    if (Test-Path $versionFile) {
        $Version = (Get-Content $versionFile -Raw).Trim()
    } else {
        $gitTag = git describe --tags --abbrev=0 2>$null
        if ($gitTag) {
            $Version = $gitTag -replace "^v", ""
        } else {
            $Version = Get-Date -Format "yyyy.MM.dd"
        }
    }
}

if ($Version -notmatch '^[0-9]+(?:\.[0-9]+){1,2}$') {
    throw "Invalid package version: $Version"
}
$packageName = "WinInit-$Version"

Write-Host ""
Write-Host "  WinInit Packager" -ForegroundColor Cyan
Write-Host "  ================" -ForegroundColor Cyan
Write-Host "  Version: $Version" -ForegroundColor Gray
Write-Host ""

# --- Run CI first ---
Write-Host "  Running CI checks before packaging..." -ForegroundColor Yellow
& "$PSScriptRoot\ci.ps1" -Quick
if ($LASTEXITCODE -ne 0) {
    Write-Host "  CI checks failed - aborting package" -ForegroundColor Red
    exit 1
}

# --- Stage documented runtime files only ---
$projectRoot = (Resolve-Path "$PSScriptRoot\..").Path
$filesToInclude = @(
    "launch.bat",
    "init.ps1",
    "update.ps1",
    "undo.ps1",
    "VERSION",
    "config.toml",
    "license.md",
    "lib/checkpoint.ps1",
    "lib/common.ps1",
    "lib/community.ps1",
    "lib/dashboard.ps1",
    "lib/parallel.ps1",
    "lib/rollback.ps1",
    "lib/safety.ps1",
    "modules/01-PackageManagers.ps1",
    "modules/02-Applications.ps1",
    "modules/03-DesktopEnvironment.ps1",
    "modules/04-OneDriveRemoval.ps1",
    "modules/05-Performance.ps1",
    "modules/06-Debloat.ps1",
    "modules/07-Privacy.ps1",
    "modules/08-QualityOfLife.ps1",
    "modules/09-Services.ps1",
    "modules/10-NetworkPerformance.ps1",
    "modules/11-VisualUX.ps1",
    "modules/12-SecurityHardening.ps1",
    "modules/13-BrowserExtensions.ps1",
    "modules/14-DevTools.ps1",
    "modules/15-PortableTools.ps1",
    "modules/16-UnixEnvironment.ps1",
    "modules/17-VSCodeSetup.ps1",
    "modules/18-FinalConfig.ps1",
    "profiles/creative.json",
    "profiles/developer.json",
    "profiles/full.json",
    "profiles/minimal.json",
    "profiles/office.json",
    "profiles/security.json"
)
$workDir = Join-Path ([IO.Path]::GetTempPath()) ("wininit-package-" + [guid]::NewGuid().ToString("N"))
$stagingDir = Join-Path $workDir "stage"
New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null
try {
    foreach ($relativePath in $filesToInclude) {
        $source = Join-Path $projectRoot $relativePath
        $item = Get-Item -LiteralPath $source -Force
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular runtime file: $relativePath"
        }
        $destPath = Join-Path $stagingDir $relativePath
        $destDir = Split-Path $destPath
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination $destPath
        Write-Host "    + $relativePath" -ForegroundColor DarkGray
    }

    # --- Generate manifest ---
    $manifest = @{
        name        = "WinInit"
        version     = $Version
        description = "Windows Initialization & Customization Script"
        created     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        modules     = (Get-ChildItem "$stagingDir\modules\*.ps1" | ForEach-Object { $_.Name })
        fileCount   = (Get-ChildItem $stagingDir -Recurse -File).Count
    }
    $manifest | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $stagingDir "manifest.json") -Encoding UTF8
    Write-Host "    + manifest.json" -ForegroundColor DarkGray

    # --- Generate README ---
    $readme = @"
# WinInit $Version

Windows Initialization & Customization Script.

## Quick Start

1. Extract the entire ZIP into its own folder.
2. Open PowerShell as Administrator in that folder and preview first:

       .\init.ps1 -DryRun -Profile minimal

3. Review the selected modules and the stock config, and back up the machine.
   A preview does not run the modules.
4. Only when ready to apply, run the reviewed selection without ``-DryRun``.
   Stop on an error; do not assume completion or reboot after a failed run.

## Structure

- ``launch.bat`` -- Optional apply-mode launcher (auto-elevates); not a preview
- ``init.ps1`` -- Orchestrator and read-only dry-run entry point
- ``config.toml`` and ``profiles/`` -- Stock configuration and profiles
- ``lib/`` and ``modules/`` -- Included runtime and built-in modules
- ``undo.ps1`` and ``update.ps1`` -- Separate recovery and maintenance commands

## Modules

$((Get-ChildItem "$stagingDir\modules\*.ps1" | Sort-Object Name | ForEach-Object {
    "- ``$($_.Name)``"
}) -join "`n")

## Requirements

- Windows 10/11 (64-bit)
- Administrator privileges
- Internet connection

Generated: $(Get-Date -Format "yyyy-MM-dd")
"@
    Set-Content (Join-Path $stagingDir "README.md") -Value $readme -Encoding UTF8
    Write-Host "    + README.md" -ForegroundColor DarkGray

    # --- Verify the actual archive before exposing it in dist ---
    $candidateZip = Join-Path $workDir "$packageName.zip"
    Compress-Archive -Path "$stagingDir\*" -DestinationPath $candidateZip -CompressionLevel Optimal
    $previewDir = Join-Path $workDir "verified archive"
    Expand-Archive -LiteralPath $candidateZip -DestinationPath $previewDir

    function Get-FileSnapshot {
        param([string]$Root)
        Get-ChildItem -LiteralPath $Root -File -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($Root.Length + 1)
            $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
            "$relative $hash"
        }
    }

    $expectedSnapshot = @(Get-FileSnapshot -Root $stagingDir)
    $extractedSnapshot = @(Get-FileSnapshot -Root $previewDir)
    if (($expectedSnapshot -join "`n") -cne ($extractedSnapshot -join "`n")) {
        throw "Extracted ZIP content differs from the staged runtime."
    }

    # The hosted Windows package must pass both shells.
    if ($env:OS -eq "Windows_NT") {
        $expectedPreview = "[DRY RUN] Would run 08-QualityOfLife"
        Push-Location -LiteralPath $previewDir
        try {
            foreach ($engine in @("powershell.exe", "pwsh.exe")) {
                $enginePath = (Get-Command $engine -CommandType Application -ErrorAction Stop).Source
                $lines = @(& $enginePath -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ".\init.ps1" -DryRun -Profile minimal -OnlyModules 08)
                $previewExit = $LASTEXITCODE
                $plan = @($lines | Where-Object { $_ -match '^\[DRY RUN\] Would' })
                if ($previewExit -ne 0 -or $plan.Count -ne 1 -or $plan[0] -cne $expectedPreview) {
                    throw "Extracted ZIP preview failed under ${engine} (exit $previewExit): $($lines -join ' | ')"
                }
                $afterPreview = @(Get-FileSnapshot -Root $previewDir)
                if (($extractedSnapshot -join "`n") -cne ($afterPreview -join "`n")) {
                    throw "Extracted ZIP preview changed archive files under $engine."
                }
                Write-Host "  Extracted ZIP preview passed: $engine"
            }
        } finally {
            Pop-Location
        }
    }

    if (-not (Test-Path -LiteralPath $OutputDir)) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    }
    $zipPath = Join-Path $OutputDir "$packageName.zip"
    Move-Item -LiteralPath $candidateZip -Destination $zipPath -Force
    $zipSize = "{0:N1} MB" -f ((Get-Item -LiteralPath $zipPath).Length / 1MB)
} finally {
    Remove-Item -LiteralPath $workDir -Recurse -Force
}

# --- Summary ---
Write-Host ""
Write-Host "  +==============================================+" -ForegroundColor Green
Write-Host "  |   Package Created                            |" -ForegroundColor Green
Write-Host "  +==============================================+" -ForegroundColor Green
Write-Host "  |   Name:    $($packageName.PadRight(33))|" -ForegroundColor Green
Write-Host "  |   Size:    $($zipSize.PadRight(33))|" -ForegroundColor Green
Write-Host "  |   Output:  dist\$packageName.zip" -ForegroundColor Green -NoNewline
$outPad = 22 - $packageName.Length; if ($outPad -lt 0) { $outPad = 0 }
Write-Host (" " * $outPad) -NoNewline
Write-Host "|" -ForegroundColor Green
Write-Host "  |   Files:   $("$($manifest.fileCount)".PadRight(33))|" -ForegroundColor Green
Write-Host "  |   Modules: $("$($manifest.modules.Count)".PadRight(33))|" -ForegroundColor Green
Write-Host "  +==============================================+" -ForegroundColor Green
Write-Host ""
