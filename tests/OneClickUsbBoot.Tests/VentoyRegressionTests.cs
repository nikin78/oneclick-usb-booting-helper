using System;
using System.Collections.Generic;
using System.Text;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;
using OneClickUsbBoot.Core.Services;

namespace OneClickUsbBoot.Tests
{
    public sealed class VentoyRegressionTests
    {
        [Fact]
        public void Bug1_VentoyDetected_WhenDataPartitionRenamedToAsanUsb_AndNoVentoyJson_ViaRawFatVtoyEfi()
        {
            // Hidden Partition 2: Authentic binary FAT16 VTOYEFI image parsed directly via RawFatReader (no diskpart!)
            byte[] vtoyFat16 = new SyntheticFatBuilder(false)
                .SetRootVolumeLabel("VTOYEFI")
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", Encoding.ASCII.GetBytes("SIGNED_VENTOY_SHIM"), 1)
                .AddFile(@"EFI\BOOT\mmx64.efi", Encoding.ASCII.GetBytes("MOK_MGR"), 1)
                .AddFile(@"ENROLL_THIS_KEY_IN_MOKMANAGER.cer", Encoding.ASCII.GetBytes("MOK_CERT"), 1)
                .AddFile(@"grub\grub.cfg", Encoding.ASCII.GetBytes("set timeout=5"), 1)
                .Build();

            MockEfiSignatureVerifier sig = new MockEfiSignatureVerifier(EfiSignatureStatus.SignedUefiCa);
            using (RawFatReader rawVtoy = RawFatReader.OpenBytes(vtoyFat16, sig))
            {
                // Partition 1: Renamed to ASAN_USB, zero ventoy.json, only .iso/.wim files
                InMemoryVolumeInspector asanData = new InMemoryVolumeInspector("exFAT", "ASAN_USB", @"E:\", EfiSignatureStatus.Unsigned)
                    .AddFile(@"ISO\Win11_24H2.iso", "iso", EfiSignatureStatus.Unsigned)
                    .AddFile(@"PE\AsanPhoenixPE.wim", "wim", EfiSignatureStatus.Unsigned);

                DiskRecord disk = new DiskRecord();
                disk.Number = 2;
                disk.FriendlyName = "SanDisk Extreme USB Device";
                disk.Size = 64L * 1024 * 1024 * 1024;
                disk.PartitionStyle = "MBR";
                disk.DiskSignature = 0x12345678U;
                disk.MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition
                    {
                        PartitionNumber = 1,
                        DriveLetter = "E",
                        Size = 63L * 1024 * 1024 * 1024,
                        MbrType = 7,
                        DiskSignature = 0x12345678U,
                        FileSystem = "exFAT",
                        FileSystemLabel = "ASAN_USB",
                        MockInspector = asanData
                    },
                    new NormalizedPartition
                    {
                        PartitionNumber = 2,
                        DriveLetter = "",
                        Offset = 63L * 1024 * 1024 * 1024,
                        Size = 32L * 1024 * 1024,
                        MbrType = 239,
                        DiskSignature = 0x12345678U,
                        NtDevice = @"\Device\HarddiskVolume22",
                        MockInspector = rawVtoy
                    }
                };

                UsbClassifierService classifier = new UsbClassifierService(new DiskInventoryService(), sig);
                PhysicalUsbInspectionResult info = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { disk }, new List<DiskRecord>(), false, new DiskInventory());

                Assert.Equal(1, info.PhysicalUsbList.Count, "Single USB classified");
                UsbDiskBootInfo usb = info.PhysicalUsbList[0];
                Assert.True(usb.UsedRawFatProbe, "Hidden VTOYEFI probed directly via RawFatReader");
                Assert.True(usb.IsVentoy, "IsVentoy is true despite ASAN_USB label and no ventoy.json");
                Assert.Equal(BootMediaProfiles.Ventoy, usb.BootMediaProfile, "BootMediaProfile is Ventoy");
                Assert.False(usb.IsMultiBoot, "Ventoy is single firmware entry point");
                Assert.False(usb.IsWinPeRamdiskCompatible, "Ventoy is never treated as WinPE RAMDISK target");
                Assert.Equal(2, usb.BestBootPartNum, "Hidden VTOYEFI Partition 2 selected");
                Assert.Equal(@"\EFI\BOOT\BOOTX64.EFI", usb.BestEfiRelPath, "VTOYEFI BOOTX64.EFI selected");
                Assert.Equal("FAT16", usb.BestBootFs, "FAT16 detected from RawFatReader BPB");
                Assert.True(usb.VentoySecureBootMarkers, "Ventoy MOK markers found via RawFatReader");
                Assert.Equal(EfiSignatureStatus.SignedUefiCa, usb.SecureBootSignStatus, "SignedUefiCa verified on VTOYEFI");

                BiosDiagnostics diag = CreateCleanUefiDiag(true);
                UsbBootDecision dec = UsbBootDecisionEngine.Resolve(CreateHpSysInfo(), diag, info, new List<MatchedNvramEntry>(), 1);
                Assert.Equal(2, dec.Rule, "Ventoy with SignedUefiCa and MOK markers resolves to Rule 2 under Secure Boot ON");
                Assert.Equal(BootActions.DirectUsbBoot, dec.Action, "Rule 2 DIRECT_USB_BOOT");
            }
        }

        [Fact]
        public void Bug2_GptVentoyDetected_Across16MbTo128MbNon32MbEspSizes_EvenWithBlankEspLabel()
        {
            long[] non32MbSizes = new long[]
            {
                16L * 1024 * 1024,
                48L * 1024 * 1024,
                64L * 1024 * 1024,
                128L * 1024 * 1024
            };

            UsbClassifierService classifier = new UsbClassifierService(new DiskInventoryService(), new MockEfiSignatureVerifier(EfiSignatureStatus.SignedUefiCa));
            BiosDiagnostics diag = CreateCleanUefiDiag(false);

            for (int i = 0; i < non32MbSizes.Length; i++)
            {
                long espBytes = non32MbSizes[i];
                // Unlabeled GPT FAT32 ESP (empty label, no MOK files) + Renamed data partition ASAN_USB with only .iso
                InMemoryVolumeInspector asanData = new InMemoryVolumeInspector("NTFS", "ASAN_USB", @"F:\", EfiSignatureStatus.Unsigned)
                    .AddFile(@"WinPE_Asan.iso", "iso", EfiSignatureStatus.Unsigned);

                InMemoryVolumeInspector unlabeledGptEsp = new InMemoryVolumeInspector("FAT32", "", "", EfiSignatureStatus.SignedUefiCa)
                    .AddFile(@"EFI\BOOT\BOOTX64.EFI", "efi", EfiSignatureStatus.SignedUefiCa);

                DiskRecord disk = new DiskRecord();
                disk.Number = 10 + i;
                disk.FriendlyName = "Samsung BAR Plus";
                disk.Size = 128L * 1024 * 1024 * 1024;
                disk.PartitionStyle = "GPT";
                disk.MockPartitions = new List<NormalizedPartition>
                {
                    new NormalizedPartition
                    {
                        PartitionNumber = 1,
                        DriveLetter = "F",
                        Size = 127L * 1024 * 1024 * 1024,
                        GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}",
                        FileSystem = "NTFS",
                        FileSystemLabel = "ASAN_USB",
                        MockInspector = asanData
                    },
                    new NormalizedPartition
                    {
                        PartitionNumber = 2,
                        DriveLetter = "",
                        Offset = 127L * 1024 * 1024 * 1024,
                        Size = espBytes,
                        GptType = BootConstants.GptEfiGuid,
                        Guid = "{d7ac781b-674b-4b9b-817c-e961c4079340}",
                        NtDevice = @"\Device\HarddiskVolume55",
                        FileSystem = "FAT32",
                        FileSystemLabel = "",
                        IsEsp = true,
                        MockInspector = unlabeledGptEsp
                    }
                };

                PhysicalUsbInspectionResult info = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { disk }, new List<DiskRecord>(), false, new DiskInventory());
                UsbDiskBootInfo usb = info.PhysicalUsbList[0];

                Assert.True(usb.IsVentoy, string.Format("GPT ESP size {0}MB must be recognized as Ventoy", espBytes / (1024 * 1024)));
                Assert.Equal(BootMediaProfiles.Ventoy, usb.BootMediaProfile, "Profile is Ventoy");
                Assert.Equal("GPT", usb.BootMediaDetail, "Detail is GPT");

                UsbBootDecision dec = UsbBootDecisionEngine.Resolve(CreateHpSysInfo(), diag, info, new List<MatchedNvramEntry>(), 1);
                Assert.Equal(2, dec.Rule, string.Format("GPT Ventoy ({0}MB ESP) stays Rule 2", espBytes / (1024 * 1024)));
                Assert.Contains("UEFI Variable GPT", string.Join("|", dec.DirectBootFallbacks), "GPT variable fallback included");
            }
        }

        [Fact]
        public void Bug3_LooseEfiFilesOnVentoyDataPartition_StayRule2_WhileSeparateThirdFatEspTriggersRule3()
        {
            // Data partition has loose extracted .efi files (\EFI\BOOT\BOOTX64.EFI, \EFI\Microsoft\Boot\bootmgfw.efi, \sources\boot.wim) AND .iso files!
            InMemoryVolumeInspector messyData = new InMemoryVolumeInspector("NTFS", "ASAN_USB", @"E:\", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"Win11.iso", "iso", EfiSignatureStatus.Unsigned)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "loose_efi", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"EFI\Microsoft\Boot\bootmgfw.efi", "loose_ms_efi", EfiSignatureStatus.SignedWindowsPca)
                .AddFile(@"tools\Shell.efi", "shell", EfiSignatureStatus.Unsigned)
                .AddFile(@"sources\boot.wim", "extracted_wim", EfiSignatureStatus.Unsigned);

            InMemoryVolumeInspector vtoyEsp = new InMemoryVolumeInspector("FAT16", "VTOYEFI", "", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "vtoy_efi", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"grub\grub.cfg", "grub", EfiSignatureStatus.Unsigned);

            NormalizedPartition p1Data = new NormalizedPartition
            {
                PartitionNumber = 1,
                DriveLetter = "E",
                Size = 60L * 1024 * 1024 * 1024,
                GptType = "{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}",
                FileSystem = "NTFS",
                FileSystemLabel = "ASAN_USB",
                MockInspector = messyData
            };
            NormalizedPartition p2Vtoy = new NormalizedPartition
            {
                PartitionNumber = 2,
                DriveLetter = "",
                Offset = 60L * 1024 * 1024 * 1024,
                Size = 64L * 1024 * 1024,
                GptType = BootConstants.GptEfiGuid,
                Guid = "{11112222-3333-4444-5555-666677778888}",
                NtDevice = @"\Device\HarddiskVolume77",
                FileSystem = "FAT16",
                FileSystemLabel = "VTOYEFI",
                IsEsp = true,
                MockInspector = vtoyEsp
            };

            DiskRecord normalVentoyWithLooseEfis = new DiskRecord
            {
                Number = 20,
                FriendlyName = "Kingston DataTraveler Max",
                Size = 64L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                MockPartitions = new List<NormalizedPartition> { p1Data, p2Vtoy }
            };

            UsbClassifierService classifier = new UsbClassifierService(new DiskInventoryService(), new MockEfiSignatureVerifier(EfiSignatureStatus.SignedUefiCa));
            PhysicalUsbInspectionResult info2Part = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { normalVentoyWithLooseEfis }, new List<DiskRecord>(), false, new DiskInventory());
            UsbDiskBootInfo usb2Part = info2Part.PhysicalUsbList[0];

            Assert.True(usb2Part.IsVentoy, "Still recognized as Ventoy");
            Assert.False(usb2Part.IsMultiBoot, "Loose .efi files on Ventoy data partition must NOT trigger Multi-Boot");
            Assert.Equal(BootMediaProfiles.Ventoy, usb2Part.BootMediaProfile, "Profile remains Ventoy, not MultiOsBootManager");
            Assert.Equal(2, usb2Part.BestBootPartNum, "Targets VTOYEFI Partition 2, ignoring loose .efi on Partition 1");
            Assert.False(usb2Part.IsWinPeRamdiskCompatible, "Extracted boot.wim on Ventoy data partition never hijacks Ventoy into RAMDISK mode");

            UsbBootDecision dec2Part = UsbBootDecisionEngine.Resolve(CreateHpSysInfo(), CreateCleanUefiDiag(false), info2Part, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(2, dec2Part.Rule, "Ventoy with loose .efi on data partition stays Rule 2 DIRECT_USB_BOOT");

            // Now add a true 3rd independent separate FAT32 ESP partition (Ubuntu Live) -> MUST become Rule 3 Multi-Boot!
            InMemoryVolumeInspector separateLinuxEsp = new InMemoryVolumeInspector("FAT32", "UBUNTU_ESP", @"G:\", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", "shim", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"EFI\ubuntu\shimx64.efi", "shim", EfiSignatureStatus.SignedUefiCa)
                .AddFile(@"live\vmlinuz", "kernel", EfiSignatureStatus.Unsigned);

            NormalizedPartition p3SeparateEsp = new NormalizedPartition
            {
                PartitionNumber = 3,
                DriveLetter = "G",
                Size = 2L * 1024 * 1024 * 1024,
                GptType = BootConstants.GptEfiGuid,
                FileSystem = "FAT32",
                FileSystemLabel = "UBUNTU_ESP",
                IsEsp = true,
                MockInspector = separateLinuxEsp
            };

            DiskRecord hybridMultiDisk = new DiskRecord
            {
                Number = 21,
                FriendlyName = "Kingston DataTraveler Max",
                Size = 64L * 1024 * 1024 * 1024,
                PartitionStyle = "GPT",
                MockPartitions = new List<NormalizedPartition> { p1Data, p2Vtoy, p3SeparateEsp }
            };

            PhysicalUsbInspectionResult info3Part = classifier.GetPhysicalUsbInfo(new List<DiskRecord> { hybridMultiDisk }, new List<DiskRecord>(), false, new DiskInventory());
            UsbDiskBootInfo usb3Part = info3Part.PhysicalUsbList[0];
            Assert.True(usb3Part.IsMultiBoot, "Separate independent FAT32 ESP alongside Ventoy IS detected as Multi-Boot");
            Assert.Equal(BootMediaProfiles.MultiOsBootManager, usb3Part.BootMediaProfile, "Profile becomes MultiOsBootManager");

            UsbBootDecision dec3Part = UsbBootDecisionEngine.Resolve(CreateHpSysInfo(), CreateCleanUefiDiag(false), info3Part, new List<MatchedNvramEntry>(), 1);
            Assert.Equal(3, dec3Part.Rule, "Ventoy + separate independent FAT ESP triggers Rule 3");
            Assert.Equal("SINGLE_USB_MULTIBOOT", dec3Part.ReasonCode, "ReasonCode is SINGLE_USB_MULTIBOOT");
        }

        private static SystemHardwareInfo CreateHpSysInfo()
        {
            return new SystemHardwareInfo
            {
                Vendor = "HP",
                HintVendor = "HP",
                ModelName = "HP Elite Tower 800 G9"
            };
        }

        private static BiosDiagnostics CreateCleanUefiDiag(bool secureBootOn)
        {
            return new BiosDiagnostics
            {
                BootMode = new BootModeDiagnostics { IsUefi = true, Mode = "UEFI", CanBootMenu = true },
                FirmwareEnumOk = true,
                SecureBoot = secureBootOn,
                SecureBootState = secureBootOn ? "On" : "Off",
                CanBootMenu = true
            };
        }
    }
}
