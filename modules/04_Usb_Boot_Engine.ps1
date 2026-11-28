# ==============================================================================
# Module 04: Physical USB Inspection, Multi-Boot Detection, 4-Rule Decision
#            Engine & CLI Execution Entrypoint
# ==============================================================================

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
  $skipEfiLeafRe = "^(?i)(memtest.*|mokmanager|mmx64|mmia32|mmaa64|fbx64|fbia32|fbaa64|fallback|shell.*|ntfs_.*)\.efi$"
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
 $skipLeafRe = "^(?i)(memtest.*|mokmanager|mmx64|mmia32|mmaa64|fbx64|fbia32|fbaa64|fallback|shell.*|ntfs_.*)\.efi$"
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
# (Note: bare install.wim without boot.wim is NOT a standalone bootable partition in split FAT32+NTFS setups!)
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

# Check if partition root holds Legacy/MBR-only boot files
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

# Check for dedicated multi-boot manager directory markers on a partition root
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

# Check whether an .efi binary is signed by a Microsoft / UEFI CA trusted certificate for Secure Boot
# Returns: "SignedWindowsPca", "SignedUefiCa", "Unsigned", or "Unknown"
function Get-EfiSecureBootSignStatus([string]$fullEfiFilePath) {
 if ([string]::IsNullOrWhiteSpace($fullEfiFilePath)) { return "Unknown" }
 try {
  if (-not [System.IO.File]::Exists($fullEfiFilePath)) { return "Unknown" }
  $sig = Get-AuthenticodeSignature -LiteralPath $fullEfiFilePath -ErrorAction Stop
  if (-not $sig -or $sig.Status -eq "NotSigned" -or $null -eq $sig.SignerCertificate) {
   return "Unsigned"
  }
  $subj = [string]$sig.SignerCertificate.Subject
  $iss  = [string]$sig.SignerCertificate.Issuer
  if ($iss -match "(?i)Microsoft\s+Windows\s+Production\s+PCA" -or ($sig.Status -eq "Valid" -and $subj -match "(?i)CN=Microsoft\s+Windows\b")) {
   return "SignedWindowsPca"
  }
  if ($sig.Status -eq "Valid" -or $subj -match "(?i)Microsoft" -or $iss -match "(?i)Microsoft") {
   return "SignedUefiCa"
  }
  return "Unsigned"
 } catch {
  return "Unknown"
 }
}

# Verify both the boot .efi binary and (when Rufus UEFI:NTFS shim) the active payload filesystem driver .efi
function Get-PartitionEfiSignStatus([string]$rootPath, [string]$efiRelPath, [bool]$isRufusShim, [string]$payloadFs = "NTFS") {
 if ([string]::IsNullOrWhiteSpace($rootPath) -or [string]::IsNullOrWhiteSpace($efiRelPath)) { return "Unknown" }
 $r = $rootPath.TrimEnd('\')
 $mainSign = Get-EfiSecureBootSignStatus ($r + $efiRelPath)
 if ($mainSign -eq "Unsigned" -or $mainSign -eq "Unknown") { return $mainSign }
 if ($isRufusShim) {
  $drvRel = if ($payloadFs -match "^(?i)exFAT$") { "\EFI\Rufus\exfat_x64.efi" } else { "\EFI\Rufus\ntfs_x64.efi" }
  $drvFull = $r + $drvRel
  if ([System.IO.File]::Exists($drvFull)) {
   $drvStatus = Get-EfiSecureBootSignStatus $drvFull
   if ($drvStatus -eq "Unsigned") { return "Unsigned" }
   if ($drvStatus -eq "SignedUefiCa") { $mainSign = "SignedUefiCa" }
  }
 }
 return $mainSign
}

function Get-PhysicalUsbInfo([array]$usbDisks, [array]$internalDisks = @(), [bool]$probeHiddenCandidates = $true) {
 $rawUsbItems = @()
 $usbDrivePatterns = @()
 $usbStrictModelPatterns = @()
 $usbPartPatterns = @()
 $anyEfiReadyUsb = $false
 $anyDirectBootUsb = $false
 $anyVentoy = $false
 $anyUefiNtfs = $false
 $selfLoc = if (Get-Command Get-SelfHostLocationInfo -ErrorAction SilentlyContinue) { Get-SelfHostLocationInfo } else { [PSCustomObject]@{ DiskNumber = -1; DriveLetter = "" } }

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
 $hasStorage = Test-StorageCmdletsAvailable

 foreach ($disk in $usbDisks) {
  $dNum = [int]$disk.Number
  $sizeGB = [math]::Round($disk.Size / 1GB, 1)
  $hasMockParts = ($null -ne $disk.PSObject.Properties["MockPartitions"] -and $null -ne $disk.MockPartitions)
  $parts = if ($hasMockParts) { @($disk.MockPartitions | Sort-Object PartitionNumber) } elseif ($hasStorage) { @(Get-Partition -DiskNumber $dNum -ErrorAction SilentlyContinue | Sort-Object PartitionNumber) } else { @() }
  $drvLetters = @()
  $mountedLettersOnly = @()
  $diskDevPatterns = @()
  $candidateHiddenParts = New-Object System.Collections.ArrayList

  $hasLegacyBoot = $false
  $diskIsVentoy = $false
  $diskIsUefiNtfs = $false
  $isSelfUsb = (($null -ne $disk.PSObject.Properties["IsSelfHostUsb"] -and [bool]$disk.IsSelfHostUsb) -or ($selfLoc.DiskNumber -ge 0 -and $dNum -eq $selfLoc.DiskNumber))
  $peLabel = ""

  $partStates = @{}
  $efiVendorLoaders = New-Object System.Collections.ArrayList
  $multiBootManagers = New-Object System.Collections.ArrayList

  $bestScore = -1
  $bestPartNum = 0
  $bestBootDev = ""
  $bestBootNtDev = ""
  $bestPartPatterns = @()
  $bestEfiPath = ""
  $bestSignStatus = "Unknown"
  $bestShimRoot = ""
  $bestPartDisplay = ""
  $bestFallbackScore = -1
  $fallbackBootDev = ""
  $fallbackBootNtDev = ""
  $fallbackEfiPath = ""
  $fallbackFs = ""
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
   if ($p.GptType -eq $gptMsrGuid -or [int64]$p.Size -le 0) { continue }

   $pNum = [int]$p.PartitionNumber
   $pLtr = if ($p.DriveLetter -and ([string]$p.DriveLetter).Trim([char]0).Trim() -match '^([A-Za-z])$') { $matches[1].ToUpper() } else { "" }
   if ($pLtr -and $selfLoc.DriveLetter -and $pLtr -eq $selfLoc.DriveLetter) { $isSelfUsb = $true }

   $partDevPats = @(Get-PartitionDevicePatterns $p)
   $usbDrivePatterns += $partDevPats
   $diskDevPatterns += $partDevPats
   $usbPartPatterns += "(?:Partition|Part)\s+$pNum\b"

   $vol = if ($hasMockParts) { $null } else { Get-Volume -Partition $p -ErrorAction SilentlyContinue }
   $fs = if ($p.PSObject.Properties["MockFileSystem"] -and $p.MockFileSystem) { [string]$p.MockFileSystem } elseif ($vol -and $vol.FileSystem) { [string]$vol.FileSystem } else { "" }
   $volLabel = if ($p.PSObject.Properties["MockLabel"] -and $p.MockLabel) { ([string]$p.MockLabel).Trim() } elseif ($vol -and $vol.FileSystemLabel) { ([string]$vol.FileSystemLabel).Trim() } else { "" }

   $volGuidPath = ""
   $ntVolDev = if ($p.PSObject.Properties["MockNtDevice"] -and $p.MockNtDevice) { [string]$p.MockNtDevice } else { "" }
   if ($pLtr -and -not $ntVolDev -and -not $hasMockParts) {
    $ntFromL = Resolve-DosDeviceTarget "$($pLtr):"
    if ($ntFromL) { $ntVolDev = "partition=" + $ntFromL }
   }
   if ($p.AccessPaths) {
    foreach ($ap in @($p.AccessPaths)) {
     $apStr = ([string]$ap).Trim()
     if ($apStr -match '^\\\\\?\\(Volume\{[^\}]+\})\\?$') {
      $volGuidPath = $apStr.TrimEnd('\') + "\"
      if (-not $ntVolDev -and -not $hasMockParts) {
       $ntResolved = Resolve-DosDeviceTarget $matches[1]
       if ($ntResolved) { $ntVolDev = "partition=" + $ntResolved }
      }
      break
     }
    }
   }
   if ($ntVolDev) {
    $usbDrivePatterns += $ntVolDev
    $diskDevPatterns += $ntVolDev
    if ($partDevPats -notcontains $ntVolDev) { $partDevPats += $ntVolDev }
   }

   if ($pLtr -and -not $volLabel -and -not $hasMockParts) {
    try {
     $di = New-Object System.IO.DriveInfo ($pLtr)
     if ($di.IsReady -and $di.VolumeLabel) { $volLabel = $di.VolumeLabel.Trim() }
     if ($di.IsReady -and -not $fs -and $di.DriveFormat) { $fs = $di.DriveFormat }
    } catch {}
   }
   if (-not $fs -and -not $pLtr -and -not $hasMockParts -and $p.PSObject.Properties["Offset"] -and $null -ne $p.Offset) {
    $fs = Get-RawPartitionFsHint $dNum ([int64]$p.Offset)
   }

   $isPartVentoy = ($volLabel -match "(?i)^(VTOYEFI|VENTOY)$")
   $isPartRufusShim = ($volLabel -match "(?i)^UEFI_NTFS$")
   $isEfiGpt = ($p.GptType -eq $gptEfiGuid)
   $isRecovGpt = ($p.GptType -eq $gptRecoveryGuid)
   $isEfiMbr = ($null -ne $p.MbrType -and ($mbrEfiFatTypes -contains [int]$p.MbrType))
   $isStrictEspType = $isEfiGpt -or ($null -ne $p.MbrType -and [int]$p.MbrType -eq 239)
   $isTrueFatFs = ($fs -match "^(?i)(FAT|FAT12|FAT16|FAT32)$")
   $isBootLabel = ($volLabel -match "(?i)^(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|ESD-USB|ESD-ISO|HBCD_PE|EFI|BOOT)$")

   $probeRoot = if ($p.PSObject.Properties["MockProbeRoot"] -and $p.MockProbeRoot) { [string]$p.MockProbeRoot } elseif ($pLtr -and -not $hasMockParts) { "$($pLtr):\" } elseif ($volGuidPath -and -not $hasMockParts) { $volGuidPath } else { "" }
   $efiRelPath = if ($probeRoot) { Find-BestEfiBinaryOnRoot $probeRoot } else { "" }
   $hasOsPayload = if ($probeRoot) { Test-BootableOsPayloadOnRoot $probeRoot } else { $false }
   $hasLegFiles = if ($probeRoot) { Test-LegacyBootOnRoot $probeRoot } else { $false }
   $mgrTag = if ($probeRoot) { Get-MultiBootManagerTagOnRoot $probeRoot } else { "" }
   if ($mgrTag) { [void]$multiBootManagers.Add($mgrTag) }

   if ($probeRoot) {
    $rClean = $probeRoot.TrimEnd('\')
    if ([System.IO.File]::Exists(($rClean + "\ventoy\ventoy.json")) -or [System.IO.File]::Exists(($rClean + "\ventoy.dat")) -or [System.IO.Directory]::Exists(($rClean + "\EFI\Ventoy"))) {
     $isPartVentoy = $true
    }
    if ([System.IO.File]::Exists(($rClean + "\EFI\Rufus\ntfs_x64.efi")) -or [System.IO.Directory]::Exists(($rClean + "\EFI\Rufus"))) {
     $isPartRufusShim = $true
    }
    foreach ($vl in @(Get-DistinctEfiVendorLoadersOnRoot $probeRoot)) {
     [void]$efiVendorLoaders.Add($vl)
    }
   }

   if ($isPartVentoy) { $diskIsVentoy = $true; $anyVentoy = $true }
   if ($isPartRufusShim) { $diskIsUefiNtfs = $true; $anyUefiNtfs = $true }
   if ($hasLegFiles) { $hasLegacyBoot = $true }

   if (-not $peLabel -and $volLabel -and ($hasOsPayload -or $volLabel -match "(?i)PE|WIN|BOOT|ESD|VENTOY") -and $volLabel -notmatch "^(?i)(UEFI_NTFS|EFI|VTOYEFI|Driver|Data|New Volume)$") {
    $peLabel = $volLabel
   }

   # Unprobed hidden partition candidate (no drive letter and Volume{GUID} could not be read directly)
   $isUnprobedHidden = (-not $probeRoot) -and (-not $pLtr) -and (
    $isEfiGpt -or $isRecovGpt -or $isEfiMbr -or $isTrueFatFs -or $isBootLabel -or
    ($parts.Count -ge 2 -and [int64]$p.Size -ge 512KB -and [int64]$p.Size -le 16GB)
   )
   if ($isUnprobedHidden) {
    [void]$candidateHiddenParts.Add($pNum)
   }

   $partHasConfirmedUefi = ([bool]$efiRelPath) -or ($isUnprobedHidden -and ($isStrictEspType -or $volLabel -match "(?i)^(VTOYEFI|UEFI_NTFS|EFI)$"))
   $partIsFat = ($isTrueFatFs -or $isStrictEspType -or $isPartRufusShim -or ($volLabel -ieq "VTOYEFI"))
   $partSign = if ($probeRoot -and $efiRelPath) { Get-PartitionEfiSignStatus $probeRoot $efiRelPath $isPartRufusShim "NTFS" } else { "Unknown" }

   $partStates[$pNum] = [PSCustomObject]@{
    Size = [int64]$p.Size
    HasUefi = [bool]$partHasConfirmedUefi
    IsFat = [bool]$partIsFat
    IsRufusShim = [bool]$isPartRufusShim
    HasPayload = [bool]$hasOsPayload
   }

   # Score this partition as the UEFI Direct Boot target:
   # Dedicated FAT EFI (115) > General FAT EFI (105) > Unprobed Hidden FAT/GPT-ESP (90) > Mounted NTFS/exFAT EFI (75) > Other Unprobed Hidden (45)
   $partScore = -1
   $prefDev = if ($pLtr) { "partition=$($pLtr):" } elseif ($ntVolDev) { $ntVolDev } else { "" }
   if ($efiRelPath) {
    if ($isTrueFatFs) {
     $partScore = 105
     if ($isEfiGpt -or [int64]$p.Size -le 4GB -or $volLabel -match "(?i)^(UEFI_NTFS|VTOYEFI|EFI|BOOT|SYSTEM)$") { $partScore = 115 }
    } else {
     $partScore = if ($hasOsPayload) { 78 } else { 72 }
     if ($prefDev -and $partScore -gt $bestFallbackScore) {
      $bestFallbackScore = $partScore
      $fallbackBootDev = $prefDev
      $fallbackBootNtDev = $ntVolDev
      $fallbackEfiPath = $efiRelPath
      $fallbackFs = $fs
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
    $bestBootDev = $prefDev
    $bestBootNtDev = $ntVolDev
    $bestPartPatterns = $partDevPats
    $bestEfiPath = $efiRelPath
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

  $initialHasFatEfi = (@($partStates.Values | Where-Object { $_.HasUefi -and $_.IsFat }).Count -gt 0) -and [bool]$bestEfiPath

  # Probe unmounted hidden candidate partitions when EFI binary or FAT ESP has not yet been confirmed
  if ($probeHiddenCandidates -and (-not $hasMockParts) -and $candidateHiddenParts.Count -gt 0 -and (-not $initialHasFatEfi)) {
   foreach ($hpNum in @($candidateHiddenParts)) {
    $probeInfo = Invoke-WithEspMount $dNum ([int]$hpNum) "" {
     param($drv)
     $rRoot = "$($drv):\"
     $fEfi = Find-BestEfiBinaryOnRoot $rRoot
     $fPay = Test-BootableOsPayloadOnRoot $rRoot
     $fLeg = Test-LegacyBootOnRoot $rRoot
     $fMgr = Get-MultiBootManagerTagOnRoot $rRoot
     $fVens = @(Get-DistinctEfiVendorLoadersOnRoot $rRoot)
     $fVty = ([System.IO.File]::Exists(($rRoot + "ventoy\ventoy.json")) -or [System.IO.File]::Exists(($rRoot + "ventoy.dat")) -or [System.IO.Directory]::Exists(($rRoot + "EFI\Ventoy")))
     $fRuf = ([System.IO.File]::Exists(($rRoot + "EFI\Rufus\ntfs_x64.efi")) -or [System.IO.Directory]::Exists(($rRoot + "EFI\Rufus")))
     $fFs = ""
     try {
      $hDi = New-Object System.IO.DriveInfo ($drv)
      if ($hDi.IsReady) { $fFs = [string]$hDi.DriveFormat }
     } catch {}
     $fSign = if ($fEfi) { Get-PartitionEfiSignStatus $rRoot $fEfi $fRuf $(if ($fallbackFs) { $fallbackFs } else { "NTFS" }) } else { "Unknown" }
     return [PSCustomObject]@{
      EfiRelPath = $fEfi
      HasPayload = $fPay
      HasLegacy = $fLeg
      MgrTag = $fMgr
      Vendors = $fVens
      IsVentoy = $fVty
      IsRufusShim = $fRuf
      FileSystem = $fFs
      SignStatus = $fSign
     }
    }
    if ($probeInfo -and $probeInfo -ne "MOUNT_FAIL") {
     if ($probeInfo.MgrTag) { [void]$multiBootManagers.Add($probeInfo.MgrTag) }
     foreach ($pv in @($probeInfo.Vendors)) { [void]$efiVendorLoaders.Add($pv) }
     if ($probeInfo.IsVentoy) { $diskIsVentoy = $true; $anyVentoy = $true }
     if ($probeInfo.IsRufusShim) { $diskIsUefiNtfs = $true; $anyUefiNtfs = $true }
     if ($probeInfo.HasLegacy) { $hasLegacyBoot = $true }
     $isHiddenFat = ($probeInfo.FileSystem -match "^(?i)(FAT|FAT12|FAT16|FAT32)$") -or $probeInfo.IsRufusShim -or $probeInfo.IsVentoy
     if ($partStates.ContainsKey([int]$hpNum)) {
      $stObj = $partStates[[int]$hpNum]
      $stObj.HasUefi = [bool]$probeInfo.EfiRelPath
      $stObj.IsFat = [bool]$isHiddenFat
      $stObj.IsRufusShim = [bool]$probeInfo.IsRufusShim
      $stObj.HasPayload = ($stObj.HasPayload -or [bool]$probeInfo.HasPayload)
     }
     if ($probeInfo.EfiRelPath -and ((-not $bestEfiPath) -or $isHiddenFat)) {
      $bestPartNum = [int]$hpNum
      $bestBootDev = ""
      $bestBootNtDev = ""
      $hpObj = $parts | Where-Object { [int]$_.PartitionNumber -eq [int]$hpNum } | Select-Object -First 1
      $bestPartPatterns = if ($hpObj) { @(Get-PartitionDevicePatterns $hpObj) } else { @() }
      $bestEfiPath = $probeInfo.EfiRelPath
      $bestSignStatus = $probeInfo.SignStatus
      $bestShimRoot = ""
      $bestPartDisplay = "Partition $hpNum"
     }
    }
   }
  }

  # Aggregate deduplicated per-partition boot flags (never double-counts hidden partitions!)
  $hasUefiBoot = $false
  $hasFatBootPart = $false
  $diskHasOsPayload = $false
  $nonShimEfiPartCount = 0
  $dedicatedFatEspOnlyCount = 0
  $bootPayloadPartCount = 0
  foreach ($psVal in $partStates.Values) {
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

  # Re-verify Rufus shim driver against actual payload filesystem (NTFS -> ntfs_x64.efi, exFAT -> exfat_x64.efi)
  if ($bestShimRoot -and $bestEfiPath -and $fallbackFs) {
   $bestSignStatus = Get-PartitionEfiSignStatus $bestShimRoot $bestEfiPath $true $fallbackFs
  }
  $secSignStatus = $bestSignStatus
  if ($diskIsUefiNtfs -and $fallbackSignStatus -eq "Unsigned") {
   $secSignStatus = "Unsigned"
  }

  # Determine Multi-Boot on this single physical USB:
  # 1) Dedicated multi-boot manager detected (rEFInd, Clover, OpenCore, YUMI, Easy2Boot, WinSetupFromUSB, AIO Boot, SARDU)
  # 2) 2+ distinct OS vendor folders under \EFI (e.g., Microsoft + ubuntu, excluding BOOT & Rufus)
  # 3) 2+ standalone OS/WinPE bootable payload partitions on the same disk
  # 4) 2+ non-shim UEFI boot partitions (EXCEPT when 1 dedicated FAT ESP pairs with 1 OS payload partition, e.g. PhoenixPE/DISM++)
  $uniqMgrs = @($multiBootManagers | Select-Object -Unique)
  $uniqVendors = @($efiVendorLoaders | Select-Object -Unique)
  $isSingleEspPlusSinglePayloadPair = ($nonShimEfiPartCount -eq 2 -and $dedicatedFatEspOnlyCount -eq 1 -and $bootPayloadPartCount -eq 1)

  $isMultiBoot = $false
  $multiBootReason = ""
  if ($uniqMgrs.Count -gt 0) {
   $isMultiBoot = $true
   $multiBootReason = [string]::Format((U "\uBA40\uD2F0 \uBD80\uD305 \uB9E4\uB2C8\uC800 \uAD6C\uC870 \uAC10\uC9C0 ({0})"), ($uniqMgrs -join ", "))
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

  $isBootable = ($hasUefiBoot -or $hasLegacyBoot -or $diskHasOsPayload -or $diskIsVentoy)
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
   IsBootable = $isBootable
   IsUefiBootable = $hasUefiBoot
   IsLegacyBootable = $hasLegacyBoot
   HasFatBootPartition = $hasFatBootPart
   IsEfiReady = $hasUefiBoot
   CanDirectEfiBoot = $canDirectBoot
   IsMultiBoot = $isMultiBoot
   MultiBootReason = $multiBootReason
   SecureBootSignStatus = $secSignStatus
   BestBootPartNum = $bestPartNum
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

# Register a clean 1-time UEFI firmware boot entry (Boot#### + BootNext) directly from a physical USB's EFI partition
function Invoke-DirectUsbEfiBootSetup($usbDiskItem, [bool]$allowNonFatFallback = $true) {
 if (-not $usbDiskItem) {
  return [PSCustomObject]@{ Success = $false; Guid = ""; Device = ""; Path = ""; Error = "NO_USB_ITEM" }
 }
 $diskNum = [int]$usbDiskItem.DiskNumber
 $targetDev = if ($usbDiskItem.PSObject.Properties["BestBootDevice"]) { [string]$usbDiskItem.BestBootDevice } else { "" }
 $targetNtDev = if ($usbDiskItem.PSObject.Properties["BestBootNtDevice"]) { [string]$usbDiskItem.BestBootNtDevice } else { "" }
 $targetPath = if ($usbDiskItem.PSObject.Properties["BestEfiRelPath"]) { [string]$usbDiskItem.BestEfiRelPath } else { "" }

 $registerBcd = {
  param([string]$devTok, [string]$altDevTok, [string]$efiPath)
  $entryLabel = $script:FirmwareEntryLabel
  try {
   $curFw = Invoke-NativeOem "bcdedit.exe" "/enum firmware"
   $parsedFw = @(Parse-BcdFirmwareLines $curFw.Lines)
   foreach ($fe in $parsedFw) {
    if ($fe.Identifier -match '^\{[0-9a-fA-F-]{36}\}$' -and [string]$fe.Description -eq $entryLabel) {
     $delTry = Invoke-NativeOem "bcdedit.exe" ("/delete " + $fe.Identifier)
     if ($delTry.ExitCode -ne 0) { $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $fe.Identifier + " /f") }
    }
   }
  } catch {}

  $crRes = Invoke-NativeOem "bcdedit.exe" ('/create /d "' + $entryLabel + '" /application firmware')
  $newGuid = ""
  foreach ($ln in $crRes.Lines) {
   if ([string]$ln -match '(\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\})') {
    $newGuid = $matches[1]
    break
   }
  }
  if ($crRes.ExitCode -ne 0 -or -not $newGuid) {
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $devTok; Path = $efiPath; Error = ("bcdedit /create: " + ($crRes.Lines -join " ")) }
  }

  $usedDev = $devTok
  $devRes = Invoke-NativeOem "bcdedit.exe" ("/set " + $newGuid + " device " + $devTok)
  if ($devRes.ExitCode -ne 0 -and $altDevTok -and $altDevTok -ne $devTok) {
   $usedDev = $altDevTok
   $devRes = Invoke-NativeOem "bcdedit.exe" ("/set " + $newGuid + " device " + $altDevTok)
  }
  if ($devRes.ExitCode -ne 0) {
   $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $newGuid)
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; Error = ("bcdedit /set device: " + ($devRes.Lines -join " ")) }
  }

  $pathRes = Invoke-NativeOem "bcdedit.exe" ('/set ' + $newGuid + ' path "' + $efiPath + '"')
  if ($pathRes.ExitCode -ne 0) {
   $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $newGuid)
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; Error = ("bcdedit /set path: " + ($pathRes.Lines -join " ")) }
  }

  $seqRes = Invoke-NativeOem "bcdedit.exe" ("/set {fwbootmgr} bootsequence " + $newGuid)
  if ($seqRes.ExitCode -ne 0) {
   $null = Invoke-NativeOem "bcdedit.exe" ("/delete " + $newGuid)
   return [PSCustomObject]@{ Success = $false; Guid = ""; Device = $usedDev; Path = $efiPath; Error = ("bcdedit bootsequence: " + ($seqRes.Lines -join " ")) }
  }

  return [PSCustomObject]@{ Success = $true; Guid = $newGuid; Device = $usedDev; Path = $efiPath; Error = "" }
 }

 $lastErr = U "USB \uB0B4\uC5D0\uC11C UEFI \uBD80\uD305 \uD30C\uC77C(.efi)\uC744 \uCC3E\uC9C0 \uBABB\uD588\uC2B5\uB2C8\uB2E4."
 if ($targetDev -and $targetPath) {
  $primaryRes = (& $registerBcd $targetDev $targetNtDev $targetPath)
  if ($primaryRes.Success) { return $primaryRes }
  if ($primaryRes.Error) { $lastErr = $primaryRes.Error }
 }

 $partsToProbe = New-Object System.Collections.ArrayList
 if (-not $targetDev) {
  if ($usbDiskItem.PSObject.Properties["BestBootPartNum"] -and [int]$usbDiskItem.BestBootPartNum -gt 0) {
   [void]$partsToProbe.Add([int]$usbDiskItem.BestBootPartNum)
  }
  if ($usbDiskItem.PSObject.Properties["CandidatePartNums"] -and $usbDiskItem.CandidatePartNums) {
   foreach ($cpn in @($usbDiskItem.CandidatePartNums)) {
    if ([int]$cpn -gt 0 -and -not $partsToProbe.Contains([int]$cpn)) { [void]$partsToProbe.Add([int]$cpn) }
   }
  }
  if ($partsToProbe.Count -eq 0 -and (Test-StorageCmdletsAvailable)) {
   foreach ($up in @(Get-Partition -DiskNumber $diskNum -ErrorAction SilentlyContinue | Where-Object { -not $_.DriveLetter -and [int64]$_.Size -gt 0 })) {
    [void]$partsToProbe.Add([int]$up.PartitionNumber)
   }
  }
 }

 foreach ($pNum in $partsToProbe) {
  $mntRes = Invoke-WithEspMount $diskNum $pNum "" {
   param($drv)
   $foundEfi = Find-BestEfiBinaryOnRoot "$($drv):\"
   if (-not $foundEfi) { return $null }
   $ntD = Resolve-DosDeviceTarget "$($drv):"
   $altD = if ($ntD) { "partition=" + $ntD } else { "" }
   return (& $registerBcd "partition=$($drv):" $altD $foundEfi)
  }
  if ($mntRes -and $mntRes -ne "MOUNT_FAIL") {
   if ($mntRes.Success) { return $mntRes }
   if ($mntRes.Error) { $lastErr = $mntRes.Error }
  }
 }

 $fbDev = if ($usbDiskItem.PSObject.Properties["FallbackBootDevice"]) { [string]$usbDiskItem.FallbackBootDevice } else { "" }
 $fbNtDev = if ($usbDiskItem.PSObject.Properties["FallbackBootNtDevice"]) { [string]$usbDiskItem.FallbackBootNtDevice } else { "" }
 $fbPath = if ($usbDiskItem.PSObject.Properties["FallbackEfiRelPath"]) { [string]$usbDiskItem.FallbackEfiRelPath } else { "" }
 if ($allowNonFatFallback -and $fbDev -and $fbPath) {
  return (& $registerBcd $fbDev $fbNtDev $fbPath)
 }

 return [PSCustomObject]@{ Success = $false; Guid = ""; Device = ""; Path = ""; Error = $lastErr }
}

# Pure 4-Rule Decision Engine (100% unit-testable without side effects!)
function Resolve-UsbBootDecision($sysInfo, $diag, $usbInfo, [array]$matchedEntries, [int]$rawUsbDiskCount = 0) {
 $allUsbs = if ($usbInfo -and $usbInfo.PhysicalUsbList) { @($usbInfo.PhysicalUsbList) } else { @() }
 $bootableUsbs = @($allUsbs | Where-Object { $_.IsBootable })

 # Also treat a single physical USB as bootable if an exact (Tier 1/2/3) UEFI NVRAM entry matched it!
 if ($bootableUsbs.Count -eq 0 -and $allUsbs.Count -eq 1 -and $matchedEntries -and ($matchedEntries | Where-Object { $_.IsExact }).Count -gt 0) {
  $allUsbs[0].IsBootable = $true
  $allUsbs[0].IsUefiBootable = $true
  $bootableUsbs = @($allUsbs[0])
 }

 # Check if 2+ distinct exact NVRAM entries match a single physical USB (and it is NOT a Rufus UEFI:NTFS shim+payload pair)
 if ($bootableUsbs.Count -eq 1 -and (-not $bootableUsbs[0].IsMultiBoot) -and (-not $bootableUsbs[0].IsUefiNtfs)) {
  $exactMatches = @($matchedEntries | Where-Object { $_.IsExact })
  if ($exactMatches.Count -ge 2) {
   # Distinguish genuinely different partitions/paths on the same USB vs duplicate firmware aliases of the exact same device+path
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
    $bootableUsbs[0].MultiBootReason = [string]::Format((U "\uB2E8\uC77C USB\uC5D0 \uB9E4\uCE6D\uB41C \uB2E4\uC911 UEFI \uBD80\uD305 \uD56D\uBAA9 \uAC10\uC9C0 ({0}\uAC1C)"), $distinctTargets.Count)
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
 # RULE 3: 2+ bootable USB disks OR 1 USB with Multi-Boot -> Boot Menu (or BIOS Setup fallback)
 # ------------------------------------------------------------------
 if ($bootableUsbs.Count -ge 2 -or [bool]$bootableUsbs[0].IsMultiBoot) {
  $canBootMenu = ($null -ne $diag -and [bool]$diag.CanBootMenu)
  $act = if ($canBootMenu) { "BOOT_MENU" } else { "BIOS_SETUP" }
  if ($bootableUsbs.Count -ge 2) {
   $rCode = "MULTIPLE_USB_DISKS"
   $ttl = [string]::Format((U "\uBD80\uD305 \uAC00\uB2A5\uD55C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uAC00 {0}\uAC1C \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4."), $bootableUsbs.Count)
   $det = ($bootableUsbs | ForEach-Object { "Disk $($_.DiskNumber): $($_.DisplayLabel) [$($_.SizeGB)]" }) -join " / "
  } else {
   $rCode = "SINGLE_USB_MULTIBOOT"
   $ttl = U "\uC5F0\uACB0\uB41C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uC5D0\uC11C \uBA40\uD2F0 \uBD80\uD305 \uAD6C\uC131\uC774 \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4."
   $det = [string]::Format((U "\uAC10\uC9C0 \uC0AC\uC720: {0}"), $bootableUsbs[0].MultiBootReason)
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
 # Single non-multiboot bootable USB: Check Rule 4 (Direct boot hard/blocked) vs Rule 2 (Immediate Direct Boot)
 # ------------------------------------------------------------------
 $targetUsb = $bootableUsbs[0]
 $hardReasonCode = ""
 $hardReasonMsg = ""

 if (-not $diag.BootMode.IsUefi) {
  $hardReasonCode = "LEGACY_OS_MODE"
  $hardReasonMsg = U "\uD604\uC7AC Windows\uAC00 UEFI\uAC00 \uC544\uB2CC Legacy(MBR) \uBAA8\uB4DC\uB85C \uBD80\uD305\uB418\uC5B4 \uC788\uC2B5\uB2C8\uB2E4."
 } elseif ($diag.IsConfirmedBlocked) {
  $hardReasonCode = "BIOS_USB_BLOCKED"
  $hardReasonMsg = U "BIOS \uC124\uC815\uC5D0\uC11C USB \uBD80\uD305 \uB610\uB294 \uC678\uC7A5 USB \uD3EC\uD2B8\uAC00 \uCC28\uB2E8\uB418\uC5B4 \uC788\uC2B5\uB2C8\uB2E4."
 } elseif (-not $targetUsb.IsUefiBootable -and ($matchedEntries.Count -eq 0)) {
  $hardReasonCode = "LEGACY_ONLY_USB"
  $hardReasonMsg = U "\uC5F0\uACB0\uB41C USB\uAC00 UEFI\uB97C \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uB294 Legacy(MBR) \uC804\uC6A9 \uBD80\uD305 \uB514\uC2A4\uD06C\uC785\uB2C8\uB2E4."
 } elseif ($diag.SecureBootState -in @("On","Conflict")) {
  $tpCaBlocked = ($null -ne $diag.PSObject.Properties["ThirdPartyUefiCaDisabled"] -and [bool]$diag.ThirdPartyUefiCaDisabled)
  if ($targetUsb.IsVentoy) {
   $hardReasonCode = "SECUREBOOT_VENTOY"
   $hardReasonMsg = U "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 Ventoy \uC9C1\uC811 \uBD80\uD305\uC774 \uCC28\uB2E8\uB420 \uC218 \uC788\uC2B5\uB2C8\uB2E4."
  } elseif ($targetUsb.SecureBootSignStatus -eq "Unsigned") {
   $hardReasonCode = if ($targetUsb.IsUefiNtfs) { "SECUREBOOT_UEFI_NTFS" } else { "SECUREBOOT_UNSIGNED_EFI" }
   $hardReasonMsg = if ($targetUsb.IsUefiNtfs) {
    U "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uBE44\uC11C\uBA85 UEFI:NTFS \uBD80\uD2B8\uB85C\uB354 \uC2E4\uD589\uC774 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
   } else {
    U "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uC11C\uBA85\uB418\uC9C0 \uC54A\uC740 USB \uBD80\uD2B8\uB85C\uB354 \uC2E4\uD589\uC774 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
   }
  } elseif ($targetUsb.SecureBootSignStatus -eq "SignedUefiCa" -and $tpCaBlocked) {
   $hardReasonCode = "SECUREBOOT_3RDPARTY_CA_OFF"
   $hardReasonMsg = U "BIOS\uC5D0\uC11C Third-Party/Microsoft UEFI CA \uC635\uC158\uC774 \uAEBC\uC838 \uC788\uC5B4 \uC678\uBD80 UEFI \uBD80\uD2B8\uB85C\uB354\uAC00 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
  }
 }

 if (-not $hardReasonCode) {
  $venHint = if ($sysInfo -and $sysInfo.HintVendor) { [string]$sysInfo.HintVendor } else { "" }
  if ($venHint -in @("HP","Dell") -and (-not $targetUsb.HasFatBootPartition) -and ($matchedEntries.Count -eq 0)) {
   $hardReasonCode = "HP_DELL_NO_FAT_ESP"
   $hardReasonMsg = [string]::Format((U "{0} UEFI \uD38C\uC6E8\uC5B4\uB294 FAT32 EFI \uD30C\uD2F0\uC158\uC774 \uC5C6\uB294 \uB2E8\uC77C NTFS/exFAT USB \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4."), $venHint)
  } elseif ((-not $targetUsb.CanDirectEfiBoot) -and ($matchedEntries.Count -eq 0)) {
   $hardReasonCode = "NO_RESOLVABLE_EFI_TARGET"
   $hardReasonMsg = U "USB \uB514\uC2A4\uD06C\uC758 UEFI \uBD80\uD305 \uACBD\uB85C(.efi) \uB610\uB294 NVRAM \uD56D\uBAA9\uC744 \uD2B9\uC815\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4."
  }
 }

 if ($hardReasonCode) {
  return [PSCustomObject]@{
   Rule = 4
   Action = "BIOS_SETUP"
   TargetUsb = $targetUsb
   MatchedNvram = @($matchedEntries)
   ReasonCode = $hardReasonCode
   Title = U "\uC5F0\uACB0\uB41C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uB85C \uC9C1\uC811 \uBD80\uD305\uD558\uAE30 \uC5B4\uB824\uC6B4 \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4."
   Detail = $hardReasonMsg
   BootDisks = $bootableUsbs
  }
 }

 # ------------------------------------------------------------------
 # RULE 2: Exactly 1 bootable single-boot USB & Direct Boot feasible -> Immediate silent Direct Boot
 # ------------------------------------------------------------------
 return [PSCustomObject]@{
  Rule = 2
  Action = "DIRECT_USB_BOOT"
  TargetUsb = $targetUsb
  MatchedNvram = @($matchedEntries)
  ReasonCode = "READY_SINGLE_USB"
  Title = ""
  Detail = ""
  BootDisks = $bootableUsbs
 }
}

# Collect full runtime snapshot for the CLI engine
function Get-UsbBootFullSnapshot([bool]$probeHidden = $true) {
 $sysInfo = Get-SystemInfo
 $bcdRes = Invoke-NativeOem "bcdedit.exe" "/enum firmware"
 $bcdOutput = @($bcdRes.Lines)
 $entries = @(Parse-BcdFirmwareLines $bcdOutput)

 $isWinPE = ([string]$env:SystemDrive -ieq "X:")
 $diskSplit = Get-ClassifiedDisks $isWinPE
 $usbDisks = @($diskSplit.UsbDisks)
 $internalDisks = @($diskSplit.InternalDisks)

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
 $internalDiskNums = @($internalDisks | Select-Object -ExpandProperty Number)
 if ($internalDiskNums.Count -gt 0 -and (Test-StorageCmdletsAvailable)) {
  foreach ($ip in @(Get-Partition -DiskNumber $internalDiskNums -ErrorAction SilentlyContinue)) {
   $internalDrivePatterns += @(Get-PartitionDevicePatterns $ip)
  }
 }

 $usbInfo = Get-PhysicalUsbInfo $usbDisks $internalDisks $probeHidden
 $matchedEntries = @()
 if ($usbDisks.Count -gt 0) {
  $bootOnlyUsbs = @($usbInfo.PhysicalUsbList | Where-Object { $_.IsBootable })
  $matchDrvPats = if ($bootOnlyUsbs.Count -eq 1) { $bootOnlyUsbs[0].DevicePatterns } else { $usbInfo.UsbDrivePatterns }
  $matchModPats = if ($bootOnlyUsbs.Count -eq 1) { $bootOnlyUsbs[0].ModelPatterns } else { $usbInfo.UsbStrictModelPatterns }
  $matchPrtPats = if ($bootOnlyUsbs.Count -eq 1 -and $bootOnlyUsbs[0].PSObject.Properties["PartPatterns"]) { $bootOnlyUsbs[0].PartPatterns } else { $usbInfo.UsbPartPatterns }
  $allowGenericFallback = [bool]$usbInfo.AnyEfiReadyUsb
  $matchedEntries = @(Find-MatchedUsbNvramEntries `
   $entries `
   $internalDrivePatterns `
   $matchDrvPats `
   $matchModPats `
   $matchPrtPats `
   $allowGenericFallback `
   $internalModelPatterns)
 }

 $diag = Get-BiosDiagnostics $sysInfo $usbDisks $entries $matchedEntries.Count
 $decision = Resolve-UsbBootDecision $sysInfo $diag $usbInfo $matchedEntries $usbDisks.Count

 return [PSCustomObject]@{
  SysInfo = $sysInfo
  BiosDiag = $diag
  UsbDisks = $usbDisks
  UsbInfo = $usbInfo
  MatchedEntries = $matchedEntries
  Decision = $decision
 }
}

function Parse-CliOptions([array]$rawArgs) {
 $opts = [PSCustomObject]@{
  DryRun = $false
  Status = $false
  Help = $false
  NoPause = $false
  DelaySeconds = 5
  UnknownArg = ""
 }
 $clean = @($rawArgs | Where-Object { $null -ne $_ -and ([string]$_).Trim() -ne "" } | ForEach-Object { ([string]$_).Trim() })
 for ($i = 0; $i -lt $clean.Count; $i++) {
  $a = $clean[$i]
  if ($a -match "^(?i)(--dry-run|/dry-run|--dryrun|/dryrun|-n)$") { $opts.DryRun = $true }
  elseif ($a -match "^(?i)(--status|/status|-s)$") { $opts.Status = $true }
  elseif ($a -match "^(?i)(--help|/help|-h|/\?)$") { $opts.Help = $true }
  elseif ($a -match "^(?i)(--no-pause|/no-pause|--nopause|/nopause)$") { $opts.NoPause = $true }
  elseif ($a -match "^(?i)(--delay|/delay|-t)$") {
   if (($i + 1) -lt $clean.Count -and $clean[$i + 1] -match "^\d+$") {
    $i++
    $opts.DelaySeconds = [Math]::Min(60, [Math]::Max(0, [int]$clean[$i]))
   } else {
    $opts.UnknownArg = $a
   }
  } elseif ($a -match "^(?i)(?:--delay=|/delay=)(\d+)$") {
   $opts.DelaySeconds = [Math]::Min(60, [Math]::Max(0, [int]$matches[1]))
  } elseif (-not $opts.UnknownArg) {
   $opts.UnknownArg = $a
  }
 }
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

# Interactive countdown: proceeds automatically after $seconds; Enter/Space skips wait, Esc/Q cancels
function Invoke-CountdownBeforeReboot([int]$seconds) {
 if ($seconds -le 0) { return $true }
 for ($rem = $seconds; $rem -ge 1; $rem--) {
  $lineMsg = "  " + [string]::Format((U "\uB0A8\uC740 \uC2DC\uAC04: {0}\uCD08 (Enter: \uC989\uC2DC \uC9C4\uC785 / Esc: \uCDE8\uC18C)"), $rem) + "   "
  try {
   Write-Host ("`r" + $lineMsg) -NoNewline -ForegroundColor DarkCyan
  } catch {
   Write-Host $lineMsg -ForegroundColor DarkCyan
  }
  $stepTicks = 10
  for ($t = 0; $t -lt $stepTicks; $t++) {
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

function Invoke-BiosSetupRebootWithNotice($sysInfo, [string]$titleText, [string]$detailText, $opts) {
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $titleText) -ForegroundColor Yellow
 if ($detailText) {
  Write-Host (" - " + $detailText) -ForegroundColor White
 }
 if ($sysInfo -and $sysInfo.BiosHint) {
  Write-Host (" - " + $sysInfo.BiosHint) -ForegroundColor DarkGray
 }
 Write-Host (" - " + [string]::Format((U "{0}\uCD08 \uD6C4 \uBC14\uC774\uC624\uC2A4 \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."), $opts.DelaySeconds)) -ForegroundColor Cyan

 if ($opts.DryRun) {
  Write-Host "[DRY-RUN] Action=BIOS_SETUP | Command: shutdown.exe /r /fw /f /t 0" -ForegroundColor Magenta
  return 0
 }

 if (-not (Invoke-CountdownBeforeReboot $opts.DelaySeconds)) {
  Wait-ExitPauseIfNeeded $opts
  return 2
 }

 Write-Host (U "\uBC14\uC774\uC624\uC2A4 \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 $fwRes = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwRes.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uC5D0\uC11C\uB294 \uC790\uB3D9 \uBC14\uC774\uC624\uC2A4 \uC9C4\uC785 \uBA85\uB839(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + (U "PC\uB97C \uC7AC\uC2DC\uC791\uD55C \uC9C1\uD6C4 \uC544\uB798 \uB2E8\uCD95\uD0A4\uB97C \uC5F0\uD0C0\uD558\uC5EC \uC9C1\uC811 \uC9C4\uC785\uD574 \uC8FC\uC138\uC694.")) -ForegroundColor Yellow
 if ($sysInfo -and $sysInfo.BiosGuideShort) {
  Write-Host (" - " + $sysInfo.BiosGuideShort) -ForegroundColor Cyan
 }
 if ($fwRes.Output) {
  Write-Host (" - Detail: " + $fwRes.Output) -ForegroundColor DarkGray
 }
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Invoke-BootMenuRebootWithNotice($sysInfo, $decision, $opts) {
 $useBootMenu = ($decision.Action -eq "BOOT_MENU")
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $decision.Title) -ForegroundColor Yellow
 if ($decision.Detail) {
  Write-Host (" - " + $decision.Detail) -ForegroundColor White
 }
 if ($useBootMenu) {
  Write-Host (" - " + [string]::Format((U "{0}\uCD08 \uD6C4 \uBD80\uD2B8 \uBA54\uB274(Windows \uACE0\uAE09 \uBD80\uD305 - \uC7A5\uCE58 \uC0AC\uC6A9)\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."), $opts.DelaySeconds)) -ForegroundColor Cyan
  Write-Host (" - " + (U "\uC7AC\uBD80\uD305 \uD6C4 [\uC7A5\uCE58 \uC0AC\uC6A9(Use a device)]\uC744 \uC120\uD0DD\uD574 \uC6D0\uD558\uB294 USB \uD56D\uBAA9\uC73C\uB85C \uBD80\uD305\uD558\uC138\uC694.")) -ForegroundColor Gray
  if ($sysInfo -and $sysInfo.BiosGuideShort) {
   Write-Host (" - " + $sysInfo.BiosGuideShort) -ForegroundColor DarkGray
  }
 } else {
  Write-Host (" - " + [string]::Format((U "\uC774 PC \uD658\uACBD\uC5D0\uC11C\uB294 \uBD80\uD2B8 \uBA54\uB274 \uC9C1\uC811 \uC9C4\uC785\uC774 \uC81C\uD55C\uB418\uC5B4 {0}\uCD08 \uD6C4 \uBC14\uC774\uC624\uC2A4 \uC14B\uC5C5\uC73C\uB85C \uB300\uCCB4 \uC9C4\uC785\uD569\uB2C8\uB2E4."), $opts.DelaySeconds)) -ForegroundColor Cyan
  if ($sysInfo -and $sysInfo.BiosHint) {
   Write-Host (" - " + $sysInfo.BiosHint) -ForegroundColor DarkGray
  }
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
  Write-Host (U "\uBD80\uD2B8 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
  $bmRes = Invoke-SafeRebootCore "/r /o /f /t 0"
  if ($bmRes.Success) { return 0 }
  Write-Host ((U "[\uC548\uB0B4]") + " " + (U "\uBD80\uD2B8 \uBA54\uB274 \uD638\uCD9C\uC774 \uC9C0\uC6D0\uB418\uC9C0 \uC54A\uC544 \uBC14\uC774\uC624\uC2A4 \uC14B\uC5C5 \uC9C4\uC785\uC73C\uB85C \uC790\uB3D9 \uC804\uD658\uD569\uB2C8\uB2E4...")) -ForegroundColor Yellow
 } else {
  Write-Host (U "\uBC14\uC774\uC624\uC2A4 \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 }

 $fwFallback = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwFallback.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uC5D0\uC11C\uB294 \uC790\uB3D9 \uBC14\uC774\uC624\uC2A4 \uC9C4\uC785 \uBA85\uB839(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + (U "PC\uB97C \uC7AC\uC2DC\uC791\uD55C \uC9C1\uD6C4 \uC544\uB798 \uB2E8\uCD95\uD0A4\uB97C \uC5F0\uD0C0\uD558\uC5EC \uC9C1\uC811 \uC9C4\uC785\uD574 \uC8FC\uC138\uC694.")) -ForegroundColor Yellow
 if ($sysInfo -and $sysInfo.BiosGuideShort) {
  Write-Host (" - " + $sysInfo.BiosGuideShort) -ForegroundColor Cyan
 }
 Wait-ExitPauseIfNeeded $opts
 return 1
}

# Execute Rule 2: Silent immediate 1-time USB Direct Boot (with automatic Rule 4 BIOS fallback if firmware write fails!)
function Invoke-DirectBootSilentOrFallback($sysInfo, $decision, $opts) {
 $targetUsb = $decision.TargetUsb
 $matched = @($decision.MatchedNvram)
 $bestPartPats = if ($targetUsb.PSObject.Properties["BestPartPatterns"] -and $targetUsb.BestPartPatterns) { @($targetUsb.BestPartPatterns) } else { @() }
 $bestPartRe = if ($bestPartPats.Count -gt 0) {
  (@($bestPartPats | ForEach-Object { ConvertTo-SafeDeviceRegex ([string]$_) } | Where-Object { $_ }) | Select-Object -Unique) -join "|"
 } else { "" }

 # Prefer Tier 1 NVRAM match ONLY when it explicitly matches the highest-scored boot partition (never let a mounted NTFS sibling hijack an unmounted/FAT ESP!)
 $preferredTier1 = $matched | Where-Object {
  $_.MatchTier -eq 1 -and ($bestPartRe -ne "") -and ([string]$_.Device -match $bestPartRe)
 } | Select-Object -First 1
 $anyMatch = if ($matched.Count -gt 0) { $matched[0] } else { $null }
 $allowNonFatFb = (-not ($sysInfo -and $sysInfo.HintVendor -in @("HP", "Dell")))

 if ($opts.DryRun) {
  $method = if ($preferredTier1) { "NVRAM_BOOTSEQUENCE (" + $preferredTier1.Identifier + ")" } elseif ($targetUsb.CanDirectEfiBoot) { "DIRECT_EFI_REGISTER (" + $targetUsb.BestBootPartDisplay + $targetUsb.BestEfiRelPath + ")" } elseif ($anyMatch) { "NVRAM_BOOTSEQUENCE (" + $anyMatch.Identifier + ")" } else { "UNKNOWN" }
  Write-Host ("[DRY-RUN] Rule=2 Action=DIRECT_USB_BOOT | Target=Disk $($targetUsb.DiskNumber) ($($targetUsb.DisplayLabel)) | Method=$method | Command: shutdown.exe /r /f /t 0") -ForegroundColor Green
  return 0
 }

 $registeredOk = $false
 $lastBcdErr = ""

 # 1) Tier 1 exact live match on the optimal boot partition
 if ($preferredTier1) {
  $seqRes = Invoke-NativeOem "bcdedit.exe" ("/set {fwbootmgr} bootsequence " + $preferredTier1.Identifier)
  if ($seqRes.ExitCode -eq 0) {
   $registeredOk = $true
  } else {
   $lastBcdErr = ($seqRes.Lines -join " ").Trim()
  }
 }

 # 2) Direct EFI registration (handles Hot-Plugged USBs and hidden/mounted FAT32 ESPs)
 if (-not $registeredOk -and $targetUsb.CanDirectEfiBoot) {
  $dSet = Invoke-DirectUsbEfiBootSetup $targetUsb $allowNonFatFb
  if ($dSet.Success) {
   $registeredOk = $true
  } else {
   $lastBcdErr = $dSet.Error
  }
 }

 # 3) Fallback to any remaining matched NVRAM entry if /create was restricted by corporate BIOS policy
 if (-not $registeredOk -and $anyMatch -and ((-not $preferredTier1) -or ($anyMatch.Identifier -ne $preferredTier1.Identifier))) {
  $seqRes2 = Invoke-NativeOem "bcdedit.exe" ("/set {fwbootmgr} bootsequence " + $anyMatch.Identifier)
  if ($seqRes2.ExitCode -eq 0) {
   $registeredOk = $true
  } elseif (-not $lastBcdErr) {
   $lastBcdErr = ($seqRes2.Lines -join " ").Trim()
  }
 }

 # Rule 4 seamless transition if firmware NVRAM rejected direct boot setup
 if (-not $registeredOk) {
  $failMsg = [string]::Format((U "UEFI NVRAM \uC77C\uD68C\uC131 \uBD80\uD305 \uB4F1\uB85D\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4: {0}"), $(if ($lastBcdErr) { $lastBcdErr } else { "bcdedit error" }))
  return (Invoke-BiosSetupRebootWithNotice `
   $sysInfo `
   (U "\uC5F0\uACB0\uB41C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uB85C \uC9C1\uC811 \uBD80\uD305\uD558\uAE30 \uC5B4\uB824\uC6B4 \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4.") `
   $failMsg `
   $opts)
 }

 # Rule 2: Silent immediate reboot without extra notices!
 $rb = Invoke-SafeRebootCore "/r /f /t 0"
 if ($rb.Success) { return 0 }

 Write-Host ((U "[\uC624\uB958]") + " " + [string]::Format((U "\uC7AC\uBD80\uD305 \uBA85\uB839 \uC2E4\uD589\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4 (ExitCode={0})"), $rb.ExitCode)) -ForegroundColor Red
 if ($rb.Output) { Write-Host (" - " + $rb.Output) -ForegroundColor Yellow }
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Show-CliHelp {
 Write-Host ("OneClick USB Booting Helper v" + $script:ToolVersion + " (" + $script:BuildDate + ")") -ForegroundColor Cyan
 Write-Host "Usage: OneClick_USB_Boot.bat [--status] [--dry-run] [--delay <sec>] [--no-pause] [--help]" -ForegroundColor Gray
 Write-Host "  (no args)   Execute automatic USB boot rules (1~4)"
 Write-Host "  --status    Show detected system, BIOS, USB, and rule evaluation without rebooting"
 Write-Host "  --dry-run   Simulate full execution without modifying NVRAM or rebooting"
 Write-Host "  --delay N   Set countdown seconds (0..60, default: 5) before Boot Menu / BIOS Setup"
 Write-Host "  --no-pause  Never wait for keypress before exiting"
}

function Show-CliStatus($snap) {
 $s = $snap.SysInfo
 $d = $snap.BiosDiag
 $dec = $snap.Decision
 Write-Host ("=== OneClick USB Boot Status (v" + $script:ToolVersion + ") ===") -ForegroundColor Cyan
 Write-Host ("System      : [" + $s.HintVendor + "] " + $s.ModelName)
 Write-Host ("Boot Mode   : " + $d.BootMode.Mode + " (" + $d.BootMode.Confidence + ") | BootMenu=" + $d.CanBootMenu)
 Write-Host ("Secure Boot : " + $d.SecureBootState + " (" + $d.SecureBootConfidence + ") | USB Boot=" + $d.UsbBootState)
 if ($snap.UsbInfo.PhysicalUsbList.Count -eq 0) {
  Write-Host "USB Disks   : (none)" -ForegroundColor Yellow
 } else {
  foreach ($u in $snap.UsbInfo.PhysicalUsbList) {
   Write-Host ("USB Disk " + $u.DiskNumber + "  : " + $u.DisplayLabel + " [" + $u.SizeGB + "] | Bootable=" + $u.IsBootable + " | UEFI=" + $u.IsUefiBootable + " | MultiBoot=" + $u.IsMultiBoot + " | Parts=" + $u.Partitions)
  }
 }
 Write-Host ("Decision    : Rule " + $dec.Rule + " -> " + $dec.Action + " (" + $dec.ReasonCode + ")") -ForegroundColor Green
 if ($dec.Title) { Write-Host ("Message     : " + $dec.Title + $(if ($dec.Detail) { " / " + $dec.Detail } else { "" })) }
}

function Start-OneClickUsbMain {
 $rawArgs = @($env:SELF_ARG1, $env:SELF_ARG2, $env:SELF_ARG3, $env:SELF_ARG4)
 $opts = Parse-CliOptions $rawArgs

 try {
  if ($opts.Help) {
   Show-CliHelp
   exit 0
  }

  if ($opts.UnknownArg) {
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

  $snap = Get-UsbBootFullSnapshot $true
  if ($opts.Status) {
   Show-CliStatus $snap
   exit 0
  }

  $dec = $snap.Decision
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
  Write-Host ((U "[\uC624\uB958]") + " " + $_.Exception.Message) -ForegroundColor Red
  Wait-ExitPauseIfNeeded $opts
  exit 1
 }
}

if (-not $env:ONECLICK_USB_TEST_MODE) {
 Start-OneClickUsbMain
}
