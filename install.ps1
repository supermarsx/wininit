# WinInit Quick Installer - Downloads and runs WinInit
# Usage: irm https://raw.githubusercontent.com/supermarsx/wininit/main/install.ps1 | iex

#Requires -RunAsAdministrator

$ErrorActionPreference = "Stop"
$installDir = "$env:USERPROFILE\wininit"
$repo = "https://github.com/supermarsx/wininit"

if (Test-Path -LiteralPath $installDir -ErrorAction Stop) {
    throw "Destination already exists: $installDir. No files were removed. Review your existing installation before updating."
}

Write-Host ""
Write-Host "  WinInit Quick Installer" -ForegroundColor Cyan
Write-Host "  ======================" -ForegroundColor Cyan
Write-Host ""

# --- Verify Windows version ---
$osBuild = [Environment]::OSVersion.Version.Build
if ($osBuild -lt 19041) {
    Write-Host "  [!] Windows build $osBuild is too old. WinInit requires build 19041+ (Windows 10 2004 or later)." -ForegroundColor Red
    Write-Host ""
    exit 1
}
Write-Host "  [+] Windows build: $osBuild" -ForegroundColor Green

# --- Verify disk space ---
$driveLetter = $env:SystemDrive.TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue).Free / 1GB, 1)
if ($freeGB -lt 5) {
    Write-Host "  [!] Only ${freeGB}GB free disk space. WinInit recommends 10GB+." -ForegroundColor Yellow
}
Write-Host "  [+] Free disk space: ${freeGB}GB" -ForegroundColor Green

# --- Ensure TLS 1.2 ---
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Stage next to the destination for a same-volume, no-overwrite rename.
$stage = Join-Path $env:USERPROFILE ('.wininit-stage-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $stage -ErrorAction Stop
try {
    $candidate = Join-Path $stage 'repo'
    if (Get-Command git -ErrorAction SilentlyContinue) {
        git clone --depth 1 $repo $candidate
        if ($LASTEXITCODE -ne 0) { throw "Git clone failed. Existing files were not changed." }
    } else {
        $zip = Join-Path $stage 'source.zip'
        Invoke-WebRequest -Uri "$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
        Expand-Archive -LiteralPath $zip -DestinationPath $stage
        $candidate = Join-Path $stage 'wininit-main'
    }
    foreach ($required in 'init.ps1','lib/common.ps1','config.toml','launch.bat') {
        if (-not (Test-Path -LiteralPath (Join-Path $candidate $required) -PathType Leaf)) {
            throw "Incomplete download: missing $required"
        }
    }
    [IO.Directory]::Move($candidate, $installDir)
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}

# --- Verify download ---
$initScript = Join-Path $installDir "init.ps1"
if (-not (Test-Path $initScript)) {
    Write-Host "  [-] Download failed - init.ps1 not found in $installDir" -ForegroundColor Red
    Write-Host ""
    exit 1
}

$moduleCount = (Get-ChildItem (Join-Path $installDir "modules\*.ps1") -ErrorAction SilentlyContinue).Count
Write-Host "  [+] Downloaded to: $installDir" -ForegroundColor Green
Write-Host "  [+] Found $moduleCount modules" -ForegroundColor Green
Write-Host ""

# --- Launch ---
Write-Host "  [*] Launching WinInit..." -ForegroundColor Gray
Write-Host ""

$launchBat = Join-Path $installDir "launch.bat"
# Handle the child status ourselves, including when PS7's native error mode is enabled.
$PSNativeCommandUseErrorActionPreference = $false
Push-Location -LiteralPath $installDir
try {
    if (Test-Path -LiteralPath $launchBat -PathType Leaf) {
        & $launchBat
    } else {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $initScript
    }
    $launchExit = $LASTEXITCODE
} finally {
    Pop-Location
}
if ($launchExit -ne 0) {
    Write-Error -ErrorAction Continue "WinInit stopped or failed (exit code $launchExit). Downloaded files remain in $installDir."
    exit $launchExit
}
