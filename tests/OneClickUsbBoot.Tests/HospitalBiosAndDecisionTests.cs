using System;
using System.Collections.Generic;
using System.Text;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;
using OneClickUsbBoot.Core.Services;

namespace OneClickUsbBoot.Tests
{
    internal sealed class MockStorageBackend : IStorageBackend
    {
        public NativeDiskRecord[] Disks = new NativeDiskRecord[0];
        public Dictionary<int, NativeDiskLayout> Layouts = new Dictionary<int, NativeDiskLayout>();
        public NativeVolumeRecord[] Volumes = new NativeVolumeRecord[0];
        public Dictionary<string, NativeVolumeRecord> VolumeByPath = new Dictionary<string, NativeVolumeRecord>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> DosDeviceMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> UsbContainers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public string SystemPartitionNt = @"\Device\HarddiskVolume1";
        public string SystemDrive = "C:";
        public string SelfPath = @"C:\Tools\OneClickUsbBoot.exe";
        public HashSet<string> ExistingPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        public NativeDiskRecord[] ReadDisks() { return Disks; }
        public NativeDiskRecord ReadDiskByNumber(int diskNumber)
        {
            for (int i = 0; i < Disks.Length; i++)
                if (Disks[i].Number == diskNumber) return Disks[i];
            return null;
        }
        public NativeDiskLayout ReadLayout(int diskNumber)
        {
            NativeDiskLayout l;
            return Layouts.TryGetValue(diskNumber, out l) ? l : null;
        }
        public NativeVolumeRecord[] ReadVolumes() { return Volumes; }
        public NativeVolumeRecord ReadVolumeForPath(string path)
        {
            NativeVolumeRecord v;
            return VolumeByPath.TryGetValue(path ?? "", out v) ? v : null;
        }
        public string ResolveDosDeviceTarget(string dosDeviceName)
        {
            string t;
            return DosDeviceMap.TryGetValue((dosDeviceName ?? "").TrimEnd('\\'), out t) ? t : "";
        }
        public Dictionary<string, string> ReadUsbContainerMap() { return UsbContainers; }
        public string ReadDeviceContainerIdFromRegistry(string pnpDeviceId) { return ""; }
        public string ReadSystemPartitionNtDevice() { return SystemPartitionNt; }
        public string GetSystemDrive() { return SystemDrive; }
        public string GetSelfPath() { return SelfPath; }
        public bool IsStagedExecution() { return false; }
        public bool PathExists(string fullPath) { return ExistingPaths.Contains(fullPath ?? ""); }
        public bool TryGetDriveFormatAndLabel(string driveLetter, out string driveFormat, out string volumeLabel)
        {
            driveFormat = "";
            volumeLabel = "";
            return false;
        }
        public HashSet<string> GetBusyDriveLetters() { return new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "C" }; }
        public bool TestMbrZeroSignature(int diskNumber) { return false; }
        public string GetRawPartitionFsHint(int diskNumber, long partitionOffset) { return ""; }
        public bool TryOpenRawFatPartition(int diskNumber, long partitionOffset, long partitionLength, IEfiSignatureVerifier verifier, out IBootVolumeInspector inspector)
        {
            inspector = null;
            return false;
        }
    }

    internal sealed class MockBiosEnvironmentSource : IBiosEnvironmentSource
    {
        public Dictionary<string, string> Smbios = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> RegistryBios = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public string CpuName = "";
        public string ComputerName = "";
        public string FirmwareMode = "UEFI";
        public int? PeFirmwareType = 2;
        public bool SecureBootKeyExists = true;
        public int? UefiSecureBootEnabled = 0;
        public string SecureBootApi = "Off";
        public string ReAgentState = "1";
        public List<VendorBiosSettingItem> HpSettings = new List<VendorBiosSettingItem>();
        public List<VendorBiosSettingItem> HpOrdered = new List<VendorBiosSettingItem>();
        public List<VendorBiosSettingItem> DellSettings = new List<VendorBiosSettingItem>();
        public List<VendorBiosSettingItem> LenovoSettings = new List<VendorBiosSettingItem>();
        public bool ThrowOnWmi = false;

        public Dictionary<string, string> ReadSmbiosInfo() { return Smbios; }
        public Dictionary<string, string> ReadRegistryBiosInfo() { return RegistryBios; }
        public string ReadCpuName() { return CpuName; }
        public string GetComputerName() { return ComputerName; }
        public string GetNativeFirmwareMode() { return FirmwareMode; }
        public int? ReadPeFirmwareTypeRegistry() { return PeFirmwareType; }
        public bool DoesSecureBootStateKeyExist() { return SecureBootKeyExists; }
        public int? ReadUefiSecureBootEnabledRegistry() { return UefiSecureBootEnabled; }
        public string GetSecureBootApiSignal() { return SecureBootApi; }
        public string ReadReAgentInstallState() { return ReAgentState; }

        public List<VendorBiosSettingItem> QueryHpBiosSettings(out List<VendorBiosSettingItem> orderedList)
        {
            orderedList = HpOrdered;
            if (ThrowOnWmi) return new List<VendorBiosSettingItem>();
            return HpSettings;
        }
        public List<VendorBiosSettingItem> QueryDellBiosSettings()
        {
            if (ThrowOnWmi) return new List<VendorBiosSettingItem>();
            return DellSettings;
        }
        public List<VendorBiosSettingItem> QueryLenovoBiosSettings()
        {
            if (ThrowOnWmi) return new List<VendorBiosSettingItem>();
            return LenovoSettings;
        }
    }

    internal sealed class MockProcessRunner : IProcessRunner
    {
        public Func<string, string, string, ProcessRunResult> Handler;
        public List<string> Calls = new List<string>();

        public ProcessRunResult Run(string fileName, string arguments, string stdinText, int timeoutMs, Encoding stdoutEncoding)
        {
            Calls.Add((fileName ?? "") + " " + (arguments ?? ""));
            if (Handler != null)
                return Handler(fileName, arguments, stdinText);
            return new ProcessRunResult { ExitCode = 0 };
        }

        public static ProcessRunResult Ok(params string[] lines)
        {
            ProcessRunResult r = new ProcessRunResult();
            r.ExitCode = 0;
            if (lines != null)
            {
                r.Lines.AddRange(lines);
                r.StdOut = string.Join("\r\n", lines);
            }
            return r;
        }

        public static ProcessRunResult Fail(int code, params string[] lines)
        {
            ProcessRunResult r = new ProcessRunResult();
            r.ExitCode = code;
            if (lines != null)
            {
                r.Lines.AddRange(lines);
                r.StdErr = string.Join("\r\n", lines);
            }
            return r;
        }
    }

    public sealed class HospitalBiosAndDecisionTests
    {
        [Fact]
        public void HospitalAssetMatrix_All22AsanProfiles_ResolveExactVendorFamilyModelAndHotkeys()
        {
            // Exact 22-profile matrix from AGENTS.md Section 5 (HP H8/H2/H6/H1/H4/HS/H3/H0/H7/HD, Samsung S8/S9/S5/S4, Dell D1/D8)
            string[][] matrix = new string[][]
            {
                // Label, ComputerName, SmbiosManufacturer, SmbiosProduct, CpuName, ExpectedHintVendor, ExpectedFamily, ExpectedModelToken, ExpectedSetupKey
                new string[] { "H8-G2", "C1800000H8", "HP", "HP ProDesk 600 G2 TWR", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2", "Esc/F10" },
                new string[] { "H8-G3", "C1900000H8", "HP", "HP ProDesk 600 G3 MT", "i5-7500", "HP", "HP_PRODESK_G1_G5", "G3", "Esc/F10" },
                new string[] { "H8-mixed", "C1800000H8", "HP", "", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2/G3", "Esc/F10" },
                new string[] { "H2-2023", "C2300000H2", "HP", "", "", "HP", "HP_G8_G9", "Desktop (H2)", "F10" },
                new string[] { "H2-2024", "C2400000H2", "HP", "", "i5-13500", "HP", "HP_G8_G9", "Elite Tower 800 G9", "F10" },
                new string[] { "H6-G2", "C1600000H6", "HP", "HP ProDesk 600 G2 TWR", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2", "Esc/F10" },
                new string[] { "H1", "C2200000H1", "HP", "", "i5-11500", "HP", "HP_G8_G9", "Desktop (H1)", "F10" },
                new string[] { "H4", "C1400000H4", "HP", "HP ProDesk 600 G1 TWR", "i5-4590", "HP", "HP_PRODESK_G1_G5", "G1", "Esc/F10" },
                new string[] { "HS", "C1500000HS", "HP", "HP ProDesk 600 G1 TWR", "i5-4570", "HP", "HP_PRODESK_G1_G5", "G1", "Esc/F10" },
                new string[] { "H3-2013-Old", "C1300000H3", "", "", "i5-3470", "HP", "HP_PRODESK_G1_G5", "Compaq Pro 6300", "Esc/F10" },
                new string[] { "H3-2024-New", "C2400000H3", "", "", "i5-13500", "HP", "HP_G8_G9", "Elite Tower 800 G9", "F10" },
                new string[] { "H3-Conflict", "C2400000H3", "", "", "i7-3770", "Standard", "", "Desktop PC", "F2/Del" },
                new string[] { "H0-ASUS-Mixed", "C1600000H0", "ASUSTeK", "", "i7-6700K", "ASUS", "", "Desktop PC", "F2/Del" },
                new string[] { "H7-Mixed", "C1700000H7", "", "", "", "Standard", "", "Desktop PC", "F2/Del" },
                new string[] { "HD-G2-DM", "C1600000HD", "HP", "HP ProDesk 600 G2 DM", "i5-6500", "HP", "HP_PRODESK_G1_G5", "G2 DM", "Esc/F10" },
                new string[] { "HD-Reused-ASUS", "C1600000HD", "ASUSTeK", "", "", "ASUS", "", "Desktop PC", "F2/Del" },
                new string[] { "S8", "C1900000S8", "Samsung", "DB400T8A", "i5-8500", "Samsung", "SAMSUNG_DB400T", "DB400T8A", "F2" },
                new string[] { "S9", "C2000000S9", "Samsung", "DB400T9A", "i5-9500", "Samsung", "SAMSUNG_DB400T", "DB400T9A", "F2" },
                new string[] { "S4-i5-650", "C1100000S4", "Samsung", "", "i5-650", "Samsung", "SAMSUNG_LEGACY", "S4", "F2" },
                new string[] { "S5-i5-2300", "C1200000S5", "Samsung", "", "i5-2300", "Samsung", "SAMSUNG_LEGACY", "S5", "F2" },
                new string[] { "D1", "C2100000D1", "Dell", "OptiPlex 5070", "i5-9500", "Dell", "DELL_OPTIPLEX_70", "5070", "F2" },
                new string[] { "D8-New", "C2600000D8", "Dell", "", "", "Dell", "DELL_MODERN", "Desktop (D8)", "F2" }
            };

            for (int i = 0; i < matrix.Length; i++)
            {
                string[] row = matrix[i];
                MockBiosEnvironmentSource env = new MockBiosEnvironmentSource();
                env.ComputerName = row[1];
                env.RegistryBios["SystemManufacturer"] = row[2];
                env.RegistryBios["SystemProductName"] = row[3];
                env.CpuName = row[4];

                VendorBiosService svc = new VendorBiosService(env, new DiskInventoryService(new MockStorageBackend(), new MockProcessRunner(), null), new MockProcessRunner());
                SystemHardwareInfo sys = svc.GetSystemInfo();

                Assert.Equal(row[5], sys.HintVendor, row[0] + " HintVendor");
                Assert.Equal(row[6], sys.GenFamily, row[0] + " GenFamily");
                Assert.Contains(row[7], sys.ModelName, row[0] + " ModelName");
                Assert.Equal(row[8], sys.BiosSetupKey, row[0] + " BiosSetupKey");
            }
        }

        [Fact]
        public void HpH6_LegacyCsmGrayedOutSecureBoot_AndDellD8_VmdRaidExclusionAndUefiCaPolicy()
        {
            // 1) HP H6 ProDesk 600 G2 with Legacy Support ON + residual grayed-out Secure Boot = Enabled & UEFISecureBootEnabled = 1
            MockBiosEnvironmentSource hpEnv = new MockBiosEnvironmentSource
            {
                ComputerName = "C1600123H6",
                CpuName = "Intel(R) Core(TM) i5-6500",
                FirmwareMode = "Legacy",
                PeFirmwareType = 1,
                UefiSecureBootEnabled = 1, // Stale registry remnant in CSM!
                SecureBootApi = "Unavailable",
                HpSettings = new List<VendorBiosSettingItem>
                {
                    new VendorBiosSettingItem { Name = "Configure Legacy Support and Secure Boot", CurrentValue = "*Legacy Support Enable and Secure Boot Disable" },
                    new VendorBiosSettingItem { Name = "Secure Boot", CurrentValue = "*Enable" },
                    new VendorBiosSettingItem { Name = "USB Storage Boot", CurrentValue = "*Enable" }
                }
            };

            MockStorageBackend storage = new MockStorageBackend();
            storage.Disks = new NativeDiskRecord[]
            {
                new NativeDiskRecord { Number = 0, BusType = "RAID", FriendlyName = "Intel VMD RTL9210 NVMe", Size = 512L * 1024 * 1024 * 1024, IsOnline = true, IsRemovable = true, UsbAncestor = false },
                new NativeDiskRecord { Number = 1, BusType = "File Backed Virtual", FriendlyName = "Microsoft Virtual Disk", Size = 32L * 1024 * 1024 * 1024, IsOnline = true, IsRemovable = true, UsbAncestor = true },
                new NativeDiskRecord { Number = 2, BusType = "SCSI", FriendlyName = "RTL9210 External NVMe", Size = 128L * 1024 * 1024 * 1024, IsOnline = true, IsRemovable = false, UsbAncestor = true }
            };
            storage.Layouts[0] = new NativeDiskLayout { PartitionStyle = "MBR", Partitions = new NativePartitionRecord[0] };
            storage.Layouts[2] = new NativeDiskLayout
            {
                PartitionStyle = "GPT",
                Partitions = new NativePartitionRecord[]
                {
                    new NativePartitionRecord { PartitionNumber = 1, Offset = 1048576, Size = 512L * 1024 * 1024, GptType = BootConstants.GptEfiGuid, Guid = "{77770000-0000-0000-0000-000000000001}" }
                }
            };
            storage.VolumeByPath[@"C:\"] = new NativeVolumeRecord
            {
                Extents = new NativeVolumeExtent[] { new NativeVolumeExtent { DiskNumber = 0, Offset = 1048576 } }
            };

            MockProcessRunner proc = new MockProcessRunner();
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {current}")
                    return MockProcessRunner.Ok("path \\Windows\\system32\\winload.exe");
                return MockProcessRunner.Ok();
            };

            DiskInventoryService diskSvc = new DiskInventoryService(storage, proc, new MockEfiSignatureVerifier(EfiSignatureStatus.SignedWindowsPca));
            DiskInventory inv = diskSvc.GetDiskInventory();
            ClassifiedDisksResult split = diskSvc.GetClassifiedDisks(false, inv);

            // Dell D8 / Intel VMD RAID disk 0 and VHDX disk 1 must NEVER be classified as USB; UASP bridge disk 2 MUST be USB!
            Assert.Equal(1, split.UsbDisks.Count, "Only UASP USB disk 2 classified as USB (Intel VMD RAID & VHDX excluded)");
            Assert.Equal(2, split.UsbDisks[0].Number, "USB disk is Disk 2");

            VendorBiosService hpBiosSvc = new VendorBiosService(hpEnv, diskSvc, proc);
            SystemHardwareInfo hpSys = hpBiosSvc.GetSystemInfo();
            BiosDiagnostics hpDiag = hpBiosSvc.GetBiosDiagnostics(hpSys, split.UsbDisks, new List<BcdEntry>(), 0, true, inv);

            Assert.Equal("Legacy", hpDiag.BootMode.Mode, "HP H6 detected as Legacy CSM mode");
            Assert.Equal("Off", hpDiag.SecureBootState, "HP H6 stale Secure Boot registry/WMI ignored in Legacy CSM");
            Assert.False(hpDiag.SecureBoot, "SecureBoot boolean is false");

            // 2) Dell D8 UEFI with EnableMicrosoftUefiCa = Disable blocks SignedUefiCa shim under Secure Boot ON
            List<VendorBiosSettingItem> dellSettings = new List<VendorBiosSettingItem>
            {
                new VendorBiosSettingItem
                {
                    AttributeName = "EnableUsbBootSupport",
                    CurrentValue = "1",
                    PossibleValues = new string[] { "0", "1" },
                    PossibleValuesDescription = new string[] { "Disable", "Enable" }
                },
                new VendorBiosSettingItem { AttributeName = "EnableMicrosoftUefiCa", CurrentValue = "Disable" },
                new VendorBiosSettingItem { AttributeName = "Fastboot", CurrentValue = "Thorough" }
            };
            VendorWmiEvalResult dellEval = VendorBiosService.ResolveDellBiosDiagnostics(dellSettings);
            Assert.Equal("Enabled", dellEval.UsbState, "Dell numeric enum mapped to Enabled");
            Assert.True(dellEval.ThirdPartyCaDisabled, "Dell EnableMicrosoftUefiCa=Disable flagged");
            Assert.False(dellEval.FastBootWarn, "Dell Fastboot=Thorough does not warn");
        }

        [Fact]
        public void DecisionEngine_ExemptsVerifiedFatEspStandardWinPe_FromNonWmiBootTimeFalseBlock_AndCoversRules1To4()
        {
            // Standard WinPE USB with FAT32 ESP connected at boot (WasPresentAtOsBoot = true) on non-WMI Samsung S8/S9 board (0 NVRAM entries)
            InMemoryVolumeInspector peEsp = new InMemoryVolumeInspector("FAT32", "EFI", @"W:\", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "efi", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"boot\boot.sdi", "sdi", EfiSignatureStatus.Unsigned);
            InMemoryVolumeInspector peData = new InMemoryVolumeInspector("NTFS", "PHOENIXPE", @"E:\", EfiSignatureStatus.Unsigned)
                .AddFile(@"sources\boot.wim", "wim", EfiSignatureStatus.Unsigned)
                .AddFile(@"PhoenixPE.ini", "ini", EfiSignatureStatus.Unsigned);

            DiskRecord peDisk = new DiskRecord
            {
                Number = 3,
                FriendlyName = "Samsung PSSD T7",
                Size = 500L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                ArrivalState = "AtBoot",
                WasPresentAtOsBoot = true,
                MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition
                    {
                        PartitionNumber = 1,
                        Size = 512L * 1024 * 1024,
                        GptType = BootConstants.GptEfiGuid,
                        Guid = "{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}",
                        NtDevice = @"\Device\HarddiskVolume31",
                        FileSystem = "FAT32",
                        FileSystemLabel = "EFI",
                        IsEsp = true,
                        MockInspector = peEsp
                    },
                    new NormalizedPartition
                    {
                        PartitionNumber = 2,
                        DriveLetter = "E",
                        Size = 499L * 1024 * 1024 * 1024,
                        GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}",
                        FileSystem = "NTFS",
                        FileSystemLabel = "PHOENIXPE",
                        MockInspector = peData
                    }
                }
            };

            UsbClassifierService classifier = new UsbClassifierService(new DiskInventoryService(), new MockEfiSignatureVerifier(EfiSignatureStatus.SignedWindowsPca));
            PhysicalUsbInspectionResult peInfo = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { peDisk }, new List<DiskRecord>(), false, new DiskInventory());

            Assert.Equal(BootMediaProfiles.StandardWinPE, peInfo.PhysicalUsbList[0].BootMediaProfile, "Profile is StandardWinPE");
            Assert.True(peInfo.PhysicalUsbList[0].IsWinPeRamdiskCompatible, "PhoenixPE with sources\\boot.wim and no install.wim is RAMDISK compatible");

            SystemHardwareInfo samsungS9 = new SystemHardwareInfo { Vendor = "Samsung", HintVendor = "Samsung", ModelName = "Samsung DB400T9A" };
            BiosDiagnostics nonWmiSamsungDiag = new BiosDiagnostics
            {
                BootMode = new BootModeDiagnostics { IsUefi = true, Mode = "UEFI", CanBootMenu = true },
                FirmwareEnumOk = true,
                SecureBootState = "Off",
                UsbBootState = "SuspectedDisabled", // Because Samsung AMI has no WMI and 0 NVRAM matches!
                FastBootWarn = false,
                CanBootMenu = true
            };

            // Previously this falsely hit BIOS_FASTBOOT_ACTIVE (Rule 4); in v2.0 verified FAT32/ESP StandardWinPE stays Rule 2!
            UsbBootDecision s9Dec = UsbBootDecisionEngine.Resolve(samsungS9, nonWmiSamsungDiag, peInfo, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(2, s9Dec.Rule, "Verified FAT32/ESP StandardWinPE connected at boot on Samsung S8/S9 stays Rule 2!");
            Assert.Equal(BootActions.DirectUsbBoot, s9Dec.Action, "Action is DIRECT_USB_BOOT");
            Assert.Contains("WinPE RAMDISK (C:)", string.Join("|", s9Dec.DirectBootFallbacks), "WinPE RAMDISK listed as final automatic fallback");

            // Rule 1: 0 USBs
            UsbBootDecision r1 = UsbBootDecisionEngine.Resolve(samsungS9, nonWmiSamsungDiag, new PhysicalUsbInspectionResult(), new List<MatchedNvramEntry>(), 0);
            Assert.Equal(1, r1.Rule, "Rule 1 on 0 USBs");
            Assert.Equal("NO_USB", r1.ReasonCode, "Reason NO_USB");

            // Rule 3: 2 bootable USBs
            DiskRecord secondPe = new DiskRecord
            {
                Number = 4,
                FriendlyName = "SanDisk Extreme",
                Size = 64L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                MockPartitions = peDisk.MockPartitions
            };
            PhysicalUsbInspectionResult twoInfo = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { peDisk, secondPe }, new List<DiskRecord>(), false, new DiskInventory());
            UsbBootDecision r3 = UsbBootDecisionEngine.Resolve(samsungS9, nonWmiSamsungDiag, twoInfo, new List<MatchedNvramEntry>(), 2);
            Assert.Equal(3, r3.Rule, "Rule 3 on 2 bootable USBs");
            Assert.Equal(BootActions.BootMenu, r3.Action, "Rule 3 uses BOOT_MENU when WinRE is available");

            // Rule 4: Legacy MBR OS (e.g. Samsung S4 i5-650)
            BiosDiagnostics s4LegacyDiag = new BiosDiagnostics
            {
                BootMode = new BootModeDiagnostics { IsUefi = false, Mode = "Legacy", CanBootMenu = false },
                SecureBootState = "Off",
                CanBootMenu = false
            };
            UsbBootDecision r4 = UsbBootDecisionEngine.Resolve(samsungS9, s4LegacyDiag, peInfo, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(4, r4.Rule, "Rule 4 on Legacy MBR OS");
            Assert.Equal("LEGACY_OS_MODE", r4.ReasonCode, "Reason LEGACY_OS_MODE");
            Assert.True(r4.CanFallbackToRamdisk && r4.UseRamdisk, "Rule 4 flags automatic C: RAMDISK fallback eligibility for WinPE");
        }

        [Fact]
        public void SmbiosIoctlAndKoreanBcdParsers_DecodeAccurately_UnderWmiFailure()
        {
            // RSMB Type 1 binary decode
            byte[] strings = Encoding.ASCII.GetBytes("Dell Inc.\0OptiPlex 7020\01.4.0\0");
            byte[] headerAndRec = new byte[8 + 7 + strings.Length + 1 + 6];
            headerAndRec[1] = 3;
            headerAndRec[2] = 5;
            uint recLen = (uint)(7 + strings.Length + 1 + 6);
            BitConverter.GetBytes(recLen).CopyTo(headerAndRec, 4);
            headerAndRec[8] = 1; // Type 1
            headerAndRec[9] = 7; // Length 7
            headerAndRec[12] = 1; // Manufacturer = str 1
            headerAndRec[13] = 2; // Product = str 2
            headerAndRec[14] = 3; // Version = str 3
            Buffer.BlockCopy(strings, 0, headerAndRec, 15, strings.Length);
            int eot = 15 + strings.Length + 1;
            headerAndRec[eot] = 127;
            headerAndRec[eot + 1] = 4;

            Dictionary<string, string> smbios = Win32Smbios.ParseRawSmbios(headerAndRec);
            Assert.Equal("Dell Inc.", smbios["SystemManufacturer"], "SMBIOS Type 1 Manufacturer");
            Assert.Equal("OptiPlex 7020", smbios["SystemProductName"], "SMBIOS Type 1 ProductName");

            // Korean bcdedit output parsing & ghost exclusion
            string[] koBcd = new string[]
            {
                "---------------------",
                "\uC2DD\uBCC4\uC790                  {bootmgr}",
                "\uC7A5\uCE58                  partition=C:",
                "\uACBD\uB85C                  \\EFI\\Microsoft\\Boot\\bootmgfw.efi",
                "\uC124\uBA85                  Windows \uBD80\uD305 \uAD00\uB9AC\uC790",
                "---------------------",
                "\uC2DD\uBCC4\uC790                  {22222222-2222-2222-2222-222222222222}",
                "\uC7A5\uCE58                  \uC54C \uC218 \uC5C6\uC74C",
                "\uACBD\uB85C                  \\EFI\\BOOT\\BOOTX64.EFI",
                "\uC124\uBA85                  UEFI: Disconnected Ghost USB",
                "---------------------",
                "\uC2DD\uBCC4\uC790                  {33333333-3333-3333-3333-333333333333}",
                "\uC7A5\uCE58                  partition=F:",
                "\uACBD\uB85C                  \\EFI\\BOOT\\BOOTX64.EFI",
                "\uC124\uBA85                  UEFI: SanDisk Extreme"
            };
            List<BcdEntry> parsed = UsbClassifierService.ParseBcdEntries(koBcd);
            Assert.Equal(3, parsed.Count, "Parsed 3 Korean BCD entries");
            List<MatchedNvramEntry> matches = UsbClassifierService.FindMatchedUsbNvramEntries(
                parsed,
                new List<string> { "partition=C:" },
                new List<string> { "partition=F:" },
                new List<string> { "SanDisk" },
                new List<string>(),
                true,
                new List<string>());
            Assert.Equal(1, matches.Count, "Excluded KO Windows Boot Manager and KO '알 수 없음' ghost entry");
            Assert.Equal("{33333333-3333-3333-3333-333333333333}", matches[0].Identifier, "Matched valid F: USB entry");
        }

        [Fact]
        public void BootMediaProfiles_RufusDriverSignature_LinuxShim_WindowsToGo_BounceBack_AndJsonSnapshot_AreVerified()
        {
            UsbClassifierService classifier = new UsbClassifierService(new DiskInventoryService(), new MockEfiSignatureVerifier(EfiSignatureStatus.SignedUefiCa));
            SystemHardwareInfo hp = new SystemHardwareInfo { Vendor = "HP", HintVendor = "HP", ModelName = "HP Elite Tower 800 G9" };
            BiosDiagnostics sbOn = new BiosDiagnostics
            {
                BootMode = new BootModeDiagnostics { IsUefi = true, Mode = "UEFI", CanBootMenu = true },
                SecureBoot = true,
                SecureBootState = "On",
                CanBootMenu = true
            };

            // 1) Rufus UEFI:NTFS with signed BOOTX64.EFI shim but UNSIGNED ntfs_x64.efi driver -> blocked under Secure Boot ON!
            InMemoryVolumeInspector rufusNtfs = new InMemoryVolumeInspector("NTFS", "ESD-ISO", @"E:\", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "ms_efi", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"sources\boot.wim", "wim", EfiSignatureStatus.Unsigned)
                .AddFile(@"sources\install.esd", "esd", EfiSignatureStatus.Unsigned);
            InMemoryVolumeInspector rufusShim = new InMemoryVolumeInspector("FAT16", "UEFI_NTFS", "", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "rufus_shim", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\Rufus\ntfs_x64.efi", "unsigned_drv", EfiSignatureStatus.Unsigned);

            DiskRecord rufusDisk = new DiskRecord
            {
                Number = 31,
                FriendlyName = "Kingston DataTraveler",
                Size = 32L * 1024 * 1024 * 1024,
                PartitionStyle = "MBR",
                DiskSignature = 0x11223344U,
                MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition { PartitionNumber = 1, DriveLetter = "E", Size = 31L * 1024 * 1024 * 1024, MbrType = 7, FileSystem = "NTFS", FileSystemLabel = "ESD-ISO", MockInspector = rufusNtfs },
                    new NormalizedPartition { PartitionNumber = 2, Size = 1048576, MbrType = 239, NtDevice = @"\Device\HarddiskVolume91", FileSystem = "FAT16", FileSystemLabel = "UEFI_NTFS", MockInspector = rufusShim }
                }
            };
            PhysicalUsbInspectionResult rufusInfo = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { rufusDisk }, new List<DiskRecord>(), false, new DiskInventory());
            Assert.Equal(BootMediaProfiles.RufusUefiNtfs, rufusInfo.PhysicalUsbList[0].BootMediaProfile, "RufusUefiNtfs profile");
            Assert.False(rufusInfo.PhysicalUsbList[0].IsWinPeRamdiskCompatible, "OS installer with install.esd is excluded from WinPE RAMDISK");
            UsbBootDecision rufusDec = UsbBootDecisionEngine.Resolve(hp, sbOn, rufusInfo, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(4, rufusDec.Rule, "Unsigned Rufus NTFS driver blocks under Secure Boot ON");
            Assert.Equal("SECUREBOOT_UEFI_NTFS", rufusDec.ReasonCode, "Reason SECUREBOOT_UEFI_NTFS");

            // 2) Linux Live USB promotes signed shimx64.efi over unsigned BOOTX64.EFI under Secure Boot ON
            InMemoryVolumeInspector linuxVol = new InMemoryVolumeInspector("FAT32", "UBUNTU", @"L:\", EfiSignatureStatus.Unsigned)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "grub_unsigned", EfiSignatureStatus.Unsigned)
                .AddFile(@"EFI\BOOT\shimx64.efi", "shim_signed", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\BOOT\grubx64.efi", "grub", EfiSignatureStatus.Unsigned)
                .AddFile(@"live\vmlinuz", "vmlinuz", EfiSignatureStatus.Unsigned);
            DiskRecord linuxDisk = new DiskRecord
            {
                Number = 32,
                FriendlyName = "Linux Live USB",
                Size = 16L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition { PartitionNumber = 1, DriveLetter = "L", Size = 16L * 1024 * 1024 * 1024, GptType = BootConstants.GptEfiGuid, FileSystem = "FAT32", IsEsp = true, MockInspector = linuxVol }
                }
            };
            PhysicalUsbInspectionResult linuxInfo = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { linuxDisk }, new List<DiskRecord>(), false, new DiskInventory());
            UsbBootDecision linuxDec = UsbBootDecisionEngine.Resolve(hp, sbOn, linuxInfo, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(2, linuxDec.Rule, "Linux with signed shimx64.efi passes Secure Boot ON");
            Assert.Equal(@"\EFI\BOOT\shimx64.efi", linuxDec.TargetUsb.BestEfiRelPath, "Promoted shimx64.efi");

            // 3) Windows To Go selects SignedWindowsPca bootmgfw.efi and excludes RAMDISK
            InMemoryVolumeInspector wtgEsp = new InMemoryVolumeInspector("FAT32", "WTG_ESP", "", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "efi", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"EFI\Microsoft\Boot\bootmgfw.efi", "mgfw", EfiSignatureStatus.SignedWindowsPca);
            InMemoryVolumeInspector wtgOs = new InMemoryVolumeInspector("NTFS", "WTG_OS", @"W:\", EfiSignatureStatus.Unsigned)
                .AddFile(@"Windows\System32\winload.efi", "winload", EfiSignatureStatus.SignedWindowsPca);
            DiskRecord wtgDisk = new DiskRecord
            {
                Number = 33,
                FriendlyName = "Windows To Go SSD",
                Size = 256L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition { PartitionNumber = 1, Size = 260L * 1024 * 1024, GptType = BootConstants.GptEfiGuid, NtDevice = @"\Device\HarddiskVolume93", FileSystem = "FAT32", IsEsp = true, MockInspector = wtgEsp },
                    new NormalizedPartition { PartitionNumber = 2, DriveLetter = "W", Size = 250L * 1024 * 1024 * 1024, GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}", FileSystem = "NTFS", MockInspector = wtgOs }
                }
            };
            PhysicalUsbInspectionResult wtgInfo = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { wtgDisk }, new List<DiskRecord>(), false, new DiskInventory());
            Assert.Equal(BootMediaProfiles.WindowsToGo, wtgInfo.PhysicalUsbList[0].BootMediaProfile, "WindowsToGo profile");
            Assert.Equal(@"\EFI\Microsoft\Boot\bootmgfw.efi", wtgInfo.PhysicalUsbList[0].BestEfiRelPath, "WindowsToGo targets bootmgfw.efi");

            // 4) Bounce-back detection & JSON Snapshot serialization via System.Web.Extensions
            wtgInfo.PhysicalUsbList[0].WasPresentAtOsBoot = true;
            List<BcdEntry> bouncedBcd = new List<BcdEntry>
            {
                new BcdEntry { Identifier = "{fwbootmgr}", BootSequence = "" },
                new BcdEntry { Identifier = "{aaaaaaaa-1111-2222-3333-444444444444}", Description = BootConstants.FirmwareEntryLabel, Device = @"partition=\Device\HarddiskVolume93", Path = @"\EFI\Microsoft\Boot\bootmgfw.efi" }
            };
            Assert.True(UsbClassifierService.TestPreviousDirectBootBounceBack(bouncedBcd, wtgInfo.PhysicalUsbList[0], 0), "Detects prior skipped OneClick USB Boot firmware entry");

            UsbBootSnapshot snap = new UsbBootSnapshot { SysInfo = hp, BiosDiag = sbOn, UsbInfo = wtgInfo, Decision = linuxDec };
            string json = OneClickBootFacade.SerializeSnapshotToJson(snap);
            Assert.Contains("\"EngineVersion\":\"2.0.0\"", json, "JSON contains EngineVersion 2.0.0");
            Assert.Contains("\"HP Elite Tower 800 G9\"", json, "JSON contains ModelName");
        }
    }
}
