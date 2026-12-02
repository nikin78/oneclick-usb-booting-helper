<# :
@echo off
setlocal EnableDelayedExpansion
set "ONECLICK_CMD_LINE=!CMDCMDLINE!"
setlocal DisableDelayedExpansion
set "SELF_PATH=%~f0"
set "ONECLICK_ARG_COUNT=0"
set "ONECLICK_JSON="
set "ONECLICK_DIAGNOSTIC="
set "ONECLICK_NO_PAUSE="
:COLLECT_ARGS
if "%~1"=="" goto :ARGS_READY
set /a ONECLICK_ARG_COUNT+=1 >nul
set "SELF_ARG%ONECLICK_ARG_COUNT%=%~1"
if /i "%~1"=="--json" set "ONECLICK_JSON=1"
for %%A in (--status /status -s --dry-run /dry-run --dryrun /dryrun -n) do if /i "%~1"=="%%A" set "ONECLICK_DIAGNOSTIC=1"
for %%A in (--no-pause /no-pause --nopause /nopause) do if /i "%~1"=="%%A" set "ONECLICK_NO_PAUSE=1"
shift
goto :COLLECT_ARGS

:ARGS_READY
cd /d "%SystemRoot%\System32"

if defined ONECLICK_JSON goto :RUN_ELEVATED
if defined ONECLICK_DIAGNOSTIC if defined ONECLICK_NO_PAUSE goto :RUN_ELEVATED
if /i "%SystemDrive%"=="X:" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="--help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="/help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="-h" goto :RUN_ELEVATED
if "%SELF_ARG1%"=="/?" goto :RUN_ELEVATED
net session >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED
fltmc >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:SELF_PATH;$cli=@(for($i=1;$i -le [int]$env:ONECLICK_ARG_COUNT;$i++){[Environment]::GetEnvironmentVariable('SELF_ARG'+$i)});$noP=$cli|Where-Object{$_ -match '^(?i)(--no-pause|/no-pause|--nopause|/nopause)$'};$staged=$null;try{$isNet=$p.StartsWith('\\');if(-not $isNet){try{$rt=[IO.Path]::GetPathRoot($p);if($rt -and ([IO.DriveInfo]$rt).DriveType -eq 'Network'){$isNet=$true}}catch{}};$target=$p;if($isNet){$bytes=[IO.File]::ReadAllBytes($p);$dirs=@($env:TEMP,(Join-Path $env:LOCALAPPDATA 'Temp'),(Join-Path $env:PUBLIC 'Documents'))|Where-Object{$_ -and (Test-Path -LiteralPath $_)};foreach($d in $dirs){$owned=$false;try{$rt2=[IO.Path]::GetPathRoot($d);if($rt2 -and ([IO.DriveInfo]$rt2).DriveType -eq 'Network'){continue};$cand=Join-Path $d ('OneClick_USB_Stage_'+[guid]::NewGuid().ToString('N')+'.tmp');$tempFile=[IO.File]::Open($cand,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$owned=$true;try{$tempFile.Write($bytes,0,$bytes.Length)}finally{$tempFile.Dispose()};$staged=$cand;break}catch{if($owned){Remove-Item -LiteralPath $cand -Force -ErrorAction SilentlyContinue}}};if(-not $staged){throw 'Cannot stage script from network share to a local temp folder.'};$target=$staged};$q=[string][char]39;$eT=$target.Replace($q,$q+$q);$eO=$p.Replace($q,$q+$q);$argSetup='$env:ONECLICK_ARG_COUNT='+$cli.Count+';';for($i=0;$i -lt $cli.Count;$i++){$argSetup+='$env:SELF_ARG'+($i+1)+'='+$q+$cli[$i].Replace($q,$q+$q)+$q+';'};$stFlag=if($staged){'1'}else{'0'};$del=if($staged){'Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue'}else{''};$run='$p='+$q+$eT+$q+';$env:SELF_PATH='+$q+$eO+$q+';'+$argSetup+'$env:ONECLICK_STAGED='+$q+$stFlag+$q+';$env:ONECLICK_UAC_WINDOW='+$q+'1'+$q+';Set-Location (Join-Path $env:SystemRoot '+$q+'System32'+$q+');try{try{$c=[IO.File]::ReadAllText($p,[Text.Encoding]::ASCII)}finally{'+$del+'};Invoke-Expression $c}catch{Write-Host ('+$q+'[FATAL] '+$q+'+$_.Exception.Message) -ForegroundColor Red;Read-Host '+$q+'Press Enter to exit'+$q+'|Out-Null;exit 1}';$b64=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($run));$psExe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe';Start-Process -FilePath $psExe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$b64) -Verb RunAs}catch{if($staged){Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue};$ex=$_.Exception;$w32=if($ex -is [System.ComponentModel.Win32Exception]){$ex}elseif($ex.InnerException -is [System.ComponentModel.Win32Exception]){$ex.InnerException}else{$null};if($w32 -and $w32.NativeErrorCode -eq 1223){exit 0};Write-Host ('[UAC/LAUNCH ERROR] '+$ex.Message) -ForegroundColor Red;if(-not $noP){Read-Host 'Press Enter to exit'|Out-Null};exit 1}"
exit /b %errorlevel%

:RUN_ELEVATED
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "try{$c=[System.IO.File]::ReadAllText($env:SELF_PATH,[System.Text.Encoding]::ASCII);Invoke-Expression $c}catch{Write-Host ('[FATAL] '+$_.Exception.Message) -ForegroundColor Red;exit 1}"
exit /b %errorlevel%
#>
# ==============================================================================
# Module 01: Shared PowerShell helpers for the boot engine and CLI
# ==============================================================================
function U([string]$str) {
 if ($null -eq $str) { return "" }
 return [regex]::Replace($str, '\\u([0-9a-fA-F]{4})', {
  param($m)
  [char][Convert]::ToInt32($m.Groups[1].Value, 16)
 })
}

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

# Run native commands with a timeout and default to OEM decoding.
function Invoke-NativeOem([string]$fileName, [string]$arguments = "", [string]$stdinText = $null, [int]$timeoutMs = 30000, [Text.Encoding]$stdoutEncoding = $null) {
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
 $psi.StandardOutputEncoding = if ($stdoutEncoding) { $stdoutEncoding } else { $oemEnc }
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
# ==============================================================================
# Module 02: Read-Only Disk Classification, UASP PnP Lookup & Safe Hidden-ESP Probe
# ==============================================================================

$script:NativeStorageInitAttempted = $false

# Native storage queries return fixed-width IOCTL records and release all handles locally.
function Initialize-NativeStorage {
 if ('OneClickStorage.Native' -as [type]) { return $true }
 if ($script:NativeStorageInitAttempted) { return $false }
 $script:NativeStorageInitAttempted = $true
 try {
  $compiler = New-Object System.CodeDom.Compiler.CompilerParameters
  $compiler.CompilerOptions = '/langversion:5'
  [void]$compiler.ReferencedAssemblies.Add('System.dll')
  Add-Type -Language CSharp -CompilerParameters $compiler -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace OneClickStorage
{
 public sealed class Disk
 {
  public int Number = -1;
  public string Path = "";
  public string FriendlyName = "";
  public string PnpDeviceId = "";
  public string ContainerId = "";
  public string BusType = "Unknown";
  public bool UsbAncestor;
  public string ArrivalState = "Unknown";
  public bool IsRemovable;
  public bool IsReadOnly;
  public bool IsOnline = true;
  public bool NeedsFallback;
  public long Size;
  public int LogicalSectorSize;
 }

 public sealed class Partition
 {
  public int PartitionNumber;
  public long Offset;
  public long Size;
  public string GptType = "";
  public string Guid = "";
  public int? MbrType;
  public bool IsActive;
 }

 public sealed class Layout
 {
  public string PartitionStyle;
  public uint DiskSignature;
  public Partition[] Partitions;
 }

 public sealed class Extent
 {
  public int DiskNumber;
  public long Offset = -1;
 }

 public sealed class Volume
 {
  public string VolumePath;
  public string[] AccessPaths;
  public Extent[] Extents;
  public int PartitionNumber;
  public string FileSystem;
  public string FileSystemLabel;
 }

 public static class Native
 {
  private static readonly IntPtr InvalidHandle = new IntPtr(-1);
  private const uint GenericRead = 0x80000000;
  private const uint StorageGetDeviceNumber = 0x002d1080;
  private const uint StorageQueryProperty = 0x002d1400;
  private const uint DiskGetGeometryEx = 0x000700a0;
  private const uint DiskGetAttributes = 0x000700f0;
  private const uint DiskIsWritable = 0x00070024;
  private const uint DiskGetLayoutEx = 0x00070050;
  private const uint VolumeGetDiskExtents = 0x00560000;
  private const int ErrorNoMoreItems = 259;
  private const int ErrorInsufficientBuffer = 122;
  private const int ErrorMoreData = 234;

  [StructLayout(LayoutKind.Sequential)]
  private struct DeviceInterfaceData
  {
   public int Size;
   public Guid ClassGuid;
   public uint Flags;
   public IntPtr Reserved;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct DeviceInfoData
  {
   public int Size;
   public Guid ClassGuid;
   public uint DevInst;
   public IntPtr Reserved;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct DevPropKey
  {
   public Guid FormatId;
   public uint PropertyId;

   public DevPropKey(string format, uint property)
   {
    FormatId = new Guid(format);
    PropertyId = property;
   }
  }

  [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern IntPtr SetupDiGetClassDevsW(ref Guid classGuid, string enumerator, IntPtr parent, uint flags);

  [DllImport("setupapi.dll", SetLastError = true)]
  private static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr device, ref Guid classGuid, uint index, ref DeviceInterfaceData data);

  [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref DeviceInterfaceData data, IntPtr detail, int size, out int needed, IntPtr device);

  [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref DeviceInterfaceData data, IntPtr detail, int size, out int needed, ref DeviceInfoData device);

  [DllImport("setupapi.dll")]
  private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

  [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
  private static extern uint CM_Get_Device_IDW(uint node, StringBuilder id, uint capacity, uint flags);

  [DllImport("cfgmgr32.dll")]
  private static extern uint CM_Get_Parent(out uint parent, uint node, uint flags);

  [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
  private static extern uint CM_Get_DevNode_PropertyW(uint node, ref DevPropKey key, out uint type, [Out] byte[] data, ref uint size, uint flags);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern IntPtr CreateFileW(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);

  [DllImport("kernel32.dll")]
  private static extern bool CloseHandle(IntPtr handle);

  [DllImport("kernel32.dll", SetLastError = true)]
  private static extern bool DeviceIoControl(IntPtr handle, uint code, byte[] source, int sourceSize, [Out] byte[] target, int targetSize, out int returned, IntPtr overlapped);

  [DllImport("kernel32.dll")]
  private static extern ulong GetTickCount64();

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern IntPtr FindFirstVolumeW(StringBuilder volume, int capacity);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern bool FindNextVolumeW(IntPtr search, StringBuilder volume, int capacity);

  [DllImport("kernel32.dll")]
  private static extern bool FindVolumeClose(IntPtr search);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  private static extern bool GetVolumePathNamesForVolumeNameW(string volume, [Out] char[] paths, int capacity, out int needed);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
  private static extern bool GetVolumePathNameW(string path, StringBuilder root, int capacity);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
  private static extern bool GetVolumeNameForVolumeMountPointW(string root, StringBuilder volume, int capacity);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
  private static extern bool GetVolumeInformationW(string root, StringBuilder label, int labelSize, IntPtr serial, IntPtr componentLength, IntPtr flags, StringBuilder fs, int fsSize);

  [DllImport("kernel32.dll")]
  public static extern uint GetLogicalDrives();

  [StructLayout(LayoutKind.Sequential)]
  private struct NetResource
  {
   public uint Scope, Type, DisplayType, Usage;
   public IntPtr LocalName, RemoteName, Comment, Provider;
  }

  [DllImport("mpr.dll", ExactSpelling = true)]
  private static extern uint WNetOpenEnumW(uint scope, uint type, uint usage, IntPtr resource, out IntPtr handle);

  [DllImport("mpr.dll", ExactSpelling = true)]
  private static extern uint WNetEnumResourceW(IntPtr handle, ref uint count, IntPtr buffer, ref uint size);

  [DllImport("mpr.dll")]
  private static extern uint WNetCloseEnum(IntPtr handle);

  public static string[] ReadNetworkDriveLetters()
  {
   List<string> letters = new List<string>();
   int entrySize = Marshal.SizeOf(typeof(NetResource));
   // RESOURCE_CONNECTED and RESOURCE_REMEMBERED in the caller's logon session.
   foreach (uint scope in new uint[] { 1, 3 })
   {
    IntPtr handle;
    if (WNetOpenEnumW(scope, 1, 0, IntPtr.Zero, out handle) != 0) continue;
    IntPtr buffer = IntPtr.Zero;
    try
    {
     uint capacity = 16384;
     buffer = Marshal.AllocHGlobal((int)capacity);
     while (true)
     {
      uint count = uint.MaxValue;
      uint size = capacity;
      uint result = WNetEnumResourceW(handle, ref count, buffer, ref size);
      if (result == 234 && size > capacity && size <= 1048576)
      {
       buffer = Marshal.ReAllocHGlobal(buffer, (IntPtr)(int)size);
       capacity = size;
       continue;
      }
      if (result != 0 || count == 0 || count > capacity / entrySize) break;
      for (int index = 0; index < count; index++)
      {
       NetResource entry = (NetResource)Marshal.PtrToStructure(IntPtr.Add(buffer, index * entrySize), typeof(NetResource));
       string localName = Marshal.PtrToStringUni(entry.LocalName);
       if (!String.IsNullOrEmpty(localName)) letters.Add(localName);
      }
     }
    }
    finally
    {
     if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer);
     WNetCloseEnum(handle);
    }
   }
   return letters.ToArray();
  }

  [DllImport("kernel32.dll")]
  private static extern bool SetThreadErrorMode(uint mode, out uint oldMode);

  private static IntPtr Open(string path, uint access)
  {
   // Share read, write and delete with the OS; this tool opens only query/read handles.
   return CreateFileW(path, access, 7, IntPtr.Zero, 3, 0, IntPtr.Zero);
  }

  private static byte[] Query(IntPtr handle, uint code, byte[] source, int size, bool retry, out int error)
  {
   while (true)
   {
    byte[] data = new byte[size];
    int returned;
    if (DeviceIoControl(handle, code, source, source == null ? 0 : source.Length, data, size, out returned, IntPtr.Zero))
    {
     error = 0;
     if (returned < 0 || returned > size) return null;
     Array.Resize(ref data, returned);
     return data;
    }
    error = Marshal.GetLastWin32Error();
    if (!retry || size >= 1024 * 1024 || (error != ErrorInsufficientBuffer && error != ErrorMoreData)) return null;
    size *= 2;
   }
  }

  private static string ReadGuid(byte[] data, int offset)
  {
   byte[] guid = new byte[16];
   Array.Copy(data, offset, guid, 0, guid.Length);
   return new Guid(guid).ToString("B");
  }

  private static string DescriptorString(byte[] descriptor, int fieldOffset)
  {
   int offset = BitConverter.ToInt32(descriptor, fieldOffset);
   if (offset < 36 || offset >= descriptor.Length) return "";
   int end = Array.IndexOf(descriptor, (byte)0, offset);
   return end < 0 ? "" : Encoding.ASCII.GetString(descriptor, offset, end - offset).Trim();
  }

  private static string DeviceId(uint node)
  {
   StringBuilder id = new StringBuilder(512);
   return CM_Get_Device_IDW(node, id, (uint)id.Capacity, 0) == 0 ? id.ToString() : "";
  }

  private static byte[] DeviceProperty(uint node, DevPropKey key, uint expectedType, int capacity)
  {
   byte[] data = new byte[capacity];
   uint size = (uint)capacity;
   uint type;
   if (CM_Get_DevNode_PropertyW(node, ref key, out type, data, ref size, 0) != 0 || type != expectedType || size > capacity) return null;
   Array.Resize(ref data, (int)size);
   return data;
  }

  public static string ClassifyArrival(long arrivalFileTime, long bootFileTime, long nowFileTime)
  {
   if (arrivalFileTime <= 0 || bootFileTime <= 0 || bootFileTime > nowFileTime || arrivalFileTime > nowFileTime)
    return "Unknown";
   // Allow PnP enumeration to finish for devices connected while Windows starts.
   return arrivalFileTime - bootFileTime <= 45 * TimeSpan.TicksPerSecond ? "AtBoot" : "AfterBoot";
  }

  private static void ReadPnp(Disk disk, uint node, long bootFileTime, long nowFileTime)
  {
   disk.PnpDeviceId = DeviceId(node);
   byte[] container = DeviceProperty(node, new DevPropKey("8c7ed206-3f8a-4827-b3ab-ae9e1faefc6c", 2), 13, 16);
   if (container != null && container.Length == 16) disk.ContainerId = ReadGuid(container, 0);

   byte[] arrival = DeviceProperty(node, new DevPropKey("83da6326-97a6-4088-9453-a1923f573b29", 102), 16, 8);
   if (arrival != null && arrival.Length == 8)
    disk.ArrivalState = ClassifyArrival(BitConverter.ToInt64(arrival, 0), bootFileTime, nowFileTime);

   uint parent = node;
   for (int i = 0; i < 64; i++)
   {
    string id = i == 0 ? disk.PnpDeviceId : DeviceId(parent);
    if (id.StartsWith(@"USB\", StringComparison.OrdinalIgnoreCase) ||
        id.StartsWith(@"USBSTOR\", StringComparison.OrdinalIgnoreCase) ||
        id.StartsWith(@"USB4\", StringComparison.OrdinalIgnoreCase))
    {
     disk.UsbAncestor = true;
     break;
    }
    if (CM_Get_Parent(out parent, parent, 0) != 0) break;
   }
  }

  private static Disk ReadDisk(string path)
  {
   Disk disk = new Disk();
   disk.Path = path;
   IntPtr handle = Open(path, 0);
   if (handle == InvalidHandle)
   {
    disk.NeedsFallback = true;
    return disk;
   }
   try
   {
    int error;
    byte[] number = Query(handle, StorageGetDeviceNumber, null, 12, false, out error);
    if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
     disk.Number = BitConverter.ToInt32(number, 4);

    byte[] descriptor = Query(handle, StorageQueryProperty, new byte[12], 1024, true, out error);
    if (descriptor != null && descriptor.Length >= 36)
    {
     string[] busNames = { "Unknown", "SCSI", "ATAPI", "ATA", "1394", "SSA", "Fibre", "USB", "RAID", "iSCSI", "SAS", "SATA", "SD", "MMC", "Virtual", "File Backed Virtual", "Spaces", "NVMe", "SCM", "UFS", "NVMe-oF" };
     int bus = BitConverter.ToInt32(descriptor, 28);
     if (bus >= 0 && bus < busNames.Length) disk.BusType = busNames[bus];
     disk.IsRemovable = descriptor[10] != 0;
     disk.FriendlyName = (DescriptorString(descriptor, 12) + " " + DescriptorString(descriptor, 16)).Trim();
    }

    byte[] geometry = Query(handle, DiskGetGeometryEx, null, 256, false, out error);
    bool noMedia = error == 21 || error == 1112;
    if (geometry != null && geometry.Length >= 32)
    {
     disk.LogicalSectorSize = BitConverter.ToInt32(geometry, 20);
     disk.Size = BitConverter.ToInt64(geometry, 24);
    }
    byte[] attributes = Query(handle, DiskGetAttributes, null, 16, false, out error);
    if (attributes != null && attributes.Length >= 16)
    {
     long flags = BitConverter.ToInt64(attributes, 8);
     disk.IsOnline = (flags & 1) == 0;
     disk.IsReadOnly = (flags & 2) != 0;
    }
    Query(handle, DiskIsWritable, null, 0, false, out error);
    disk.IsReadOnly |= error == 19;
    disk.NeedsFallback = disk.Number < 0 || (disk.IsOnline && !noMedia && (disk.Size <= 0 || disk.BusType == "Unknown"));
    return disk;
   }
   finally { CloseHandle(handle); }
  }

  public static Disk[] ReadDisks()
  {
   Guid diskClass = new Guid("53f56307-b6bf-11d0-94f2-00a0c91efb8b");
   List<Disk> disks = new List<Disk>();
   DateTime now = DateTime.UtcNow;
   long bootFileTime = now.AddMilliseconds(-(double)GetTickCount64()).ToFileTimeUtc();
   IntPtr set = SetupDiGetClassDevsW(ref diskClass, null, IntPtr.Zero, 0x12);
   if (set == InvalidHandle) throw new Win32Exception();
   try
   {
    for (uint index = 0; ; index++)
    {
     DeviceInterfaceData iface = new DeviceInterfaceData();
     iface.Size = Marshal.SizeOf(typeof(DeviceInterfaceData));
     if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref diskClass, index, ref iface))
     {
      if (Marshal.GetLastWin32Error() == ErrorNoMoreItems) break;
      throw new Win32Exception();
     }

     int needed;
     SetupDiGetDeviceInterfaceDetailW(set, ref iface, IntPtr.Zero, 0, out needed, IntPtr.Zero);
     if (needed < 8 || needed > 65536)
     {
      disks.Add(new Disk { NeedsFallback = true });
      continue;
     }

     IntPtr detail = Marshal.AllocHGlobal(needed);
     try
     {
      // Detail cbSize is 8 (64-bit) or 6 (32-bit Unicode); path starts at byte 4 on both.
      Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
      DeviceInfoData info = new DeviceInfoData();
      info.Size = Marshal.SizeOf(typeof(DeviceInfoData));
      if (SetupDiGetDeviceInterfaceDetailW(set, ref iface, detail, needed, out needed, ref info))
      {
       Disk disk = ReadDisk(Marshal.PtrToStringUni(IntPtr.Add(detail, 4)));
       ReadPnp(disk, info.DevInst, bootFileTime, DateTime.UtcNow.ToFileTimeUtc());
       disks.Add(disk);
      }
      else
       disks.Add(new Disk { NeedsFallback = true });
     }
     finally { Marshal.FreeHGlobal(detail); }
    }
    return disks.ToArray();
   }
   finally { SetupDiDestroyDeviceInfoList(set); }
  }

  public static Disk ReadDiskByNumber(int diskNumber)
  {
   if (diskNumber < 0) return null;
   Disk disk = ReadDisk(@"\\.\PhysicalDrive" + diskNumber);
   return disk.Number == diskNumber ? disk : null;
  }

  public static Layout ReadLayout(int diskNumber)
  {
   if (diskNumber < 0) return null;
   string path = @"\\.\PhysicalDrive" + diskNumber;
   IntPtr handle = Open(path, GenericRead);
   if (handle == InvalidHandle) handle = Open(path, 0);
   if (handle == InvalidHandle) return null;
   try
   {
    int error;
    byte[] data = Query(handle, DiskGetLayoutEx, null, 4096, true, out error);
    return DecodeLayout(data);
   }
   finally { CloseHandle(handle); }
  }

  public static Layout DecodeLayout(byte[] data)
  {
   // DRIVE_LAYOUT_INFORMATION_EX and PARTITION_INFORMATION_EX have no pointers.
   // Windows aligns the LARGE_INTEGER/ULONGLONG fields at 8 bytes on x86 and x64.
   const int headerSize = 48;
   const int partitionSize = 144;
   if (data == null || data.Length < headerSize) return null;
   int style = BitConverter.ToInt32(data, 0);
   int count = BitConverter.ToInt32(data, 4);
   if (style < 0 || style > 2 || count < 0 || count > (data.Length - headerSize) / partitionSize) return null;
   List<Partition> partitions = new List<Partition>();
   for (int i = 0; i < count; i++)
   {
    int entry = headerSize + i * partitionSize;
    int entryStyle = BitConverter.ToInt32(data, entry);
    int number = BitConverter.ToInt32(data, entry + 24);
    long length = BitConverter.ToInt64(data, entry + 16);
    if (number <= 0 || length <= 0 || entryStyle != style || style == 2) continue;
    Partition part = new Partition();
    part.PartitionNumber = number;
    part.Offset = BitConverter.ToInt64(data, entry + 8);
    part.Size = length;
    if (style == 1)
    {
     part.GptType = ReadGuid(data, entry + 32);
     part.Guid = ReadGuid(data, entry + 48);
    }
    else
    {
     part.MbrType = data[entry + 32];
     if (part.MbrType == 0 || part.MbrType == 5 || part.MbrType == 15 || part.MbrType == 133) continue;
     part.IsActive = data[entry + 33] != 0;
    }
    partitions.Add(part);
   }
   return new Layout
   {
    PartitionStyle = style == 1 ? "GPT" : (style == 0 ? "MBR" : "RAW"),
    DiskSignature = style == 0 ? BitConverter.ToUInt32(data, 8) : 0,
    Partitions = partitions.ToArray()
   };
  }

  private static string[] VolumePaths(string volume)
  {
   char[] paths = new char[256];
   int needed;
   if (!GetVolumePathNamesForVolumeNameW(volume, paths, paths.Length, out needed))
   {
    if (needed <= paths.Length || needed > 65536) return new string[0];
    paths = new char[needed];
    if (!GetVolumePathNamesForVolumeNameW(volume, paths, paths.Length, out needed)) return new string[0];
   }
   return new string(paths).Split(new char[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
  }

  private static Volume ReadVolume(string root, string device, string[] paths)
  {
   List<Extent> extents = new List<Extent>();
   int partition = 0;
   IntPtr handle = Open(device, 0);
   if (handle == InvalidHandle) return null;
   try
   {
    int error;
    byte[] data = Query(handle, VolumeGetDiskExtents, null, 256, true, out error);
    if (data != null && data.Length >= 8)
    {
     int count = BitConverter.ToInt32(data, 0);
     // VOLUME_DISK_EXTENTS and DISK_EXTENT have the same layout on x86 and x64.
     if (count < 0 || count > (data.Length - 8) / 24) return null;
     for (int i = 0; i < count; i++)
     {
      int offset = 8 + i * 24;
      extents.Add(new Extent { DiskNumber = BitConverter.ToInt32(data, offset), Offset = BitConverter.ToInt64(data, offset + 8) });
     }
    }

    byte[] number = Query(handle, StorageGetDeviceNumber, null, 12, false, out error);
    if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
    {
     int disk = BitConverter.ToInt32(number, 4);
     if (disk >= 0 && (extents.Count == 0 || (extents.Count == 1 && extents[0].DiskNumber == disk)))
     {
      partition = BitConverter.ToInt32(number, 8);
      if (extents.Count == 0 && partition > 0) extents.Add(new Extent { DiskNumber = disk });
     }
    }
   }
   finally { CloseHandle(handle); }

   if (extents.Count == 0) return null;
   StringBuilder label = new StringBuilder(261);
   StringBuilder fs = new StringBuilder(261);
   uint oldMode;
   bool errorModeChanged = SetThreadErrorMode(1, out oldMode);
   try
   {
    if (!GetVolumeInformationW(root, label, label.Capacity, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, fs, fs.Capacity))
    {
     label.Length = 0;
     fs.Length = 0;
    }
   }
   finally
   {
    if (errorModeChanged)
    {
     uint ignored;
     SetThreadErrorMode(oldMode, out ignored);
    }
   }

   return new Volume
   {
    VolumePath = root.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase) ? root : "",
    AccessPaths = paths, Extents = extents.ToArray(), PartitionNumber = partition,
    FileSystem = fs.ToString(), FileSystemLabel = label.ToString()
   };
  }

  public static Volume[] ReadVolumes()
  {
   StringBuilder name = new StringBuilder(1024);
   List<Volume> volumes = new List<Volume>();
   IntPtr search = FindFirstVolumeW(name, name.Capacity);
   if (search == InvalidHandle) throw new Win32Exception();
   try
   {
    do
    {
     string volumeName = name.ToString();
     Volume volume = ReadVolume(volumeName, volumeName.TrimEnd('\\'), VolumePaths(volumeName));
     if (volume != null) volumes.Add(volume);
    } while (FindNextVolumeW(search, name, name.Capacity));
    if (Marshal.GetLastWin32Error() != 18) throw new Win32Exception();
    return volumes.ToArray();
   }
   finally { FindVolumeClose(search); }
  }

  public static Volume ReadVolumeForPath(string path)
  {
   if (path.StartsWith(@"\Device\HarddiskVolume", StringComparison.OrdinalIgnoreCase))
   {
    string device = @"\\?\GLOBALROOT" + path;
    return ReadVolume(device + @"\", device, new string[0]);
   }
   StringBuilder root = new StringBuilder(32768);
   if (!GetVolumePathNameW(path, root, root.Capacity)) return null;
   string mount = root.ToString();
   StringBuilder name = new StringBuilder(1024);
   if (GetVolumeNameForVolumeMountPointW(mount, name, name.Capacity))
   {
    string volumeName = name.ToString();
    return ReadVolume(volumeName, volumeName.TrimEnd('\\'), VolumePaths(volumeName));
   }
   if (mount.Length == 3 && mount[1] == ':' && mount[2] == '\\')
    return ReadVolume(mount, @"\\.\" + mount.Substring(0, 2), new string[] { mount });
   return null;
  }
 }
}
'@
  return $true
 } catch {
  Write-Verbose ("Native storage initialization failed: " + $_.Exception.Message)
  return $false
 }
}

# Parse 'diskpart -> list disk' output (English and Korean Windows/WinPE)
function Parse-DiskpartListDisk([array]$lines) {
 $disks = @()
 $gptColIdx = -1
 $reDiskWord = "(?:Disk|" + (U "\uB514\uC2A4\uD06C") + ")"
 $reOnline = "^(Online|" + (U "\uC628\uB77C\uC778") + ")$"

 foreach ($line in $lines) {
  $s = [string]$line
  if ($gptColIdx -lt 0 -and $s -match "\bGpt\b") {
   $gptColIdx = $s.IndexOf("Gpt")
  }
  if ($s -match ("^\s*" + $reDiskWord + "\s+(\d+)\s+(\S+)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)(.*)$")) {
   $diskNum = [int]$matches[1]
   $status = $matches[2].Trim()
   $sizeStr = $matches[3].Trim()
   $tail = $matches[5]
   $isGpt = $false
   if ($gptColIdx -ge 0 -and $s.Length -gt $gptColIdx) {
    $sliceStart = [Math]::Max(0, $gptColIdx - 2)
    if ($s.Substring($sliceStart) -match "\*") { $isGpt = $true }
   } elseif ($tail -match "\*") {
    $isGpt = $true
   }
   $sizeGB = 0.0
   if ($sizeStr -match "^(\d+)\s*([KMGT]?B)$") {
    $num = [double]$matches[1]
    switch ($matches[2].ToUpper()) {
     "TB" { $sizeGB = [math]::Round($num * 1024, 1) }
     "GB" { $sizeGB = [math]::Round($num, 1) }
     "MB" { $sizeGB = [math]::Round($num / 1024, 2) }
     default { $sizeGB = 0.0 }
    }
   }
   $disks += [PSCustomObject]@{
    Number = $diskNum
    Status = $status
    IsOnline = ($status -match $reOnline)
    SizeGB = $sizeGB
    Size = [int64]($sizeGB * 1GB)
    PartitionStyle = if ($isGpt) { "GPT" } else { "MBR" }
   }
  }
 }
 return $disks
}

# Parse 'diskpart -> detail disk' output
function Parse-DiskpartDetailDisk([array]$lines) {
 $model = "Disk"
 $busType = "Unknown"
 $partStyle = ""
 $isReadOnly = $false
 $isBoot = $false
 $isSystem = $false
 $driveLetters = @()
 $reBootDisk = "^(Boot Disk|" + (U "\uBD80\uD305\s*\uB514\uC2A4\uD06C") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reVolume = "^\*?\s*(?:Volume|" + (U "\uBCFC\uB968") + ")\s+\d+\s+"
 $reSystemVolume = "\s(?:System|" + (U "\uC2DC\uC2A4\uD15C") + ")$"
 $reBootVolume = "\s(?:Boot|" + (U "\uBD80\uD305") + ")$"
 $reTypeLine = "^(Type|" + (U "\uC720\uD615") + ")\s*:\s*(.+)$"
 $reDiskIdLine = "^(Disk ID|" + (U "\uB514\uC2A4\uD06C") + "\s*ID)\s*:\s*(.+)$"
 $reRoLine = "^(Current Read-only State|Read-only|" + (U "\uD604\uC7AC \uC77D\uAE30 \uC804\uC6A9 \uC0C1\uD0DC") + "|" + (U "\uC77D\uAE30 \uC804\uC6A9") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reSkipHeader = "^(Microsoft DiskPart|Copyright|On computer|DISKPART>|Disk \d+ is now|\d+\s*" + (U "\uB514\uC2A4\uD06C") + "|" + (U "\uCEF4\uD4E8\uD130") + "|" + (U "\uB514\uC2A4\uD06C") + "\s+\d+)"
 $foundDiskId = $false

 foreach ($line in $lines) {
  $t = ([string]$line).Trim()
  if (-not $t) { continue }
  if ($t -match $reDiskIdLine) {
   $idVal = $matches[2].Trim()
   if ($idVal -match "^\{[0-9a-fA-F-]+\}$") { $partStyle = "GPT" }
   elseif ($idVal -match "^[0-9a-fA-F]{6,8}$") { $partStyle = "MBR" }
   $foundDiskId = $true
  } elseif ($t -match $reTypeLine) {
   $busType = $matches[2].Trim()
  } elseif ($t -match $reRoLine) {
   $isReadOnly = $true
  } elseif ($t -match $reBootDisk) {
   $isBoot = $true
  } elseif ($t -match $reVolume) {
   if ($t -match ($reVolume + "([A-Z])\s{2,}")) { $driveLetters += $matches[1].ToUpperInvariant() }
   if ($t -match $reBootVolume) { $isBoot = $true }
   if ($t -match $reSystemVolume) { $isSystem = $true }
  } elseif (-not $foundDiskId -and $model -eq "Disk") {
   if ($t -notmatch $reSkipHeader) {
    $model = $t
   }
  }
 }

 $isBridgeModel = ($model -match "(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)")
 return [PSCustomObject]@{
  FriendlyName = $model
  BusType = $busType
  IsUsb = (($busType -match "USB|SD|MMC|1394") -or $isBridgeModel)
  IsReadOnly = $isReadOnly
  IsBoot = $isBoot
  IsSystem = $isSystem
  DriveLetters = $driveLetters
  PartitionStyle = $partStyle
 }
}

# Parse 'diskpart -> list partition' output
function Parse-DiskpartListPartition([array]$lines) {
 $parts = @()
 $rePartWord = "(?:Partition|" + (U "\uD30C\uD2F0\uC158") + ")"
 $reSys = "^(System|" + (U "\uC2DC\uC2A4\uD15C") + ")$"
 $rePri = "^(Primary|" + (U "\uC8FC") + ")$"

 foreach ($line in $lines) {
  $s = [string]$line
  if ($s -match ("^\s*" + $rePartWord + "\s+(\d+)\s+(.+?)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)")) {
   $pNum = [int]$matches[1]
   $pType = $matches[2].Trim()
   $pSize = $matches[3].Trim()
   $sizeMB = 0.0
   if ($pSize -match "^(\d+)\s*([KMGT]?B)$") {
    $n = [double]$matches[1]
    switch ($matches[2].ToUpper()) {
     "TB" { $sizeMB = $n * 1024 * 1024 }
     "GB" { $sizeMB = $n * 1024 }
     "MB" { $sizeMB = $n }
     "KB" { $sizeMB = [math]::Round($n / 1024, 2) }
     default { $sizeMB = 0.0 }
    }
   }
   $parts += [PSCustomObject]@{
    PartitionNumber = $pNum
    TypeText = $pType
    IsEsp = ($pType -match $reSys)
    IsPrimary = ($pType -match $rePri)
    SizeMB = $sizeMB
    Size = [int64]($sizeMB * 1MB)
   }
  }
 }
 return $parts
}

# Parse 'diskpart -> detail partition' output
function Parse-DiskpartDetailPartition([array]$lines) {
 $isActive = $false
 $gptType = ""
 $mbrType = $null
 $offset = $null
 $driveLetter = ""
 $ltrColIdx = -1
 $reActive = "^(Active|" + (U "\uD65C\uC131") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reVolLine = "^\*?\s*(Volume|" + (U "\uBCFC\uB968") + ")\s+\d+"
 $reLtrHdr = "\b(Ltr|" + (U "\uBB38\uC790") + ")\b"
 $reType = "^(?:Type|" + (U "\uC720\uD615") + ")\s*:\s*"
 $reOffset = "^(?:Offset in Bytes|" + (U "[^:]*\uC624\uD504\uC14B[^:]*") + ")\s*:\s*(\d+)\s*$"

 foreach ($line in $lines) {
  $s = [string]$line
  $t = $s.Trim()
  if ($t -match $reActive) { $isActive = $true }
  if ($t -match ($reType + "\{?([0-9a-f-]{36})\}?$")) { $gptType = "{" + $matches[1] + "}" }
  elseif ($t -match ($reType + "([0-9a-f]{2})$")) { $mbrType = [Convert]::ToInt32($matches[1], 16) }
  if ($t -match $reOffset) { $offset = [int64]$matches[1] }
  if ($ltrColIdx -lt 0 -and $s -match $reLtrHdr) {
   $ltrColIdx = $s.IndexOf($matches[1])
  }
  if ($s -match $reVolLine) {
   if ($s -match ("^\*?\s*(?:Volume|" + (U "\uBCFC\uB968") + ")\s+\d+\s{1,6}([A-Z])\s{2,}")) {
    $driveLetter = $matches[1]
   } elseif ($ltrColIdx -ge 0 -and $s.Length -gt $ltrColIdx) {
    $seg = $s.Substring($ltrColIdx, [Math]::Min(3, $s.Length - $ltrColIdx)).Trim()
    if ($seg -match "^[A-Z]$") { $driveLetter = $seg }
   }
  }
 }

 return [PSCustomObject]@{
  IsActive = $isActive
  IsEspGuid = ($gptType -eq $script:GptEfiGuid)
  GptType = $gptType
  MbrType = $mbrType
  Offset = $offset
  DriveLetter = $driveLetter
 }
}

# Fast filesystem probe supporting both standard paths (C:\, W:\) and unmounted \\?\Volume{GUID}\ paths
function Test-FsEntryExists([string]$fullPath) {
 if ([string]::IsNullOrWhiteSpace($fullPath)) { return $false }
 try {
  return ([System.IO.File]::Exists($fullPath) -or [System.IO.Directory]::Exists($fullPath))
 } catch {
  return $false
 }
}

function Get-NativeDiskList {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadDisks() }
}

function Get-NativeDiskByNumber([int]$diskNumber) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadDiskByNumber($diskNumber) }
}

function Get-NativeDiskLayout([int]$diskNumber) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadLayout($diskNumber) }
}

function Get-NativeVolumeList {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadVolumes() }
}

function Get-NativeVolumeForPath([string]$path) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadVolumeForPath($path) }
}

function Get-DiskInventory {
 $nativeDisks = @()
 $volumes = @()
 try { $nativeDisks = @(Get-NativeDiskList) } catch { Write-Verbose $_.Exception.Message }
 try { $volumes = @(Get-NativeVolumeList) } catch { Write-Verbose $_.Exception.Message }

 $needsDiskpart = ($nativeDisks.Count -eq 0 -or @($nativeDisks | Where-Object NeedsFallback).Count -gt 0)
 $byNumber = @{}
 foreach ($disk in $nativeDisks) {
  if ($disk.Number -lt 0) { continue }
  $byNumber[[int]$disk.Number] = [PSCustomObject]@{
   Number = [int]$disk.Number
   FriendlyName = [string]$disk.FriendlyName
   Size = [int64]$disk.Size
   BusType = [string]$disk.BusType
   PartitionStyle = "Unknown"
   Path = [string]$disk.Path
   PnpDeviceId = [string]$disk.PnpDeviceId
   ContainerId = [string]$disk.ContainerId
   UsbAncestor = [bool]$disk.UsbAncestor
   ArrivalState = if ($disk.PSObject.Properties["ArrivalState"] -and $disk.ArrivalState) { [string]$disk.ArrivalState } else { "Unknown" }
   WasPresentAtOsBoot = ($disk.PSObject.Properties["ArrivalState"] -and $disk.ArrivalState -eq "AtBoot")
   IsRemovable = [bool]$disk.IsRemovable
   IsReadOnly = [bool]$disk.IsReadOnly
   IsOnline = [bool]$disk.IsOnline
   IsBoot = $false
   IsSystem = $false
   DriveLetters = @()
  }
 }

 if ($needsDiskpart) {
  $list = Invoke-NativeOem "diskpart.exe" "" ("list disk" + [Environment]::NewLine + "exit" + [Environment]::NewLine)
  if ($list.ExitCode -eq 0) {
   foreach ($listed in @(Parse-DiskpartListDisk $list.Lines)) {
    $number = [int]$listed.Number
    if (-not $listed.IsOnline -or $listed.Size -le 0) { continue }
    $detailRes = Invoke-NativeOem "diskpart.exe" "" ("select disk $number" + [Environment]::NewLine + "detail disk" + [Environment]::NewLine + "exit" + [Environment]::NewLine)
    if ($detailRes.ExitCode -ne 0) { continue }
    $detail = Parse-DiskpartDetailDisk $detailRes.Lines
    if (-not $byNumber.ContainsKey($number)) {
     $byNumber[$number] = [PSCustomObject]@{
      Number = $number; FriendlyName = ""; Size = 0L; BusType = "Unknown"; PartitionStyle = "Unknown"
      Path = ""; PnpDeviceId = ""; ContainerId = ""; UsbAncestor = $false; ArrivalState = "Unknown"; WasPresentAtOsBoot = $false
      IsRemovable = $false; IsReadOnly = $false; IsOnline = $true; IsBoot = $false; IsSystem = $false; DriveLetters = @()
     }
    }
    $disk = $byNumber[$number]
    if ($disk.BusType -eq "Unknown") {
     $descriptor = $null
     try { $descriptor = Get-NativeDiskByNumber $number } catch { Write-Verbose $_.Exception.Message }
     if ($descriptor) {
      $disk.BusType = $descriptor.BusType
      $disk.FriendlyName = $descriptor.FriendlyName
      $disk.Size = $descriptor.Size
      $disk.IsRemovable = $descriptor.IsRemovable
      $disk.IsReadOnly = $descriptor.IsReadOnly
      $disk.IsOnline = $descriptor.IsOnline
     }
    }
    if (-not $disk.FriendlyName) { $disk.FriendlyName = $detail.FriendlyName }
    if ($disk.Size -le 0) { $disk.Size = $listed.Size }
    if ($disk.BusType -eq "Unknown") { $disk.BusType = $detail.BusType }
    $disk.PartitionStyle = if ($detail.PartitionStyle) { $detail.PartitionStyle } else { $listed.PartitionStyle }
    $disk.IsReadOnly = $disk.IsReadOnly -or $detail.IsReadOnly
    $disk.IsBoot = $detail.IsBoot
    $disk.IsSystem = $detail.IsSystem
    $disk.DriveLetters = @($detail.DriveLetters)
   }
  }
 }
 return [PSCustomObject]@{
  Disks = @($byNumber.Values | Where-Object { $_.IsOnline -and $_.Size -gt 0 } | Sort-Object Number)
  Volumes = $volumes
  Partitions = @{}
  UsedFallback = $needsDiskpart
 }
}

function Get-DiskNumbersForPath([string]$path, $inventory = $null) {
 if (-not $path) { return }
 $volume = $null
 try { $volume = Get-NativeVolumeForPath $path } catch { Write-Verbose $_.Exception.Message }
 if ($volume) {
  return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique)
 }
 if (-not $inventory) { return }
 if ($path -match '^\\Device\\HarddiskVolume\d+$') {
  $volume = $inventory.Volumes | Where-Object { (Resolve-DosDeviceTarget $_.VolumePath) -eq $path } | Select-Object -First 1
  if ($volume) { return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique) }
  return
 }
 if ($path -notmatch "^[A-Za-z]:\\") { return }

 # Use the longest known mount path. A folder mount need not reside on its root drive.
 $bestPathLength = 0
 foreach ($candidate in $inventory.Volumes) {
  foreach ($mount in $candidate.AccessPaths) {
   if ($mount.Length -gt $bestPathLength -and $path.StartsWith($mount, [StringComparison]::OrdinalIgnoreCase)) {
    $volume = $candidate
    $bestPathLength = $mount.Length
   }
  }
 }
 if ($volume) { return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique) }
 $letter = $path.Substring(0, 1)
 return @($inventory.Disks | Where-Object { $_.DriveLetters -contains $letter } | Select-Object -ExpandProperty Number -Unique)
}

function Get-DiskPartitionsNormalized([int]$diskNum, $inventory = $null) {
 if ($diskNum -lt 0) { return }
 if (-not $inventory) { $inventory = Get-DiskInventory }
 if ($inventory.Partitions.ContainsKey($diskNum)) { return $inventory.Partitions[$diskNum] }

 $layout = $null
 try { $layout = Get-NativeDiskLayout $diskNum } catch { Write-Verbose $_.Exception.Message }
 $parts = @()
 $diskpartParts = @{}
 if ($layout) {
  $disk = $inventory.Disks | Where-Object Number -eq $diskNum | Select-Object -First 1
  if ($disk) { $disk.PartitionStyle = $layout.PartitionStyle }
  $parts = @($layout.Partitions)
 }
 if (-not $layout -or ($parts.Count -gt 0 -and $inventory.Volumes.Count -eq 0)) {
  $inventory.UsedFallback = $true
  $nl = [Environment]::NewLine
  $list = Invoke-NativeOem "diskpart.exe" "" ("select disk $diskNum" + $nl + "list partition" + $nl + "exit" + $nl)
  if ($list.ExitCode -eq 0) {
   foreach ($listed in @(Parse-DiskpartListPartition $list.Lines)) {
    $detailRes = Invoke-NativeOem "diskpart.exe" "" ("select disk $diskNum" + $nl + "select partition $($listed.PartitionNumber)" + $nl + "detail partition" + $nl + "exit" + $nl)
    if ($detailRes.ExitCode -ne 0) { continue }
    $detail = Parse-DiskpartDetailPartition $detailRes.Lines
    if ($null -ne $detail.MbrType -and $detail.MbrType -in @(0, 5, 15, 133)) { continue }
    $diskpartParts[[int]$listed.PartitionNumber] = [PSCustomObject]@{
     PartitionNumber = $listed.PartitionNumber
     Size = $listed.Size
     Offset = $detail.Offset
     GptType = if ($detail.GptType) { $detail.GptType } elseif ($listed.IsEsp) { $script:GptEfiGuid } else { "" }
     Guid = ""
     MbrType = $detail.MbrType
     IsActive = $detail.IsActive
     DriveLetter = $detail.DriveLetter
    }
   }
  }
  if (-not $layout) { $parts = @($diskpartParts.Values) }
 }

 $volumes = @($inventory.Volumes | Where-Object { $_.Extents.Count -eq 1 -and $_.Extents[0].DiskNumber -eq $diskNum })
 $normalized = @(foreach ($part in ($parts | Sort-Object PartitionNumber)) {
  $volume = $volumes | Where-Object {
   $extent = $_.Extents[0]
   if ($null -ne $part.Offset -and $extent.Offset -ge 0) { $extent.Offset -eq $part.Offset }
   else { $_.PartitionNumber -gt 0 -and $_.PartitionNumber -eq $part.PartitionNumber }
  } | Select-Object -First 1
  $diskpartPart = $diskpartParts[[int]$part.PartitionNumber]
  $letter = ""
  if ($diskpartPart -and ($null -eq $part.Offset -or $diskpartPart.Offset -eq $part.Offset)) {
   $letter = [string]$diskpartPart.DriveLetter
  }
  if (-not $volume -and $letter) {
   try {
    $mapped = Get-NativeVolumeForPath ('{0}:\' -f $letter)
    if ($mapped -and $mapped.Extents.Count -eq 1 -and $mapped.Extents[0].DiskNumber -eq $diskNum -and
        ($mapped.Extents[0].Offset -eq $part.Offset -or ($mapped.Extents[0].Offset -lt 0 -and $mapped.PartitionNumber -eq $part.PartitionNumber))) {
     $volume = $mapped
    }
   } catch { Write-Verbose $_.Exception.Message }
  }
  if ($volume) {
   $driveRoot = $volume.AccessPaths | Where-Object { $_ -match "^[A-Za-z]:\\$" } | Select-Object -First 1
   if ($driveRoot) { $letter = $driveRoot.Substring(0, 1).ToUpperInvariant() }
  }
  $volPath = if ($volume) { [string]$volume.VolumePath } else { "" }
  $paths = @()
  if ($volPath) { $paths += $volPath }
  if ($volume) { $paths += $volume.AccessPaths }
  if ($letter -and ($paths -notcontains "${letter}:\")) { $paths += "${letter}:\" }
  $ntName = if ($volPath) { Resolve-DosDeviceTarget $volPath } else { "" }
  if (-not $ntName -and $letter) { $ntName = Resolve-DosDeviceTarget "${letter}:" }
  $fileSystem = if ($volume) { [string]$volume.FileSystem } else { "" }
  $fileSystemLabel = if ($volume) { [string]$volume.FileSystemLabel } else { "" }
  if ($letter -and (-not $fileSystem -or -not $fileSystemLabel)) {
   try {
    $drive = New-Object System.IO.DriveInfo $letter
    if ($drive.IsReady) {
     if (-not $fileSystem) { $fileSystem = $drive.DriveFormat }
     if (-not $fileSystemLabel) { $fileSystemLabel = $drive.VolumeLabel }
    }
   } catch {}
  }
  [PSCustomObject]@{
   PartitionNumber = [int]$part.PartitionNumber
   Offset = $part.Offset
   DiskSignature = if ($layout -and $layout.PartitionStyle -eq "MBR" -and $layout.PSObject.Properties["DiskSignature"]) { $layout.DiskSignature } else { $null }
   Size = [int64]$part.Size
   DriveLetter = $letter
   VolumePath = $volPath
   AccessPaths = $paths
   NtDevice = $ntName
   FileSystem = $fileSystem
   FileSystemLabel = $fileSystemLabel
   GptType = [string]$part.GptType
   Guid = [string]$part.Guid
   MbrType = $part.MbrType
   IsEsp = ($part.GptType -eq $script:GptEfiGuid)
   IsActive = [bool]$part.IsActive
  }
 })
 $inventory.Partitions[$diskNum] = $normalized
 return $normalized
}

# Correlate present disk device nodes with USB container information.
function Get-UsbPnpDiskLookup([array]$disks) {
 $map = @{}
 $baseContainer = "{00000000-0000-0000-ffff-ffffffffffff}"
 $usbContainers = @{}
 foreach ($usbSubPath in @("SYSTEM\CurrentControlSet\Enum\USB", "SYSTEM\CurrentControlSet\Enum\USBSTOR", "SYSTEM\CurrentControlSet\Enum\USB4")) {
  $usbRoot = $null
  try {
   $usbRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($usbSubPath)
   if ($usbRoot) {
    foreach ($vidName in $usbRoot.GetSubKeyNames()) {
     $vidKey = $null
     try {
      $vidKey = $usbRoot.OpenSubKey($vidName)
      if ($vidKey) {
       foreach ($instName in $vidKey.GetSubKeyNames()) {
        $instKey = $null
        try {
         $instKey = $vidKey.OpenSubKey($instName)
         if ($instKey) {
          $cidRaw = $instKey.GetValue("ContainerID")
          if ($cidRaw) {
           $cid = ([string]$cidRaw).Trim().ToLower()
           if ($cid -and $cid -ne $baseContainer) {
            $usbContainers[$cid] = [string]$instKey.GetValue("Service")
           }
          }
         }
        } finally { if ($instKey) { $instKey.Dispose() } }
       }
      }
     } finally { if ($vidKey) { $vidKey.Dispose() } }
    }
   }
  } catch {} finally { if ($usbRoot) { $usbRoot.Dispose() } }
 }

 $bridgeRegex = "(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)"
 foreach ($disk in $disks) {
  $pnpId = [string]$disk.PnpDeviceId
  $model = [string]$disk.FriendlyName
  $cid = [string]$disk.ContainerId
  if (-not $cid -and $pnpId) {
   try {
    $devKey = Get-ItemProperty -LiteralPath ("HKLM:\SYSTEM\CurrentControlSet\Enum\" + $pnpId) -ErrorAction Stop
    $cid = [string]$devKey.ContainerID
   } catch {}
  }

  $tokens = @()
  if ($pnpId -match "(?i)VEN_([^&\\]+)") {
   $vendor = ($matches[1] -replace "_+", " ").Trim()
   if ($vendor.Length -ge 3 -and $vendor -notmatch "^(?i)(NVMe|ATA|SCSI|MSFT|USB|Disk|Generic|Realtek)$") { $tokens += $vendor }
  }
  if ($pnpId -match "(?i)PROD_([^&\\]+)") {
   $product = ($matches[1] -replace "_+", " ").Trim()
   if ($product.Length -ge 3 -and $product -notmatch "^(?i)(USB\s*Flash\s*Drive|Virtual\s*Disk|Disk)$") { $tokens += $product }
  }

  $matchedContainer = ($cid -and $usbContainers.ContainsKey($cid))
  $map[[int]$disk.Number] = [PSCustomObject]@{
   IsExternalUsb = ($disk.UsbAncestor -or $matchedContainer -or
                    $pnpId -match "^(?i)(USBSTOR|USB|USB4|SD|MMC|SBP2)\\" -or
                    $disk.Path -match "(?i)USBSTOR|UASP")
   IsInternalContainer = ($cid -eq $baseContainer)
   IsBridgeModel = ($model -match $bridgeRegex -or $pnpId -match $bridgeRegex)
   PnpTokens = @($tokens | Select-Object -Unique)
  }
 }
 return $map
}

function Test-SiblingPartitionsForWinPE([array]$parts) {
 foreach ($p in $parts) {
  $rootsToCheck = New-Object System.Collections.ArrayList
  if ($p.DriveLetter -and (Test-FsEntryExists "$($p.DriveLetter):\")) {
   [void]$rootsToCheck.Add("$($p.DriveLetter):")
   try {
    $di = New-Object System.IO.DriveInfo ($p.DriveLetter)
    if ($di.IsReady -and $di.VolumeLabel -match "^(?i)(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|HBCD_PE|ESD-USB|ESD-ISO)$") {
     return $true
    }
   } catch {}
  }
  if ($p.PSObject.Properties["VolumePath"] -and $p.VolumePath -and (Test-FsEntryExists $p.VolumePath)) {
   [void]$rootsToCheck.Add($p.VolumePath.TrimEnd('\'))
  }
  foreach ($rt in $rootsToCheck) {
   if ((Test-FsEntryExists "$rt\sources\boot.wim") -or
       (Test-FsEntryExists "$rt\sources\install.wim") -or
       (Test-FsEntryExists "$rt\sources\install.esd") -or
       (Test-FsEntryExists "$rt\ventoy\ventoy.json") -or
       (Test-FsEntryExists "$rt\ventoy.dat") -or
       (Test-FsEntryExists "$rt\EFI\Rufus") -or
       (Test-FsEntryExists "$rt\PhoenixPE.cfg") -or
       (Test-FsEntryExists "$rt\PhoenixPE.ini") -or
       (Test-FsEntryExists "$rt\HBCD_PE.ini") -or
       ((Test-FsEntryExists "$rt\boot\boot.sdi") -and (Test-FsEntryExists "$rt\sources")) -or
       ((Test-FsEntryExists "$rt\bootmgr.efi") -and (Test-FsEntryExists "$rt\sources"))) {
    return $true
   }
  }
 }
 return $false
}

# Apply the same protection and media classification to native and diskpart records.
function Get-ClassifiedDisks([bool]$isWinPE = $false, $inventory = $null) {
 if (-not $inventory) { $inventory = Get-DiskInventory }
 $usbDisks = @()
 $internalDisks = @()
 $pnpMap = Get-UsbPnpDiskLookup $inventory.Disks
 $osDisks = @()
 $systemDisks = @()
 $selfDiskNum = -1
 if (-not $isWinPE) {
  $osRoot = [string]$env:SystemDrive + "\"
  $osDisks = @(Get-DiskNumbersForPath $osRoot $inventory)
  try {
   $systemDevice = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\Setup" -Name SystemPartition -ErrorAction Stop).SystemPartition
   if ($systemDevice -match '^\\Device\\HarddiskVolume\d+$') {
    $systemDisks = @(Get-DiskNumbersForPath $systemDevice $inventory)
   }
  } catch {}
  $selfDiskNum = [int](Get-SelfHostLocationInfo $inventory).DiskNumber
 }

 $osDiskKnown = ($isWinPE -or $osDisks.Count -gt 0 -or @($inventory.Disks | Where-Object IsBoot).Count -gt 0)
 foreach ($disk in $inventory.Disks) {
  $num = [int]$disk.Number
  $pnp = $pnpMap[$num]
  $bus = [string]$disk.BusType
  $isVirtual = ($bus -match "^(?i)(Virtual|File[\s-]+Backed[\s-]+Virtual|VHDX?)$") -or
               ($disk.PnpDeviceId -match "(?i)VEN_MSFT&PROD_VIRTUAL_DISK") -or
               ($disk.FriendlyName -match "(?i)^(MSFT|Microsoft)\s+(Virtual\s+Disk|Virtual\s+HD)")
  $protected = (-not $isWinPE) -and ($disk.IsBoot -or $disk.IsSystem -or $num -in $osDisks -or $num -in $systemDisks)
  $fixedBus = $bus -in @("SATA", "ATA", "RAID", "Spaces", "NVMe", "iSCSI", "SAS")
  $usbTopology = ($bus -in @("USB", "SD", "MMC", "1394", "IEEE 1394")) -or $pnp.IsExternalUsb
  $blocked = (-not $osDiskKnown) -or $protected -or $isVirtual
  $eligibleForHints = (-not $fixedBus) -and (-not $pnp.IsInternalContainer)
  $isUsb = (-not $blocked) -and ($usbTopology -or ($eligibleForHints -and ($pnp.IsBridgeModel -or $disk.IsRemovable)))
  $isSelfDisk = ($num -eq $selfDiskNum -and -not $blocked)

  if (-not $isUsb -and -not $isWinPE -and -not $blocked -and $eligibleForHints) {
   $parts = @(Get-DiskPartitionsNormalized $num $inventory)
   if ($parts.Count -gt 0 -and (Test-SiblingPartitionsForWinPE $parts)) {
    $hasInstalledOs = $false
    foreach ($part in $parts) {
     $root = if ($part.DriveLetter) { "$($part.DriveLetter):\" } else { $part.VolumePath }
     if ($root -and (Test-FsEntryExists ($root.TrimEnd('\') + "\Windows\System32\ntoskrnl.exe"))) {
      $hasInstalledOs = $true
      break
     }
    }
    if (-not $hasInstalledOs) { $isUsb = $true }
   }
  }

  if ($isUsb) { $null = @(Get-DiskPartitionsNormalized $num $inventory) }
  Add-Member -InputObject $disk -NotePropertyName PnpTokens -NotePropertyValue $pnp.PnpTokens -Force
  Add-Member -InputObject $disk -NotePropertyName IsVirtualDisk -NotePropertyValue $isVirtual -Force
  Add-Member -InputObject $disk -NotePropertyName IsSelfHostUsb -NotePropertyValue ($isUsb -and $isSelfDisk) -Force
  if ($isUsb) { $usbDisks += $disk } else { $internalDisks += $disk }
 }

 return [PSCustomObject]@{
  UsedFallback = $inventory.UsedFallback
  UsbDisks = $usbDisks
  InternalDisks = $internalDisks
 }
}

# Gather all drive letters in use (including mapped network drives across UAC split tokens)
function Get-BusyDriveLetters {
 $busy = @{}
 try {
  if (Initialize-NativeStorage) {
   $driveMask = [OneClickStorage.Native]::GetLogicalDrives()
   for ($index = 0; $index -lt 26; $index++) {
    if ($driveMask -band (1 -shl $index)) { $busy[[string][char](65 + $index)] = $true }
   }
  }
 } catch {}
 for ($index = 0; $index -lt 26; $index++) {
  $letter = [string][char](65 + $index)
  if (-not $busy.ContainsKey($letter) -and (Resolve-DosDeviceTarget ($letter + ":"))) { $busy[$letter] = $true }
 }
 try {
  if (Initialize-NativeStorage) {
   foreach ($mapping in [OneClickStorage.Native]::ReadNetworkDriveLetters()) {
    if ($mapping -match "^([A-Za-z]):$") { $busy[$matches[1].ToUpperInvariant()] = $true }
   }
  }
 } catch {}
 try {
  if (Test-Path "HKCU:\Network") {
   foreach ($nk in @(Get-ChildItem "HKCU:\Network" -ErrorAction SilentlyContinue)) {
    if ($nk.PSChildName -match "^[A-Za-z]$") { $busy[$nk.PSChildName.ToUpper()] = $true }
   }
  }
 } catch {}
 try {
  foreach ($uh in @(Get-ChildItem "Registry::HKEY_USERS" -ErrorAction SilentlyContinue)) {
   $netPath = Join-Path $uh.PSPath "Network"
   if (Test-Path $netPath) {
    foreach ($nk in @(Get-ChildItem $netPath -ErrorAction SilentlyContinue)) {
     if ($nk.PSChildName -match "^[A-Za-z]$") { $busy[$nk.PSChildName.ToUpper()] = $true }
    }
   }
  }
 } catch {}
 return $busy
}

# Mount a hidden USB partition temporarily via diskpart, run read/BCD action, and always unmount safely
function Invoke-WithEspMount([int]$diskNum, [int]$partNum, [string]$existingLetter, [scriptblock]$action) {
 $workDrv = ""
 $tempMounted = $false
 if ($existingLetter) {
  if ($existingLetter -match "^[A-Za-z]$" -and (Test-Path "$($existingLetter):\")) {
   $workDrv = $existingLetter
  } else {
   return "MOUNT_FAIL"
  }
 } else {
  $busy = Get-BusyDriveLetters
  $candidates = @("W","V","U","T","S","R","Q","P","O","N","M","Z")
  foreach ($l in $candidates) {
   if ($busy.ContainsKey($l) -or (Test-Path "$($l):\")) { continue }
   $dpScript = "select disk $diskNum`r`nselect part $partNum`r`nassign letter=$l`r`ndetail partition`r`nexit`r`n"
   $dpAssign = Invoke-NativeOem "diskpart.exe" "" $dpScript
   if ($dpAssign.ExitCode -ne 0) { continue }
   $assignment = Parse-DiskpartDetailPartition $dpAssign.Lines
   $mountedOk = $false
   if ($assignment.DriveLetter -eq $l) {
    for ($w = 0; $w -lt 8; $w++) {
     if (Test-Path "$($l):\") { $mountedOk = $true; break }
     Start-Sleep -Milliseconds 150
    }
   }
   if ($mountedOk) {
    $workDrv = $l
    $tempMounted = $true
    break
   } else {
    $dpUndo = "select disk $diskNum`r`nselect part $partNum`r`nremove letter=$l`r`nexit`r`n"
    $null = Invoke-NativeOem "diskpart.exe" "" $dpUndo
   }
  }
 }
 if (-not $workDrv) { return "MOUNT_FAIL" }
 $res = $null
 try {
  $res = & $action $workDrv
 } finally {
  if ($tempMounted) {
   $dpClean = "select disk $diskNum`r`nselect part $partNum`r`nremove letter=$workDrv`r`nexit`r`n"
   $null = Invoke-NativeOem "diskpart.exe" "" $dpClean
  }
 }
 return $res
}
# ==============================================================================
# Module 03: System Vendor Identification, Multi-Signal BIOS Cross-Verification
#            & Boot Menu Capability Detection
# ==============================================================================

function Resolve-HospitalModelProfile([string]$vendor, [string]$hintVendor, [string]$modelName, [string]$cpuName, [string]$compName) {
 $assetCode = ""
 $assetYear = -1
 if ($compName -and $compName -match "^(?i)[CX](\d{2})\d{3,5}([A-Z0-9]{2})$") {
  $yy = [int]$matches[1]
  $assetYear = if ($yy -le 40) { 2000 + $yy } else { 1900 + $yy }
  $assetCode = $matches[2].ToUpper()
 }
 $h3Legacy = ($assetCode -eq "H3" -and $assetYear -in @(2013, 2014) -and $cpuName -match "\b(?:i5-3470|i7-3770)\b")
 $h3Modern = ($assetCode -eq "H3" -and $assetYear -eq 2024 -and $cpuName -match "\bi5-13500\b")
 $effVendor = if ($vendor -ne "Standard") { $vendor } elseif ($hintVendor -ne "Standard") { $hintVendor } else { "" }
 if (-not $effVendor -and $assetCode) {
  if ($assetCode -in @("S3","S4","S5","S8","S9","NS")) { $effVendor = "Samsung" }
  elseif ($assetCode -in @("H1","H2","H4","HS","H6","H8","H9","HB","HC","HE","NH") -or $h3Legacy -or $h3Modern) { $effVendor = "HP" }
  elseif ($assetCode -in @("D1","D4","D7","D8","DP","DC","ND")) { $effVendor = "Dell" }
  elseif ($assetCode -in @("L6","L7","NL")) { $effVendor = "LG" }
 }

 $genFamily = ""
 $resolvedModel = $modelName
 $isGenericModel = ($resolvedModel -match "^(?i)(Desktop PC|Samsung Desktop System|HP Desktop|Dell System)$")

 if ($effVendor -eq "Samsung") {
  if ($modelName -match "(?i)DB400T9A|DM500T9A" -or $assetCode -eq "S9" -or $cpuName -match "i[3579]-9\d{3}") {
   $genFamily = "SAMSUNG_DB400T"
   if ($isGenericModel -and $assetCode -eq "S9") { $resolvedModel = "Samsung Desktop (S9)" }
  } elseif ($modelName -match "(?i)DB400T8A|DB400T7B|DM500T8A" -or $assetCode -eq "S8" -or $cpuName -match "i[3579]-8\d{3}") {
   $genFamily = "SAMSUNG_DB400T"
   if ($isGenericModel -and $assetCode -eq "S8") { $resolvedModel = "Samsung Desktop (S8)" }
  } elseif ($assetCode -in @("S3","S4","S5") -or $cpuName -match "i[357]-(650|2\d{3})\b") {
   $genFamily = "SAMSUNG_LEGACY"
   if ($isGenericModel) { $resolvedModel = "Samsung Desktop (" + $(if ($assetCode) { $assetCode } else { "Legacy" }) + ")" }
  } else {
   $genFamily = "SAMSUNG_DB400T"
  }
 } elseif ($effVendor -eq "HP" -and $assetCode -eq "H3" -and $isGenericModel) {
  if ($h3Legacy) {
   $genFamily = "HP_PRODESK_G1_G5"
   $resolvedModel = "HP Compaq Pro 6300"
  } elseif ($h3Modern) {
   $genFamily = "HP_G8_G9"
   $resolvedModel = "HP Elite Tower 800 G9"
  }
 } elseif ($effVendor -eq "HP") {
  $isModernCpu = ($cpuName -match "i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra|Core\s+[3579]\s+\d{3}|Ryzen\s+[3579]\s+(?:PRO\s+)?[4-9]\d{3}")
  $isLegacyOrProDeskCpu = ($cpuName -match "i[3579]-[2-9]\d{3}")
  if ($modelName -match "(?i)\bG(6|7|8|9|10|11)\b|Elite\s+Tower\s+[68]00|Pro\s+Tower\s+[24]00|Elite\s+(Mini|SFF)\s+[68]00" -or
      $isModernCpu -or
      ((-not $isLegacyOrProDeskCpu) -and ($assetCode -in @("H1","H2","HB","HC","HE") -or ($assetCode -eq "H3" -and $assetYear -ge 2022)))) {
   $genFamily = "HP_G8_G9"
   if ($isGenericModel) {
    $resolvedModel = if ($assetCode -eq "H1" -or ($assetCode -eq "H2" -and $assetYear -lt 2024)) {
     "HP Desktop ($assetCode)"
    } elseif ($cpuName -match "i[3579]-10\d{3}") {
     "HP EliteDesk 800 G6"
    } elseif ($cpuName -match "i[3579]-1[2-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra" -or ($assetCode -in @("H2","H3") -and $assetYear -ge 2024)) {
     "HP Elite Tower 800 G9"
    } else {
     "HP EliteDesk 800 G8"
    }
   }
  } elseif ($modelName -match "(?i)ProDesk\s+[46]00\s*G[1-5]|EliteDesk\s+[78]00\s*G[1-5]|Compaq\s+(Pro\s+6300|Elite\s+8300)" -or
            $isLegacyOrProDeskCpu -or
            $assetCode -in @("H3","H4","HS","H6","HD","H8","H9","H0")) {
   $genFamily = "HP_PRODESK_G1_G5"
   if ($isGenericModel) {
    $resolvedModel = switch ($assetCode) {
     "H8" { if ($cpuName -match "\bi5-7500\b") { "HP ProDesk 600 G3" } else { "HP ProDesk 600 (H8, G2/G3)" } }
     "H6" { "HP ProDesk 600 G2" }
     "HD" { "HP ProDesk 600 G2 DM" }
     "H4" { "HP ProDesk 600 G1" }
     "HS" { "HP ProDesk 600 G1" }
     default { "HP ProDesk Desktop" }
    }
   }
  }
 } elseif ($effVendor -eq "Dell") {
  if ($modelName -match "(?i)OptiPlex\s*(Tower|Plus|SFF|Micro)?\s*(7010|7020|5090|7090|3090|3080|5080|7080)|Dell\s+Pro\s+(Tower|Max|Slim|Micro)|Precision\s+\d{4}" -or
      $assetCode -in @("D8","DP") -or $cpuName -match "i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra") {
   $genFamily = "DELL_MODERN"
   if ($isGenericModel) {
    $resolvedModel = if ($assetCode -eq "DP") { "Dell Precision Tower (DP)" } elseif ($assetCode -eq "D8") { "Dell Desktop (D8)" } else { "Dell Desktop" }
   }
  } elseif ($modelName -match "(?i)OptiPlex\s*(3070|5070|7070|3060|5060|7060|3050|5050|7050|3040|5040|7040)" -or $assetCode -eq "D1" -or $cpuName -match "i[3579]-[6-9]\d{3}") {
   $genFamily = "DELL_OPTIPLEX_70"
   if ($isGenericModel) { $resolvedModel = if ($assetCode -eq "D1") { "Dell Desktop (D1)" } else { "Dell Desktop" } }
  }
 }

 return [PSCustomObject]@{
  EffectiveVendor = $effVendor
  AssetCode = $assetCode
  AssetYear = $assetYear
  GenFamily = $genFamily
  ModelName = $resolvedModel
 }
}

function ConvertFrom-RawSmbios([byte[]]$data) {
 $result = @{}
 if (-not $data -or $data.Length -lt 8) { return $result }
 $length = [BitConverter]::ToUInt32($data, 4)
 if ($length -gt ($data.Length - 8)) { return $result }
 $limit = 8 + [int]$length
 $fields = @{
  0 = @{ BIOSVendor = 4; BIOSVersion = 5 }
  1 = @{ SystemManufacturer = 4; SystemProductName = 5; SystemVersion = 6; SystemFamily = 26 }
  2 = @{ BaseBoardManufacturer = 4; BaseBoardProduct = 5 }
 }
 $offset = 8
 while ($offset + 4 -le $limit) {
  $recordType = [int]$data[$offset]
  $recordLength = [int]$data[$offset + 1]
  $stringStart = $offset + $recordLength
  if ($recordType -eq 127 -or $recordLength -lt 4 -or $stringStart + 1 -ge $limit) { break }
  $end = $stringStart
  while ($end + 1 -lt $limit -and ($data[$end] -ne 0 -or $data[$end + 1] -ne 0)) { $end++ }
  if ($end + 1 -ge $limit) { break }
  if ($fields.ContainsKey($recordType) -and $end -gt $stringStart) {
   $strings = [Text.Encoding]::UTF8.GetString($data, $stringStart, $end - $stringStart).Split([char]0)
   foreach ($field in $fields[$recordType].GetEnumerator()) {
    if ($field.Value -ge $recordLength -or $result.ContainsKey($field.Key)) { continue }
    $index = [int]$data[$offset + $field.Value]
    if ($index -gt 0 -and $index -le $strings.Length) { $result[$field.Key] = $strings[$index - 1].Trim() }
   }
  }
  $offset = $end + 2
 }
 return $result
}

function Get-SmbiosSystemInfo {
 Initialize-NativeHelpers
 if (-not $script:NativeHelperType) { return @{} }
 $buffer = [IntPtr]::Zero
 try {
  $provider = [uint32]0x52534D42 # 'RSMB'
  $size = $script:NativeHelperType::GetSystemFirmwareTable($provider, 0, $buffer, 0)
  if ($size -lt 8 -or $size -gt 16MB) { return @{} }
  $buffer = [Runtime.InteropServices.Marshal]::AllocHGlobal([int]$size)
  $read = $script:NativeHelperType::GetSystemFirmwareTable($provider, 0, $buffer, $size)
  if ($read -lt 8 -or $read -gt $size) { return @{} }
  $bytes = New-Object byte[] $read
  [Runtime.InteropServices.Marshal]::Copy($buffer, $bytes, 0, [int]$read)
  return (ConvertFrom-RawSmbios $bytes)
 } catch {
  return @{}
 } finally {
  if ($buffer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($buffer) }
 }
}

function Get-SystemInfo {
 $smbios = Get-SmbiosSystemInfo
 $rb = @{}
 $cpuName = ""
 try {
  $registryBios = Get-ItemProperty -Path "HKLM:\HARDWARE\DESCRIPTION\System\BIOS" -ErrorAction Stop
  foreach ($property in $registryBios.PSObject.Properties) { $rb[$property.Name] = $property.Value }
 } catch {}
 try {
  $cpu = Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" -Name ProcessorNameString -ErrorAction Stop
  $cpuName = ([string]$cpu.ProcessorNameString).Trim()
 } catch {}

 $vendorCandidates = @(
  $rb["SystemManufacturer"], $smbios["SystemManufacturer"],
  $rb["BaseBoardManufacturer"], $smbios["BaseBoardManufacturer"],
  $rb["BIOSVendor"], $smbios["BIOSVendor"]
 )
 $rawVendor = (($vendorCandidates | Where-Object { $_ } | Select-Object -Unique) -join " ").Trim()

 $placeholderRe = "^(?i)(System Product Name|To be filled.*|Default string|All Series|Not Specified|None|OEM|Desktop|Samsung Desktop System|HP Desktop|Dell System|Standard PC.*)$"
 $modelCandidates = @(
  $rb["SystemProductName"], $smbios["SystemProductName"],
  $rb["SystemVersion"], $smbios["SystemVersion"],
  $rb["SystemFamily"], $smbios["SystemFamily"],
  $rb["BaseBoardProduct"], $smbios["BaseBoardProduct"]
 )
 $modelName = "Desktop PC"
 foreach ($mc in $modelCandidates) {
  if ($mc -and $mc.Trim() -ne "" -and ($mc.Trim() -notmatch $placeholderRe)) {
   $modelName = $mc.Trim()
   break
  }
 }

 $vendor = "Standard"
 foreach ($src in @($vendorCandidates + $modelName)) {
  if (-not $src) { continue }
  if ($src -match "(?i)Samsung|\bSEC\b|\bDB400T|\bDM500T") { $vendor = "Samsung"; break }
  if ($src -match "(?i)\bHP\b|Hewlett-Packard|HP Inc|\bProDesk\b|\bEliteDesk\b|\bElite\s+Tower\b") { $vendor = "HP"; break }
  if ($src -match "(?i)\bDell\b|\bOptiPlex\b") { $vendor = "Dell"; break }
 }

 $hintVendor = $vendor
 if ($vendor -eq "Standard") {
  if ($rawVendor -match "(?i)\bLenovo\b|ThinkCentre|ThinkPad") { $hintVendor = "Lenovo" }
  elseif ($rawVendor -match "(?i)\bLG\b|LG Electronics") { $hintVendor = "LG" }
  elseif ($rawVendor -match "(?i)ASUS|ASUSTeK") { $hintVendor = "ASUS" }
  elseif ($rawVendor -match "(?i)ASRock") { $hintVendor = "ASRock" }
  elseif ($rawVendor -match "(?i)Gigabyte") { $hintVendor = "Gigabyte" }
  elseif ($rawVendor -match "(?i)Micro-Star|\bMSI\b") { $hintVendor = "MSI" }
  elseif ($rawVendor -match "(?i)Microsoft Corporation" -and $modelName -match "(?i)Surface") { $hintVendor = "Surface" }
 }

 $hospProf = Resolve-HospitalModelProfile $vendor $hintVendor $modelName $cpuName ([string]$env:COMPUTERNAME)
 if ($vendor -eq "Standard" -and $hospProf.EffectiveVendor -in @("Samsung","HP","Dell")) {
  $vendor = $hospProf.EffectiveVendor
  $hintVendor = $vendor
 } elseif ($hintVendor -eq "Standard" -and $hospProf.EffectiveVendor) {
  $hintVendor = $hospProf.EffectiveVendor
 }
 $modelName = $hospProf.ModelName

 $vendorBiosHint = switch ($hintVendor) {
  "HP" {
   if ($hospProf.GenFamily -eq "HP_G8_G9") {
    U "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCCB4\uD06C, Fast Boot \uCCB4\uD06C \uD574\uC81C"
   } elseif ($hospProf.GenFamily -eq "HP_PRODESK_G1_G5") {
    U "HP BIOS Esc/F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uB610\uB294 Removable Media Boot \uD65C\uC131\uD654"
   } else {
    U "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uD65C\uC131\uD654, Fast Boot \uBE44\uD65C\uC131\uD654"
   }
  }
  "Dell"     { U "Dell BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot Configuration\uC5D0\uC11C Enable USB Boot Support \uCF1C\uAE30, Fastboot\uB294 Thorough \uAD8C\uC7A5" }
  "Samsung"  { U "\uC0BC\uC131 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10/F12 \u00B7 Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, Secure Boot Control \uB044\uAE30" }
  "Lenovo"   { U "Lenovo BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "LG"       { U "LG BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "ASUS"     { U "ASUS BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot\uB294 Other OS \uC120\uD0DD" }
  "ASRock"   { U "ASRock BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "Gigabyte" { U "Gigabyte BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30" }
  "MSI"      { U "MSI BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Settings > Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30" }
  "Surface"  { U "Surface UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0 \u00B7 Boot Configuration\uC5D0\uC11C USB Storage \uCF1C\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
  default    { U "BIOS F2/Del \u00B7 USB Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 }

 $biosGuideShort = switch ($hintVendor) {
  "HP"       { U "HP \u00B7 BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9" }
  "Dell"     { U "Dell \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "Samsung"  { U "\uC0BC\uC131 \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \uB610\uB294 F12" }
  "Lenovo"   { U "Lenovo \u00B7 BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "LG"       { U "LG \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10" }
  "ASUS"     { U "ASUS \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8" }
  "ASRock"   { U "ASRock \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11" }
  "Gigabyte" { U "Gigabyte \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "MSI"      { U "MSI \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11" }
  "Surface"  { U "Surface \u00B7 UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { U "BIOS F2 \uB610\uB294 Del \u00B7 \uBD80\uD305 \uBA54\uB274 \uB2E8\uCD95\uD0A4" }
 }

 $bootMenuKey = switch ($hintVendor) {
  "HP"       { "F9" }
  "Dell"     { "F12" }
  "Samsung"  { "F10/F12" }
  "Lenovo"   { "F12" }
  "LG"       { "F10" }
  "ASUS"     { "F8" }
  "ASRock"   { "F11" }
  "Gigabyte" { "F12" }
  "MSI"      { "F11" }
  "Surface"  { U "\uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { "F12/F11/F9" }
 }

 $biosSetupKey = switch ($hintVendor) {
  "HP"       { if ($hospProf.GenFamily -eq "HP_PRODESK_G1_G5") { "Esc/F10" } else { "F10" } }
  "Dell"     { "F2" }
  "Samsung"  { "F2" }
  "Lenovo"   { "F1" }
  "LG"       { "F2" }
  "ASUS"     { "F2/Del" }
  "ASRock"   { "F2/Del" }
  "Gigabyte" { "Del" }
  "MSI"      { "Del" }
  "Surface"  { U "\uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { "F2/Del" }
 }

 $biosSaveKey = switch ($hintVendor) {
  "Dell"    { "Apply/Exit" }
  "Surface" { "Exit" }
  default   { "F10" }
 }

 $biosShortAction = switch ($hintVendor) {
  "HP"      { U "Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30" }
  "Dell"    { U "Boot Configuration\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fastboot\uC740 Thorough \uC124\uC815" }
  "Samsung" { U "Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot Control \uB044\uAE30" }
  "Lenovo"  { U "Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fast Boot\u00B7Secure Boot \uB044\uAE30" }
  default   { U "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 }

 return [PSCustomObject]@{
  Vendor = $vendor
  HintVendor = $hintVendor
  ModelName = $modelName
  AssetCode = $hospProf.AssetCode
  GenFamily = $hospProf.GenFamily
  CpuName = $cpuName
  RawVendor = $rawVendor
  BiosVersion = if ($rb["BIOSVersion"]) { [string]$rb["BIOSVersion"] } else { [string]$smbios["BIOSVersion"] }
  BiosHint = $vendorBiosHint
  BiosGuideShort = $biosGuideShort
  BootMenuKey = $bootMenuKey
  BiosSetupKey = $biosSetupKey
  BiosSaveKey = $biosSaveKey
  BiosShortAction = $biosShortAction
 }
}

function Get-NativeFirmwareMode {
 Initialize-NativeHelpers
 if ($script:NativeHelperType) {
  try {
   $firmwareType = [uint32]0
   if ($script:NativeHelperType::GetFirmwareType([ref]$firmwareType)) {
    if ($firmwareType -eq 2) { return "UEFI" }
    if ($firmwareType -eq 1) { return "Legacy" }
   }
  } catch {}
 }
 return "Unknown"
}

# Cross-verify UEFI vs Legacy boot mode AND WinRE Advanced Boot Menu availability
function Get-BootModeDiagnostics($inventory = $null) {
 $apiSignal = Get-NativeFirmwareMode
 $bcdSignal = "Unknown"
 $regSignal = "Unknown"
 $diskSignal = "Unknown"
 $hasRecoverySeq = $false
 $recoveryDisabled = $false
 $signals = New-Object System.Collections.ArrayList
 [void]$signals.Add(("GetFirmwareType = " + $apiSignal))

 $res = Invoke-NativeOem "bcdedit.exe" "/enum {current}"
 $bcdCurrentReadOk = ($res.ExitCode -eq 0)
 $bcdLines = if ($bcdCurrentReadOk) { $res.Lines }
 foreach ($line in $bcdLines) {
  $s = [string]$line
  $t = $s.Trim()
  if ($bcdSignal -eq "Unknown") {
   if ($s -match "winload\.efi") { $bcdSignal = "UEFI" }
   elseif ($s -match "winload\.exe") { $bcdSignal = "Legacy" }
  }
  if ($t -match "(?i)^recoverysequence\s+\{[0-9a-fA-F-]{36}\}") {
   $hasRecoverySeq = $true
  }
  if ($t -match ("(?i)^recoveryenabled\s+(No|" + (U "\uC544\uB2C8\uC624|\uC544\uB2C8\uC694") + ")\b")) {
   $recoveryDisabled = $true
  }
 }
 [void]$signals.Add(("bcdedit /enum {current} = " + $bcdSignal))

 $reagentEnabled = $false
 $reagentDisabled = $false
 try {
  $reXmlPath = Join-Path (Get-NativeSystemDirectory) "Recovery\ReAgent.xml"
  if (Test-Path -LiteralPath $reXmlPath) {
   $reXml = New-Object System.Xml.XmlDocument
   $reXml.XmlResolver = $null
   $reXml.Load($reXmlPath)
   $installState = $reXml.SelectSingleNode("/WindowsRE/InstallState/@state")
   $reagentDisabled = ($installState -and $installState.Value -eq "0")
   $reagentEnabled = ($installState -and $installState.Value -eq "1")
  }
 } catch {}

 $regSource = "none"
 try {
  $regVal = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control" -Name "PEFirmwareType" -ErrorAction Stop).PEFirmwareType
  if ([int]$regVal -eq 2) { $regSignal = "UEFI"; $regSource = "PEFirmwareType=2" }
  elseif ([int]$regVal -eq 1) { $regSignal = "Legacy"; $regSource = "PEFirmwareType=1" }
 } catch {}
 if ($regSignal -eq "Unknown") {
  try {
   if (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State") {
    $regSignal = "UEFI"
    $regSource = "SecureBoot\State exists"
   }
  } catch {}
 }
 [void]$signals.Add(("Registry Firmware = " + $regSignal + " (" + $regSource + ")"))

 try {
  if (-not $inventory) { $inventory = Get-DiskInventory }
  $osDisks = @(Get-DiskNumbersForPath ($env:SystemDrive + "\") $inventory)
  if ($osDisks.Count -eq 1) {
   $diskNumber = $osDisks[0]
   $null = Get-DiskPartitionsNormalized $diskNumber $inventory
   $bootDiskObj = $inventory.Disks | Where-Object { $_.Number -eq $diskNumber } | Select-Object -First 1
   if ($bootDiskObj.PartitionStyle -eq "GPT") { $diskSignal = "UEFI" }
   elseif ($bootDiskObj.PartitionStyle -eq "MBR") { $diskSignal = "Legacy" }
  }
 } catch {}
 [void]$signals.Add(("Boot Disk PartitionStyle = " + $diskSignal))

 $uefiCount = 0
 $legacyCount = 0
 foreach ($sig in @($apiSignal, $bcdSignal, $regSignal, $diskSignal)) {
  if ($sig -eq "UEFI") { $uefiCount++ }
  elseif ($sig -eq "Legacy") { $legacyCount++ }
 }

 $mode = "Unknown"
 $confidence = "Unverifiable"
 if ($uefiCount -gt 0 -and $legacyCount -gt 0) {
  $mode = if ($apiSignal -ne "Unknown") { $apiSignal } elseif ($bcdSignal -ne "Unknown") { $bcdSignal } elseif ($uefiCount -ge $legacyCount) { "UEFI" } else { "Legacy" }
  $confidence = "Conflict"
 } elseif ($uefiCount -gt 0) {
  $mode = "UEFI"
  $confidence = if ($uefiCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 } elseif ($legacyCount -gt 0) {
  $mode = "Legacy"
  $confidence = if ($legacyCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 }

 $isUefi = ($mode -eq "UEFI")
 $winReReady = if ($bcdCurrentReadOk) {
  $hasRecoverySeq -and (-not $recoveryDisabled) -and (-not $reagentDisabled)
 } else {
  $reagentEnabled
 }
 $canWinReBootMenu = $isUefi -and $winReReady

 return [PSCustomObject]@{
  IsUefi = $isUefi
  Mode = $mode
  Confidence = $confidence
  ApiSignal = $apiSignal
  BcdSignal = $bcdSignal
  RegSignal = $regSignal
  DiskSignal = $diskSignal
  CanBootMenu = $canWinReBootMenu
  Signals = @($signals)
 }
}

function Test-IsUefiBoot {
 return (Get-BootModeDiagnostics).IsUefi
}

function Resolve-HpBiosDiagnostics([array]$hpSettings, [array]$hpOrdered = @()) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $secWmi = "Unavailable"
 $secCompoundLocked = $false
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""
 $evidence = New-Object System.Collections.ArrayList

 if ((-not $hpSettings -or $hpSettings.Count -eq 0) -and (-not $hpOrdered -or $hpOrdered.Count -eq 0)) {
  return [PSCustomObject]@{
   UsbState = "UnverifiableHP"
   UsbDetail = U "HP WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C"
   FastBootWarn = $false
   FastBootDetail = ""
   SecureBootWmi = "Unavailable"
   ThirdPartyCaDisabled = $false
   PortWarn = $false
   PortDetail = ""
   Evidence = @($evidence)
  }
 }

 $reOnVal  = "^(?i)(Enable|Enabled|Yes|On|Checked|True|Available|Allow|Allowed)$|^(" + (U "\uD65C\uC131|\uD65C\uC131\uD654|\uC0AC\uC6A9|\uC0AC\uC6A9\uD568|\uC608|\uC120\uD0DD\uB428|\uCCB4\uD06C\uB428|\uCCB4\uD06C|\uD5C8\uC6A9") + ")$"
 $reOffVal = "^(?i)(Disable|Disabled|No|Off|Unchecked|False|Hidden|Deny|Denied|Block|Blocked)$|^(" + (U "\uBE44\uD65C\uC131|\uBE44\uD65C\uC131\uD654|\uC0AC\uC6A9\s*\uC548\s*\uD568|\uC544\uB2C8\uC624|\uC544\uB2C8\uC694|\uC120\uD0DD\s*\uC548\s*\uD568|\uCCB4\uD06C\s*\uD574\uC81C|\uCCB4\uD06C\uD574\uC81C\uB428|\uD574\uC81C\uB428|\uC228\uAE40|\uCC28\uB2E8") + ")$"

 $rePrimaryUsbName = "(?i)(USB\s*Storage\s*Boot|Removable\s*Media\s*Boot|External\s*Media\s*Boot|USB\s*Flash\s*Drive\s*Boot|USB\s*Device\s*Boot|UEFI\s*USB\s*Boot|USB\s*Flash\s*Media|Boot\s*from\s*USB|\bUSB\s*Boot\b|" + (U "USB\s*\uC800\uC7A5\uC18C\s*\uBD80\uD305|USB\s*\uC2A4\uD1A0\uB9AC\uC9C0\s*\uBD80\uD305|\uC774\uB3D9\uC2DD\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|\uC678\uBD80\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|USB\s*\uC7A5\uCE58\s*\uBD80\uD305|USB\s*\uBD80\uD305") + ")"
 $rePrimaryExclude = "(?i)(Legacy|" + (U "\uB808\uAC70\uC2DC") + "|Charge|" + (U "\uCDA9\uC804") + "|Wake|" + (U "\uC808\uC804") + "|Security|Provisioning|Redirection|Network|" + (U "\uB124\uD2B8\uC6CC\uD06C") + "|PXE|Optical|" + (U "\uAD11\uD559") + "|CD|DVD|Order|" + (U "\uC21C\uC11C") + ")"
 $rePortAllName    = "^(?i)(USB\s*Ports?|External\s*USB(\s*Ports?)?|" + (U "USB\s*\uD3EC\uD2B8|\uC678\uBD80\s*USB(\s*\uD3EC\uD2B8)?") + ")$"
 $rePortInfoName   = "(?i)(Legacy.*USB|USB.*Legacy|Front\s*USB|Rear\s*USB|USB\s*Port\s*\d+|" + (U "\uB808\uAC70\uC2DC.*USB|USB.*\uB808\uAC70\uC2DC|\uC804\uBA74\s*USB|\uD6C4\uBA74\s*USB") + ")"
 $reFastBootName   = "^(?i)((HP\s+)?Fast\s*Boot(\s*\(.*\))?|" + (U "\uACE0\uC18D\s*\uBD80\uD305|\uBE60\uB978\s*\uBD80\uD305") + ")$"
 $reSecSimpleName  = "^(?i)(Secure\s*Boot|" + (U "\uBCF4\uC548\s*\uBD80\uD305") + ")$"
 $reSecCompName    = "^(?i)(Configure\s+Legacy\s+Support\s+and\s+Secure\s+Boot|" + (U "\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0\s*\uBC0F\s*\uBCF4\uC548\s*\uBD80\uD305\s*\uAD6C\uC131") + ")$"
 $reLegacySupName  = "^(?i)(Legacy\s*Support|" + (U "\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0") + ")$"

 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList
 $seenKeys = @{}

 foreach ($item in $hpSettings) {
  $name = if ($null -ne $item.Name) { ([string]$item.Name).Trim() } else { "" }
  if (-not $name) { continue }
  $dedupKey = $name.ToLower()
  if ($seenKeys.ContainsKey($dedupKey)) { continue }

  $curVal = if ($null -ne $item.CurrentValue) { ([string](@($item.CurrentValue) -join ",")).Trim() } else { "" }
  $valStr = if ($null -ne $item.Value) { ([string](@($item.Value) -join ",")).Trim() } else { "" }
  $activeVal = ""
  if ($curVal) {
   $activeVal = if ($curVal -match "\*([^,;]+)") { $matches[1].Trim() } else { $curVal }
  } elseif ($valStr) {
   if ($valStr -match "\*([^,;]+)") {
    $activeVal = $matches[1].Trim()
   } elseif ($valStr -notmatch "[,;]") {
    $activeVal = $valStr
   }
  }
  if (-not $activeVal -or $activeVal -match "^(?i)(Not\s*Implemented|N/A)$") { continue }
  $seenKeys[$dedupKey] = $true

  if (($name -match $rePrimaryUsbName) -and ($name -notmatch $rePrimaryExclude)) {
   [void]$evidence.Add(("HP Primary USB: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) {
    [void]$primaryDisabled.Add(($name + "=" + $activeVal))
   } elseif ($activeVal -match $reOnVal) {
    [void]$primaryEnabled.Add(($name + "=" + $activeVal))
   }
  } elseif ($name -match $rePortAllName) {
   [void]$evidence.Add(("HP All USB Ports: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) {
    $portWarn = $true
    $portDetail = "HP WMI: " + $name + " = " + $activeVal
   }
  } elseif ($name -match $rePortInfoName) {
   [void]$evidence.Add(("HP Secondary USB/Port: " + $name + " = " + $activeVal))
  }

  if (($name -match $reFastBootName) -and ($name -notmatch "(?i)Memory|SATA")) {
   [void]$evidence.Add(("HP Fast Boot: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal) {
    $fastWarn = $true
    $fastDetail = "HP WMI: " + $name + " = " + $activeVal
   }
  }

  if ($name -match $reSecCompName) {
   [void]$evidence.Add(("HP Secure Boot (Compound): " + $name + " = " + $activeVal))
   if ($activeVal -match "(?i)Secure\s*Boot\s*Disable|Legacy\s*Support\s*Enable" -or $activeVal -match (U "\uBCF4\uC548\s*\uBD80\uD305\s*(\uBE44\uD65C\uC131|\uC0AC\uC6A9\s*\uC548\s*\uD568)")) {
    $secWmi = "Off"
    $secCompoundLocked = $true
   } elseif ($activeVal -match "(?i)Secure\s*Boot\s*Enable" -or $activeVal -match (U "\uBCF4\uC548\s*\uBD80\uD305\s*(\uD65C\uC131|\uC0AC\uC6A9)")) {
    $secWmi = "On"
    $secCompoundLocked = $true
   }
  } elseif ($name -match $reLegacySupName) {
   [void]$evidence.Add(("HP Legacy Support: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal) {
    $secWmi = "Off"
    $secCompoundLocked = $true
   }
  } elseif (-not $secCompoundLocked -and ($name -match $reSecSimpleName)) {
   [void]$evidence.Add(("HP Secure Boot: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal -or $activeVal -match "(?i)Secure\s*Boot\s*Enable") { $secWmi = "On" }
   elseif ($activeVal -match $reOffVal -or $activeVal -match "(?i)Secure\s*Boot\s*Disable") { $secWmi = "Off" }
  }

  if ($name -match "(?i)(Allow\s*Third\s*Party\s*UEFI\s*CA|Microsoft\s*UEFI\s*CA|Third-?Party\s*UEFI)") {
   [void]$evidence.Add(("HP UEFI CA: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) { $thirdPartyCaDisabled = $true }
  }
 }

 foreach ($ol in $hpOrdered) {
  $oName = if ($null -ne $ol.Name) { ([string]$ol.Name).Trim() } else { "" }
  $oVal = if ($null -ne $ol.Value) { ([string](@($ol.Value) -join ",")).Trim() } else { "" }
  if ($oName -match "(?i)UEFI\s*Boot\s*Order|^Boot\s*Order$|" + (U "\uBD80\uD305\s*\uC21C\uC11C")) {
   [void]$evidence.Add(("HP Boot Order (" + $oName + "): " + $oVal))
  }
 }

 if ($primaryDisabled.Count -gt 0 -and $primaryEnabled.Count -gt 0) {
  $usbState = "Conflict"
  $usbDetail = "HP WMI Conflict: " + (($primaryDisabled + $primaryEnabled) -join "; ")
 } elseif ($primaryDisabled.Count -gt 0) {
  $usbState = "Disabled"
  $usbDetail = "HP WMI: " + ($primaryDisabled -join "; ")
 } elseif ($primaryEnabled.Count -gt 0) {
  $usbState = "Enabled"
  $usbDetail = "HP WMI: " + ($primaryEnabled -join "; ")
 } else {
  $usbState = "UnverifiableHP"
  $usbDetail = ((U "HP WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (") + $seenKeys.Count + (U "\uAC1C \uC124\uC815 \uC2A4\uCE94)"))
 }

 return [PSCustomObject]@{
  UsbState = $usbState
  UsbDetail = $usbDetail
  FastBootWarn = $fastWarn
  FastBootDetail = $fastDetail
  SecureBootWmi = $secWmi
  ThirdPartyCaDisabled = $thirdPartyCaDisabled
  PortWarn = $portWarn
  PortDetail = $portDetail
  Evidence = @($evidence)
 }
}

function Resolve-DellEnumValue($item) {
 $raw = ""
 if ($null -ne $item.CurrentValue) {
  $raw = (@($item.CurrentValue) -join ",").Trim()
 } elseif ($null -ne $item.AttributeValue) {
  $raw = (@($item.AttributeValue) -join ",").Trim()
 } elseif ($null -ne $item.Value) {
  $raw = (@($item.Value) -join ",").Trim()
 }
 if (-not $raw) { return "" }
 if ($item.PossibleValues -and $item.PossibleValuesDescription) {
  $pVals = @($item.PossibleValues)
  $pDesc = @($item.PossibleValuesDescription)
  for ($i = 0; $i -lt $pVals.Count -and $i -lt $pDesc.Count; $i++) {
   if (([string]$pVals[$i]).Trim() -ieq $raw) {
    return ([string]$pDesc[$i]).Trim()
   }
  }
 }
 return $raw
}

function Resolve-DellBiosDiagnostics([array]$dellSettings) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $fastMode = ""
 $secWmi = "Unavailable"
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""
 $evidence = New-Object System.Collections.ArrayList

 if (-not $dellSettings -or $dellSettings.Count -eq 0) {
  return [PSCustomObject]@{
   UsbState = "UnverifiableDell"
   UsbDetail = U "Dell WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C"
   FastBootWarn = $false
   FastBootDetail = ""
   FastBootMode = ""
   SecureBootWmi = "Unavailable"
   ThirdPartyCaDisabled = $false
   PortWarn = $false
   PortDetail = ""
   Evidence = @($evidence)
  }
 }

 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList
 $seenAttrs = @{}

 foreach ($item in $dellSettings) {
  $name = if ($null -ne $item.AttributeName) { ([string]$item.AttributeName).Trim() } elseif ($null -ne $item.Name) { ([string]$item.Name).Trim() } else { "" }
  if (-not $name) { continue }
  $aKey = $name.ToLower()
  if ($seenAttrs.ContainsKey($aKey)) { continue }
  $val = Resolve-DellEnumValue $item
  if (-not $val) { continue }
  $seenAttrs[$aKey] = $true

  if (($name -match "(?i)^(EnableUsbBootSupport|UsbBootSupport|UsbBoot|BootUsb|ExternalUsbBoot|EnableExternalUsbBoot|ExtUsbBoot|UsbStorageBoot|UsbPortsBoot)$") -and
      ($name -notmatch "(?i)Wake|PowerShare|Legacy")) {
   [void]$evidence.Add(("Dell Primary USB: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|None|No|False|DisableUsbBoot)$|Disable") {
    [void]$primaryDisabled.Add(($name + "=" + $val))
   } elseif ($val -match "(?i)^(Enable|Enabled|On|All|AllEnable|Yes|True|EnableUsbBoot)$|Enable") {
    [void]$primaryEnabled.Add(($name + "=" + $val))
   }
  } elseif ($name -match "(?i)^(UsbPortsExternal|ExternalUsbPorts|ExternalUsb|UsbPorts)$") {
   [void]$evidence.Add(("Dell USB Port: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|None|AllDisable|DisableAllPorts)$") {
    $portWarn = $true
    $portDetail = "Dell WMI: " + $name + " = " + $val
   }
  }

  if ($name -match "(?i)^Fastboot$") {
   [void]$evidence.Add(("Dell Fastboot: " + $name + " = " + $val))
   $fastMode = $val
   if ($val -match "(?i)Minimal") {
    $fastWarn = $true
    $fastDetail = "Dell WMI: Fastboot = " + $val
   }
  }

  if ($name -match "(?i)^(SecureBoot|SecBoot|SecureBootEnable)$") {
   [void]$evidence.Add(("Dell SecureBoot: " + $name + " = " + $val))
   if ($val -match "(?i)Enable|On|True|DeployedMode") { $secWmi = "On" }
   elseif ($val -match "(?i)Disable|Off|False|AuditMode") { $secWmi = "Off" }
  }

  if ($name -match "(?i)^(EnableMicrosoftUefiCa|MicrosoftUefiCa)$") {
   [void]$evidence.Add(("Dell MicrosoftUefiCA: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|No|False)$") { $thirdPartyCaDisabled = $true }
  }
 }

 if ($primaryDisabled.Count -gt 0 -and $primaryEnabled.Count -gt 0) {
  $usbState = "Conflict"
  $usbDetail = "Dell WMI Conflict: " + (($primaryDisabled + $primaryEnabled) -join "; ")
 } elseif ($primaryDisabled.Count -gt 0) {
  $usbState = "Disabled"
  $usbDetail = "Dell WMI: " + ($primaryDisabled -join "; ")
 } elseif ($primaryEnabled.Count -gt 0) {
  $usbState = "Enabled"
  $usbDetail = "Dell WMI: " + ($primaryEnabled -join "; ")
 } else {
  $usbState = "UnverifiableDell"
  $usbDetail = ((U "Dell WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (") + $seenAttrs.Count + (U "\uAC1C \uC124\uC815 \uC2A4\uCE94)"))
 }

 return [PSCustomObject]@{
  UsbState = $usbState
  UsbDetail = $usbDetail
  FastBootWarn = $fastWarn
  FastBootDetail = $fastDetail
  FastBootMode = $fastMode
  SecureBootWmi = $secWmi
  ThirdPartyCaDisabled = $thirdPartyCaDisabled
  PortWarn = $portWarn
  PortDetail = $portDetail
  Evidence = @($evidence)
 }
}

function Resolve-LenovoBiosDiagnostics([array]$lenovoSettings) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $secWmi = "Unavailable"
 $evidence = New-Object System.Collections.ArrayList
 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList

 foreach ($item in $lenovoSettings) {
  $cs = if ($null -ne $item.CurrentSetting) { ([string]$item.CurrentSetting).Trim() } else { "" }
  if (-not $cs -or $cs -notmatch "^([^,]+),([^,;]+)") { continue }
  $name = $matches[1].Trim()
  $val = $matches[2].Trim()
  if (-not $name -or -not $val) { continue }
  if ($name -match "(?i)^(USB\s*Boot|USB\s*Boot\s*Support|Boot\s*from\s*USB)$") {
   [void]$evidence.Add(("Lenovo USB: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|No)$") { [void]$primaryDisabled.Add(($name + "=" + $val)) }
   elseif ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { [void]$primaryEnabled.Add(($name + "=" + $val)) }
  } elseif ($name -match "(?i)^(Quick\s*Boot|Fast\s*Boot)$") {
   [void]$evidence.Add(("Lenovo FastBoot: " + $name + " = " + $val))
   if ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { $fastWarn = $true; $fastDetail = "Lenovo WMI: " + $name + " = " + $val }
  } elseif ($name -match "(?i)^Secure\s*Boot$") {
   [void]$evidence.Add(("Lenovo SecureBoot: " + $name + " = " + $val))
   if ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { $secWmi = "On" }
   elseif ($val -match "(?i)^(Disable|Disabled|Off|No)$") { $secWmi = "Off" }
  }
 }
 if ($primaryDisabled.Count -gt 0) { $usbState = "Disabled"; $usbDetail = "Lenovo WMI: " + ($primaryDisabled -join "; ") }
 elseif ($primaryEnabled.Count -gt 0) { $usbState = "Enabled"; $usbDetail = "Lenovo WMI: " + ($primaryEnabled -join "; ") }
 return [PSCustomObject]@{
  UsbState = $usbState; UsbDetail = $usbDetail; FastBootWarn = $fastWarn; FastBootDetail = $fastDetail; SecureBootWmi = $secWmi; Evidence = @($evidence)
 }
}

function Resolve-SecureBootCrossCheck([string]$apiSignal, [string]$regSignal, [bool]$isLegacyMode = $false) {
 $signals = New-Object System.Collections.ArrayList
 [void]$signals.Add(("Confirm-SecureBootUEFI = " + $apiSignal))
 [void]$signals.Add(("Registry UEFISecureBootEnabled = " + $regSignal))

 $onCount = 0
 $offCount = 0
 foreach ($s in @($apiSignal, $regSignal)) {
  if ($s -eq "On") { $onCount++ }
  elseif ($s -eq "Off") { $offCount++ }
 }

 $state = "Unknown"
 $confidence = "Unverifiable"
 if ($isLegacyMode -and $apiSignal -ne "On") {
  $state = "Off"
  $confidence = "LegacyNotSupported"
 } elseif ($onCount -gt 0 -and $offCount -gt 0) {
  $state = "Conflict"
  $confidence = "Conflict"
 } elseif ($onCount -gt 0) {
  $state = "On"
  $confidence = if ($onCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 } elseif ($offCount -gt 0) {
  $state = "Off"
  $confidence = if ($offCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 }

 return [PSCustomObject]@{
  State = $state
  IsOnOrRisk = ($state -eq "On" -or $state -eq "Conflict")
  Confidence = $confidence
  Signals = @($signals)
 }
}

function Resolve-BiosCrossCheckVerdict(
 [string]$vendor,
 [string]$wmiState,
 [string]$wmiDetail,
 [bool]$portWarn,
 [string]$portDetail,
 [bool]$nvramHasStrictUsb,
 [int]$physicalUsbCount,
 [int]$matchedNvramCount
) {
 $finalState = $wmiState
 $confidence = "Unverifiable"
 $summary = $wmiDetail
 $hasConflict = $false

 if ($wmiState -eq "Conflict") {
  $finalState = "Conflict"
  $confidence = "Conflict"
  $hasConflict = $true
 } elseif ($wmiState -eq "Enabled") {
  if ($portWarn -and $physicalUsbCount -eq 0 -and (-not $nvramHasStrictUsb) -and $matchedNvramCount -le 0) {
   $finalState = "PortBlocked"
   $confidence = "CrossChecked"
   $summary = $wmiDetail + " | " + $portDetail
  } elseif ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) {
   $finalState = "Enabled"
   $confidence = "CrossConfirmed"
  } else {
   $finalState = "Enabled"
   $confidence = "WmiOnly"
  }
 } elseif ($wmiState -eq "Disabled") {
  if ($matchedNvramCount -gt 0 -or ($physicalUsbCount -gt 0 -and $nvramHasStrictUsb)) {
   $finalState = "Conflict"
   $confidence = "Conflict"
   $hasConflict = $true
   $summary = $wmiDetail + (U " / \uB2E8, UEFI NVRAM\uC5D0\uC11C USB \uBD80\uD305 \uD56D\uBAA9\uC774 \uC2E4\uC81C \uAC10\uC9C0\uB428")
  } else {
   $finalState = "Disabled"
   $confidence = if ($physicalUsbCount -gt 0) { "CrossConfirmed" } else { "WmiOnly" }
  }
 } else {
  if ($vendor -eq "Samsung") {
   $finalState = if ($physicalUsbCount -gt 0 -and -not ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb)) { "SuspectedDisabled" } else { "UnverifiableAMI" }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
   $summary = U "Samsung/AMI BIOS WMI \uBBF8\uC9C0\uC6D0"
  } elseif ($wmiState -in @("UnverifiableHP","UnverifiableDell")) {
   $finalState = if ($physicalUsbCount -gt 0 -and -not ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb)) { "SuspectedDisabled" } else { $wmiState }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
  } else {
   $finalState = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "UnverifiableNVRAM" } elseif ($physicalUsbCount -gt 0) { "SuspectedDisabled" } else { "UnverifiableAMI" }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
   $summary = U "WMI \uBBF8\uC9C0\uC6D0"
  }
 }

 return [PSCustomObject]@{
  UsbBootState = $finalState
  UsbBootConfidence = $confidence
  UsbBootDetail = $summary
  HasSignalConflict = $hasConflict
  IsConfirmedBlocked = ($finalState -in @("Disabled","PortBlocked"))
 }
}

function Get-BiosDiagnostics($sysInfo, [array]$usbDisks, [array]$bcdEntries, [int]$matchedNvramCount = -1, [bool]$firmwareEnumOk = $true, $inventory = $null) {
 if ($null -eq $usbDisks) { $usbDisks = @() }
 $vendor = $sysInfo.Vendor
 $koBootMgr = U "Windows \uBD80\uD305 \uAD00\uB9AC\uC790"
 $unknownDevRe = "^(?i)(unknown|" + (U "\uC54C\s*\uC218\s*\uC5C6\uC74C") + ")(\s|$)"
 $excludeDescPattern = "(?i)(Windows Boot Manager|" + [regex]::Escape($koBootMgr) + "|Hard Drive \(SATA|Hard Drive \(NVMe|PXE|IPV4|IPV6|IP4|IP6|HTTPs?\s*Boot|Network|Onboard NIC|Ethernet|GbE\s+Family|FE\s+Family|\bLAN\b|Wi-?Fi|Bluetooth|Built-in\s+EFI\s+Shell|SupportAssist|Sure\s*Recover|BIOS\s*Connect|Firmware\s*Update)"

 $connectedUsbHints = New-Object System.Collections.ArrayList
 foreach ($ud in $usbDisks) {
  if ($ud -and $ud.FriendlyName) {
   $cn = (([string]$ud.FriendlyName) -replace "(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "").Trim()
   if ($cn.Length -ge 3) { [void]$connectedUsbHints.Add([regex]::Escape($cn)) }
  }
 }
 $usbHintRe = if ($connectedUsbHints.Count -gt 0) { ($connectedUsbHints | Select-Object -Unique) -join "|" } else { "" }

 $nvramUsbEntries = @(
  $bcdEntries | Where-Object {
   $desc = [string]$_.Description
   $dev = ([string]$_.Device).Trim()
   $pth = ([string]$_.Path).Trim()
   $isBarePlaceholder = ((-not $dev) -and (-not $pth)) -or ($desc -match "(?i)USB\s*Floppy|Floppy/CD")
   $matchesConnUsb = ($usbHintRe -and ($desc -match $usbHintRe))
   $isInternalBusOnly = (-not $matchesConnUsb) -and ($desc -match "(?i)\b(SATA\d*|NVMe\d*)\b") -and ($desc -notmatch "(?i)\bUSB\b|External|Removable")
   $_.Identifier -ne "{fwbootmgr}" -and $_.Identifier -ne "{bootmgr}" -and
   ($desc -ne $script:FirmwareEntryLabel) -and
   ($desc -ne "SID Aux Tool - WinPE USB") -and
   (-not $isBarePlaceholder) -and
   (-not ($dev -and ($dev -match $unknownDevRe))) -and
   ($desc -notmatch $excludeDescPattern) -and
   (-not $isInternalBusOnly) -and
   ($matchesConnUsb -or ($desc -match "(?i)\bUSB\b|Removable|External|Flash|SanDisk|Ventoy|Phoenix|RTL9210|RTL9220|JMicron|ASMedia|HSEN|FireCuda|ADATA|Kingston|JetFlash|PMAP|UDisk|VendorCo|ProductCode"))
  }
 )
 $nvramHasStrictUsbEntry = ($nvramUsbEntries.Count -gt 0 -or $matchedNvramCount -gt 0)
 $effectiveMatchCount = if ($matchedNvramCount -ge 0) { $matchedNvramCount } else { $nvramUsbEntries.Count }

 $bootModeDiag = Get-BootModeDiagnostics $inventory
 $evidence = New-Object System.Collections.ArrayList
 foreach ($bs in $bootModeDiag.Signals) { [void]$evidence.Add(("BootMode: " + $bs)) }

 $wmiState = "Unknown"
 $wmiDetail = ""
 $fastBootWarn = $false
 $fastBootDetail = ""
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""

 if ($vendor -eq "HP") {
  $hpRaw = @()
  $hpOrdered = @()
  foreach ($hpCls in @("HP_BIOSEnumeration", "HPBIOS_BIOSEnumeration", "HP_BIOSSetting")) {
   try {
    $resCls = @(Get-CimInstance -Namespace "root\HP\InstrumentedBIOS" -ClassName $hpCls -ErrorAction Stop)
    if ($resCls.Count -gt 0) { $hpRaw += $resCls }
   } catch {}
  }
  try {
   $hpOrdered = @(Get-CimInstance -Namespace "root\HP\InstrumentedBIOS" -ClassName "HP_BIOSOrderedList" -ErrorAction Stop)
  } catch {}

  if ($hpRaw.Count -gt 0 -or $hpOrdered.Count -gt 0) {
   $hpRes = Resolve-HpBiosDiagnostics $hpRaw $hpOrdered
   $wmiState = $hpRes.UsbState
   $wmiDetail = $hpRes.UsbDetail
   $fastBootWarn = $hpRes.FastBootWarn
   $fastBootDetail = $hpRes.FastBootDetail
   $thirdPartyCaDisabled = [bool]$hpRes.ThirdPartyCaDisabled
   $portWarn = $hpRes.PortWarn
   $portDetail = $hpRes.PortDetail
   foreach ($ev in $hpRes.Evidence) { [void]$evidence.Add($ev) }
  } else {
   $wmiState = "UnverifiableHP"
   $wmiDetail = U "HP WMI \uC870\uD68C \uC2E4\uD328"
  }
 } elseif ($vendor -eq "Dell") {
  $dellRaw = @()
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman" -ClassName "DCIM_BIOSEnumeration" -ErrorAction Stop) } catch {}
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman\biosattributes" -ClassName "EnumerationAttribute" -ErrorAction Stop) } catch {}
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman\biosattributes" -ClassName "BooleanAttribute" -ErrorAction Stop) } catch {}

  if ($dellRaw.Count -gt 0) {
   $dellRes = Resolve-DellBiosDiagnostics $dellRaw
   $wmiState = $dellRes.UsbState
   $wmiDetail = $dellRes.UsbDetail
   $fastBootWarn = $dellRes.FastBootWarn
   $fastBootDetail = $dellRes.FastBootDetail
   if (-not $fastBootWarn -and $dellRes.FastBootMode -match "(?i)^Auto$" -and $usbDisks.Count -gt 0 -and $effectiveMatchCount -eq 0) {
    $fastBootWarn = $true
    $fastBootDetail = "Dell WMI: Fastboot = Auto"
   }
   $thirdPartyCaDisabled = [bool]$dellRes.ThirdPartyCaDisabled
   $portWarn = $dellRes.PortWarn
   $portDetail = $dellRes.PortDetail
   foreach ($ev in $dellRes.Evidence) { [void]$evidence.Add($ev) }
  } else {
   $wmiState = "UnverifiableDell"
   $wmiDetail = U "Dell WMI \uBBF8\uC9C0\uC6D0"
  }
 } elseif ($sysInfo.HintVendor -eq "Lenovo") {
  $lenRaw = @()
  try { $lenRaw = @(Get-CimInstance -Namespace "root\WMI" -ClassName "Lenovo_BiosSetting" -ErrorAction Stop) } catch {}
  if ($lenRaw.Count -gt 0) {
   $lenRes = Resolve-LenovoBiosDiagnostics $lenRaw
   if ($lenRes.UsbState -ne "Unknown") { $wmiState = $lenRes.UsbState; $wmiDetail = $lenRes.UsbDetail }
   $fastBootWarn = $lenRes.FastBootWarn; $fastBootDetail = $lenRes.FastBootDetail
   foreach ($ev in $lenRes.Evidence) { [void]$evidence.Add($ev) }
  }
 }

 $secApi = "Unavailable"
 try {
  $sbVal = Confirm-SecureBootUEFI -ErrorAction Stop
  if ($sbVal -is [bool]) { $secApi = if ($sbVal) { "On" } else { "Off" } }
 } catch {
  $secApi = "Unavailable"
 }
 $secReg = "Unavailable"
 try {
  $regSb = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State" -Name "UEFISecureBootEnabled" -ErrorAction Stop).UEFISecureBootEnabled
  if ($null -ne $regSb -and $regSb -eq 1) { $secReg = "On" }
  elseif ($null -ne $regSb -and $regSb -eq 0) { $secReg = "Off" }
 } catch {}

 $isLegMode = ($bootModeDiag.Mode -eq "Legacy")
 $secDiag = Resolve-SecureBootCrossCheck $secApi $secReg $isLegMode
 foreach ($ss in $secDiag.Signals) { [void]$evidence.Add(("SecureBoot: " + $ss)) }

 $verdict = Resolve-BiosCrossCheckVerdict `
  $vendor $wmiState $wmiDetail $portWarn $portDetail `
  $nvramHasStrictUsbEntry $usbDisks.Count $effectiveMatchCount
 if ((-not $firmwareEnumOk) -and $verdict.UsbBootState -eq "SuspectedDisabled") {
  $verdict.UsbBootState = "UnverifiableAccess"
  $verdict.UsbBootConfidence = "Unverifiable"
 }

 return [PSCustomObject]@{
  BootMode = $bootModeDiag
  FirmwareEnumOk = $firmwareEnumOk
  SecureBoot = $secDiag.IsOnOrRisk
  SecureBootState = $secDiag.State
  SecureBootConfidence = $secDiag.Confidence
  ThirdPartyUefiCaDisabled = $thirdPartyCaDisabled
  UsbBootState = $verdict.UsbBootState
  UsbBootConfidence = $verdict.UsbBootConfidence
  UsbBootDetail = $verdict.UsbBootDetail
  HasSignalConflict = ($verdict.HasSignalConflict -or $secDiag.State -eq "Conflict" -or $bootModeDiag.Confidence -eq "Conflict")
  IsConfirmedBlocked = $verdict.IsConfirmedBlocked
  FastBootWarn = $fastBootWarn
  FastBootDetail = $fastBootDetail
  PortWarn = $portWarn
  PortDetail = $portDetail
  CanBootMenu = ($bootModeDiag.CanBootMenu -and (-not $verdict.IsConfirmedBlocked))
  BiosHint = $sysInfo.BiosHint
  BiosGuideShort = $sysInfo.BiosGuideShort
  Evidence = @($evidence)
 }
}
# ==============================================================================
# Module 04: Physical USB Inspection, Multi-Boot Detection, Verified Direct Boot,
#            4-Rule Decision Engine
# ==============================================================================

$script:OneClickUsbEngineApiVersion = "1.0"

function ConvertTo-SafeDeviceRegex([string]$token) {
 if ([string]::IsNullOrWhiteSpace($token)) { return "" }
 $t = $token.Trim()
 $escaped = [regex]::Escape($t)
 if ($t -match '(?i)HarddiskVolume\d+$') {
  return ($escaped + "(?!\d)")
 }
 return $escaped
}

function Get-PartitionDevicePatterns($partObj) {
 $pats = New-Object System.Collections.ArrayList
 if (-not $partObj) { return @() }
 if ($partObj.DriveLetter) {
  $dl = ([string]$partObj.DriveLetter).Trim([char]0).Trim().TrimEnd(':')
  if ($dl -and ($dl -match '^[A-Za-z]$')) {
   [void]$pats.Add("partition=$($dl):")
   [void]$pats.Add("[$($dl):]")
   $ntFromLtr = Resolve-DosDeviceTarget "$($dl):"
   if ($ntFromLtr) { [void]$pats.Add(("partition=" + $ntFromLtr)) }
  }
 }
 if ($partObj.AccessPaths) {
  foreach ($ap in @($partObj.AccessPaths)) {
   $apStr = ([string]$ap).Trim()
   if ($apStr -match '^\\\\\?\\(Volume\{[^\}]+\})\\?$') {
    $volGuid = $matches[1]
    [void]$pats.Add($volGuid)
    $ntDev = Resolve-DosDeviceTarget $volGuid
    if ($ntDev) { [void]$pats.Add(("partition=" + $ntDev)) }
   }
  }
 }
 if ($partObj.Guid) {
  $gStr = ([string]$partObj.Guid).Trim()
  if ($gStr -and $gStr -ne "{00000000-0000-0000-0000-000000000000}") {
   [void]$pats.Add($gStr.Trim('{}'))
  }
 }
 return @($pats | Select-Object -Unique)
}

function Test-UefiFatFileSystem([string]$fileSystem) {
 return ($fileSystem -match '^(?:FAT|FAT12|FAT16|FAT32)$')
}

function Get-RawPartitionFsHint([int]$diskNum, [int64]$offset) {
 if ($diskNum -lt 0 -or $offset -le 0) { return "" }
 $fsStream = $null
 try {
  $fsStream = New-Object System.IO.FileStream("\\.\PhysicalDrive$diskNum", [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
  [void]$fsStream.Seek($offset, [System.IO.SeekOrigin]::Begin)
  $buf = New-Object byte[] 512
  $read = $fsStream.Read($buf, 0, 512)
  if ($read -ge 90 -and $buf[510] -eq 0x55 -and $buf[511] -eq 0xAA) {
   $oem = [System.Text.Encoding]::ASCII.GetString($buf, 3, 8)
   $fat16 = [System.Text.Encoding]::ASCII.GetString($buf, 54, 5)
   $fat32 = [System.Text.Encoding]::ASCII.GetString($buf, 82, 5)
   if ($fat32 -eq "FAT32") { return "FAT32" }
   if ($fat16 -match "^FAT1[26]" -or $fat16 -match "^FAT\s") { return "FAT16" }
   if ($oem -match "^EXFAT") { return "exFAT" }
   if ($oem -match "^NTFS") { return "NTFS" }
  }
 } catch {} finally {
  if ($fsStream) { try { $fsStream.Dispose() } catch {} }
 }
 return ""
}

function Test-MbrZeroSignature([int]$diskNum) {
 if ($diskNum -lt 0) { return $false }
 $fsStream = $null
 try {
  $fsStream = New-Object System.IO.FileStream("\\.\PhysicalDrive$diskNum", [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
  $buf = New-Object byte[] 512
  $read = $fsStream.Read($buf, 0, 512)
  if ($read -ge 512 -and $buf[510] -eq 0x55 -and $buf[511] -eq 0xAA) {
   return ($buf[440] -eq 0 -and $buf[441] -eq 0 -and $buf[442] -eq 0 -and $buf[443] -eq 0)
  }
 } catch {} finally {
  if ($fsStream) { try { $fsStream.Dispose() } catch {} }
 }
 return $false
}

function Test-IsConfirmedUefiNvramEntry($entry) {
 if (-not $entry) { return $false }
 $desc = [string]$entry.Description
 $dev  = ([string]$entry.Device).Trim()
 $pth  = ([string]$entry.Path).Trim()
 return (($desc -match "(?i)\bUEFI\b|\bEFI\b") -or ($pth -match "(?i)\.efi$") -or ($dev -match "(?i)^partition="))
}

# Locate the best UEFI .efi bootloader binary on a mounted root or \\?\Volume{GUID}\ root
function Find-BestEfiBinaryOnRoot([string]$rootPath) {
 if ([string]::IsNullOrWhiteSpace($rootPath)) { return "" }
 $r = $rootPath.TrimEnd('\')
 $orderedEfiCandidates = @(
  "EFI\BOOT\BOOTX64.EFI",
  "EFI\Microsoft\Boot\bootmgfw.efi",
  "EFI\BOOT\grubx64.efi",
  "EFI\BOOT\BOOTAA64.EFI",
  "EFI\BOOT\BOOTIA32.EFI"
 )
 foreach ($rel in $orderedEfiCandidates) {
  try {
   if ([System.IO.File]::Exists(($r + "\" + $rel))) { return ("\" + $rel) }
  } catch {}
 }
 try {
  if ([System.IO.File]::Exists(($r + "\bootmgr.efi")) -and
      ([System.IO.File]::Exists(($r + "\EFI\Microsoft\Boot\BCD")) -or [System.IO.File]::Exists(($r + "\Boot\BCD")))) {
   return "\bootmgr.efi"
  }
 } catch {}
 try {
  $efiRoot = $r + "\EFI"
  $skipEfiLeafRe = "^(?i)(memtest.*|mokmanager|mmx64|mmia32|mmaa64|fbx64|fbia32|fbaa64|fallback|shell.*|ntfs_.*|exfat_.*)\.efi$"
  if ([System.IO.Directory]::Exists($efiRoot)) {
   $preferredSubHits = New-Object System.Collections.ArrayList
   $otherSubHits = New-Object System.Collections.ArrayList
   foreach ($subDir in @([System.IO.Directory]::GetDirectories($efiRoot))) {
    $subLeaf = [System.IO.Path]::GetFileName($subDir)
    if ($subLeaf -match "^(?i)Rufus$") { continue }
    foreach ($ef in @([System.IO.Directory]::GetFiles($subDir, "*.efi"))) {
     $fn = [System.IO.Path]::GetFileName($ef)
     if ($fn -notmatch $skipEfiLeafRe) {
      $relHit = "\EFI\" + $subLeaf + "\" + $fn
      if ($fn -match "^(?i)(shimx64|grubx64|bootx64|bootmgfw)\.efi$") { [void]$preferredSubHits.Add($relHit) }
      else { [void]$otherSubHits.Add($relHit) }
     }
    }
   }
   if ($preferredSubHits.Count -gt 0) { return [string]$preferredSubHits[0] }
   if ($otherSubHits.Count -gt 0) { return [string]$otherSubHits[0] }
  }
 } catch {}
 return ""
}

# Enumerate distinct OS/boot-manager vendor directories inside \EFI (excluding generic BOOT & Rufus driver folder)
function Get-DistinctEfiVendorLoadersOnRoot([string]$rootPath) {
 $vendors = New-Object System.Collections.ArrayList
 if ([string]::IsNullOrWhiteSpace($rootPath)) { return @() }
 $efiRoot = $rootPath.TrimEnd('\') + "\EFI"
 $skipLeafRe = "^(?i)(memtest.*|mokmanager|mmx64|mmia32|mmaa64|fbx64|fbia32|fbaa64|fallback|shell.*|ntfs_.*|exfat_.*)\.efi$"
 try {
  if ([System.IO.Directory]::Exists($efiRoot)) {
   foreach ($subDir in @([System.IO.Directory]::GetDirectories($efiRoot))) {
    $leaf = [System.IO.Path]::GetFileName($subDir)
    if ($leaf -match "^(?i)(BOOT|Rufus)$") { continue }
    $hasBootEfi = $false
    foreach ($ef in @([System.IO.Directory]::GetFiles($subDir, "*.efi"))) {
     $fn = [System.IO.Path]::GetFileName($ef)
     if ($fn -notmatch $skipLeafRe) { $hasBootEfi = $true; break }
    }
    if (-not $hasBootEfi -and $leaf -match "^(?i)Microsoft$") {
     if ([System.IO.File]::Exists(($subDir + "\Boot\bootmgfw.efi"))) { $hasBootEfi = $true }
    }
    if ($hasBootEfi) { [void]$vendors.Add($leaf) }
   }
  }
 } catch {}
 return @($vendors | Select-Object -Unique)
}

# Check for standalone bootable OS / WinPE / Linux Live payload on a partition root
function Test-BootableOsPayloadOnRoot([string]$rootPath) {
 if ([string]::IsNullOrWhiteSpace($rootPath)) { return $false }
 $r = $rootPath.TrimEnd('\')
 $bootPayloadMarkers = @(
  "sources\boot.wim",
  "PhoenixPE.cfg",
  "PhoenixPE.ini",
  "HBCD_PE.ini",
  "casper\vmlinuz",
  "casper\vmlinuz.efi",
  "live\vmlinuz",
  "images\pxeboot\vmlinuz",
  "isolinux\vmlinuz",
  "arch\boot\x86_64\vmlinuz-linux"
 )
 foreach ($m in $bootPayloadMarkers) {
  try { if ([System.IO.File]::Exists(($r + "\" + $m))) { return $true } } catch {}
 }
 try {
  if ([System.IO.Directory]::Exists(($r + "\sources"))) {
   foreach ($wf in @([System.IO.Directory]::GetFiles(($r + "\sources"), "*.wim"))) {
    $wName = [System.IO.Path]::GetFileName($wf)
    if ($wName -notmatch "^(?i)install\.wim$") { return $true }
   }
  }
 } catch {}
 return $false
}

function Test-LegacyBootOnRoot([string]$rootPath) {
 if ([string]::IsNullOrWhiteSpace($rootPath)) { return $false }
 $r = $rootPath.TrimEnd('\')
 try {
  if ([System.IO.File]::Exists(($r + "\bootmgr")) -and [System.IO.File]::Exists(($r + "\Boot\BCD"))) { return $true }
  if ([System.IO.File]::Exists(($r + "\grldr")) -or [System.IO.File]::Exists(($r + "\ntldr"))) { return $true }
  if ([System.IO.File]::Exists(($r + "\isolinux\isolinux.bin")) -or [System.IO.File]::Exists(($r + "\syslinux\syslinux.cfg")) -or [System.IO.File]::Exists(($r + "\syslinux.cfg"))) { return $true }
  if ([System.IO.Directory]::Exists(($r + "\boot\grub\i386-pc"))) { return $true }
 } catch {}
 return $false
}

function Get-MultiBootManagerTagOnRoot([string]$rootPath) {
 if ([string]::IsNullOrWhiteSpace($rootPath)) { return "" }
 $r = $rootPath.TrimEnd('\')
 try {
  if ([System.IO.Directory]::Exists(($r + "\EFI\refind")) -or [System.IO.File]::Exists(($r + "\EFI\BOOT\refind.conf"))) { return "rEFInd" }
  if ([System.IO.Directory]::Exists(($r + "\EFI\CLOVER"))) { return "Clover" }
  if ([System.IO.Directory]::Exists(($r + "\EFI\OC")) -and [System.IO.File]::Exists(($r + "\EFI\OC\OpenCore.efi"))) { return "OpenCore" }
  if ([System.IO.Directory]::Exists(($r + "\YUMI")) -or [System.IO.Directory]::Exists(($r + "\multiboot"))) { return "YUMI/MultiBoot" }
  if ([System.IO.Directory]::Exists(($r + "\_ISO")) -and [System.IO.Directory]::Exists(($r + "\_ISO\MAINMENU"))) { return "Easy2Boot" }
  if ([System.IO.Directory]::Exists(($r + "\WINSETUP"))) { return "WinSetupFromUSB" }
  if ([System.IO.Directory]::Exists(($r + "\AIO\Files")) -or [System.IO.File]::Exists(($r + "\AIO\grub\grub.cfg"))) { return "AIO Boot" }
  if ([System.IO.Directory]::Exists(($r + "\SARDU"))) { return "SARDU" }
 } catch {}
 return ""
}

# Verify the PE signature and its Microsoft UEFI CA when the Windows trust store lacks the root.
function Test-MicrosoftUefiCaSignature([string]$efiFilePath) {
 if (-not ("OneClickUsbSignature.Trust" -as [type])) {
  Add-Type -Language CSharp -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;

namespace OneClickUsbSignature
{
 public static class Trust
 {
  [StructLayout(LayoutKind.Sequential)]
  private struct TrustFile
  {
   public uint Size;
   public IntPtr Path;
   public IntPtr FileHandle;
   public IntPtr KnownSubject;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct TrustData
  {
   public uint Size;
   public IntPtr PolicyCallback;
   public IntPtr SipClient;
   public uint UiChoice;
   public uint RevocationChecks;
   public uint UnionChoice;
   public IntPtr File;
   public uint StateAction;
   public IntPtr StateData;
   public IntPtr UrlReference;
   public uint ProviderFlags;
   public uint UiContext;
   public IntPtr SignatureSettings;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct ProviderCertificate
  {
   public uint Size;
   public IntPtr Context;
  }

  [DllImport("wintrust.dll", ExactSpelling = true)]
  private static extern int WinVerifyTrust(IntPtr window, ref Guid action, ref TrustData data);

  [DllImport("wintrust.dll", ExactSpelling = true)]
  private static extern IntPtr WTHelperProvDataFromStateData(IntPtr state);

  [DllImport("wintrust.dll", ExactSpelling = true)]
  private static extern IntPtr WTHelperGetProvSignerFromChain(IntPtr provider, uint signer, bool counterSigner, uint counterIndex);

  [DllImport("wintrust.dll", ExactSpelling = true)]
  private static extern IntPtr WTHelperGetProvCertFromChain(IntPtr signer, uint certificate);

  public static bool HasMicrosoftUefiCa(string path)
  {
   const uint UntrustedRoot = 0x800B0109;
   const uint CacheOnlyUrlRetrieval = 0x1000;
   Guid action = new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE");
   TrustFile file = new TrustFile { Size = (uint)Marshal.SizeOf(typeof(TrustFile)) };
   TrustData data = new TrustData {
    Size = (uint)Marshal.SizeOf(typeof(TrustData)), UiChoice = 2, UnionChoice = 1,
    StateAction = 1, ProviderFlags = CacheOnlyUrlRetrieval
   };

   try
   {
    file.Path = Marshal.StringToHGlobalUni(path);
    data.File = Marshal.AllocHGlobal((int)file.Size);
    Marshal.StructureToPtr(file, data.File, false);
    uint result = unchecked((uint)WinVerifyTrust(new IntPtr(-1), ref action, ref data));
    if ((result != 0 && result != UntrustedRoot) || data.StateData == IntPtr.Zero) return false;

    IntPtr provider = WTHelperProvDataFromStateData(data.StateData);
    if (provider == IntPtr.Zero) return false;
    IntPtr signer = WTHelperGetProvSignerFromChain(provider, 0, false, 0);
    if (signer == IntPtr.Zero) return false;
    IntPtr issuer = WTHelperGetProvCertFromChain(signer, 1);
    if (issuer == IntPtr.Zero) return false;
    ProviderCertificate ca = (ProviderCertificate)Marshal.PtrToStructure(issuer, typeof(ProviderCertificate));
    if (ca.Context == IntPtr.Zero) return false;
    using (X509Certificate2 certificate = new X509Certificate2(ca.Context))
    {
     string thumbprint = certificate.Thumbprint;
     return thumbprint == "46DEF63B5CE61CF8BA0DE2E6639C1019D0ED14F3" || // Microsoft Corporation UEFI CA 2011
            thumbprint == "B5EEB4A6706048073F0ED296E7F580A790B59EAA";    // Microsoft UEFI CA 2023
    }
   }
   finally
   {
    if (data.StateData != IntPtr.Zero)
    {
     data.StateAction = 2;
     WinVerifyTrust(new IntPtr(-1), ref action, ref data);
    }
    if (data.File != IntPtr.Zero) Marshal.FreeHGlobal(data.File);
    if (file.Path != IntPtr.Zero) Marshal.FreeHGlobal(file.Path);
   }
  }
 }
}
'@
 }
 return [OneClickUsbSignature.Trust]::HasMicrosoftUefiCa($efiFilePath)
}

# Returns: "SignedWindowsPca", "SignedUefiCa", "Unsigned", or "Unknown"
function Get-EfiSecureBootSignStatus([string]$fullEfiFilePath) {
 if ([string]::IsNullOrWhiteSpace($fullEfiFilePath)) { return "Unknown" }
 try {
  if (-not [System.IO.File]::Exists($fullEfiFilePath)) { return "Unknown" }
  $sig = Get-AuthenticodeSignature -LiteralPath $fullEfiFilePath -ErrorAction Stop
  if (-not $sig -or $sig.Status -in @("NotSigned", "HashMismatch", "NotSupportedFileFormat", "Incompatible") -or $null -eq $sig.SignerCertificate) {
   return "Unsigned"
  }
  $subj = [string]$sig.SignerCertificate.Subject
  $iss  = [string]$sig.SignerCertificate.Issuer
  if ($sig.Status -in @("Valid", "NotTrusted") -and ($iss -match "(?i)Microsoft\s+Windows\s+Production\s+PCA|Windows\s+UEFI\s+CA\s+2023" -or ($sig.Status -eq "Valid" -and $subj -match "(?i)CN=Microsoft\s+Windows(?:,|$)"))) {
   return "SignedWindowsPca"
  }
  if ($iss -match "(?i)CN=Microsoft(?:\s+Corporation)?\s+UEFI\s+CA\b") {
   if ($sig.Status -eq "Valid" -or
       ($sig.Status -in @("UnknownError", "NotTrusted") -and (Test-MicrosoftUefiCaSignature $fullEfiFilePath))) {
    return "SignedUefiCa"
   }
  }
  return "Unknown"
 } catch {
  return "Unknown"
 }
}

function Get-PartitionEfiSignStatus([string]$rootPath, [string]$efiRelPath, [bool]$isRufusShim, [string]$payloadFs = "NTFS") {
 if ([string]::IsNullOrWhiteSpace($rootPath) -or [string]::IsNullOrWhiteSpace($efiRelPath)) { return "Unknown" }
 $r = $rootPath.TrimEnd('\')
 $mainSign = Get-EfiSecureBootSignStatus ($r + $efiRelPath)
 if ($mainSign -eq "Unsigned" -or $mainSign -eq "Unknown") { return $mainSign }
 if ($isRufusShim) {
  $drvRel = if ($payloadFs -match "^(?i)exFAT$") { "\EFI\Rufus\exfat_x64.efi" } else { "\EFI\Rufus\ntfs_x64.efi" }
  $drvFull = $r + $drvRel
  $drvStatus = Get-EfiSecureBootSignStatus $drvFull
  if ($drvStatus -in @("Unsigned", "Unknown")) { return $drvStatus }
  if ($drvStatus -eq "SignedUefiCa") { $mainSign = "SignedUefiCa" }
 }
 return $mainSign
}

function Get-UsbBootRootSignals([string]$rootPath) {
 if (-not $rootPath) { return }
 $root = $rootPath.TrimEnd('\')
 $efi = $root + "\EFI"
 $shimPath = ""
 $hasGrub = $false
 try {
  if ([IO.Directory]::Exists($efi)) {
   $directories = @($efi + "\BOOT") + @([IO.Directory]::GetDirectories($efi) | Sort-Object)
   foreach ($directory in $directories) {
    if (-not $shimPath -and [IO.File]::Exists($directory + "\shimx64.efi")) {
     $shimPath = $directory.Substring($root.Length) + "\shimx64.efi"
    }
    if ([IO.File]::Exists($directory + "\grubx64.efi")) { $hasGrub = $true }
   }
  }
 } catch {}
 $hasMokManager = ([IO.File]::Exists($efi + "\BOOT\MokManager.efi") -or [IO.File]::Exists($efi + "\BOOT\mmx64.efi"))
 $hasMokKey = ([IO.File]::Exists($root + "\ENROLL_THIS_KEY_IN_MOKMANAGER.cer") -or [IO.File]::Exists($efi + "\BOOT\ENROLL_THIS_KEY_IN_MOKMANAGER.cer"))
 $windowsManagerPath = "\EFI\Microsoft\Boot\bootmgfw.efi"
 return [PSCustomObject]@{
  VentoyData = ([IO.File]::Exists($root + "\ventoy\ventoy.json") -or [IO.File]::Exists($root + "\ventoy.json") -or
                [IO.File]::Exists($root + "\ventoy.dat") -or [IO.Directory]::Exists($efi + "\Ventoy"))
  VentoySecureBootMarkers = ($hasMokManager -and $hasMokKey)
  RufusShim = ([IO.Directory]::Exists($efi + "\Rufus"))
  LinuxPayload = ([IO.Directory]::Exists($root + "\casper") -or [IO.Directory]::Exists($root + "\live") -or [IO.Directory]::Exists($root + "\isolinux"))
  HasGrub = $hasGrub
  LinuxShimPath = $shimPath
  WindowsManagerPath = if ([IO.File]::Exists($root + $windowsManagerPath)) { $windowsManagerPath } else { "" }
  WindowsPayload = [IO.File]::Exists($root + "\Windows\System32\winload.efi")
 }
}

function Set-BootPartitionSignals($state, $signals, [string]$root, [string]$efiPath, [bool]$hasPayload) {
 $state.HasEfiBinary = [bool]$efiPath
 $state.HasPayload = $hasPayload
 if (-not $signals) { return }
 $state.HasPayload = ($hasPayload -or $signals.WindowsPayload)
 $state.WindowsPayload = [bool]$signals.WindowsPayload
 $state.WindowsManagerPath = [string]$signals.WindowsManagerPath
 $state.LinuxLoader = ($signals.HasGrub -or [bool]$signals.LinuxShimPath)
 $state.LinuxPayload = [bool]$signals.LinuxPayload
 $state.LinuxShimPath = [string]$signals.LinuxShimPath
 if ($state.LinuxShimPath) { $state.LinuxShimSign = Get-EfiSecureBootSignStatus ($root.TrimEnd('\') + $state.LinuxShimPath) }
 if ($state.WindowsManagerPath) { $state.WindowsManagerSign = Get-EfiSecureBootSignStatus ($root.TrimEnd('\') + $state.WindowsManagerPath) }
 $state.VentoySecureBootMarkers = [bool]$signals.VentoySecureBootMarkers
 $state.VentoyData = ($state.VentoyData -or $signals.VentoyData)
}

function Get-PhysicalUsbInfo([array]$usbDisks, [array]$internalDisks = @(), [bool]$probeHiddenCandidates = $true, $inventory = $null) {
 $rawUsbItems = @()
 $usbDrivePatterns = @()
 $usbStrictModelPatterns = @()
 $usbPartPatterns = @()
 $anyEfiReadyUsb = $false
 $anyDirectBootUsb = $false
 $anyVentoy = $false
 $anyUefiNtfs = $false
 $selfLoc = Get-SelfHostLocationInfo $inventory

 $internalWords = @{}
 foreach ($idisk in $internalDisks) {
  if ($idisk -and $idisk.FriendlyName) {
   $iClean = (([string]$idisk.FriendlyName) -replace "(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "").Trim()
   foreach ($iw in ($iClean -split "[\s_-]+")) {
    if ($iw.Length -ge 3) { $internalWords[$iw.ToLower()] = $true }
   }
  }
 }

 $genericNoiseRe = "^(?i)(USB|SSD|HDD|Disk|Drive|Device|General|Generic|Flash|Storage|Media|Mass|UFD|SCSI|SATA|NVMe|PCIE|ATA|Realtek|Pro|Plus|Max|Mini|Ultra|Extreme|Evo|Basic|Portable|External|Pocket|Shield|Gaming|Super|Speed|Dual|Type|TypeC|Corp|Inc|Ltd|Tech|3\.0|2\.0|3\.1|3\.2|3\.2Gen1|3\.2Gen2|Gen1|Gen2|Gen3|Gen4|\d+(\.\d+)?|\d+\s*[KMGT]B|\d+G)$"
 foreach ($disk in $usbDisks) {
  $dNum = [int]$disk.Number
  $sizeGB = [math]::Round($disk.Size / 1GB, 1)
  $hasMockParts = ($null -ne $disk.PSObject.Properties["MockPartitions"] -and $null -ne $disk.MockPartitions)
  $parts = @(if ($hasMockParts) { $disk.MockPartitions | Sort-Object PartitionNumber } else {
   if (-not $inventory) { $inventory = Get-DiskInventory }
   Get-DiskPartitionsNormalized $dNum $inventory
  })
  $drvLetters = @()
  $mountedLettersOnly = @()
  $diskDevPatterns = @()
  $candidateHiddenParts = New-Object System.Collections.ArrayList

  $hasLegacyBoot = $false
  $diskIsUefiNtfs = $false
  $rufusPayloadFs = ""
  $ventoyEspPart = 0
  $diskStyle = [string]$disk.PartitionStyle
  if ($diskStyle -notin @("MBR", "GPT")) {
   if (@($parts | Where-Object { $_.GptType }).Count) { $diskStyle = "GPT" }
   elseif (@($parts | Where-Object { $null -ne $_.MbrType }).Count) { $diskStyle = "MBR" }
  }
  $isSelfUsb = (($null -ne $disk.PSObject.Properties["IsSelfHostUsb"] -and [bool]$disk.IsSelfHostUsb) -or ($selfLoc.DiskNumber -ge 0 -and $dNum -eq $selfLoc.DiskNumber))
  $wasPresentAtBoot = ($null -ne $disk.PSObject.Properties["WasPresentAtOsBoot"] -and [bool]$disk.WasPresentAtOsBoot)
  $arrivalState = if ($disk.PSObject.Properties["ArrivalState"]) { $disk.ArrivalState } elseif ($wasPresentAtBoot) { "AtBoot" } else { "Unknown" }
  $hasZeroMbrSig = if ($null -ne $disk.PSObject.Properties["MockZeroMbrSignature"]) {
   [bool]$disk.MockZeroMbrSignature
  } elseif ((-not $hasMockParts) -and ($diskStyle -eq "MBR")) {
   Test-MbrZeroSignature $dNum
  } else { $false }
  $peLabel = ""

  $partStates = @{}
  $efiVendorLoaders = New-Object System.Collections.ArrayList
  $multiBootManagers = New-Object System.Collections.ArrayList

  $bestScore = -1
  $bestPartNum = 0
  $bestPartGuid = ""
  $bestBootDev = ""
  $bestBootNtDev = ""
  $bestPartPatterns = @()
  $bestEfiPath = ""
  $bestBootFs = ""
  $bestSignStatus = "Unknown"
  $bestShimRoot = ""
  $bestPartDisplay = ""
  $bestFallbackScore = -1
  $fallbackBootDev = ""
  $fallbackBootNtDev = ""
  $fallbackEfiPath = ""
  $fallbackSignStatus = "Unknown"

  $rawModel = if ($disk.FriendlyName) { [string]$disk.FriendlyName } else { "USB Disk" }
  $cleanName = (($rawModel -replace "(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "") -replace "^[\s_]+|[\s_]+$", "" -replace "\s{2,}", " ").Trim()
  if (-not $cleanName) { $cleanName = $rawModel.Trim() }

  $diskStrictModelPatterns = New-Object System.Collections.ArrayList
  if ($cleanName) {
   [void]$diskStrictModelPatterns.Add([regex]::Escape($cleanName))
   $noLeadUsb = ($cleanName -replace "^(?i)USB\s+", "").Trim()
   if ($noLeadUsb -and $noLeadUsb -ne $cleanName -and $noLeadUsb.Length -ge 4) {
    [void]$diskStrictModelPatterns.Add([regex]::Escape($noLeadUsb))
   }
   $rawCandidateWords = New-Object System.Collections.ArrayList
   foreach ($w in ($cleanName -split "[\s_]+")) { [void]$rawCandidateWords.Add($w) }
   foreach ($w in ($cleanName -split "[\s_-]+")) { [void]$rawCandidateWords.Add($w) }
   if ($disk.PSObject.Properties["PnpTokens"] -and $disk.PnpTokens) {
    foreach ($pt in @($disk.PnpTokens)) {
     if ($pt) {
      [void]$rawCandidateWords.Add([string]$pt)
      foreach ($pw in (([string]$pt) -split "[\s_-]+")) { [void]$rawCandidateWords.Add($pw) }
     }
    }
   }
   foreach ($cw in @($rawCandidateWords)) {
    if ($cw -match "^([A-Za-z]{3,}\d{3,})[A-Za-z]$") {
     [void]$rawCandidateWords.Add($matches[1])
    }
   }
   if ($cleanName -match "(?i)\b(Samsung|Crucial|Kingston|SanDisk|SK\s*hynix|Lexar|ADATA)\b.*\b([TX]\d|XS\d{3,4})\b") {
    [void]$diskStrictModelPatterns.Add(([regex]::Escape($matches[1]) + "\s+" + [regex]::Escape($matches[2])))
   }
   foreach ($word in ($rawCandidateWords | Select-Object -Unique)) {
    $wTrim = ([string]$word).Trim()
    if ($wTrim.Length -ge 3 -and
        ($wTrim -notmatch $genericNoiseRe) -and
        (-not $internalWords.ContainsKey($wTrim.ToLower()))) {
     [void]$diskStrictModelPatterns.Add([regex]::Escape($wTrim))
    }
   }
  }
  $usbStrictModelPatterns += @($diskStrictModelPatterns)

  foreach ($p in $parts) {
   if ($p.GptType -eq $script:GptMsrGuid -or [int64]$p.Size -le 0) { continue }

   $pNum = [int]$p.PartitionNumber
   $pLtr = if ($p.DriveLetter -and ([string]$p.DriveLetter).Trim([char]0).Trim() -match '^([A-Za-z])$') { $matches[1].ToUpper() } else { "" }
   if ($selfLoc.DiskNumber -lt 0 -and $pLtr -and $pLtr -eq $selfLoc.DriveLetter) { $isSelfUsb = $true }

   $partDevPats = @(Get-PartitionDevicePatterns $p)
   $usbDrivePatterns += $partDevPats
   $diskDevPatterns += $partDevPats
   $usbPartPatterns += "(?:Partition|Part)\s+$pNum\b"

   $fs = if ($hasMockParts) { [string]$p.MockFileSystem } else { [string]$p.FileSystem }
   $volLabel = if ($hasMockParts) { ([string]$p.MockLabel).Trim() } else { ([string]$p.FileSystemLabel).Trim() }
  $volGuidPath = if ($p.PSObject.Properties["VolumePath"]) { [string]$p.VolumePath } else { "" }
  $ntVolDev = if ($hasMockParts) {
   if ($p.PSObject.Properties["MockNtDevice"]) { [string]$p.MockNtDevice }
  } elseif ($p.NtDevice) { "partition=" + $p.NtDevice } else { "" }
   if ($ntVolDev) {
    $usbDrivePatterns += $ntVolDev
    $diskDevPatterns += $ntVolDev
    if ($partDevPats -notcontains $ntVolDev) { $partDevPats += $ntVolDev }
   }

   if (-not $fs -and -not $pLtr -and -not $hasMockParts -and $p.PSObject.Properties["Offset"] -and $null -ne $p.Offset) {
    $fs = Get-RawPartitionFsHint $dNum ([int64]$p.Offset)
   }

   $isPartRufusShim = ($volLabel -match "(?i)^UEFI_NTFS$")
   $isEfiGpt = ($p.GptType -eq $script:GptEfiGuid)
   $isRecovGpt = ($p.GptType -eq $script:GptRecoveryGuid)
   $isEfiMbr = ($null -ne $p.MbrType -and ($script:MbrEfiFatTypes -contains [int]$p.MbrType))
   $isStrictEspType = $isEfiGpt -or ($null -ne $p.MbrType -and [int]$p.MbrType -eq 239)
   $isTrueFatFs = Test-UefiFatFileSystem $fs
   $isPartVentoyEsp = (($isTrueFatFs -or -not $fs) -and
    (($volLabel -ieq "VTOYEFI") -or ($null -ne $p.MbrType -and [int]$p.MbrType -eq 239) -or
     ($isEfiGpt -and [int64]$p.Size -eq 32MB)))
   if ($fs -in @("NTFS", "exFAT") -and -not $rufusPayloadFs) { $rufusPayloadFs = $fs }
   $isBootLabel = ($volLabel -match "(?i)^(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|ESD-USB|ESD-ISO|HBCD_PE|EFI|BOOT)$")

   $probeRoot = if ($p.PSObject.Properties["MockProbeRoot"] -and $p.MockProbeRoot) {
    [string]$p.MockProbeRoot
   } elseif (-not $hasMockParts) {
    if ($pLtr -and (Test-FsEntryExists "$($pLtr):\")) { "$($pLtr):\" }
    elseif ($volGuidPath -and (Test-FsEntryExists $volGuidPath)) { $volGuidPath }
   }
   $rootSignals = Get-UsbBootRootSignals $probeRoot
   $efiRelPath = if ($probeRoot) { Find-BestEfiBinaryOnRoot $probeRoot } else { "" }
   $ventoyDefaultPath = "\EFI\BOOT\BOOTX64.EFI"
   if ($isPartVentoyEsp -and $probeRoot -and [IO.File]::Exists($probeRoot.TrimEnd('\') + $ventoyDefaultPath)) {
    $efiRelPath = $ventoyDefaultPath
   }
   $hasOsPayload = if ($probeRoot) { Test-BootableOsPayloadOnRoot $probeRoot } else { $false }
   $hasLegFiles = if ($probeRoot) { Test-LegacyBootOnRoot $probeRoot } else { $false }
   $mgrTag = if ($probeRoot) { Get-MultiBootManagerTagOnRoot $probeRoot } else { "" }
   if ($mgrTag) { [void]$multiBootManagers.Add($mgrTag) }

   if ($probeRoot) {
    $isPartRufusShim = ($isPartRufusShim -or $rootSignals.RufusShim)
    foreach ($vl in @(Get-DistinctEfiVendorLoadersOnRoot $probeRoot)) {
     [void]$efiVendorLoaders.Add($vl)
    }
   }

   if ($isPartRufusShim) { $diskIsUefiNtfs = $true; $anyUefiNtfs = $true }
   if ($hasLegFiles) { $hasLegacyBoot = $true }

   if (-not $peLabel -and $volLabel -and ($hasOsPayload -or $volLabel -match "(?i)PE|WIN|BOOT|ESD|VENTOY") -and $volLabel -notmatch "^(?i)(UEFI_NTFS|EFI|VTOYEFI|Driver|Data|New Volume)$") {
    $peLabel = $volLabel
   }

   $isUnprobedHidden = (-not $probeRoot) -and (-not $pLtr) -and (
    $isEfiGpt -or $isRecovGpt -or $isEfiMbr -or $isTrueFatFs -or $isBootLabel -or
    ($parts.Count -ge 2 -and [int64]$p.Size -ge 512KB -and [int64]$p.Size -le 16GB)
   )
   if ($isUnprobedHidden) {
    if ($isStrictEspType) { $candidateHiddenParts.Insert(0, $pNum) } else { [void]$candidateHiddenParts.Add($pNum) }
   }

   $partHasConfirmedUefi = ([bool]$efiRelPath) -or ($isUnprobedHidden -and ($isStrictEspType -or $volLabel -match "(?i)^(VTOYEFI|UEFI_NTFS|EFI)$"))
   $partIsFat = $isTrueFatFs -or (-not $fs -and ($isStrictEspType -or $isPartRufusShim -or $volLabel -ieq "VTOYEFI"))
   $partSign = if ($probeRoot -and $efiRelPath) { Get-PartitionEfiSignStatus $probeRoot $efiRelPath $isPartRufusShim "NTFS" } else { "Unknown" }

   $partStates[$pNum] = [PSCustomObject]@{
    Size = [int64]$p.Size
    HasUefi = [bool]$partHasConfirmedUefi
    IsFat = [bool]$partIsFat
    IsEsp = [bool]$isStrictEspType
    IsRufusShim = [bool]$isPartRufusShim
    VentoyEsp = $isPartVentoyEsp
    VentoyLabel = ($volLabel -ieq "VTOYEFI")
    VentoyData = ($volLabel -ieq "VENTOY")
    VentoySecureBootMarkers = $false
    HasPayload = $false
    HasEfiBinary = $false
    LinuxPayload = $false
    LinuxLoader = $false
    LinuxShimPath = ""
    LinuxShimSign = "Unknown"
    WindowsManagerPath = ""
    WindowsManagerSign = "Unknown"
    WindowsPayload = $false
   }
   Set-BootPartitionSignals $partStates[$pNum] $rootSignals $probeRoot $efiRelPath $hasOsPayload

   $partScore = -1
   $prefDev = if ($pLtr) { "partition=$($pLtr):" } elseif ($ntVolDev) { $ntVolDev } else { "" }
   if ($efiRelPath) {
    if ($isTrueFatFs) {
     $partScore = 105
     if ($isEfiGpt -or [int64]$p.Size -le 4GB -or $volLabel -match "(?i)^(UEFI_NTFS|VTOYEFI|EFI|BOOT|SYSTEM)$") { $partScore = 115 }
     if ($isStrictEspType) { $partScore = 120 }
     if ($isPartVentoyEsp -and $volLabel -ieq "VTOYEFI") { $partScore = 125 }
    } else {
     $partScore = if ($hasOsPayload) { 78 } else { 72 }
     if ($prefDev -and $partScore -gt $bestFallbackScore) {
      $bestFallbackScore = $partScore
      $fallbackBootDev = $prefDev
      $fallbackBootNtDev = $ntVolDev
      $fallbackEfiPath = $efiRelPath
      $fallbackSignStatus = $partSign
     }
    }
   } elseif ($isUnprobedHidden -and ($isStrictEspType -or $isTrueFatFs -or ($null -ne $p.MbrType -and [int]$p.MbrType -eq 18))) {
    $partScore = 90
   } elseif ($isUnprobedHidden -and ($isEfiMbr -or $isRecovGpt -or $isBootLabel)) {
    $partScore = 45
   }

   if ($partScore -gt $bestScore) {
    $bestScore = $partScore
    $bestPartNum = $pNum
    $bestPartGuid = if ($p.PSObject.Properties["Guid"]) { [string]$p.Guid } else { "" }
    $bestBootDev = $prefDev
    $bestBootNtDev = $ntVolDev
    $bestPartPatterns = $partDevPats
    $bestEfiPath = $efiRelPath
    $bestBootFs = if ($fs) { $fs } elseif ($partIsFat) { "FAT32" } else { "" }
    $bestSignStatus = $partSign
    $bestShimRoot = if ($isPartRufusShim -and $probeRoot) { $probeRoot } else { "" }
    $bestPartDisplay = if ($pLtr) { "$($pLtr):" } else { "Partition $pNum" }
   }

   if ($pLtr) {
    $d = "$($pLtr):"
    $mountedLettersOnly += $d
    $fsDisplay = if ($fs) { $fs } else { "Mounted" }
    $drvLetters += "$d($fsDisplay)"
   } elseif ($partHasConfirmedUefi -or $hasOsPayload -or $isUnprobedHidden) {
    $partTag = if ($isEfiGpt) { "GPT-EFI" } elseif ($isTrueFatFs) { $fs } elseif ($isEfiMbr) { "MBR-Boot" } elseif ($isRecovGpt) { "Hidden-PE" } else { "Hidden" }
    $drvLetters += "Hidden-$partTag(Partition $pNum)"
   }
  }

  $hasVentoyDataMarker = @($partStates.Values | Where-Object { $_.VentoyData -and -not $_.VentoyLabel }).Count -gt 0
  if ($probeHiddenCandidates -and (-not $hasMockParts) -and $candidateHiddenParts.Count -gt 0 -and ($bestScore -lt 120 -or $hasVentoyDataMarker)) {
   foreach ($hpNum in @($candidateHiddenParts)) {
    $stObj = $partStates[[int]$hpNum]
    $probeInfo = Invoke-WithEspMount $dNum ([int]$hpNum) "" {
     param($drv)
     $rRoot = "$($drv):\"
     $fEfi = Find-BestEfiBinaryOnRoot $rRoot
     $fPay = Test-BootableOsPayloadOnRoot $rRoot
     $fLeg = Test-LegacyBootOnRoot $rRoot
     $fMgr = Get-MultiBootManagerTagOnRoot $rRoot
     $fVens = @(Get-DistinctEfiVendorLoadersOnRoot $rRoot)
     $signals = Get-UsbBootRootSignals $rRoot
     $fRuf = ($stObj.IsRufusShim -or $signals.RufusShim)
     $fFs = ""
     $fLabel = ""
     try {
      $hDi = New-Object System.IO.DriveInfo ($drv)
      if ($hDi.IsReady) {
       $fFs = [string]$hDi.DriveFormat
       $fLabel = [string]$hDi.VolumeLabel
      }
     } catch {}
     $fVtyLabel = ($fLabel -ieq "VTOYEFI")
     if (($fVtyLabel -or $stObj.VentoyEsp) -and [IO.File]::Exists($rRoot.TrimEnd('\') + "\EFI\BOOT\BOOTX64.EFI")) {
      $fEfi = "\EFI\BOOT\BOOTX64.EFI"
     }
     Set-BootPartitionSignals $stObj $signals $rRoot $fEfi $fPay
     $fSign = if ($fEfi) { Get-PartitionEfiSignStatus $rRoot $fEfi $fRuf $(if ($rufusPayloadFs) { $rufusPayloadFs } else { "NTFS" }) } else { "Unknown" }
     return [PSCustomObject]@{
      EfiRelPath = $fEfi
      HasLegacy = $fLeg
      MgrTag = $fMgr
      Vendors = $fVens
      VentoyLabel = $fVtyLabel
      IsRufusShim = $fRuf
      FileSystem = $fFs
      SignStatus = $fSign
     }
    }
    if ($probeInfo -and $probeInfo -ne "MOUNT_FAIL") {
     if ($probeInfo.MgrTag) { [void]$multiBootManagers.Add($probeInfo.MgrTag) }
     foreach ($pv in @($probeInfo.Vendors)) { [void]$efiVendorLoaders.Add($pv) }
     if ($probeInfo.IsRufusShim) { $diskIsUefiNtfs = $true; $anyUefiNtfs = $true }
     if ($probeInfo.HasLegacy) { $hasLegacyBoot = $true }
     $isHiddenFat = Test-UefiFatFileSystem $probeInfo.FileSystem
     $stObj.HasUefi = [bool]$probeInfo.EfiRelPath
     $stObj.IsFat = [bool]$isHiddenFat
     $stObj.IsRufusShim = [bool]$probeInfo.IsRufusShim
     $stObj.VentoyLabel = ($stObj.VentoyLabel -or $probeInfo.VentoyLabel)
     $stObj.VentoyEsp = ($isHiddenFat -and ($stObj.VentoyEsp -or $stObj.VentoyLabel))
     $hiddenScore = if ($isHiddenFat) { 105 } elseif ($probeInfo.HasPayload) { 78 } else { 72 }
     if ($isHiddenFat -and $stObj.IsEsp) { $hiddenScore = 120 }
     if ($stObj.VentoyEsp -and $stObj.VentoyLabel) { $hiddenScore = 125 }
     if ($probeInfo.EfiRelPath -and ((-not $bestEfiPath) -or $hiddenScore -gt $bestScore)) {
      $bestScore = $hiddenScore
      $bestPartNum = [int]$hpNum
      $hpObj = $parts | Where-Object { [int]$_.PartitionNumber -eq [int]$hpNum } | Select-Object -First 1
      $bestBootNtDev = if ($hpObj.NtDevice) { "partition=" + $hpObj.NtDevice } else { "" }
      $bestBootDev = $bestBootNtDev
      $bestPartGuid = if ($hpObj -and $hpObj.PSObject.Properties["Guid"]) { [string]$hpObj.Guid } else { "" }
      $bestPartPatterns = if ($hpObj) { @(Get-PartitionDevicePatterns $hpObj) } else { @() }
      $bestEfiPath = $probeInfo.EfiRelPath
      $bestBootFs = if ($probeInfo.FileSystem) { $probeInfo.FileSystem } elseif ($isHiddenFat) { "FAT32" } else { "" }
      $bestSignStatus = $probeInfo.SignStatus
      $bestShimRoot = ""
      $bestPartDisplay = "Partition $hpNum"
     }
    }
   }
  }

  foreach ($partNumber in @($partStates.Keys | Sort-Object { -[int]$partStates[$_].VentoyLabel }, { [int]$_ })) {
   $partState = $partStates[$partNumber]
   if ($partState.VentoyEsp -and $partState.HasUefi -and
       @($partStates.Keys | Where-Object { $_ -ne $partNumber -and $partStates[$_].VentoyData }).Count -gt 0) {
    $ventoyEspPart = [int]$partNumber
    break
   }
  }
  $diskIsVentoy = ($ventoyEspPart -gt 0)
  if ($diskIsVentoy) { $anyVentoy = $true }

  $hasUefiBoot = $false
  $hasFatBootPart = $false
  $diskHasOsPayload = $false
  $nonShimEfiPartCount = 0
  $dedicatedFatEspOnlyCount = 0
  $bootPayloadPartCount = 0
  $hasWindowsPayload = $false
  $hasWindowsManager = $false
  $hasLinuxPayload = $false
  $hasLinuxLoader = $false
  $hasIndependentVentoyEfi = $false
  foreach ($partNumber in $partStates.Keys) {
   $psVal = $partStates[$partNumber]
   $hasWindowsPayload = ($hasWindowsPayload -or $psVal.WindowsPayload)
   $hasWindowsManager = ($hasWindowsManager -or [bool]$psVal.WindowsManagerPath)
   $hasLinuxPayload = ($hasLinuxPayload -or $psVal.LinuxPayload)
   $hasLinuxLoader = ($hasLinuxLoader -or $psVal.LinuxLoader)
   if ($diskIsVentoy -and $partNumber -ne $ventoyEspPart -and $psVal.HasEfiBinary) { $hasIndependentVentoyEfi = $true }
   if ($psVal.HasPayload) {
    $diskHasOsPayload = $true
    $bootPayloadPartCount++
   }
   if ($psVal.HasUefi) {
    $hasUefiBoot = $true
    if ($psVal.IsFat) { $hasFatBootPart = $true }
    if (-not $psVal.IsRufusShim) {
     $nonShimEfiPartCount++
     if ($psVal.IsFat -and $psVal.Size -le 2GB -and (-not $psVal.HasPayload)) {
      $dedicatedFatEspOnlyCount++
     }
    }
   }
  }

  if ($bestShimRoot -and $bestEfiPath -and $rufusPayloadFs) {
   $bestSignStatus = Get-PartitionEfiSignStatus $bestShimRoot $bestEfiPath $true $rufusPayloadFs
  }
  $secSignStatus = $bestSignStatus
  if ($diskIsUefiNtfs -and $fallbackSignStatus -eq "Unsigned") {
   $secSignStatus = "Unsigned"
  }

  $uniqMgrs = @($multiBootManagers | Select-Object -Unique)
  $uniqVendors = @($efiVendorLoaders | Where-Object { -not $diskIsVentoy -or $_ -ne "Ventoy" } | Select-Object -Unique)
  $isSingleEspPlusSinglePayloadPair = ($nonShimEfiPartCount -eq 2 -and $dedicatedFatEspOnlyCount -eq 1 -and $bootPayloadPartCount -eq 1)

  $isMultiBoot = $false
  $multiBootReason = ""
  if ($uniqMgrs.Count -gt 0) {
   $isMultiBoot = $true
   $multiBootReason = [string]::Format((U "\uBA40\uD2F0 \uBD80\uD305 \uB9E4\uB2C8\uC800 \uAD6C\uC870 \uAC10\uC9C0 ({0})"), ($uniqMgrs -join ", "))
  } elseif ($diskIsVentoy) {
   $isMultiBoot = ($hasIndependentVentoyEfi -or $uniqVendors.Count -gt 0)
   if ($isMultiBoot) { $multiBootReason = U "Ventoy + \uBCC4\uB3C4 EFI \uBD80\uD2B8 \uB85C\uB354" }
  } elseif ($uniqVendors.Count -ge 2) {
   $isMultiBoot = $true
   $multiBootReason = [string]::Format((U "\uB2E8\uC77C EFI \uB0B4 \uB2E4\uC911 \uBD80\uD2B8\uB85C\uB354 \uAC10\uC9C0 ({0})"), ($uniqVendors -join ", "))
  } elseif ($bootPayloadPartCount -ge 2) {
   $isMultiBoot = $true
   $multiBootReason = [string]::Format((U "\uB2E4\uC911 \uBD80\uD305 \uD30C\uD2F0\uC158 \uAC10\uC9C0 ({0}\uAC1C \uC6B4\uC601\uCCB4\uC81C/PE \uC601\uC5ED)"), $bootPayloadPartCount)
  } elseif ($dedicatedFatEspOnlyCount -ge 2 -or ($nonShimEfiPartCount -ge 2 -and (-not $isSingleEspPlusSinglePayloadPair))) {
   $isMultiBoot = $true
   $multiBootReason = [string]::Format((U "\uB3C5\uB9BD\uB41C \uB2E4\uC911 EFI \uBD80\uD305 \uD30C\uD2F0\uC158 \uAC10\uC9C0 ({0}\uAC1C)"), $nonShimEfiPartCount)
  }

  $isBootable = ($hasUefiBoot -or $hasLegacyBoot -or $diskHasOsPayload)
  $bestState = $partStates[$bestPartNum]
  $mediaProfile = if ($isMultiBoot) { "MultiOsBootManager" }
   elseif ($diskIsVentoy) { "Ventoy" }
   elseif ($isBootable -and -not $hasUefiBoot) { "LegacyMbrOnly" }
   elseif ($diskIsUefiNtfs -and $rufusPayloadFs) { "RufusUefiNtfs" }
   elseif ($hasWindowsPayload -and $hasWindowsManager) { "WindowsToGo" }
   elseif ($hasLinuxLoader -or ($hasLinuxPayload -and $hasUefiBoot)) { "LinuxLiveOrGrub" }
   elseif ($isBootable) { "StandardWinPE" }
  if ($mediaProfile -eq "WindowsToGo" -and $bestState -and $bestState.WindowsManagerPath) {
   $bestEfiPath = $bestState.WindowsManagerPath
   $secSignStatus = $bestState.WindowsManagerSign
  }
  $mediaDetail = switch ($mediaProfile) {
   "Ventoy" { $diskStyle }
   "RufusUefiNtfs" { $rufusPayloadFs }
   "MultiOsBootManager" { if ($uniqMgrs.Count) { $uniqMgrs -join ", " } else { "Multiple boot targets" } }
   "LegacyMbrOnly" { "MBR" }
   default { $bestBootFs }
  }
  $bestPart = $parts | Where-Object { [int]$_.PartitionNumber -eq $bestPartNum } | Select-Object -First 1
  $canDirectBoot = ([bool]$bestEfiPath -and ([bool]$bestBootDev -or $bestPartNum -gt 0)) -or ($hasUefiBoot -and $candidateHiddenParts.Count -gt 0)
  if ($hasUefiBoot -or $canDirectBoot) { $anyEfiReadyUsb = $true }
  if ($canDirectBoot) { $anyDirectBootUsb = $true }

  $dispLabel = if ($peLabel -and ($cleanName -notmatch [regex]::Escape($peLabel))) {
   $cleanName + " (" + $peLabel + ")"
  } else {
   $cleanName
  }

  $rawUsbItems += [PSCustomObject]@{
   DiskNumber = $dNum
   Model = $cleanName
   DisplayLabel = $dispLabel
   PeVolumeLabel = $peLabel
   SizeGB = "$sizeGB GB"
   DriveSummary = if ($mountedLettersOnly.Count -gt 0) { ($mountedLettersOnly -join ",") } else { "Disk $dNum" }
   Partitions = if ($drvLetters.Count -gt 0) { ($drvLetters -join ", ") } else { "Disk $dNum" }
   DevicePatterns = @($diskDevPatterns | Select-Object -Unique)
   ModelPatterns = @($diskStrictModelPatterns | Select-Object -Unique)
   PartPatterns = @($parts | Where-Object { [int64]$_.Size -gt 0 } | ForEach-Object { "(?:Partition|Part)\s+" + [int]$_.PartitionNumber + "\b" } | Select-Object -Unique)
   IsSelfHostUsb = $isSelfUsb
   ArrivalState = $arrivalState
   WasPresentAtOsBoot = $wasPresentAtBoot
   HasZeroMbrSignature = ($hasZeroMbrSig -or ($diskStyle -eq "MBR" -and $bestPart -and $bestPart.PSObject.Properties["DiskSignature"] -and $null -ne $bestPart.DiskSignature -and $bestPart.DiskSignature -eq 0))
   PartitionStyle = $diskStyle
   IsEspPayloadPair = [bool]$isSingleEspPlusSinglePayloadPair
   PreviousDirectBootSkipped = $false
   IsBootable = $isBootable
   IsUefiBootable = $hasUefiBoot
   IsLegacyBootable = $hasLegacyBoot
   HasFatBootPartition = $hasFatBootPart
   BestBootFs = $bestBootFs
   IsEfiReady = $hasUefiBoot
   CanDirectEfiBoot = $canDirectBoot
   IsMultiBoot = $isMultiBoot
   MultiBootReason = $multiBootReason
   BootMediaProfile = [string]$mediaProfile
   BootMediaDetail = [string]$mediaDetail
   SecureBootSignStatus = $secSignStatus
   VentoySecureBootMarkers = ($bestState -and [bool]$bestState.VentoySecureBootMarkers)
   LinuxShimEfiRelPath = if ($bestState) { [string]$bestState.LinuxShimPath } else { "" }
   LinuxShimSignStatus = if ($bestState) { [string]$bestState.LinuxShimSign } else { "Unknown" }
   BestBootPartNum = $bestPartNum
   BestBootPartOffset = if ($bestPart -and $bestPart.PSObject.Properties["Offset"]) { $bestPart.Offset } else { $null }
   BestBootPartSize = if ($bestPart) { $bestPart.Size } else { $null }
   BestBootMbrType = if ($bestPart) { $bestPart.MbrType } else { $null }
   BestBootDiskSignature = if ($bestPart -and $bestPart.PSObject.Properties["DiskSignature"]) { $bestPart.DiskSignature } else { $null }
   BestBootPartGuid = $bestPartGuid
   BestBootPartDisplay = $bestPartDisplay
   BestBootDevice = $bestBootDev
   BestBootNtDevice = $bestBootNtDev
   BestPartPatterns = @($bestPartPatterns | Select-Object -Unique)
   BestEfiRelPath = $bestEfiPath
   FallbackBootDevice = $fallbackBootDev
   FallbackBootNtDevice = $fallbackBootNtDev
   FallbackEfiRelPath = $fallbackEfiPath
   CandidatePartNums = @($candidateHiddenParts | Select-Object -Unique)
   IsVentoy = $diskIsVentoy
   IsUefiNtfs = $diskIsUefiNtfs
   IsReadOnly = [bool]$disk.IsReadOnly
  }
 }

 $physicalUsbList = @($rawUsbItems | Sort-Object @{Expression={if($_.IsSelfHostUsb){0}else{1}}}, @{Expression={if($_.IsBootable){0}else{1}}}, DiskNumber)

 return [PSCustomObject]@{
  PhysicalUsbList = $physicalUsbList
  UsbDrivePatterns = @($usbDrivePatterns | Select-Object -Unique)
  UsbStrictModelPatterns = @($usbStrictModelPatterns | Select-Object -Unique)
  UsbPartPatterns = @($usbPartPatterns | Select-Object -Unique)
  AnyEfiReadyUsb = $anyEfiReadyUsb
  AnyDirectBootUsb = $anyDirectBootUsb
  IsVentoy = $anyVentoy
  IsUefiNtfs = $anyUefiNtfs
 }
}

function Find-MatchedUsbNvramEntries(
 [array]$bcdEntries,
 [array]$internalDriveLetters,
 [array]$usbDrivePatterns,
 [array]$usbStrictModelPatterns,
 [array]$usbPartPatterns,
 [bool]$anyEfiReadyUsb,
 [array]$internalModelPatterns = @()
) {
 $koBootMgr = U "Windows \uBD80\uD305 \uAD00\uB9AC\uC790"
 $unknownDevRe = "^(?i)(unknown|" + (U "\uC54C\s*\uC218\s*\uC5C6\uC74C") + ")(\s|$)"
 $excludeDesc = "(?i)(Windows Boot Manager|" + [regex]::Escape($koBootMgr) + "|Windows\s*Recovery\s*Environment|\bWinRE\b|Samsung\s*Recovery|HP\s*Recovery|Dell\s*Recovery|Lenovo\s*Recovery|OS\s*Recovery|System\s*Recovery|Recovery\s*Management|PXE|IPV4|IPV6|IP4|IP6|HTTPs?\s*Boot|Network|Hard Drive \(SATA|Hard Drive \(NVMe|Onboard NIC|Ethernet|GbE\s+Family|FE\s+Family|\bLAN\b|Wi-?Fi|Bluetooth|Built-in\s+EFI\s+Shell|SupportAssist|Sure\s*Recover|BIOS\s*Connect|Firmware\s*Update|Diagnostics|ATAPI\s+CD|Notebook\s+Upgrade\s+Bay)"
 $internalPattern = if ($internalDriveLetters -and $internalDriveLetters.Count -gt 0) {
  (@($internalDriveLetters | ForEach-Object { ConvertTo-SafeDeviceRegex ([string]$_) } | Where-Object { $_ }) | Select-Object -Unique) -join "|"
 } else { "" }
 $usbDrvRegex = if ($usbDrivePatterns -and $usbDrivePatterns.Count -gt 0) {
  (@($usbDrivePatterns | ForEach-Object { ConvertTo-SafeDeviceRegex ([string]$_) } | Where-Object { $_ }) | Select-Object -Unique) -join "|"
 } else { "" }
 $usbModRegex = if ($usbStrictModelPatterns -and $usbStrictModelPatterns.Count -gt 0) {
  (@($usbStrictModelPatterns | Where-Object { $_ } | Select-Object -Unique | ForEach-Object { "(?<![A-Za-z0-9])(?:" + $_ + ")(?![A-Za-z0-9])" })) -join "|"
 } else { "" }
 $intModRegex = if ($internalModelPatterns -and $internalModelPatterns.Count -gt 0) {
  (@($internalModelPatterns | Where-Object { $_ } | Select-Object -Unique | ForEach-Object { "(?<![A-Za-z0-9])(?:" + $_ + ")(?![A-Za-z0-9])" })) -join "|"
 } else { "" }

 $candidateEntries = @($bcdEntries | Where-Object {
  $descStr = [string]$_.Description
  $devStr = ([string]$_.Device).Trim()
  $pthStr = ([string]$_.Path).Trim()
  $isUnknownGhostDev = ($devStr -ne "" -and ($devStr -match $unknownDevRe))
  $isBareFloppyCd = ((-not $devStr) -and (-not $pthStr) -and ($descStr -match "(?i)Floppy|CD-ROM|CD/DVD"))
  $matchesInternalDev = ($internalPattern -and ($devStr -match $internalPattern))
  $matchesUsbDev = (-not $isUnknownGhostDev) -and (-not $matchesInternalDev) -and ($usbDrvRegex -and ($devStr -match $usbDrvRegex))
  $matchesUsbMod = (-not $isUnknownGhostDev) -and ($usbModRegex -and ($descStr -match $usbModRegex))
  $isOpticalNonUsb = ($descStr -match "(?i)CD/DVD|CD-ROM|Optical") -and ($descStr -notmatch "(?i)\bUSB\b")
  $isInternalBusWithoutUsb = (-not $matchesUsbDev) -and (-not $matchesUsbMod) -and ($descStr -match "(?i)\b(SATA\d*|NVMe\d*)\b") -and ($descStr -notmatch "(?i)\bUSB\b|External|Removable|Enclosure")
  $isInternalModelOnly = (-not $matchesUsbDev) -and (-not $matchesUsbMod) -and ($intModRegex -and ($descStr -match $intModRegex)) -and ($descStr -notmatch "(?i)\bUSB\b")

  $_.Identifier -ne "{fwbootmgr}" -and
  $_.Identifier -ne "{bootmgr}" -and
  ($descStr -ne $script:FirmwareEntryLabel) -and
  ($descStr -ne "SID Aux Tool - WinPE USB") -and
  (-not $isUnknownGhostDev) -and
  (-not $isBareFloppyCd) -and
  ($matchesUsbDev -or ($descStr -notmatch $excludeDesc)) -and
  (-not $isOpticalNonUsb) -and
  (-not $isInternalBusWithoutUsb) -and
  (-not $isInternalModelOnly) -and
  ($matchesUsbDev -or (-not $matchesInternalDev))
 })

 $matched = New-Object System.Collections.ArrayList
 $seenIds = @{}

 $addMatch = {
  param($entryObj, [int]$tierNum, [string]$tierTag, [bool]$isExact)
  if ($entryObj -and $entryObj.Identifier -and -not $seenIds.ContainsKey($entryObj.Identifier)) {
   $seenIds[$entryObj.Identifier] = $true
   [void]$matched.Add([PSCustomObject]@{
    Identifier = $entryObj.Identifier
    Description = $entryObj.Description
    Device = $entryObj.Device
    Path = $entryObj.Path
    MatchTier = $tierNum
    MatchTag = $tierTag
    IsExact = $isExact
   })
  }
 }

 if ($usbDrvRegex) {
  foreach ($c in $candidateEntries) {
   if ([string]$c.Device -match $usbDrvRegex) {
    & $addMatch $c 1 "Tier1-Device" $true
   }
  }
 }

 if ($usbModRegex) {
  foreach ($c in $candidateEntries) {
   if ([string]$c.Description -match $usbModRegex) {
    & $addMatch $c 2 "Tier2-Model" $true
   }
  }
 }

 if ($matched.Count -eq 0 -and $usbPartPatterns -and $usbPartPatterns.Count -gt 0) {
  $partRegex = ($usbPartPatterns | Select-Object -Unique) -join "|"
  foreach ($c in $candidateEntries) {
   if ([string]$c.Description -match $partRegex -and [string]$c.Description -match "(?i)UEFI|USB|Partition|Part|Removable|PMAP|UDisk|Flash|Disk|Storage") {
    & $addMatch $c 3 "Tier3-Partition" $true
   }
  }
 }

 if ($matched.Count -eq 0 -and $anyEfiReadyUsb) {
  $genericUsbRegex = "(?i)(USB Hard Drive|USB Flash|USB Storage|USB Key|USB Disk|USB Device|USB:|Removable|External|Mass Storage|\bUSB\b|\bPMAP\b|\bUDisk\b|SMI\s*USB|VendorCo|ProductCode|ChipsBnk|Innostor|Alcor|TransMemory|JumpDrive|Flash\s*Disk|Flash\s*Drive|Thumb\s*Drive|Memory\s*Stick|JetFlash|DataTraveler|Cruzer|Ventoy)"
  foreach ($c in $candidateEntries) {
   $cDesc = [string]$c.Description
   $cPath = [string]$c.Path
   if (($cDesc -match $genericUsbRegex) -or ($cPath -match "(?i)^\\EFI\\BOOT\\BOOT(X64|IA32|AA64)\.EFI$")) {
    & $addMatch $c 4 "Tier4-Generic" $false
   }
  }
 }

 return @($matched)
}

# Detect if a prior "OneClick USB Boot" synthetic entry for this USB was already skipped by UEFI during reboot
function Test-PreviousDirectBootBounceBack([array]$bcdEntries, $usbItem, [int]$nativeMatchCount) {
 if (-not $usbItem -or (-not [bool]$usbItem.WasPresentAtOsBoot) -or $nativeMatchCount -gt 0) { return $false }
 if (-not $bcdEntries -or $bcdEntries.Count -eq 0) { return $false }
 $devPats = @(if ($usbItem.PSObject.Properties["DevicePatterns"]) { $usbItem.DevicePatterns })
 if ($devPats.Count -eq 0) { return $false }
 $devRe = (@($devPats | ForEach-Object { ConvertTo-SafeDeviceRegex ([string]$_) } | Where-Object { $_ }) | Select-Object -Unique) -join "|"
 if (-not $devRe) { return $false }

 $fwMgr = $bcdEntries | Where-Object { $_.Identifier -eq "{fwbootmgr}" } | Select-Object -First 1
 $activeBootSeq = if ($fwMgr -and $fwMgr.BootSequence) { ([string]$fwMgr.BootSequence).Trim() } else { "" }

 foreach ($e in $bcdEntries) {
  if ([string]$e.Description -eq $script:FirmwareEntryLabel -and $e.Identifier -match '^\{[0-9a-fA-F-]{36}\}$') {
   $eDev = ([string]$e.Device).Trim()
   if ($eDev -and ($eDev -match $devRe) -and ($e.Identifier -ne $activeBootSeq)) {
    return $true
   }
  }
 }
 return $false
}

# Remove any leftover synthetic firmware entry created by this tool
function Remove-StaleToolFirmwareEntries([string]$keepGuid = "") {
 try {
  $manager = Get-FirmwareBootManager
  if (-not $manager -or $manager.BootSequenceIds.Count -gt 0) { return }
  $curFw = Invoke-NativeOem "bcdedit.exe" "/enum firmware"
  if ($curFw.ExitCode -ne 0) { return }
  $parsedFw = @(Parse-BcdFirmwareLines $curFw.Lines)
  foreach ($fe in $parsedFw) {
   if ($fe.Identifier -ne $keepGuid -and $fe.Identifier -match '^\{[0-9a-fA-F-]{36}\}$' -and [string]$fe.Description -eq $script:FirmwareEntryLabel) {
    $null = Invoke-NativeOem "bcdedit.exe" ("/set {fwbootmgr} displayorder " + $fe.Identifier + " /remove")
    $delTry = Invoke-NativeOem "bcdedit.exe" ("/delete " + $fe.Identifier)
    if ($delTry.ExitCode -ne 0) { $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $fe.Identifier + " /f") }
   }
  }
 } catch {}
}

function Get-FirmwareBootManager {
 foreach ($query in @("/enum {fwbootmgr}", "/enum firmware")) {
  $read = Invoke-NativeOem "bcdedit.exe" $query
  if ($read.ExitCode -ne 0) { continue }
  $managers = @(Parse-BcdFirmwareLines $read.Lines | Where-Object { $_.Identifier -eq "{fwbootmgr}" })
  if ($managers.Count -eq 1 -and $managers[0].BootSequenceReadable) { return $managers[0] }
 }
}

# Write BootNext only with a readable baseline, then verify the actual bootsequence field.
function Set-VerifiedBootSequence([string]$targetGuid) {
 $parsedGuid = [guid]::Empty
 if (-not [guid]::TryParseExact($targetGuid, "B", [ref]$parsedGuid) -or $parsedGuid -eq [guid]::Empty) {
  return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Error = "INVALID_GUID" }
 }
 $targetGuid = $parsedGuid.ToString("B")
 $before = Get-FirmwareBootManager
 if (-not $before) {
  return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Error = "Cannot read fwbootmgr bootsequence before scheduling" }
 }
 $priorSequence = $before.BootSequenceIds -join " "
 if ($priorSequence) {
  if ($priorSequence -eq $targetGuid) { return [PSCustomObject]@{ Success = $true; UnsafeToReboot = $false; Error = "" } }
  return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $true; Error = "A different one-time firmware boot is already scheduled" }
 }
 $setArgs = "/set {fwbootmgr} bootsequence "
 $seqRes = Invoke-NativeOem "bcdedit.exe" ($setArgs + $targetGuid)
 $after = Get-FirmwareBootManager
 if ($seqRes.ExitCode -eq 0 -and $after -and ($after.BootSequenceIds -join " ") -eq $targetGuid) {
  return [PSCustomObject]@{ Success = $true; UnsafeToReboot = $false; Error = "" }
 }
 $detail = "fwbootmgr bootsequence read-back verification failed"
 if ($seqRes.ExitCode -ne 0) { $detail = "bcdedit bootsequence write failed: " + (($seqRes.Lines -join " ").Trim()) }
 if ($after -and ($after.BootSequenceIds -join " ") -eq $priorSequence) {
  return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Error = $detail }
 }
 if ($after -and ($after.BootSequenceIds -join " ") -eq $targetGuid) {
  $null = Invoke-NativeOem "bcdedit.exe" "/deletevalue {fwbootmgr} bootsequence"
  $restored = Get-FirmwareBootManager
  if ($restored -and ($restored.BootSequenceIds -join " ") -eq $priorSequence) {
   return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Error = $detail }
  }
 }
 return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $true; Error = ($detail + "; could not verify the previous bootsequence") }
}

# Use the creatable generic firmware application type. 0x101FFFFF represents imported
# firmware entries and BcdCreateObject rejects it with STATUS_NOT_SUPPORTED.
function New-FirmwareApplicationBcdObject([string]$entryLabel) {
 Enable-FirmwarePrivileges
 $firmwareApplicationType = [uint32]0x1010000A
 $newGuid = [guid]::NewGuid().ToString("B")
 $created = $false
 $cimError = ""

 try {
  $cimCls = Get-CimClass -Namespace "root/wmi" -ClassName "BcdStore" -ErrorAction Stop
  $stRes = Invoke-CimMethod -CimClass $cimCls -MethodName "OpenStore" -Arguments @{ File = "" } -ErrorAction Stop
  if ($stRes -and $stRes.ReturnValue -and $stRes.Store) {
   $crRes = Invoke-CimMethod -InputObject $stRes.Store -MethodName "CreateObject" -Arguments @{ Id = $newGuid; Type = $firmwareApplicationType } -ErrorAction Stop
   if ($crRes -and $crRes.ReturnValue) {
    $created = $true
   } else {
    $cimError = "CreateObject returned false"
   }
  } else {
   $cimError = "OpenStore returned false"
  }
 } catch {
  $cimError = $_.Exception.Message
 }

 if (-not $created) {
  $wmiError = "OpenStore returned false"
  $cls = $inOpen = $outOpen = $store = $mo = $inCr = $outCr = $null
  try {
   $co = New-Object System.Management.ConnectionOptions
   $co.EnablePrivileges = $true
   $co.Impersonation = [System.Management.ImpersonationLevel]::Impersonate
   $sc = New-Object System.Management.ManagementScope("\\.\root\wmi", $co)
   $sc.Connect()
   $cls = New-Object System.Management.ManagementClass($sc, [System.Management.ManagementPath]"BcdStore", $null)
   $inOpen = $cls.GetMethodParameters("OpenStore")
   $inOpen["File"] = ""
   $outOpen = $cls.InvokeMethod("OpenStore", $inOpen, $null)
   if ($outOpen -and [bool]$outOpen["ReturnValue"]) { $store = $outOpen["Store"] }
   if ($store) {
    $fp = [string]$store["FilePath"]
    $mo = New-Object System.Management.ManagementObject($sc, [System.Management.ManagementPath]('BcdStore.FilePath="' + $fp.Replace('\', '\\') + '"'), $null)
    $inCr = $cls.GetMethodParameters("CreateObject")
    $inCr["Id"] = $newGuid
    $inCr["Type"] = $firmwareApplicationType
    $outCr = $mo.psbase.InvokeMethod("CreateObject", $inCr, $null)
    if ($outCr -and [bool]$outCr["ReturnValue"]) {
     $created = $true
    } else {
     $wmiError = "CreateObject returned false"
    }
   }
  } catch {
   $wmiError = $_.Exception.Message
  } finally {
   foreach ($wmiObject in @($outCr, $inCr, $mo, $store, $outOpen, $inOpen, $cls)) {
    if ($wmiObject -is [IDisposable]) { try { $wmiObject.Dispose() } catch {} }
   }
  }
  if (-not $created) {
   return [PSCustomObject]@{ Success = $false; Guid = ""; UnsafeToReboot = $false; Error = ("BcdStore creation failed (CIM: {0}; WMI: {1})" -f $cimError, $wmiError) }
  }
 }

 $descRes = Invoke-NativeOem "bcdedit.exe" ('/set ' + $newGuid + ' description "' + $entryLabel + '"')
 if ($descRes.ExitCode -ne 0) {
  $removed = Remove-DirectUsbBcdObject $newGuid
  return [PSCustomObject]@{ Success = $false; Guid = ""; UnsafeToReboot = (-not $removed); Error = ("bcdedit /set description: " + (($descRes.Lines -join " ").Trim())) }
 }

 return [PSCustomObject]@{ Success = $true; Guid = $newGuid; UnsafeToReboot = $false; Error = "" }
}

function Remove-DirectUsbBcdObject([string]$entryGuid) {
 $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $entryGuid + " /f")
 $listed = Invoke-NativeOem "bcdedit.exe" "/enum all"
 return ($listed.ExitCode -eq 0 -and ($listed.Lines -join "`n") -notmatch [regex]::Escape($entryGuid))
}

# Register a verified 1-time UEFI firmware boot entry (with /addlast orphan-GC protection + read-back verification)
function Get-BcdPartitionIdentity([string]$device) {
 $token = ($device.Trim() -replace '^partition=', '').TrimEnd('\')
 if ($token -match '^\\Device\\HarddiskVolume[0-9]+$') { return $token }
 if ($token -match '^[a-z]:$') {
  $ntDevice = Resolve-DosDeviceTarget $token
  if ($ntDevice -match '^\\Device\\HarddiskVolume[0-9]+$') { return $ntDevice }
  return $token
 }
 return ""
}

function Invoke-DirectUsbEfiBootSetup($usbDiskItem, [bool]$allowNonFatFallback = $true) {
 if (-not $usbDiskItem) {
  return [PSCustomObject]@{ Success = $false; Guid = ""; Device = ""; Path = ""; UnsafeToReboot = $false; Error = "NO_USB_ITEM" }
 }
 $diskNum = [int]$usbDiskItem.DiskNumber
 $targetDev = if ($usbDiskItem.PSObject.Properties["BestBootDevice"]) { [string]$usbDiskItem.BestBootDevice } else { "" }
 $targetNtDev = if ($usbDiskItem.PSObject.Properties["BestBootNtDevice"]) { [string]$usbDiskItem.BestBootNtDevice } else { "" }
 $targetPath = if ($usbDiskItem.PSObject.Properties["BestEfiRelPath"]) { [string]$usbDiskItem.BestEfiRelPath } else { "" }

 $useSelectedEfi = ($usbDiskItem.IsVentoy -or $usbDiskItem.BootMediaProfile -eq "WindowsToGo" -or
  ($usbDiskItem.LinuxShimEfiRelPath -and $targetPath -eq $usbDiskItem.LinuxShimEfiRelPath))
 $selectedPath = $targetPath
 if ($usbDiskItem.IsVentoy) {
  $allowNonFatFallback = $false
  $selectedPath = "\EFI\BOOT\BOOTX64.EFI"
  if ($targetPath -ne $selectedPath) { $targetPath = "" }
 }

 $registerBcd = {
  param([string]$devTok, [string]$altDevTok, [string]$efiPath)
  $entryLabel = $script:FirmwareEntryLabel

  $crObj = New-FirmwareApplicationBcdObject $entryLabel
  if (-not $crObj.Success -or -not $crObj.Guid) {
   $unsafe = $crObj.PSObject.Properties["UnsafeToReboot"] -and $crObj.UnsafeToReboot
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $devTok; Path = $efiPath; StoreUnavailable = $true; UnsafeToReboot = $unsafe; Error = ("BcdCreateFirmware: " + $crObj.Error) }
  }
  $newGuid = $crObj.Guid
  Remove-StaleToolFirmwareEntries $newGuid

  $tryDevices = @($devTok)
  if ($altDevTok -and $altDevTok -ne $devTok) { $tryDevices += $altDevTok }

  $expectedDevices = @($tryDevices | ForEach-Object { Get-BcdPartitionIdentity $_ } | Where-Object { $_ } | Select-Object -Unique)
  $devVerified = $false
  $usedDev = $devTok
  $lastDevErr = ""
  foreach ($candDev in $tryDevices) {
   if (-not $candDev) { continue }
   $usedDev = $candDev
   $devRes = Invoke-NativeOem "bcdedit.exe" ("/set " + $newGuid + " device " + $candDev)
   if ($devRes.ExitCode -ne 0) {
    $lastDevErr = ($devRes.Lines -join " ").Trim()
    continue
   }
   $pathRes = Invoke-NativeOem "bcdedit.exe" ('/set ' + $newGuid + ' path "' + $efiPath + '"')
   if ($pathRes.ExitCode -ne 0) {
    $lastDevErr = ($pathRes.Lines -join " ").Trim()
    continue
   }
   # Read-back check: confirm Windows BCD encoded a real partition signature (not 'unknown')
   $enumNew = Invoke-NativeOem "bcdedit.exe" ("/enum " + $newGuid)
   $parsedNew = @(Parse-BcdFirmwareLines $enumNew.Lines | Where-Object { $_.Identifier -eq $newGuid })
   if ($enumNew.ExitCode -ne 0 -or $parsedNew.Count -ne 1) {
    $lastDevErr = "BCD enum verification failed"
    continue
   }
   $rbDev = ([string]$parsedNew[0].Device).Trim()
   $rbPth = ([string]$parsedNew[0].Path).Trim()
   $readbackDevice = Get-BcdPartitionIdentity $rbDev
   if ($readbackDevice -and $expectedDevices -contains $readbackDevice -and $rbPth -eq $efiPath) {
    $devVerified = $true
    break
   }
   $lastDevErr = "BCD read-back returned device='$rbDev' path='$rbPth'"
  }

  if (-not $devVerified) {
   $removed = Remove-DirectUsbBcdObject $newGuid
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; StoreUnavailable = $false; UnsafeToReboot = (-not $removed); Error = ("bcdedit device verify: " + $lastDevErr) }
  }

  # Add to bottom of {fwbootmgr} displayorder (/addlast) so AMI/HP/Dell orphan-GC never purges Boot#### before BootNext runs,
  # while keeping Windows Boot Manager #1 for all subsequent boots
  $orderRes = Invoke-NativeOem "bcdedit.exe" ("/set {fwbootmgr} displayorder " + $newGuid + " /addlast")
  if ($orderRes.ExitCode -ne 0) {
   $removed = Remove-DirectUsbBcdObject $newGuid
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; StoreUnavailable = $false; UnsafeToReboot = (-not $removed); Error = ("bcdedit displayorder: " + (($orderRes.Lines -join " ").Trim())) }
  }

  $seqCheck = Set-VerifiedBootSequence $newGuid
  if (-not $seqCheck.Success) {
   $removed = Remove-DirectUsbBcdObject $newGuid
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; StoreUnavailable = $false; UnsafeToReboot = ($seqCheck.UnsafeToReboot -or -not $removed); Error = ("bcdedit bootsequence: " + $seqCheck.Error) }
  }

  return [PSCustomObject]@{ Success = $true; Guid = $newGuid; Device = $usedDev; Path = $efiPath; Error = "" }
 }

 $lastErr = U "USB \uB0B4\uC5D0\uC11C UEFI \uBD80\uD305 \uD30C\uC77C(.efi)\uC744 \uCC3E\uC9C0 \uBABB\uD588\uC2B5\uB2C8\uB2E4."
 $targetIsFat = Test-UefiFatFileSystem $usbDiskItem.BestBootFs
 if ($targetDev -and $targetPath -and ($allowNonFatFallback -or $targetIsFat)) {
  $primaryRes = (& $registerBcd $targetDev $targetNtDev $targetPath)
  if ($primaryRes.Success -or $primaryRes.StoreUnavailable -or $primaryRes.UnsafeToReboot) { return $primaryRes }
  if ($primaryRes.Error) { $lastErr = $primaryRes.Error }
 }

 $partsToProbe = New-Object System.Collections.ArrayList
 if ($targetDev -notmatch '^partition=[A-Za-z]:$' -or (-not $allowNonFatFallback -and -not $targetIsFat)) {
  if ($targetDev -notmatch '^partition=[A-Za-z]:$' -and $usbDiskItem.PSObject.Properties["BestBootPartNum"] -and [int]$usbDiskItem.BestBootPartNum -gt 0) {
   [void]$partsToProbe.Add([int]$usbDiskItem.BestBootPartNum)
  }
  if (-not $useSelectedEfi -and $usbDiskItem.PSObject.Properties["CandidatePartNums"] -and $usbDiskItem.CandidatePartNums) {
   foreach ($cpn in @($usbDiskItem.CandidatePartNums)) {
    if ([int]$cpn -gt 0 -and -not $partsToProbe.Contains([int]$cpn)) { [void]$partsToProbe.Add([int]$cpn) }
   }
  }
  if (-not $useSelectedEfi -and $partsToProbe.Count -eq 0) {
   foreach ($up in @(Get-DiskPartitionsNormalized $diskNum | Where-Object { -not $_.DriveLetter -and $_.GptType -ne $script:GptMsrGuid -and $_.Size -gt 0 })) {
    [void]$partsToProbe.Add([int]$up.PartitionNumber)
   }
  }
 }

 foreach ($pNum in $partsToProbe) {
  $mntRes = Invoke-WithEspMount $diskNum $pNum "" {
   param($drv)
   if (-not $allowNonFatFallback) {
    try { $mountedFs = ([IO.DriveInfo]::new($drv)).DriveFormat } catch { return $null }
    if (-not (Test-UefiFatFileSystem $mountedFs)) { return $null }
   }
   $foundEfi = if ($useSelectedEfi) {
    if ($selectedPath -and [IO.File]::Exists("$($drv):$selectedPath")) { $selectedPath }
   } else { Find-BestEfiBinaryOnRoot "$($drv):\" }
   if (-not $foundEfi) { return $null }
   $ntD = Resolve-DosDeviceTarget "$($drv):"
   $altD = if ($ntD) { "partition=" + $ntD } else { "" }
   return (& $registerBcd "partition=$($drv):" $altD $foundEfi)
  }
  if ($mntRes -and $mntRes -ne "MOUNT_FAIL") {
   if ($mntRes.Success -or $mntRes.StoreUnavailable -or $mntRes.UnsafeToReboot) { return $mntRes }
   if ($mntRes.Error) { $lastErr = $mntRes.Error }
  }
 }

 $fbDev = if ($usbDiskItem.PSObject.Properties["FallbackBootDevice"]) { [string]$usbDiskItem.FallbackBootDevice } else { "" }
 $fbNtDev = if ($usbDiskItem.PSObject.Properties["FallbackBootNtDevice"]) { [string]$usbDiskItem.FallbackBootNtDevice } else { "" }
 $fbPath = if ($usbDiskItem.PSObject.Properties["FallbackEfiRelPath"]) { [string]$usbDiskItem.FallbackEfiRelPath } else { "" }
 if (-not $useSelectedEfi -and $allowNonFatFallback -and $fbDev -and $fbPath) {
  return (& $registerBcd $fbDev $fbNtDev $fbPath)
 }

 return [PSCustomObject]@{ Success = $false; Guid = ""; Device = ""; Path = ""; UnsafeToReboot = $false; Error = $lastErr }
}

function Initialize-UefiBootVariables {
 if ("OneClickUsbFirmware.Variables" -as [type]) { return }
 $compiler = New-Object System.CodeDom.Compiler.CompilerParameters
 $compiler.CompilerOptions = "/langversion:5"
 Add-Type -Language CSharp -CompilerParameters $compiler -ErrorAction Stop -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace OneClickUsbFirmware
{
 public static class Variables
 {
  private const string GlobalNamespace = "{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}";

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
  private static extern uint GetFirmwareEnvironmentVariableExW(string name, string ns, [Out] byte[] data, uint size, out uint attributes);

  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
  [return: MarshalAs(UnmanagedType.Bool)]
  private static extern bool SetFirmwareEnvironmentVariableExW(string name, string ns, byte[] data, uint size, uint attributes);

  public sealed class Value
  {
   public int Error;
   public uint Attributes;
   public byte[] Bytes;
  }

  public static Value Read(string name)
  {
   Value value = new Value();
   byte[] data = new byte[256];
   while (true)
   {
    uint size = GetFirmwareEnvironmentVariableExW(name, GlobalNamespace, data, (uint)data.Length, out value.Attributes);
    value.Error = size == 0 ? Marshal.GetLastWin32Error() : 0;
    if ((value.Error == 122 || value.Error == 234) && data.Length < 65536)
    {
     data = new byte[65536];
     continue;
    }
    Array.Resize(ref data, (int)size);
    value.Bytes = data;
    return value;
   }
  }

  public static int Write(string name, byte[] data, uint attributes)
  {
   return SetFirmwareEnvironmentVariableExW(name, GlobalNamespace, data, data == null ? 0 : (uint)data.Length, attributes)
    ? 0 : Marshal.GetLastWin32Error();
  }
 }
}
"@
}

function Get-UefiBootVariable([string]$name) {
 return [OneClickUsbFirmware.Variables]::Read($name)
}

function Set-UefiBootVariable([string]$name, [byte[]]$data) {
 if ($name -cnotmatch '^Boot(?:Next|[0-9A-F]{4})$') { throw "Unexpected UEFI boot variable: $name" }
 # Windows requires the standard boot variable attributes even for a zero-length delete.
 return [OneClickUsbFirmware.Variables]::Write($name, $data, [uint32]7)
}

function New-GptEfiLoadOption([uint32]$partitionNumber, [uint64]$firstLba, [uint64]$lbaCount, [guid]$partitionGuid, [string]$efiPath) {
 if ($partitionGuid -eq [guid]::Empty) { throw "Invalid GPT partition GUID" }
 return ,(New-EfiHardDriveLoadOption $partitionNumber $firstLba $lbaCount ($partitionGuid.ToByteArray()) 2 $efiPath)
}

function New-MbrEfiLoadOption([uint32]$partitionNumber, [uint64]$firstLba, [uint64]$lbaCount, [uint32]$diskSignature, [string]$efiPath) {
 if (-not $diskSignature -or $partitionNumber -gt 4) { throw "Invalid MBR disk signature or primary partition number" }
 $signature = [byte[]]::new(16)
 [BitConverter]::GetBytes($diskSignature).CopyTo($signature, 0)
 return ,(New-EfiHardDriveLoadOption $partitionNumber $firstLba $lbaCount $signature 1 $efiPath)
}

function New-EfiHardDriveLoadOption([uint32]$partitionNumber, [uint64]$firstLba, [uint64]$lbaCount, [byte[]]$signature, [byte]$partitionFormat, [string]$efiPath) {
 if (-not $partitionNumber -or -not $firstLba -or -not $lbaCount -or
     $efiPath -notmatch '^\\EFI\\(?:[^\\/:*?"<>|\x00-\x1f]+\\)*[^\\/:*?"<>|\x00-\x1f]+\.efi$' -or
     $efiPath -match '\\\.\.?(?:\\|$)') { throw "Invalid EFI hard drive load option" }
 $description = [Text.Encoding]::Unicode.GetBytes("OneClick USB Boot (BootNext)" + [char]0)
 $file = [Text.Encoding]::Unicode.GetBytes($efiPath + [char]0)
 $pathLength = 42 + 4 + $file.Length + 4
 if ($pathLength -gt [uint16]::MaxValue) { throw "EFI device path is too long" }

 $stream = [IO.MemoryStream]::new()
 $writer = [IO.BinaryWriter]::new($stream)
 try {
  $writer.Write([uint32]1) # LOAD_OPTION_ACTIVE
  $writer.Write([uint16]$pathLength)
  $writer.Write($description)
  $writer.Write([byte[]]@(4, 1, 42, 0)) # Media Hard Drive device path
  $writer.Write($partitionNumber)
  $writer.Write($firstLba)
  $writer.Write($lbaCount)
  $writer.Write($signature)
  $writer.Write($partitionFormat)
  $writer.Write($partitionFormat) # MBR and GPT signature types match their format codes
  $writer.Write([byte[]]@(4, 4)) # Media File Path device path
  $writer.Write([uint16](4 + $file.Length))
  $writer.Write($file)
  $writer.Write([byte[]]@(127, 255, 4, 0)) # End Entire device path
  return ,$stream.ToArray()
 } finally {
  $writer.Dispose()
 }
}

function Test-UefiVariableBytes($value, [byte[]]$expected) {
 return ($value.Error -eq 0 -and [System.Collections.StructuralComparisons]::StructuralEqualityComparer.Equals($value.Bytes, $expected))
}

function Undo-UefiBootNextRegistration([string]$slot, [byte[]]$nextBytes, [byte[]]$option, [bool]$nextAttempted, $originalOrder) {
 $order = Get-UefiBootVariable "BootOrder"
 $orderPreserved = $order.Attributes -eq $originalOrder.Attributes -and (Test-UefiVariableBytes $order $originalOrder.Bytes)
 $current = Get-UefiBootVariable $slot
 $ownsSlot = Test-UefiVariableBytes $current $option
 $next = Get-UefiBootVariable "BootNext"
 if ($nextAttempted -and $ownsSlot -and (Test-UefiVariableBytes $next $nextBytes)) {
  $null = Set-UefiBootVariable "BootNext" $null
  $next = Get-UefiBootVariable "BootNext"
 }
 if ($next.Error -ne 203 -or -not $orderPreserved) { return $false }

 $current = Get-UefiBootVariable $slot
 if ($current.Error -eq 203) { return $true }
 if (-not (Test-UefiVariableBytes $current $option)) { return $false }

 $null = Set-UefiBootVariable $slot $null
 return ((Get-UefiBootVariable $slot).Error -eq 203)
}

function Register-UefiBootNext([byte[]]$option) {
 $result = [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Slot = ""; Error = "" }
 $order = Get-UefiBootVariable "BootOrder"
 $next = Get-UefiBootVariable "BootNext"
 $current = Get-UefiBootVariable "BootCurrent"
 $result.UnsafeToReboot = $next.Error -eq 0
 if ($order.Error -ne 0 -or $order.Bytes.Length -lt 2 -or $order.Bytes.Length % 2 -ne 0 -or
     ($current.Error -ne 203 -and ($current.Error -ne 0 -or $current.Bytes.Length -ne 2)) -or $next.Error -ne 203) {
  $result.Error = "Safe UEFI BootNext baseline unavailable (BootOrder=$($order.Error), BootCurrent=$($current.Error), BootNext=$($next.Error))"
  return $result
 }

 $reserved = [System.Collections.Generic.HashSet[int]]::new()
 for ($i = 0; $i -lt $order.Bytes.Length; $i += 2) {
  $null = $reserved.Add([BitConverter]::ToUInt16($order.Bytes, $i))
 }
 if ($current.Error -eq 0) { $null = $reserved.Add([BitConverter]::ToUInt16($current.Bytes, 0)) }
 $slot = ""
 for ($number = 0; $number -le [uint16]::MaxValue; $number++) {
  if ($reserved.Contains($number)) { continue }
  $name = "Boot{0:X4}" -f $number
  $probe = Get-UefiBootVariable $name
  if ($probe.Error -eq 203) { $slot = $name; break }
  if ($probe.Error -notin @(0, 122, 234)) {
   $result.Error = "UEFI slot lookup failed for $name (Win32 $($probe.Error))"
   return $result
  }
 }
 if (-not $slot) { $result.Error = "No unused UEFI Boot#### slot"; return $result }

 $nextBytes = [BitConverter]::GetBytes([uint16]$number)
 $bootOrderNow = Get-UefiBootVariable "BootOrder"
 $nextNow = Get-UefiBootVariable "BootNext"
 if ($bootOrderNow.Attributes -ne $order.Attributes -or -not (Test-UefiVariableBytes $bootOrderNow $order.Bytes) -or
     $nextNow.Error -ne 203 -or (Get-UefiBootVariable $slot).Error -ne 203) {
  $result.UnsafeToReboot = $nextNow.Error -eq 0
  $result.Error = "UEFI boot variables changed before registration"
  return $result
 }

 $nextAttempted = $false
 try {
  $writeError = Set-UefiBootVariable $slot $option
  if ($writeError -ne 0) { throw "UEFI $slot write failed (Win32 $writeError)" }
  $saved = Get-UefiBootVariable $slot
  if ($saved.Attributes -ne 7 -or -not (Test-UefiVariableBytes $saved $option)) { throw "UEFI $slot read-back failed" }
  if ((Get-UefiBootVariable "BootNext").Error -ne 203) { throw "UEFI BootNext changed during registration" }

  $nextAttempted = $true
  $writeError = Set-UefiBootVariable "BootNext" $nextBytes
  if ($writeError -ne 0) { throw "UEFI BootNext write failed (Win32 $writeError)" }
  $savedNext = Get-UefiBootVariable "BootNext"
  $savedOrder = Get-UefiBootVariable "BootOrder"
  $saved = Get-UefiBootVariable $slot
  if ($savedNext.Attributes -ne 7 -or -not (Test-UefiVariableBytes $savedNext $nextBytes) -or
      $saved.Attributes -ne 7 -or -not (Test-UefiVariableBytes $saved $option) -or
      $savedOrder.Attributes -ne $order.Attributes -or -not (Test-UefiVariableBytes $savedOrder $order.Bytes)) {
   throw "UEFI BootNext or boot option read-back failed"
  }
  $result.Success = $true
  $result.Slot = $slot
 } catch {
  $result.Error = $_.Exception.Message
  $restored = $false
  try { $restored = Undo-UefiBootNextRegistration $slot $nextBytes $option $nextAttempted $order } catch {}
  $result.UnsafeToReboot = -not $restored
  if (-not $restored) { $result.Error += "; UEFI rollback could not be verified" }
 }
 return $result
}

function Get-UefiVariableUsbBootMethod($usb) {
 if (-not $usb.BestEfiRelPath -or -not (Test-UefiFatFileSystem $usb.BestBootFs)) { return }
 if ($usb.BestBootPartGuid) { return "UEFI Variable GPT" }
 if ($usb.PartitionStyle -eq "MBR" -and -not $usb.HasZeroMbrSignature -and
     $usb.BestBootPartNum -in (1..4) -and $usb.BestBootMbrType -in $script:MbrEfiFatTypes) {
  return "UEFI Variable MBR"
 }
}

function New-UsbEfiLoadOptionForLayout($usb, $disk, $layout) {
 $method = Get-UefiVariableUsbBootMethod $usb
 if (-not $method -or -not $disk -or -not $disk.IsOnline -or -not $layout) { return }
 if ($method -ne ("UEFI Variable " + $layout.PartitionStyle)) { return }
 $part = $layout.Partitions | Where-Object { $_.PartitionNumber -eq $usb.BestBootPartNum } | Select-Object -First 1
 $sectorSize = $disk.LogicalSectorSize
 if (-not $part -or $sectorSize -le 0 -or $part.Offset -le 0 -or $part.Size -le 0 -or
     ($part.Offset % $sectorSize) -ne 0 -or ($part.Size % $sectorSize) -ne 0 -or
     ($usb.BestBootPartOffset -and $usb.BestBootPartOffset -ne $part.Offset) -or
     ($usb.BestBootPartSize -and $usb.BestBootPartSize -ne $part.Size)) { return }

 $firstLba = [uint64]([decimal]$part.Offset / $sectorSize)
 $lbaCount = [uint64]([decimal]$part.Size / $sectorSize)
 if ($layout.PartitionStyle -eq "GPT") {
  if (-not $part.Guid -or $part.Guid -ne $usb.BestBootPartGuid) { return }
  return ,(New-GptEfiLoadOption $part.PartitionNumber $firstLba $lbaCount ([guid]$part.Guid) $usb.BestEfiRelPath)
 }
 if (-not $usb.BestBootPartOffset -or -not $usb.BestBootPartSize -or
     -not $layout.DiskSignature -or $part.MbrType -ne $usb.BestBootMbrType -or
     ($usb.BestBootDiskSignature -and $layout.DiskSignature -ne $usb.BestBootDiskSignature)) { return }
 return ,(New-MbrEfiLoadOption $part.PartitionNumber $firstLba $lbaCount $layout.DiskSignature $usb.BestEfiRelPath)
}

function Invoke-UefiVariableUsbBootSetup($usb) {
 if (-not (Get-UefiVariableUsbBootMethod $usb)) { return }

 $mutex = $null
 $ownsMutex = $false
 $privAdjusted = $false
 $privWasEnabled = $false
 try {
  $disk = Get-NativeDiskByNumber $usb.DiskNumber
  $layout = Get-NativeDiskLayout $usb.DiskNumber
  $option = New-UsbEfiLoadOptionForLayout $usb $disk $layout
  if (-not $option) { return }
  Initialize-UefiBootVariables
  Initialize-NativeHelpers
  if (-not $script:NativeHelperType) { throw "Cannot initialize UEFI privilege helper" }
  $mutex = [Threading.Mutex]::new($false, "Global\OneClickUsbBootVariables")
  try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
  if (-not $ownsMutex) { throw "Another UEFI BootNext registration is in progress" }

  $status = $script:NativeHelperType::RtlAdjustPrivilege([uint32]22, $true, $false, [ref]$privWasEnabled)
  if ($status -ne 0) { throw ("Cannot enable SeSystemEnvironmentPrivilege (NTSTATUS 0x{0:X8})" -f $status) }
  $privAdjusted = $true
  return (Register-UefiBootNext $option)
 } catch {
  return [PSCustomObject]@{ Success = $false; UnsafeToReboot = $false; Slot = ""; Error = $_.Exception.Message }
 } finally {
  if ($privAdjusted -and -not $privWasEnabled) {
   $unused = $false
   $null = $script:NativeHelperType::RtlAdjustPrivilege([uint32]22, $false, $false, [ref]$unused)
  }
  if ($ownsMutex) { $mutex.ReleaseMutex() }
  if ($mutex) { $mutex.Dispose() }
 }
}

# Pure 4-Rule Decision Engine (100% unit-testable without side effects)
function Resolve-UsbBootDecision($sysInfo, $diag, $usbInfo, [array]$matchedEntries, [int]$rawUsbDiskCount = 0) {
 $allUsbs = @(if ($usbInfo -and $usbInfo.PSObject.Properties["PhysicalUsbList"]) { $usbInfo.PhysicalUsbList })
 $bootableUsbs = @($allUsbs | Where-Object { $_.IsBootable })
 $matchedEntries = @($matchedEntries | Where-Object { $_ })

 if ($bootableUsbs.Count -eq 0 -and $allUsbs.Count -eq 1 -and @($matchedEntries | Where-Object { $_.IsExact }).Count -gt 0) {
  $allUsbs[0].IsBootable = $true
  $allUsbs[0].IsUefiBootable = $true
  if ($allUsbs[0].PSObject.Properties["BootMediaProfile"]) {
   $allUsbs[0].BootMediaProfile = "StandardWinPE"
   $allUsbs[0].BootMediaDetail = "Firmware entry"
  }
  $bootableUsbs = @($allUsbs[0])
 }

 if ($bootableUsbs.Count -eq 1) {
  $isEspPair = ($null -ne $bootableUsbs[0].PSObject.Properties["IsEspPayloadPair"] -and [bool]$bootableUsbs[0].IsEspPayloadPair)
  if ((-not $bootableUsbs[0].IsMultiBoot) -and (-not $bootableUsbs[0].IsUefiNtfs) -and (-not $bootableUsbs[0].IsVentoy) -and
      $bootableUsbs[0].BootMediaProfile -ne "WindowsToGo" -and (-not $isEspPair)) {
   $exactMatches = @($matchedEntries | Where-Object { $_.IsExact -and (Test-IsConfirmedUefiNvramEntry $_) })
   if ($exactMatches.Count -ge 2) {
    $distinctTargets = New-Object System.Collections.ArrayList
    foreach ($em in $exactMatches) {
     $key = (([string]$em.Device).Trim().ToLower() + "|" + ([string]$em.Path).Trim().ToLower())
     if ($key -eq "|") {
      $key = "desc:" + ([string]$em.Description).Trim().ToLower()
     }
     if (-not $distinctTargets.Contains($key)) { [void]$distinctTargets.Add($key) }
    }
    if ($distinctTargets.Count -ge 2) {
     $bootableUsbs[0].IsMultiBoot = $true
     if ($bootableUsbs[0].PSObject.Properties["BootMediaProfile"]) {
      $bootableUsbs[0].BootMediaProfile = "MultiOsBootManager"
      $bootableUsbs[0].BootMediaDetail = "Distinct NVRAM entries"
     }
     $bootableUsbs[0].MultiBootReason = [string]::Format((U "\uB2E8\uC77C USB\uC5D0 \uB9E4\uCE6D\uB41C \uB2E4\uC911 UEFI \uBD80\uD305 \uD56D\uBAA9 \uAC10\uC9C0 ({0}\uAC1C)"), $distinctTargets.Count)
    }
   }
  }
 }

 # ------------------------------------------------------------------
 # RULE 1: 0 bootable USB disks connected -> Warning & Exit
 # ------------------------------------------------------------------
 if ($bootableUsbs.Count -eq 0) {
  $nonBootCount = if ($rawUsbDiskCount -gt 0) { $rawUsbDiskCount } else { $allUsbs.Count }
  $subMsg = if ($nonBootCount -gt 0) {
   [string]::Format((U "\uC5F0\uACB0\uB41C \uC678\uC7A5 \uC800\uC7A5\uC7A5\uCE58({0}\uAC1C)\uC5D0\uC11C \uBD80\uD305 \uAC00\uB2A5\uD55C \uC601\uC5ED\uC744 \uCC3E\uC9C0 \uBABB\uD588\uC2B5\uB2C8\uB2E4."), $nonBootCount)
  } else {
   U "\uBD80\uD305 \uAC00\uB2A5\uD55C USB\uB97C \uC5F0\uACB0\uD55C \uB4A4 \uB2E4\uC2DC \uC2E4\uD589\uD574 \uC8FC\uC138\uC694."
  }
  return [PSCustomObject]@{
   Rule = 1
   Action = "WARN_NO_USB"
   TargetUsb = $null
   MatchedNvram = @()
   ReasonCode = if ($nonBootCount -gt 0) { "DATA_USB_ONLY" } else { "NO_USB" }
   Title = U "PC\uC5D0 \uC5F0\uACB0\uB41C \uBD80\uD305 \uAC00\uB2A5\uD55C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uAC00 \uC5C6\uC2B5\uB2C8\uB2E4."
   Detail = $subMsg
   BootDisks = @()
  }
 }

 # ------------------------------------------------------------------
 # RULE 3: 2+ bootable USB disks OR 1 USB with Multi-Boot -> Windows Advanced Boot (or BIOS Setup fallback)
 # ------------------------------------------------------------------
 if ($bootableUsbs.Count -ge 2 -or [bool]$bootableUsbs[0].IsMultiBoot) {
  $canBootMenu = ($null -ne $diag -and [bool]$diag.CanBootMenu)
  $act = if ($canBootMenu) { "BOOT_MENU" } else { "BIOS_SETUP" }
  if ($bootableUsbs.Count -ge 2) {
   $rCode = "MULTIPLE_USB_DISKS"
   $ttl = if ($canBootMenu) {
    [string]::Format((U "\uBD80\uD305 \uAC00\uB2A5\uD55C USB {0}\uAC1C\uAC00 \uAC10\uC9C0\uB418\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."), $bootableUsbs.Count)
   } else {
    U "\uB2E4\uC911/\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC73C\uB098 \uACE0\uAE09 \uBD80\uD305\uC774 \uC81C\uD55C\uB418\uC5B4 BIOS \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
   }
   $listText = ($bootableUsbs | ForEach-Object { "Disk $($_.DiskNumber): $($_.DisplayLabel) [$($_.SizeGB)]" }) -join " / "
   $det = [string]::Format((U "\uAC10\uC9C0 \uBAA9\uB85D : {0}"), $listText)
  } else {
   $rCode = "SINGLE_USB_MULTIBOOT"
   $ttl = if ($canBootMenu) {
    U "\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
   } else {
    U "\uB2E4\uC911/\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC73C\uB098 \uACE0\uAE09 \uBD80\uD305\uC774 \uC81C\uD55C\uB418\uC5B4 BIOS \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
   }
   $det = [string]::Format((U "\uAC10\uC9C0 \uC0AC\uC720 : {0}"), $bootableUsbs[0].MultiBootReason)
  }
  return [PSCustomObject]@{
   Rule = 3
   Action = $act
   TargetUsb = $bootableUsbs[0]
   MatchedNvram = @($matchedEntries)
   ReasonCode = $rCode
   Title = $ttl
   Detail = $det
   BootDisks = $bootableUsbs
  }
 }

 # ------------------------------------------------------------------
 # Single non-multiboot bootable USB: Check Rule 4 (Direct boot hard/risky) vs Rule 2 (Immediate Direct Boot)
 # ------------------------------------------------------------------
 $targetUsb = $bootableUsbs[0]
 $secureBootActive = $diag.SecureBootState -in @("On", "Conflict")
 if ($secureBootActive -and $targetUsb.BootMediaProfile -eq "LinuxLiveOrGrub" -and $targetUsb.LinuxShimEfiRelPath) {
  $targetUsb.BestEfiRelPath = $targetUsb.LinuxShimEfiRelPath
  $targetUsb.SecureBootSignStatus = $targetUsb.LinuxShimSignStatus
 }
 $hardReasonCode = ""
 $hardReasonMsg = ""
 $fastWarnActive = ($null -ne $diag.PSObject.Properties["FastBootWarn"] -and [bool]$diag.FastBootWarn)
 $fwEnumOk = ($null -eq $diag.PSObject.Properties["FirmwareEnumOk"] -or [bool]$diag.FirmwareEnumOk)
 $prevBounced = ($null -ne $targetUsb.PSObject.Properties["PreviousDirectBootSkipped"] -and [bool]$targetUsb.PreviousDirectBootSkipped)
 $zeroMbrSig = ($null -ne $targetUsb.PSObject.Properties["HasZeroMbrSignature"] -and [bool]$targetUsb.HasZeroMbrSignature)
 $wmiConfirmedEnabled = ($null -ne $diag.PSObject.Properties["UsbBootState"] -and [string]$diag.UsbBootState -eq "Enabled" -and (-not $fastWarnActive))
 $verifiedVentoyEsp = ($targetUsb.IsVentoy -and $targetUsb.BestEfiRelPath -eq "\EFI\BOOT\BOOTX64.EFI" -and (Test-UefiFatFileSystem $targetUsb.BestBootFs))
 $bootTimeUsbUnenumeratedOnNonWmi = (-not $verifiedVentoyEsp -and $fwEnumOk -and [bool]$targetUsb.WasPresentAtOsBoot -and ($matchedEntries.Count -eq 0) -and (-not $wmiConfirmedEnabled))

 if (-not $diag.BootMode.IsUefi) {
  $hardReasonCode = "LEGACY_OS_MODE"
  $hardReasonMsg = U "\uD604\uC7AC Windows\uAC00 Legacy(MBR) \uBAA8\uB4DC\uB77C UEFI \uC77C\uD68C\uC131 \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4."
 } elseif ($diag.IsConfirmedBlocked) {
  $hardReasonCode = "BIOS_USB_BLOCKED"
  $hardReasonMsg = U "BIOS \uC124\uC815\uC5D0\uC11C USB \uBD80\uD305 \uB610\uB294 \uC678\uC7A5 USB \uD3EC\uD2B8\uAC00 \uCC28\uB2E8\uB418\uC5B4 \uC788\uC2B5\uB2C8\uB2E4."
 } elseif ($prevBounced) {
  $hardReasonCode = "PREVIOUS_DIRECT_BOOT_SKIPPED"
  $hardReasonMsg = U "\uC9C1\uC804 USB \uC9C1\uC811 \uBD80\uD305\uC774 \uD38C\uC6E8\uC5B4\uC5D0\uC11C \uC0DD\uB7B5\uB418\uC5B4 Windows\uB85C \uBCF5\uADC0\uD55C \uAE30\uB85D\uC774 \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4."
 } elseif (($fastWarnActive -and ($matchedEntries.Count -eq 0)) -or $bootTimeUsbUnenumeratedOnNonWmi) {
  $hardReasonCode = "BIOS_FASTBOOT_ACTIVE"
  $hardReasonMsg = U "BIOS \uBE60\uB978 \uBD80\uD305(Fast Boot)\uC774 \uCF1C\uC838 \uC788\uAC70\uB098 POST \uC911 USB \uC778\uC2DD\uC774 \uC0DD\uB7B5\uB418\uC5C8\uC2B5\uB2C8\uB2E4."
 } elseif ($zeroMbrSig -and ($matchedEntries.Count -eq 0)) {
  $hardReasonCode = "MBR_ZERO_SIGNATURE"
  $hardReasonMsg = U "USB \uB514\uC2A4\uD06C\uC758 MBR \uC11C\uBA85(Signature)\uC774 \uBE44\uC5B4 \uC788\uC5B4 UEFI \uC9C1\uC811 \uBD80\uD305 \uACBD\uB85C\uB97C \uC0DD\uC131\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4."
 } elseif ($targetUsb.BootMediaProfile -eq "LegacyMbrOnly" -or (-not $targetUsb.IsUefiBootable -and $matchedEntries.Count -eq 0)) {
  $hardReasonCode = "LEGACY_ONLY_USB"
  $hardReasonMsg = U "\uC5F0\uACB0\uB41C USB\uAC00 UEFI \uBD80\uD2B8\uB85C\uB354 \uC5C6\uB294 Legacy(MBR) \uC804\uC6A9 \uB514\uC2A4\uD06C\uC785\uB2C8\uB2E4."
 } elseif ($secureBootActive) {
  $tpCaBlocked = [bool]$diag.ThirdPartyUefiCaDisabled
  if ($targetUsb.IsVentoy -and $targetUsb.SecureBootSignStatus -ne "SignedUefiCa") {
   $hardReasonCode = if ($targetUsb.SecureBootSignStatus -eq "Unsigned") { "SECUREBOOT_VENTOY_UNSIGNED" } else { "SECUREBOOT_VENTOY_SIGNATURE_UNVERIFIED" }
   $hardReasonMsg = U "VTOYEFI BOOTX64.EFI\uC758 Microsoft UEFI CA \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694."
  } elseif ($targetUsb.IsVentoy -and -not $targetUsb.VentoySecureBootMarkers) {
   $hardReasonCode = "SECUREBOOT_VENTOY_MOK_FILES_MISSING"
   $hardReasonMsg = U "VTOYEFI\uC5D0\uC11C Ventoy MOK \uD0A4 \uBC0F MokManager\uB97C \uD655\uC778\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4."
  } elseif ($targetUsb.BootMediaProfile -eq "LinuxLiveOrGrub" -and $targetUsb.SecureBootSignStatus -ne "SignedUefiCa") {
   $hardReasonCode = "SECUREBOOT_LINUX_SHIM_UNVERIFIED"
   $hardReasonMsg = U "Linux shim\uC758 Microsoft UEFI CA \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694."
  } elseif ($targetUsb.BootMediaProfile -eq "WindowsToGo" -and $targetUsb.SecureBootSignStatus -ne "SignedWindowsPca") {
   $hardReasonCode = "SECUREBOOT_WINDOWS_TO_GO_SIGNATURE_UNVERIFIED"
   $hardReasonMsg = U "Windows To Go bootmgfw.efi\uC758 Microsoft Windows \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694."
  } elseif ($targetUsb.IsUefiNtfs -and $targetUsb.SecureBootSignStatus -eq "Unknown") {
   $hardReasonCode = "SECUREBOOT_UEFI_NTFS_SIGNATURE_UNVERIFIED"
   $hardReasonMsg = U "Rufus UEFI:NTFS shim\uACFC \uD30C\uC77C \uC2DC\uC2A4\uD15C \uB4DC\uB77C\uC774\uBC84\uC758 \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694."
  } elseif ($targetUsb.SecureBootSignStatus -eq "Unsigned") {
   $hardReasonCode = if ($targetUsb.IsUefiNtfs) { "SECUREBOOT_UEFI_NTFS" } else { "SECUREBOOT_UNSIGNED_EFI" }
   $hardReasonMsg = if ($targetUsb.IsUefiNtfs) {
    U "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uBE44\uC11C\uBA85 UEFI:NTFS \uC2E4\uD589\uC774 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
   } else {
    U "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uBBF8\uC11C\uBA85 USB \uBD80\uD2B8\uB85C\uB354\uAC00 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
   }
  } elseif ($targetUsb.SecureBootSignStatus -eq "SignedUefiCa" -and $tpCaBlocked) {
   $hardReasonCode = "SECUREBOOT_3RDPARTY_CA_OFF"
   $hardReasonMsg = U "BIOS\uC758 \uC678\uBD80 UEFI CA \uC11C\uBA85 \uD5C8\uC6A9 \uC635\uC158\uC774 \uAEBC\uC838 \uC788\uC5B4 \uBD80\uD2B8\uB85C\uB354\uAC00 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
  }
 }

 if (-not $hardReasonCode) {
  $venHint = if ($sysInfo -and $sysInfo.HintVendor) { [string]$sysInfo.HintVendor } else { "" }
  $bestFs = if ($targetUsb.PSObject.Properties["BestBootFs"]) { [string]$targetUsb.BestBootFs } else { "" }
  if ((-not $targetUsb.HasFatBootPartition) -and ($matchedEntries.Count -eq 0)) {
   if ($bestFs -match "^(?i)exFAT$") {
    $hardReasonCode = "EXFAT_NO_FAT_ESP"
    $hardReasonMsg = U "FAT EFI \uD30C\uD2F0\uC158 \uC5C6\uB294 \uB2E8\uC77C exFAT USB\uB294 UEFI \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4."
   } elseif ($venHint -in @("HP","Dell","Lenovo","LG","Surface")) {
    $hardReasonCode = "NO_FAT_ESP_OEM"
    $hardReasonMsg = [string]::Format((U "{0} UEFI \uD38C\uC6E8\uC5B4\uB294 FAT EFI \uD30C\uD2F0\uC158 \uC5C6\uB294 \uB2E8\uC77C NTFS USB \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4."), $venHint)
   }
  }
  if (-not $hardReasonCode -and (-not $targetUsb.CanDirectEfiBoot) -and ($matchedEntries.Count -eq 0)) {
   $hardReasonCode = "NO_RESOLVABLE_EFI_TARGET"
   $hardReasonMsg = U "USB \uB514\uC2A4\uD06C\uC758 \uC720\uD6A8\uD55C UEFI \uBD80\uD305 \uACBD\uB85C(.efi)\uB97C \uD2B9\uC815\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4."
  }
 }

 if ($hardReasonCode) {
  return [PSCustomObject]@{
   Rule = 4
   Action = "BIOS_SETUP"
   TargetUsb = $targetUsb
   MatchedNvram = @($matchedEntries)
   ReasonCode = $hardReasonCode
   Title = U "USB \uC9C1\uC811 \uBD80\uD305\uC774 \uC81C\uD55C\uB41C \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5B4 BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
   Detail = [string]::Format((U "\uAC10\uC9C0 \uC0AC\uC720 : {0}"), $hardReasonMsg)
   BootDisks = $bootableUsbs
  }
 }

 # ------------------------------------------------------------------
 # RULE 2: Exactly 1 bootable single-boot USB & Direct Boot feasible -> Immediate silent Direct Boot
 # ------------------------------------------------------------------
 $bootPlan = Get-DirectUsbBootPlan $sysInfo $targetUsb $matchedEntries
 return [PSCustomObject]@{
  Rule = 2
  Action = "DIRECT_USB_BOOT"
  TargetUsb = $targetUsb
  MatchedNvram = @($matchedEntries)
  CanBootMenu = [bool]$diag.CanBootMenu
  DirectBootPath = $bootPlan.Method
  DirectBootFallbacks = $bootPlan.FallbackMethods
  ReasonCode = "READY_SINGLE_USB"
  Title = ""
  Detail = ""
  BootDisks = $bootableUsbs
 }
}

function Get-UsbBootFullSnapshot([bool]$probeHidden = $true, [int]$targetDisk = -1) {
 $sysInfo = Get-SystemInfo
 $bcdRes = Invoke-NativeOem "bcdedit.exe" "/enum firmware"
 $entries = @(if ($bcdRes.ExitCode -eq 0) { Parse-BcdFirmwareLines $bcdRes.Lines })

 $isWinPE = ([string]$env:SystemDrive -ieq "X:")
 $inventory = Get-DiskInventory
 $diskSplit = Get-ClassifiedDisks $isWinPE $inventory
 $usbDisks = @($diskSplit.UsbDisks)
 $internalDisks = @($diskSplit.InternalDisks)
 if ($targetDisk -ge 0) {
  $internalDisks += @($usbDisks | Where-Object { $_.Number -ne $targetDisk })
  $usbDisks = @($usbDisks | Where-Object { $_.Number -eq $targetDisk })
 }

 $internalDrivePatterns = @()
 $internalModelPatterns = @()
 $intSkipNoiseRe = "^(?i)(SATA|NVMe|PCIe|SCSI|ATA|Gen\d|3\.2Gen\d|\d+(\.\d+)?|\d+\s*[KMGT]B|\d+G|SSD|HDD|Disk|Drive|Device)$"
 foreach ($idisk in $internalDisks) {
  if ($idisk -and $idisk.FriendlyName) {
   $iClean = (([string]$idisk.FriendlyName) -replace "(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "").Trim()
   if ($iClean.Length -ge 4) { $internalModelPatterns += [regex]::Escape($iClean) }
   foreach ($itok in ($iClean -split "[\s_-]+")) {
    if ($itok.Length -ge 5 -and $itok -match "\d" -and ($itok -notmatch $intSkipNoiseRe)) {
     $internalModelPatterns += [regex]::Escape($itok)
    }
   }
  }
 }
 foreach ($disk in $internalDisks) {
  foreach ($part in @(Get-DiskPartitionsNormalized $disk.Number $inventory)) {
   $internalDrivePatterns += @(Get-PartitionDevicePatterns $part)
  }
 }

 $usbInfo = Get-PhysicalUsbInfo $usbDisks $internalDisks $probeHidden $inventory
 $matchedEntries = @()
 if ($usbDisks.Count -gt 0) {
  $bootOnlyUsbs = @($usbInfo.PhysicalUsbList | Where-Object { $_.IsBootable })
  $matchDrvPats = if ($bootOnlyUsbs.Count -eq 1) { $bootOnlyUsbs[0].DevicePatterns } else { $usbInfo.UsbDrivePatterns }
  $matchModPats = if ($bootOnlyUsbs.Count -eq 1) { $bootOnlyUsbs[0].ModelPatterns } else { $usbInfo.UsbStrictModelPatterns }
  $matchPrtPats = if ($bootOnlyUsbs.Count -eq 1 -and $bootOnlyUsbs[0].PSObject.Properties["PartPatterns"]) { $bootOnlyUsbs[0].PartPatterns } else { $usbInfo.UsbPartPatterns }
  $allowGenericFallback = ($targetDisk -lt 0 -and $usbInfo.AnyEfiReadyUsb)
  if ($targetDisk -ge 0) { $matchPrtPats = @() }
  $matchedEntries = @(Find-MatchedUsbNvramEntries `
   $entries `
   $internalDrivePatterns `
   $matchDrvPats `
   $matchModPats `
   $matchPrtPats `
   $allowGenericFallback `
   $internalModelPatterns)

  if ($bootOnlyUsbs.Count -eq 1) {
   if (Test-PreviousDirectBootBounceBack $entries $bootOnlyUsbs[0] $matchedEntries.Count) {
    $bootOnlyUsbs[0].PreviousDirectBootSkipped = $true
   }
  }
 }

 $diag = Get-BiosDiagnostics $sysInfo $usbDisks $entries $matchedEntries.Count ($bcdRes.ExitCode -eq 0) $inventory
 $decision = Resolve-UsbBootDecision $sysInfo $diag $usbInfo $matchedEntries $usbDisks.Count
 if ($targetDisk -ge 0 -and $usbDisks.Count -eq 0) {
  $decision.ReasonCode = "TARGET_USB_NOT_FOUND"
  $decision.Detail = "Disk $targetDisk is not a detected USB disk."
 }

 return [PSCustomObject]@{
  TargetDisk = if ($targetDisk -ge 0) { $targetDisk } else { $null }
  SysInfo = $sysInfo
  BiosDiag = $diag
  UsbDisks = $usbDisks
  UsbInfo = $usbInfo
  MatchedEntries = $matchedEntries
  Decision = $decision
 }
}

# Select the best native motherboard NVRAM entry:
# 1) Tier 1 match on BestBootPart -> 2) Exact Tier 2/3 match mentioning BestBootPartNum -> 3) Exact Tier 2/3 match with firmware USB hardware path (Device='') -> 4) Remaining exact match when CanDirectEfiBoot is false (or non-HP/Dell)
function Select-PreferredNativeNvramEntry($targetUsb, [array]$matchedEntries, $sysInfo = $null) {
 if (-not $matchedEntries -or $matchedEntries.Count -eq 0) { return $null }
 $bestPartPats = @(if ($targetUsb -and $targetUsb.PSObject.Properties["BestPartPatterns"]) { $targetUsb.BestPartPatterns })
 $bestPartRe = if ($bestPartPats.Count -gt 0) {
  (@($bestPartPats | ForEach-Object { ConvertTo-SafeDeviceRegex ([string]$_) } | Where-Object { $_ }) | Select-Object -Unique) -join "|"
 } else { "" }
 $bestPNum = if ($targetUsb -and $targetUsb.PSObject.Properties["BestBootPartNum"]) { [int]$targetUsb.BestBootPartNum } else { 0 }
 $strictFatOem = ($sysInfo -and $sysInfo.HintVendor -in @("HP", "Dell", "Lenovo", "LG", "Surface"))
 $strictPath = ($targetUsb.IsVentoy -or $targetUsb.BootMediaProfile -eq "WindowsToGo" -or
  ($targetUsb.LinuxShimEfiRelPath -and $targetUsb.BestEfiRelPath -eq $targetUsb.LinuxShimEfiRelPath))
 if ($strictPath) {
  $expectedPath = if ($targetUsb.IsVentoy) { "\EFI\BOOT\BOOTX64.EFI" } else { $targetUsb.BestEfiRelPath }
  $matchedEntries = @($matchedEntries | Where-Object {
   if (-not $_.IsExact -or ($_.Path -and $_.Path -ne $expectedPath)) { return $false }
   if ($_.Device) { return ($bestPartRe -and $_.Device -match $bestPartRe -and $_.Path -eq $expectedPath) }
   return ($targetUsb.IsVentoy -and $_.MatchTier -eq 2 -and $bestPNum -gt 0 -and
    [string]$_.Description -match ("(?i)(?:Partition|Part)\s*" + $bestPNum + "\b"))
  })
 }
 $requirePreferredPart = ($strictPath -or ($strictFatOem -and $targetUsb.CanDirectEfiBoot))

 # 1) Tier 1 match pointing explicitly to the highest-scored boot partition
 if ($bestPartRe) {
  $t1 = $matchedEntries | Where-Object { $_.MatchTier -eq 1 -and ([string]$_.Device -match $bestPartRe) } | Select-Object -First 1
  if ($t1) { return $t1 }
 }

 # 2) Exact Tier 2/3 UEFI match (native motherboard PciRoot/USB entry; excludes Legacy CSM BBS placeholders)
 $exactTier23 = @($matchedEntries | Where-Object {
  if (-not $_.IsExact -or $_.MatchTier -notin @(2, 3) -or -not (Test-IsConfirmedUefiNvramEntry $_)) { return $false }
  if (-not $requirePreferredPart) { return $true }
  $device = ([string]$_.Device).Trim()
  if ($device) { return ($bestPartRe -and $device -match $bestPartRe) }
  if ($bestPNum -gt 0 -and [string]$_.Description -match "(?i)(?:Partition|Part)\s*(\d+)\b") {
   return ($matches[1] -eq [string]$bestPNum)
  }
  return $true
 })
 if ($exactTier23.Count -gt 0) {
  if ($bestPNum -gt 0) {
   $partSpecific = $exactTier23 | Where-Object { [string]$_.Description -match ("(?i)(?:Partition|Part)\s*" + $bestPNum + "\b") } | Select-Object -First 1
   if ($partSpecific) { return $partSpecific }
  }
  $fwHwEntry = $exactTier23 | Where-Object { ([string]$_.Device).Trim() -eq "" } | Select-Object -First 1
  if ($fwHwEntry) { return $fwHwEntry }
  return $exactTier23[0]
 }

 # 3) Remaining confirmed UEFI exact match on a sibling partition (safe on AMI boards that enumerated that partition themselves; skipped on strict FAT-only OEMs when a separate FAT ESP exists)
 if (-not $requirePreferredPart) {
  $anyExact = $matchedEntries | Where-Object { $_.IsExact -and (Test-IsConfirmedUefiNvramEntry $_) } | Select-Object -First 1
  if ($anyExact) { return $anyExact }
 }

 return $null
}

function Get-DirectUsbBootPlan($sysInfo, $targetUsb, [array]$matched) {
 $preferredNative = Select-PreferredNativeNvramEntry $targetUsb $matched $sysInfo
 $otherMatches = @($matched | Where-Object {
  $_.IsExact -and (-not $preferredNative -or $_.Identifier -ne $preferredNative.Identifier) -and
  (Select-PreferredNativeNvramEntry $targetUsb @($_) $sysInfo)
 })

 $variableMethod = Get-UefiVariableUsbBootMethod $targetUsb
 $methods = @(
  if ($preferredNative) { "Native NVRAM" }
  if ($targetUsb.CanDirectEfiBoot) { "BCD" }
  if ($otherMatches.Count -gt 0 -and -not $preferredNative) { "Native NVRAM" }
  if ($variableMethod) { $variableMethod }
 )
 return [PSCustomObject]@{
  PreferredNative = $preferredNative
  OtherNative = $otherMatches
  Method = if ($methods.Count) { $methods[0] } else { "" }
  FallbackMethods = @($methods | Select-Object -Skip 1)
  VariableMethod = $variableMethod
 }
}

function Invoke-OneClickDirectUsbBoot($sysInfo, $decision, [switch]$Reboot) {
 if (-not $decision.TargetUsb -or ($decision.Rule -and $decision.Rule -ne 2)) {
  return [PSCustomObject]@{ Success = $false; Registered = $false; Method = ""; UnsafeToReboot = $false; Error = "DIRECT_USB_BOOT_REQUIRED"; RebootResult = $null }
 }
 $targetUsb = $decision.TargetUsb
 $bootPlan = Get-DirectUsbBootPlan $sysInfo $targetUsb @($decision.MatchedNvram)
 $preferredNative = $bootPlan.PreferredNative
 $allowNonFatFb = (-not ($sysInfo -and $sysInfo.HintVendor -in @("HP", "Dell", "Lenovo", "LG", "Surface")))

 $registeredOk = $false
 $unsafeToReboot = $false
 $lastBcdErr = ""
 $method = ""

 # 1) Prefer verified native motherboard USB NVRAM entry (carries full PciRoot/USB hardware path -> initializes USB even with Fast Boot!)
 if ($preferredNative) {
  $seqCheck = Set-VerifiedBootSequence $preferredNative.Identifier
  if ($seqCheck.Success) {
   $registeredOk = $true
   $method = "Native NVRAM"
  } else {
   $lastBcdErr = $seqCheck.Error
   $unsafeToReboot = [bool]$seqCheck.UnsafeToReboot
  }
 }

 # 2) Register a firmware application through BcdStore when it is available.
 if (-not $registeredOk -and -not $unsafeToReboot -and $targetUsb.CanDirectEfiBoot) {
  $dSet = Invoke-DirectUsbEfiBootSetup $targetUsb $allowNonFatFb
  if ($dSet.Success) {
   $registeredOk = $true
   $method = "BCD"
  } else {
   $lastBcdErr = $dSet.Error
   $unsafeToReboot = [bool]$dSet.UnsafeToReboot
  }
 }

 # 3) Reuse verified firmware entries with BCDEdit alone if creation failed.
 foreach ($candidate in $bootPlan.OtherNative) {
  if ($registeredOk -or $unsafeToReboot) { break }
  $seqCheck2 = Set-VerifiedBootSequence $candidate.Identifier
  $registeredOk = $seqCheck2.Success
  if ($registeredOk) { $method = "Native NVRAM" }
  $unsafeToReboot = [bool]$seqCheck2.UnsafeToReboot
  if (-not $lastBcdErr -or $unsafeToReboot) { $lastBcdErr = $seqCheck2.Error }
 }

 # 4) Raw UEFI variables require a verified GPT or MBR FAT partition.
 if (-not $registeredOk -and -not $unsafeToReboot -and $targetUsb.CanDirectEfiBoot) {
  $uefiResult = Invoke-UefiVariableUsbBootSetup $targetUsb
  if ($uefiResult) {
   $registeredOk = $uefiResult.Success
   if ($registeredOk) { $method = $bootPlan.VariableMethod }
   $unsafeToReboot = $uefiResult.UnsafeToReboot
   if ($uefiResult.Error) { $lastBcdErr = ($lastBcdErr + "; " + $uefiResult.Error).TrimStart(';', ' ') }
  }
 }

 $rebootResult = if ($registeredOk -and $Reboot) { Invoke-SafeRebootCore "/r /f /t 0" }
 return [PSCustomObject]@{
  Success = ($registeredOk -and (-not $Reboot -or $rebootResult.Success))
  Registered = $registeredOk
  Method = $method
  UnsafeToReboot = $unsafeToReboot
  Error = if ($registeredOk) { [string]$rebootResult.Output } else { $lastBcdErr }
  RebootResult = $rebootResult
 }
}
# ==============================================================================
# Module 05: Command-line entry point and interactive reboot prompts
# ==============================================================================

$script:ToolVersion = "1.1.0"
$script:BuildDate = "2026-12-02"
$script:BuildCommit = "fd7e2fe"

function Parse-CliOptions([array]$rawArgs) {
 $opts = [PSCustomObject]@{
  DryRun = $false
  Status = $false
  Json = $false
  TargetDisk = -1
  Help = $false
  NoPause = $false
  DelaySeconds = 7
  UnknownArg = ""
 }
 $clean = @($rawArgs | Where-Object { $null -ne $_ -and ([string]$_).Trim() -ne "" } | ForEach-Object { ([string]$_).Trim() })
 for ($i = 0; $i -lt $clean.Count; $i++) {
  $a = $clean[$i]
  $delayText = ""
  if ($a -match "^(?i)(--dry-run|/dry-run|--dryrun|/dryrun|-n)$") { $opts.DryRun = $true }
  elseif ($a -match "^(?i)(--status|/status|-s)$") { $opts.Status = $true }
  elseif ($a -eq "--json") { $opts.Json = $true; $opts.NoPause = $true }
  elseif ($a -eq "--target-disk") {
   $diskNumber = 0
   if (($i + 1) -lt $clean.Count -and $clean[$i + 1] -match "^[0-9]+$" -and [int]::TryParse($clean[$i + 1], [ref]$diskNumber)) {
    $i++
    $opts.TargetDisk = $diskNumber
   } else { $opts.UnknownArg = $a }
  }
  elseif ($a -match "^(?i)(--help|/help|-h|/\?)$") { $opts.Help = $true }
  elseif ($a -match "^(?i)(--no-pause|/no-pause|--nopause|/nopause)$") { $opts.NoPause = $true }
  elseif ($a -match "^(?i)(--delay|/delay|-t)$") {
   if (($i + 1) -lt $clean.Count -and $clean[$i + 1] -match "^[0-9]+$") {
    $i++
    $delayText = $clean[$i]
   } else {
    $opts.UnknownArg = $a
   }
  } elseif ($a -match "^(?i)(?:--delay=|/delay=)([0-9]+)$") {
   $delayText = $matches[1]
  } elseif (-not $opts.UnknownArg) {
   $opts.UnknownArg = $a
  }
  if ($delayText) {
   $delayValue = 0
   $opts.DelaySeconds = if ([int]::TryParse($delayText, [ref]$delayValue)) { [Math]::Min(60, $delayValue) } else { 60 }
  }
 }
 if ($opts.Json -and -not ($opts.Status -or $opts.DryRun) -and -not $opts.UnknownArg) { $opts.UnknownArg = "--json" }
 return $opts
}

function Wait-ExitPauseIfNeeded($opts) {
 if ($opts -and $opts.NoPause) { return }
 if (-not (Test-IsStandaloneConsoleWindow)) { return }
 Write-Host ""
 Write-Host (U "\uC885\uB8CC\uD558\uB824\uBA74 \uC544\uBB34 \uD0A4\uB098 \uB204\uB974\uC138\uC694...") -ForegroundColor DarkGray
 try {
  $null = [Console]::ReadKey($true)
 } catch {
  Read-Host | Out-Null
 }
}

function Invoke-CountdownBeforeReboot([int]$seconds) {
 if ($seconds -le 0) { return $true }
 for ($rem = $seconds; $rem -ge 1; $rem--) {
  $lineMsg = "  " + [string]::Format((U "{0}\uCD08 \uD6C4 \uC9C4\uC785\uD569\uB2C8\uB2E4.  [Enter] \uC989\uC2DC \uC9C4\uC785  |  [Esc] \uCDE8\uC18C"), $rem) + "   "
  try {
   Write-Host ("`r" + $lineMsg) -NoNewline -ForegroundColor Cyan
  } catch {
   Write-Host $lineMsg -ForegroundColor Cyan
  }
  for ($t = 0; $t -lt 10; $t++) {
   try {
    if ([Console]::KeyAvailable) {
     $key = [Console]::ReadKey($true)
     if ($key.Key -eq [ConsoleKey]::Escape -or $key.Key -eq [ConsoleKey]::Q) {
      Write-Host ""
      Write-Host ("`n" + (U "[\uC548\uB0B4]") + " " + (U "\uC0AC\uC6A9\uC790 \uC694\uCCAD\uC73C\uB85C \uC7AC\uBD80\uD305\uC774 \uCDE8\uC18C\uB418\uC5C8\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Yellow
      return $false
     }
     if ($key.Key -eq [ConsoleKey]::Enter -or $key.Key -eq [ConsoleKey]::Spacebar) {
      Write-Host ""
      return $true
     }
    }
   } catch {}
   Start-Sleep -Milliseconds 100
  }
 }
 Write-Host ""
 return $true
}

function Get-VendorHotkeyMeta($sysInfo) {
 $bmKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BootMenuKey"] -and $sysInfo.BootMenuKey) { [string]$sysInfo.BootMenuKey } else { "F12/F11/F9" }
 $bsKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosSetupKey"] -and $sysInfo.BiosSetupKey) { [string]$sysInfo.BiosSetupKey } else { "F2/Del" }
 $svKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosSaveKey"] -and $sysInfo.BiosSaveKey) { [string]$sysInfo.BiosSaveKey } else { "F10" }
 $actTxt = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosShortAction"] -and $sysInfo.BiosShortAction) { [string]$sysInfo.BiosShortAction } else { U "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 return [PSCustomObject]@{
  BootMenuKey = $bmKey
  BiosSetupKey = $bsKey
  BiosSaveKey = $svKey
  BiosShortAction = $actTxt
 }
}

function Invoke-BiosSetupRebootWithNotice($sysInfo, [string]$titleText, [string]$detailText, $opts) {
 $hk = Get-VendorHotkeyMeta $sysInfo
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $titleText) -ForegroundColor Yellow
 if ($detailText) {
  Write-Host (" - " + $detailText) -ForegroundColor White
 }
 Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : {0} \uD6C4 [{1}] \uC800\uC7A5\u00B7\uC7AC\uC2DC\uC791 (\uBD80\uD2B8 \uBA54\uB274: [{2}])"), $hk.BiosShortAction, $hk.BiosSaveKey, $hk.BootMenuKey)) -ForegroundColor Gray

 if ($opts.DryRun) {
  Write-Host "[DRY-RUN] Action=BIOS_SETUP | Command: shutdown.exe /r /fw /f /t 0" -ForegroundColor Magenta
  return 0
 }

 if (-not (Invoke-CountdownBeforeReboot $opts.DelaySeconds)) {
  Wait-ExitPauseIfNeeded $opts
  return 2
 }

 Remove-StaleToolFirmwareEntries
 Write-Host (U "BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 $fwRes = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwRes.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uB294 \uC790\uB3D9 BIOS \uC9C4\uC785(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + [string]::Format((U "\uC7AC\uC2DC\uC791 \uC9C1\uD6C4 BIOS \uD0A4 [{0}] \uB610\uB294 \uBD80\uD2B8 \uBA54\uB274 \uD0A4 [{1}]\uB97C \uC5F0\uD0C0\uD574 \uC9C1\uC811 \uC9C4\uC785\uD558\uC138\uC694."), $hk.BiosSetupKey, $hk.BootMenuKey)) -ForegroundColor Yellow
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Invoke-BootMenuRebootWithNotice($sysInfo, $decision, $opts) {
 $hk = Get-VendorHotkeyMeta $sysInfo
 $useBootMenu = ($decision.Action -eq "BOOT_MENU")
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $decision.Title) -ForegroundColor Yellow
 if ($decision.Detail) {
  Write-Host (" - " + $decision.Detail) -ForegroundColor White
 }
 if ($useBootMenu) {
  Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : \uC9C4\uC785 \uD6C4 [\uC7A5\uCE58 \uC0AC\uC6A9]\uC5D0\uC11C USB \uC120\uD0DD (\uBA54\uC778\uBCF4\uB4DC \uBD80\uD2B8 \uBA54\uB274\uB294 \uC7AC\uC2DC\uC791 \uC9C1\uD6C4 [{0}] \uC5F0\uD0C0)"), $hk.BootMenuKey)) -ForegroundColor Gray
 } else {
  Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : \uBD80\uD305 \uC21C\uC11C \uBCC0\uACBD \uD6C4 [{0}] \uC800\uC7A5\u00B7\uC7AC\uC2DC\uC791 (\uBA54\uC778\uBCF4\uB4DC \uBD80\uD2B8 \uBA54\uB274\uB294 \uC7AC\uC2DC\uC791 \uC9C1\uD6C4 [{1}] \uC5F0\uD0C0)"), $hk.BiosSaveKey, $hk.BootMenuKey)) -ForegroundColor Gray
 }

 if ($opts.DryRun) {
  $cmdLabel = if ($useBootMenu) { "shutdown.exe /r /o /f /t 0" } else { "shutdown.exe /r /fw /f /t 0" }
  Write-Host ("[DRY-RUN] Action=$($decision.Action) | Command: $cmdLabel") -ForegroundColor Magenta
  return 0
 }

 if (-not (Invoke-CountdownBeforeReboot $opts.DelaySeconds)) {
  Wait-ExitPauseIfNeeded $opts
  return 2
 }

 if ($useBootMenu) {
  Write-Host (U "Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
  $bmRes = Invoke-SafeRebootCore "/r /o /f /t 0"
  if ($bmRes.Success) { return 0 }
  Write-Host ((U "[\uC548\uB0B4]") + " " + (U "\uACE0\uAE09 \uBD80\uD305 \uD638\uCD9C\uC774 \uC2E4\uD328\uD558\uC5EC BIOS \uC14B\uC5C5 \uC9C4\uC785\uC73C\uB85C \uC804\uD658\uD569\uB2C8\uB2E4...")) -ForegroundColor Yellow
 } else {
  Write-Host (U "BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 }

 $fwFallback = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwFallback.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uB294 \uC790\uB3D9 BIOS \uC9C4\uC785(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + [string]::Format((U "\uC7AC\uC2DC\uC791 \uC9C1\uD6C4 BIOS \uD0A4 [{0}] \uB610\uB294 \uBD80\uD2B8 \uBA54\uB274 \uD0A4 [{1}]\uB97C \uC5F0\uD0C0\uD574 \uC9C1\uC811 \uC9C4\uC785\uD558\uC138\uC694."), $hk.BiosSetupKey, $hk.BootMenuKey)) -ForegroundColor Yellow
 Wait-ExitPauseIfNeeded $opts
 return 1
}

# Execute Rule 2 with Advanced Boot and BIOS Setup available as fallbacks.
function Get-CliUsbProfileLabel($usb) {
 if (-not $usb.BootMediaProfile) { return "-" }
 if ($usb.BootMediaDetail) { return ($usb.BootMediaProfile + "/" + $usb.BootMediaDetail) }
 return $usb.BootMediaProfile
}

function Invoke-DirectBootSilentOrFallback($sysInfo, $decision, $opts) {
 if ($opts.DryRun) {
  $targetUsb = $decision.TargetUsb
  $plan = Get-DirectUsbBootPlan $sysInfo $targetUsb @($decision.MatchedNvram)
  $method = if ($plan.PreferredNative) {
   "NATIVE_NVRAM_BOOTSEQUENCE (" + $plan.PreferredNative.Identifier + " : " + $plan.PreferredNative.Description + ")"
  } elseif ($targetUsb.BestEfiRelPath) {
   "DIRECT_EFI_REGISTER (" + $targetUsb.BestBootPartDisplay + $targetUsb.BestEfiRelPath + ")"
  } else {
   "DIRECT_EFI_PROBE (" + $targetUsb.BestBootPartDisplay + ")"
  }
  $paths = (@($plan.Method) + @($plan.FallbackMethods) | Where-Object { $_ }) -join " -> "
  Write-Host ("[DRY-RUN] Rule=2 Action=DIRECT_USB_BOOT | Target=Disk $($targetUsb.DiskNumber) ($($targetUsb.DisplayLabel)) | Profile=$(Get-CliUsbProfileLabel $targetUsb) | Path=$paths | Method=$method | Command: shutdown.exe /r /f /t 0") -ForegroundColor Green
  return 0
 }

 $direct = Invoke-OneClickDirectUsbBoot $sysInfo $decision -Reboot
 if (-not $direct.Registered) {
  $failDetail = [string]::Format((U "\uAC10\uC9C0 \uC0AC\uC720 : UEFI NVRAM \uC77C\uD68C\uC131 \uBD80\uD305 \uB4F1\uB85D \uAC80\uC99D\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4: {0}"), $(if ($direct.Error) { $direct.Error } else { "bcdedit error" }))
  if ($direct.UnsafeToReboot) {
   Write-Host $failDetail -ForegroundColor Red
   Wait-ExitPauseIfNeeded $opts
   return 1
  }
  if ($decision.CanBootMenu) {
   return (Invoke-BootMenuRebootWithNotice $sysInfo ([PSCustomObject]@{
    Action = "BOOT_MENU"
    Title = U "USB \uC9C1\uC811 \uBD80\uD305\uC744 \uB4F1\uB85D\uD560 \uC218 \uC5C6\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
    Detail = $failDetail
   }) $opts)
  }
  return (Invoke-BiosSetupRebootWithNotice `
   $sysInfo `
   (U "USB \uC9C1\uC811 \uBD80\uD305\uC774 \uC81C\uD55C\uB41C \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5B4 BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.") `
   $failDetail `
   $opts)
 }

 $rb = $direct.RebootResult
 if ($rb.Success) { return 0 }

 Write-Host ((U "[\uC624\uB958]") + " " + [string]::Format((U "\uC7AC\uBD80\uD305 \uBA85\uB839 \uC2E4\uD589\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4 (ExitCode={0})"), $rb.ExitCode)) -ForegroundColor Red
 if ($rb.Output) { Write-Host (" - " + $rb.Output) -ForegroundColor Yellow }
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Show-CliHelp {
 Write-Host ("OneClick USB Booting Helper v" + $script:ToolVersion + " (" + $script:BuildDate + ")") -ForegroundColor Cyan
 Write-Host "Usage: OneClick_USB_Boot.bat [--status] [--dry-run] [--json] [--target-disk <number>] [--delay <sec>] [--no-pause] [--help]" -ForegroundColor Gray
 Write-Host "  (no args)   Execute automatic USB boot rules (1~4)"
 Write-Host "  --status    Show detected system, BIOS, USB, and rule evaluation without rebooting"
 Write-Host "  --dry-run   Simulate full execution without modifying NVRAM or rebooting"
 Write-Host "  --json      Print a UTF-8 JSON result for --status or --dry-run"
 Write-Host "  --target-disk N  Evaluate only the specified USB disk number"
 Write-Host "  --delay N   Set countdown seconds (0..60, default: 7) before Advanced Boot / BIOS Setup"
 Write-Host "  --no-pause  Skip exit pause and automatic elevation in diagnostic modes"
}

function Show-CliStatus($snap) {
 $s = $snap.SysInfo
 $d = $snap.BiosDiag
 $dec = $snap.Decision
 Write-Host ("=== OneClick USB Boot Status (v" + $script:ToolVersion + ") ===") -ForegroundColor Cyan
 Write-Host ("System      : [" + $s.HintVendor + "] " + $s.ModelName + " (BIOS: " + $s.BiosSetupKey + " / BootMenu: " + $s.BootMenuKey + ")")
 Write-Host ("Boot Mode   : " + $d.BootMode.Mode + " (" + $d.BootMode.Confidence + ") | AdvBootMenu=" + $d.CanBootMenu)
 Write-Host ("Secure Boot : " + $d.SecureBootState + " (" + $d.SecureBootConfidence + ") | USB Boot=" + $d.UsbBootState + " | FastBootWarn=" + $d.FastBootWarn)
 if ($snap.UsbInfo.PhysicalUsbList.Count -eq 0) {
  Write-Host "USB Disks   : (none)" -ForegroundColor Yellow
 } else {
  foreach ($u in $snap.UsbInfo.PhysicalUsbList) {
   $arrivalLabel = switch ($u.ArrivalState) {
    "AtBoot" { U "\uBD80\uD305 \uC2DC \uC5F0\uACB0" }
    "AfterBoot" { U "\uBD80\uD305 \uD6C4 \uC5F0\uACB0" }
    default { U "\uD655\uC778 \uBD88\uAC00" }
   }
   Write-Host ("USB Disk " + $u.DiskNumber + "  : " + $u.DisplayLabel + " [" + $u.SizeGB + "] | Bootable=" + $u.IsBootable + " | UEFI=" + $u.IsUefiBootable + " | Profile=" + (Get-CliUsbProfileLabel $u) + " | MultiBoot=" + $u.IsMultiBoot + " | Arrival=" + $arrivalLabel + " | Parts=" + $u.Partitions)
  }
 }
 Write-Host ("Decision    : Rule " + $dec.Rule + " -> " + $dec.Action + " (" + $dec.ReasonCode + ")") -ForegroundColor Green
 if ($dec.DirectBootPath) {
  $paths = (@($dec.DirectBootPath) + @($dec.DirectBootFallbacks)) -join " -> "
  Write-Host ("Direct Path : " + $paths)
 }
 if ($dec.Title) { Write-Host ("Message     : " + $dec.Title + $(if ($dec.Detail) { " / " + $dec.Detail } else { "" })) }
}

function Start-OneClickUsbMain {
 try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}
 $rawArgs = @(if ($env:ONECLICK_ARG_COUNT) {
  for ($i = 1; $i -le [int]$env:ONECLICK_ARG_COUNT; $i++) { [Environment]::GetEnvironmentVariable("SELF_ARG$i") }
 } else { $env:SELF_ARG1; $env:SELF_ARG2; $env:SELF_ARG3; $env:SELF_ARG4 })
 $opts = Parse-CliOptions $rawArgs

 try {
  if ($opts.Help -and -not $opts.Json) {
   Show-CliHelp
   exit 0
  }

  if ($opts.UnknownArg) {
   if ($opts.Json) {
    ConvertTo-Json -Compress -InputObject @{ ApiVersion = $script:OneClickUsbEngineApiVersion; Error = "INVALID_ARGUMENT"; Argument = $opts.UnknownArg }
    exit 1
   }
   Write-Host ((U "[\uC624\uB958]") + " " + [string]::Format((U "\uC54C \uC218 \uC5C6\uB294 \uC2E4\uD589 \uC635\uC158\uC785\uB2C8\uB2E4: {0}"), $opts.UnknownArg)) -ForegroundColor Red
   Show-CliHelp
   Wait-ExitPauseIfNeeded $opts
   exit 1
  }

  if ([string]$env:SystemDrive -ieq "X:" -and (-not $opts.Status) -and (-not $opts.DryRun)) {
   Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uC774\uBBF8 WinPE(X:) \uBD80\uD305 \uD658\uACBD\uC5D0\uC11C \uC2E4\uD589 \uC911\uC785\uB2C8\uB2E4.")) -ForegroundColor Yellow
   Wait-ExitPauseIfNeeded $opts
   exit 1
  }

  $snap = Get-UsbBootFullSnapshot (-not ($opts.Status -or $opts.DryRun)) $opts.TargetDisk
  if ($opts.Json) {
   $jsonResult = [ordered]@{
    EngineVersion = $script:ToolVersion
    ApiVersion = $script:OneClickUsbEngineApiVersion
    Mode = if ($opts.Status) { "status" } else { "dry-run" }
    Snapshot = $snap
   }
   ConvertTo-Json -InputObject $jsonResult -Depth 10 -Compress
   if (-not $opts.Status -and $snap.Decision.Rule -eq 1) { exit 1 }
   exit 0
  }
  if ($opts.Status) {
   Show-CliStatus $snap
   exit 0
  }

  $dec = $snap.Decision
  if ($opts.DryRun -and $dec.Rule -ne 2) {
   foreach ($usb in $dec.BootDisks) {
    Write-Host ("[DRY-RUN] Disk $($usb.DiskNumber) | Profile=$(Get-CliUsbProfileLabel $usb)")
   }
  }
  switch ($dec.Rule) {
   1 {
    Write-Host ((U "[\uACBD\uACE0]") + " " + $dec.Title) -ForegroundColor Red
    if ($dec.Detail) { Write-Host (" - " + $dec.Detail) -ForegroundColor Yellow }
    if (-not $opts.DryRun) { Wait-ExitPauseIfNeeded $opts }
    exit 1
   }
   2 {
    $rc2 = Invoke-DirectBootSilentOrFallback $snap.SysInfo $dec $opts
    exit $rc2
   }
   3 {
    $rc3 = Invoke-BootMenuRebootWithNotice $snap.SysInfo $dec $opts
    exit $rc3
   }
   4 {
    $rc4 = Invoke-BiosSetupRebootWithNotice $snap.SysInfo $dec.Title $dec.Detail $opts
    exit $rc4
   }
  }
 } catch {
  if ($opts.Json) {
   ConvertTo-Json -Compress -InputObject @{ ApiVersion = $script:OneClickUsbEngineApiVersion; Error = $_.Exception.Message }
   exit 1
  }
  Write-Host ((U "[\uC624\uB958]") + " " + $_.Exception.Message) -ForegroundColor Red
  Wait-ExitPauseIfNeeded $opts
  exit 1
 }
}

if (-not $env:ONECLICK_USB_TEST_MODE) {
 Start-OneClickUsbMain
}
