# Exercise CMD and Windows PowerShell argument parsing without running restore.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$source = [IO.File]::ReadAllText((Join-Path $repo 'LeiGod-OneClick.ps1'))
$match = [regex]::Match($source, '(?ms)^        \$restoreCmd = @''\r?\n(.*?)\r?\n''@')
if (-not $match.Success) { throw 'Cannot find the restore launcher template.' }
$template = $match.Groups[1].Value
$testRoot = Join-Path $env:TEMP ('cleaner-restore-launcher-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
$probe = @'
param([switch]$Restore, [string]$BackupDir)
$ErrorActionPreference = 'Stop'
try {
    if (-not $Restore) { throw 'Restore switch was lost.' }
    $full = [IO.Path]::GetFullPath($BackupDir).TrimEnd('\')
    $actualDirectory = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\')
    if ($full -ne $actualDirectory) { throw 'Backup directory was changed.' }
    if (-not (Test-Path -LiteralPath (Join-Path $full 'manifest.json'))) { throw 'Manifest cannot be located.' }
    if ($env:CLEANER_LAUNCHER_PHASE -eq 'child') {
        Write-Output 'CHILD_OK'
    } else {
        # Same native argument construction as Request-Elevation, without UAC.
        $env:CLEANER_LAUNCHER_PHASE = 'child'
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Restore -BackupDir "' + $BackupDir + '"'
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Wait -PassThru -NoNewWindow
        if ($child.ExitCode -ne 0) { throw 'Child argument round trip failed.' }
        Write-Output 'PARENT_OK'
    }
    exit 0
} catch { Write-Output $_.Exception.Message; exit 5 }
'@
$passed = 0
try {
    $unicodeName = 'with spaces ' + [char]0x96F7 + [char]0x795E
    foreach ($name in @('simple', $unicodeName)) {
        $dir = Join-Path $testRoot $name
        $null = New-Item -ItemType Directory -Path $dir -Force
        [IO.File]::WriteAllText((Join-Path $dir 'LeiGod-OneClick.ps1'), $probe, $utf8)
        [IO.File]::WriteAllText((Join-Path $dir 'manifest.json'), '{}', $utf8)
        [IO.File]::WriteAllText((Join-Path $dir 'restore.cmd'), ($template -replace '\r?\n', "`r`n") + "`r`n", $utf8)
        $env:CLEANER_LAUNCHER_PHASE = ''
        $output = @(& cmd.exe /d /c ('"' + (Join-Path $dir 'restore.cmd') + '"') 2>&1)
        if ($LASTEXITCODE -ne 0 -or $output -notcontains 'PARENT_OK' -or $output -notcontains 'CHILD_OK') { throw ('Fixed launcher failed: ' + ($output -join ' ')) }
        $passed++

        # Confirm that the original trailing-backslash launcher reproduces the bug.
        $broken = $template.Replace('-BackupDir "%~dp0."', '-BackupDir "%~dp0"')
        if ($broken -eq $template) { throw 'The expected fix is missing from the generated launcher.' }
        [IO.File]::WriteAllText((Join-Path $dir 'old.cmd'), ($broken -replace '\r?\n', "`r`n") + "`r`n", $utf8)
        $env:CLEANER_LAUNCHER_PHASE = ''
        $null = & cmd.exe /d /c ('"' + (Join-Path $dir 'old.cmd') + '"') 2>&1
        if ($LASTEXITCODE -ne 5) { throw 'The original bug was not reproduced.' }
        $passed++
    }
    $tokens = $null; $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'LeiGod-OneClick.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'The main script has syntax errors.' }
    $passed++
    Write-Output ('PASS: {0} checks; CMD and child-process argument parsing; spaces and Unicode; no client changes.' -f $passed)
} finally {
    Remove-Item Env:\CLEANER_LAUNCHER_PHASE -ErrorAction SilentlyContinue
    $resolved = [IO.Path]::GetFullPath($testRoot)
    $prefix = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\cleaner-restore-launcher-'
    if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe cleanup path.' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
