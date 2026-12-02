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
