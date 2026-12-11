[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'Build-Tool.ps1')
$version = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim()
$exe = Join-Path $repoRoot "dist\OneClick_USB_Boot_v$version.exe"
$unitSuite = Join-Path $repoRoot 'tests\OneClickUsbBoot.Tests\bin\Release\OneClickUsbBoot.Tests.exe'
& $unitSuite
if ($LASTEXITCODE -ne 0) { throw "C# unit tests failed ($LASTEXITCODE)." }

function Assert-Check {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    Write-Host "[PASS] $Message"
}

function Invoke-ReadOnlyCli {
    param([string]$Executable, [string]$Options, [string]$WorkingDirectory = $repoRoot)

    $processInfo = New-Object Diagnostics.ProcessStartInfo
    $processInfo.FileName = $Executable
    $processInfo.Arguments = $Options
    $processInfo.WorkingDirectory = $WorkingDirectory
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    $processInfo.StandardOutputEncoding = $utf8
    $processInfo.StandardErrorEncoding = $utf8

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $process = [Diagnostics.Process]::Start($processInfo)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(90000)) {
            $process.Kill()
            throw "CLI timed out: $Options"
        }
        $watch.Stop()
        if ($stderr.GetAwaiter().GetResult()) { throw "Unexpected CLI stderr: $Options" }
        [pscustomobject]@{ Output = $stdout.GetAwaiter().GetResult(); ExitCode = $process.ExitCode; Milliseconds = $watch.Elapsed.TotalMilliseconds }
    } finally {
        $process.Dispose()
    }
}

$bytes = [IO.File]::ReadAllBytes($exe)
$peHeader = [BitConverter]::ToInt32($bytes, 0x3C)
$optionalHeader = $peHeader + 24
$peType = [BitConverter]::ToUInt16($bytes, $optionalHeader)
$comDirectory = $optionalHeader + $(if ($peType -eq 0x10B) { 96 } else { 112 }) + 14 * 8
Assert-Check (([BitConverter]::ToUInt16($bytes, 0) -eq 0x5A4D) -and
    ([BitConverter]::ToUInt32($bytes, $peHeader) -eq 0x4550) -and
    ($peType -in 0x10B, 0x20B) -and ([BitConverter]::ToUInt16($bytes, $optionalHeader + 68) -eq 3) -and
    ([BitConverter]::ToUInt32($bytes, $comDirectory) -gt 0)) 'PE console executable with CLR header'

$publishedHash = ((Get-Content -LiteralPath (Join-Path $repoRoot 'dist\SHA256SUMS.txt') -Raw).Trim() -split '  ', 2)
Assert-Check (($publishedHash[0] -ieq (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash) -and
    ($publishedHash[1] -ceq (Split-Path -Leaf $exe))) 'SHA256SUMS.txt matches the published executable'

$cliPassed = 0
$statusRun = Invoke-ReadOnlyCli -Executable $exe -Options '--status --json --no-pause'
$status = $statusRun.Output | ConvertFrom-Json
Assert-Check (($statusRun.ExitCode -eq 0) -and ($status.Mode -ceq 'status') -and
    ($status.EngineVersion -ceq $version) -and ($status.ApiVersion -ceq '2.0') -and
    ($status.Snapshot.Decision.Rule -in 1..4)) 'Status JSON envelope, engine/API versions and rule'
$cliPassed++
Write-Host ('[STARTUP] --status --json --no-pause {0:F1} ms' -f $statusRun.Milliseconds)

$helpRun = Invoke-ReadOnlyCli -Executable $exe -Options '--help'
$helpOptions = @('--status', '--dry-run', '--json', '--target-disk', '--delay', '--no-pause',
    '--ramdisk', '--no-ramdisk', '--cleanup-ramdisk', '--help', '--version')
$missingOptions = @($helpOptions | Where-Object { $helpRun.Output -notmatch [regex]::Escape($_) })
Assert-Check (($helpRun.ExitCode -eq 0) -and ($missingOptions.Count -eq 0) -and
    ($helpRun.Output -match '\p{IsHangulSyllables}')) 'Help lists every option in UTF-8'
$cliPassed++

$versionRun = Invoke-ReadOnlyCli -Executable $exe -Options '--status --version --no-pause'
Assert-Check (($versionRun.ExitCode -eq 0) -and ($versionRun.Output.Contains("v$version (API 2.0)"))) 'Version option'
$cliPassed++

$targetRun = Invoke-ReadOnlyCli -Executable $exe -Options '/status --target-disk 2147483647 /delay=0 /nopause'
Assert-Check (($targetRun.ExitCode -eq 0) -and
    ($targetRun.Output -match 'Rule 1 -> WARN_NO_USB \(TARGET_USB_NOT_FOUND\)')) 'Status aliases, target disk selection and text result'
$cliPassed++

$dryRun = Invoke-ReadOnlyCli -Executable $exe -Options '-n --json --target-disk 2147483647 -t 60 --no-ramdisk'
$dryJson = $dryRun.Output | ConvertFrom-Json
Assert-Check (($dryRun.ExitCode -eq 1) -and ($dryJson.Mode -ceq 'dry-run') -and
    ($dryJson.Snapshot.TargetDisk -eq 2147483647) -and ($dryJson.Snapshot.Decision.Rule -eq 1) -and
    ($dryJson.Snapshot.Decision.ReasonCode -ceq 'TARGET_USB_NOT_FOUND') -and
    (-not $dryJson.Snapshot.Decision.CanFallbackToRamdisk)) 'Dry-run aliases, Rule 1 JSON exit code and RAMDISK opt-out'
$cliPassed++

$boundedDelay = Invoke-ReadOnlyCli -Executable $exe -Options '--delay=99999999999999 -s --json'
Assert-Check (($boundedDelay.ExitCode -eq 0) -and
    (($boundedDelay.Output | ConvertFrom-Json).Mode -ceq 'status')) 'Oversized delay is accepted and clamped'
$cliPassed++

$forcedRun = Invoke-ReadOnlyCli -Executable $exe -Options '--dry-run --json --target-disk 2147483647 --ramdisk'
$forcedJson = $forcedRun.Output | ConvertFrom-Json
Assert-Check (($forcedRun.ExitCode -eq 1) -and ($forcedJson.Error -ceq 'RAMDISK_INCOMPATIBLE_MEDIA') -and
    ($forcedJson.Snapshot.Decision.Rule -eq 1)) 'Forced RAMDISK diagnostic rejects an incompatible target'
$cliPassed++

$invalidModes = @(
    @{ Options = '--json'; Argument = '--json' }
    @{ Options = '--status --json --unknown'; Argument = '--unknown' }
    @{ Options = '--status --json --target-disk'; Argument = '--target-disk' }
    @{ Options = '--status --json --target-disk 2147483648'; Argument = '--target-disk' }
    @{ Options = '--status --json --target-disk -1'; Argument = '--target-disk' }
    @{ Options = '--status --json --delay -1'; Argument = '--delay' }
    @{ Options = '--status --json --ramdisk --no-ramdisk'; Argument = '--ramdisk / --no-ramdisk' }
    @{ Options = '--dry-run --json --cleanup-ramdisk'; Argument = '--cleanup-ramdisk' }
)
foreach ($invalidMode in $invalidModes) {
    $invalidRun = Invoke-ReadOnlyCli -Executable $exe -Options $invalidMode.Options
    $invalidJson = $invalidRun.Output | ConvertFrom-Json
    Assert-Check (($invalidRun.ExitCode -eq 1) -and ($invalidJson.ApiVersion -ceq '2.0') -and
        ($invalidJson.Error -ceq 'INVALID_ARGUMENT') -and ($invalidJson.Argument -ceq $invalidMode.Argument)) "Invalid options return JSON ($($invalidMode.Options))"
    $cliPassed++
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$smokeDir = Join-Path $tempRoot ('OneClickUsbBoot-smoke-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -Path $smokeDir -ItemType Directory
$eventPrefix = Split-Path -Leaf $smokeDir
$fileName = (-join ([char[]]@(0xC6D0, 0xD074, 0xB9AD))) + ' USB ' +
    (-join ([char[]]@(0xBD80, 0xD305))) + ' (' + (-join ([char[]]@(0xD14C, 0xC2A4, 0xD2B8))) + ').exe'
$smokeExe = Join-Path $smokeDir $fileName
$watcher = $null
$subscriptions = @('Created', 'Changed', 'Deleted', 'Renamed', 'Error')
try {
    Copy-Item -LiteralPath $exe -Destination $smokeExe
    [IO.File]::SetAttributes($smokeExe, [IO.FileAttributes]::ReadOnly)
    $before = Get-Item -LiteralPath $smokeExe
    $beforeHash = (Get-FileHash -LiteralPath $smokeExe -Algorithm SHA256).Hash
    $watcher = New-Object IO.FileSystemWatcher $smokeDir
    $watcher.IncludeSubdirectories = $true
    $watcher.NotifyFilter = [IO.NotifyFilters]'FileName, DirectoryName, Attributes, LastWrite, Size, CreationTime'
    foreach ($subscription in $subscriptions) {
        $null = Register-ObjectEvent -InputObject $watcher -EventName $subscription -SourceIdentifier "$eventPrefix-$subscription"
    }
    $watcher.EnableRaisingEvents = $true

    $smoke = Invoke-ReadOnlyCli -Executable $smokeExe -Options '--dry-run --no-pause' -WorkingDirectory $smokeDir
    $validDryRun = ($smoke.ExitCode -eq 0 -and $smoke.Output -match '\[DRY-RUN\]') -or
        ($smoke.ExitCode -eq 1 -and $smoke.Output -match '\[\uACBD\uACE0\]')
    Assert-Check ($validDryRun -and ($smoke.Output -notmatch '\[\uC624\uB958\]')) 'Korean filename (spaces and parentheses) and read-only executable dry-run'
    $cliPassed++

    $null = Wait-Event -Timeout 1
    $writes = @(Get-Event | Where-Object { $_.SourceIdentifier -like "$eventPrefix-*" })
    $after = Get-Item -LiteralPath $smokeExe
    $entries = @(Get-ChildItem -LiteralPath $smokeDir -Force)
    Assert-Check (($writes.Count -eq 0) -and ($entries.Count -eq 1) -and
        ($after.Length -eq $before.Length) -and ($after.LastWriteTimeUtc -eq $before.LastWriteTimeUtc) -and
        ($after.Attributes -band [IO.FileAttributes]::ReadOnly) -and
        ((Get-FileHash -LiteralPath $smokeExe -Algorithm SHA256).Hash -ceq $beforeHash)) 'Zero Write: 0 bytes written to the launch folder'
    $cliPassed++
} finally {
    if ($watcher) { $watcher.Dispose() }
    foreach ($subscription in $subscriptions) {
        Unregister-Event -SourceIdentifier "$eventPrefix-$subscription" -ErrorAction SilentlyContinue
    }
    Get-Event | Where-Object { $_.SourceIdentifier -like "$eventPrefix-*" } | Remove-Event
    $resolvedSmokeDir = (Resolve-Path -LiteralPath $smokeDir).ProviderPath
    $tempPrefix = $tempRoot.TrimEnd('\') + '\'
    if (-not $resolvedSmokeDir.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolvedSmokeDir) -cne $eventPrefix) {
        throw 'Temporary smoke folder resolved outside its expected location.'
    }
    Remove-Item -LiteralPath $resolvedSmokeDir -Recurse -Force
}

Write-Host "[ALL TESTS PASSED] $cliPassed CLI checks, PE header and SHA-256."
