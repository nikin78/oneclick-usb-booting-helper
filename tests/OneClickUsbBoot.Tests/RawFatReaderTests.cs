using System;
using System.IO;
using System.Text;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Tests
{
    public sealed class RawFatReaderTests
    {
        [Fact]
        public void Fat16_ParsesVolumeLabel_83AndLfnPaths_AndMultiClusterPayload_AtNonZeroOffset()
        {
            byte[] bootX64Payload = BuildPatternedBytes("VENTOY_SIGNED_SHIM_PAYLOAD:", 2150); // Spans 5 non-contiguous clusters!
            byte[] mokCerPayload = Encoding.ASCII.GetBytes("MOK_CERTIFICATE_DER_BYTES");

            SyntheticFatBuilder builder = new SyntheticFatBuilder(false)
                .SetBpbLabel("OLD_BPB")
                .SetRootVolumeLabel("VTOYEFI")
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", bootX64Payload, 3)
                .AddFile(@"EFI\BOOT\MokManager.efi", Encoding.ASCII.GetBytes("MOK_MGR"), 2)
                .AddFile(@"EFI\BOOT\grubx64.efi", Encoding.ASCII.GetBytes("GRUB_X64"), 1)
                .AddFile(@"ENROLL_THIS_KEY_IN_MOKMANAGER.cer", mokCerPayload, 1)
                .AddFile(@"EFI\Ventoy\ventoy_grub.cfg", Encoding.ASCII.GetBytes("set default=0"), 1)
                .AddFile(@"grub\grub.cfg", Encoding.ASCII.GetBytes("menuentry Ventoy"), 1);

            byte[] fat16Bytes = builder.Build();

            // Embed at a non-zero partition StartingOffset (e.g. 64KB inside a physical disk image)
            const int partitionOffset = 65536;
            byte[] diskBytes = new byte[partitionOffset + fat16Bytes.Length + 8192];
            Buffer.BlockCopy(fat16Bytes, 0, diskBytes, partitionOffset, fat16Bytes.Length);

            MockEfiSignatureVerifier mockSig = new MockEfiSignatureVerifier(EfiSignatureStatus.Unsigned);
            mockSig.StatusByPathOrToken["VENTOY_SIGNED_SHIM_PAYLOAD"] = EfiSignatureStatus.SignedUefiCa;

            RawFatReader reader;
            bool opened = RawFatReader.TryOpenBytes(diskBytes, partitionOffset, fat16Bytes.Length, mockSig, out reader);
            Assert.True(opened, "FAT16 partition at non-zero offset should open cleanly");

            using (reader)
            {
                Assert.Equal("FAT16", reader.FileSystem, "Detected FAT16 filesystem");
                Assert.Equal("OLD_BPB", reader.BpbVolumeLabel, "BPB volume label parsed");
                Assert.Equal("VTOYEFI", reader.RootDirectoryVolumeLabel, "Root directory volume ID parsed");
                Assert.Equal("VTOYEFI", reader.VolumeLabel, "Root directory volume label overrides BPB label");

                Assert.True(reader.FileExists(@"\EFI\BOOT\BOOTX64.EFI"), "8.3 BOOTX64.EFI exists");
                Assert.True(reader.FileExists(@"efi\boot\mokmanager.efi"), "Case-insensitive VFAT LFN MokManager.efi exists");
                Assert.True(reader.FileExists(@"\ENROLL_THIS_KEY_IN_MOKMANAGER.cer"), "29-char VFAT LFN MOK certificate exists");
                Assert.True(reader.DirectoryExists(@"\EFI\Ventoy"), "VFAT LFN subdirectory EFI\\Ventoy exists");
                Assert.True(reader.FileExists(@"\grub\grub.cfg"), "grub\\grub.cfg exists");
                Assert.False(reader.FileExists(@"\EFI\Microsoft\Boot\bootmgfw.efi"), "Non-existent path returns false");

                Assert.Equal((long)bootX64Payload.Length, reader.GetFileLength(@"\EFI\BOOT\BOOTX64.EFI"), "BOOTX64.EFI size matches");
                byte[] extracted = reader.ReadFileBytes(@"\EFI\BOOT\BOOTX64.EFI", 1024 * 1024);
                Assert.SequenceEqual(bootX64Payload, extracted, "Fragmented multi-cluster FAT16 file extracted byte-for-byte");

                string[] efiFiles = reader.GetFiles(@"EFI\BOOT", "*.efi");
                Assert.Equal(3, efiFiles.Length, "Wildcard *.efi enumerates all 3 EFI binaries in EFI\\BOOT");

                Assert.Equal(EfiSignatureStatus.SignedUefiCa, reader.GetEfiSignatureStatus(@"\EFI\BOOT\BOOTX64.EFI"), "Zero-write byte extraction verifies SignedUefiCa");
                Assert.Equal(1, mockSig.VerifyBytesCalls, "Signature verifier invoked on extracted in-memory bytes");
            }
        }

        [Fact]
        public void Fat32_ParsesBpbLabel_NestedWindowsAndWinPePaths_AndRufusDrivers()
        {
            byte[] bootMgfw = BuildPatternedBytes("WINDOWS_PCA_SIGNED_BOOTMGFW:", 3300);
            byte[] wimHeader = BuildPatternedBytes("MSWIM_HEADER_TEST:", 1500);
            byte[] sdiHeader = Encoding.ASCII.GetBytes("SDI_BOOT_HEADER");

            SyntheticFatBuilder builder = new SyntheticFatBuilder(true)
                .SetBpbLabel("ASAN_ESP32")
                .AddFile(@"EFI\BOOT\BOOTX64.EFI", bootMgfw, 2)
                .AddFile(@"EFI\Microsoft\Boot\bootmgfw.efi", bootMgfw, 4)
                .AddFile(@"EFI\Microsoft\Boot\BCD", Encoding.ASCII.GetBytes("BCD_STORE"), 1)
                .AddFile(@"EFI\Rufus\ntfs_x64.efi", Encoding.ASCII.GetBytes("RUFUS_NTFS_DRV"), 1)
                .AddFile(@"EFI\ubuntu\shimx64.efi", Encoding.ASCII.GetBytes("UBUNTU_SHIM"), 1)
                .AddFile(@"sources\boot.wim", wimHeader, 3)
                .AddFile(@"boot\boot.sdi", sdiHeader, 1);

            byte[] fat32Bytes = builder.Build();
            MockEfiSignatureVerifier mockSig = new MockEfiSignatureVerifier(EfiSignatureStatus.Unsigned);
            mockSig.StatusByPathOrToken["WINDOWS_PCA_SIGNED_BOOTMGFW"] = EfiSignatureStatus.SignedWindowsPca;

            using (RawFatReader reader = RawFatReader.OpenBytes(fat32Bytes, mockSig))
            {
                Assert.Equal("FAT32", reader.FileSystem, "Detected FAT32 filesystem");
                Assert.Equal("ASAN_ESP32", reader.VolumeLabel, "BPB volume label used when root volume entry is absent");

                Assert.True(reader.FileExists(@"\EFI\Microsoft\Boot\bootmgfw.efi"), "Deep LFN path EFI\\Microsoft\\Boot\\bootmgfw.efi exists");
                Assert.True(reader.DirectoryExists(@"\EFI\Rufus"), "EFI\\Rufus directory exists");
                Assert.True(reader.FileExists(@"\EFI\ubuntu\shimx64.efi"), "EFI\\ubuntu\\shimx64.efi exists");
                Assert.True(reader.FileExists(@"\sources\boot.wim"), "sources\\boot.wim exists");
                Assert.True(reader.FileExists(@"\boot\boot.sdi"), "boot\\boot.sdi exists");

                string[] efiVendors = reader.GetDirectories("EFI");
                Assert.Equal(4, efiVendors.Length, "EFI directory lists BOOT, Microsoft, Rufus, ubuntu");

                byte[] readWim = reader.ReadFileBytes(@"sources\boot.wim", 1024 * 1024);
                Assert.SequenceEqual(wimHeader, readWim, "FAT32 multi-cluster boot.wim bytes extracted accurately");
                Assert.Equal(EfiSignatureStatus.SignedWindowsPca, reader.GetEfiSignatureStatus(@"\EFI\Microsoft\Boot\bootmgfw.efi"), "bootmgfw.efi verified as SignedWindowsPca");
            }
        }

        [Fact]
        public void RawFatReader_RejectsNonFatAndCorruptBootSectors_AndDetectsUnsignedPeInMemory()
        {
            byte[] ntfsVbr = new byte[512];
            ntfsVbr[0] = 0xEB;
            Encoding.ASCII.GetBytes("NTFS    ").CopyTo(ntfsVbr, 3);
            ntfsVbr[510] = 0x55;
            ntfsVbr[511] = 0xAA;

            RawFatReader rejected;
            Assert.False(RawFatReader.TryOpenBytes(ntfsVbr, 0, 512, null, out rejected), "NTFS boot sector is cleanly rejected by RawFatReader");
            Assert.Equal("NTFS", Win32Storage.DetectBootSectorFsHint(ntfsVbr), "Boot sector FS hint detects NTFS");

            Win32AuthenticodeVerifier realVerifier = new Win32AuthenticodeVerifier();
            Assert.Equal(EfiSignatureStatus.Unsigned, realVerifier.VerifyBytes(Encoding.ASCII.GetBytes("UNSIGNED_DUMMY_EFI")), "Non-signed bytes fast-fail in memory without disk write");

            string sysBootMgfw = Path.Combine(Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows", @"Boot\EFI\bootmgfw.efi");
            if (File.Exists(sysBootMgfw))
            {
                Assert.Equal(EfiSignatureStatus.SignedWindowsPca, realVerifier.VerifyFile(sysBootMgfw), "Live read-only Windows bootmgfw.efi verifies as SignedWindowsPca via WinVerifyTrust");
            }
        }

        [Fact]
        public void Fat12_Small1MbRufusUefiNtfsShim_ParsesLabelAndDriverFiles()
        {
            // Build a compact 1MB (2048 sectors, < 4085 clusters) FAT12 image simulating Rufus UEFI_NTFS hidden partition
            byte[] img = BuildMinimalFat12Image("UEFI_NTFS", "RUFUS_SHIM_BYTES", "RUFUS_NTFS_DRV_BYTES");
            MockEfiSignatureVerifier mockSig = new MockEfiSignatureVerifier(EfiSignatureStatus.SignedUefiCa);

            using (RawFatReader reader = RawFatReader.OpenBytes(img, mockSig))
            {
                Assert.Equal("FAT12", reader.FileSystem, "1MB shim image detected as FAT12");
                Assert.Equal("UEFI_NTFS", reader.VolumeLabel, "FAT12 BPB label UEFI_NTFS parsed");
                Assert.True(reader.FileExists(@"\EFI\BOOT\BOOTX64.EFI"), "FAT12 BOOTX64.EFI exists");
                Assert.True(reader.DirectoryExists(@"\EFI\RUFUS"), "FAT12 EFI\\RUFUS exists");
                Assert.True(reader.FileExists(@"\EFI\RUFUS\NTFS_X64.EFI"), "FAT12 NTFS_X64.EFI exists");
                Assert.Equal("RUFUS_NTFS_DRV_BYTES", Encoding.ASCII.GetString(reader.ReadFileBytes(@"\EFI\RUFUS\NTFS_X64.EFI", 4096)), "FAT12 12-bit cluster chain extracted");
            }
        }

        private static byte[] BuildMinimalFat12Image(string label, string bootX64Text, string ntfsDrvText)
        {
            const int totalSectors = 2048; // 1 MB (< 4085 clusters -> FAT12)
            const int reserved = 1;
            const int numFats = 2;
            const int fatSecs = 6;
            const int rootEntries = 224; // 14 sectors
            const int rootStartSec = reserved + (numFats * fatSecs); // 13
            const int firstDataSec = rootStartSec + 14; // 27

            byte[] img = new byte[totalSectors * 512];
            img[0] = 0xEB; img[1] = 0x3C; img[2] = 0x90;
            Encoding.ASCII.GetBytes("MSDOS5.0").CopyTo(img, 3);
            BitConverter.GetBytes((ushort)512).CopyTo(img, 11);
            img[13] = 1;
            BitConverter.GetBytes((ushort)reserved).CopyTo(img, 14);
            img[16] = numFats;
            BitConverter.GetBytes((ushort)rootEntries).CopyTo(img, 17);
            BitConverter.GetBytes((ushort)totalSectors).CopyTo(img, 19);
            img[21] = 0xF8;
            BitConverter.GetBytes((ushort)fatSecs).CopyTo(img, 22);
            img[38] = 0x29;
            string paddedLbl = (label ?? "").PadRight(11, ' ').Substring(0, 11);
            Encoding.ASCII.GetBytes(paddedLbl).CopyTo(img, 43);
            Encoding.ASCII.GetBytes("FAT12   ").CopyTo(img, 54);
            img[510] = 0x55; img[511] = 0xAA;

            // FAT12 entries: cluster 0..1 reserved, 2=EFI dir, 3=BOOT dir, 4=RUFUS dir, 5=BOOTX64.EFI, 6=NTFS_X64.EFI (all EOC 0xFFF)
            for (int f = 0; f < numFats; f++)
            {
                int fb = (reserved + f * fatSecs) * 512;
                SetFat12Entry(img, fb, 0, 0xFF8);
                SetFat12Entry(img, fb, 1, 0xFFF);
                for (uint c = 2; c <= 6; c++) SetFat12Entry(img, fb, c, 0xFFF);
            }

            // Root dir -> EFI (cluster 2)
            Write83Entry(img, rootStartSec * 512, "EFI     ", "   ", 0x10, 2, 0);
            // Cluster 2 (EFI) -> BOOT (cluster 3), RUFUS (cluster 4)
            Write83Entry(img, (firstDataSec + 0) * 512, "BOOT    ", "   ", 0x10, 3, 0);
            Write83Entry(img, (firstDataSec + 0) * 512 + 32, "RUFUS   ", "   ", 0x10, 4, 0);
            // Cluster 3 (BOOT) -> BOOTX64.EFI (cluster 5)
            byte[] b1 = Encoding.ASCII.GetBytes(bootX64Text);
            Write83Entry(img, (firstDataSec + 1) * 512, "BOOTX64 ", "EFI", 0x20, 5, (uint)b1.Length);
            Buffer.BlockCopy(b1, 0, img, (firstDataSec + 3) * 512, b1.Length);
            // Cluster 4 (RUFUS) -> NTFS_X64.EFI (cluster 6)
            byte[] b2 = Encoding.ASCII.GetBytes(ntfsDrvText);
            Write83Entry(img, (firstDataSec + 2) * 512, "NTFS_X64", "EFI", 0x20, 6, (uint)b2.Length);
            Buffer.BlockCopy(b2, 0, img, (firstDataSec + 4) * 512, b2.Length);

            return img;
        }

        private static void SetFat12Entry(byte[] img, int fatBase, uint cluster, ushort value12)
        {
            int off = fatBase + (int)(cluster + (cluster / 2));
            ushort cur = BitConverter.ToUInt16(img, off);
            if ((cluster & 1U) != 0)
                cur = (ushort)((cur & 0x000F) | ((value12 & 0x0FFF) << 4));
            else
                cur = (ushort)((cur & 0xF000) | (value12 & 0x0FFF));
            BitConverter.GetBytes(cur).CopyTo(img, off);
        }

        private static void Write83Entry(byte[] img, int offset, string name8, string ext3, byte attr, ushort cluster, uint size)
        {
            Encoding.ASCII.GetBytes(name8).CopyTo(img, offset);
            Encoding.ASCII.GetBytes(ext3).CopyTo(img, offset + 8);
            img[offset + 11] = attr;
            BitConverter.GetBytes(cluster).CopyTo(img, offset + 26);
            BitConverter.GetBytes(size).CopyTo(img, offset + 28);
        }

        private static byte[] BuildPatternedBytes(string prefix, int totalLength)
        {
            byte[] buf = new byte[totalLength];
            byte[] pre = Encoding.ASCII.GetBytes(prefix);
            Buffer.BlockCopy(pre, 0, buf, 0, Math.Min(pre.Length, totalLength));
            for (int i = pre.Length; i < totalLength; i++)
            {
                buf[i] = (byte)((i * 31 + 7) & 0xFF);
            }
            return buf;
        }
    }
}
