# Disposable fixtures only. No deployment modules may be invoked against the host.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$fixture = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item -ItemType Directory -Path $fixture
try {
    foreach ($name in 'lib','profiles','init.ps1','config.toml') {
        Copy-Item (Join-Path $root $name) $fixture -Recurse
    }
    $checkpoint = Join-Path $fixture 'checkpoint.json'
    Set-Content $checkpoint '{"user":"other","status":"paused"}'
    $before = [IO.File]::ReadAllBytes($checkpoint)
    function winget { throw 'Preview attempted real updates' }
    function Remove-ItemProperty { throw 'Preview attempted registry mutation' }
    $preview = & (Join-Path $fixture 'init.ps1') -DryRun -Parallel -OnlyModules 02
    if (@($preview) -notcontains '[DRY RUN] Would run 02-Applications' -or
        (@($preview) -match 'Would run (?!02-)')) { throw 'Selected plan mismatch' }
    $update = & (Join-Path $fixture 'init.ps1') -DryRun -Update
    if (@($update) -notcontains '[DRY RUN] Would update installed winget packages.') { throw 'Update preview mismatch' }
    if ([Convert]::ToBase64String($before) -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes($checkpoint))) { throw 'Preview overwrote checkpoint' }
    foreach ($resume in $true,$false) {
        try { & (Join-Path $fixture 'init.ps1') -Resume:$resume; throw 'Missing refusal' }
        catch { if ($_ -notmatch 'Checkpoint identity|existing checkpoint') { throw } }
    }
    try { & (Join-Path $fixture 'init.ps1') -Profile 'absent-profile' -DryRun; throw 'Missing refusal' }
    catch { if ($_ -notmatch 'Unknown or invalid WinInit profile') { throw } }
    if ([IO.File]::Exists((Join-Path $fixture "wininit.log"))) { throw "Preview wrote a log file" }
    $priorUser = $env:USERPROFILE
    try {
        $env:USERPROFILE = $fixture
        $installDir = Join-Path $fixture 'wininit'
        $null = New-Item -ItemType Directory -Path $installDir
        $saved = Join-Path $installDir 'local-settings.txt'
        Set-Content $saved 'preserve'
        try { & (Join-Path $root 'install.ps1'); throw 'Missing refusal' }
        catch { if ($_ -notmatch 'Destination already exists') { throw } }
        if ([IO.File]::ReadAllText($saved).Trim() -ne 'preserve') { throw 'Existing install lost' }
    } finally { $env:USERPROFILE = $priorUser }
    # Exercise the actual sequential loop in isolation, not a copy or real OS bootstrap.
    $src = Get-Content (Join-Path $root 'init.ps1') -Raw
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($src,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw 'init.ps1 parse failed' }
    # Inspect all built-in module paths, independent of profile or interruption.
    $sources = @($ast)
    foreach ($module in (Get-ChildItem (Join-Path $root 'modules') -File -Filter '*.ps1')) {
        $tokens = $null; $errors = $null
        $sources += [System.Management.Automation.Language.Parser]::ParseFile(
            $module.FullName, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { throw "Cannot parse $($module.Name)" }
    }
    foreach ($source in $sources) {
        $protectionWrites = @($source.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -match '(^|\\)(Set|Add|Remove)-MpPreference$'
        }, $true))
        if ($protectionWrites.Count -ne 0) {
            throw "Deployment must not change Defender preferences: $($source.Extent.File)"
        }
    }
    Write-Output 'PASS: no direct Defender preference writes in bootstrap or built-in modules.'
    $loop = $ast.Find({param($n) $n -is [System.Management.Automation.Language.ForStatementAst] -and
        $n.Extent.Text.Contains('# --- Resume: skip modules')}, $true)
    if (-not $loop) { throw 'Could not isolate sequential module loop' }
    $moduleDir = Join-Path $fixture 'modules'
    $null = New-Item -ItemType Directory -Path $moduleDir
    Set-Content (Join-Path $moduleDir 'first.ps1') "throw 'synthetic module failure'"
    Set-Content (Join-Path $moduleDir 'next.ps1') "throw 'unexpected next module'"
    $loop.Extent.Text.Replace('$PSScriptRoot', '$fixture') | ForEach-Object {
        $modules = @(@{file='first.ps1'},@{file='next.ps1'})
        $moduleEnabled = @{first=$true;next=$true}
        $failed=@();$skipped=@();$modTimings=@();$resumeFromIndex=0;$enabledCount=2
        function Write-ModuleStart {}
        function Write-Log {}
        function Stop-Spinner {}
        function Save-Checkpoint {param($LastCompletedModule,$LastModuleFile,$Status)
            if ($Status -ne 'paused' -or $LastCompletedModule -ne -1) {throw 'Failed module was recorded as complete'}
            $script:observedPause = $true }
        . ([scriptblock]::Create($_))
        if (-not $script:observedPause -or $failed.Count -ne 1 -or $failed[0] -ne 'first.ps1') {throw 'Wrong failure outcome'}
    }
    $sentinel = Join-Path $fixture 'unsynced-document'
    Set-Content $sentinel 'only local copy'
    function Write-Section {}
    function Test-Path { return $false }
    function Get-ItemProperty { [pscustomobject]@{ Personal = 'redirected' } }
    try { & (Join-Path $root 'modules/04-OneDriveRemoval.ps1'); throw 'Missing refusal' }
    catch { if ($_ -notmatch 'Unknown or redirected') { throw } }
    if ([IO.File]::ReadAllText($sentinel).Trim() -ne 'only local copy') { throw 'Lost local data' }
    Write-Output 'PASS: selected preview, update preview, sentinel checksum, explicit/mismatched resume, redirected profile refusal.'
} finally { [IO.Directory]::Delete($fixture, $true) }
