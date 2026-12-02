# ==============================================================================
# Automated Unit, Decision Matrix, AST Static Audit & Smoke Test Suite
# for OneClick_USB_Boot.bat
# ==============================================================================
$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$batPath = Join-Path $repoRoot "OneClick_USB_Boot.bat"

if (-not (Test-Path -LiteralPath $batPath)) {
    throw "Built deliverable not found: $batPath. Run tools\Build-Tool.ps1 first."
}

$script:Passed = 0
$script:Failed = 0

function Assert-True([bool]$cond, [string]$msg) {
    if ($cond) {
        $script:Passed++
        Write-Host "  [PASS] $msg" -ForegroundColor Green
    } else {
        $script:Failed++
        Write-Host "  [FAIL] $msg" -ForegroundColor Red
    }
}

function Assert-Eq($actual, $expected, [string]$msg) {
    if ($actual -eq $expected) {
        $script:Passed++
        Write-Host "  [PASS] $msg (=$actual)" -ForegroundColor Green
    } else {
        $script:Failed++
        Write-Host "  [FAIL] $msg (expected '$expected', got '$actual')" -ForegroundColor Red
    }
}

# Load actual built .bat in test mode (no main entrypoint execution)
$env:ONECLICK_USB_TEST_MODE = "1"
try {
    $code = [System.IO.File]::ReadAllText($batPath, [System.Text.Encoding]::ASCII)
    Invoke-Expression $code
} finally {
    Remove-Item Env:ONECLICK_USB_TEST_MODE -ErrorAction SilentlyContinue
    $ErrorActionPreference = "Stop"
}

# ------------------------------------------------------------------------------
# 1. U() Decoder, Native Win32 Helpers & BCD / Diskpart Parsers
# ------------------------------------------------------------------------------
Write-Host "`n=== 1. U() Decoder, Native Helpers & Parsers ===" -ForegroundColor Cyan
$decoded = U "\uACBD\uACE0: C:\EFI\BOOT\BOOTX64.EFI \\SERVER\Share"
Assert-True ($decoded -like "*C:\EFI\BOOT\BOOTX64.EFI \\SERVER\Share") "U() preserves backslashes and UNC paths"
Assert-True ($decoded.StartsWith([char]0xACBD + [char]0xACE0)) "U() decodes Hangul accurately"

$sysDriveNt = Resolve-DosDeviceTarget $env:SystemDrive
Assert-True ($sysDriveNt -match '^\\Device\\HarddiskVolume\d+$') "Resolve-DosDeviceTarget resolves SystemDrive to \Device\HarddiskVolumeX"

$nativeStorageReady = Initialize-NativeStorage
Assert-True $nativeStorageReady "Native storage interop compiles in C# 5 mode"
if ($nativeStorageReady) {
    $bootTime = [datetime]::UtcNow.AddMinutes(-5).ToFileTimeUtc()
    $nowTime = $bootTime + 5 * [TimeSpan]::TicksPerMinute
    Assert-Eq ([OneClickStorage.Native]::ClassifyArrival($bootTime + 10 * [TimeSpan]::TicksPerSecond, $bootTime, $nowTime)) "AtBoot" "PnP arrival during startup enumeration is AtBoot"
    Assert-Eq ([OneClickStorage.Native]::ClassifyArrival($bootTime + [TimeSpan]::TicksPerMinute, $bootTime, $nowTime)) "AfterBoot" "PnP arrival after the startup window is AfterBoot"
    Assert-Eq ([OneClickStorage.Native]::ClassifyArrival(0, $bootTime, $nowTime)) "Unknown" "Missing PnP arrival is Unknown"
    Assert-Eq ([OneClickStorage.Native]::ClassifyArrival($nowTime + 1, $bootTime, $nowTime)) "Unknown" "Future PnP arrival is Unknown"
    $layoutBytes = New-Object byte[] 192
    [BitConverter]::GetBytes([int]1).CopyTo($layoutBytes, 0)
    [BitConverter]::GetBytes([int]1).CopyTo($layoutBytes, 4)
    [BitConverter]::GetBytes([int]1).CopyTo($layoutBytes, 48)
    [BitConverter]::GetBytes([long]1MB).CopyTo($layoutBytes, 56)
    [BitConverter]::GetBytes([long]512MB).CopyTo($layoutBytes, 64)
    [BitConverter]::GetBytes([int]3).CopyTo($layoutBytes, 72)
    ([guid]$script:GptEfiGuid).ToByteArray().CopyTo($layoutBytes, 80)
    $fixtureGuid = [guid]'77770000-0000-0000-0000-000000000003'
    $fixtureGuid.ToByteArray().CopyTo($layoutBytes, 96)

    $decodedLayout = [OneClickStorage.Native]::DecodeLayout($layoutBytes)
    Assert-Eq $decodedLayout.PartitionStyle "GPT" "IOCTL layout decodes GPT"
    Assert-Eq $decodedLayout.Partitions[0].PartitionNumber 3 "IOCTL layout keeps native partition numbering"
    Assert-Eq $decodedLayout.Partitions[0].Offset 1MB "IOCTL layout decodes the 64-bit byte offset"
    Assert-Eq $decodedLayout.Partitions[0].GptType $script:GptEfiGuid "IOCTL layout decodes ESP type"
    Assert-Eq $decodedLayout.Partitions[0].Guid ($fixtureGuid.ToString("B")) "IOCTL layout decodes the GPT partition GUID"
    Assert-True ($null -eq [OneClickStorage.Native]::DecodeLayout($layoutBytes[0..71])) "IOCTL layout rejects a truncated partition record"

    [BitConverter]::GetBytes([int]0).CopyTo($layoutBytes, 0)
    [BitConverter]::GetBytes([int]0).CopyTo($layoutBytes, 48)
    [BitConverter]::GetBytes([uint32]305419896).CopyTo($layoutBytes, 8)
    $layoutBytes[80] = 239
    $layoutBytes[81] = 1
    $decodedLayout = [OneClickStorage.Native]::DecodeLayout($layoutBytes)
    Assert-Eq $decodedLayout.PartitionStyle "MBR" "IOCTL layout decodes MBR"
    Assert-Eq $decodedLayout.DiskSignature 305419896 "IOCTL layout decodes all four MBR signature bytes"
    Assert-Eq $decodedLayout.Partitions[0].MbrType 239 "IOCTL layout keeps the MBR EFI partition type"
    Assert-Eq $decodedLayout.Partitions[0].IsActive $true "IOCTL layout keeps the MBR active flag"
}

$enBcd = @(
    "Firmware Boot Manager",
    "---------------------",
    "identifier              {fwbootmgr}",
    "displayorder            {bootmgr}",
    "                        {22222222-2222-2222-2222-222222222222}",
    "",
    "Windows Boot Manager",
    "--------------------",
    "identifier              {bootmgr}",
    "device                  partition=\Device\HarddiskVolume1",
    "path                    \EFI\Microsoft\Boot\bootmgfw.efi",
    "description             Windows Boot Manager",
    "",
    "Firmware Application (101fffff)",
    "-------------------------------",
    "identifier              {22222222-2222-2222-2222-222222222222}",
    "device                  partition=E:",
    "path                    \EFI\BOOT\BOOTX64.EFI",
    "description             UEFI: SanDisk Extreme Partition 1"
)
$enEntries = @(Parse-BcdFirmwareLines $enBcd)
Assert-Eq $enEntries.Count 3 "EN bcdedit parsed 3 entries"
Assert-Eq $enEntries[0].Identifier "{fwbootmgr}" "EN {fwbootmgr} keeps own identifier"
Assert-Eq $enEntries[2].Device "partition=E:" "EN USB device parsed"

$koId = U "\uC2DD\uBCC4\uC790"; $koDev = U "\uC7A5\uCE58"; $koPath = U "\uACBD\uB85C"; $koDesc = U "\uC124\uBA85"
$koWinMgr = U "Windows \uBD80\uD305 \uAD00\uB9AC\uC790"
$koBcd = @(
    "---------------------",
    "$koId                  {bootmgr}",
    "$koDev                  partition=C:",
    "$koPath                  \EFI\Microsoft\Boot\bootmgfw.efi",
    "$koDesc                  $koWinMgr",
    "---------------------",
    "$koId                  {33333333-3333-3333-3333-333333333333}",
    "$koDev                  partition=F:",
    "$koPath                  \EFI\BOOT\BOOTX64.EFI",
    "$koDesc                  UEFI: Samsung Flash Drive"
)
$koEntries = @(Parse-BcdFirmwareLines $koBcd)
Assert-Eq $koEntries.Count 2 "KO bcdedit parsed 2 entries"
$mKo = @(Find-MatchedUsbNvramEntries $koEntries @("partition=C:") @("partition=F:") @() @() $true)
Assert-Eq $mKo.Count 1 "Tier 1 matches F: and excludes KO Windows Boot Manager"
Assert-Eq $mKo[0].MatchTier 1 "Tier 1 sets MatchTier=1"

# Ghost 'unknown' NVRAM entry & own tool entry exclusion
$ghostBcd = @(
    @{ Identifier = "{aaaa1111-1111-1111-1111-111111111111}"; Description = "UEFI: SanDisk Ultra"; Device = "unknown"; Path = "\EFI\BOOT\BOOTX64.EFI" },
    @{ Identifier = "{bbbb2222-2222-2222-2222-222222222222}"; Description = "OneClick USB Boot"; Device = "partition=E:"; Path = "\EFI\BOOT\BOOTX64.EFI" },
    @{ Identifier = "{cccc3333-3333-3333-3333-333333333333}"; Description = "Realtek USB GbE Family Controller"; Device = ""; Path = "" }
)
$mGhost = @(Find-MatchedUsbNvramEntries $ghostBcd @("partition=C:") @("partition=E:") @("SanDisk") @() $true)
Assert-Eq $mGhost.Count 0 "Disconnected 'unknown' ghost, own firmware entry, and USB NIC are excluded"

# ------------------------------------------------------------------------------
# 2. Physical USB Inspection: Single-Boot vs Multi-Partition vs Multi-Boot vs Data-Only
# ------------------------------------------------------------------------------
Write-Host "`n=== 2. USB Bootability & Multi-Boot Detection ===" -ForegroundColor Cyan
$tmpRoot = Join-Path $repoRoot ("oneclick_usb_test_" + [guid]::NewGuid().ToString("N") + ".tmp")
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
try {
    # 2A: Plain non-bootable Data USB (2 partitions, zero boot files)
    $dData1 = Join-Path $tmpRoot "data_p1"; New-Item -ItemType Directory -Path "$dData1\Documents" -Force | Out-Null
    $dData2 = Join-Path $tmpRoot "data_p2"; New-Item -ItemType Directory -Path "$dData2\Photos" -Force | Out-Null
    $mockDataUsb = [PSCustomObject]@{
        Number = 2; FriendlyName = "SanDisk Cruzer Glide USB Device"; Size = 64GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 32GB; GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}"; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "NTFS"; MockLabel = "DOCS"; MockProbeRoot = $dData1 },
            [PSCustomObject]@{ PartitionNumber = 2; DriveLetter = "F"; Size = 32GB; GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}"; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "exFAT"; MockLabel = "MEDIA"; MockProbeRoot = $dData2 }
        )
    }
    $infoData = Get-PhysicalUsbInfo @($mockDataUsb) @() $false
    Assert-Eq $infoData.PhysicalUsbList[0].IsBootable $false "Data-only 2-partition USB is NOT marked bootable"

    # 2B: Rufus UEFI:NTFS single-OS USB (NTFS payload with BOOTX64.EFI + 1MB FAT UEFI_NTFS shim) -> Single-Boot!
    $dRufMain = Join-Path $tmpRoot "rufus_ntfs"
    New-Item -ItemType Directory -Path "$dRufMain\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dRufMain\sources" -Force | Out-Null
    Set-Content -Path "$dRufMain\EFI\BOOT\BOOTX64.EFI" -Value "efi"
    Set-Content -Path "$dRufMain\sources\boot.wim" -Value "wim"
    $dRufShim = Join-Path $tmpRoot "rufus_shim"
    New-Item -ItemType Directory -Path "$dRufShim\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dRufShim\EFI\Rufus" -Force | Out-Null
    Set-Content -Path "$dRufShim\EFI\BOOT\BOOTX64.EFI" -Value "shim"
    Set-Content -Path "$dRufShim\EFI\Rufus\ntfs_x64.efi" -Value "drv"
    $mockRufusUsb = [PSCustomObject]@{
        Number = 3; FriendlyName = "Kingston DataTraveler 3.0"; Size = 32GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 31GB; GptType = ""; MbrType = 7; AccessPaths = @(); Guid = ""; MockFileSystem = "NTFS"; MockLabel = "ESD-ISO"; MockProbeRoot = $dRufMain },
            [PSCustomObject]@{ PartitionNumber = 2; DriveLetter = ""; Size = 1MB; GptType = ""; MbrType = 239; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT16"; MockLabel = "UEFI_NTFS"; MockNtDevice = "partition=\Device\HarddiskVolume9"; MockProbeRoot = $dRufShim }
        )
    }
    $infoRufus = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false
    Assert-Eq $infoRufus.PhysicalUsbList[0].IsBootable $true "Rufus UEFI:NTFS USB is bootable"
    Assert-Eq $infoRufus.PhysicalUsbList[0].IsMultiBoot $false "Rufus UEFI:NTFS USB is NOT falsely flagged as multi-boot"
    Assert-Eq $infoRufus.PhysicalUsbList[0].IsUefiNtfs $true "Rufus UEFI:NTFS flag set"
    Assert-Eq $infoRufus.PhysicalUsbList[0].BestBootPartNum 2 "Rufus UEFI:NTFS prefers FAT16 shim partition (Score 115) over NTFS (Score 75)"

    # 2C: PhoenixPE / DISM++ 3-partition USB (Hidden FAT32 ESP + NTFS PE w/ leftover EFI + exFAT Data) -> Single-Boot!
    $dPeEsp = Join-Path $tmpRoot "pe_esp"
    New-Item -ItemType Directory -Path "$dPeEsp\EFI\BOOT" -Force | Out-Null
    Set-Content -Path "$dPeEsp\EFI\BOOT\BOOTX64.EFI" -Value "efi"
    $dPeWim = Join-Path $tmpRoot "pe_wim"
    New-Item -ItemType Directory -Path "$dPeWim\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dPeWim\sources" -Force | Out-Null
    Set-Content -Path "$dPeWim\EFI\BOOT\BOOTX64.EFI" -Value "efi"
    Set-Content -Path "$dPeWim\sources\boot.wim" -Value "wim"
    $dPeData = Join-Path $tmpRoot "pe_data"
    New-Item -ItemType Directory -Path "$dPeData\Tools" -Force | Out-Null
    $mockPhoenixUsb = [PSCustomObject]@{
        Number = 4; FriendlyName = "Samsung PSSD T7"; Size = 500GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = ""; Size = 512MB; GptType = $script:GptRecoveryGuid; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "EFI"; MockNtDevice = "partition=\Device\HarddiskVolume11"; MockProbeRoot = $dPeEsp },
            [PSCustomObject]@{ PartitionNumber = 2; DriveLetter = ""; Size = 4GB; GptType = $script:GptRecoveryGuid; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "NTFS"; MockLabel = "PHOENIXPE"; MockNtDevice = "partition=\Device\HarddiskVolume12"; MockProbeRoot = $dPeWim },
            [PSCustomObject]@{ PartitionNumber = 3; DriveLetter = "G"; Size = 495GB; GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}"; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "exFAT"; MockLabel = "WORK"; MockProbeRoot = $dPeData }
        )
    }
    $infoPhoenix = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    Assert-Eq $infoPhoenix.PhysicalUsbList[0].IsBootable $true "PhoenixPE 3-partition USB is bootable"
    Assert-Eq $infoPhoenix.PhysicalUsbList[0].IsMultiBoot $false "PhoenixPE (1 FAT ESP + 1 PE WIM + 1 Data) is Single-Boot"
    Assert-Eq $infoPhoenix.PhysicalUsbList[0].BestBootPartNum 1 "PhoenixPE selects hidden FAT32 ESP Partition 1"

    # 2D: Single USB with 2 OS payload partitions (WinPE + Ubuntu Live) -> Multi-Boot!
    $dUbuntu = Join-Path $tmpRoot "ubuntu_part"
    New-Item -ItemType Directory -Path "$dUbuntu\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dUbuntu\casper" -Force | Out-Null
    Set-Content -Path "$dUbuntu\EFI\BOOT\BOOTX64.EFI" -Value "shim"
    Set-Content -Path "$dUbuntu\casper\vmlinuz" -Value "linux"
    $mockDualPartUsb = [PSCustomObject]@{
        Number = 5; FriendlyName = "Seagate FireCuda SSD"; Size = 500GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 16GB; GptType = ""; MbrType = 12; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "WINPE"; MockProbeRoot = $dPeWim },
            [PSCustomObject]@{ PartitionNumber = 2; DriveLetter = "F"; Size = 16GB; GptType = ""; MbrType = 12; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "UBUNTU"; MockProbeRoot = $dUbuntu }
        )
    }
    $infoDual = Get-PhysicalUsbInfo @($mockDualPartUsb) @() $false
    Assert-Eq $infoDual.PhysicalUsbList[0].IsMultiBoot $true "Single USB with 2 bootable OS partitions is detected as Multi-Boot"

    # 2E: Single partition USB with multiple OS vendor directories under \EFI (Microsoft + ubuntu) -> Multi-Boot!
    $dMultiEfi = Join-Path $tmpRoot "multi_efi_vendors"
    New-Item -ItemType Directory -Path "$dMultiEfi\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dMultiEfi\EFI\Microsoft\Boot" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dMultiEfi\EFI\ubuntu" -Force | Out-Null
    Set-Content -Path "$dMultiEfi\EFI\BOOT\BOOTX64.EFI" -Value "efi"
    Set-Content -Path "$dMultiEfi\EFI\Microsoft\Boot\bootmgfw.efi" -Value "ms"
    Set-Content -Path "$dMultiEfi\EFI\ubuntu\shimx64.efi" -Value "ub"
    $mockMultiVendorUsb = [PSCustomObject]@{
        Number = 6; FriendlyName = "SanDisk Extreme Pro"; Size = 128GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 128GB; GptType = $script:GptEfiGuid; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "MULTIEFI"; MockProbeRoot = $dMultiEfi }
        )
    }
    $infoMultiVen = Get-PhysicalUsbInfo @($mockMultiVendorUsb) @() $false
    Assert-Eq $infoMultiVen.PhysicalUsbList[0].IsMultiBoot $true "Single ESP with Microsoft + ubuntu EFI loaders is detected as Multi-Boot"

    # 2F: Legacy-only MBR Bootable USB (bootmgr + Boot\BCD, no EFI) -> Bootable=true, IsUefiBootable=false
    $dLegacy = Join-Path $tmpRoot "legacy_usb"
    New-Item -ItemType Directory -Path "$dLegacy\Boot" -Force | Out-Null
    Set-Content -Path "$dLegacy\bootmgr" -Value "bm"
    Set-Content -Path "$dLegacy\Boot\BCD" -Value "bcd"
    $mockLegacyUsb = [PSCustomObject]@{
        Number = 7; FriendlyName = "Transcend JetFlash"; Size = 16GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 16GB; GptType = ""; MbrType = 7; AccessPaths = @(); Guid = ""; MockFileSystem = "NTFS"; MockLabel = "WIN7"; MockProbeRoot = $dLegacy }
        )
    }
    $infoLegacy = Get-PhysicalUsbInfo @($mockLegacyUsb) @() $false
    Assert-Eq $infoLegacy.PhysicalUsbList[0].IsBootable $true "Legacy-only USB is recognized as Bootable"
    Assert-Eq $infoLegacy.PhysicalUsbList[0].IsUefiBootable $false "Legacy-only USB has IsUefiBootable=false"

    # --------------------------------------------------------------------------
    # Exercise the real storage/classifier/inspection pipeline with unavailable CIM providers.
    & {
        $blockedCalls = New-Object 'System.Collections.Generic.List[string]'
        foreach ($blockedCommand in @("Get-Disk", "Get-Partition", "Get-Volume", "Get-CimInstance", "Get-PnpDeviceProperty")) {
            Set-Item -LiteralPath ("Function:local:" + $blockedCommand) -Value {
                $blockedCalls.Add($MyInvocation.MyCommand.Name)
                throw "Mocked broken Windows CIM provider"
            }
        }
        Assert-True ((Get-Command Get-Disk).CommandType -eq "Function") "Storage regression intercepts the CIM-backed cmdlets"

        $diskRows = @(
            @(10, "USB", "Windows OS disk"),
            @(11, "USB", "Windows system disk"),
            @(12, "RAID", "Intel VMD RTL9210"),
            @(13, "SATA", "Internal hot-plug SATA"),
            @(14, "File Backed Virtual", "Microsoft Virtual Disk"),
            @(15, "SCSI", "RTL9210 external enclosure"),
            @(16, "NVMe", "Internal NVMe")
        )
        $basicType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}"
        $fixtureParts = @(
            [PSCustomObject]@{ PartitionNumber = 1; Offset = 1MB; Size = 512MB; GptType = $script:GptEfiGuid; Guid = "{77770000-0000-0000-0000-000000000001}"; MbrType = $null },
            [PSCustomObject]@{ PartitionNumber = 2; Offset = 513MB; Size = 4GB; GptType = $basicType; Guid = ""; MbrType = $null },
            [PSCustomObject]@{ PartitionNumber = 3; Offset = 4609MB; Size = 8GB; GptType = $basicType; Guid = ""; MbrType = $null }
        )
        $fixtureUsbVolumes = @(
            [PSCustomObject]@{ VolumePath = $dPeEsp; AccessPaths = @(); Extents = @([PSCustomObject]@{ DiskNumber = 15; Offset = 1MB }); PartitionNumber = 1; FileSystem = "FAT32"; FileSystemLabel = "EFI" },
            [PSCustomObject]@{ VolumePath = $dPeWim; AccessPaths = @(); Extents = @([PSCustomObject]@{ DiskNumber = 15; Offset = 513MB }); PartitionNumber = 2; FileSystem = "NTFS"; FileSystemLabel = "PHOENIXPE" },
            [PSCustomObject]@{ VolumePath = $dPeData; AccessPaths = @(); Extents = @([PSCustomObject]@{ DiskNumber = 15; Offset = 4609MB }); PartitionNumber = 3; FileSystem = "exFAT"; FileSystemLabel = "WORK" }
        )
        $savedSelfPath = $env:SELF_PATH
        $savedStaged = $env:ONECLICK_STAGED
        $env:SELF_PATH = "Z:\Tools\OneClick_USB_Boot.bat"
        $env:ONECLICK_STAGED = "0"
        try {
            function Get-NativeDiskList {
                if ($queryMode -eq "DiskPart") { throw "Mocked SetupAPI enumeration failure" }
                foreach ($row in $diskRows) {
                    [PSCustomObject]@{
                        Number = $row[0]; BusType = $row[1]; FriendlyName = $row[2]; Size = 16GB
                        IsOnline = $true; IsRemovable = $true; UsbAncestor = ($row[0] -in @(14, 15))
                        PnpDeviceId = "SCSI\DISK&VEN_TEST&PROD_DEVICE"; WasPresentAtOsBoot = $true
                    }
                }
            }

            function Get-NativeDiskByNumber([int]$diskNumber) {
                if ($diskNumber -ge 0) { throw "Mocked per-disk descriptor failure" }
            }

            function Get-NativeDiskLayout([int]$diskNumber) {
                if ($queryMode -eq "DiskPart") { throw "Mocked layout IOCTL failure" }
                [PSCustomObject]@{
                    PartitionStyle = "GPT"
                    Partitions = if ($diskNumber -eq 15) { $fixtureParts } else { @() }
                }
            }

            function Get-NativeVolumeList {
                if ($queryMode -eq "VolumeList") { throw "Mocked volume enumeration failure" }
                $fixtureUsbVolumes
            }

            function Get-NativeVolumeForPath([string]$path) {
                if ($path -eq "$env:SystemDrive\") {
                    return [PSCustomObject]@{ Extents = @([PSCustomObject]@{ DiskNumber = 10 }, [PSCustomObject]@{ DiskNumber = 11 }) }
                }
                if ($path -eq $env:SELF_PATH) { return $fixtureUsbVolumes[2] }
                if ($queryMode -eq "VolumeList" -and $path -eq "Z:\") { return $fixtureUsbVolumes[1] }
            }

            function Resolve-DosDeviceTarget([string]$dosDeviceName) {
                if ($dosDeviceName -eq $dPeEsp) { return "\Device\HarddiskVolume151" }
                if ($dosDeviceName -eq $dPeWim) { return "\Device\HarddiskVolume152" }
            }

            function Invoke-NativeOem([string]$fileName, [string]$arguments, [string]$stdinText) {
                if ($fileName -ne "diskpart.exe" -or $arguments -or $queryMode -notin @("DiskPart", "VolumeList")) {
                    throw "Unexpected native command during storage regression"
                }
                if ($stdinText -match "(?m)^list disk") {
                    return [PSCustomObject]@{ ExitCode = 0; Lines = @($diskRows | ForEach-Object { "Disk $($_[0]) Online 16 GB 0 B *" }) }
                }
                if ($stdinText -notmatch "(?m)^select disk (\d+)") { throw "Missing mock disk selection" }
                $diskIndex = [int]$matches[1]
                if ($stdinText -match "(?m)^detail disk") {
                    $row = $diskRows | Where-Object { $_[0] -eq $diskIndex } | Select-Object -First 1
                    $diskDetail = @($row[2], "Disk ID: {55550000-0000-0000-0000-000000000000}", "Type: $($row[1])")
                    if ($diskIndex -eq 10) { $diskDetail += "Boot Disk: Yes" }
                    if ($diskIndex -eq 11) { $diskDetail += "Volume 9        SYSTEM       FAT32   Partition    512 MB  Healthy    System" }
                    return [PSCustomObject]@{ ExitCode = 0; Lines = $diskDetail }
                }
                if ($diskIndex -ne 15) { throw "Read a protected disk layout during USB classification" }
                if ($stdinText -match "(?m)^list partition") {
                    return [PSCustomObject]@{ ExitCode = 0; Lines = @("Partition 1 System 512 MB 1 MB", "Partition 2 Primary 4 GB 513 MB", "Partition 3 Primary 8 GB 4609 MB") }
                }
                if ($stdinText -match "(?m)^select partition ([1-3])") {
                    $part = $fixtureParts[[int]$matches[1] - 1]
                    $partDetail = @(("Type: " + $part.GptType.Trim('{}')), ("Offset in Bytes: " + $part.Offset))
                    if ($queryMode -eq "VolumeList" -and $part.PartitionNumber -eq 2) {
                        $partDetail += "Volume 5     Z   PHOENIXPE    NTFS    Partition   4 GB  Healthy"
                    }
                    return [PSCustomObject]@{ ExitCode = 0; Lines = $partDetail }
                }
                throw "Unexpected DiskPart input"
            }

            foreach ($queryMode in @("Native", "DiskPart")) {
                $storageInventory = Get-DiskInventory
                $storageSplit = Get-ClassifiedDisks $false $storageInventory
                $selfDisk = Get-SelfHostLocationInfo $storageInventory
                $storageUsb = (Get-PhysicalUsbInfo $storageSplit.UsbDisks $storageSplit.InternalDisks $false $storageInventory).PhysicalUsbList
                $normalizedParts = @(Get-DiskPartitionsNormalized 15 $storageInventory)

                Assert-Eq $storageSplit.UsedFallback ($queryMode -eq "DiskPart") "$queryMode records storage fallback status"
                Assert-Eq ($storageSplit.UsbDisks.Number -join ",") "15" "$queryMode selects the UASP USB and excludes OS, system, VMD, SATA, VHDX and NVMe disks"
                Assert-Eq ($storageSplit.InternalDisks.Number -join ",") "10,11,12,13,14,16" "$queryMode preserves internal-disk exclusions"
                Assert-Eq $selfDisk.DiskNumber 15 "$queryMode resolves the disk hosting the script"
                Assert-Eq $storageUsb[0].IsSelfHostUsb $true "$queryMode preserves self-host USB identification"
                Assert-Eq $normalizedParts[0].Offset 1MB "$queryMode maps the hidden partition by its byte offset"
                Assert-Eq $normalizedParts[0].IsEsp $true "$queryMode preserves the GPT ESP type"
                Assert-Eq $normalizedParts[0].FileSystem "FAT32" "$queryMode reads the filesystem of the letterless volume"
                Assert-Eq $storageUsb[0].BestBootPartNum 1 "$queryMode prioritizes the hidden FAT32 ESP"
                Assert-Eq $storageUsb[0].BestBootDevice 'partition=\Device\HarddiskVolume151' "$queryMode selects the hidden volume's NT device"
                Assert-Eq $storageUsb[0].IsBootable $true "$queryMode finds the EFI loader and WinPE payload"
                Assert-Eq $storageUsb[0].IsMultiBoot $false "$queryMode recognizes one ESP plus one WinPE payload"
            }
            $queryMode = "VolumeList"
            $storageInventory = Get-DiskInventory
            $normalizedParts = @(Get-DiskPartitionsNormalized 15 $storageInventory)
            Assert-Eq $storageInventory.UsedFallback $true "Failed volume enumeration uses DiskPart mount metadata"
            Assert-Eq $normalizedParts[0].Guid $fixtureParts[0].Guid "Volume fallback preserves the native partition GUID"
            Assert-Eq $normalizedParts[1].DriveLetter "Z" "Volume fallback resolves the mounted payload"
            Assert-Eq $normalizedParts[1].FileSystem "NTFS" "Volume fallback keeps native filesystem metadata"
            Assert-Eq $blockedCalls.Count 0 "Neither storage backend calls a CIM-backed cmdlet"
        } finally {
            $env:SELF_PATH = $savedSelfPath
            $env:ONECLICK_STAGED = $savedStaged
        }
    }

    # 3. Complete 4-Rule Decision Matrix Verification
    # --------------------------------------------------------------------------
    Write-Host "`n=== 3. 4-Rule Decision Matrix ===" -ForegroundColor Cyan
    $mockSysHp = [PSCustomObject]@{ Vendor = "HP"; HintVendor = "HP"; ModelName = "HP Elite Tower 800 G9"; BiosHint = "HP F10"; BiosGuideShort = "HP F9" }
    $mockSysSam = [PSCustomObject]@{ Vendor = "Samsung"; HintVendor = "Samsung"; ModelName = "Samsung DB400T9A"; BiosHint = "Samsung F2"; BiosGuideShort = "Samsung F12" }

    $diagCleanUefi = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true }
        SecureBootState = "Off"; IsConfirmedBlocked = $false; CanBootMenu = $true
    }
    $diagNoWinRe = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $false }
        SecureBootState = "Off"; IsConfirmedBlocked = $false; CanBootMenu = $false
    }
    $diagSecBootOn = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true }
        SecureBootState = "On"; IsConfirmedBlocked = $false; CanBootMenu = $true
    }
    $diagUsbBlocked = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true }
        SecureBootState = "Off"; IsConfirmedBlocked = $true; CanBootMenu = $false
    }
    $diagLegacyOs = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $false; Mode = "Legacy"; CanBootMenu = $false }
        SecureBootState = "Off"; IsConfirmedBlocked = $false; CanBootMenu = $false
    }

    # Rule 1a: 0 USB disks connected
    $emptyUsbInfo = Get-PhysicalUsbInfo @() @() $false
    $dec1a = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $emptyUsbInfo @() 0
    Assert-Eq $dec1a.Rule 1 "Rule 1 when 0 USB disks connected"
    Assert-Eq $dec1a.Action "WARN_NO_USB" "Rule 1 action is WARN_NO_USB"
    Assert-Eq $dec1a.ReasonCode "NO_USB" "Rule 1 reason is NO_USB"

    # Rule 1b: Data-only USB connected
    $dec1b = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoData @() 1
    Assert-Eq $dec1b.Rule 1 "Rule 1 when only non-bootable data USB is connected"
    Assert-Eq $dec1b.ReasonCode "DATA_USB_ONLY" "Rule 1 distinguishes DATA_USB_ONLY"

    # Rule 2a: 1 single-boot PhoenixPE USB (Secure Boot OFF) -> Immediate silent Direct Boot
    $dec2a = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoPhoenix @() 1
    Assert-Eq $dec2a.Rule 2 "Rule 2 when 1 bootable single-boot USB is ready"
    Assert-Eq $dec2a.Action "DIRECT_USB_BOOT" "Rule 2 action is DIRECT_USB_BOOT"
    Assert-Eq $dec2a.Title "" "Rule 2 outputs NO banner/title text"

    # Rule 2b: 1 signed Windows PE USB with Secure Boot ON -> Still Rule 2!
    $infoSigned = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    $infoSigned.PhysicalUsbList[0].SecureBootSignStatus = "SignedWindowsPca"
    $dec2b = Resolve-UsbBootDecision $mockSysHp $diagSecBootOn $infoSigned @() 1
    Assert-Eq $dec2b.Rule 2 "Rule 2 allows Microsoft-signed USB even when Secure Boot is ON"

    # Rule 2c: Modern Rufus UEFI:NTFS signed by Microsoft UEFI CA 2011 with Secure Boot ON (ThirdParty CA allowed) -> Rule 2!
    $infoRufusSigned = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false
    $infoRufusSigned.PhysicalUsbList[0].SecureBootSignStatus = "SignedUefiCa"
    $dec2c = Resolve-UsbBootDecision $mockSysHp $diagSecBootOn $infoRufusSigned @() 1
    Assert-Eq $dec2c.Rule 2 "Rule 2 allows Microsoft-UEFI-CA signed Rufus UEFI:NTFS under Secure Boot ON"

    # Rule 2d: 1 Bootable USB + 1 Plain Data USB connected together -> Ignores Data USB and triggers Rule 2!
    $infoMixed = Get-PhysicalUsbInfo @($mockDataUsb, $mockPhoenixUsb) @() $false
    $dec2d = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoMixed @() 2
    Assert-Eq $dec2d.Rule 2 "Rule 2 when 1 bootable USB + 1 non-bootable data USB are connected"
    Assert-Eq $dec2d.TargetUsb.DiskNumber 4 "Rule 2 selects the bootable USB (Disk 4) and ignores data USB (Disk 2)"

    # Rule 2e: Tier 1 NVRAM pointing to NTFS sibling does NOT bypass higher-scored FAT UEFI_NTFS partition!
    $staleNtfsNvram = @(
        [PSCustomObject]@{ Identifier = "{77777777-7777-7777-7777-777777777777}"; Description = "UEFI: Kingston NTFS"; Device = "partition=E:"; Path = "\EFI\BOOT\BOOTX64.EFI"; MatchTier = 1; IsExact = $true }
    )
    $decRufusWithNtfsNvram = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoRufusSigned $staleNtfsNvram 1
    $dryOpts = Parse-CliOptions @("--dry-run", "--no-pause")
    $dryOut = (& { Invoke-DirectBootSilentOrFallback $mockSysHp $decRufusWithNtfsNvram $dryOpts } *>&1 | Out-String -Width 400)
    Assert-True ($dryOut -match "DIRECT_EFI_REGISTER") "Tier 1 NVRAM on NTFS sibling does not bypass higher-scored FAT UEFI_NTFS partition"

    # Rule 2f: Native motherboard PciRoot/USB Tier 2 entry (Device='') IS preferred over synthetic bcdedit /create, and picks BestBootPartNum!
    $nativeTier2Pair = @(
        [PSCustomObject]@{ Identifier = "{88881111-1111-1111-1111-111111111111}"; Description = "UEFI: Kingston DataTraveler 3.0, Partition 1"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true },
        [PSCustomObject]@{ Identifier = "{88882222-2222-2222-2222-222222222222}"; Description = "UEFI: Kingston DataTraveler 3.0, Partition 2"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true }
    )
    $decRufusNative = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoRufusSigned $nativeTier2Pair 1
    $dryNativeOut = (& { Invoke-DirectBootSilentOrFallback $mockSysHp $decRufusNative $dryOpts } *>&1 | Out-String -Width 400)
    Assert-True ($dryNativeOut -match "NATIVE_NVRAM_BOOTSEQUENCE \(\{88882222-2222-2222-2222-222222222222\}") "Native Tier 2 motherboard USB entry is preferred and selects Partition 2 (FAT UEFI_NTFS)"

    # Multi-Boot Manager (rEFInd) detection on single USB -> Rule 3
    $dRefind = Join-Path $tmpRoot "refind_usb"
    New-Item -ItemType Directory -Path "$dRefind\EFI\BOOT" -Force | Out-Null
    New-Item -ItemType Directory -Path "$dRefind\EFI\refind" -Force | Out-Null
    Set-Content -Path "$dRefind\EFI\BOOT\BOOTX64.EFI" -Value "efi"
    $mockRefindUsb = [PSCustomObject]@{
        Number = 9; FriendlyName = "Lexar JumpDrive"; Size = 32GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 32GB; GptType = $script:GptEfiGuid; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "REFIND"; MockProbeRoot = $dRefind }
        )
    }
    $infoRefind = Get-PhysicalUsbInfo @($mockRefindUsb) @() $false
    $decRefind = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoRefind @() 1
    Assert-Eq $decRefind.Rule 3 "rEFInd multi-boot manager on single USB triggers Rule 3"

    # Rule 3a: 2 bootable USB disks connected (WinRE available) -> BOOT_MENU
    $infoTwoUsbs = Get-PhysicalUsbInfo @($mockRufusUsb, $mockPhoenixUsb) @() $false
    $dec3a = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoTwoUsbs @() 2
    Assert-Eq $dec3a.Rule 3 "Rule 3 when 2 bootable USB disks are connected"
    Assert-Eq $dec3a.Action "BOOT_MENU" "Rule 3 enters BOOT_MENU when WinRE is available"
    Assert-Eq $dec3a.ReasonCode "MULTIPLE_USB_DISKS" "Rule 3 reason MULTIPLE_USB_DISKS"

    # Rule 3b: 2 bootable USB disks connected when WinRE is unavailable -> BIOS_SETUP fallback!
    $dec3b = Resolve-UsbBootDecision $mockSysHp $diagNoWinRe $infoTwoUsbs @() 2
    Assert-Eq $dec3b.Rule 3 "Rule 3 still triggers with WinRE disabled"
    Assert-Eq $dec3b.Action "BIOS_SETUP" "Rule 3 falls back to BIOS_SETUP when Boot Menu is unavailable"

    # Rule 3c: 1 physical USB with Multi-Boot partitions -> BOOT_MENU
    $dec3c = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoDual @() 1
    Assert-Eq $dec3c.Rule 3 "Rule 3 when 1 physical USB has multi-boot partitions"
    Assert-Eq $dec3c.ReasonCode "SINGLE_USB_MULTIBOOT" "Rule 3 reason SINGLE_USB_MULTIBOOT"

    # Rule 3d: 1 single-partition USB matched by 2 distinct UEFI NVRAM loaders -> Multi-Boot!
    $mockSingleFatUsb = [PSCustomObject]@{
        Number = 11; FriendlyName = "Crucial X8"; Size = 64GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 64GB; GptType = $script:GptEfiGuid; MbrType = $null; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "SINGLEFAT"; MockProbeRoot = $dPeEsp }
        )
    }
    $infoSingleFat = Get-PhysicalUsbInfo @($mockSingleFatUsb) @() $false
    $twoNvram = @(
        [PSCustomObject]@{ Identifier = "{11111111-1111-1111-1111-111111111111}"; Description = "UEFI: Crucial X8, Partition 1"; Device = "partition=E:"; Path = "\EFI\BOOT\BOOTX64.EFI"; MatchTier = 1; IsExact = $true },
        [PSCustomObject]@{ Identifier = "{22222222-2222-2222-2222-222222222222}"; Description = "UEFI: Crucial X8 Linux"; Device = "partition=E:"; Path = "\EFI\Linux\grubx64.efi"; MatchTier = 1; IsExact = $true }
    )
    $dec3d = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoSingleFat $twoNvram 1
    Assert-Eq $dec3d.Rule 3 "Rule 3 when 2 distinct UEFI NVRAM entries match 1 single-partition USB"

    # Rule 2g: CSM board with 1 Legacy BBS placeholder + 1 UEFI entry for the same USB -> Stays Rule 2 and picks UEFI entry!
    $csmPair = @(
        [PSCustomObject]@{ Identifier = "{c0001111-1111-1111-1111-111111111111}"; Description = "USB: Crucial X8"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true },
        [PSCustomObject]@{ Identifier = "{c0002222-2222-2222-2222-222222222222}"; Description = "UEFI: Crucial X8, Partition 1"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true }
    )
    $infoSingleFatClean = Get-PhysicalUsbInfo @($mockSingleFatUsb) @() $false
    $dec2g = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoSingleFatClean $csmPair 1
    Assert-Eq $dec2g.Rule 2 "CSM board with 1 Legacy BBS + 1 UEFI entry stays Rule 2 Single-Boot"
    $pickedCsm = Select-PreferredNativeNvramEntry $dec2g.TargetUsb $csmPair $mockSysSam
    Assert-Eq $pickedCsm.Identifier "{c0002222-2222-2222-2222-222222222222}" "Select-PreferredNativeNvramEntry skips Legacy BBS placeholder and selects UEFI entry"

    # Rule 2h: PhoenixPE 1-FAT-ESP + 1-NTFS-PE USB with 2 AMI UEFI partition entries -> Stays Rule 2 and picks Partition 1!
    $amiEspPair = @(
        [PSCustomObject]@{ Identifier = "{d0001111-1111-1111-1111-111111111111}"; Description = "UEFI: Samsung PSSD T7, Partition 1"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true },
        [PSCustomObject]@{ Identifier = "{d0002222-2222-2222-2222-222222222222}"; Description = "UEFI: Samsung PSSD T7, Partition 2"; Device = ""; Path = ""; MatchTier = 2; IsExact = $true }
    )
    $infoPhoenixClean = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    $dec2h = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoPhoenixClean $amiEspPair 1
    Assert-Eq $dec2h.Rule 2 "PhoenixPE 1-ESP + 1-Payload USB with 2 AMI partition entries stays Rule 2"
    $pickedEsp = Select-PreferredNativeNvramEntry $dec2h.TargetUsb $amiEspPair $mockSysSam
    Assert-Eq $pickedEsp.Identifier "{d0001111-1111-1111-1111-111111111111}" "PhoenixPE selects Partition 1 (FAT32 ESP) NVRAM entry"

    # Rule 4a: BIOS USB Boot Disabled -> BIOS_SETUP
    $infoOneFresh = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    $dec4a = Resolve-UsbBootDecision $mockSysHp $diagUsbBlocked $infoOneFresh @() 1
    Assert-Eq $dec4a.Rule 4 "Rule 4 when BIOS blocks USB boot"
    Assert-Eq $dec4a.Action "BIOS_SETUP" "Rule 4 action is BIOS_SETUP"
    Assert-Eq $dec4a.ReasonCode "BIOS_USB_BLOCKED" "Rule 4 reason BIOS_USB_BLOCKED"

    # Rule 4b: Legacy OS Boot Mode -> BIOS_SETUP
    $dec4b = Resolve-UsbBootDecision $mockSysSam $diagLegacyOs $infoOneFresh @() 1
    Assert-Eq $dec4b.Rule 4 "Rule 4 when Windows is in Legacy MBR mode"
    Assert-Eq $dec4b.ReasonCode "LEGACY_OS_MODE" "Rule 4 reason LEGACY_OS_MODE"

    # Rule 4c: Legacy-only USB on UEFI PC -> BIOS_SETUP
    $dec4c = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoLegacy @() 1
    Assert-Eq $dec4c.Rule 4 "Rule 4 when USB is Legacy-only on a UEFI PC"
    Assert-Eq $dec4c.ReasonCode "LEGACY_ONLY_USB" "Rule 4 reason LEGACY_ONLY_USB"

    # Rule 4d: Secure Boot ON + Old unsigned Rufus UEFI:NTFS -> BIOS_SETUP
    $infoRufusUnsigned = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false
    $infoRufusUnsigned.PhysicalUsbList[0].SecureBootSignStatus = "Unsigned"
    $dec4d = Resolve-UsbBootDecision $mockSysHp $diagSecBootOn $infoRufusUnsigned @() 1
    Assert-Eq $dec4d.Rule 4 "Rule 4 when Secure Boot is ON with unsigned Rufus UEFI:NTFS"
    Assert-Eq $dec4d.ReasonCode "SECUREBOOT_UEFI_NTFS" "Rule 4 reason SECUREBOOT_UEFI_NTFS"

    # Rule 4d-2: Secure Boot ON + Microsoft-UEFI-CA signed Rufus when BIOS disables Third-Party UEFI CA -> BIOS_SETUP
    $diagSecBootNo3p = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true }
        SecureBootState = "On"; ThirdPartyUefiCaDisabled = $true; IsConfirmedBlocked = $false; CanBootMenu = $true
    }
    $dec4d2 = Resolve-UsbBootDecision $mockSysHp $diagSecBootNo3p $infoRufusSigned @() 1
    Assert-Eq $dec4d2.Rule 4 "Rule 4 when Third-Party UEFI CA is disabled in BIOS for SignedUefiCa loader"
    Assert-Eq $dec4d2.ReasonCode "SECUREBOOT_3RDPARTY_CA_OFF" "Rule 4 reason SECUREBOOT_3RDPARTY_CA_OFF"

    # Rule 4e: Secure Boot ON + Unsigned custom .efi -> BIOS_SETUP
    $infoUnsigned = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    $infoUnsigned.PhysicalUsbList[0].SecureBootSignStatus = "Unsigned"
    $dec4e = Resolve-UsbBootDecision $mockSysSam $diagSecBootOn $infoUnsigned @() 1
    Assert-Eq $dec4e.Rule 4 "Rule 4 when Secure Boot is ON with unsigned .efi"
    Assert-Eq $dec4e.ReasonCode "SECUREBOOT_UNSIGNED_EFI" "Rule 4 reason SECUREBOOT_UNSIGNED_EFI"

    # Rule 4f: HP/Dell/Lenovo UEFI with NTFS-only USB (no FAT ESP & 0 NVRAM matches) -> BIOS_SETUP
    $mockNtfsOnlyUsb = [PSCustomObject]@{
        Number = 8; FriendlyName = "WD Elements"; Size = 64GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 64GB; GptType = ""; MbrType = 7; AccessPaths = @(); Guid = ""; MockFileSystem = "NTFS"; MockLabel = "WINPE_NTFS"; MockProbeRoot = $dRufMain }
        )
    }
    $infoNtfsOnly = Get-PhysicalUsbInfo @($mockNtfsOnlyUsb) @() $false
    $dec4fHp = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $infoNtfsOnly @() 1
    $dec4fSam = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoNtfsOnly @() 1
    Assert-Eq $dec4fHp.Rule 4 "Rule 4 on HP when NTFS-only USB has no FAT ESP and 0 NVRAM matches"
    Assert-Eq $dec4fSam.Rule 2 "Rule 2 on Samsung AMI when NTFS USB is bootable"

    # Rule 4g: Bare exFAT USB without FAT ESP -> Rule 4 on ALL boards (no UEFI firmware boots bare exFAT!)
    $mockExfatOnlyUsb = [PSCustomObject]@{
        Number = 10; FriendlyName = "Samsung BAR Plus"; Size = 64GB; IsReadOnly = $false
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 64GB; GptType = ""; MbrType = 7; AccessPaths = @(); Guid = ""; MockFileSystem = "exFAT"; MockLabel = "EXFAT_PE"; MockProbeRoot = $dRufMain }
        )
    }
    $infoExfatOnly = Get-PhysicalUsbInfo @($mockExfatOnlyUsb) @() $false
    $dec4gSam = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoExfatOnly @() 1
    Assert-Eq $dec4gSam.Rule 4 "Rule 4 on all boards when bare exFAT USB has no FAT ESP"
    Assert-Eq $dec4gSam.ReasonCode "EXFAT_NO_FAT_ESP" "Rule 4 reason EXFAT_NO_FAT_ESP"

    # Rule 4h: BIOS Fast Boot active with 0 NVRAM matches -> Rule 4 (prevents warm-POST USB skip bounce-back!)
    $diagFastBoot = [PSCustomObject]@{
        BootMode = [PSCustomObject]@{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true }
        SecureBootState = "Off"; FastBootWarn = $true; IsConfirmedBlocked = $false; CanBootMenu = $true
    }
    $dec4h = Resolve-UsbBootDecision $mockSysHp $diagFastBoot $infoOneFresh @() 1
    Assert-Eq $dec4h.Rule 4 "Rule 4 when BIOS Fast Boot is active and 0 NVRAM matches exist"
    Assert-Eq $dec4h.ReasonCode "BIOS_FASTBOOT_ACTIVE" "Rule 4 reason BIOS_FASTBOOT_ACTIVE"

    # Rule 4i: Bounce-back detection when prior 'OneClick USB Boot' entry was skipped by UEFI (bootsequence cleared while USB stayed plugged in)
    $infoBounced = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false
    $infoBounced.PhysicalUsbList[0].WasPresentAtOsBoot = $true
    $bouncedBcd = @(
        @{ Identifier = "{fwbootmgr}"; Description = ""; Device = ""; Path = ""; BootSequence = "" },
        @{ Identifier = "{99999999-9999-9999-9999-999999999999}"; Description = "OneClick USB Boot"; Device = "partition=\Device\HarddiskVolume11"; Path = "\EFI\BOOT\BOOTX64.EFI"; BootSequence = "" }
    )
    Assert-Eq (Test-PreviousDirectBootBounceBack $bouncedBcd $infoBounced.PhysicalUsbList[0] 0) $true "Bounce-back detector catches skipped OneClick USB Boot entry"
    $infoBounced.PhysicalUsbList[0].PreviousDirectBootSkipped = $true
    $dec4i = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoBounced @() 1
    Assert-Eq $dec4i.Rule 4 "Rule 4 when prior direct boot bounced back to Windows"
    Assert-Eq $dec4i.ReasonCode "PREVIOUS_DIRECT_BOOT_SKIPPED" "Rule 4 reason PREVIOUS_DIRECT_BOOT_SKIPPED"

    # Rule 4j: MBR USB with zero 32-bit disk signature (00 00 00 00) and 0 NVRAM matches -> Rule 4 (MBR_ZERO_SIGNATURE)
    $mockZeroMbrUsb = [PSCustomObject]@{
        Number = 12; FriendlyName = "Generic Flash Disk"; Size = 16GB; IsReadOnly = $false; MockZeroMbrSignature = $true
        MockPartitions = @(
            [PSCustomObject]@{ PartitionNumber = 1; DriveLetter = "E"; Size = 16GB; GptType = ""; MbrType = 12; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "BOOTUSB"; MockProbeRoot = $dPeEsp }
        )
    }
    $infoZeroMbr = Get-PhysicalUsbInfo @($mockZeroMbrUsb) @() $false
    $dec4j = Resolve-UsbBootDecision $mockSysSam $diagCleanUefi $infoZeroMbr @() 1
    Assert-Eq $dec4j.Rule 4 "Rule 4 when MBR USB has zero disk signature and 0 NVRAM matches"
    Assert-Eq $dec4j.ReasonCode "MBR_ZERO_SIGNATURE" "Rule 4 reason MBR_ZERO_SIGNATURE"

    # Verify concise Rule 3 & Rule 4 dry-run UX notices include destination and key guides
    $mockSysHpFull = [PSCustomObject]@{ Vendor = "HP"; HintVendor = "HP"; ModelName = "HP G9"; BootMenuKey = "F9"; BiosSetupKey = "F10"; BiosSaveKey = "F10"; BiosShortAction = "USB Storage Boot ON" }
    $r3NoticeOut = (& { Invoke-BootMenuRebootWithNotice $mockSysHpFull $dec3a $dryOpts } *>&1 | Out-String -Width 400)
    Assert-True ($r3NoticeOut -match "Windows" -and $r3NoticeOut -match "\[F9\]") "Rule 3 notice shows Windows Advanced Boot destination and [F9] motherboard boot menu key"
    $r4NoticeOut = (& { Invoke-BiosSetupRebootWithNotice $mockSysHpFull $dec4h.Title $dec4h.Detail $dryOpts } *>&1 | Out-String -Width 400)
    Assert-True ($r4NoticeOut -match "BIOS" -and $r4NoticeOut -match "\[F10\]" -and $r4NoticeOut -match "\[F9\]") "Rule 4 notice shows BIOS Setup destination, [F10] save key, and [F9] boot menu key"

    # Mocked Direct EFI Registration pipeline: verify /addlast + read-back verification + 'device=unknown' rejection
    $origNativeOem = ${function:Invoke-NativeOem}
    $origNewFwObj = ${function:New-FirmwareApplicationBcdObject}
    try {
        $script:MockBcdCalls = New-Object System.Collections.ArrayList
        $script:MockReadbackUnknown = $false
        function New-FirmwareApplicationBcdObject([string]$entryLabel) {
            [void]$script:MockBcdCalls.Add("CREATE:$entryLabel")
            return [PSCustomObject]@{ Success = $true; Guid = "{abcd1234-1234-1234-1234-1234567890ab}"; Error = "" }
        }
        function Invoke-NativeOem([string]$fileName, [string]$arguments = "", [string]$stdinText = $null, [int]$timeoutMs = 30000) {
            [void]$script:MockBcdCalls.Add("$fileName|$arguments|$stdinText|$timeoutMs")
            if ($arguments -eq "/enum {abcd1234-1234-1234-1234-1234567890ab}") {
                $devVal = if ($script:MockReadbackUnknown) { "unknown" } else { "partition=E:" }
                return [PSCustomObject]@{
                    ExitCode = 0; StdOut = ""; StdErr = ""
                    Lines = @("---------------------", "identifier              {abcd1234-1234-1234-1234-1234567890ab}", "device                  $devVal", "path                    \EFI\BOOT\BOOTX64.EFI", "description             OneClick USB Boot")
                }
            }
            if ($arguments -eq "/enum {fwbootmgr}") {
                return [PSCustomObject]@{
                    ExitCode = 0; StdOut = ""; StdErr = ""
                    Lines = @("---------------------", "identifier              {fwbootmgr}", "bootsequence            {abcd1234-1234-1234-1234-1234567890ab}")
                }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; Lines = @() }
        }

        $regOk = Invoke-DirectUsbEfiBootSetup $infoSingleFat.PhysicalUsbList[0] $true
        Assert-Eq $regOk.Success $true "Invoke-DirectUsbEfiBootSetup succeeds when device & bootsequence read-back pass"
        Assert-True (($script:MockBcdCalls -join "`n") -match "displayorder \{abcd1234-1234-1234-1234-1234567890ab\} /addlast") "Invoke-DirectUsbEfiBootSetup adds entry via /addlast for orphan-GC protection"

        $script:MockBcdCalls.Clear()
        $script:MockReadbackUnknown = $true
        $regBad = Invoke-DirectUsbEfiBootSetup $infoSingleFat.PhysicalUsbList[0] $false
        Assert-Eq $regBad.Success $false "Invoke-DirectUsbEfiBootSetup rejects entry when BCD read-back returns device=unknown"
        Assert-True (($script:MockBcdCalls -join "`n") -match "/delete \{abcd1234-1234-1234-1234-1234567890ab\} /f") "Invoke-DirectUsbEfiBootSetup cleans up broken GUID on read-back failure"
        & {
            $mounted = @{ Probes = 0 }
            function Invoke-WithEspMount($diskNum, $partNum, $existingLetter, $action) {
                if ($diskNum -ne 23 -or $partNum -ne 1 -or $existingLetter) { throw "Unexpected partition probe" }
                $mounted.Probes++
                & $action $env:SystemDrive.Substring(0, 1)
            }
            function Find-BestEfiBinaryOnRoot($rootPath) {
                throw "An NTFS mount must never reach the EFI loader probe: $rootPath"
            }
            $script:MockBcdCalls.Clear()
            $item = @{ DiskNumber = 23; BestBootDevice = ""; BestBootPartNum = 1; BestEfiRelPath = "" }
            # Use the real NTFS system volume only for the read-only filesystem check.
            if (([IO.DriveInfo]::new($env:SystemDrive)).DriveFormat -eq "NTFS") {
                Assert-Eq (Invoke-DirectUsbEfiBootSetup ([PSCustomObject]$item) $false).Success $false "FAT-only firmware rejects NTFS even when the partition needs a temporary mount"
                Assert-Eq $mounted.Probes 1 "The FAT-only restriction is applied inside the mount callback"
                Assert-Eq $script:MockBcdCalls.Count 0 "Rejecting a non-FAT mount makes no BCD changes"
            }
        }
    } finally {
        ${function:Invoke-NativeOem} = $origNativeOem
        ${function:New-FirmwareApplicationBcdObject} = $origNewFwObj
    }
    & {
        $provider = @{ ReturnValue = $true; Type = $null; Id = ""; SetCalls = 0 }
        function Enable-FirmwarePrivileges {}
        function Get-TestBcdStoreClass {
            [CmdletBinding()]
            [OutputType([string])]
            param([string]$Namespace, [string]$ClassName)
            if ($Namespace -ne "root/wmi" -or $ClassName -ne "BcdStore") { throw "Unexpected provider class" }
            return "BcdStore"
        }
        function Invoke-TestBcdStoreMethod {
            [CmdletBinding()]
            [OutputType([hashtable])]
            param($CimClass, $InputObject, [string]$MethodName, [hashtable]$Arguments)
            if ($CimClass -eq "BcdStore" -and $MethodName -eq "OpenStore" -and $Arguments.File -eq "") {
                return @{ ReturnValue = $true; Store = "system store" }
            }
            if ($InputObject -ne "system store" -or $MethodName -ne "CreateObject") { throw "Unexpected provider method" }
            $provider.Type = $Arguments.Type
            $provider.Id = $Arguments.Id
            return @{ ReturnValue = $provider.ReturnValue }
        }
        function New-TestWmiObject([string]$TypeName) {
            if ($TypeName -eq "System.Management.ConnectionOptions") { throw "Simulated unavailable legacy WMI" }
            throw "Unexpected object: $TypeName"
        }
        function Invoke-NativeOem([string]$fileName, [string]$arguments) {
            if ($fileName -ne "bcdedit.exe" -or $arguments -ne ('/set ' + $provider.Id + ' description "Test label"')) {
                throw "Unexpected native command: $fileName $arguments"
            }
            $provider.SetCalls++
            return @{ ExitCode = 0; Lines = @() }
        }
        Set-Alias -Name Get-CimClass -Value Get-TestBcdStoreClass -Scope Local
        Set-Alias -Name Invoke-CimMethod -Value Invoke-TestBcdStoreMethod -Scope Local
        Set-Alias -Name New-Object -Value New-TestWmiObject -Scope Local

        $created = New-FirmwareApplicationBcdObject "Test label"
        Assert-Eq $created.Success $true "BcdStore creates the supported generic firmware application"
        Assert-True ($provider.Type -is [uint32] -and $provider.Type -eq 0x1010000A) "BcdStore uses uint32 0x1010000A for CreateObject"
        Assert-Eq ([guid]::ParseExact($provider.Id, "B").ToString("B")) $created.Guid "BcdStore supplies a braced GUID and returns it"
        $provider.ReturnValue = $false
        $refused = New-FirmwareApplicationBcdObject "Test label"
        Assert-True (-not $refused.Success -and $refused.Error -match "CIM: CreateObject returned false; WMI:") "An opened store can refuse CreateObject and report both provider attempts"
        Assert-Eq $provider.SetCalls 1 "Provider refusal never edits a BCD object"
    }
    & {
        $bcdScenario = @{ Mode = "DisplayOrder"; Reads = 0; Calls = @(); Reboots = @(); CreateCount = 0; WinreFails = $false; RawCalls = 0; RawResult = $null }
        $targetId = "{77777777-7777-7777-7777-777777777777}"
        $previousId = "{55555555-5555-5555-5555-555555555555}"
        $secondId = "{44444444-4444-4444-4444-444444444444}"
        function Invoke-NativeOem($fileName, $arguments) {
            if ($fileName -ne "bcdedit.exe") { throw "Unexpected native invocation: $fileName" }
            $bcdScenario.Calls += $arguments
            $lines = @()
            $exitCode = 0
            if ($arguments -like "/enum *") {
                if ($arguments -eq "/enum {fwbootmgr}") { $bcdScenario.Reads++ }
                $lines = @("---------------------", "identifier {fwbootmgr}", "displayorder $targetId")
                if ($bcdScenario.Mode -eq "NoBaseline" -or
                    ($bcdScenario.Mode -eq "Unreadable" -and $bcdScenario.Reads -gt 1) -or
                    ($bcdScenario.Mode -eq "FirmwareEnum" -and $arguments -eq "/enum {fwbootmgr}")) {
                    $exitCode = 1
                }
                if ($bcdScenario.Mode -eq "Pending") {
                    $lines += @("bootsequence $previousId", "             $secondId")
                }
                if (($bcdScenario.Mode -eq "FirmwareEnum" -and $bcdScenario.Reads -gt 1) -or
                    ($bcdScenario.Mode -in @("Restore", "ForeignSequence") -and $bcdScenario.Reads -eq 2)) {
                    $lines += "bootsequence $targetId"
                    if ($bcdScenario.Mode -eq "ForeignSequence") { $lines += "             $secondId" }
                }
            } elseif ($bcdScenario.Mode -eq "Restore" -and $arguments -like "/set *") {
                $exitCode = 1
            }
            return @{ ExitCode = $exitCode; Lines = $lines }
        }
        function New-FirmwareApplicationBcdObject($entryLabel) {
            if ($entryLabel -ne $script:FirmwareEntryLabel) { throw "Unexpected firmware entry label" }
            $bcdScenario.CreateCount++
            return @{ Success = $false; Error = "BcdStore creation failed (CIM: CreateObject returned false; WMI: CreateObject returned false)" }
        }
        function Invoke-UefiVariableUsbBootSetup($usb) {
            if ($usb -ne $infoSingleFat.PhysicalUsbList[0]) { throw "Unexpected raw UEFI target" }
            $bcdScenario.RawCalls++
            return $bcdScenario.RawResult
        }
        function Invoke-SafeRebootCore($arguments) {
            $bcdScenario.Reboots += $arguments
            return @{ Success = (-not ($bcdScenario.WinreFails -and $arguments -like "/r /o *")) }
        }
        function Invoke-WithEspMount {
            throw "BcdStore failure must stop additional mount probes"
        }

        Assert-Eq (Set-VerifiedBootSequence $targetId).Success $false "GUID in displayorder cannot verify BootNext"
        $bcdScenario.Mode = "NoBaseline"; $bcdScenario.Reads = 0; $bcdScenario.Calls = @()
        Assert-Eq (Set-VerifiedBootSequence $targetId).Success $false "Unreadable fwbootmgr prevents a BootNext write"
        Assert-True (-not ($bcdScenario.Calls -like "/set *")) "Failed baseline only runs read commands"
        $bcdScenario.Mode = "Pending"; $bcdScenario.Reads = 0; $bcdScenario.Calls = @()
        $pendingBoot = Set-VerifiedBootSequence $targetId
        Assert-True (-not $pendingBoot.Success -and $pendingBoot.UnsafeToReboot) "An existing firmware reservation blocks automatic reboot for a different target"
        Remove-StaleToolFirmwareEntries
        Assert-True (-not ($bcdScenario.Calls -notlike "/enum *")) "A pending firmware reservation prevents scheduling and stale-entry cleanup writes"
        $bcdScenario.Mode = "Restore"; $bcdScenario.Reads = 0; $bcdScenario.Calls = @()
        $restoredBoot = Set-VerifiedBootSequence $targetId
        Assert-Eq $restoredBoot.Success $false "Read-back failure is not reported as success after rollback"
        Assert-True ($bcdScenario.Calls -contains "/deletevalue {fwbootmgr} bootsequence") "Rollback clears the newly scheduled firmware boot"
        Assert-True (-not $restoredBoot.UnsafeToReboot) "Verified rollback allows the fallback"
        $bcdScenario.Mode = "ForeignSequence"; $bcdScenario.Reads = 0; $bcdScenario.Calls = @()
        Assert-True (Set-VerifiedBootSequence $targetId).UnsafeToReboot "A changed sequence containing another entry blocks reboot"
        Assert-True (-not ($bcdScenario.Calls -like "/deletevalue *")) "Rollback never clears a sequence containing another entry"

        $realOpts = Parse-CliOptions @("--delay", "0", "--no-pause")
        $directDecision = @{
            TargetUsb = $infoSingleFat.PhysicalUsbList[0]
            MatchedNvram = @($staleNtfsNvram[0])
            CanBootMenu = $true
        }
        $bcdScenario.Mode = "FirmwareEnum"; $bcdScenario.Reads = 0; $bcdScenario.Calls = @()
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 0 "An exact UEFI entry can be verified through firmware enumeration"
        Assert-Eq $bcdScenario.CreateCount 0 "Verified existing entry does not need BcdStore"
        Assert-Eq $bcdScenario.RawCalls 0 "Verified existing entry does not try raw firmware variables"
        Assert-Eq ($bcdScenario.Reboots -join "|") "/r /f /t 0" "Verified existing entry uses direct reboot"
        Assert-True ($bcdScenario.Calls -contains "/enum firmware") "Direct fwbootmgr query failure uses firmware enumeration"

        $directDecision.MatchedNvram = @(
            [PSCustomObject]@{ Identifier = $targetId; Description = "UEFI USB"; Device = ""; Path = ""; MatchTier = 4; IsExact = $false },
            [PSCustomObject]@{ Identifier = $secondId; Description = "UEFI USB Partition 2"; Device = "partition=F:"; Path = "\EFI\BOOT\BOOTX64.EFI"; MatchTier = 2; IsExact = $true }
        )
        $bcdScenario.Reboots = @(); $bcdScenario.Calls = @()
        Assert-Eq (Invoke-DirectBootSilentOrFallback @{ HintVendor = "Dell" } $directDecision $realOpts) 0 "Dell proceeds to Advanced Boot when BcdStore cannot create the preferred entry"
        Assert-Eq $bcdScenario.CreateCount 1 "Dell attempts the preferred FAT registration exactly once"
        Assert-Eq ($bcdScenario.Reboots -join "|") "/r /o /f /t 0" "Dell never direct boots a generic or a different-partition entry"
        Assert-Eq $bcdScenario.Calls.Count 0 "Generic and sibling entries never reach BootNext scheduling"

        $directDecision.MatchedNvram = @()
        $bcdScenario.RawCalls = 0; $bcdScenario.Reboots = @()
        $bcdScenario.RawResult = @{ Success = $true; UnsafeToReboot = $false; Error = "" }
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 0 "Raw BootNext can succeed after both BCD creation providers refuse"
        Assert-Eq $bcdScenario.RawCalls 1 "Raw registration is attempted once after BCD refusal"
        Assert-Eq ($bcdScenario.Reboots -join "|") "/r /f /t 0" "Verified raw registration takes the direct boot route"

        $bcdScenario.Reboots = @()
        $bcdScenario.RawResult = @{ Success = $false; UnsafeToReboot = $true; Error = "Rollback could not be verified" }
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 1 "Unverified raw rollback aborts automatic reboot"
        Assert-Eq $bcdScenario.Reboots.Count 0 "Raw rollback failure suppresses both direct and fallback reboot"
        $bcdScenario.RawResult = $null

        $bcdScenario.Reboots = @(); $bcdScenario.WinreFails = $true
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 0 "BcdStore and WinRE failures fall through to BIOS setup"
        Assert-Eq ($bcdScenario.Reboots -join "|") "/r /o /f /t 0|/r /fw /f /t 0" "WinRE is attempted before BIOS setup"
        $directDecision.CanBootMenu = $false
        $bcdScenario.Reboots = @()
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 0 "Unavailable WinRE falls back to BIOS setup"
        Assert-Eq ($bcdScenario.Reboots -join "|") "/r /fw /f /t 0" "Unavailable WinRE skips the Advanced Boot command"

        $directDecision.MatchedNvram = @($staleNtfsNvram[0])
        $bcdScenario.Mode = "Unreadable"; $bcdScenario.Reads = 0; $bcdScenario.Reboots = @(); $bcdScenario.Calls = @()
        Assert-Eq (Invoke-DirectBootSilentOrFallback $mockSysHpFull $directDecision $realOpts) 1 "Unverifiable BootNext rollback fails safely"
        Assert-Eq $bcdScenario.Reboots.Count 0 "Unverifiable BootNext rollback suppresses reboot"
        Assert-True (-not ($bcdScenario.Calls -like "/deletevalue *")) "Unreadable BootNext prevents destructive rollback"
    }
    & {
        Initialize-UefiBootVariables
        Assert-True ([bool]("OneClickUsbFirmware.Variables" -as [type])) "UEFI variable interop compiles in C# 5 mode"
        $partGuid = [guid]"77770000-0000-0000-0000-000000000003"
        $efiPath = "\EFI\BOOT\BOOTX64.EFI"
        $option = New-GptEfiLoadOption 3 60061696 2015 $partGuid $efiPath
        $hd = 6 + [Text.Encoding]::Unicode.GetByteCount("OneClick USB Boot (BootNext)" + [char]0)
        $file = $hd + 42
        $fileLength = [BitConverter]::ToUInt16($option, $file + 2)
        Assert-Eq ([BitConverter]::ToUInt32($option, 0)) 1 "EFI load option marks the temporary boot entry active"
        Assert-Eq ([BitConverter]::ToUInt16($option, 4)) ($option.Length - $hd) "EFI load option records the complete device path length"
        Assert-Eq ([BitConverter]::ToString($option, $hd, 4)) "04-01-2A-00" "EFI HD node header"
        Assert-Eq ([BitConverter]::ToUInt32($option, $hd + 4)) 3 "EFI HD node partition number"
        Assert-Eq ([BitConverter]::ToUInt64($option, $hd + 8)) 60061696 "EFI HD node first LBA"
        Assert-Eq ([BitConverter]::ToUInt64($option, $hd + 16)) 2015 "EFI HD node size in sectors"
        Assert-Eq ([BitConverter]::ToString($option, $hd + 24, 16)) ([BitConverter]::ToString($partGuid.ToByteArray())) "EFI HD node GPT GUID byte order"
        Assert-Eq ([BitConverter]::ToString($option, $hd + 40, 4)) "02-02-04-04" "EFI GPT format and File Path node type"
        Assert-Eq ([Text.Encoding]::Unicode.GetString($option, $file + 4, $fileLength - 4)) ($efiPath + [char]0) "EFI file path is null-terminated UTF-16LE"
        Assert-Eq ([BitConverter]::ToString($option, $file + $fileLength, 4)) "7F-FF-04-00" "EFI device path terminates with End Entire"
        $mbrOption = New-MbrEfiLoadOption 2 60061696 65536 305419896 $efiPath
        $expectedMbrNode = "04-01-2A-00-02-00-00-00-00-78-94-03-00-00-00-00-00-00-01-00-00-00-00-00-78-56-34-12-00-00-00-00-00-00-00-00-00-00-00-00-01-01"
        Assert-Eq ([BitConverter]::ToString($mbrOption, $hd, 42)) $expectedMbrNode "MBR HD node matches the EFI byte layout"
        Assert-Eq ([BitConverter]::ToString($mbrOption, 0, $hd)) ([BitConverter]::ToString($option, 0, $hd)) "GPT and MBR have identical EFI load option headers"
        Assert-Eq ([BitConverter]::ToString($mbrOption, $file)) ([BitConverter]::ToString($option, $file)) "GPT and MBR have identical UTF-16 file and end nodes"
        $zeroSignatureRejected = $false
        try { $null = New-MbrEfiLoadOption 2 16 32 0 $efiPath } catch { $zeroSignatureRejected = $true }
        Assert-True $zeroSignatureRejected "Raw MBR EFI load option rejects the zero disk signature"
        $invalidPathRejected = $false
        try { $null = New-GptEfiLoadOption 3 16 32 $partGuid "\EFI\..\BOOTX64.EFI" } catch { $invalidPathRejected = $true }
        Assert-True $invalidPathRejected "Raw registration rejects a path traversing outside EFI"

        $uefi = @{
            Variables = @{
                BootOrder = [byte[]]@(0, 0, 4, 0)
                BootCurrent = [byte[]]@(1, 0)
                Boot0002 = [byte[]]@(99)
            }
            Writes = @()
            Fault = ""
        }
        function Get-UefiBootVariable([string]$name) {
            if (-not $uefi.Variables.ContainsKey($name)) { return @{ Error = 203; Bytes = [byte[]]@(); Attributes = 0 } }
            $attributes = if ($uefi.Fault -eq "Readback" -and $name -eq "BootNext") { 6 } else { 7 }
            return @{ Error = 0; Bytes = $uefi.Variables[$name]; Attributes = $attributes }
        }
        function Set-UefiBootVariable([string]$name, [byte[]]$data) {
            if ($name -notin @("Boot0003", "BootNext")) { throw "Unexpected attempt to write $name" }
            if ($null -eq $data) {
                $uefi.Writes += "Delete $name"
                if ($uefi.Fault -eq "DeleteFail" -and $name -eq "Boot0003") { return 5 }
                $uefi.Variables.Remove($name)
            } else {
                $uefi.Writes += "Write $name"
                if ($uefi.Fault -eq "DeleteFail" -and $name -eq "BootNext") { return 5 }
                $uefi.Variables[$name] = $data
                if ($uefi.Fault -eq "ReplacedSlot" -and $name -eq "BootNext") { $uefi.Variables.Boot0003 = [byte[]]@(55) }
            }
            return 0
        }

        $registered = Register-UefiBootNext $option
        Assert-True ($registered.Success -and $registered.Slot -eq "Boot0003") "Raw registration skips BootOrder, BootCurrent and existing orphan slots"
        Assert-Eq ($uefi.Writes -join "|") "Write Boot0003|Write BootNext" "Raw success writes one unused Boot option and BootNext"
        Assert-Eq ([BitConverter]::ToString($uefi.Variables.BootNext)) "03-00" "BootNext contains the selected slot as a little-endian UINT16"
        Assert-Eq ([BitConverter]::ToString($uefi.Variables.BootOrder)) "00-00-04-00" "Raw success preserves BootOrder"
        Assert-Eq ([BitConverter]::ToString($uefi.Variables.Boot0002)) "63" "Raw success preserves existing orphan Boot entries"

        $uefi.Writes = @()
        $pending = Register-UefiBootNext $option
        Assert-True (-not $pending.Success -and $pending.UnsafeToReboot) "Raw fallback preserves a pending BootNext and prevents automatic reboot"
        Assert-Eq $uefi.Writes.Count 0 "Pending BootNext prevents all variable writes"

        $uefi.Variables.Remove("BootNext")
        $uefi.Variables.Remove("Boot0003")
        $uefi.Fault = "Readback"
        $rolledBack = Register-UefiBootNext $option
        Assert-True (-not $rolledBack.Success -and -not $rolledBack.UnsafeToReboot) "BootNext read-back mismatch verifies rollback before permitting WinRE"
        Assert-Eq ($uefi.Writes -join "|") "Write Boot0003|Write BootNext|Delete BootNext|Delete Boot0003" "Raw rollback clears BootNext before removing the new option"
        Assert-True (-not $uefi.Variables.ContainsKey("BootNext") -and -not $uefi.Variables.ContainsKey("Boot0003")) "Raw rollback removes both values"

        $uefi.Fault = "DeleteFail"
        $failedRollback = Register-UefiBootNext $option
        Assert-True (-not $failedRollback.Success -and $failedRollback.UnsafeToReboot) "A raw option that could not be deleted marks automatic reboot unsafe"

        $uefi.Variables.Remove("Boot0003")
        $uefi.Writes = @()
        $uefi.Fault = "ReplacedSlot"
        $replacedSlot = Register-UefiBootNext $option
        Assert-True (-not $replacedSlot.Success -and $replacedSlot.UnsafeToReboot) "A concurrently replaced slot blocks reboot"
        Assert-Eq ($uefi.Writes -join "|") "Write Boot0003|Write BootNext" "Rollback preserves a replaced slot and its BootNext"
    }
    Write-Host "=== Hospital PC and failure matrix ===" -ForegroundColor Cyan
    & {
        Set-StrictMode -Version Latest
        $assets = @(
            @("H8-G2", "C1800000H8", "HP", "HP ProDesk 600 G2 TWR", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2", "UEFI"),
            @("H8-G3", "C1900000H8", "HP", "HP ProDesk 600 G3 MT", "i5-7500", "HP", "HP_PRODESK_G1_G5", "G3", "UEFI"),
            @("H8-uncertain", "C1800000H8", "HP", "", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2/G3", "UEFI"),
            @("H2-2023", "C2300000H2", "HP", "", "", "HP", "HP_G8_G9", "Desktop (H2)", "UEFI"),
            @("H2-2024", "C2400000H2", "HP", "", "i5-13500", "HP", "HP_G8_G9", "Elite Tower 800 G9", "UEFI"),
            @("H6-CSM", "C1600000H6", "HP", "HP ProDesk 600 G2 TWR", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2", "Legacy"),
            @("H1", "C2200000H1", "HP", "", "i5-11500", "HP", "HP_G8_G9", "Desktop (H1)", "UEFI"),
            @("H4", "C1400000H4", "HP", "HP ProDesk 600 G1 TWR", "i5-4590", "HP", "HP_PRODESK_G1_G5", "G1", "Legacy"),
            @("HS", "C1500000HS", "HP", "HP ProDesk 600 G1 TWR", "i5-4570", "HP", "HP_PRODESK_G1_G5", "G1", "Legacy"),
            @("H3-2013", "C1300000H3", "", "", "i5-3470", "HP", "HP_PRODESK_G1_G5", "Compaq Pro 6300", "Legacy"),
            @("H3-2024", "C2400000H3", "", "", "i5-13500", "HP", "HP_G8_G9", "Elite Tower 800 G9", "UEFI"),
            @("H3-conflict", "C2400000H3", "", "", "i7-3770", "Standard", "", "Desktop PC", "Legacy"),
            @("H0-mixed", "C1600000H0", "ASUSTeK", "", "i7-6700K", "ASUS", "", "Desktop PC", "UEFI"),
            @("H7-mixed", "C1700000H7", "", "", "", "Standard", "", "Desktop PC", "UEFI"),
            @("HD-G2-DM", "C1600000HD", "HP", "HP ProDesk 600 G2 DM", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2 DM", "UEFI"),
            @("HD-reused", "C1600000HD", "ASUSTeK", "", "", "ASUS", "", "Desktop PC", "UEFI"),
            @("S8", "C1900000S8", "Samsung", "DB400T8A", "i5-8500", "Samsung", "SAMSUNG_DB400T", "DB400T8A", "UEFI"),
            @("S9", "C2000000S9", "Samsung", "DB400T9A", "i5-9500", "Samsung", "SAMSUNG_DB400T", "DB400T9A", "UEFI"),
            @("S4-MBR", "C1100000S4", "Samsung", "", "i5-650", "Samsung", "SAMSUNG_LEGACY", "S4", "Legacy"),
            @("S5-MBR", "C1200000S5", "Samsung", "", "i5-2300", "Samsung", "SAMSUNG_LEGACY", "S5", "Legacy"),
            @("D1", "C2100000D1", "Dell", "OptiPlex 5070", "i5-9500", "Dell", "DELL_OPTIPLEX_70", "5070", "UEFI"),
            @("D8-RAID", "C2600000D8", "Dell", "", "", "Dell", "DELL_MODERN", "Desktop (D8)", "UEFI")
        )
        $oem949 = [Text.Encoding]::GetEncoding(949)
        function Get-SystemOemEncoding { return $oem949 }
        $koUnknown = U "\uC54C \uC218 \uC5C6\uC74C"
        $koCases = @($koBcd) + @(
            "---------------------", "$koId {44444444-4444-4444-4444-444444444444}",
            "$koDev $koUnknown", "$koPath \EFI\BOOT\BOOTX64.EFI", "$koDesc UEFI USB"
        )
        $koDiskLine = (U "\uB514\uC2A4\uD06C 10    \uC628\uB77C\uC778     16 GB     0 B       *")
        $wireData = [Convert]::ToBase64String($oem949.GetBytes(($koCases + $koDiskLine) -join [Environment]::NewLine))
        $writer = '$b=[Convert]::FromBase64String("' + $wireData + '");[Console]::OpenStandardOutput().Write($b,0,$b.Length)'
        $encodedWriter = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($writer))
        $wireResult = Invoke-NativeOem (Join-Path $PSHOME "powershell.exe") ("-NoProfile -EncodedCommand " + $encodedWriter)
        Assert-Eq $wireResult.ExitCode 0 "CP949 fixture is read through the real native process wrapper"
        $wireEntries = @(Parse-BcdFirmwareLines $wireResult.Lines)
        Assert-Eq $wireEntries[0].Description $koWinMgr "CP949 Windows Boot Manager labels decode correctly"
        Assert-Eq $wireEntries[2].Device $koUnknown "CP949 unknown device decodes correctly"
        Assert-Eq (@(Parse-DiskpartListDisk $wireResult.Lines)[0].Number) 10 "CP949 DiskPart online row is parsed"
        $readOnlyBatch = Join-Path $tmpRoot "Read only USB tool.bat"
        [IO.File]::Copy($batPath, $readOnlyBatch)
        [IO.File]::SetAttributes($readOnlyBatch, [IO.FileAttributes]::ReadOnly)
        $readOnlyResult = Invoke-NativeOem "cmd.exe" ('/d /c ""' + $readOnlyBatch + '" --help --no-pause"')
        Assert-Eq $readOnlyResult.ExitCode 0 "The real batch entry point runs from a read-only file"
        Assert-True ($readOnlyResult.StdOut -match "OneClick USB Booting Helper" -and
            ([IO.File]::GetAttributes($readOnlyBatch) -band [IO.FileAttributes]::ReadOnly)) "Read-only execution preserves the source attribute"

        $nativeSystem = Join-Path $tmpRoot "mock-system"
        $recoveryDir = Join-Path $nativeSystem "Recovery"
        [void][IO.Directory]::CreateDirectory($recoveryDir)
        [IO.File]::WriteAllText((Join-Path $recoveryDir "ReAgent.xml"), '<WindowsRE><InstallState state="1"/></WindowsRE>')
        $oldComputerName = $env:COMPUTERNAME
        $oldSelfPath = $env:SELF_PATH
        $oldStage = $env:ONECLICK_STAGED
        $asset = $null
        $bootNumbers = @()
        $diskNumbers = @()
        $fault = ""
        $matrixState = @{ Cases = 0; Unexpected = @(); CreateCount = 0; Reboots = @() }
        $basicType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}"
        $espRoot = $dPeEsp
        $payloadRoot = $dPeWim
        $generalRoot = $dPeData
        $dataRoot = $dData1

        foreach ($commandName in @("Get-CimInstance", "Get-Disk", "Get-Partition", "Get-Volume", "Get-PnpDeviceProperty")) {
            Set-Item -LiteralPath ("Function:local:" + $commandName) -Value {
                $commandUsed = $MyInvocation.MyCommand.Name
                if ($commandUsed -ne "Get-CimInstance") { $matrixState.Unexpected += $commandUsed }
                if ($fault -eq "ServiceDown") { throw "RPC server unavailable" }
                throw "Invalid CIM class"
            }
        }
        Set-Item -LiteralPath Function:local:Get-ItemProperty -Value {
            param($Path, $LiteralPath, $Name)
            if ($Path -like "*\System\BIOS") {
                return [PSCustomObject]@{ SystemManufacturer = $asset[2]; SystemProductName = $asset[3] }
            }
            if ($LiteralPath -like "*\CentralProcessor\0") { return @{ ProcessorNameString = $asset[4] } }
            if ($Name -eq "PEFirmwareType") { return @{ PEFirmwareType = if ($asset[8] -eq "UEFI") { 2 } else { 1 } } }
            if ($Name -eq "UEFISecureBootEnabled") { return @{ UEFISecureBootEnabled = [int]($asset[8] -eq "Legacy") } }
            throw "Mock registry key missing: $Path $LiteralPath"
        }
        Set-Item -LiteralPath Function:local:Confirm-SecureBootUEFI -Value {
            if ($asset[8] -eq "Legacy") { throw "Secure Boot unsupported in CSM" }
            return $false
        }
        function Get-SmbiosSystemInfo { return @{} }
        function Get-NativeFirmwareMode { return $asset[8] }
        function Get-NativeSystemDirectory { return $nativeSystem }
        function Get-NativeDiskList {
            foreach ($diskNumber in $diskNumbers) {
                $bus = switch ($diskNumber) { 10 { "RAID" } 14 { "File Backed Virtual" } default { "USB" } }
                $diskName = switch ($diskNumber) { 10 { "Intel VMD RTL9210" } 14 { "Microsoft Virtual Disk" } default { "Synthetic USB $diskNumber" } }
                [PSCustomObject]@{
                    Number = $diskNumber; BusType = $bus; FriendlyName = $diskName; Size = 16GB
                    IsOnline = $true; IsReadOnly = ($diskNumber -eq 15); IsRemovable = $true
                    UsbAncestor = ($diskNumber -ne 10); NeedsFallback = $false; Path = ""; ContainerId = ""
                    PnpDeviceId = ""; ArrivalState = "AfterBoot"
                }
            }
        }
        function Get-NativeDiskLayout($diskNumber) {
            $style = if ($diskNumber -eq 10 -and $asset[8] -eq "Legacy") { "MBR" } else { "GPT" }
            $parts = @(if ($diskNumber -ge 15) {
                $isBoot = $diskNumber -in $bootNumbers
                $partCount = if ($isBoot) { 3 } else { 1 }
                for ($n = 1; $n -le $partCount; $n++) {
                    [PSCustomObject]@{
                        PartitionNumber = $n; Offset = $n * 1GB; Size = 1GB; Guid = ""
                        GptType = if ($isBoot -and $n -eq 1) { $script:GptEfiGuid } else { $basicType }
                        IsActive = $false; MbrType = $null
                    }
                }
            })
            return @{ PartitionStyle = $style; Partitions = $parts }
        }
        function Get-NativeVolumeList {
            foreach ($diskNumber in $diskNumbers) {
                if ($diskNumber -lt 15) { continue }
                $roots = @(if ($diskNumber -in $bootNumbers) { $espRoot; $payloadRoot; $generalRoot } else { $dataRoot })
                for ($n = 1; $n -le $roots.Count; $n++) {
                    [PSCustomObject]@{
                        VolumePath = $roots[$n - 1]; PartitionNumber = $n
                        AccessPaths = @(if ($n -eq 2) { "Z:\" } elseif ($n -eq 3) { "Y:\" })
                        FileSystem = if ($diskNumber -notin $bootNumbers) { "NTFS" } else { @("FAT32", "NTFS", "exFAT")[$n - 1] }
                        FileSystemLabel = ""
                        Extents = @([PSCustomObject]@{ DiskNumber = $diskNumber; Offset = $n * 1GB })
                    }
                }
            }
        }
        function Get-NativeVolumeForPath($path) {
            if ($path -eq ($env:SystemDrive + "\")) { return @{ Extents = @([PSCustomObject]@{ DiskNumber = 10 }) } }
            if ($path -eq $env:SELF_PATH -and 15 -in $diskNumbers) { return @{ Extents = @([PSCustomObject]@{ DiskNumber = 15 }) } }
        }
        function Test-FsEntryExists($fullPath) {
            return ($fullPath -and $fullPath.StartsWith($tmpRoot + "\") -and
                ([IO.File]::Exists($fullPath) -or [IO.Directory]::Exists($fullPath)))
        }
        function Resolve-DosDeviceTarget($dosDeviceName) {
            if ($dosDeviceName -eq $espRoot) { return "\Device\HarddiskVolume151" }
        }
        function Invoke-WithEspMount {
            $matrixState.Unexpected += "ESP mount"
            throw "Tests only permit read-only inspection"
        }
        function Invoke-NativeOem($fileName, $arguments) {
            if ($fileName -eq "bcdedit.exe" -and $arguments -eq "/enum firmware") {
                if ($fault -eq "ServiceDown") { return @{ ExitCode = 0; Lines = $wireResult.Lines[0..4] } }
                return @{ ExitCode = 1; Lines = ($wireResult.Lines -replace 'partition=F:', 'partition=\Device\HarddiskVolume151') }
            }
            if ($fileName -eq "bcdedit.exe" -and $arguments -eq "/enum {current}") {
                $loader = if ($asset[8] -eq "Legacy") { "winload.exe" } else { "winload.efi" }
                return @{ ExitCode = [int]($fault -eq "ClassDamage"); Lines = @($loader, "recoverysequence {55555555-5555-5555-5555-555555555555}") }
            }
            $matrixState.Unexpected += "$fileName $arguments"
            throw "Unexpected native command: $fileName $arguments"
        }
        function New-FirmwareApplicationBcdObject($entryLabel) {
            if ($entryLabel -ne $script:FirmwareEntryLabel) { throw "Wrong BCD entry label" }
            $matrixState.CreateCount++
            return @{ Success = $false; Guid = ""; Error = $fault }
        }
        function Invoke-SafeRebootCore($arguments) {
            $matrixState.Reboots += $arguments
            return @{ Success = $true }
        }

        try {
            $env:SELF_PATH = "Y:\Tools\OneClick_USB_Boot.bat"
            $env:ONECLICK_STAGED = "0"
            foreach ($asset in $assets) {
                $env:COMPUTERNAME = $asset[1]
                foreach ($fault in @("ServiceDown", "ClassDamage")) {
                    foreach ($topology in @("None", "DataOnly", "OneBoot", "TwoBoot")) {
                        $label = "$($asset[0])/$fault/$topology"
                        $matrixState.Cases++
                        $bootNumbers = @(switch ($topology) { "OneBoot" { 15 } "TwoBoot" { 15; 16 } })
                        $diskNumbers = @(10; 14; $bootNumbers; if ($topology -eq "DataOnly") { 17 })
                        $snapshot = Get-UsbBootFullSnapshot $false
                        Assert-Eq $snapshot.SysInfo.HintVendor $asset[5] "$label vendor"
                        Assert-Eq $snapshot.SysInfo.GenFamily $asset[6] "$label BIOS family"
                        Assert-True ($snapshot.SysInfo.ModelName.Contains($asset[7])) "$label model"
                        Assert-Eq $snapshot.BiosDiag.BootMode.Mode $asset[8] "$label actual boot mode"
                        Assert-Eq $snapshot.BiosDiag.SecureBootState "Off" "$label stale CSM Secure Boot is ignored"
                        Assert-Eq $snapshot.Decision.MatchedNvram.Count 0 "$label failed or unrelated BCD entries are ignored"
                        $expectedDevices = @(if ($topology -eq "DataOnly") { 17 } else { $bootNumbers })
                        Assert-Eq (($snapshot.UsbInfo.PhysicalUsbList | ForEach-Object { $_.DiskNumber }) -join ",") ($expectedDevices -join ",") "$label excludes VMD and mounted VHDX"
                        $expectedRule = switch ($topology) { "OneBoot" { if ($asset[8] -eq "UEFI") { 2 } else { 4 } } "TwoBoot" { 3 } default { 1 } }
                        Assert-Eq $snapshot.Decision.Rule $expectedRule "$label USB decision"
                        if ($topology -eq "DataOnly") {
                            Assert-Eq $snapshot.Decision.ReasonCode "DATA_USB_ONLY" "$label never promotes a data-only disk"
                        } elseif ($bootNumbers.Count) {
                            $usb = $snapshot.UsbInfo.PhysicalUsbList[0]
                            Assert-Eq $usb.BestBootPartNum 1 "$label hidden FAT32 takes priority over NTFS"
                            Assert-Eq $usb.BestBootDevice 'partition=\Device\HarddiskVolume151' "$label uses hidden ESP device"
                            Assert-True ($usb.IsSelfHostUsb -and $usb.IsReadOnly -and -not $usb.IsMultiBoot) "$label identifies the offline read-only self-host USB"
                            if ($expectedRule -eq 2) {
                                $matrixState.Reboots = @()
                                $opts = Parse-CliOptions @("--delay", "0", "--no-pause")
                                $null = Invoke-DirectBootSilentOrFallback $snapshot.SysInfo $snapshot.Decision $opts
                                Assert-Eq ($matrixState.Reboots -join ",") "/r /o /f /t 0" "$label BcdStore failure falls back to WinRE"
                            } elseif ($expectedRule -eq 3) {
                                $expectedAction = if ($asset[8] -eq "UEFI") { "BOOT_MENU" } else { "BIOS_SETUP" }
                                Assert-Eq $snapshot.Decision.Action $expectedAction "$label two-disk fallback"
                            }
                        }
                    }
                }
            }
        } finally {
            $env:COMPUTERNAME = $oldComputerName
            $env:SELF_PATH = $oldSelfPath
            $env:ONECLICK_STAGED = $oldStage
        }
        Assert-Eq $matrixState.Cases 176 "Hospital matrix covers 22 profiles, two fault types and four USB topologies"
        Assert-True ($matrixState.CreateCount -gt 0) "Custom UEFI creation failure is exercised"
        Assert-Eq $matrixState.Unexpected.Count 0 "No matrix case runs a WMI-backed storage query, mount or native write"
    }

    Write-Host "=== Boot media profiles and Ventoy regression ===" -ForegroundColor Cyan
    & {
        function New-TestBootRoot([string]$name, [string[]]$files) {
            $root = Join-Path $tmpRoot $name
            foreach ($relativePath in $files) {
                $fullPath = Join-Path $root $relativePath
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $fullPath))
                [IO.File]::WriteAllText($fullPath, "test fixture")
            }
            return $root
        }

        $efi = "\EFI\BOOT\BOOTX64.EFI"
        $mbrSignature = [uint32]305419896
        $ventoyData = New-TestBootRoot "ventoy-data" @("ventoy\ventoy.json", "Win11.iso", "WinPE.iso")
        $ventoyEsp = New-TestBootRoot "ventoy-efi" @("EFI\BOOT\BOOTX64.EFI", "EFI\BOOT\mmx64.efi", "ENROLL_THIS_KEY_IN_MOKMANAGER.cer")
        $linuxRoot = New-TestBootRoot "linux-live" @("live\vmlinuz", "EFI\BOOT\BOOTX64.EFI", "EFI\BOOT\shimx64.efi", "EFI\BOOT\grubx64.efi")
        $windowsEsp = New-TestBootRoot "windows-to-go-esp" @("EFI\BOOT\BOOTX64.EFI", "EFI\Microsoft\Boot\bootmgfw.efi")
        $windowsRoot = New-TestBootRoot "windows-to-go" @("Windows\System32\winload.efi")
        $signing = @{ Ventoy = "Signed"; RufusDriver = "Signed"; OfflineChecks = 0 }
        function Test-MicrosoftUefiCaSignature([string]$efiFilePath) {
            $signing.OfflineChecks++
            return ($signing.Ventoy -eq "RootUntrusted" -and $efiFilePath -eq ($ventoyEsp + $efi))
        }
        function Get-AuthenticodeSignature {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSAvoidOverwritingBuiltInCmdlets", "", Justification = "Scoped fixture for EFI Authenticode results")]
            param([string]$LiteralPath)

            if (($LiteralPath.StartsWith($ventoyEsp) -and $signing.Ventoy -eq "Unsigned") -or
                ($LiteralPath -like "*\EFI\Rufus\*" -and $signing.RufusDriver -eq "Unsigned")) {
                return [PSCustomObject]@{ Status = "NotSigned"; SignerCertificate = $null }
            }
            if ($LiteralPath -like "*\bootmgfw.efi") {
                return [PSCustomObject]@{
                    Status = "Valid"; SignerCertificate = @{ Issuer = "CN=Microsoft Windows Production PCA 2011"; Subject = "CN=Microsoft Windows" }
                }
            }
            if ($LiteralPath.StartsWith($ventoyEsp) -and $signing.Ventoy -in @("RootUntrusted", "BadDigest")) {
                $resultStatus = if ($signing.Ventoy -eq "RootUntrusted") { "UnknownError" } else { "HashMismatch" }
                return [PSCustomObject]@{
                    Status = $resultStatus
                    SignerCertificate = @{ Issuer = "CN=Microsoft Corporation UEFI CA 2011"; Subject = "CN=Microsoft Windows UEFI Driver Publisher" }
                }
            }
            if ($LiteralPath.StartsWith($ventoyEsp) -or $LiteralPath -like "*\shimx64.efi" -or $LiteralPath -like "*\rufus_*") {
                return [PSCustomObject]@{
                    Status = "Valid"; SignerCertificate = @{ Issuer = "CN=Microsoft Corporation UEFI CA 2011, O=Microsoft Corporation"; Subject = "CN=Microsoft Windows UEFI Driver Publisher" }
                }
            }
            return [PSCustomObject]@{ Status = "NotSigned"; SignerCertificate = $null }
        }

        $mbrData = [PSCustomObject]@{
            PartitionNumber = 1; DriveLetter = "V"; Size = 28GB; Offset = 1MB; MbrType = 7; GptType = ""
            AccessPaths = @(); Guid = ""; MockFileSystem = "exFAT"; MockLabel = "Ventoy"; MockProbeRoot = $ventoyData
        }
        $mbrEsp = [PSCustomObject]@{
            PartitionNumber = 2; DriveLetter = ""; Size = 32MB; Offset = 28GB; MbrType = 239; GptType = ""
            DiskSignature = $mbrSignature; AccessPaths = @(); Guid = ""; MockFileSystem = "FAT16"
            MockLabel = "VTOYEFI"; MockNtDevice = "partition=\Device\HarddiskVolume97"; MockProbeRoot = $ventoyEsp
        }
        $ventoyDisk = [PSCustomObject]@{
            Number = 97; FriendlyName = "Ventoy Test USB"; Size = 32GB; PartitionStyle = "MBR"; IsReadOnly = $false
            MockPartitions = @($mbrData, $mbrEsp)
        }
        $ventoyInfo = Get-PhysicalUsbInfo @($ventoyDisk) @() $false
        $ventoyUsb = $ventoyInfo.PhysicalUsbList[0]
        $nvram = @(
            [PSCustomObject]@{ Identifier = "{44444444-1111-1111-1111-111111111111}"; Device = "partition=V:"; Path = "\EFI\BOOT\BOOTX64.EFI"; Description = "Ventoy Partition 1"; MatchTier = 1; IsExact = $true }
            [PSCustomObject]@{ Identifier = "{55555555-1111-1111-1111-111111111111}"; Device = "partition=\Device\HarddiskVolume97"; Path = $efi; Description = "Ventoy Partition 2"; MatchTier = 1; IsExact = $true }
        )
        Assert-Eq $ventoyUsb.BootMediaDetail "MBR" "Ventoy detail identifies its MBR layout"
        Assert-Eq $ventoyUsb.BestBootFs "FAT16" "Hidden VTOYEFI uses FAT16 as the selected boot filesystem"
        Assert-Eq $ventoyUsb.BestBootPartNum 2 "Ventoy selects the hidden EFI partition"
        Assert-True (-not $ventoyUsb.IsMultiBoot) "Ventoy ISO menus describe one firmware entry point"
        Assert-True $ventoyUsb.VentoySecureBootMarkers "Ventoy MOK certificate and manager are found on VTOYEFI"
        Assert-Eq $ventoyUsb.SecureBootSignStatus "SignedUefiCa" "VTOYEFI loader is checked through Authenticode"
        $ventoyNative = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $ventoyInfo $nvram 1
        Assert-Eq $ventoyNative.Action "DIRECT_USB_BOOT" "A single Ventoy disk with multiple NVRAM entries stays on Rule 2"
        Assert-Eq $ventoyNative.DirectBootPath "Native NVRAM" "The exact VTOYEFI native entry wins"
        Assert-Eq (Select-PreferredNativeNvramEntry $ventoyUsb $nvram $mockSysHp).Identifier $nvram[1].Identifier "Ventoy never selects a native entry pointing at its data volume"
        Assert-Eq ($ventoyNative.DirectBootFallbacks -join "|") "BCD|UEFI Variable MBR" "Ventoy reports BCD and MBR BootNext as fallbacks"

        $secureDiag = [PSCustomObject]@{
            BootMode = $diagCleanUefi.BootMode; SecureBootState = "On"; ThirdPartyUefiCaDisabled = $false
            IsConfirmedBlocked = $false; CanBootMenu = $true
        }
        $signedVentoy = Resolve-UsbBootDecision $mockSysHp $secureDiag $ventoyInfo @() 1
        Assert-Eq $signedVentoy.Rule 2 "Ventoy signed shim with an allowed third-party CA uses Rule 2"
        $ventoyUsb.VentoySecureBootMarkers = $false
        Assert-Eq (Resolve-UsbBootDecision $mockSysHp $secureDiag $ventoyInfo @() 1).ReasonCode "SECUREBOOT_VENTOY_MOK_FILES_MISSING" "Missing Ventoy MOK files are identified separately"
        $ventoyUsb.VentoySecureBootMarkers = $true
        $secureDiag.ThirdPartyUefiCaDisabled = $true
        $blockedVentoy = Resolve-UsbBootDecision $mockSysHp $secureDiag $ventoyInfo @() 1
        Assert-Eq $blockedVentoy.Rule 4 "Secure Boot with third-party CA disabled uses Rule 4"
        Assert-Eq $blockedVentoy.ReasonCode "SECUREBOOT_3RDPARTY_CA_OFF" "Ventoy reports the disabled CA policy"
        $secureDiag.ThirdPartyUefiCaDisabled = $false
        $signing.Ventoy = "Unsigned"
        $unsignedVentoyInfo = Get-PhysicalUsbInfo @($ventoyDisk) @() $false
        $unsignedVentoy = Resolve-UsbBootDecision $mockSysHp $secureDiag $unsignedVentoyInfo @() 1
        Assert-Eq $unsignedVentoy.Rule 4 "Unsigned Ventoy uses Rule 4 under Secure Boot"
        Assert-Eq $unsignedVentoy.ReasonCode "SECUREBOOT_VENTOY_UNSIGNED" "Ventoy reports the unsigned loader"
        $signing.Ventoy = "RootUntrusted"
        $offlineVentoy = Get-PhysicalUsbInfo @($ventoyDisk) @() $false
        Assert-Eq (Resolve-UsbBootDecision $mockSysHp $secureDiag $offlineVentoy @() 1).Rule 2 "An independently verified UEFI CA signature works without the Windows trust root"
        Assert-Eq $signing.OfflineChecks 1 "Only the errored VTOYEFI boot loader needs offline verification"
        $signing.Ventoy = "BadDigest"
        Assert-Eq (Get-EfiSecureBootSignStatus ($ventoyEsp + $efi)) "Unsigned" "An EFI hash mismatch stays blocked even when the issuer name is Microsoft"
        Assert-Eq $signing.OfflineChecks 1 "A modified EFI binary never reaches the trust-root fallback"
        $signing.Ventoy = "Signed"

        $nativeDisk = @{ IsOnline = $true; LogicalSectorSize = 4096 }
        $mbrLayout = @{
            PartitionStyle = "MBR"; DiskSignature = $mbrSignature
            Partitions = @([PSCustomObject]@{ PartitionNumber = 2; Offset = 28GB; Size = 32MB; MbrType = 239 })
        }
        $mbrBootOption = New-UsbEfiLoadOptionForLayout $ventoyUsb $nativeDisk $mbrLayout
        $expectedOption = New-MbrEfiLoadOption 2 7340032 8192 $mbrSignature $efi
        Assert-Eq ([BitConverter]::ToString($mbrBootOption)) ([BitConverter]::ToString($expectedOption)) "MBR fallback uses the verified FAT16 geometry and native sector size"
        $mbrLayout.DiskSignature = 0
        Assert-True ($null -eq (New-UsbEfiLoadOptionForLayout $ventoyUsb $nativeDisk $mbrLayout)) "MBR registration rejects a zero signature read from disk"
        $mbrLayout.DiskSignature = $mbrSignature + 1
        Assert-True ($null -eq (New-UsbEfiLoadOptionForLayout $ventoyUsb $nativeDisk $mbrLayout)) "MBR registration rejects a changed disk signature"

        $gptEsp = $mbrEsp.PSObject.Copy()
        $gptEsp.MbrType = $null
        $gptEsp.GptType = $script:GptEfiGuid
        $gptEsp.Guid = "{d7ac781b-674b-4b9b-817c-e961c4079340}"
        $gptEsp.MockLabel = ""
        $gptEsp.MockFileSystem = "FAT32"
        $gptVentoy = $ventoyDisk.PSObject.Copy()
        $gptVentoy.PartitionStyle = "GPT"
        $gptVentoy.MockPartitions = @($mbrData, $gptEsp)
        $gptVentoyInfo = Get-PhysicalUsbInfo @($gptVentoy) @() $false
        $gptVentoyDecision = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $gptVentoyInfo @() 1
        Assert-Eq $gptVentoyDecision.TargetUsb.BootMediaDetail "GPT" "Ventoy detects the 32 MiB GPT EFI partition with sibling data evidence"
        Assert-Eq ($gptVentoyDecision.DirectBootFallbacks -join "|") "UEFI Variable GPT" "GPT Ventoy reports the GPT variable fallback"

        $linuxPartition = [PSCustomObject]@{
            PartitionNumber = 1; DriveLetter = "L"; Size = 1GB; MbrType = $null; GptType = $script:GptEfiGuid
            AccessPaths = @(); Guid = ""; MockFileSystem = "FAT32"; MockLabel = "Linux"; MockProbeRoot = $linuxRoot
        }
        $linuxDisk = [PSCustomObject]@{
            Number = 98; FriendlyName = "Linux Test USB"; Size = 1GB; PartitionStyle = "GPT"; IsReadOnly = $false
            MockPartitions = @($linuxPartition)
        }
        $linuxInfo = Get-PhysicalUsbInfo @($linuxDisk) @() $false
        $linuxDecision = Resolve-UsbBootDecision $mockSysHp $secureDiag $linuxInfo @() 1
        Assert-Eq $linuxDecision.TargetUsb.BestEfiRelPath "\EFI\BOOT\shimx64.efi" "Linux Secure Boot selects the signed shim over the standard EFI entry"
        $secureDiag.ThirdPartyUefiCaDisabled = $true
        Assert-Eq (Resolve-UsbBootDecision $mockSysHp $secureDiag $linuxInfo @() 1).Rule 4 "Linux shim respects third-party CA policy"
        $secureDiag.ThirdPartyUefiCaDisabled = $false

        $windowsPartition = $linuxPartition.PSObject.Copy()
        $windowsPartition.MockProbeRoot = $windowsEsp
        $windowsPayload = $mbrData.PSObject.Copy()
        $windowsPayload.PartitionNumber = 2
        $windowsPayload.MockLabel = "Windows"
        $windowsPayload.MockFileSystem = "NTFS"
        $windowsPayload.MockProbeRoot = $windowsRoot
        $windowsPayload.MbrType = $null
        $windowsDisk = $linuxDisk.PSObject.Copy()
        $windowsDisk.MockPartitions = @($windowsPartition, $windowsPayload)
        $windowsInfo = Get-PhysicalUsbInfo @($windowsDisk) @() $false
        $windowsDecision = Resolve-UsbBootDecision $mockSysHp $secureDiag $windowsInfo @() 1
        Assert-Eq $windowsDecision.TargetUsb.SecureBootSignStatus "SignedWindowsPca" "Windows To Go uses the signed Microsoft boot manager"
        Assert-Eq $windowsDecision.Rule 2 "Windows To Go signed with Windows PCA directly boots under Secure Boot"

        $ventoyWithIndependentOs = $ventoyDisk.PSObject.Copy()
        $separateLinuxPartition = $linuxPartition.PSObject.Copy()
        $separateLinuxPartition.PartitionNumber = 3
        $ventoyWithIndependentOs.MockPartitions = @($mbrData, $mbrEsp, $separateLinuxPartition)
        $multiOsInfo = Get-PhysicalUsbInfo @($ventoyWithIndependentOs) @() $false
        Assert-Eq (Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $multiOsInfo $nvram 1).ReasonCode "SINGLE_USB_MULTIBOOT" "Ventoy with an independent EFI loader uses the boot menu"

        $rufusSignedInfo = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false
        Assert-Eq $rufusSignedInfo.PhysicalUsbList[0].SecureBootSignStatus "SignedUefiCa" "Rufus checks both signed FAT shim and NTFS driver"
        $signing.RufusDriver = "Unsigned"
        $rufusUnsignedDriver = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false
        Assert-Eq (Resolve-UsbBootDecision $mockSysHp $secureDiag $rufusUnsignedDriver @() 1).ReasonCode "SECUREBOOT_UEFI_NTFS" "Unsigned Rufus NTFS driver blocks the signed shim under Secure Boot"
        $signing.RufusDriver = "Signed"

        $profiles = @(
            @{ Info = $ventoyInfo; Profile = "Ventoy"; Rule = 2 }
            @{ Info = Get-PhysicalUsbInfo @($mockPhoenixUsb) @() $false; Profile = "StandardWinPE"; Rule = 2 }
            @{ Info = Get-PhysicalUsbInfo @($mockRufusUsb) @() $false; Profile = "RufusUefiNtfs"; Rule = 2 }
            @{ Info = $linuxInfo; Profile = "LinuxLiveOrGrub"; Rule = 2 }
            @{ Info = $windowsInfo; Profile = "WindowsToGo"; Rule = 2 }
            @{ Info = $multiOsInfo; Profile = "MultiOsBootManager"; Rule = 3 }
            @{ Info = Get-PhysicalUsbInfo @($mockLegacyUsb) @() $false; Profile = "LegacyMbrOnly"; Rule = 4 }
        )
        foreach ($fixture in $profiles) {
            Assert-Eq $fixture.Info.PhysicalUsbList[0].BootMediaProfile $fixture.Profile "$($fixture.Profile) detected"
            $mediaDecision = Resolve-UsbBootDecision $mockSysHp $diagCleanUefi $fixture.Info @() 1
            Assert-Eq $mediaDecision.Rule $fixture.Rule "$($fixture.Profile) decision rule"
        }

        function Resolve-DosDeviceTarget([string]$dosDeviceName) {
            if ($dosDeviceName -eq "V:") { return "\Device\HarddiskVolume97" }
        }
        Assert-Eq (Get-BcdPartitionIdentity "partition=V:") (Get-BcdPartitionIdentity "partition=\Device\HarddiskVolume97") "BCD read-back matches a drive letter to the verified NT volume"
        Assert-Eq (Get-BcdPartitionIdentity "\Device\HarddiskVolume98") "\Device\HarddiskVolume98" "BCD read-back preserves a different partition identity"
        Assert-Eq (Get-BcdPartitionIdentity "unknown") "" "BCD read-back rejects unresolved device tokens"

        & {
            $registration = @{ Commands = @(); TargetId = "{66666666-1111-1111-1111-111111111111}" }
            function New-FirmwareApplicationBcdObject { return @{ Success = $true; Guid = $registration.TargetId } }
            function Remove-StaleToolFirmwareEntries {}
            function Set-VerifiedBootSequence { return @{ Success = $true } }
            function Invoke-SafeRebootCore { throw "The engine tried to reboot without -Reboot" }
            function Invoke-NativeOem([string]$fileName, [string]$arguments) {
                if ($fileName -ne "bcdedit.exe") { throw "Unexpected native command: $fileName" }
                $registration.Commands += $arguments
                if ($arguments -eq "/enum $($registration.TargetId)") {
                    return @{
                        ExitCode = 0; Lines = @("---------------", "identifier $($registration.TargetId)",
                            "device partition=V:", "path $efi", "description Ventoy Test")
                    }
                }
                return @{ ExitCode = 0; Lines = @() }
            }

            $staged = Invoke-OneClickDirectUsbBoot $mockSysHp $signedVentoy
            Assert-True ($staged.Success -and $staged.Registered -and -not $staged.RebootResult) "The shared API schedules a verified FAT16 target without reboot by default"
            Assert-Eq $staged.Method "BCD" "The shared API reports the selected BCD path"
            Assert-True ($registration.Commands -contains ("/set " + $registration.TargetId + " device partition=\Device\HarddiskVolume97")) "BCD registers hidden VTOYEFI by NT device before reading back its drive-letter alias"
        }

        & {
            function Invoke-DirectUsbEfiBootSetup { return @{ Success = $false; UnsafeToReboot = $false; Error = "Mock BcdStore failure" } }
            function Invoke-UefiVariableUsbBootSetup { return @{ Success = $true; UnsafeToReboot = $false; Error = "" } }
            function Invoke-SafeRebootCore { throw "The engine tried to reboot without -Reboot" }
            $staged = Invoke-OneClickDirectUsbBoot $mockSysHp $signedVentoy
            Assert-Eq $staged.Method "UEFI Variable MBR" "The shared API uses the MBR variable route after BCD refusal"
            Assert-True ($staged.Success -and $staged.Registered -and -not $staged.RebootResult) "A verified MBR variable registration completes the one-time boot API"
        }
    }
} finally {
    $testDirectory = Get-Item -LiteralPath $tmpRoot -ErrorAction SilentlyContinue
    if ($testDirectory -and $testDirectory.Parent.FullName -eq $repoRoot -and
        -not ($testDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $testDirectory.FullName -Recurse -Force
    }
}

# ------------------------------------------------------------------------------
# 4. Vendor BIOS Cross-Verification & CLI Option Parsing
# ------------------------------------------------------------------------------
Write-Host "`n=== 4. Vendor BIOS Parsers & CLI Options ===" -ForegroundColor Cyan
& {
    $strings = [Text.Encoding]::ASCII.GetBytes(("Dell Inc.", "OptiPlex 7010", "1.0") -join [char]0)
    $records = [byte[]](@(1, 7, 0, 0, 1, 2, 3) + $strings + @(0, 0, 127, 4, 0, 0, 0, 0))
    $rawSmbios = [byte[]](@(0, 3, 5, 0) + [BitConverter]::GetBytes([uint32]$records.Length) + $records)
    $identity = ConvertFrom-RawSmbios $rawSmbios
    Assert-Eq $identity.SystemManufacturer "Dell Inc." "RSMB decodes the Type 1 manufacturer"
    Assert-Eq $identity.SystemProductName "OptiPlex 7010" "RSMB decodes the Type 1 product name"
    Assert-Eq (ConvertFrom-RawSmbios $rawSmbios[0..12]).Count 0 "RSMB rejects a truncated table"

    $fixture = @{ Bios = @{ SystemProductName = "System Product Name"; BIOSVersion = "1.2.3" }; SecureBoot = 0; DeviceGuardCalls = 0 }
    function Get-SmbiosSystemInfo { return $identity }
    Set-Item -LiteralPath Function:local:Get-ItemProperty -Value {
        param($Path, $LiteralPath, $Name)
        if ($Path -like "*\System\BIOS") { return [PSCustomObject]$fixture.Bios }
        if ($LiteralPath -like "*\CentralProcessor\0" -and $Name -eq "ProcessorNameString") {
            return @{ ProcessorNameString = " Intel(R) Core(TM) i5-12500 " }
        }
        if ($Path -like "*\SecureBoot\State") { return @{ UEFISecureBootEnabled = $fixture.SecureBoot } }
        throw "Unexpected registry path: $Path $LiteralPath"
    }
    Set-Item -LiteralPath Function:local:Get-CimInstance -Value {
        param($ClassName)
        if ($ClassName -eq "Win32_DeviceGuard") {
            $fixture.DeviceGuardCalls++
            return @{ AvailableSecurityProperties = @(2) }
        }
        throw "Unexpected CIM class: $ClassName"
    }
    function Get-BootModeDiagnostics { return @{ IsUefi = $true; Mode = "UEFI"; CanBootMenu = $true; Signals = @() } }
    Set-Item -LiteralPath Function:local:Confirm-SecureBootUEFI -Value { return $false }

    $systemInfo = Get-SystemInfo
    Assert-Eq $systemInfo.Vendor "Dell" "Missing registry vendor is filled from RSMB"
    Assert-Eq $systemInfo.ModelName "OptiPlex 7010" "RSMB replaces a placeholder registry model"
    Assert-Eq $systemInfo.CpuName "Intel(R) Core(TM) i5-12500" "CPU name comes from the registry"
    Assert-Eq $systemInfo.BiosVersion "1.2.3" "BIOS version comes from the registry"
    $fixture.Bios.SystemProductName = "OptiPlex 7020"
    Assert-Eq (Get-SystemInfo).ModelName "OptiPlex 7020" "A substantive registry model takes precedence"

    $secureDiag = Get-BiosDiagnostics @{ Vendor = "Standard"; HintVendor = "Standard" } @() @()
    Assert-Eq $secureDiag.SecureBootState "Off" "DeviceGuard capability 2 cannot override Secure Boot Off"
    Assert-Eq $secureDiag.SecureBootConfidence "CrossConfirmed" "Secure Boot requires two agreeing sources for cross-confirmation"
    Assert-Eq $fixture.DeviceGuardCalls 0 "DeviceGuard is not queried for Secure Boot"
    $fixture.SecureBoot = $null
    Assert-Eq (Get-BiosDiagnostics @{ Vendor = "Standard"; HintVendor = "Standard" } @() @()).SecureBootConfidence "SingleSource" "Missing registry Secure Boot value is not treated as Off"
}
$hpMock = @(
    [PSCustomObject]@{ Name = "USB Storage Boot"; CurrentValue = "*Unchecked,Checked"; Value = "" },
    [PSCustomObject]@{ Name = "Fast Boot"; CurrentValue = "Checked,*Unchecked"; Value = "" },
    [PSCustomObject]@{ Name = "Secure Boot"; CurrentValue = "*Checked,Unchecked"; Value = "" }
)
$hpDiag = Resolve-HpBiosDiagnostics $hpMock @()
Assert-Eq $hpDiag.UsbState "Disabled" "HP G8/G9 '*Unchecked' parsed as Disabled"
Assert-Eq $hpDiag.FastBootWarn $false "HP '*Unchecked' Fast Boot is false"
Assert-Eq $hpDiag.SecureBootWmi "On" "HP '*Checked' Secure Boot is On"

$dellMock = @(
    [PSCustomObject]@{ AttributeName = "EnableUsbBootSupport"; CurrentValue = "1"; PossibleValues = @("0","1"); PossibleValuesDescription = @("Disable","Enable") },
    [PSCustomObject]@{ AttributeName = "Fastboot"; CurrentValue = "Minimal"; PossibleValues = $null; PossibleValuesDescription = $null }
)
$dellDiag = Resolve-DellBiosDiagnostics $dellMock
Assert-Eq $dellDiag.UsbState "Enabled" "Dell numeric enum mapped to Enabled"
Assert-Eq $dellDiag.FastBootWarn $true "Dell Fastboot=Minimal triggers warning"

$optsDefault = Parse-CliOptions @()
Assert-Eq $optsDefault.DelaySeconds 7 "Default countdown is 7 seconds"

$opts1 = Parse-CliOptions @("--dry-run", "--delay", "3", "--no-pause")
Assert-Eq $opts1.DryRun $true "CLI --dry-run parsed"
Assert-Eq $opts1.DelaySeconds 3 "CLI --delay 3 parsed"
Assert-Eq $opts1.NoPause $true "CLI --no-pause parsed"

$opts2 = Parse-CliOptions @("/status", "/delay=999")
Assert-Eq $opts2.Status $true "CLI /status parsed"
Assert-Eq $opts2.DelaySeconds 60 "CLI /delay clamped to max 60s"
Assert-Eq $opts2.UnknownArg "" "Valid CLI options leave UnknownArg empty"

$opts3 = Parse-CliOptions @("--statu")
Assert-Eq $opts3.UnknownArg "--statu" "Typo CLI flag (--statu) captured in UnknownArg to prevent accidental reboot"

$opts4 = Parse-CliOptions @("--delay", "abc")
Assert-Eq $opts4.UnknownArg "--delay" "Invalid --delay value captured in UnknownArg"
Assert-Eq (Parse-CliOptions @("--delay", "99999999999999999999999999")).DelaySeconds 60 "CLI space-separated large delay is bounded without overflow"
Assert-Eq (Parse-CliOptions @("--delay=99999999999999999999999999")).DelaySeconds 60 "CLI equals-form large delay is bounded without overflow"

# ------------------------------------------------------------------------------
# 5. Live System Authenticode Check & End-to-End Subprocess Smoke Test
# ------------------------------------------------------------------------------
Write-Host "`n=== 5. Live Authenticode & CLI Subprocess Smoke Test ===" -ForegroundColor Cyan
$winBootMgfw = Join-Path $env:SystemRoot "Boot\EFI\bootmgfw.efi"
if (Test-Path -LiteralPath $winBootMgfw) {
    Assert-Eq (Get-EfiSecureBootSignStatus $winBootMgfw) "SignedWindowsPca" "Windows bootmgfw.efi verified as SignedWindowsPca"
    Assert-True (-not (Test-MicrosoftUefiCaSignature $winBootMgfw)) "Cache-only Authenticode verifier distinguishes the Windows PCA from third-party UEFI CAs"
}

$helpRun = Invoke-NativeOem "cmd.exe" ('/c ""' + $batPath + '" --help"')
Assert-Eq $helpRun.ExitCode 0 "OneClick_USB_Boot.bat --help exits 0"
Assert-True (($helpRun.StdOut + $helpRun.StdErr) -match "OneClick USB Booting Helper") "OneClick_USB_Boot.bat --help prints header"

$testPowerShell = Join-Path $PSHOME "powershell.exe"

$manifest = Get-Content -LiteralPath (Join-Path $repoRoot "engine-manifest.json") -Raw | ConvertFrom-Json
$engineLoader = @'
$ErrorActionPreference = "Stop"
$root = __REPO_ROOT__
$manifest = Get-Content -LiteralPath (Join-Path $root "engine-manifest.json") -Raw | ConvertFrom-Json
$loaded = @(foreach ($module in $manifest.modules) { . (Join-Path $root $module) })
$missing = @($manifest.publicFunctions | Where-Object { -not (Get-Command -Name $_ -CommandType Function -ErrorAction SilentlyContinue) })
if ($loaded.Count -or $missing.Count -or (Get-Command -Name Start-OneClickUsbMain -ErrorAction SilentlyContinue)) { exit 1 }
[Console]::WriteLine($script:OneClickUsbEngineApiVersion + "/" + $manifest.publicFunctions.Count)
'@
$engineLoader = $engineLoader.Replace("__REPO_ROOT__", "'" + $repoRoot.Replace("'", "''") + "'")
$engineLoaderArgs = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($engineLoader))
$engineLoaderRun = Invoke-NativeOem $testPowerShell $engineLoaderArgs
Assert-Eq $engineLoaderRun.ExitCode 0 "Engine modules load in a fresh process without executing CLI code"
Assert-Eq $engineLoaderRun.StdOut.Trim() "1.0/17" "Engine API version and all 17 public functions are available"
Assert-Eq $manifest.engineVersion (Get-Content -LiteralPath (Join-Path $repoRoot "VERSION") -Raw).Trim() "Engine manifest matches the distribution version"

$cliEncoding = [Text.UTF8Encoding]::new($false, $true)
$statusCommand = '/d /c ""' + $batPath + '" --status --json --target-disk 2147483647 --no-pause --delay 0"'
$statusRun = Invoke-NativeOem "cmd.exe" $statusCommand -stdoutEncoding $cliEncoding
$statusJson = ConvertFrom-Json -InputObject $statusRun.StdOut
Assert-Eq $statusRun.ExitCode 0 "--status --json exits successfully with a missing target"
Assert-Eq $statusJson.ApiVersion $manifest.apiVersion "--status --json returns one JSON document with the API version"
Assert-Eq $statusJson.Snapshot.TargetDisk 2147483647 "The batch wrapper forwards target-disk with more than four arguments"
Assert-Eq $statusJson.Snapshot.Decision.ReasonCode "TARGET_USB_NOT_FOUND" "Target selection never falls back to another USB"

$dryRun = Invoke-NativeOem "cmd.exe" ('/d /c ""' + $batPath + '" --dry-run --json --target-disk 2147483647"') -stdoutEncoding $cliEncoding
$dryJson = ConvertFrom-Json -InputObject $dryRun.StdOut
Assert-Eq $dryRun.ExitCode 1 "--dry-run --json retains the Rule 1 exit code"
Assert-Eq $dryJson.Mode "dry-run" "--dry-run --json returns a JSON result even on Rule 1"

$textStatus = Invoke-NativeOem "cmd.exe" ('/d /c ""' + $batPath + '" --status --target-disk 2147483647 --no-pause"') -stdoutEncoding $cliEncoding
Assert-Eq $textStatus.ExitCode 0 "--status --no-pause exits successfully with a missing target"
Assert-True ($textStatus.StdOut -match 'Rule 1 -> WARN_NO_USB \(TARGET_USB_NOT_FOUND\)') "--status --no-pause prints the diagnostic result in the caller"
$textDryRun = Invoke-NativeOem "cmd.exe" ('/d /c ""' + $batPath + '" --dry-run --target-disk 2147483647 --no-pause"') -stdoutEncoding $cliEncoding
Assert-Eq $textDryRun.ExitCode 1 "--dry-run --no-pause retains the Rule 1 exit code"
Assert-True ($textDryRun.StdOut -match 'Disk 2147483647 is not a detected USB disk\.') "--dry-run --no-pause prints the missing target in the caller"

$pipeScript = '[Console]::Out.Write(("a" * 131072)); [Console]::Error.Write(("b" * 131072)); [Console]::Out.Write([Console]::In.ReadToEnd().Length)'
$pipeArgs = "-NoProfile -EncodedCommand " + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($pipeScript))
$pipeRun = Invoke-NativeOem $testPowerShell $pipeArgs ("c" * 131072) 10000
Assert-Eq $pipeRun.ExitCode 0 "Native wrapper drains stdout and stderr while supplying stdin"
Assert-True ($pipeRun.StdOut.EndsWith("131072") -and $pipeRun.StdErr.Length -eq 131072) "Native wrapper preserves all bytes in both pipes"

$blockedInputScript = '[Threading.Thread]::Sleep(15000)'
$blockedInputArgs = "-NoProfile -EncodedCommand " + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($blockedInputScript))
$blockedInput = Invoke-NativeOem $testPowerShell $blockedInputArgs ("c" * 131072) 500
Assert-Eq $blockedInput.ExitCode -2 "Native wrapper timeout includes a blocked stdin pipe"

# ------------------------------------------------------------------------------
# 6. PowerShell AST Static Quality Audit (Unused parameters, automatic vars)
# ------------------------------------------------------------------------------
Write-Host "`n=== 6. PowerShell AST Static Quality Audit ===" -ForegroundColor Cyan
$tokens = $null; $errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tokens, [ref]$errs)
Assert-Eq $errs.Count 0 "Zero PowerShell AST parse errors in built deliverable"

$roAutoVars = @("args", "input", "matches", "myinvocation", "psboundparameters", "pscmdlet", "pscommandpath", "psscriptroot", "true", "false", "null", "host", "error")
$assignAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
$badAssigns = @()
foreach ($as in $assignAsts) {
    if ($as.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $vn = $as.Left.VariablePath.UserPath.ToLower()
        if ($roAutoVars -contains $vn -and $vn -ne "null") {
            $badAssigns += "$vn at line $($as.Extent.StartLineNumber)"
        }
    }
}
Assert-Eq $badAssigns.Count 0 ("Zero assignments to PowerShell automatic variables" + $(if ($badAssigns.Count -gt 0) { ": " + ($badAssigns -join ", ") } else { "" }))

$unusedParams = @()
$funcDefs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($fd in $funcDefs) {
    $pList = if ($fd.Parameters) { $fd.Parameters } elseif ($fd.Body.ParamBlock) { $fd.Body.ParamBlock.Parameters } else { @() }
    $vRefs = @($fd.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.VariablePath.UserPath.ToLower() })
    $minHits = if ($fd.Body.ParamBlock) { 2 } else { 1 }
    foreach ($pm in $pList) {
        $pName = $pm.Name.VariablePath.UserPath.ToLower()
        if (@($vRefs | Where-Object { $_ -eq $pName }).Count -lt $minHits) {
            $unusedParams += "$($fd.Name)(`$$pName)"
        }
    }
}
Assert-Eq $unusedParams.Count 0 ("Zero unused function parameters" + $(if ($unusedParams.Count -gt 0) { ": " + ($unusedParams -join ", ") } else { "" }))

# Check PSUseDeclaredVarsMoreThanAssignments across ALL .ps1 and .bat files in the repository!
$unusedVars = @()
$allRepoScripts = @(Get-ChildItem -Path $repoRoot -Recurse -Include *.ps1, *.bat)
foreach ($sf in $allRepoScripts) {
    $sTxt = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
    $sTok = $null; $sErr = $null
    $sAst = [System.Management.Automation.Language.Parser]::ParseInput($sTxt, [ref]$sTok, [ref]$sErr)
    $scopeBlocks = @($sAst) + @($sAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.ScriptBlockAst] -and $n -ne $sAst }, $true))
    foreach ($sb in $scopeBlocks) {
        $sbAssigns = $sb.FindAll({
            param($n)
            if (-not ($n -is [System.Management.Automation.Language.AssignmentStatementAst])) { return $false }
            $p = $n.Parent
            while ($p -and $p -ne $sb) {
                if ($p -is [System.Management.Automation.Language.ScriptBlockAst]) { return $false }
                $p = $p.Parent
            }
            return $true
        }, $true)
        $sbVars = $sb.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
        foreach ($as in $sbAssigns) {
            if ($as.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $vp = $as.Left.VariablePath
                if ($vp.IsGlobal -or $vp.IsScript -or $vp.IsDriveQualified) { continue }
                $vn = $vp.UserPath
                if ($vn -in @("null", "ErrorActionPreference")) { continue }
                $reads = @($sbVars | Where-Object {
                    $_.VariablePath.UserPath -ieq $vn -and
                    -not ($_.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Parent.Left -eq $_ -and $_.Parent.Operator -eq "Equals")
                })
                if ($reads.Count -eq 0) {
                    $unusedVars += "$($sf.Name):$($as.Extent.StartLineNumber)(`$$vn)"
                }
            }
        }
    }
}
Assert-Eq $unusedVars.Count 0 ("Zero assigned-but-unused variables across all repo files" + $(if ($unusedVars.Count -gt 0) { ": " + ($unusedVars -join ", ") } else { "" }))

Write-Host "`n==================================================================" -ForegroundColor Cyan
if ($script:Failed -gt 0) {
    Write-Host " [TEST FAILED] Passed: $($script:Passed) | Failed: $($script:Failed)" -ForegroundColor Red
    exit 1
} else {
    Write-Host " [ALL TESTS PASSED] $($script:Passed) / $($script:Passed) checks succeeded!" -ForegroundColor Green
    exit 0
}
