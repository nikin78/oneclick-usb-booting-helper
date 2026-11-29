# ==============================================================================
# Module 02: Read-Only Disk Classification, UASP PnP Lookup & Safe Hidden-ESP Probe
# ==============================================================================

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
 $isEspGuid = $false
 $driveLetter = ""
 $ltrColIdx = -1
 $reActive = "^(Active|" + (U "\uD65C\uC131") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reVolLine = "^\*?\s*(Volume|" + (U "\uBCFC\uB968") + ")\s+\d+"
 $reLtrHdr = "\b(Ltr|" + (U "\uBB38\uC790") + ")\b"

 foreach ($line in $lines) {
  $s = [string]$line
  $t = $s.Trim()
  if ($t -match $reActive) { $isActive = $true }
  if ($t -match "c12a7328-f81f-11d2-ba4b-00a0c93ec93b") { $isEspGuid = $true }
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
  IsEspGuid = $isEspGuid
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

# Inspect PnP Registry + Win32_DiskDrive so UASP external NVMe/SATA enclosures are accurately detected as USB
# while never misclassifying internal AHCI Hot-Plug SATA/NVMe or Intel VMD RAID disks as USB
function Get-UsbPnpDiskLookup {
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

 $osBootTime = $null
 try {
  $osCim = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
  if ($osCim -and $osCim.LastBootUpTime) { $osBootTime = [datetime]$osCim.LastBootUpTime }
 } catch {}

 $bridgeRegex = "(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)"
 try {
  foreach ($dd in @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction SilentlyContinue)) {
   if ($null -eq $dd.Index) { continue }
   $idx = [int]$dd.Index
   $pnpId = [string]$dd.PNPDeviceID
   $iface = [string]$dd.InterfaceType
   $media = [string]$dd.MediaType
   $model = [string]$dd.Model
   $matchedUsbContainer = $false
   $isUsb = ($iface -match "^(?i)(USB|1394)$") -or ($pnpId -match "^(?i)(USBSTOR|USB|USB4|SD|MMC|SBP2)\\") -or ($media -match "(?i)External\s+hard\s+disk|Removable\s+media") -or ($model -match $bridgeRegex) -or ($pnpId -match $bridgeRegex)

   $pnpTokens = New-Object System.Collections.ArrayList
   if ($pnpId -match "(?i)VEN_([^&\\]+)") {
    $venTok = ($matches[1] -replace "_+", " ").Trim()
    if ($venTok.Length -ge 3 -and $venTok -notmatch "^(?i)(NVMe|ATA|SCSI|MSFT|USB|Disk|Generic|Realtek)$") {
     [void]$pnpTokens.Add($venTok)
    }
   }
   if ($pnpId -match "(?i)PROD_([^&\\]+)") {
    $prodTok = ($matches[1] -replace "_+", " ").Trim()
    if ($prodTok.Length -ge 3 -and $prodTok -notmatch "^(?i)(USB\s*Flash\s*Drive|Virtual\s*Disk|Disk)$") {
     [void]$pnpTokens.Add($prodTok)
    }
   }

   $isInternalContainer = $false
   $wasPresentAtBoot = $false
   if ($pnpId) {
    $devKey = $null
    try {
     $devKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(("SYSTEM\CurrentControlSet\Enum\" + $pnpId))
     if ($devKey) {
      $cidRaw2 = $devKey.GetValue("ContainerID")
      $cid = if ($cidRaw2) { ([string]$cidRaw2).Trim().ToLower() } else { "" }
      if ($cid -eq $baseContainer) {
       $isInternalContainer = $true
      } elseif ($cid -and $usbContainers.ContainsKey($cid)) {
       $isUsb = $true
       $matchedUsbContainer = $true
      }
     }
    } catch {} finally { if ($devKey) { $devKey.Dispose() } }

    if ($isUsb -and $null -ne $osBootTime -and (Get-Command Get-PnpDeviceProperty -ErrorAction SilentlyContinue)) {
     try {
      $arrProp = Get-PnpDeviceProperty -InstanceId $pnpId -KeyName "DEVPKEY_Device_LastArrivalDate" -ErrorAction Stop
      if ($arrProp -and $arrProp.Data -is [datetime]) {
       $wasPresentAtBoot = (([datetime]$arrProp.Data) -le $osBootTime.AddSeconds(45))
      }
     } catch {}
    }
   }

   $map[$idx] = [PSCustomObject]@{
    IsExternalUsb       = [bool]$isUsb
    IsInternalContainer = [bool]$isInternalContainer
    MatchedUsbContainer = [bool]$matchedUsbContainer
    WasPresentAtOsBoot  = [bool]$wasPresentAtBoot
    IsBridgeModel       = [bool](($model -match $bridgeRegex) -or ($pnpId -match $bridgeRegex))
    PnpDeviceId         = $pnpId
    Model               = $model
    PnpTokens           = @($pnpTokens | Select-Object -Unique)
   }
  }
 } catch {}
 return $map
}

function Get-DiskPartitionsNormalized([int]$diskNum, [bool]$useDiskpartFallback) {
 $out = @()
 if (-not $useDiskpartFallback) {
  $parts = @(Get-Partition -DiskNumber $diskNum -ErrorAction SilentlyContinue)
  foreach ($p in $parts) {
   $volPath = ""
   if ($p.AccessPaths) {
    foreach ($ap in @($p.AccessPaths)) {
     $apStr = ([string]$ap).Trim()
     if ($apStr -match '^\\\\\?\\Volume\{[^\}]+\}\\?$') { $volPath = $apStr.TrimEnd('\') + "\"; break }
    }
   }
   $dlStr = if ($p.DriveLetter -and ([string]$p.DriveLetter) -match '^[A-Za-z]$') { [string]$p.DriveLetter } else { "" }
   $out += [PSCustomObject]@{
    PartitionNumber = $p.PartitionNumber
    DriveLetter = $dlStr
    VolumePath = $volPath
    GptType = [string]$p.GptType
    IsEsp = ($p.GptType -eq $script:GptEfiGuid)
    IsActive = [bool]$p.IsActive
    IsPrimary = ($null -ne $p.MbrType -and [int]$p.MbrType -gt 0 -and [int]$p.MbrType -ne 5 -and [int]$p.MbrType -ne 15)
    Size = [int64]$p.Size
   }
  }
  return $out
 }

 $lpRes = Invoke-NativeOem "diskpart.exe" "" ("select disk " + $diskNum + "`r`nlist partition`r`nexit`r`n")
 $parsedParts = @(Parse-DiskpartListPartition $lpRes.Lines)
 foreach ($pp in $parsedParts) {
  $dpRes = Invoke-NativeOem "diskpart.exe" "" ("select disk " + $diskNum + "`r`nselect partition " + $pp.PartitionNumber + "`r`ndetail partition`r`nexit`r`n")
  $det = Parse-DiskpartDetailPartition $dpRes.Lines
  $out += [PSCustomObject]@{
   PartitionNumber = $pp.PartitionNumber
   DriveLetter = $det.DriveLetter
   VolumePath = ""
   GptType = if ($det.IsEspGuid) { $script:GptEfiGuid } else { "" }
   IsEsp = ($pp.IsEsp -or $det.IsEspGuid)
   IsActive = $det.IsActive
   IsPrimary = $pp.IsPrimary
   Size = $pp.Size
  }
 }
 return $out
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

# Classify online disks into USB vs Internal (with UASP PnP inspection + diskpart fallback)
function Get-ClassifiedDisks([bool]$isWinPE = $false) {
 $usbDisks = @()
 $internalDisks = @()
 $pnpMap = Get-UsbPnpDiskLookup
 $selfLoc = if (-not $isWinPE -and (Get-Command Get-SelfHostLocationInfo -ErrorAction SilentlyContinue)) { Get-SelfHostLocationInfo } else { [PSCustomObject]@{ DiskNumber = -1; DriveLetter = "" } }
 $selfDiskNum = [int]$selfLoc.DiskNumber

 $sysDiskNum = -1
 if (-not $isWinPE) {
  $sysLtr = if ($env:SystemDrive -and $env:SystemDrive -match "^([A-Za-z]):") { $matches[1].ToUpper() } else { "C" }
  try {
   if (Test-StorageCmdletsAvailable) {
    $sp = Get-Partition -DriveLetter $sysLtr -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($sp) { $sysDiskNum = [int]$sp.DiskNumber }
   }
  } catch {}
 }

 if (Test-StorageCmdletsAvailable) {
  $allDisks = @(Get-Disk | Where-Object { ([string]$_.OperationalStatus) -match "\bOnline\b" -and [int64]$_.Size -gt 0 })
  foreach ($d in ($allDisks | Sort-Object Number)) {
   $dNum = [int]$d.Number
   $busStr = [string]$d.BusType
   $isVirtualFileDisk = ($busStr -eq "File Backed Virtual")
   $isProtectedOsDisk = (-not $isWinPE) -and ([bool]$d.IsBoot -or [bool]$d.IsSystem -or ($dNum -eq $sysDiskNum))
   $isSelfDisk = (-not $isWinPE) -and ($selfDiskNum -ge 0) -and ($dNum -eq $selfDiskNum) -and (-not $isProtectedOsDisk)
   $pnpInfo = if ($pnpMap.ContainsKey($dNum)) { $pnpMap[$dNum] } else { $null }
   if ($pnpInfo) {
    try { Add-Member -InputObject $d -NotePropertyName "PnpTokens" -NotePropertyValue $pnpInfo.PnpTokens -Force } catch {}
    try { Add-Member -InputObject $d -NotePropertyName "PnpDeviceId" -NotePropertyValue $pnpInfo.PnpDeviceId -Force } catch {}
    try { Add-Member -InputObject $d -NotePropertyName "WasPresentAtOsBoot" -NotePropertyValue ([bool]$pnpInfo.WasPresentAtOsBoot) -Force } catch {}
   }
   try { Add-Member -InputObject $d -NotePropertyName "IsVirtualDisk" -NotePropertyValue $isVirtualFileDisk -Force } catch {}
   try { Add-Member -InputObject $d -NotePropertyName "IsSelfHostUsb" -NotePropertyValue $isSelfDisk -Force } catch {}

   $isInternalFixedBus = ($busStr -in @('SATA','ATA','RAID','Spaces')) -and
                         (-not ($null -ne $pnpInfo -and ($pnpInfo.MatchedUsbContainer -or $pnpInfo.IsBridgeModel))) -and
                         ([string]$d.Path -notmatch "USBSTOR|UASP")

   $isDirectUsb = (-not $isProtectedOsDisk) -and (-not $isVirtualFileDisk) -and (-not $isInternalFixedBus) -and (
    ($busStr -in @('USB','SD','MMC','1394')) -or
    ([bool]$d.IsRemovable -and ($busStr -notin @('SATA','ATA','RAID','NVMe','Spaces','File Backed Virtual'))) -or
    ([string]$d.Path -match "USBSTOR|UASP") -or
    ($null -ne $pnpInfo -and [bool]$pnpInfo.IsExternalUsb)
   )

   $isConfirmedChassisInternal = ($null -ne $pnpInfo -and [bool]$pnpInfo.IsInternalContainer -and (-not $pnpInfo.IsBridgeModel) -and ($busStr -in @('SATA','ATA','NVMe','RAID','Spaces')) -and ([string]$pnpInfo.PnpDeviceId -notmatch 'USB'))

   if (-not $isDirectUsb -and -not $isWinPE -and -not $isProtectedOsDisk -and -not $isVirtualFileDisk -and -not $isConfirmedChassisInternal) {
    if (-not $isInternalFixedBus -or $isSelfDisk) {
     try {
      $dParts = @(Get-DiskPartitionsNormalized $dNum $false)
      if ($dParts.Count -gt 0 -and (Test-SiblingPartitionsForWinPE $dParts)) {
       $hasInstalledOs = $false
       foreach ($dp in $dParts) {
        $probeRoot = if ($dp.DriveLetter) { "$($dp.DriveLetter):\" } elseif ($dp.VolumePath) { $dp.VolumePath } else { "" }
        if ($probeRoot -and (Test-FsEntryExists ($probeRoot.TrimEnd('\') + "\Windows\System32\ntoskrnl.exe"))) {
         $hasInstalledOs = $true; break
        }
       }
       if (-not $hasInstalledOs) { $isDirectUsb = $true }
      }
     } catch {}
    }
   }

   if ($isDirectUsb) { $usbDisks += $d } else { $internalDisks += $d }
  }

  return [PSCustomObject]@{
   UsedFallback = $false
   UsbDisks = @($usbDisks | Sort-Object Number)
   InternalDisks = @($internalDisks | Sort-Object Number)
  }
 }

 # Fallback when Storage cmdlets are unavailable
 $ldRes = Invoke-NativeOem "diskpart.exe" "" "list disk`r`nexit`r`n"
 $parsedDisks = @(Parse-DiskpartListDisk $ldRes.Lines | Where-Object { $_.IsOnline -and $_.Size -gt 0 })
 foreach ($pd in $parsedDisks) {
  $ddRes = Invoke-NativeOem "diskpart.exe" "" ("select disk " + $pd.Number + "`r`ndetail disk`r`nexit`r`n")
  $det = Parse-DiskpartDetailDisk $ddRes.Lines
  $style = if ($det.PartitionStyle) { $det.PartitionStyle } else { $pd.PartitionStyle }
  $pnpInfo = if ($pnpMap.ContainsKey([int]$pd.Number)) { $pnpMap[[int]$pd.Number] } else { $null }
  $isUsbFallback = ([bool]$det.IsUsb -or ($null -ne $pnpInfo -and [bool]$pnpInfo.IsExternalUsb))
  $obj = [PSCustomObject]@{
   Number = $pd.Number
   FriendlyName = $det.FriendlyName
   Size = $pd.Size
   SizeGB = $pd.SizeGB
   PartitionStyle = $style
   BusType = $det.BusType
   IsBoot = $false
   IsSystem = $false
   IsRemovable = $isUsbFallback
   IsReadOnly = $det.IsReadOnly
   Path = ""
   PnpTokens = if ($pnpInfo) { $pnpInfo.PnpTokens } else { @() }
   PnpDeviceId = if ($pnpInfo) { $pnpInfo.PnpDeviceId } else { "" }
   WasPresentAtOsBoot = if ($pnpInfo) { [bool]$pnpInfo.WasPresentAtOsBoot } else { $false }
  }
  if ($isUsbFallback) { $usbDisks += $obj } else { $internalDisks += $obj }
 }

 return [PSCustomObject]@{
  UsedFallback = $true
  UsbDisks = @($usbDisks | Sort-Object Number)
  InternalDisks = @($internalDisks | Sort-Object Number)
 }
}

# Gather all drive letters in use (including mapped network drives across UAC split tokens)
function Get-BusyDriveLetters {
 $busy = @{}
 try {
  foreach ($di in [System.IO.DriveInfo]::GetDrives()) {
   if ($di.Name -match "^([A-Za-z]):") { $busy[$matches[1].ToUpper()] = $true }
  }
 } catch {}
 try {
  foreach ($pd in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
   if ($pd.Name -match "^[A-Za-z]$") { $busy[$pd.Name.ToUpper()] = $true }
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
 try {
  foreach ($md in @(Get-CimInstance -ClassName Win32_MappedLogicalDisk -ErrorAction SilentlyContinue)) {
   if ($md.Name -match "^([A-Za-z]):") { $busy[$matches[1].ToUpper()] = $true }
  }
 } catch {}
 try {
  if (Test-StorageCmdletsAvailable) {
   foreach ($p in @(Get-Partition -ErrorAction SilentlyContinue)) {
    if ($p.DriveLetter -and ([string]$p.DriveLetter) -match "^[A-Za-z]$") {
     $busy[([string]$p.DriveLetter).ToUpper()] = $true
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
  if (Test-Path "$($existingLetter):\") {
   $workDrv = $existingLetter
  } else {
   return "MOUNT_FAIL"
  }
 } else {
  $busy = Get-BusyDriveLetters
  $candidates = @("W","V","U","T","S","R","Q","P","O","N","M","Z")
  foreach ($l in $candidates) {
   if ($busy.ContainsKey($l) -or (Test-Path "$($l):\")) { continue }
   $dpScript = "select disk $diskNum`r`nselect part $partNum`r`nassign letter=$l`r`nexit`r`n"
   $dpAssign = Invoke-NativeOem "diskpart.exe" "" $dpScript
   if ($dpAssign.ExitCode -ne 0) { continue }
   $mountedOk = $false
   for ($w = 0; $w -lt 8; $w++) {
    if (Test-Path "$($l):\") { $mountedOk = $true; break }
    Start-Sleep -Milliseconds 150
   }
   if ($mountedOk) {
    $workDrv = $l
    $tempMounted = $true
    break
   } else {
    $dpUndo = "select disk $diskNum`r`nselect part $partNum`r`nremove letter=$l`r`nexit`r`n"
    $null = Invoke-NativeOem "diskpart.exe" "" $dpUndo
    if (Test-Path "$($l):\") { $null = Invoke-NativeOem "mountvol.exe" "$($l): /d" }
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
   if (Test-Path "$($workDrv):\") {
    $null = Invoke-NativeOem "mountvol.exe" "$($workDrv): /d"
   }
  }
 }
 return $res
}
