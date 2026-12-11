using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;
using OneClickUsbBoot.Core.Services;

namespace OneClickUsbBoot.Tests
{
    internal sealed class MockFirmwareProvider : IFirmwareProvider
    {
        public string FirmwareMode = "UEFI";
        public string SecureBootApi = "Off";
        public Dictionary<string, string> DosTargets = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, UefiVariableValue> Variables = new Dictionary<string, UefiVariableValue>(StringComparer.Ordinal);
        public List<string> VariableWrites = new List<string>();
        public Func<string, BcdObjectCreateResult> OnCreateBcdObject { get; set; }
        public string WriteFaultMode { get; set; }
        public string ReadFaultMode { get; set; }
        public int PrivilegeStatus { get; set; }

        public MockFirmwareProvider()
        {
            WriteFaultMode = "";
            ReadFaultMode = "";
        }

        public int MaxStaleSlotScanIndex { get { return 16; } }

        public string GetNativeFirmwareMode() { return FirmwareMode; }
        public string GetSecureBootApiSignal() { return SecureBootApi; }
        public string ResolveDosDeviceTarget(string dosDeviceName)
        {
            string v;
            return DosTargets.TryGetValue((dosDeviceName ?? "").TrimEnd('\\'), out v) ? v : "";
        }
        public int AdjustPrivilege(uint privilegeId, bool enable, out bool wasEnabled)
        {
            wasEnabled = false;
            return PrivilegeStatus;
        }
        public void EnableFirmwarePrivileges() { }

        public BcdObjectCreateResult CreateFirmwareApplicationBcdObject(string entryLabel, IProcessRunner processRunner)
        {
            if (OnCreateBcdObject != null) return OnCreateBcdObject(entryLabel);
            return new BcdObjectCreateResult { Success = false, Error = "Mock BcdStore unavailable" };
        }

        public UefiVariableValue ReadUefiVariable(string name)
        {
            UefiVariableValue val;
            if (!Variables.TryGetValue(name, out val))
            {
                return new UefiVariableValue { Error = 203, Attributes = 0, Bytes = new byte[0] };
            }
            uint attrs = (ReadFaultMode == "BadBootNextAttr" && name == "BootNext") ? 6U : val.Attributes;
            byte[] copy = new byte[val.Bytes.Length];
            Buffer.BlockCopy(val.Bytes, 0, copy, 0, copy.Length);
            return new UefiVariableValue { Error = 0, Attributes = attrs, Bytes = copy };
        }

        public int WriteUefiBootVariable(string name, byte[] data)
        {
            if (data == null)
            {
                VariableWrites.Add("Delete " + name);
                if (WriteFaultMode == "DeleteSlotFail" && name.StartsWith("Boot0", StringComparison.Ordinal))
                    return 5;
                Variables.Remove(name);
                return 0;
            }

            VariableWrites.Add("Write " + name);
            if (WriteFaultMode == "WriteBootNextFail" && name == "BootNext")
                return 5;

            byte[] copy = new byte[data.Length];
            Buffer.BlockCopy(data, 0, copy, 0, copy.Length);
            Variables[name] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = copy };
            return 0;
        }
    }

    internal sealed class MockRamdiskFileSystem : IRamdiskFileSystem
    {
        public string SystemDrive = "C:";
        public string SystemRoot = @"C:\Windows";
        public long AvailableFreeBytes = 20L * 1024 * 1024 * 1024; // 20 GB
        public Dictionary<string, byte[]> Files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> Directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public bool CorruptCopyHash = false;
        public int CopyCount = 0;
        public int DeleteDirCount = 0;
        public int CreateDirCount = 0;

        public string GetSystemDrive() { return SystemDrive; }
        public string GetSystemRoot() { return SystemRoot; }
        public long GetAvailableFreeBytes(string driveRoot) { return AvailableFreeBytes; }
        public bool FileExists(string path) { return Files.ContainsKey(path ?? ""); }
        public long GetFileSize(string path)
        {
            byte[] b;
            return Files.TryGetValue(path ?? "", out b) ? b.Length : -1;
        }
        public bool DirectoryExists(string path) { return Directories.Contains((path ?? "").TrimEnd('\\')); }
        public void CreateDirectory(string path)
        {
            CreateDirCount++;
            Directories.Add((path ?? "").TrimEnd('\\'));
        }
        public void CopyFileWithHash(string sourcePath, string destinationPath, out long srcSize, out string srcSha256, out long dstSize, out string dstSha256)
        {
            CopyCount++;
            byte[] data;
            if (!Files.TryGetValue(sourcePath ?? "", out data))
                throw new System.IO.FileNotFoundException("Mock file missing: " + sourcePath);

            srcSize = data.Length;
            srcSha256 = ComputeSha(data);

            byte[] copied = new byte[data.Length];
            Buffer.BlockCopy(data, 0, copied, 0, data.Length);
            if (CorruptCopyHash && copied.Length > 0)
            {
                copied[0] ^= 0xFF;
            }
            Files[destinationPath] = copied;
            string parentDir = System.IO.Path.GetDirectoryName(destinationPath);
            if (!string.IsNullOrEmpty(parentDir)) Directories.Add(parentDir.TrimEnd('\\'));

            dstSize = copied.Length;
            dstSha256 = ComputeSha(copied);
        }
        public bool DeleteDirectorySafe(string directoryPath)
        {
            DeleteDirCount++;
            string clean = (directoryPath ?? "").TrimEnd('\\');
            Directories.Remove(clean);
            List<string> toRemove = Files.Keys
                .Where(delegate(string k) { return k.StartsWith(clean + @"\", StringComparison.OrdinalIgnoreCase); })
                .ToList();
            for (int i = 0; i < toRemove.Count; i++) Files.Remove(toRemove[i]);
            return true;
        }

        private static string ComputeSha(byte[] data)
        {
            using (SHA256 sha = SHA256.Create())
            {
                byte[] h = sha.ComputeHash(data);
                StringBuilder sb = new StringBuilder(h.Length * 2);
                for (int i = 0; i < h.Length; i++) sb.Append(h[i].ToString("X2"));
                return sb.ToString();
            }
        }
    }

    public sealed class UefiAndRamdiskBootTests
    {
        [Fact]
        public void UefiFourStageChain_AndStaleBcdPlusRawBootNextSlotCleanup_WorkEndToEnd()
        {
            Guid espGuid = new Guid("77770000-0000-0000-0000-000000000003");
            byte[] staleBootNextPayload = UefiBootService.NewGptEfiLoadOption(1, 2048, 65536, espGuid, @"\EFI\BOOT\BOOTX64.EFI");
            Assert.True(UefiBootService.IsOneClickBootNextOptionPayload(staleBootNextPayload), "Recognizes OneClick USB Boot (BootNext) binary payload");

            MockStorageBackend storage = new MockStorageBackend();
            storage.Disks = new NativeDiskRecord[]
            {
                new NativeDiskRecord { Number = 5, IsOnline = true, LogicalSectorSize = 512, BusType = "USB", Size = 32L * 1024 * 1024 * 1024 }
            };
            storage.Layouts[5] = new NativeDiskLayout
            {
                PartitionStyle = "GPT",
                Partitions = new NativePartitionRecord[]
                {
                    new NativePartitionRecord { PartitionNumber = 1, Offset = 1048576, Size = 33554432, GptType = BootConstants.GptEfiGuid, Guid = espGuid.ToString("B") }
                }
            };

            MockFirmwareProvider fw = new MockFirmwareProvider();
            fw.Variables["BootOrder"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = new byte[] { 0, 0, 4, 0 } }; // Boot0000, Boot0004
            fw.Variables["BootCurrent"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = new byte[] { 1, 0 } };    // Boot0001
            fw.Variables["Boot0002"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = new byte[] { 99 } };          // Non-tool orphan preserved!
            fw.Variables["Boot0005"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = staleBootNextPayload };       // Stale OneClick BootNext slot -> must be cleaned!

            string staleBcdId = "{99990000-0000-0000-0000-000000000099}";
            MockProcessRunner proc = new MockProcessRunner();
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {fwbootmgr}")
                    return MockProcessRunner.Ok("--------", "identifier {fwbootmgr}", "displayorder {bootmgr}");
                if (args == "/enum firmware")
                    return MockProcessRunner.Ok(
                        "--------", "identifier {fwbootmgr}", "displayorder {bootmgr}",
                        "--------", "identifier " + staleBcdId, "description OneClick USB Boot", "device partition=E:", "path \\EFI\\BOOT\\BOOTX64.EFI");
                return MockProcessRunner.Ok();
            };

            DiskInventoryService diskSvc = new DiskInventoryService(storage, proc, null);
            UefiBootService uefiSvc = new UefiBootService(diskSvc, fw, proc);

            // 1) Verify RemoveStaleToolEntries cleans BOTH BCD "OneClick USB Boot" AND raw UEFI "OneClick USB Boot (BootNext)" Boot0005!
            int cleaned = uefiSvc.RemoveStaleToolEntries("", "");
            Assert.Equal(2, cleaned, "Cleaned 1 stale BCD entry + 1 stale raw Boot0005 slot");
            Assert.False(fw.Variables.ContainsKey("Boot0005"), "Stale Boot0005 removed");
            Assert.True(fw.Variables.ContainsKey("Boot0002"), "Foreign orphan Boot0002 preserved");
            Assert.True(proc.Calls.Any(delegate(string c) { return c.Contains("/delete " + staleBcdId); }), "Stale BCD GUID deleted");

            // 2) Verify 4-stage chain falls through Stage 2 (BcdStore unavailable) to Stage 4 (UEFI Variable GPT -> writes Boot0003 + BootNext)!
            UsbDiskBootInfo usb = new UsbDiskBootInfo
            {
                DiskNumber = 5,
                PartitionStyle = "GPT",
                IsBootable = true,
                IsUefiBootable = true,
                HasFatBootPartition = true,
                CanDirectEfiBoot = true,
                BestBootFs = "FAT32",
                BestBootPartNum = 1,
                BestBootPartOffset = 1048576,
                BestBootPartSize = 33554432,
                BestBootPartGuid = espGuid.ToString("B"),
                BestBootDevice = @"partition=\Device\HarddiskVolume51",
                BestEfiRelPath = @"\EFI\BOOT\BOOTX64.EFI",
                BootMediaProfile = BootMediaProfiles.Ventoy,
                IsVentoy = true
            };
            UsbBootDecision dec = new UsbBootDecision { Rule = 2, Action = BootActions.DirectUsbBoot, TargetUsb = usb };
            SystemHardwareInfo sys = new SystemHardwareInfo { Vendor = "HP", HintVendor = "HP" };

            UefiDirectSetupResult stage4Res = uefiSvc.ExecuteFourStageDirectBoot(sys, dec);
            Assert.True(stage4Res.Success, "Stage 4 raw UEFI Variable GPT succeeds when BcdStore is unavailable");
            Assert.Equal("UEFI Variable GPT", stage4Res.Method, "Method is UEFI Variable GPT");
            Assert.Equal("Boot0003", stage4Res.Slot, "Allocated first unused non-reserved slot Boot0003");
            Assert.True(fw.Variables.ContainsKey("BootNext"), "BootNext UEFI variable written");
            Assert.Equal("03-00", BitConverter.ToString(fw.Variables["BootNext"].Bytes), "BootNext points to 0x0003 little-endian");

            // Active BootNext prevents premature cleanup of Boot0003!
            int cleanedWhilePending = uefiSvc.RemoveStaleToolEntries("", "");
            Assert.Equal(0, cleanedWhilePending, "Pending BootNext blocks stale-entry cleanup");
            Assert.True(fw.Variables.ContainsKey("Boot0003"), "Pending Boot0003 preserved while BootNext is active");
        }

        [Fact]
        public void RamdiskFallback_AutomaticallyTriggers_OnLegacy_FastBoot_SecureBoot_AndNvramFailure_WithProperWinload()
        {
            string[] rule4Scenarios = new string[] { "LEGACY_OS_MODE", "BIOS_FASTBOOT_ACTIVE", "SECUREBOOT_UNSIGNED_EFI", "UEFI_4STAGE_FAILURE" };

            for (int i = 0; i < rule4Scenarios.Length; i++)
            {
                string scenario = rule4Scenarios[i];
                bool isLegacyOs = (scenario == "LEGACY_OS_MODE");

                MockRamdiskFileSystem ramFs = CreateReadyWinPeRamdiskFs(true);
                string createdGuid = "{11112222-3333-4444-5555-66667777000" + i + "}";
                string activeBootSeq = "";
                string lastSetPath = "";

                MockProcessRunner proc = new MockProcessRunner();
                proc.Handler = delegate(string exe, string args, string stdin)
                {
                    if (exe.EndsWith("shutdown.exe", StringComparison.OrdinalIgnoreCase))
                        throw new InvalidOperationException("Reboot must never run when options.Reboot is false!");

                    if (args == "/enum {bootmgr}")
                    {
                        return string.IsNullOrEmpty(activeBootSeq)
                            ? MockProcessRunner.Ok("--------", "identifier {bootmgr}")
                            : MockProcessRunner.Ok("--------", "identifier {bootmgr}", "bootsequence " + activeBootSeq);
                    }
                    if (args == "/enum osloader")
                        return MockProcessRunner.Ok();
                    if (args == "/enum {ramdiskoptions}")
                        return MockProcessRunner.Ok(
                            "--------",
                            "identifier {ramdiskoptions}",
                            "ramdisksdidevice partition=C:",
                            "ramdisksdipath \\_OneClickPE_Tmp\\boot.sdi");
                    if (args.StartsWith("/create /d \"OneClick WinPE RAMDISK\"", StringComparison.Ordinal))
                        return MockProcessRunner.Ok("The entry " + createdGuid + " was successfully created.");
                    if (args.StartsWith("/set " + createdGuid + " path ", StringComparison.Ordinal))
                    {
                        lastSetPath = args.Substring(("/set " + createdGuid + " path ").Length).Trim();
                        return MockProcessRunner.Ok();
                    }
                    if (args == "/bootsequence " + createdGuid)
                    {
                        activeBootSeq = createdGuid;
                        return MockProcessRunner.Ok();
                    }
                    if (args == "/enum " + createdGuid)
                    {
                        return MockProcessRunner.Ok(
                            "--------",
                            "identifier " + createdGuid,
                            "device ramdisk=[C:]\\_OneClickPE_Tmp\\boot.wim,{ramdiskoptions}",
                            "path " + lastSetPath,
                            "description OneClick WinPE RAMDISK",
                            "osdevice ramdisk=[C:]\\_OneClickPE_Tmp\\boot.wim,{ramdiskoptions}",
                            "winpe Yes");
                    }
                    // Fail UEFI fwbootmgr for UEFI_4STAGE_FAILURE test
                    if (args == "/enum {fwbootmgr}" || args == "/enum firmware")
                        return MockProcessRunner.Fail(1, "Simulated NVRAM failure");

                    return MockProcessRunner.Ok();
                };

                MockStorageBackend storage = new MockStorageBackend();
                MockFirmwareProvider fw = new MockFirmwareProvider();
                DiskInventoryService diskSvc = new DiskInventoryService(storage, proc, null);
                UsbClassifierService classifier = new UsbClassifierService(diskSvc, null);
                VendorBiosService biosSvc = new VendorBiosService(new MockBiosEnvironmentSource(), diskSvc, proc);
                UefiBootService uefiSvc = new UefiBootService(diskSvc, fw, proc);
                RamdiskBootService ramSvc = new RamdiskBootService(ramFs, proc);
                OneClickBootFacade facade = new OneClickBootFacade(diskSvc, classifier, biosSvc, uefiSvc, ramSvc, proc);

                UsbDiskBootInfo winPeUsb = CreateWinPeUsbModel(true);
                UsbBootSnapshot snap = new UsbBootSnapshot();
                snap.SysInfo = new SystemHardwareInfo { Vendor = "Samsung", HintVendor = "Samsung", ModelName = isLegacyOs ? "Samsung Desktop (S4)" : "Samsung DB400T9A" };
                snap.BiosDiag = new BiosDiagnostics
                {
                    BootMode = new BootModeDiagnostics { IsUefi = !isLegacyOs, Mode = isLegacyOs ? "Legacy" : "UEFI" }
                };
                snap.Decision = new UsbBootDecision
                {
                    Rule = scenario == "UEFI_4STAGE_FAILURE" ? 2 : 4,
                    Action = scenario == "UEFI_4STAGE_FAILURE" ? BootActions.DirectUsbBoot : BootActions.BiosSetup,
                    ReasonCode = scenario,
                    TargetUsb = winPeUsb,
                    CanFallbackToRamdisk = true,
                    UseRamdisk = scenario != "UEFI_4STAGE_FAILURE"
                };

                BootExecutionOptions opts = new BootExecutionOptions { Reboot = false };
                OneClickBootExecutionResult exec = facade.ExecuteFromSnapshot(snap, opts);

                Assert.True(exec.Success && exec.Registered && exec.UsedRamdisk, scenario + " must succeed via C: RAMDISK fallback");
                Assert.Equal("WinPE RAMDISK (C:)", exec.Method, scenario + " method is WinPE RAMDISK (C:)");
                Assert.False(exec.RebootTriggered, "No reboot triggered in test");
                Assert.True(ramFs.FileExists(@"C:\_OneClickPE_Tmp\boot.wim"), scenario + " staged boot.wim");
                Assert.True(ramFs.FileExists(@"C:\_OneClickPE_Tmp\boot.sdi"), scenario + " staged boot.sdi");
                Assert.Equal(
                    isLegacyOs ? @"\windows\system32\boot\winload.exe" : @"\windows\system32\boot\winload.efi",
                    lastSetPath,
                    scenario + " selected right winload binary for OS firmware mode");
            }
        }

        [Fact]
        public void RamdiskEngine_RejectsVentoyAndOsInstaller_RollsBackOnLowSpaceOrBcdFailure_AndHandlesStartupCleanupVsWinPeXDrive()
        {
            // 1) Ventoy (no direct boot.wim) and Windows 11 OS Installer USB (has install.wim) must NEVER run RAMDISK!
            MockRamdiskFileSystem fs = CreateReadyWinPeRamdiskFs(false); // USB lacks boot.sdi -> tests System32\boot.sdi fallback too
            MockProcessRunner proc = new MockProcessRunner();
            RamdiskBootService ramSvc = new RamdiskBootService(fs, proc);

            UsbDiskBootInfo ventoyUsb = new UsbDiskBootInfo
            {
                DiskNumber = 2,
                IsBootable = true,
                IsVentoy = true,
                BootMediaProfile = BootMediaProfiles.Ventoy,
                HasDirectBootWim = false,
                IsWinPeRamdiskCompatible = false
            };
            RamdiskSetupResult vtoyRes = ramSvc.SetupWinPeRamdiskBoot(ventoyUsb, true, false);
            Assert.False(vtoyRes.Success, "Ventoy is rejected by RamdiskBootService");
            Assert.Equal("RAMDISK_INCOMPATIBLE_MEDIA", vtoyRes.ReasonCode, "Reason RAMDISK_INCOMPATIBLE_MEDIA");
            Assert.Equal(0, fs.CreateDirCount, "Zero directories created on C: for Ventoy");

            UsbDiskBootInfo winInstallerUsb = CreateWinPeUsbModel(false);
            winInstallerUsb.HasWindowsInstallImage = true;
            winInstallerUsb.IsWinPeRamdiskCompatible = false;
            RamdiskSetupResult instRes = ramSvc.SetupWinPeRamdiskBoot(winInstallerUsb, true, false);
            Assert.False(instRes.Success, "Windows OS Setup USB (install.wim present) is rejected by RamdiskBootService");
            Assert.Equal(0, fs.CreateDirCount, "Zero directories created on C: for OS Installer");

            // 2) Low C: free space (< boot.wim size + 512MB) -> immediate abort with ZERO C: mutations!
            UsbDiskBootInfo validPe = CreateWinPeUsbModel(false); // Uses C:\Windows\System32\boot.sdi fallback!
            fs.AvailableFreeBytes = validPe.BootWimSizeBytes + (200L * 1024 * 1024); // Only +200MB (< +512MB threshold)
            RamdiskSetupResult lowSpaceRes = ramSvc.SetupWinPeRamdiskBoot(validPe, true, false);
            Assert.False(lowSpaceRes.Success, "Low C: free space rejected");
            Assert.Equal("INSUFFICIENT_DISK_SPACE", lowSpaceRes.ReasonCode, "Reason INSUFFICIENT_DISK_SPACE");
            Assert.Equal(0, fs.CreateDirCount, "Low free space check aborts before creating C:\\_OneClickPE_Tmp");
            Assert.Equal(0, fs.CopyCount, "Low free space check copies zero files");
            Assert.Equal(0, proc.Calls.Count, "Low free space check invokes zero bcdedit commands");

            // 3) BCD Read-Back failure (e.g. /enum returns device=unknown) -> immediate rollback of BCD entry AND C:\_OneClickPE_Tmp!
            fs.AvailableFreeBytes = 20L * 1024 * 1024 * 1024;
            string badGuid = "{deadbeef-1111-2222-3333-444455556666}";
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {bootmgr}")
                    return MockProcessRunner.Ok("--------", "identifier {bootmgr}");
                if (args == "/enum osloader")
                    return MockProcessRunner.Ok();
                if (args == "/enum {ramdiskoptions}")
                    return MockProcessRunner.Ok("--------", "identifier {ramdiskoptions}", "ramdisksdidevice partition=C:", "ramdisksdipath \\_OneClickPE_Tmp\\boot.sdi");
                if (args.StartsWith("/create /d \"OneClick WinPE RAMDISK\"", StringComparison.Ordinal))
                    return MockProcessRunner.Ok("Created " + badGuid);
                if (args == "/enum " + badGuid)
                    return MockProcessRunner.Ok("--------", "identifier " + badGuid, "device unknown", "osdevice unknown", "path \\windows\\system32\\boot\\winload.efi", "description OneClick WinPE RAMDISK");
                return MockProcessRunner.Ok();
            };

            RamdiskSetupResult rbFail = ramSvc.SetupWinPeRamdiskBoot(validPe, true, false);
            Assert.False(rbFail.Success, "BCD read-back device=unknown fails setup");
            Assert.False(rbFail.UnsafeToReboot, "Verified rollback leaves system safe");
            Assert.False(fs.DirectoryExists(@"C:\_OneClickPE_Tmp"), "Rollback deleted C:\\_OneClickPE_Tmp");
            Assert.True(proc.Calls.Any(delegate(string c) { return c.Contains("/delete " + badGuid + " /f"); }), "Rollback deleted broken OSLoader GUID");

            // 4) Post-boot CleanupStaleRamdiskArtifacts: Normal Windows (C:) cleans BCD + folder, WinPE (X:) skips completely!
            fs.CreateDirectory(@"C:\_OneClickPE_Tmp");
            fs.Files[@"C:\_OneClickPE_Tmp\boot.wim"] = new byte[] { 1, 2, 3 };
            string staleRamGuid = "{cccccccc-1111-2222-3333-444444444444}";
            proc.Calls.Clear();
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum osloader")
                    return MockProcessRunner.Ok(
                        "--------", "identifier {current}", "description Windows 11",
                        "--------", "identifier " + staleRamGuid, "description OneClick WinPE RAMDISK");
                return MockProcessRunner.Ok();
            };

            // 4A: Inside WinPE (SystemDrive == X:) -> must NOT touch BCD or C:\_OneClickPE_Tmp!
            fs.SystemDrive = "X:";
            RamdiskCleanupResult winPeSkip = ramSvc.CleanupStaleRamdiskArtifacts();
            Assert.True(winPeSkip.SkippedInWinPe && !winPeSkip.Executed, "WinPE X: skips stale artifact cleanup");
            Assert.Equal(0, proc.Calls.Count, "WinPE X: runs zero bcdedit commands");
            Assert.True(fs.DirectoryExists(@"C:\_OneClickPE_Tmp"), "C:\\_OneClickPE_Tmp untouched while in WinPE X:");

            // 4B: Normal Windows (SystemDrive == C:) -> deletes stale BCD entry + C:\_OneClickPE_Tmp!
            fs.SystemDrive = "C:";
            RamdiskCleanupResult winClean = ramSvc.CleanupStaleRamdiskArtifacts();
            Assert.True(winClean.Executed && !winClean.SkippedInWinPe, "Normal Windows executes startup cleanup");
            Assert.Equal(1, winClean.RemovedBcdGuids.Count, "Removed 1 stale OneClick WinPE RAMDISK BCD entry");
            Assert.Equal(staleRamGuid, winClean.RemovedBcdGuids[0], "Removed exact stale GUID");
            Assert.True(winClean.RemovedTempFolder, "Removed stale C:\\_OneClickPE_Tmp folder");
            Assert.False(fs.DirectoryExists(@"C:\_OneClickPE_Tmp"), "C:\\_OneClickPE_Tmp no longer exists");

            fs.CreateDirectory(@"C:\_OneClickPE_Tmp");
            proc.Calls.Clear();
            proc.Handler = delegate { return MockProcessRunner.Fail(5, "Access denied"); };
            RamdiskCleanupResult uncertain = ramSvc.CleanupStaleRamdiskArtifacts();
            Assert.Equal(1, uncertain.Errors.Count, "Reports failure to enumerate BCD after fallback");
            Assert.Equal(2, proc.Calls.Count, "Only BCD enumeration is attempted");
            Assert.True(fs.DirectoryExists(@"C:\_OneClickPE_Tmp"), "Preserves staging when BCD cannot be verified");
        }

        [Fact]
        public void UefiBcdStage2AddLast_UnknownDeviceRejection_MbrLoadOption_AndBootNextRollback_AreVerified()
        {
            // 1) MBR EFI_LOAD_OPTION binary verification & zero-signature / path-traversal rejection
            byte[] mbrOpt = UefiBootService.NewMbrEfiLoadOption(2, 60061696UL, 65536UL, 0x12345678U, @"\EFI\BOOT\BOOTX64.EFI");
            Assert.True(UefiBootService.IsOneClickBootNextOptionPayload(mbrOpt), "MBR option carries OneClick BootNext UTF-16LE header");
            int hdOffset = 6 + Encoding.Unicode.GetByteCount(BootConstants.FirmwareBootNextLabel + "\0");
            Assert.Equal("04-01-2A-00", BitConverter.ToString(mbrOpt, hdOffset, 4), "MBR HD node header 04-01-2A-00");
            Assert.Equal("78-56-34-12", BitConverter.ToString(mbrOpt, hdOffset + 24, 4), "MBR 32-bit signature little-endian");
            Assert.Equal("01-01", BitConverter.ToString(mbrOpt, hdOffset + 40, 2), "MBR format=1, signatureType=1");

            bool zeroRej = false;
            try { UefiBootService.NewMbrEfiLoadOption(2, 16, 32, 0, @"\EFI\BOOT\BOOTX64.EFI"); }
            catch (ArgumentException) { zeroRej = true; }
            Assert.True(zeroRej, "Zero MBR disk signature rejected");

            bool travRej = false;
            try { UefiBootService.NewGptEfiLoadOption(1, 16, 32, Guid.NewGuid(), @"\EFI\..\BOOTX64.EFI"); }
            catch (ArgumentException) { travRej = true; }
            Assert.True(travRej, "Path traversal outside \\EFI rejected");

            // 2) Stage 2 BCD /addlast success + device=unknown read-back rejection
            MockFirmwareProvider fw = new MockFirmwareProvider();
            fw.DosTargets["E:"] = @"\Device\HarddiskVolume44";
            string newBcdGuid = "{abcd1234-1234-1234-1234-1234567890ab}";
            fw.OnCreateBcdObject = delegate(string label)
            {
                return new BcdObjectCreateResult { Success = true, Guid = newBcdGuid };
            };

            bool simulateUnknownReadback = false;
            string activeFwBootSeq = "";
            MockProcessRunner proc = new MockProcessRunner();
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {fwbootmgr}")
                {
                    return string.IsNullOrEmpty(activeFwBootSeq)
                        ? MockProcessRunner.Ok("--------", "identifier {fwbootmgr}")
                        : MockProcessRunner.Ok("--------", "identifier {fwbootmgr}", "bootsequence " + activeFwBootSeq);
                }
                if (args == "/enum firmware")
                    return MockProcessRunner.Ok("--------", "identifier {fwbootmgr}");
                if (args == "/enum " + newBcdGuid)
                {
                    string dev = simulateUnknownReadback ? "unknown" : "partition=E:";
                    return MockProcessRunner.Ok(
                        "--------", "identifier " + newBcdGuid,
                        "device " + dev,
                        "path \\EFI\\BOOT\\BOOTX64.EFI",
                        "description OneClick USB Boot");
                }
                if (args == "/set {fwbootmgr} bootsequence " + newBcdGuid)
                {
                    activeFwBootSeq = newBcdGuid;
                    return MockProcessRunner.Ok();
                }
                if (args == "/enum all")
                    return MockProcessRunner.Ok("--------", "identifier {bootmgr}");
                return MockProcessRunner.Ok();
            };

            UefiBootService uefiSvc = new UefiBootService(new DiskInventoryService(new MockStorageBackend(), proc, null), fw, proc);
            UsbDiskBootInfo usb = new UsbDiskBootInfo
            {
                DiskNumber = 4,
                BestBootPartNum = 1,
                BestBootFs = "FAT32",
                BestBootDevice = "partition=E:",
                BestEfiRelPath = @"\EFI\BOOT\BOOTX64.EFI",
                CanDirectEfiBoot = true
            };

            UefiDirectSetupResult okBcd = uefiSvc.InvokeDirectUsbEfiBootSetup(usb, false);
            Assert.True(okBcd.Success, "Stage 2 BCD setup succeeds when device & bootsequence read-back verify");
            Assert.True(proc.Calls.Any(delegate(string c) { return c.Contains("displayorder " + newBcdGuid + " /addlast"); }), "Adds /addlast for orphan-GC protection");

            // Now test device=unknown read-back rejection & cleanup
            activeFwBootSeq = "";
            proc.Calls.Clear();
            simulateUnknownReadback = true;
            UefiDirectSetupResult badBcd = uefiSvc.InvokeDirectUsbEfiBootSetup(usb, false);
            Assert.False(badBcd.Success, "Stage 2 BCD rejects device=unknown read-back");
            Assert.False(badBcd.UnsafeToReboot, "Deleted broken BCD entry cleanly");
            Assert.True(proc.Calls.Any(delegate(string c) { return c.Contains("/delete " + newBcdGuid + " /f"); }), "Broken BCD GUID deleted");

            // 3) UEFI Variable BootNext read-back attribute fault triggers full rollback (Delete BootNext -> Delete Boot0002)
            MockFirmwareProvider fwVar = new MockFirmwareProvider();
            fwVar.Variables["BootOrder"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = new byte[] { 0, 0 } };
            fwVar.Variables["BootCurrent"] = new UefiVariableValue { Error = 0, Attributes = 7U, Bytes = new byte[] { 1, 0 } };
            fwVar.ReadFaultMode = "BadBootNextAttr";
            UefiBootService uefiVarSvc = new UefiBootService(new DiskInventoryService(new MockStorageBackend(), proc, null), fwVar, proc);

            UefiBootNextRegisterResult rolledBack = uefiVarSvc.RegisterUefiBootNext(mbrOpt);
            Assert.False(rolledBack.Success, "BootNext read-back attribute mismatch fails registration");
            Assert.False(rolledBack.UnsafeToReboot, "Verified UEFI rollback leaves system safe");
            Assert.Equal("Write Boot0002|Write BootNext|Delete BootNext|Delete Boot0002", string.Join("|", fwVar.VariableWrites), "Rollback deletes BootNext before Boot0002");
        }

        [Fact]
        public void ForceRamdisk_DisableRamdisk_AndSha256IntegrityMismatchRollback_WorkCorrectly()
        {
            // 1) SHA-256 copy corruption immediately rolls back C:\_OneClickPE_Tmp without touching BCD
            MockRamdiskFileSystem corruptFs = CreateReadyWinPeRamdiskFs(true);
            corruptFs.CorruptCopyHash = true;
            MockProcessRunner proc = new MockProcessRunner();
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {bootmgr}") return MockProcessRunner.Ok("--------", "identifier {bootmgr}");
                return MockProcessRunner.Ok();
            };

            RamdiskBootService corruptSvc = new RamdiskBootService(corruptFs, proc);
            UsbDiskBootInfo peUsb = CreateWinPeUsbModel(true);
            RamdiskSetupResult hashFail = corruptSvc.SetupWinPeRamdiskBoot(peUsb, true, false);
            Assert.False(hashFail.Success, "SHA-256 copy mismatch aborts RAMDISK setup");
            Assert.Equal("STAGING_INTEGRITY_FAILED", hashFail.ReasonCode, "Reason STAGING_INTEGRITY_FAILED");
            Assert.False(corruptFs.DirectoryExists(@"C:\_OneClickPE_Tmp"), "Corrupted C:\\_OneClickPE_Tmp cleaned immediately");

            // 2) DisableRamdisk = true prevents Rule 4 RAMDISK auto-fallback and returns BIOS_SETUP fallback action
            MockRamdiskFileSystem cleanFs = CreateReadyWinPeRamdiskFs(true);
            OneClickBootFacade facade = new OneClickBootFacade(
                new DiskInventoryService(new MockStorageBackend(), proc, null),
                new UsbClassifierService(),
                new VendorBiosService(new MockBiosEnvironmentSource(), new DiskInventoryService(new MockStorageBackend(), proc, null), proc),
                new UefiBootService(new DiskInventoryService(new MockStorageBackend(), proc, null), new MockFirmwareProvider(), proc),
                new RamdiskBootService(cleanFs, proc),
                proc);

            UsbBootSnapshot r4Snap = new UsbBootSnapshot
            {
                SysInfo = new SystemHardwareInfo { Vendor = "HP", HintVendor = "HP" },
                BiosDiag = new BiosDiagnostics { BootMode = new BootModeDiagnostics { IsUefi = false, Mode = "Legacy" } },
                Decision = new UsbBootDecision { Rule = 4, Action = BootActions.BiosSetup, ReasonCode = "LEGACY_OS_MODE", TargetUsb = peUsb }
            };
            OneClickBootExecutionResult disabledExec = facade.ExecuteFromSnapshot(r4Snap, new BootExecutionOptions { DisableRamdisk = true, Reboot = false });
            Assert.False(disabledExec.UsedRamdisk, "DisableRamdisk=true prevents RAMDISK execution");
            Assert.Equal(BootActions.BiosSetup, disabledExec.FallbackAction, "Falls back to BIOS_SETUP when RAMDISK is disabled");
            Assert.Equal(0, cleanFs.CreateDirCount, "Zero staging folder activity when DisableRamdisk=true");

            // 3) ForceRamdisk = true (--ramdisk) forces C: RAMDISK even on UEFI Rule 2 WinPE USB, while rejecting Ventoy!
            string forcedGuid = "{77778888-9999-aaaa-bbbb-cccccccccccc}";
            string forcedBootSeq = "";
            proc.Handler = delegate(string exe, string args, string stdin)
            {
                if (args == "/enum {bootmgr}")
                    return string.IsNullOrEmpty(forcedBootSeq)
                        ? MockProcessRunner.Ok("--------", "identifier {bootmgr}")
                        : MockProcessRunner.Ok("--------", "identifier {bootmgr}", "bootsequence " + forcedBootSeq);
                if (args == "/enum osloader")
                    return MockProcessRunner.Ok();
                if (args == "/enum {ramdiskoptions}")
                    return MockProcessRunner.Ok("--------", "identifier {ramdiskoptions}", "ramdisksdidevice partition=C:", "ramdisksdipath \\_OneClickPE_Tmp\\boot.sdi");
                if (args.StartsWith("/create /d \"OneClick WinPE RAMDISK\"", StringComparison.Ordinal))
                    return MockProcessRunner.Ok("Created " + forcedGuid);
                if (args == "/bootsequence " + forcedGuid)
                {
                    forcedBootSeq = forcedGuid;
                    return MockProcessRunner.Ok();
                }
                if (args == "/enum " + forcedGuid)
                    return MockProcessRunner.Ok(
                        "--------", "identifier " + forcedGuid,
                        "device ramdisk=[C:]\\_OneClickPE_Tmp\\boot.wim,{ramdiskoptions}",
                        "osdevice ramdisk=[C:]\\_OneClickPE_Tmp\\boot.wim,{ramdiskoptions}",
                        "path \\windows\\system32\\boot\\winload.efi",
                        "description OneClick WinPE RAMDISK");
                return MockProcessRunner.Ok();
            };

            UsbBootSnapshot r2WinPeSnap = new UsbBootSnapshot
            {
                SysInfo = new SystemHardwareInfo { Vendor = "Dell", HintVendor = "Dell", ModelName = "Dell Desktop (D8)" },
                BiosDiag = new BiosDiagnostics { BootMode = new BootModeDiagnostics { IsUefi = true, Mode = "UEFI" } },
                Decision = new UsbBootDecision { Rule = 2, Action = BootActions.DirectUsbBoot, ReasonCode = "READY_SINGLE_USB", TargetUsb = peUsb }
            };
            OneClickBootExecutionResult forcedExec = facade.ExecuteFromSnapshot(r2WinPeSnap, new BootExecutionOptions { ForceRamdisk = true, Reboot = false });
            Assert.True(forcedExec.Success && forcedExec.Registered && forcedExec.UsedRamdisk, "ForceRamdisk=true succeeds on UEFI Rule 2 WinPE USB");
            Assert.Equal("WinPE RAMDISK (C:)", forcedExec.Method, "ForceRamdisk method is WinPE RAMDISK (C:)");

            UsbDiskBootInfo ventoyTarget = new UsbDiskBootInfo { DiskNumber = 9, IsBootable = true, IsVentoy = true, BootMediaProfile = BootMediaProfiles.Ventoy };
            UsbBootSnapshot r2VentoySnap = new UsbBootSnapshot
            {
                SysInfo = r2WinPeSnap.SysInfo,
                BiosDiag = r2WinPeSnap.BiosDiag,
                Decision = new UsbBootDecision { Rule = 2, Action = BootActions.DirectUsbBoot, TargetUsb = ventoyTarget }
            };
            OneClickBootExecutionResult forcedVentoy = facade.ExecuteFromSnapshot(r2VentoySnap, new BootExecutionOptions { ForceRamdisk = true, Reboot = false });
            Assert.False(forcedVentoy.Success && forcedVentoy.UsedRamdisk, "ForceRamdisk=true is rejected for Ventoy USB");
            Assert.Equal("RAMDISK_INCOMPATIBLE_MEDIA", forcedVentoy.Error, "Error is RAMDISK_INCOMPATIBLE_MEDIA");
        }

        private static MockRamdiskFileSystem CreateReadyWinPeRamdiskFs(bool sdiOnUsb)
        {
            MockRamdiskFileSystem fs = new MockRamdiskFileSystem();
            byte[] wimBytes = Encoding.ASCII.GetBytes("SYNTHETIC_WINPE_BOOT_WIM_IMAGE_DATA_1234567890");
            byte[] sdiBytes = Encoding.ASCII.GetBytes("SYNTHETIC_BOOT_SDI_DATA");
            fs.Files[@"E:\sources\boot.wim"] = wimBytes;
            if (sdiOnUsb)
                fs.Files[@"E:\boot\boot.sdi"] = sdiBytes;
            else
                fs.Files[@"C:\Windows\System32\boot.sdi"] = sdiBytes;
            return fs;
        }

        private static UsbDiskBootInfo CreateWinPeUsbModel(bool sdiOnUsb)
        {
            return new UsbDiskBootInfo
            {
                DiskNumber = 3,
                Model = "PhoenixPE USB",
                DisplayLabel = "PhoenixPE USB",
                PartitionStyle = "GPT",
                IsBootable = true,
                IsUefiBootable = true,
                HasFatBootPartition = true,
                CanDirectEfiBoot = true,
                BestBootFs = "FAT32",
                BestBootPartNum = 1,
                BestBootDevice = "partition=E:",
                BestEfiRelPath = @"\EFI\BOOT\BOOTX64.EFI",
                BootMediaProfile = BootMediaProfiles.StandardWinPE,
                HasDirectBootWim = true,
                BootWimPartNum = 1,
                BootWimSourcePath = @"E:\sources\boot.wim",
                BootWimSizeBytes = 46,
                BootSdiSourcePath = sdiOnUsb ? @"E:\boot\boot.sdi" : "",
                HasWindowsInstallImage = false,
                IsWinPeRamdiskCompatible = true
            };
        }
    }
}
