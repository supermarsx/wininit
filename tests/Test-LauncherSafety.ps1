# Exercise the exact batch launcher with an inert init.ps1; never run deployment.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('WinInit launcher ' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $fixture
try {
    # Never enter the launcher's separate UAC path in this test.
    & $env:ComSpec /d /c 'net session >nul 2>&1'
    if ($LASTEXITCODE -ne 0) { throw 'Launcher fixture requires an already elevated Windows runner.' }

    Copy-Item -LiteralPath (Join-Path $root 'launch.bat') -Destination $fixture
    foreach ($exitCode in 0, 1, 7) {
        Set-Content -LiteralPath (Join-Path $fixture 'init.ps1') -Value "exit $exitCode" -Encoding ASCII
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = $env:ComSpec
        $start.Arguments = '/d /c launch.bat <nul'
        $start.WorkingDirectory = $fixture
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        # A caller's environment must not mask cmd.exe's dynamic ERRORLEVEL.
        $start.EnvironmentVariables['ERRORLEVEL'] = '99'
        $process = [Diagnostics.Process]::Start($start)
        try {
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(30000)) {
                $process.Kill()
                throw 'Launcher fixture timed out.'
            }
            $output = $out.GetAwaiter().GetResult()
            $errors = $err.GetAwaiter().GetResult()
            if ($process.ExitCode -ne $exitCode) {
                throw "Expected exit $exitCode; got $($process.ExitCode). Output: $output $errors"
            }
            if ($exitCode -eq 0) {
                if ($output -notmatch 'WinInit Complete! A reboot is recommended' -or
                    $output -match 'stopped or failed') { throw "Incorrect success output: $output" }
            } elseif ($output -notmatch "stopped or failed \(exit code $exitCode\)" -or
                $output -match 'WinInit Complete|reboot is recommended') {
                throw "Incorrect failure output: $output"
            }
            Write-Output "PASS: launcher returned $exitCode with the expected banner."
        } finally { $process.Dispose() }
    }
} finally { [IO.Directory]::Delete($fixture, $true) }
