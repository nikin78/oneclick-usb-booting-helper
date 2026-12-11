using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public interface IRamdiskFileSystem
    {
        string GetSystemDrive();
        string GetSystemRoot();
        long GetAvailableFreeBytes(string driveRoot);
        bool FileExists(string path);
        long GetFileSize(string path);
        bool DirectoryExists(string path);
        void CreateDirectory(string path);
        void CopyFileWithHash(string sourcePath, string destinationPath, out long srcSize, out string srcSha256, out long dstSize, out string dstSha256);
        bool DeleteDirectorySafe(string directoryPath);
    }

    public sealed class Win32RamdiskFileSystem : IRamdiskFileSystem
    {
        private readonly IStorageBackend _storageBackend;
        private readonly DiskInventoryService _diskService;

        public Win32RamdiskFileSystem()
            : this(new DiskInventoryService())
        {
        }

        public Win32RamdiskFileSystem(DiskInventoryService diskService)
        {
            _diskService = diskService ?? new DiskInventoryService();
            _storageBackend = _diskService.StorageBackend;
        }

        public string GetSystemDrive()
        {
            return _storageBackend.GetSystemDrive();
        }

        public string GetSystemRoot()
        {
            string sr = Environment.GetEnvironmentVariable("SystemRoot");
            if (!string.IsNullOrEmpty(sr)) return sr.TrimEnd('\\');
            return GetSystemDrive().TrimEnd('\\') + @"\Windows";
        }

        public long GetAvailableFreeBytes(string driveRoot)
        {
            string letter = (driveRoot ?? "C:").Trim().TrimEnd('\\');
            DriveInfo di = new DriveInfo(letter);
            return di.AvailableFreeSpace;
        }

        public bool FileExists(string path)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            int dNum;
            int pNum;
            string rel;
            if (TryParseRawFatUri(path, out dNum, out pNum, out rel))
            {
                IBootVolumeInspector insp = OpenRawFatPartitionByNumber(dNum, pNum);
                if (insp == null) return false;
                using (insp as IDisposable)
                {
                    return insp.FileExists(rel);
                }
            }
            try { return File.Exists(path); }
            catch { return false; }
        }

        public long GetFileSize(string path)
        {
            if (string.IsNullOrWhiteSpace(path)) return -1;
            int dNum;
            int pNum;
            string rel;
            if (TryParseRawFatUri(path, out dNum, out pNum, out rel))
            {
                IBootVolumeInspector insp = OpenRawFatPartitionByNumber(dNum, pNum);
                if (insp == null) return -1;
                using (insp as IDisposable)
                {
                    return insp.GetFileLength(rel);
                }
            }
            try
            {
                FileInfo fi = new FileInfo(path);
                return fi.Exists ? fi.Length : -1;
            }
            catch
            {
                return -1;
            }
        }

        public bool DirectoryExists(string path)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            try { return Directory.Exists(path); }
            catch { return false; }
        }

        public void CreateDirectory(string path)
        {
            Directory.CreateDirectory(path);
        }

        public void CopyFileWithHash(string sourcePath, string destinationPath, out long srcSize, out string srcSha256, out long dstSize, out string dstSha256)
        {
            srcSize = 0;
            dstSize = 0;
            srcSha256 = "";
            dstSha256 = "";

            int dNum;
            int pNum;
            string rel;
            if (TryParseRawFatUri(sourcePath, out dNum, out pNum, out rel))
            {
                IBootVolumeInspector insp = OpenRawFatPartitionByNumber(dNum, pNum);
                if (insp == null) throw new FileNotFoundException("Cannot open RawFat source partition: " + sourcePath);
                using (insp as IDisposable)
                {
                    long len = insp.GetFileLength(rel);
                    if (len <= 0 || len > int.MaxValue) throw new IOException("Unsupported RawFat file length: " + len);
                    byte[] rawBytes = insp.ReadFileBytes(rel, (int)len);
                    if (rawBytes == null || rawBytes.Length != len) throw new IOException("Failed reading complete RawFat file: " + rel);
                    srcSize = rawBytes.Length;
                    using (SHA256 sha = SHA256.Create())
                    {
                        srcSha256 = BytesToHex(sha.ComputeHash(rawBytes));
                    }
                    File.WriteAllBytes(destinationPath, rawBytes);
                }
            }
            else
            {
                using (FileStream inStream = new FileStream(sourcePath, FileMode.Open, FileAccess.Read, FileShare.Read))
                using (FileStream outStream = new FileStream(destinationPath, FileMode.Create, FileAccess.Write, FileShare.None))
                using (SHA256 sha = SHA256.Create())
                {
                    byte[] buf = new byte[1024 * 1024];
                    int read;
                    while ((read = inStream.Read(buf, 0, buf.Length)) > 0)
                    {
                        sha.TransformBlock(buf, 0, read, null, 0);
                        outStream.Write(buf, 0, read);
                        srcSize += read;
                    }
                    sha.TransformFinalBlock(new byte[0], 0, 0);
                    outStream.Flush(true);
                    srcSha256 = BytesToHex(sha.Hash);
                }
            }

            // Independent read-back hash check on destination file
            using (FileStream verifyStream = new FileStream(destinationPath, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (SHA256 shaVerify = SHA256.Create())
            {
                dstSize = verifyStream.Length;
                dstSha256 = BytesToHex(shaVerify.ComputeHash(verifyStream));
            }
        }

        public bool DeleteDirectorySafe(string directoryPath)
        {
            if (string.IsNullOrWhiteSpace(directoryPath)) return false;
            if (!Directory.Exists(directoryPath)) return true;

            DirectoryInfo di = new DirectoryInfo(directoryPath);
            if ((di.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                throw new IOException("Refusing to recursively delete reparse point: " + directoryPath);
            }

            ClearReadOnlyAttributesRecursive(di);
            Directory.Delete(directoryPath, true);
            return !Directory.Exists(directoryPath);
        }

        private static void ClearReadOnlyAttributesRecursive(DirectoryInfo dir)
        {
            try { dir.Attributes = FileAttributes.Normal; } catch { }
            FileInfo[] files = dir.GetFiles();
            for (int i = 0; i < files.Length; i++)
            {
                try { files[i].Attributes = FileAttributes.Normal; } catch { }
            }
            DirectoryInfo[] subDirs = dir.GetDirectories();
            for (int i = 0; i < subDirs.Length; i++)
            {
                if ((subDirs[i].Attributes & FileAttributes.ReparsePoint) == 0)
                    ClearReadOnlyAttributesRecursive(subDirs[i]);
            }
        }

        private IBootVolumeInspector OpenRawFatPartitionByNumber(int diskNum, int partNum)
        {
            List<NormalizedPartition> parts = _diskService.GetDiskPartitionsNormalized(diskNum, null);
            NormalizedPartition p = parts.FirstOrDefault(delegate(NormalizedPartition x) { return x.PartitionNumber == partNum; });
            if (p == null || !p.Offset.HasValue || p.Offset.Value <= 0 || p.Size <= 0) return null;

            IBootVolumeInspector insp;
            return _storageBackend.TryOpenRawFatPartition(diskNum, p.Offset.Value, p.Size, null, out insp) ? insp : null;
        }

        internal static bool TryParseRawFatUri(string uri, out int diskNumber, out int partNumber, out string relativePath)
        {
            diskNumber = -1;
            partNumber = -1;
            relativePath = "";
            if (string.IsNullOrEmpty(uri) || !uri.StartsWith("rawfat://", StringComparison.OrdinalIgnoreCase))
                return false;

            Match m = Regex.Match(uri, @"^rawfat://disk(\d+)/part(\d+)/(.+)$", RegexOptions.IgnoreCase);
            if (!m.Success) return false;
            diskNumber = int.Parse(m.Groups[1].Value);
            partNumber = int.Parse(m.Groups[2].Value);
            relativePath = m.Groups[3].Value.Replace('/', '\\');
            return true;
        }

        private static string BytesToHex(byte[] bytes)
        {
            if (bytes == null) return "";
            StringBuilder sb = new StringBuilder(bytes.Length * 2);
            for (int i = 0; i < bytes.Length; i++)
            {
                sb.Append(bytes[i].ToString("X2"));
            }
            return sb.ToString();
        }
    }

    /// <summary>
    /// WinPE-only C: RAMDISK hybrid boot engine (Option A).
    /// Stages sources\boot.wim and boot.sdi into C:\_OneClickPE_Tmp with size/SHA-256 verification,
    /// registers {ramdiskoptions} + dedicated OSLoader entry ("OneClick WinPE RAMDISK") + one-time
    /// {bootmgr} bootsequence with /enum read-back verification and automatic rollback/post-boot cleanup.
    /// </summary>
    public sealed class RamdiskBootService
    {
        private static readonly Regex BracedGuidRegex = new Regex(@"\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}", RegexOptions.Compiled);

        private readonly IRamdiskFileSystem _fs;
        private readonly IProcessRunner _processRunner;

        public RamdiskBootService()
            : this(new Win32RamdiskFileSystem(), new Win32ProcessRunner())
        {
        }

        public RamdiskBootService(IRamdiskFileSystem fileSystem, IProcessRunner processRunner)
        {
            _fs = fileSystem ?? new Win32RamdiskFileSystem();
            _processRunner = processRunner ?? new Win32ProcessRunner();
        }

        public bool IsWinPeEnvironment()
        {
            string sysDrive = (_fs.GetSystemDrive() ?? "").Trim().TrimEnd('\\');
            return string.Equals(sysDrive, "X:", StringComparison.OrdinalIgnoreCase);
        }

        public string GetStagingDirectoryPath()
        {
            string sysDrive = (_fs.GetSystemDrive() ?? "C:").Trim().TrimEnd('\\');
            return sysDrive + @"\" + BootConstants.RamdiskTempFolderName;
        }

        /// <summary>
        /// Automatically removes leftover "OneClick WinPE RAMDISK" BCD entries and C:\_OneClickPE_Tmp
        /// when running in normal Windows (SystemDrive != X:). Skips cleanup inside WinPE (X:).
        /// </summary>
        public RamdiskCleanupResult CleanupStaleRamdiskArtifacts()
        {
            RamdiskCleanupResult res = new RamdiskCleanupResult();
            if (IsWinPeEnvironment())
            {
                res.Executed = false;
                res.SkippedInWinPe = true;
                return res;
            }

            res.Executed = true;
            try
            {
                ProcessRunResult enumOs = _processRunner.Run("bcdedit.exe", "/enum osloader", null, 30000, null);
                if (enumOs.ExitCode != 0)
                {
                    enumOs = _processRunner.Run("bcdedit.exe", "/enum all", null, 30000, null);
                }

                if (enumOs.ExitCode != 0)
                {
                    res.Errors.Add("Could not enumerate BCD entries: " + string.Join(" ", enumOs.Lines).Trim());
                }
                else
                {
                    List<BcdEntry> entries = UsbClassifierService.ParseBcdEntries(enumOs.Lines);
                    for (int i = 0; i < entries.Count; i++)
                    {
                        BcdEntry e = entries[i];
                        if (e == null || !BracedGuidRegex.IsMatch(e.Identifier ?? "")) continue;
                        if (string.Equals(e.Description, BootConstants.RamdiskEntryLabel, StringComparison.Ordinal))
                        {
                            _processRunner.Run("bcdedit.exe", "/bootsequence " + e.Identifier + " /remove", null, 30000, null);
                            _processRunner.Run("bcdedit.exe", "/displayorder " + e.Identifier + " /remove", null, 30000, null);
                            ProcessRunResult delRes = _processRunner.Run("bcdedit.exe", "/delete " + e.Identifier + " /f", null, 30000, null);
                            if (delRes.ExitCode == 0)
                                res.RemovedBcdGuids.Add(e.Identifier);
                            else
                                res.Errors.Add("Failed to delete BCD entry " + e.Identifier + ": " + string.Join(" ", delRes.Lines).Trim());
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                res.Errors.Add("BCD cleanup error: " + ex.Message);
            }

            try
            {
                string stageDir = GetStagingDirectoryPath();
                if (res.Errors.Count == 0 && _fs.DirectoryExists(stageDir))
                {
                    res.RemovedTempFolder = _fs.DeleteDirectorySafe(stageDir);
                    if (!res.RemovedTempFolder)
                        res.Errors.Add("Could not remove the RAMDISK staging directory: " + stageDir);
                }
            }
            catch (Exception ex)
            {
                res.Errors.Add("Temp folder cleanup error: " + ex.Message);
            }

            return res;
        }

        public static bool IsEligibleWinPeUsb(UsbDiskBootInfo usb)
        {
            if (usb == null) return false;
            if (!usb.IsWinPeRamdiskCompatible || !usb.HasDirectBootWim || string.IsNullOrEmpty(usb.BootWimSourcePath))
                return false;
            if (usb.IsVentoy || usb.IsMultiBoot || usb.HasWindowsInstallImage)
                return false;
            if (usb.BootMediaProfile == BootMediaProfiles.Ventoy ||
                usb.BootMediaProfile == BootMediaProfiles.LinuxLiveOrGrub ||
                usb.BootMediaProfile == BootMediaProfiles.WindowsToGo ||
                usb.BootMediaProfile == BootMediaProfiles.MultiOsBootManager)
            {
                return false;
            }
            return true;
        }

        public RamdiskSetupResult SetupWinPeRamdiskBoot(UsbDiskBootInfo usb, bool isUefiOs, bool disableRamdisk)
        {
            RamdiskSetupResult res = new RamdiskSetupResult();

            if (disableRamdisk)
            {
                res.ReasonCode = "RAMDISK_DISABLED";
                res.Error = "RAMDISK boot is disabled by options.";
                return res;
            }

            if (IsWinPeEnvironment())
            {
                res.ReasonCode = "ALREADY_IN_WINPE";
                res.Error = "Cannot stage C: RAMDISK while running inside WinPE (X:).";
                return res;
            }

            if (!IsEligibleWinPeUsb(usb))
            {
                res.ReasonCode = "RAMDISK_INCOMPATIBLE_MEDIA";
                res.Error = "Target USB is not an eligible standalone WinPE/PhoenixPE media with sources\\boot.wim.";
                return res;
            }

            if (!_fs.FileExists(usb.BootWimSourcePath))
            {
                res.ReasonCode = "BOOT_WIM_NOT_FOUND";
                res.Error = "Cannot locate sources\\boot.wim at: " + usb.BootWimSourcePath;
                return res;
            }

            long wimSize = _fs.GetFileSize(usb.BootWimSourcePath);
            if (wimSize <= 0) wimSize = usb.BootWimSizeBytes;
            if (wimSize <= 0)
            {
                res.ReasonCode = "INVALID_BOOT_WIM_SIZE";
                res.Error = "sources\\boot.wim has zero or unreadable file size.";
                return res;
            }

            // Step 2: Resolve boot.sdi (USB \boot\boot.sdi first, then C:\Windows\System32\boot.sdi)
            string sdiSourcePath = "";
            if (!string.IsNullOrEmpty(usb.BootSdiSourcePath) && _fs.FileExists(usb.BootSdiSourcePath))
            {
                sdiSourcePath = usb.BootSdiSourcePath;
            }
            else
            {
                string sysSdi = _fs.GetSystemRoot().TrimEnd('\\') + @"\System32\boot.sdi";
                if (_fs.FileExists(sysSdi))
                {
                    sdiSourcePath = sysSdi;
                }
            }

            if (string.IsNullOrEmpty(sdiSourcePath))
            {
                res.ReasonCode = "BOOT_SDI_NOT_FOUND";
                res.Error = "Cannot locate boot.sdi on USB or in System32\\boot.sdi.";
                return res;
            }

            // Step 1: Verify C: available free space >= boot.wim size + 512MB BEFORE touching C:
            string sysDrive = (_fs.GetSystemDrive() ?? "C:").Trim().TrimEnd('\\');
            long requiredBytes = wimSize + BootConstants.MinRamdiskExtraFreeBytes;
            long availableBytes;
            try
            {
                availableBytes = _fs.GetAvailableFreeBytes(sysDrive + @"\");
            }
            catch (Exception ex)
            {
                res.ReasonCode = "FREE_SPACE_CHECK_FAILED";
                res.Error = "Cannot query system drive free space: " + ex.Message;
                return res;
            }

            if (availableBytes < requiredBytes)
            {
                res.ReasonCode = "INSUFFICIENT_DISK_SPACE";
                res.Error = string.Format("Insufficient free space on {0} (Available={1} MB, Required={2} MB).",
                    sysDrive,
                    availableBytes / (1024L * 1024L),
                    requiredBytes / (1024L * 1024L));
                return res;
            }

            // Ensure no foreign {bootmgr} bootsequence is already scheduled before staging
            CleanupStaleRamdiskArtifacts();
            BcdEntry bootMgrBefore = ReadSystemBootManager();
            if (bootMgrBefore == null)
            {
                res.ReasonCode = "BOOTMGR_UNREADABLE";
                res.Error = "Cannot read Windows {bootmgr} baseline before RAMDISK setup.";
                return res;
            }
            if (bootMgrBefore.BootSequenceIds.Count > 0)
            {
                res.UnsafeToReboot = true;
                res.ReasonCode = "FOREIGN_BOOTSEQUENCE_ACTIVE";
                res.Error = "A different Windows Boot Manager one-time bootsequence is already pending.";
                return res;
            }

            // Step 3: Stage boot.wim and boot.sdi into C:\_OneClickPE_Tmp\ and verify size + SHA-256 integrity
            string stageDir = GetStagingDirectoryPath();
            string stagedWim = stageDir + @"\boot.wim";
            string stagedSdi = stageDir + @"\boot.sdi";

            try
            {
                _fs.CreateDirectory(stageDir);

                long wimSrcLen, wimDstLen;
                string wimSrcHash, wimDstHash;
                _fs.CopyFileWithHash(usb.BootWimSourcePath, stagedWim, out wimSrcLen, out wimSrcHash, out wimDstLen, out wimDstHash);
                if (wimSrcLen <= 0 || wimSrcLen != wimDstLen || string.IsNullOrEmpty(wimSrcHash) ||
                    !string.Equals(wimSrcHash, wimDstHash, StringComparison.OrdinalIgnoreCase))
                {
                    throw new IOException("Staged boot.wim size/SHA-256 integrity mismatch.");
                }

                long sdiSrcLen, sdiDstLen;
                string sdiSrcHash, sdiDstHash;
                _fs.CopyFileWithHash(sdiSourcePath, stagedSdi, out sdiSrcLen, out sdiSrcHash, out sdiDstLen, out sdiDstHash);
                if (sdiSrcLen <= 0 || sdiSrcLen != sdiDstLen || string.IsNullOrEmpty(sdiSrcHash) ||
                    !string.Equals(sdiSrcHash, sdiDstHash, StringComparison.OrdinalIgnoreCase))
                {
                    throw new IOException("Staged boot.sdi size/SHA-256 integrity mismatch.");
                }
            }
            catch (Exception ex)
            {
                try { _fs.DeleteDirectorySafe(stageDir); } catch { }
                res.ReasonCode = "STAGING_INTEGRITY_FAILED";
                res.Error = "RAMDISK staging failed: " + ex.Message;
                return res;
            }

            // Step 4: Configure {ramdiskoptions}, create OSLoader entry, set /bootsequence, and verify /enum read-back
            bool createdRamdiskOpts = false;
            string loaderGuid = "";
            bool bootSeqAttempted = false;
            string sdiRelPath = @"\" + BootConstants.RamdiskTempFolderName + @"\boot.sdi";
            string wimRelPath = @"\" + BootConstants.RamdiskTempFolderName + @"\boot.wim";
            string ramdiskDeviceSpec = string.Format("ramdisk=[{0}]{1},{2}", sysDrive, wimRelPath, BootConstants.RamdiskOptionsId);
            string winloadPath = isUefiOs ? @"\windows\system32\boot\winload.efi" : @"\windows\system32\boot\winload.exe";

            try
            {
                ProcessRunResult checkRamOpts = _processRunner.Run("bcdedit.exe", "/enum " + BootConstants.RamdiskOptionsId, null, 30000, null);
                if (checkRamOpts.ExitCode != 0)
                {
                    ProcessRunResult crRamOpts = _processRunner.Run("bcdedit.exe", "/create " + BootConstants.RamdiskOptionsId + " /d \"Ramdisk Options\" /device", null, 30000, null);
                    if (crRamOpts.ExitCode != 0)
                        throw new InvalidOperationException("bcdedit /create {ramdiskoptions} failed: " + string.Join(" ", crRamOpts.Lines).Trim());
                    createdRamdiskOpts = true;
                }

                RunBcdOrThrow("/set " + BootConstants.RamdiskOptionsId + " ramdisksdidevice partition=" + sysDrive);
                RunBcdOrThrow("/set " + BootConstants.RamdiskOptionsId + " ramdisksdipath " + sdiRelPath);

                ProcessRunResult createLoader = _processRunner.Run("bcdedit.exe", "/create /d \"" + BootConstants.RamdiskEntryLabel + "\" /application osloader", null, 30000, null);
                if (createLoader.ExitCode != 0)
                {
                    throw new InvalidOperationException("bcdedit /create osloader failed: " + string.Join(" ", createLoader.Lines).Trim());
                }

                Match gm = BracedGuidRegex.Match(string.Join(" ", createLoader.Lines));
                if (!gm.Success)
                {
                    throw new InvalidOperationException("Could not parse GUID from bcdedit /create osloader output.");
                }
                loaderGuid = gm.Value;

                RunBcdOrThrow("/set " + loaderGuid + " device " + ramdiskDeviceSpec);
                RunBcdOrThrow("/set " + loaderGuid + " osdevice " + ramdiskDeviceSpec);
                RunBcdOrThrow("/set " + loaderGuid + " path " + winloadPath);
                RunBcdOrThrow("/set " + loaderGuid + " systemroot \\windows");
                RunBcdOrThrow("/set " + loaderGuid + " winpe yes");
                RunBcdOrThrow("/set " + loaderGuid + " detecthal yes");

                bootSeqAttempted = true;
                RunBcdOrThrow("/bootsequence " + loaderGuid);

                // Read-Back Verification (/enum)
                VerifyRamdiskReadBackOrThrow(loaderGuid, sdiRelPath, wimRelPath, isUefiOs);

                res.Success = true;
                res.Guid = loaderGuid;
                res.StagedWimPath = stagedWim;
                res.StagedSdiPath = stagedSdi;
                res.ReasonCode = "RAMDISK_READY";
                return res;
            }
            catch (Exception ex)
            {
                bool rollbackClean = RollbackFailedRamdiskSetup(loaderGuid, bootSeqAttempted, createdRamdiskOpts, stageDir);
                res.Success = false;
                res.UnsafeToReboot = !rollbackClean;
                res.ReasonCode = "RAMDISK_BCD_SETUP_FAILED";
                res.Error = ex.Message + (rollbackClean ? "" : "; RAMDISK rollback could not be fully verified");
                return res;
            }
        }

        private void RunBcdOrThrow(string arguments)
        {
            ProcessRunResult r = _processRunner.Run("bcdedit.exe", arguments, null, 30000, null);
            if (r.ExitCode != 0)
            {
                throw new InvalidOperationException("bcdedit " + arguments + " failed: " + string.Join(" ", r.Lines).Trim());
            }
        }

        private BcdEntry ReadSystemBootManager()
        {
            ProcessRunResult r = _processRunner.Run("bcdedit.exe", "/enum {bootmgr}", null, 30000, null);
            if (r.ExitCode != 0) return null;
            List<BcdEntry> parsed = UsbClassifierService.ParseBcdEntries(r.Lines);
            BcdEntry mgr = parsed.FirstOrDefault(delegate(BcdEntry x)
            {
                return string.Equals(x.Identifier, "{bootmgr}", StringComparison.OrdinalIgnoreCase);
            });
            return (mgr != null && mgr.BootSequenceReadable) ? mgr : null;
        }

        private void VerifyRamdiskReadBackOrThrow(string loaderGuid, string expectedSdiPath, string expectedWimSubPath, bool isUefiOs)
        {
            ProcessRunResult enumOpts = _processRunner.Run("bcdedit.exe", "/enum " + BootConstants.RamdiskOptionsId, null, 30000, null);
            if (enumOpts.ExitCode != 0)
                throw new InvalidOperationException("BCD read-back failed for {ramdiskoptions}.");
            List<BcdEntry> optsEntries = UsbClassifierService.ParseBcdEntries(enumOpts.Lines);
            if (optsEntries.Count == 0 ||
                Regex.IsMatch(optsEntries[0].RamdiskSdiDevice ?? "", @"^(?i)(unknown|\uC54C\s*\uC218\s*\uC5C6\uC74C)") ||
                !string.Equals((optsEntries[0].RamdiskSdiPath ?? "").Trim(), expectedSdiPath, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("BCD {ramdiskoptions} read-back mismatch.");
            }

            ProcessRunResult enumLoader = _processRunner.Run("bcdedit.exe", "/enum " + loaderGuid, null, 30000, null);
            if (enumLoader.ExitCode != 0)
                throw new InvalidOperationException("BCD read-back failed for OSLoader " + loaderGuid);
            List<BcdEntry> loaderEntries = UsbClassifierService.ParseBcdEntries(enumLoader.Lines)
                .Where(delegate(BcdEntry x) { return string.Equals(x.Identifier, loaderGuid, StringComparison.OrdinalIgnoreCase); })
                .ToList();
            if (loaderEntries.Count != 1)
                throw new InvalidOperationException("BCD OSLoader entry missing on read-back.");

            BcdEntry le = loaderEntries[0];
            string dev = le.Device ?? "";
            string osDev = le.OsDevice ?? "";
            string pth = le.Path ?? "";
            string expectedWinloadLeaf = isUefiOs ? "winload.efi" : "winload.exe";

            if (!string.Equals(le.Description, BootConstants.RamdiskEntryLabel, StringComparison.Ordinal) ||
                Regex.IsMatch(dev, @"^(?i)(unknown|\uC54C\s*\uC218\s*\uC5C6\uC74C)") ||
                dev.IndexOf(expectedWimSubPath, StringComparison.OrdinalIgnoreCase) < 0 ||
                Regex.IsMatch(osDev, @"^(?i)(unknown|\uC54C\s*\uC218\s*\uC5C6\uC74C)") ||
                osDev.IndexOf(expectedWimSubPath, StringComparison.OrdinalIgnoreCase) < 0 ||
                !pth.EndsWith(expectedWinloadLeaf, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException(string.Format("BCD OSLoader read-back mismatch (device='{0}', osdevice='{1}', path='{2}').", dev, osDev, pth));
            }

            BcdEntry mgrAfter = ReadSystemBootManager();
            if (mgrAfter == null ||
                mgrAfter.BootSequenceIds.Count != 1 ||
                !string.Equals(mgrAfter.BootSequenceIds[0], loaderGuid, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("BCD {bootmgr} bootsequence read-back failed.");
            }
        }

        private bool RollbackFailedRamdiskSetup(string loaderGuid, bool bootSeqAttempted, bool createdRamdiskOpts, string stageDir)
        {
            bool bcdClean = true;
            try
            {
                if (!string.IsNullOrEmpty(loaderGuid))
                {
                    if (bootSeqAttempted)
                    {
                        _processRunner.Run("bcdedit.exe", "/bootsequence " + loaderGuid + " /remove", null, 30000, null);
                    }
                    _processRunner.Run("bcdedit.exe", "/delete " + loaderGuid + " /f", null, 30000, null);

                    BcdEntry mgr = ReadSystemBootManager();
                    if (mgr == null)
                    {
                        bcdClean = !bootSeqAttempted;
                    }
                    else if (mgr.BootSequenceIds.Any(delegate(string id) { return string.Equals(id, loaderGuid, StringComparison.OrdinalIgnoreCase); }))
                    {
                        _processRunner.Run("bcdedit.exe", "/deletevalue {bootmgr} bootsequence", null, 30000, null);
                        mgr = ReadSystemBootManager();
                        bcdClean = mgr != null && mgr.BootSequenceIds.Count == 0;
                    }
                }

                if (createdRamdiskOpts)
                {
                    _processRunner.Run("bcdedit.exe", "/delete " + BootConstants.RamdiskOptionsId + " /f", null, 30000, null);
                }
            }
            catch
            {
                bcdClean = false;
            }

            bool dirClean = true;
            try
            {
                if (_fs.DirectoryExists(stageDir))
                {
                    dirClean = _fs.DeleteDirectorySafe(stageDir);
                }
            }
            catch
            {
                dirClean = false;
            }

            return bcdClean && dirClean;
        }
    }
}
