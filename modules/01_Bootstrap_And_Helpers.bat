<# :
@echo off
setlocal EnableDelayedExpansion
set "ONECLICK_CMD_LINE=!CMDCMDLINE!"
setlocal DisableDelayedExpansion
set "SELF_PATH=%~f0"
set "SELF_ARG1=%~1"
set "SELF_ARG2=%~2"
set "SELF_ARG3=%~3"
set "SELF_ARG4=%~4"
cd /d "%SystemRoot%\System32"

if /i "%SystemDrive%"=="X:" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="--help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="/help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="-h" goto :RUN_ELEVATED
if "%SELF_ARG1%"=="/?" goto :RUN_ELEVATED
net session >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED
fltmc >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:SELF_PATH;$a1=[string]$env:SELF_ARG1;$a2=[string]$env:SELF_ARG2;$a3=[string]$env:SELF_ARG3;$a4=[string]$env:SELF_ARG4;$noP=@($a1,$a2,$a3,$a4)|Where-Object{$_ -match '^(?i)(--no-pause|/no-pause|--nopause|/nopause)$'};$staged=$null;try{$isNet=$p.StartsWith('\\');if(-not $isNet){try{$rt=[IO.Path]::GetPathRoot($p);if($rt -and ([IO.DriveInfo]$rt).DriveType -eq 'Network'){$isNet=$true}}catch{}};$target=$p;if($isNet){$bytes=[IO.File]::ReadAllBytes($p);$dirs=@($env:TEMP,(Join-Path $env:LOCALAPPDATA 'Temp'),(Join-Path $env:PUBLIC 'Documents'))|Where-Object{$_ -and (Test-Path -LiteralPath $_)};foreach($d in $dirs){$owned=$false;try{$rt2=[IO.Path]::GetPathRoot($d);if($rt2 -and ([IO.DriveInfo]$rt2).DriveType -eq 'Network'){continue};$cand=Join-Path $d ('OneClick_USB_Stage_'+[guid]::NewGuid().ToString('N')+'.tmp');$tempFile=[IO.File]::Open($cand,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$owned=$true;try{$tempFile.Write($bytes,0,$bytes.Length)}finally{$tempFile.Dispose()};$staged=$cand;break}catch{if($owned){Remove-Item -LiteralPath $cand -Force -ErrorAction SilentlyContinue}}};if(-not $staged){throw 'Cannot stage script from network share to a local temp folder.'};$target=$staged};$q=[string][char]39;$eT=$target.Replace($q,$q+$q);$eO=$p.Replace($q,$q+$q);$e1=$a1.Replace($q,$q+$q);$e2=$a2.Replace($q,$q+$q);$e3=$a3.Replace($q,$q+$q);$e4=$a4.Replace($q,$q+$q);$stFlag=if($staged){'1'}else{'0'};$del=if($staged){'Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue'}else{''};$run='$p='+$q+$eT+$q+';$env:SELF_PATH='+$q+$eO+$q+';$env:SELF_ARG1='+$q+$e1+$q+';$env:SELF_ARG2='+$q+$e2+$q+';$env:SELF_ARG3='+$q+$e3+$q+';$env:SELF_ARG4='+$q+$e4+$q+';$env:ONECLICK_STAGED='+$q+$stFlag+$q+';$env:ONECLICK_UAC_WINDOW='+$q+'1'+$q+';Set-Location (Join-Path $env:SystemRoot '+$q+'System32'+$q+');try{try{$c=[IO.File]::ReadAllText($p,[Text.Encoding]::ASCII)}finally{'+$del+'};Invoke-Expression $c}catch{Write-Host ('+$q+'[FATAL] '+$q+'+$_.Exception.Message) -ForegroundColor Red;Read-Host '+$q+'Press Enter to exit'+$q+'|Out-Null;exit 1}';$b64=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($run));$psExe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe';Start-Process -FilePath $psExe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$b64) -Verb RunAs}catch{if($staged){Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue};$ex=$_.Exception;$w32=if($ex -is [System.ComponentModel.Win32Exception]){$ex}elseif($ex.InnerException -is [System.ComponentModel.Win32Exception]){$ex.InnerException}else{$null};if($w32 -and $w32.NativeErrorCode -eq 1223){exit 0};Write-Host ('[UAC/LAUNCH ERROR] '+$ex.Message) -ForegroundColor Red;if(-not $noP){Read-Host 'Press Enter to exit'|Out-Null};exit 1}"
exit /b %errorlevel%

:RUN_ELEVATED
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "try{$c=[System.IO.File]::ReadAllText($env:SELF_PATH,[System.Text.Encoding]::ASCII);Invoke-Expression $c}catch{Write-Host ('[FATAL] '+$_.Exception.Message) -ForegroundColor Red;exit 1}"
exit /b %errorlevel%
#>

# ==============================================================================
# OneClick USB Booting Helper (CLI Edition)
# 100% Pure ASCII Single Hybrid Batch/PowerShell Utility
# ==============================================================================
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function U([string]$str) {
 if ($null -eq $str) { return "" }
 return [regex]::Replace($str, '\\u([0-9a-fA-F]{4})', {
  param($m)
  [char][Convert]::ToInt32($m.Groups[1].Value, 16)
 })
}

$ErrorActionPreference = "Continue"
$script:ToolVersion = "__TOOL_VERSION__"
$script:BuildDate = "__BUILD_DATE__"
$script:BuildCommit = "__BUILD_COMMIT__"
$script:FirmwareEntryLabel = "OneClick USB Boot"
$script:GptEfiGuid = "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}"
$script:GptRecoveryGuid = "{de94bba4-06d1-4d40-a16a-bfd50179d6ac}"
$script:GptMsrGuid = "{e3c9e316-0b5c-4db8-817d-f92df00215ae}"
$script:MbrEfiFatTypes = @(1, 4, 6, 11, 12, 14, 17, 18, 20, 22, 23, 27, 28, 30, 39, 239)
$script:NativeHelperType = $null
$script:NativeInitAttempted = $false

# Resolve actual Windows system OEM encoding (reads HKLM NLS OEMCP first so en-US regional format on KO Windows still decodes CP949)
function Get-SystemOemEncoding {
 try {
  $nlsOem = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage" -Name "OEMCP" -ErrorAction Stop).OEMCP
  if ($nlsOem -and ([string]$nlsOem) -match "^\d+$" -and [int]$nlsOem -gt 0) {
   return [System.Text.Encoding]::GetEncoding([int]$nlsOem)
  }
 } catch {}
 try {
  $uiCp = [System.Globalization.CultureInfo]::InstalledUICulture.TextInfo.OEMCodePage
  if ($uiCp -gt 0) { return [System.Text.Encoding]::GetEncoding($uiCp) }
 } catch {}
 try {
  $cp = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
  if ($cp -gt 0) { return [System.Text.Encoding]::GetEncoding($cp) }
 } catch {}
 return [System.Text.Encoding]::Default
}

# Pure in-memory P/Invoke helper (zero csc.exe / zero temp DLLs on disk!)
# Provides QueryDosDeviceW (for hidden-ESP HarddiskVolume mapping) and GetConsoleProcessList (for standalone window check)
function Initialize-NativeHelpers {
 if ($script:NativeInitAttempted) { return }
 $script:NativeInitAttempted = $true
 try {
  $asmName = "OneClickUsbNative_" + [guid]::NewGuid().ToString("N")
  $dynAsm = New-Object System.Reflection.AssemblyName($asmName)
  $asmBld = [AppDomain]::CurrentDomain.DefineDynamicAssembly($dynAsm, [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
  $modBld = $asmBld.DefineDynamicModule("Main")
  $typBld = $modBld.DefineType("NativeWin32", "Public,Class")

  $mbDos = $typBld.DefinePInvokeMethod(
   "QueryDosDeviceW",
   "kernel32.dll",
   "Public,Static,PinvokeImpl",
   [System.Reflection.CallingConventions]::Standard,
   [uint32],
   @([string], [System.Text.StringBuilder], [uint32]),
   [System.Runtime.InteropServices.CallingConvention]::Winapi,
   [System.Runtime.InteropServices.CharSet]::Unicode
  )
  $mbDos.SetImplementationFlags($mbDos.GetMethodImplementationFlags() -bor [System.Reflection.MethodImplAttributes]::PreserveSig)

  $mbCon = $typBld.DefinePInvokeMethod(
   "GetConsoleProcessList",
   "kernel32.dll",
   "Public,Static,PinvokeImpl",
   [System.Reflection.CallingConventions]::Standard,
   [uint32],
   @([uint32[]], [uint32]),
   [System.Runtime.InteropServices.CallingConvention]::Winapi,
   [System.Runtime.InteropServices.CharSet]::Auto
  )
  $mbCon.SetImplementationFlags($mbCon.GetMethodImplementationFlags() -bor [System.Reflection.MethodImplAttributes]::PreserveSig)

  $mbFirmware = $typBld.DefinePInvokeMethod(
   "GetFirmwareType", "kernel32.dll", "Public,Static,PinvokeImpl",
   [System.Reflection.CallingConventions]::Standard, [int], @([uint32].MakeByRefType()),
   [System.Runtime.InteropServices.CallingConvention]::Winapi, [System.Runtime.InteropServices.CharSet]::Ansi
  )
  $mbFirmware.SetImplementationFlags($mbFirmware.GetMethodImplementationFlags() -bor [System.Reflection.MethodImplAttributes]::PreserveSig)

  $mbTable = $typBld.DefinePInvokeMethod(
   "GetSystemFirmwareTable", "kernel32.dll", "Public,Static,PinvokeImpl",
   [System.Reflection.CallingConventions]::Standard, [uint32], @([uint32], [uint32], [IntPtr], [uint32]),
   [System.Runtime.InteropServices.CallingConvention]::Winapi, [System.Runtime.InteropServices.CharSet]::Ansi
  )
  $mbTable.SetImplementationFlags($mbTable.GetMethodImplementationFlags() -bor [System.Reflection.MethodImplAttributes]::PreserveSig)

  $mbPriv = $typBld.DefinePInvokeMethod(
   "RtlAdjustPrivilege",
   "ntdll.dll",
   "Public,Static,PinvokeImpl",
   [System.Reflection.CallingConventions]::Standard,
   [int],
   @([uint32], [bool], [bool], [bool].MakeByRefType()),
   [System.Runtime.InteropServices.CallingConvention]::Winapi,
   [System.Runtime.InteropServices.CharSet]::Auto
  )
  $mbPriv.SetImplementationFlags($mbPriv.GetMethodImplementationFlags() -bor [System.Reflection.MethodImplAttributes]::PreserveSig)

  $script:NativeHelperType = $typBld.CreateType()
 } catch {
  $script:NativeHelperType = $null
 }
}

# Enable SeBackupPrivilege(17), SeRestorePrivilege(18), SeShutdownPrivilege(19), and SeSystemEnvironmentPrivilege(22)
function Enable-FirmwarePrivileges {
 Initialize-NativeHelpers
 if (-not $script:NativeHelperType) { return }
 foreach ($privId in @(17, 18, 19, 22)) {
  try {
   $wasEn = $false
   $null = $script:NativeHelperType::RtlAdjustPrivilege([uint32]$privId, $true, $false, [ref]$wasEn)
  } catch {}
 }
}

# Maps "E:" or "Volume{GUID}" -> "\Device\HarddiskVolumeX" for exact hidden-ESP NVRAM matching
function Resolve-DosDeviceTarget([string]$dosDeviceName) {
 if ([string]::IsNullOrWhiteSpace($dosDeviceName)) { return "" }
 Initialize-NativeHelpers
 if (-not $script:NativeHelperType) { return "" }
 try {
  $clean = $dosDeviceName.Trim().TrimEnd('\')
  if ($clean -match '^\\\\\?\\(.+)$') { $clean = $matches[1] }
  foreach ($cap in @(512, 2048)) {
   $sb = New-Object System.Text.StringBuilder $cap
   $rc = $script:NativeHelperType::QueryDosDeviceW($clean, $sb, [uint32]$cap)
   if ($rc -gt 0) {
    $val = $sb.ToString().Trim([char]0).Trim()
    if ($val -match '^(\\Device\\[^\x00\r\n]+)') { return $matches[1] }
    return $val
   }
  }
 } catch {}
 return ""
}

# Detect whether this script owns an ephemeral console window (Explorer double-click or UAC RunAs window)
# vs running inside an existing interactive cmd/PowerShell terminal session
function Test-IsStandaloneConsoleWindow {
 if ($env:ONECLICK_UAC_WINDOW -eq "1") { return $true }
 Initialize-NativeHelpers
 if ($script:NativeHelperType) {
  try {
   $pids = New-Object uint32[] 16
   $cnt = $script:NativeHelperType::GetConsoleProcessList($pids, [uint32]16)
   if ($cnt -eq 1) { return $true }
   if ($cnt -ge 3) { return $false }
   if ($cnt -eq 2) {
    return ([string]$env:ONECLICK_CMD_LINE -match '(?i)(?:^|\s)/c(?:\s|$|")')
   }
  } catch {}
 }
 return $false
}

function Get-NativeSystemDirectory {
 $directory = if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { "Sysnative" } else { "System32" }
 return (Join-Path $env:SystemRoot $directory)
}

# Run native console commands (bcdedit, diskpart, mountvol, shutdown) safely with OEM decoding & timeout
function Invoke-NativeOem([string]$fileName, [string]$arguments = "", [string]$stdinText = $null, [int]$timeoutMs = 30000) {
 $oemEnc = Get-SystemOemEncoding
 $prevOutEnc = $null
 $changedEnc = $false
 try {
  $prevOutEnc = [Console]::OutputEncoding
  if ($prevOutEnc -and $prevOutEnc.CodePage -ne $oemEnc.CodePage) {
   [Console]::OutputEncoding = $oemEnc
   $changedEnc = $true
  }
 } catch {}

 $resolvedExe = $fileName
 if ($fileName -and ($fileName -notmatch "[\\/]")) {
  # Sysnative exposes native tools such as BCDEdit to a 32-bit PowerShell host.
  $sysCand = Join-Path (Get-NativeSystemDirectory) $fileName
  if (Test-Path -LiteralPath $sysCand) { $resolvedExe = $sysCand }
 }

 $psi = New-Object System.Diagnostics.ProcessStartInfo
 $psi.FileName = $resolvedExe
 $psi.Arguments = $arguments
 $psi.UseShellExecute = $false
 $psi.CreateNoWindow = $true
 $psi.RedirectStandardOutput = $true
 $psi.RedirectStandardError = $true
 $psi.StandardOutputEncoding = $oemEnc
 $psi.StandardErrorEncoding = $oemEnc
 if ($null -ne $stdinText) { $psi.RedirectStandardInput = $true }

 $outText = ""
 $errText = ""
 $exitCode = -1
 $proc = $null
 $stdoutReader = $null
 $stderrReader = $null
 $stdinStream = $null
 $started = $false
 try {
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  $started = $proc.Start()
  if (-not $started) { throw "Process did not start: $fileName" }
  $timer = [Diagnostics.Stopwatch]::StartNew()
  $stdoutReader = $proc.StandardOutput
  $stderrReader = $proc.StandardError
  $outTask = $stdoutReader.ReadToEndAsync()
  $errTask = $stderrReader.ReadToEndAsync()
  $inputReady = $true
  if ($null -ne $stdinText) {
   $stdinWriter = $proc.StandardInput
   $stdinStream = $stdinWriter.BaseStream
   $inputTask = $stdinWriter.WriteAsync($stdinText)
   $inputReady = $inputTask.Wait($timeoutMs)
   if ($inputReady) { $stdinWriter.Close() }
  }
  $remaining = [int][Math]::Max(0, $timeoutMs - $timer.ElapsedMilliseconds)
  $exited = $inputReady -and $proc.WaitForExit($remaining)
  $remaining = [int][Math]::Max(0, $timeoutMs - $timer.ElapsedMilliseconds)
  if ($exited -and [Threading.Tasks.Task]::WaitAll(@($outTask, $errTask), $remaining)) {
   $outText = $outTask.Result
   $errText = $errTask.Result
   $exitCode = $proc.ExitCode
  } else {
   $errText = "Command timed out after ${timeoutMs}ms: $fileName $arguments"
   $exitCode = -2
  }
 } catch {
  $errText = $_.Exception.Message
  $exitCode = -1
 } finally {
  if ($proc) {
   if ($started -and $exitCode -lt 0) { try { if (-not $proc.HasExited) { $proc.Kill() } } catch {} }
   foreach ($stream in @($stdinStream, $stdoutReader, $stderrReader)) {
    if ($stream) { try { $stream.Dispose() } catch {} }
   }
   try { $proc.Dispose() } catch {}
  }
  if ($changedEnc -and $null -ne $prevOutEnc) {
   try { [Console]::OutputEncoding = $prevOutEnc } catch {}
  }
 }

 $lines = @()
 if ($outText) { $lines += ($outText -split "`r?`n") }
 if ($errText) { $lines += ($errText -split "`r?`n") }
 return [PSCustomObject]@{
  ExitCode = $exitCode
  StdOut = $outText
  StdErr = $errText
  Lines = $lines
 }
}

function Invoke-SafeRebootCore([string]$shutdownArgs) {
 $shExe = Join-Path $env:SystemRoot "System32\shutdown.exe"
 $res = Invoke-NativeOem $shExe $shutdownArgs
 $detail = ($res.Lines | Where-Object { $_ -and $_.Trim() -ne "" }) -join " "
 return [PSCustomObject]@{
  Success = ($res.ExitCode -eq 0)
  ExitCode = $res.ExitCode
  Output = $detail
 }
}

# Resolve drive letter and physical disk number hosting SELF_PATH (critical when running from data partition of a multi-partition USB)
function Get-SelfHostLocationInfo($inventory = $null) {
 $p = [string]$env:SELF_PATH
 $drvLtr = ""
 $diskNum = -1
 $busType = ""
 if ($p -and (-not $p.StartsWith("\\")) -and ($env:ONECLICK_STAGED -ne "1")) {
  try {
   $rt = [System.IO.Path]::GetPathRoot($p)
   if ($rt -and $rt -match "^([A-Za-z]):") {
    $drvLtr = $matches[1].ToUpper()
    if (-not $inventory) { $inventory = Get-DiskInventory }
    $physicalNumbers = @(Get-DiskNumbersForPath $p $inventory)
    if ($physicalNumbers.Count -eq 1) {
     $diskNum = [int]$physicalNumbers[0]
     $disk = $inventory.Disks | Where-Object Number -eq $diskNum | Select-Object -First 1
     if ($disk) { $busType = [string]$disk.BusType }
    }
   }
  } catch {}
 }
 return [PSCustomObject]@{
  SelfPath = $p
  DriveLetter = $drvLtr
  DiskNumber = $diskNum
  BusType = $busType
 }
}

# Parse bcdedit /enum firmware output (supports both English and Korean Windows)
function Parse-BcdFirmwareLines([array]$lines) {
 $entries = @()
 $currentEntry = $null
 $reId   = "^(identifier|" + (U "\uC2DD\uBCC4\uC790") + ")(?:\s+|\s*:\s*)(\{[^\}]+\})"
 $reDesc = "^(description|" + (U "\uC124\uBA85") + ")(?:\s+|\s*:\s*)(.+)$"
 $rePath = "^(path|" + (U "\uACBD\uB85C") + ")(?:\s+|\s*:\s*)(.+)$"
 $reDev  = "^(device|" + (U "\uC7A5\uCE58") + ")(?:\s+|\s*:\s*)(.+)$"
 $reBSeq = "^(?i)bootsequence(?:\s+|\s*:\s*)(\{[a-z0-9-]+\})$"
 $inBootSequence = $false

 foreach ($line in $lines) {
  $trimmed = ([string]$line).Trim()
  if ($inBootSequence -and $trimmed -match "^\{[a-z0-9-]+\}$") {
   $currentEntry.BootSequenceIds += $trimmed
   continue
  }
  $inBootSequence = $false
  if ($trimmed -match "^-{5,}$") {
   if ($currentEntry -and $currentEntry.Identifier) { $entries += $currentEntry }
   $currentEntry = @{ Identifier = ""; Description = ""; Path = ""; Device = ""; BootSequence = ""; BootSequenceIds = @(); BootSequenceReadable = $true }
  } elseif ($currentEntry) {
   if ($trimmed -match $reId) { $currentEntry.Identifier = $matches[2].Trim() }
   elseif ($trimmed -match $reDesc) { $currentEntry.Description = $matches[2].Trim() }
   elseif ($trimmed -match $rePath) { $currentEntry.Path = $matches[2].Trim() }
   elseif ($trimmed -match $reDev) { $currentEntry.Device = $matches[2].Trim() }
   elseif ($trimmed -match $reBSeq) {
    $currentEntry.BootSequence = $matches[1]
    $currentEntry.BootSequenceIds = @($matches[1])
    $inBootSequence = $true
   } elseif ($trimmed -match "^(?i)bootsequence(?:\s|:|$)") {
    $currentEntry.BootSequenceReadable = $false
   }
  }
 }
 if ($currentEntry -and $currentEntry.Identifier) { $entries += $currentEntry }
 return $entries
}
