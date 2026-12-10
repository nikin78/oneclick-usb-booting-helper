using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public sealed class UsbClassifierService
    {
        private static readonly Regex SkipEfiLeafRegex = new Regex(
            @"^(?i)(memtest.*|mokmanager|mmx64|mmia32|mmaa64|fbx64|fbia32|fbaa64|fallback|shell.*|ntfs_.*|exfat_.*)\.efi$",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private static readonly Regex GenericNoiseModelWordRegex = new Regex(
            @"^(?i)(USB|SSD|HDD|Disk|Drive|Device|General|Generic|Flash|Storage|Media|Mass|UFD|SCSI|SATA|NVMe|PCIE|ATA|Realtek|Pro|Plus|Max|Mini|Ultra|Extreme|Evo|Basic|Portable|External|Pocket|Shield|Gaming|Super|Speed|Dual|Type|TypeC|Corp|Inc|Ltd|Tech|3\.0|2\.0|3\.1|3\.2|3\.2Gen1|3\.2Gen2|Gen1|Gen2|Gen3|Gen4|\d+(\.\d+)?|\d+\s*[KMGT]B|\d+G)$",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private readonly DiskInventoryService _diskService;
        private readonly IEfiSignatureVerifier _signatureVerifier;

        private sealed class PartitionEvalState
        {
            public int PartitionNumber;
            public long Size;
            public bool HasUefi;
            public bool IsFat;
            public bool IsEsp;
            public bool IsMbr0xEf;
            public bool IsRufusShim;
            public bool VentoyEspCandidate;
            public bool VentoyEspConfirmed;
            public bool VentoyLabel;
            public bool VentoyDataMarkers;
            public bool HasIsoOrWimImages;
            public bool VentoySecureBootMarkers;
            public bool HasWindowsBcd;
            public bool HasPayload;
            public bool HasEfiBinary;
            public bool LinuxPayload;
            public bool LinuxLoader;
            public string LinuxShimPath = "";
            public string LinuxShimSign = EfiSignatureStatus.Unknown;
            public string WindowsManagerPath = "";
            public string WindowsManagerSign = EfiSignatureStatus.Unknown;
            public bool WindowsPayload;
            public List<string> VendorLoaders = new List<string>();
        }

        public UsbClassifierService()
            : this(new DiskInventoryService(), new Win32AuthenticodeVerifier())
        {
        }

        public UsbClassifierService(DiskInventoryService diskService, IEfiSignatureVerifier signatureVerifier)
        {
            _diskService = diskService ?? new DiskInventoryService();
            _signatureVerifier = signatureVerifier ?? new Win32AuthenticodeVerifier();
        }

        public static List<BcdEntry> ParseBcdEntries(IList<string> lines)
        {
            List<BcdEntry> entries = new List<BcdEntry>();
            if (lines == null) return entries;

            BcdEntry current = null;
            Regex reId = new Regex(@"^(identifier|\uC2DD\uBCC4\uC790)(?:\s+|\s*:\s*)(\{[^\}]+\})", RegexOptions.IgnoreCase);
            Regex reDesc = new Regex(@"^(description|\uC124\uBA85)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex rePath = new Regex(@"^(path|\uACBD\uB85C)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reDev = new Regex(@"^(device|\uC7A5\uCE58)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reOsDev = new Regex(@"^(osdevice|os\uC7A5\uCE58)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reSdiDev = new Regex(@"^(ramdisksdidevice)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reSdiPath = new Regex(@"^(ramdisksdipath)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reWinPe = new Regex(@"^(winpe)(?:\s+|\s*:\s*)(.+)$", RegexOptions.IgnoreCase);
            Regex reBSeq = new Regex(@"^(?i)bootsequence(?:\s+|\s*:\s*)(\{[a-z0-9-]+\})$");
            Regex reDisp = new Regex(@"^(?i)displayorder(?:\s+|\s*:\s*)(\{[^\}]+\})$");
            Regex reGuidOnly = new Regex(@"^\{[a-zA-Z0-9-]+\}$");

            bool inBootSequence = false;
            bool inDisplayOrder = false;

            for (int i = 0; i < lines.Count; i++)
            {
                string trimmed = (lines[i] ?? "").Trim();
                if (inBootSequence && reGuidOnly.IsMatch(trimmed))
                {
                    current.BootSequenceIds.Add(trimmed);
                    continue;
                }
                if (inDisplayOrder && reGuidOnly.IsMatch(trimmed))
                {
                    current.DisplayOrderIds.Add(trimmed);
                    continue;
                }
                inBootSequence = false;
                inDisplayOrder = false;

                if (trimmed.Length >= 5 && IsAllHyphens(trimmed))
                {
                    if (current != null && !string.IsNullOrEmpty(current.Identifier))
                        entries.Add(current);
                    current = new BcdEntry();
                    continue;
                }

                if (current == null) continue;

                Match m;
                if ((m = reId.Match(trimmed)).Success) current.Identifier = m.Groups[2].Value.Trim();
                else if ((m = reDesc.Match(trimmed)).Success) current.Description = m.Groups[2].Value.Trim();
                else if ((m = rePath.Match(trimmed)).Success) current.Path = m.Groups[2].Value.Trim();
                else if ((m = reDev.Match(trimmed)).Success) current.Device = m.Groups[2].Value.Trim();
                else if ((m = reOsDev.Match(trimmed)).Success) current.OsDevice = m.Groups[2].Value.Trim();
                else if ((m = reSdiDev.Match(trimmed)).Success) current.RamdiskSdiDevice = m.Groups[2].Value.Trim();
                else if ((m = reSdiPath.Match(trimmed)).Success) current.RamdiskSdiPath = m.Groups[2].Value.Trim();
                else if ((m = reWinPe.Match(trimmed)).Success) current.WinPe = m.Groups[2].Value.Trim();
                else if ((m = reBSeq.Match(trimmed)).Success)
                {
                    string gid = m.Groups[1].Value.Trim();
                    current.BootSequence = gid;
                    current.BootSequenceIds = new List<string> { gid };
                    inBootSequence = true;
                }
                else if (Regex.IsMatch(trimmed, @"^(?i)bootsequence(?:\s|:|$)"))
                {
                    current.BootSequenceReadable = false;
                }
                else if ((m = reDisp.Match(trimmed)).Success)
                {
                    current.DisplayOrderIds = new List<string> { m.Groups[1].Value.Trim() };
                    inDisplayOrder = true;
                }
            }

            if (current != null && !string.IsNullOrEmpty(current.Identifier))
                entries.Add(current);
            return entries;
        }

        private static bool IsAllHyphens(string s)
        {
            for (int i = 0; i < s.Length; i++)
            {
                if (s[i] != '-') return false;
            }
            return true;
        }

        public static string ConvertToSafeDeviceRegex(string token)
        {
            if (string.IsNullOrWhiteSpace(token)) return "";
            string t = token.Trim();
            string escaped = Regex.Escape(t);
            if (Regex.IsMatch(t, @"(?i)HarddiskVolume\d+$"))
            {
                return escaped + @"(?!\d)";
            }
            return escaped;
        }

        public List<string> GetPartitionDevicePatterns(NormalizedPartition partObj)
        {
            List<string> pats = new List<string>();
            if (partObj == null) return pats;

            if (!string.IsNullOrEmpty(partObj.DriveLetter))
            {
                string dl = partObj.DriveLetter.Trim('\0').Trim().TrimEnd(':');
                if (dl.Length == 1 && char.IsLetter(dl[0]))
                {
                    string upper = dl.ToUpperInvariant();
                    AddUnique(pats, "partition=" + upper + ":");
                    AddUnique(pats, "[" + upper + ":]");
                    string ntFromLtr = _diskService.StorageBackend.ResolveDosDeviceTarget(upper + ":");
                    if (!string.IsNullOrEmpty(ntFromLtr))
                        AddUnique(pats, "partition=" + ntFromLtr);
                }
            }

            if (partObj.AccessPaths != null)
            {
                for (int i = 0; i < partObj.AccessPaths.Count; i++)
                {
                    string apStr = (partObj.AccessPaths[i] ?? "").Trim();
                    Match m = Regex.Match(apStr, @"^\\\\\?\\(Volume\{[^\}]+\})\\?$", RegexOptions.IgnoreCase);
                    if (m.Success)
                    {
                        string volGuid = m.Groups[1].Value;
                        AddUnique(pats, volGuid);
                        string ntDev = _diskService.StorageBackend.ResolveDosDeviceTarget(volGuid);
                        if (!string.IsNullOrEmpty(ntDev))
                            AddUnique(pats, "partition=" + ntDev);
                    }
                }
            }

            if (!string.IsNullOrEmpty(partObj.NtDevice))
            {
                string nt = partObj.NtDevice.StartsWith("partition=", StringComparison.OrdinalIgnoreCase)
                    ? partObj.NtDevice
                    : ("partition=" + partObj.NtDevice);
                AddUnique(pats, nt);
            }

            if (!string.IsNullOrEmpty(partObj.Guid))
            {
                string gStr = partObj.Guid.Trim();
                if (!string.Equals(gStr, "{00000000-0000-0000-0000-000000000000}", StringComparison.OrdinalIgnoreCase))
                {
                    AddUnique(pats, gStr.Trim('{', '}'));
                }
            }

            return pats;
        }

        public static string FindBestEfiBinary(IBootVolumeInspector inspector)
        {
            if (inspector == null) return "";

            string[] orderedCandidates = new string[]
            {
                @"EFI\BOOT\BOOTX64.EFI",
                @"EFI\Microsoft\Boot\bootmgfw.efi",
                @"EFI\BOOT\grubx64.efi",
                @"EFI\BOOT\BOOTAA64.EFI",
                @"EFI\BOOT\BOOTIA32.EFI"
            };

            for (int i = 0; i < orderedCandidates.Length; i++)
            {
                if (inspector.FileExists(orderedCandidates[i]))
                    return @"\" + orderedCandidates[i];
            }

            if (inspector.FileExists("bootmgr.efi") &&
                (inspector.FileExists(@"EFI\Microsoft\Boot\BCD") || inspector.FileExists(@"Boot\BCD")))
            {
                return @"\bootmgr.efi";
            }

            if (inspector.DirectoryExists("EFI"))
            {
                List<string> preferredHits = new List<string>();
                List<string> otherHits = new List<string>();
                string[] subDirs = inspector.GetDirectories("EFI");
                for (int i = 0; i < subDirs.Length; i++)
                {
                    string subLeaf = subDirs[i];
                    if (string.Equals(subLeaf, "Rufus", StringComparison.OrdinalIgnoreCase)) continue;

                    string[] efiFiles = inspector.GetFiles(@"EFI\" + subLeaf, "*.efi");
                    for (int j = 0; j < efiFiles.Length; j++)
                    {
                        string fn = efiFiles[j];
                        if (SkipEfiLeafRegex.IsMatch(fn)) continue;
                        string relHit = @"\EFI\" + subLeaf + @"\" + fn;
                        if (Regex.IsMatch(fn, @"^(?i)(shimx64|grubx64|bootx64|bootmgfw)\.efi$"))
                            preferredHits.Add(relHit);
                        else
                            otherHits.Add(relHit);
                    }
                }
                if (preferredHits.Count > 0) return preferredHits[0];
                if (otherHits.Count > 0) return otherHits[0];
            }

            return "";
        }

        public static List<string> GetDistinctEfiVendorLoaders(IBootVolumeInspector inspector)
        {
            List<string> vendors = new List<string>();
            if (inspector == null || !inspector.DirectoryExists("EFI")) return vendors;

            string[] subDirs = inspector.GetDirectories("EFI");
            for (int i = 0; i < subDirs.Length; i++)
            {
                string leaf = subDirs[i];
                if (string.Equals(leaf, "BOOT", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(leaf, "Rufus", StringComparison.OrdinalIgnoreCase))
                    continue;

                bool hasBootEfi = false;
                string[] efiFiles = inspector.GetFiles(@"EFI\" + leaf, "*.efi");
                for (int j = 0; j < efiFiles.Length; j++)
                {
                    if (!SkipEfiLeafRegex.IsMatch(efiFiles[j]))
                    {
                        hasBootEfi = true;
                        break;
                    }
                }
                if (!hasBootEfi && string.Equals(leaf, "Microsoft", StringComparison.OrdinalIgnoreCase))
                {
                    if (inspector.FileExists(@"EFI\Microsoft\Boot\bootmgfw.efi"))
                        hasBootEfi = true;
                }
                if (hasBootEfi) AddUnique(vendors, leaf);
            }
            return vendors;
        }

        public static bool HasBootableOsPayload(IBootVolumeInspector inspector)
        {
            if (inspector == null) return false;
            string[] markers = new string[]
            {
                @"sources\boot.wim",
                @"PhoenixPE.cfg",
                @"PhoenixPE.ini",
                @"HBCD_PE.ini",
                @"casper\vmlinuz",
                @"casper\vmlinuz.efi",
                @"live\vmlinuz",
                @"images\pxeboot\vmlinuz",
                @"isolinux\vmlinuz",
                @"arch\boot\x86_64\vmlinuz-linux"
            };
            for (int i = 0; i < markers.Length; i++)
            {
                if (inspector.FileExists(markers[i])) return true;
            }
            if (inspector.DirectoryExists("sources"))
            {
                string[] wims = inspector.GetFiles("sources", "*.wim");
                for (int i = 0; i < wims.Length; i++)
                {
                    if (!string.Equals(wims[i], "install.wim", StringComparison.OrdinalIgnoreCase))
                        return true;
                }
            }
            return false;
        }

        public static bool HasLegacyBootFiles(IBootVolumeInspector inspector)
        {
            if (inspector == null) return false;
            if (inspector.FileExists("bootmgr") && inspector.FileExists(@"Boot\BCD")) return true;
            if (inspector.FileExists("grldr") || inspector.FileExists("ntldr")) return true;
            if (inspector.FileExists(@"isolinux\isolinux.bin") ||
                inspector.FileExists(@"syslinux\syslinux.cfg") ||
                inspector.FileExists("syslinux.cfg"))
                return true;
            if (inspector.DirectoryExists(@"boot\grub\i386-pc")) return true;
            return false;
        }

        public static string GetMultiBootManagerTag(IBootVolumeInspector inspector)
        {
            if (inspector == null) return "";
            if (inspector.DirectoryExists(@"EFI\refind") || inspector.FileExists(@"EFI\BOOT\refind.conf")) return "rEFInd";
            if (inspector.DirectoryExists(@"EFI\CLOVER")) return "Clover";
            if (inspector.DirectoryExists(@"EFI\OC") && inspector.FileExists(@"EFI\OC\OpenCore.efi")) return "OpenCore";
            if (inspector.DirectoryExists("YUMI") || inspector.DirectoryExists("multiboot")) return "YUMI/MultiBoot";
            if (inspector.DirectoryExists("_ISO") && inspector.DirectoryExists(@"_ISO\MAINMENU")) return "Easy2Boot";
            if (inspector.DirectoryExists("WINSETUP")) return "WinSetupFromUSB";
            if (inspector.DirectoryExists(@"AIO\Files") || inspector.FileExists(@"AIO\grub\grub.cfg")) return "AIO Boot";
            if (inspector.DirectoryExists("SARDU")) return "SARDU";
            return "";
        }

        public static UsbBootRootSignals InspectBootRootSignals(IBootVolumeInspector inspector)
        {
            UsbBootRootSignals sig = new UsbBootRootSignals();
            if (inspector == null) return sig;

            if (inspector.DirectoryExists("EFI"))
            {
                List<string> dirsToScan = new List<string> { @"EFI\BOOT" };
                string[] subDirs = inspector.GetDirectories("EFI");
                for (int i = 0; i < subDirs.Length; i++)
                {
                    string rel = @"EFI\" + subDirs[i];
                    if (!dirsToScan.Contains(rel, StringComparer.OrdinalIgnoreCase))
                        dirsToScan.Add(rel);
                }

                for (int i = 0; i < dirsToScan.Count; i++)
                {
                    string d = dirsToScan[i];
                    if (string.IsNullOrEmpty(sig.LinuxShimPath) && inspector.FileExists(d + @"\shimx64.efi"))
                    {
                        sig.LinuxShimPath = @"\" + d + @"\shimx64.efi";
                    }
                    if (inspector.FileExists(d + @"\grubx64.efi"))
                    {
                        sig.HasGrub = true;
                    }
                }
            }

            bool hasMokMgr = inspector.FileExists(@"EFI\BOOT\MokManager.efi") || inspector.FileExists(@"EFI\BOOT\mmx64.efi");
            bool hasMokKey = inspector.FileExists(@"ENROLL_THIS_KEY_IN_MOKMANAGER.cer") || inspector.FileExists(@"EFI\BOOT\ENROLL_THIS_KEY_IN_MOKMANAGER.cer");

            sig.VentoySecureBootMarkers = hasMokMgr && hasMokKey;
            sig.VentoyEspMarkers = inspector.DirectoryExists(@"EFI\Ventoy") ||
                                   inspector.FileExists(@"grub\grub.cfg") ||
                                   inspector.DirectoryExists(@"grub\x86_64-efi") ||
                                   sig.VentoySecureBootMarkers;

            sig.VentoyData = inspector.FileExists(@"ventoy\ventoy.json") ||
                             inspector.FileExists(@"ventoy.json") ||
                             inspector.FileExists(@"ventoy.dat") ||
                             inspector.DirectoryExists(@"ventoy") ||
                             inspector.DirectoryExists(@"EFI\Ventoy");

            sig.RufusShim = inspector.DirectoryExists(@"EFI\Rufus");
            sig.LinuxPayload = inspector.DirectoryExists("casper") || inspector.DirectoryExists("live") || inspector.DirectoryExists("isolinux");
            sig.WindowsManagerPath = inspector.FileExists(@"EFI\Microsoft\Boot\bootmgfw.efi") ? @"\EFI\Microsoft\Boot\bootmgfw.efi" : "";
            sig.HasWindowsBcd = inspector.FileExists(@"EFI\Microsoft\Boot\BCD") || inspector.FileExists(@"Boot\BCD");
            sig.WindowsPayload = inspector.FileExists(@"Windows\System32\winload.efi");

            if (inspector.FileExists(@"sources\boot.wim"))
            {
                sig.HasDirectBootWim = true;
                sig.BootWimRelativePath = @"\sources\boot.wim";
                long len = inspector.GetFileLength(@"sources\boot.wim");
                sig.BootWimSizeBytes = len > 0 ? len : 0L;
            }

            if (inspector.FileExists(@"boot\boot.sdi"))
            {
                sig.HasBootSdi = true;
                sig.BootSdiRelativePath = @"\boot\boot.sdi";
            }

            sig.HasWindowsInstallImage = inspector.FileExists(@"sources\install.wim") ||
                                         inspector.FileExists(@"sources\install.esd") ||
                                         inspector.FileExists(@"sources\install.swm");

            sig.HasIsoOrWimImages = HasBootImageFilesForVentoy(inspector);
            return sig;
        }

        private static bool HasBootImageFilesForVentoy(IBootVolumeInspector inspector)
        {
            string[] exts = new string[] { "*.iso", "*.wim", "*.vhd", "*.vhdx", "*.img" };
            for (int i = 0; i < exts.Length; i++)
            {
                if (inspector.GetFiles("", exts[i]).Length > 0) return true;
            }

            string[] topDirs = inspector.GetDirectories("");
            int maxScan = Math.Min(topDirs.Length, 16);
            for (int d = 0; d < maxScan; d++)
            {
                string dir = topDirs[d];
                if (string.Equals(dir, "EFI", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dir, "System Volume Information", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dir, "$RECYCLE.BIN", StringComparison.OrdinalIgnoreCase))
                    continue;

                if (inspector.GetFiles(dir, "*.iso").Length > 0) return true;
                if (!string.Equals(dir, "sources", StringComparison.OrdinalIgnoreCase) &&
                    inspector.GetFiles(dir, "*.wim").Length > 0)
                    return true;
            }
            return false;
        }

        public static string GetPartitionEfiSignStatus(IBootVolumeInspector inspector, string efiRelPath, bool isRufusShim, string payloadFs)
        {
            if (inspector == null || string.IsNullOrWhiteSpace(efiRelPath))
                return EfiSignatureStatus.Unknown;

            string mainSign = inspector.GetEfiSignatureStatus(efiRelPath);
            if (mainSign == EfiSignatureStatus.Unsigned || mainSign == EfiSignatureStatus.Unknown)
                return mainSign;

            if (isRufusShim)
            {
                string drvRel = string.Equals(payloadFs, "exFAT", StringComparison.OrdinalIgnoreCase)
                    ? @"\EFI\Rufus\exfat_x64.efi"
                    : @"\EFI\Rufus\ntfs_x64.efi";
                string drvStatus = inspector.GetEfiSignatureStatus(drvRel);
                if (drvStatus == EfiSignatureStatus.Unsigned || drvStatus == EfiSignatureStatus.Unknown)
                    return drvStatus;
                if (drvStatus == EfiSignatureStatus.SignedUefiCa)
                    mainSign = EfiSignatureStatus.SignedUefiCa;
            }
            return mainSign;
        }

        private IBootVolumeInspector OpenInspectorForPartition(int diskNum, NormalizedPartition p, bool hasMockParts, out bool openedViaRawFat)
        {
            openedViaRawFat = false;
            if (p.MockInspector != null)
            {
                openedViaRawFat = string.Equals(p.MockInspector.SourceTag, "RawFat", StringComparison.OrdinalIgnoreCase);
                return p.MockInspector;
            }

            if (!string.IsNullOrEmpty(p.MockProbeRoot))
            {
                return new DirectoryVolumeInspector(p.MockProbeRoot, p.FileSystem, p.FileSystemLabel, _signatureVerifier);
            }

            if (hasMockParts) return null;

            bool shouldTryRawFatFirst =
                p.Offset.HasValue && p.Offset.Value > 0 && p.Size > 0 &&
                (string.IsNullOrEmpty(p.DriveLetter) ||
                 BootConstants.IsUefiFatFileSystem(p.FileSystem) ||
                 string.IsNullOrEmpty(p.FileSystem) ||
                 p.IsEsp ||
                 BootConstants.IsMbrEfiFatType(p.MbrType));

            if (shouldTryRawFatFirst)
            {
                IBootVolumeInspector rawInspector;
                if (_diskService.StorageBackend.TryOpenRawFatPartition(diskNum, p.Offset.Value, p.Size, _signatureVerifier, out rawInspector))
                {
                    openedViaRawFat = true;
                    return rawInspector;
                }
            }

            if (!string.IsNullOrEmpty(p.DriveLetter) && _diskService.StorageBackend.PathExists(p.DriveLetter + @":\"))
            {
                return new DirectoryVolumeInspector(p.DriveLetter + @":\", p.FileSystem, p.FileSystemLabel, _signatureVerifier);
            }

            if (!string.IsNullOrEmpty(p.VolumePath) && _diskService.StorageBackend.PathExists(p.VolumePath))
            {
                return new DirectoryVolumeInspector(p.VolumePath, p.FileSystem, p.FileSystemLabel, _signatureVerifier);
            }

            return null;
        }

        public PhysicalUsbInspectionResult GetPhysicalUsbInfo(
            IList<DiskRecord> usbDisks,
            IList<DiskRecord> internalDisks,
            bool probeHiddenCandidates,
            DiskInventory inventory)
        {
            PhysicalUsbInspectionResult output = new PhysicalUsbInspectionResult();
            if (usbDisks == null) return output;

            SelfHostLocationInfo selfLoc = _diskService.GetSelfHostLocationInfo(inventory);
            HashSet<string> internalWords = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (internalDisks != null)
            {
                for (int i = 0; i < internalDisks.Count; i++)
                {
                    DiskRecord idisk = internalDisks[i];
                    if (idisk == null || string.IsNullOrEmpty(idisk.FriendlyName)) continue;
                    string iClean = CleanDiskModelName(idisk.FriendlyName);
                    string[] parts = Regex.Split(iClean, @"[\s_-]+");
                    for (int w = 0; w < parts.Length; w++)
                    {
                        if (parts[w].Length >= 3) internalWords.Add(parts[w]);
                    }
                }
            }

            List<UsbDiskBootInfo> rawUsbItems = new List<UsbDiskBootInfo>();

            for (int dIdx = 0; dIdx < usbDisks.Count; dIdx++)
            {
                DiskRecord disk = usbDisks[dIdx];
                if (disk == null) continue;

                int dNum = disk.Number;
                double sizeGB = Math.Round(disk.Size / (1024.0 * 1024.0 * 1024.0), 1);
                bool hasMockParts = disk.MockPartitions != null;
                List<NormalizedPartition> parts;
                if (hasMockParts)
                {
                    parts = disk.MockPartitions.OrderBy(delegate(NormalizedPartition x) { return x.PartitionNumber; }).ToList();
                }
                else
                {
                    if (inventory == null) inventory = _diskService.GetDiskInventory();
                    parts = _diskService.GetDiskPartitionsNormalized(dNum, inventory);
                }

                List<string> drvLetters = new List<string>();
                List<string> mountedLettersOnly = new List<string>();
                List<string> diskDevPatterns = new List<string>();
                List<int> candidateHiddenParts = new List<int>();

                bool hasLegacyBoot = false;
                bool diskIsUefiNtfs = false;
                bool usedRawFatProbe = false;
                string rufusPayloadFs = "";
                string diskStyle = disk.PartitionStyle ?? "Unknown";
                if (diskStyle != "MBR" && diskStyle != "GPT")
                {
                    if (parts.Any(delegate(NormalizedPartition x) { return !string.IsNullOrEmpty(x.GptType); })) diskStyle = "GPT";
                    else if (parts.Any(delegate(NormalizedPartition x) { return x.MbrType.HasValue; })) diskStyle = "MBR";
                }

                bool isSelfUsb = disk.IsSelfHostUsb || (selfLoc.DiskNumber >= 0 && dNum == selfLoc.DiskNumber);
                bool wasPresentAtBoot = disk.WasPresentAtOsBoot;
                string arrivalState = !string.IsNullOrEmpty(disk.ArrivalState) ? disk.ArrivalState : (wasPresentAtBoot ? "AtBoot" : "Unknown");
                bool hasZeroMbrSig = disk.MockZeroMbrSignature.HasValue
                    ? disk.MockZeroMbrSignature.Value
                    : (!hasMockParts && diskStyle == "MBR" && _diskService.StorageBackend.TestMbrZeroSignature(dNum));

                string peLabel = "";
                Dictionary<int, PartitionEvalState> partStates = new Dictionary<int, PartitionEvalState>();
                List<string> multiBootManagers = new List<string>();

                int bestScore = -1;
                int bestPartNum = 0;
                string bestPartGuid = "";
                string bestBootDev = "";
                string bestBootNtDev = "";
                List<string> bestPartPatterns = new List<string>();
                string bestEfiPath = "";
                string bestBootFs = "";
                string bestSignStatus = EfiSignatureStatus.Unknown;
                IBootVolumeInspector bestShimInspectorRef = null;
                string bestPartDisplay = "";

                int bestFallbackScore = -1;
                string fallbackBootDev = "";
                string fallbackBootNtDev = "";
                string fallbackEfiPath = "";
                string fallbackSignStatus = EfiSignatureStatus.Unknown;

                bool hasDirectBootWim = false;
                int bootWimPartNum = 0;
                string bootWimSourcePath = "";
                long bootWimSizeBytes = 0;
                string bootSdiSourcePath = "";
                bool hasWindowsInstallImage = false;

                string rawModel = !string.IsNullOrEmpty(disk.FriendlyName) ? disk.FriendlyName : "USB Disk";
                string cleanName = CleanDiskModelName(rawModel);
                if (string.IsNullOrEmpty(cleanName)) cleanName = rawModel.Trim();

                List<string> diskStrictModelPatterns = BuildStrictModelPatterns(cleanName, disk.PnpTokens, internalWords);
                for (int m = 0; m < diskStrictModelPatterns.Count; m++)
                {
                    AddUnique(output.UsbStrictModelPatterns, diskStrictModelPatterns[m]);
                }

                List<IDisposable> disposables = new List<IDisposable>();
                try
                {
                    for (int pIdx = 0; pIdx < parts.Count; pIdx++)
                    {
                        NormalizedPartition p = parts[pIdx];
                        if (string.Equals(p.GptType, BootConstants.GptMsrGuid, StringComparison.OrdinalIgnoreCase) || p.Size <= 0)
                            continue;

                        int pNum = p.PartitionNumber;
                        string pLtr = "";
                        if (!string.IsNullOrEmpty(p.DriveLetter))
                        {
                            string trimmedLtr = p.DriveLetter.Trim('\0').Trim().TrimEnd(':');
                            if (trimmedLtr.Length == 1 && char.IsLetter(trimmedLtr[0]))
                                pLtr = trimmedLtr.ToUpperInvariant();
                        }
                        if (selfLoc.DiskNumber < 0 && !string.IsNullOrEmpty(pLtr) && string.Equals(pLtr, selfLoc.DriveLetter, StringComparison.OrdinalIgnoreCase))
                            isSelfUsb = true;

                        List<string> partDevPats = GetPartitionDevicePatterns(p);
                        for (int k = 0; k < partDevPats.Count; k++)
                        {
                            AddUnique(output.UsbDrivePatterns, partDevPats[k]);
                            AddUnique(diskDevPatterns, partDevPats[k]);
                        }
                        AddUnique(output.UsbPartPatterns, @"(?:Partition|Part)\s+" + pNum + @"\b");

                        string ntVolDev = "";
                        if (!string.IsNullOrEmpty(p.NtDevice))
                        {
                            ntVolDev = p.NtDevice.StartsWith("partition=", StringComparison.OrdinalIgnoreCase)
                                ? p.NtDevice
                                : ("partition=" + p.NtDevice);
                            AddUnique(output.UsbDrivePatterns, ntVolDev);
                            AddUnique(diskDevPatterns, ntVolDev);
                            AddUnique(partDevPats, ntVolDev);
                        }

                        bool rawFatOpened;
                        IBootVolumeInspector inspector = OpenInspectorForPartition(dNum, p, hasMockParts, out rawFatOpened);
                        if (rawFatOpened)
                        {
                            usedRawFatProbe = true;
                            IDisposable disp = inspector as IDisposable;
                            if (disp != null && p.MockInspector == null) disposables.Add(disp);
                        }

                        string fs = (p.FileSystem ?? "").Trim();
                        string volLabel = (p.FileSystemLabel ?? "").Trim();
                        if (inspector != null)
                        {
                            if (string.IsNullOrEmpty(fs) && !string.IsNullOrEmpty(inspector.FileSystem))
                                fs = inspector.FileSystem;
                            if (string.IsNullOrEmpty(volLabel) && !string.IsNullOrEmpty(inspector.VolumeLabel))
                                volLabel = inspector.VolumeLabel;
                        }
                        if (string.IsNullOrEmpty(fs) && string.IsNullOrEmpty(pLtr) && !hasMockParts && p.Offset.HasValue && p.Offset.Value > 0)
                        {
                            fs = _diskService.StorageBackend.GetRawPartitionFsHint(dNum, p.Offset.Value);
                        }

                        bool isPartRufusShim = string.Equals(volLabel, "UEFI_NTFS", StringComparison.OrdinalIgnoreCase);
                        bool isEfiGpt = string.Equals(p.GptType, BootConstants.GptEfiGuid, StringComparison.OrdinalIgnoreCase);
                        bool isRecovGpt = string.Equals(p.GptType, BootConstants.GptRecoveryGuid, StringComparison.OrdinalIgnoreCase);
                        bool isMbr0xEf = p.MbrType.HasValue && p.MbrType.Value == 239;
                        bool isEfiMbr = BootConstants.IsMbrEfiFatType(p.MbrType);
                        bool isStrictEspType = isEfiGpt || isMbr0xEf;
                        bool isTrueFatFs = BootConstants.IsUefiFatFileSystem(fs);
                        bool isVentoySizeRange = p.Size >= BootConstants.MinVentoyEspSizeBytes && p.Size <= BootConstants.MaxVentoyEspSizeBytes;

                        if ((string.Equals(fs, "NTFS", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(fs, "exFAT", StringComparison.OrdinalIgnoreCase)) &&
                            string.IsNullOrEmpty(rufusPayloadFs))
                        {
                            rufusPayloadFs = fs;
                        }

                        UsbBootRootSignals rootSignals = InspectBootRootSignals(inspector);
                        if (inspector != null)
                        {
                            isPartRufusShim = isPartRufusShim || rootSignals.RufusShim;
                        }

                        bool isVtoyLabel = string.Equals(volLabel, "VTOYEFI", StringComparison.OrdinalIgnoreCase);
                        bool isVentoyEspCandidate = !isPartRufusShim &&
                                                    (isTrueFatFs || string.IsNullOrEmpty(fs)) &&
                                                    (isVtoyLabel || rootSignals.VentoyEspMarkers || isMbr0xEf || (isEfiGpt && isVentoySizeRange));

                        string efiRelPath = inspector != null ? FindBestEfiBinary(inspector) : "";
                        const string ventoyDefaultPath = @"\EFI\BOOT\BOOTX64.EFI";
                        if (isVentoyEspCandidate && inspector != null && inspector.FileExists(@"EFI\BOOT\BOOTX64.EFI"))
                        {
                            efiRelPath = ventoyDefaultPath;
                        }

                        bool hasOsPayload = inspector != null && HasBootableOsPayload(inspector);
                        bool hasLegFiles = inspector != null && HasLegacyBootFiles(inspector);
                        string mgrTag = inspector != null ? GetMultiBootManagerTag(inspector) : "";
                        if (!string.IsNullOrEmpty(mgrTag)) AddUnique(multiBootManagers, mgrTag);

                        List<string> partVendorLoaders = inspector != null ? GetDistinctEfiVendorLoaders(inspector) : new List<string>();

                        if (isPartRufusShim) { diskIsUefiNtfs = true; output.IsUefiNtfs = true; }
                        if (hasLegFiles) hasLegacyBoot = true;

                        if (rootSignals.HasWindowsInstallImage) hasWindowsInstallImage = true;
                        if (rootSignals.HasDirectBootWim && !hasDirectBootWim)
                        {
                            hasDirectBootWim = true;
                            bootWimPartNum = pNum;
                            bootWimSizeBytes = rootSignals.BootWimSizeBytes;
                            bootWimSourcePath = BuildResolvedArtifactPath(inspector, dNum, pNum, rootSignals.BootWimRelativePath);
                        }
                        if (rootSignals.HasBootSdi && string.IsNullOrEmpty(bootSdiSourcePath))
                        {
                            bootSdiSourcePath = BuildResolvedArtifactPath(inspector, dNum, pNum, rootSignals.BootSdiRelativePath);
                        }

                        if (string.IsNullOrEmpty(peLabel) && !string.IsNullOrEmpty(volLabel) &&
                            (hasOsPayload || Regex.IsMatch(volLabel, @"(?i)PE|WIN|BOOT|ESD|VENTOY")) &&
                            !Regex.IsMatch(volLabel, @"^(?i)(UEFI_NTFS|EFI|VTOYEFI|Driver|Data|New Volume)$"))
                        {
                            peLabel = volLabel;
                        }

                        bool isBootLabel = Regex.IsMatch(volLabel, @"^(?i)(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|ESD-USB|ESD-ISO|HBCD_PE|EFI|BOOT)$");
                        bool isUnprobedHidden = (inspector == null) && string.IsNullOrEmpty(pLtr) &&
                            (isEfiGpt || isRecovGpt || isEfiMbr || isTrueFatFs || isBootLabel ||
                             (parts.Count >= 2 && p.Size >= 512L * 1024L && p.Size <= 16L * 1024L * 1024L * 1024L));

                        if (isUnprobedHidden)
                        {
                            if (isStrictEspType) candidateHiddenParts.Insert(0, pNum);
                            else candidateHiddenParts.Add(pNum);
                        }

                        bool partHasConfirmedUefi = !string.IsNullOrEmpty(efiRelPath) ||
                            (isUnprobedHidden && (isStrictEspType || Regex.IsMatch(volLabel, @"^(?i)(VTOYEFI|UEFI_NTFS|EFI)$")));
                        bool partIsFat = isTrueFatFs || (string.IsNullOrEmpty(fs) && (isStrictEspType || isPartRufusShim || isVtoyLabel));
                        string partSign = (inspector != null && !string.IsNullOrEmpty(efiRelPath))
                            ? GetPartitionEfiSignStatus(inspector, efiRelPath, isPartRufusShim, string.IsNullOrEmpty(rufusPayloadFs) ? "NTFS" : rufusPayloadFs)
                            : EfiSignatureStatus.Unknown;

                        bool ventoyEspStrong = !isPartRufusShim && partIsFat && !string.IsNullOrEmpty(efiRelPath) &&
                            (isVtoyLabel || rootSignals.VentoyEspMarkers || (isMbr0xEf && !rootSignals.HasWindowsBcd));

                        PartitionEvalState st = new PartitionEvalState();
                        st.PartitionNumber = pNum;
                        st.Size = p.Size;
                        st.HasUefi = partHasConfirmedUefi;
                        st.IsFat = partIsFat;
                        st.IsEsp = isStrictEspType;
                        st.IsMbr0xEf = isMbr0xEf;
                        st.IsRufusShim = isPartRufusShim;
                        st.VentoyEspCandidate = isVentoyEspCandidate && !rootSignals.HasWindowsBcd;
                        st.VentoyEspConfirmed = ventoyEspStrong;
                        st.VentoyLabel = isVtoyLabel;
                        st.VentoyDataMarkers = string.Equals(volLabel, "VENTOY", StringComparison.OrdinalIgnoreCase) || rootSignals.VentoyData;
                        st.HasIsoOrWimImages = rootSignals.HasIsoOrWimImages || rootSignals.HasDirectBootWim || rootSignals.HasWindowsInstallImage;
                        st.VentoySecureBootMarkers = rootSignals.VentoySecureBootMarkers;
                        st.HasWindowsBcd = rootSignals.HasWindowsBcd;
                        st.HasEfiBinary = !string.IsNullOrEmpty(efiRelPath);
                        st.HasPayload = hasOsPayload || rootSignals.WindowsPayload;
                        st.WindowsPayload = rootSignals.WindowsPayload;
                        st.WindowsManagerPath = rootSignals.WindowsManagerPath;
                        st.LinuxLoader = rootSignals.HasGrub || !string.IsNullOrEmpty(rootSignals.LinuxShimPath);
                        st.LinuxPayload = rootSignals.LinuxPayload;
                        st.LinuxShimPath = rootSignals.LinuxShimPath;
                        if (inspector != null && !string.IsNullOrEmpty(st.LinuxShimPath))
                            st.LinuxShimSign = inspector.GetEfiSignatureStatus(st.LinuxShimPath);
                        if (inspector != null && !string.IsNullOrEmpty(st.WindowsManagerPath))
                            st.WindowsManagerSign = inspector.GetEfiSignatureStatus(st.WindowsManagerPath);
                        st.VendorLoaders = partVendorLoaders;
                        partStates[pNum] = st;

                        int partScore = -1;
                        string prefDev = !string.IsNullOrEmpty(pLtr) ? ("partition=" + pLtr + ":") : ntVolDev;
                        if (!string.IsNullOrEmpty(efiRelPath))
                        {
                            if (partIsFat)
                            {
                                partScore = 105;
                                if (isEfiGpt || p.Size <= 4L * 1024L * 1024L * 1024L || Regex.IsMatch(volLabel, @"^(?i)(UEFI_NTFS|VTOYEFI|EFI|BOOT|SYSTEM)$"))
                                    partScore = 115;
                                if (isStrictEspType) partScore = 120;
                                if (ventoyEspStrong || (isVentoyEspCandidate && isVtoyLabel)) partScore = 125;
                            }
                            else
                            {
                                partScore = hasOsPayload ? 78 : 72;
                                if (!string.IsNullOrEmpty(prefDev) && partScore > bestFallbackScore)
                                {
                                    bestFallbackScore = partScore;
                                    fallbackBootDev = prefDev;
                                    fallbackBootNtDev = ntVolDev;
                                    fallbackEfiPath = efiRelPath;
                                    fallbackSignStatus = partSign;
                                }
                            }
                        }
                        else if (isUnprobedHidden && (isStrictEspType || isTrueFatFs || (p.MbrType.HasValue && p.MbrType.Value == 18)))
                        {
                            partScore = 90;
                        }
                        else if (isUnprobedHidden && (isEfiMbr || isRecovGpt || isBootLabel))
                        {
                            partScore = 45;
                        }

                        if (partScore > bestScore)
                        {
                            bestScore = partScore;
                            bestPartNum = pNum;
                            bestPartGuid = p.Guid ?? "";
                            bestBootDev = prefDev;
                            bestBootNtDev = ntVolDev;
                            bestPartPatterns = partDevPats;
                            bestEfiPath = efiRelPath;
                            bestBootFs = !string.IsNullOrEmpty(fs) ? fs : (partIsFat ? "FAT32" : "");
                            bestSignStatus = partSign;
                            bestShimInspectorRef = isPartRufusShim ? inspector : null;
                            bestPartDisplay = !string.IsNullOrEmpty(pLtr) ? (pLtr + ":") : ("Partition " + pNum);
                        }

                        if (!string.IsNullOrEmpty(pLtr))
                        {
                            string d = pLtr + ":";
                            mountedLettersOnly.Add(d);
                            drvLetters.Add(d + "(" + (!string.IsNullOrEmpty(fs) ? fs : "Mounted") + ")");
                        }
                        else if (partHasConfirmedUefi || hasOsPayload || isUnprobedHidden)
                        {
                            string partTag = isEfiGpt ? "GPT-EFI" : (isTrueFatFs ? fs : (isEfiMbr ? "MBR-Boot" : (isRecovGpt ? "Hidden-PE" : "Hidden")));
                            drvLetters.Add("Hidden-" + partTag + "(Partition " + pNum + ")");
                        }
                    }

                    // Fallback to temporary diskpart mount ONLY when RawFatReader could not inspect hidden candidates
                    bool hasVentoySiblingHint = partStates.Values.Any(delegate(PartitionEvalState s) { return (s.VentoyDataMarkers || s.HasIsoOrWimImages) && !s.VentoyLabel; });
                    if (probeHiddenCandidates && !hasMockParts && candidateHiddenParts.Count > 0 && (bestScore < 120 || hasVentoySiblingHint))
                    {
                        for (int hIdx = 0; hIdx < candidateHiddenParts.Count; hIdx++)
                        {
                            int hpNum = candidateHiddenParts[hIdx];
                            PartitionEvalState stObj;
                            if (!partStates.TryGetValue(hpNum, out stObj)) continue;

                            bool probedOk = _diskService.InvokeWithEspMount<bool>(dNum, hpNum, "", delegate(string drv)
                            {
                                string fFs;
                                string fLabel;
                                _diskService.StorageBackend.TryGetDriveFormatAndLabel(drv, out fFs, out fLabel);
                                DirectoryVolumeInspector mntInsp = new DirectoryVolumeInspector(drv + @":\", fFs, fLabel, _signatureVerifier);
                                UsbBootRootSignals sigs = InspectBootRootSignals(mntInsp);
                                bool fRuf = stObj.IsRufusShim || sigs.RufusShim;
                                bool fVtyLabel = string.Equals(fLabel, "VTOYEFI", StringComparison.OrdinalIgnoreCase);
                                string fEfi = FindBestEfiBinary(mntInsp);
                                if ((fVtyLabel || stObj.VentoyEspCandidate || sigs.VentoyEspMarkers) && mntInsp.FileExists(@"EFI\BOOT\BOOTX64.EFI"))
                                    fEfi = @"\EFI\BOOT\BOOTX64.EFI";

                                string mgr = GetMultiBootManagerTag(mntInsp);
                                if (!string.IsNullOrEmpty(mgr)) AddUnique(multiBootManagers, mgr);
                                stObj.VendorLoaders = GetDistinctEfiVendorLoaders(mntInsp);
                                if (fRuf) { diskIsUefiNtfs = true; output.IsUefiNtfs = true; }
                                if (HasLegacyBootFiles(mntInsp)) hasLegacyBoot = true;

                                bool isHiddenFat = BootConstants.IsUefiFatFileSystem(fFs);
                                stObj.HasUefi = !string.IsNullOrEmpty(fEfi);
                                stObj.HasEfiBinary = !string.IsNullOrEmpty(fEfi);
                                stObj.IsFat = isHiddenFat;
                                stObj.IsRufusShim = fRuf;
                                stObj.VentoyLabel = stObj.VentoyLabel || fVtyLabel;
                                stObj.VentoySecureBootMarkers = sigs.VentoySecureBootMarkers;
                                stObj.VentoyEspConfirmed = !fRuf && isHiddenFat && !string.IsNullOrEmpty(fEfi) &&
                                    (stObj.VentoyLabel || sigs.VentoyEspMarkers || (stObj.IsMbr0xEf && !sigs.HasWindowsBcd));
                                stObj.VentoyEspCandidate = isHiddenFat && !fRuf && (stObj.VentoyEspCandidate || stObj.VentoyEspConfirmed);
                                stObj.HasPayload = HasBootableOsPayload(mntInsp) || sigs.WindowsPayload;

                                string fSign = !string.IsNullOrEmpty(fEfi)
                                    ? GetPartitionEfiSignStatus(mntInsp, fEfi, fRuf, string.IsNullOrEmpty(rufusPayloadFs) ? "NTFS" : rufusPayloadFs)
                                    : EfiSignatureStatus.Unknown;

                                int hiddenScore = isHiddenFat ? 105 : (stObj.HasPayload ? 78 : 72);
                                if (isHiddenFat && stObj.IsEsp) hiddenScore = 120;
                                if (stObj.VentoyEspConfirmed || (stObj.VentoyEspCandidate && stObj.VentoyLabel)) hiddenScore = 125;

                                if (!string.IsNullOrEmpty(fEfi) && (string.IsNullOrEmpty(bestEfiPath) || hiddenScore > bestScore))
                                {
                                    bestScore = hiddenScore;
                                    bestPartNum = hpNum;
                                    NormalizedPartition hpObj = parts.FirstOrDefault(delegate(NormalizedPartition x) { return x.PartitionNumber == hpNum; });
                                    bestBootNtDev = (hpObj != null && !string.IsNullOrEmpty(hpObj.NtDevice))
                                        ? (hpObj.NtDevice.StartsWith("partition=", StringComparison.OrdinalIgnoreCase) ? hpObj.NtDevice : ("partition=" + hpObj.NtDevice))
                                        : "";
                                    bestBootDev = bestBootNtDev;
                                    bestPartGuid = hpObj != null ? (hpObj.Guid ?? "") : "";
                                    bestPartPatterns = hpObj != null ? GetPartitionDevicePatterns(hpObj) : new List<string>();
                                    bestEfiPath = fEfi;
                                    bestBootFs = !string.IsNullOrEmpty(fFs) ? fFs : (isHiddenFat ? "FAT32" : "");
                                    bestSignStatus = fSign;
                                    bestShimInspectorRef = null;
                                    bestPartDisplay = "Partition " + hpNum;
                                }
                                return true;
                            }, false);
                            if (!probedOk) { }
                        }
                    }

                    if (bestShimInspectorRef != null && !string.IsNullOrEmpty(bestEfiPath) && !string.IsNullOrEmpty(rufusPayloadFs))
                    {
                        bestSignStatus = GetPartitionEfiSignStatus(bestShimInspectorRef, bestEfiPath, true, rufusPayloadFs);
                    }
                }
                finally
                {
                    for (int i = 0; i < disposables.Count; i++)
                    {
                        try { disposables[i].Dispose(); } catch { }
                    }
                }

                // ------------------------------------------------------------------
                // Ventoy detection (3 Bug Fixes):
                // 1) Works regardless of data partition label (e.g. ASAN_USB) or missing ventoy.json
                // 2) Supports 16MB ~ 128MB GPT/MBR FAT16/FAT32 ESP candidates
                // 3) Loose .efi files on Ventoy's data partition do NOT trigger Multi-Boot Rule 3
                // ------------------------------------------------------------------
                int ventoyEspPart = 0;
                List<int> orderedPartNums = partStates.Keys
                    .OrderByDescending(delegate(int k) { return partStates[k].VentoyEspConfirmed ? 1 : 0; })
                    .ThenByDescending(delegate(int k) { return partStates[k].VentoyLabel ? 1 : 0; })
                    .ThenBy(delegate(int k) { return k; })
                    .ToList();

                for (int i = 0; i < orderedPartNums.Count; i++)
                {
                    int candPart = orderedPartNums[i];
                    PartitionEvalState ps = partStates[candPart];
                    if (!ps.HasUefi || !ps.IsFat || ps.IsRufusShim) continue;

                    if (ps.VentoyEspConfirmed)
                    {
                        ventoyEspPart = candPart;
                        break;
                    }

                    if (ps.VentoyEspCandidate)
                    {
                        bool hasDataEvidence = partStates.Any(delegate(KeyValuePair<int, PartitionEvalState> kv)
                        {
                            if (kv.Key == candPart || kv.Value.IsRufusShim) return false;
                            return kv.Value.VentoyDataMarkers || kv.Value.HasIsoOrWimImages;
                        });
                        if (hasDataEvidence)
                        {
                            ventoyEspPart = candPart;
                            break;
                        }
                    }
                }

                bool diskIsVentoy = ventoyEspPart > 0;
                if (diskIsVentoy) output.IsVentoy = true;

                // Ensure VTOYEFI partition wins best boot target when diskIsVentoy is confirmed
                if (diskIsVentoy && bestPartNum != ventoyEspPart)
                {
                    NormalizedPartition vPart = parts.FirstOrDefault(delegate(NormalizedPartition x) { return x.PartitionNumber == ventoyEspPart; });
                    PartitionEvalState vState = partStates[ventoyEspPart];
                    if (vPart != null && vState.HasEfiBinary)
                    {
                        bestPartNum = ventoyEspPart;
                        bestPartGuid = vPart.Guid ?? "";
                        string vNt = !string.IsNullOrEmpty(vPart.NtDevice)
                            ? (vPart.NtDevice.StartsWith("partition=", StringComparison.OrdinalIgnoreCase) ? vPart.NtDevice : ("partition=" + vPart.NtDevice))
                            : "";
                        bestBootNtDev = vNt;
                        bestBootDev = !string.IsNullOrEmpty(vPart.DriveLetter) ? ("partition=" + vPart.DriveLetter.TrimEnd(':') + ":") : vNt;
                        bestPartPatterns = GetPartitionDevicePatterns(vPart);
                        bestEfiPath = @"\EFI\BOOT\BOOTX64.EFI";
                        bestBootFs = !string.IsNullOrEmpty(vPart.FileSystem) ? vPart.FileSystem : "FAT16";
                        bestPartDisplay = !string.IsNullOrEmpty(vPart.DriveLetter) ? (vPart.DriveLetter.TrimEnd(':') + ":") : ("Partition " + ventoyEspPart);
                    }
                }

                // Determine primary Ventoy data partition (largest non-VTOYEFI partition, or partition with Ventoy data/ISO markers)
                int ventoyDataPart = 0;
                if (diskIsVentoy)
                {
                    long maxDataSize = -1;
                    foreach (KeyValuePair<int, PartitionEvalState> kv in partStates)
                    {
                        if (kv.Key == ventoyEspPart || kv.Value.IsRufusShim) continue;
                        if (!kv.Value.IsFat || !kv.Value.IsEsp)
                        {
                            if (kv.Value.VentoyDataMarkers || kv.Value.Size > maxDataSize)
                            {
                                maxDataSize = kv.Value.Size;
                                ventoyDataPart = kv.Key;
                            }
                        }
                    }
                }

                bool hasUefiBoot = false;
                bool hasFatBootPart = false;
                bool diskHasOsPayload = false;
                int nonShimEfiPartCount = 0;
                int dedicatedFatEspOnlyCount = 0;
                int bootPayloadPartCount = 0;
                bool hasWindowsPayload = false;
                bool hasWindowsManager = false;
                bool hasLinuxPayload = false;
                bool hasLinuxLoader = false;
                bool hasIndependentSeparateFatEspOnVentoy = false;
                List<string> efiVendorLoaders = new List<string>();

                foreach (KeyValuePair<int, PartitionEvalState> kv in partStates)
                {
                    int partNumber = kv.Key;
                    PartitionEvalState psVal = kv.Value;

                    hasWindowsPayload = hasWindowsPayload || psVal.WindowsPayload;
                    hasWindowsManager = hasWindowsManager || !string.IsNullOrEmpty(psVal.WindowsManagerPath);
                    hasLinuxPayload = hasLinuxPayload || psVal.LinuxPayload;
                    hasLinuxLoader = hasLinuxLoader || psVal.LinuxLoader;

                    if (diskIsVentoy)
                    {
                        // Only an additional independent FAT ESP (not VTOYEFI and not Ventoy's data partition) counts as multi-boot alongside Ventoy!
                        if (partNumber != ventoyEspPart && partNumber != ventoyDataPart && !psVal.IsRufusShim &&
                            psVal.IsFat && psVal.HasEfiBinary && (psVal.IsEsp || psVal.HasPayload || psVal.VendorLoaders.Count > 0))
                        {
                            hasIndependentSeparateFatEspOnVentoy = true;
                        }
                    }
                    else
                    {
                        for (int v = 0; v < psVal.VendorLoaders.Count; v++)
                        {
                            AddUnique(efiVendorLoaders, psVal.VendorLoaders[v]);
                        }
                    }

                    if (psVal.HasPayload)
                    {
                        diskHasOsPayload = true;
                        bootPayloadPartCount++;
                    }
                    if (psVal.HasUefi)
                    {
                        hasUefiBoot = true;
                        if (psVal.IsFat) hasFatBootPart = true;
                        if (!psVal.IsRufusShim)
                        {
                            nonShimEfiPartCount++;
                            if (psVal.IsFat && psVal.Size <= 2L * 1024L * 1024L * 1024L && !psVal.HasPayload)
                            {
                                dedicatedFatEspOnlyCount++;
                            }
                        }
                    }
                }

                string secSignStatus = bestSignStatus;
                if (diskIsUefiNtfs && fallbackSignStatus == EfiSignatureStatus.Unsigned)
                {
                    secSignStatus = EfiSignatureStatus.Unsigned;
                }

                bool isSingleEspPlusSinglePayloadPair = (nonShimEfiPartCount == 2 && dedicatedFatEspOnlyCount == 1 && bootPayloadPartCount == 1);

                bool isMultiBoot = false;
                string multiBootReason = "";
                if (multiBootManagers.Count > 0)
                {
                    isMultiBoot = true;
                    multiBootReason = string.Format("\uBA40\uD2F0 \uBD80\uD305 \uB9E4\uB2C8\uC800 \uAD6C\uC870 \uAC10\uC9C0 ({0})", string.Join(", ", multiBootManagers));
                }
                else if (diskIsVentoy)
                {
                    isMultiBoot = hasIndependentSeparateFatEspOnVentoy;
                    if (isMultiBoot) multiBootReason = "Ventoy + \uBCC4\uB3C4 EFI \uBD80\uD2B8 \uB85C\uB354";
                }
                else if (efiVendorLoaders.Count >= 2)
                {
                    isMultiBoot = true;
                    multiBootReason = string.Format("\uB2E8\uC77C EFI \uB0B4 \uB2E4\uC911 \uBD80\uD2B8\uB85C\uB354 \uAC10\uC9C0 ({0})", string.Join(", ", efiVendorLoaders));
                }
                else if (bootPayloadPartCount >= 2)
                {
                    isMultiBoot = true;
                    multiBootReason = string.Format("\uB2E4\uC911 \uBD80\uD305 \uD30C\uD2F0\uC158 \uAC10\uC9C0 ({0}\uAC1C \uC6B4\uC601\uCCB4\uC81C/PE \uC601\uC5ED)", bootPayloadPartCount);
                }
                else if (dedicatedFatEspOnlyCount >= 2 || (nonShimEfiPartCount >= 2 && !isSingleEspPlusSinglePayloadPair))
                {
                    isMultiBoot = true;
                    multiBootReason = string.Format("\uB3C5\uB9BD\uB41C \uB2E4\uC911 EFI \uBD80\uD305 \uD30C\uD2F0\uC158 \uAC10\uC9C0 ({0}\uAC1C)", nonShimEfiPartCount);
                }

                bool isBootable = hasUefiBoot || hasLegacyBoot || diskHasOsPayload || diskIsVentoy;
                PartitionEvalState bestState;
                partStates.TryGetValue(bestPartNum, out bestState);

                string mediaProfile = BootMediaProfiles.None;
                if (isMultiBoot) mediaProfile = BootMediaProfiles.MultiOsBootManager;
                else if (diskIsVentoy) mediaProfile = BootMediaProfiles.Ventoy;
                else if (isBootable && !hasUefiBoot) mediaProfile = BootMediaProfiles.LegacyMbrOnly;
                else if (diskIsUefiNtfs && !string.IsNullOrEmpty(rufusPayloadFs)) mediaProfile = BootMediaProfiles.RufusUefiNtfs;
                else if (hasWindowsPayload && hasWindowsManager) mediaProfile = BootMediaProfiles.WindowsToGo;
                else if (hasLinuxLoader || (hasLinuxPayload && hasUefiBoot)) mediaProfile = BootMediaProfiles.LinuxLiveOrGrub;
                else if (isBootable) mediaProfile = BootMediaProfiles.StandardWinPE;

                if (mediaProfile == BootMediaProfiles.WindowsToGo && bestState != null && !string.IsNullOrEmpty(bestState.WindowsManagerPath))
                {
                    bestEfiPath = bestState.WindowsManagerPath;
                    secSignStatus = bestState.WindowsManagerSign;
                }

                string mediaDetail = bestBootFs;
                if (mediaProfile == BootMediaProfiles.Ventoy) mediaDetail = diskStyle;
                else if (mediaProfile == BootMediaProfiles.RufusUefiNtfs) mediaDetail = rufusPayloadFs;
                else if (mediaProfile == BootMediaProfiles.MultiOsBootManager) mediaDetail = multiBootManagers.Count > 0 ? string.Join(", ", multiBootManagers) : "Multiple boot targets";
                else if (mediaProfile == BootMediaProfiles.LegacyMbrOnly) mediaDetail = "MBR";

                NormalizedPartition bestPart = parts.FirstOrDefault(delegate(NormalizedPartition x) { return x.PartitionNumber == bestPartNum; });
                bool canDirectBoot = (!string.IsNullOrEmpty(bestEfiPath) && (!string.IsNullOrEmpty(bestBootDev) || bestPartNum > 0)) ||
                                     (hasUefiBoot && candidateHiddenParts.Count > 0);
                if (hasUefiBoot || canDirectBoot) output.AnyEfiReadyUsb = true;
                if (canDirectBoot) output.AnyDirectBootUsb = true;

                string dispLabel = (!string.IsNullOrEmpty(peLabel) && cleanName.IndexOf(peLabel, StringComparison.OrdinalIgnoreCase) < 0)
                    ? (cleanName + " (" + peLabel + ")")
                    : cleanName;

                bool isWinPeRamdiskCompatible =
                    hasDirectBootWim &&
                    !hasWindowsInstallImage &&
                    !diskIsVentoy &&
                    !isMultiBoot &&
                    mediaProfile != BootMediaProfiles.Ventoy &&
                    mediaProfile != BootMediaProfiles.LinuxLiveOrGrub &&
                    mediaProfile != BootMediaProfiles.WindowsToGo &&
                    mediaProfile != BootMediaProfiles.MultiOsBootManager;

                UsbDiskBootInfo item = new UsbDiskBootInfo();
                item.DiskNumber = dNum;
                item.Model = cleanName;
                item.DisplayLabel = dispLabel;
                item.PeVolumeLabel = peLabel;
                item.SizeGB = sizeGB + " GB";
                item.DriveSummary = mountedLettersOnly.Count > 0 ? string.Join(",", mountedLettersOnly) : ("Disk " + dNum);
                item.Partitions = drvLetters.Count > 0 ? string.Join(", ", drvLetters) : ("Disk " + dNum);
                item.DevicePatterns = diskDevPatterns;
                item.ModelPatterns = diskStrictModelPatterns;
                item.PartPatterns = parts
                    .Where(delegate(NormalizedPartition x) { return x.Size > 0; })
                    .Select(delegate(NormalizedPartition x) { return @"(?:Partition|Part)\s+" + x.PartitionNumber + @"\b"; })
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .ToList();
                item.IsSelfHostUsb = isSelfUsb;
                item.ArrivalState = arrivalState;
                item.WasPresentAtOsBoot = wasPresentAtBoot;
                item.HasZeroMbrSignature = hasZeroMbrSig ||
                    (diskStyle == "MBR" && bestPart != null && bestPart.DiskSignature.HasValue && bestPart.DiskSignature.Value == 0U);
                item.PartitionStyle = diskStyle;
                item.IsEspPayloadPair = isSingleEspPlusSinglePayloadPair;
                item.PreviousDirectBootSkipped = false;
                item.IsBootable = isBootable;
                item.IsUefiBootable = hasUefiBoot;
                item.IsLegacyBootable = hasLegacyBoot;
                item.HasFatBootPartition = hasFatBootPart;
                item.BestBootFs = bestBootFs;
                item.IsEfiReady = hasUefiBoot;
                item.CanDirectEfiBoot = canDirectBoot;
                item.IsMultiBoot = isMultiBoot;
                item.MultiBootReason = multiBootReason;
                item.BootMediaProfile = mediaProfile;
                item.BootMediaDetail = mediaDetail;
                item.SecureBootSignStatus = secSignStatus;
                item.VentoySecureBootMarkers = bestState != null && bestState.VentoySecureBootMarkers;
                item.LinuxShimEfiRelPath = bestState != null ? bestState.LinuxShimPath : "";
                item.LinuxShimSignStatus = bestState != null ? bestState.LinuxShimSign : EfiSignatureStatus.Unknown;
                item.BestBootPartNum = bestPartNum;
                item.BestBootPartOffset = bestPart != null ? bestPart.Offset : null;
                item.BestBootPartSize = bestPart != null ? (long?)bestPart.Size : null;
                item.BestBootMbrType = bestPart != null ? bestPart.MbrType : null;
                item.BestBootDiskSignature = bestPart != null ? (bestPart.DiskSignature ?? disk.DiskSignature) : disk.DiskSignature;
                item.BestBootPartGuid = bestPartGuid;
                item.BestBootPartDisplay = bestPartDisplay;
                item.BestBootDevice = bestBootDev;
                item.BestBootNtDevice = bestBootNtDev;
                item.BestPartPatterns = bestPartPatterns.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                item.BestEfiRelPath = bestEfiPath;
                item.FallbackBootDevice = fallbackBootDev;
                item.FallbackBootNtDevice = fallbackBootNtDev;
                item.FallbackEfiRelPath = fallbackEfiPath;
                item.CandidatePartNums = candidateHiddenParts.Distinct().ToList();
                item.IsVentoy = diskIsVentoy;
                item.IsUefiNtfs = diskIsUefiNtfs;
                item.IsReadOnly = disk.IsReadOnly;
                item.UsedRawFatProbe = usedRawFatProbe;

                item.HasDirectBootWim = hasDirectBootWim;
                item.BootWimPartNum = bootWimPartNum;
                item.BootWimSourcePath = bootWimSourcePath;
                item.BootWimSizeBytes = bootWimSizeBytes;
                item.BootSdiSourcePath = bootSdiSourcePath;
                item.HasWindowsInstallImage = hasWindowsInstallImage;
                item.IsWinPeRamdiskCompatible = isWinPeRamdiskCompatible;

                rawUsbItems.Add(item);
            }

            output.PhysicalUsbList = rawUsbItems
                .OrderBy(delegate(UsbDiskBootInfo u) { return u.IsSelfHostUsb ? 0 : 1; })
                .ThenBy(delegate(UsbDiskBootInfo u) { return u.IsBootable ? 0 : 1; })
                .ThenBy(delegate(UsbDiskBootInfo u) { return u.DiskNumber; })
                .ToList();

            return output;
        }

        public static List<MatchedNvramEntry> FindMatchedUsbNvramEntries(
            IList<BcdEntry> bcdEntries,
            IList<string> internalDrivePatterns,
            IList<string> usbDrivePatterns,
            IList<string> usbStrictModelPatterns,
            IList<string> usbPartPatterns,
            bool anyEfiReadyUsb,
            IList<string> internalModelPatterns)
        {
            List<MatchedNvramEntry> matched = new List<MatchedNvramEntry>();
            if (bcdEntries == null || bcdEntries.Count == 0) return matched;

            const string koBootMgr = "Windows \uBD80\uD305 \uAD00\uB9AC\uC790";
            Regex unknownDevRe = new Regex(@"^(?i)(unknown|\uC54C\s*\uC218\s*\uC5C6\uC74C)(\s|$)");
            Regex excludeDescRe = new Regex(
                @"(?i)(Windows Boot Manager|" + Regex.Escape(koBootMgr) +
                @"|Windows\s*Recovery\s*Environment|\bWinRE\b|Samsung\s*Recovery|HP\s*Recovery|Dell\s*Recovery|Lenovo\s*Recovery|OS\s*Recovery|System\s*Recovery|Recovery\s*Management|PXE|IPV4|IPV6|IP4|IP6|HTTPs?\s*Boot|Network|Hard Drive \(SATA|Hard Drive \(NVMe|Onboard NIC|Ethernet|GbE\s+Family|FE\s+Family|\bLAN\b|Wi-?Fi|Bluetooth|Built-in\s+EFI\s+Shell|SupportAssist|Sure\s*Recover|BIOS\s*Connect|Firmware\s*Update|Diagnostics|ATAPI\s+CD|Notebook\s+Upgrade\s+Bay)");

            string internalPattern = JoinDevicePatterns(internalDrivePatterns);
            string usbDrvRegex = JoinDevicePatterns(usbDrivePatterns);
            string usbModRegex = JoinWordBoundaryPatterns(usbStrictModelPatterns);
            string intModRegex = JoinWordBoundaryPatterns(internalModelPatterns);

            List<BcdEntry> candidateEntries = new List<BcdEntry>();
            for (int i = 0; i < bcdEntries.Count; i++)
            {
                BcdEntry c = bcdEntries[i];
                if (c == null) continue;
                string id = c.Identifier ?? "";
                string descStr = c.Description ?? "";
                string devStr = (c.Device ?? "").Trim();
                string pthStr = (c.Path ?? "").Trim();

                if (string.Equals(id, "{fwbootmgr}", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(id, "{bootmgr}", StringComparison.OrdinalIgnoreCase))
                    continue;
                if (string.Equals(descStr, BootConstants.FirmwareEntryLabel, StringComparison.Ordinal) ||
                    string.Equals(descStr, BootConstants.FirmwareBootNextLabel, StringComparison.Ordinal) ||
                    string.Equals(descStr, BootConstants.LegacySidAuxEntryLabel, StringComparison.Ordinal))
                    continue;

                bool isUnknownGhostDev = !string.IsNullOrEmpty(devStr) && unknownDevRe.IsMatch(devStr);
                if (isUnknownGhostDev) continue;

                bool isBareFloppyCd = string.IsNullOrEmpty(devStr) && string.IsNullOrEmpty(pthStr) &&
                                      Regex.IsMatch(descStr, @"(?i)Floppy|CD-ROM|CD/DVD");
                if (isBareFloppyCd) continue;

                bool matchesInternalDev = !string.IsNullOrEmpty(internalPattern) && Regex.IsMatch(devStr, internalPattern, RegexOptions.IgnoreCase);
                bool matchesUsbDev = !matchesInternalDev && !string.IsNullOrEmpty(usbDrvRegex) && Regex.IsMatch(devStr, usbDrvRegex, RegexOptions.IgnoreCase);
                bool matchesUsbMod = !string.IsNullOrEmpty(usbModRegex) && Regex.IsMatch(descStr, usbModRegex, RegexOptions.IgnoreCase);

                if (!matchesUsbDev && excludeDescRe.IsMatch(descStr)) continue;

                bool isOpticalNonUsb = Regex.IsMatch(descStr, @"(?i)CD/DVD|CD-ROM|Optical") && !Regex.IsMatch(descStr, @"(?i)\bUSB\b");
                if (isOpticalNonUsb) continue;

                bool isInternalBusWithoutUsb = !matchesUsbDev && !matchesUsbMod &&
                    Regex.IsMatch(descStr, @"(?i)\b(SATA\d*|NVMe\d*)\b") &&
                    !Regex.IsMatch(descStr, @"(?i)\bUSB\b|External|Removable|Enclosure");
                if (isInternalBusWithoutUsb) continue;

                bool isInternalModelOnly = !matchesUsbDev && !matchesUsbMod &&
                    !string.IsNullOrEmpty(intModRegex) && Regex.IsMatch(descStr, intModRegex, RegexOptions.IgnoreCase) &&
                    !Regex.IsMatch(descStr, @"(?i)\bUSB\b");
                if (isInternalModelOnly) continue;

                if (!matchesUsbDev && matchesInternalDev) continue;

                candidateEntries.Add(c);
            }

            HashSet<string> seenIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            if (!string.IsNullOrEmpty(usbDrvRegex))
            {
                for (int i = 0; i < candidateEntries.Count; i++)
                {
                    BcdEntry c = candidateEntries[i];
                    if (Regex.IsMatch(c.Device ?? "", usbDrvRegex, RegexOptions.IgnoreCase))
                        AddMatchedEntry(matched, seenIds, c, 1, "Tier1-Device", true);
                }
            }

            if (!string.IsNullOrEmpty(usbModRegex))
            {
                for (int i = 0; i < candidateEntries.Count; i++)
                {
                    BcdEntry c = candidateEntries[i];
                    if (Regex.IsMatch(c.Description ?? "", usbModRegex, RegexOptions.IgnoreCase))
                        AddMatchedEntry(matched, seenIds, c, 2, "Tier2-Model", true);
                }
            }

            if (matched.Count == 0 && usbPartPatterns != null && usbPartPatterns.Count > 0)
            {
                string partRegex = string.Join("|", usbPartPatterns.Where(delegate(string x) { return !string.IsNullOrEmpty(x); }).Distinct(StringComparer.OrdinalIgnoreCase));
                if (!string.IsNullOrEmpty(partRegex))
                {
                    for (int i = 0; i < candidateEntries.Count; i++)
                    {
                        BcdEntry c = candidateEntries[i];
                        string d = c.Description ?? "";
                        if (Regex.IsMatch(d, partRegex, RegexOptions.IgnoreCase) &&
                            Regex.IsMatch(d, @"(?i)UEFI|USB|Partition|Part|Removable|PMAP|UDisk|Flash|Disk|Storage"))
                        {
                            AddMatchedEntry(matched, seenIds, c, 3, "Tier3-Partition", true);
                        }
                    }
                }
            }

            if (matched.Count == 0 && anyEfiReadyUsb)
            {
                Regex genericUsbRe = new Regex(
                    @"(?i)(USB Hard Drive|USB Flash|USB Storage|USB Key|USB Disk|USB Device|USB:|Removable|External|Mass Storage|\bUSB\b|\bPMAP\b|\bUDisk\b|SMI\s*USB|VendorCo|ProductCode|ChipsBnk|Innostor|Alcor|TransMemory|JumpDrive|Flash\s*Disk|Flash\s*Drive|Thumb\s*Drive|Memory\s*Stick|JetFlash|DataTraveler|Cruzer|Ventoy)");
                for (int i = 0; i < candidateEntries.Count; i++)
                {
                    BcdEntry c = candidateEntries[i];
                    if (genericUsbRe.IsMatch(c.Description ?? "") ||
                        Regex.IsMatch(c.Path ?? "", @"^(?i)\\EFI\\BOOT\\BOOT(X64|IA32|AA64)\.EFI$"))
                    {
                        AddMatchedEntry(matched, seenIds, c, 4, "Tier4-Generic", false);
                    }
                }
            }

            return matched;
        }

        public static bool TestPreviousDirectBootBounceBack(IList<BcdEntry> bcdEntries, UsbDiskBootInfo usbItem, int nativeMatchCount)
        {
            if (usbItem == null || !usbItem.WasPresentAtOsBoot || nativeMatchCount > 0) return false;
            if (bcdEntries == null || bcdEntries.Count == 0) return false;
            if (usbItem.DevicePatterns == null || usbItem.DevicePatterns.Count == 0) return false;

            string devRe = JoinDevicePatterns(usbItem.DevicePatterns);
            if (string.IsNullOrEmpty(devRe)) return false;

            BcdEntry fwMgr = bcdEntries.FirstOrDefault(delegate(BcdEntry x)
            {
                return x != null && string.Equals(x.Identifier, "{fwbootmgr}", StringComparison.OrdinalIgnoreCase);
            });
            string activeBootSeq = fwMgr != null ? (fwMgr.BootSequence ?? "").Trim() : "";

            for (int i = 0; i < bcdEntries.Count; i++)
            {
                BcdEntry e = bcdEntries[i];
                if (e == null) continue;
                if (string.Equals(e.Description, BootConstants.FirmwareEntryLabel, StringComparison.Ordinal) &&
                    Regex.IsMatch(e.Identifier ?? "", @"^\{[0-9a-fA-F-]{36}\}$"))
                {
                    string eDev = (e.Device ?? "").Trim();
                    if (!string.IsNullOrEmpty(eDev) &&
                        Regex.IsMatch(eDev, devRe, RegexOptions.IgnoreCase) &&
                        !string.Equals(e.Identifier, activeBootSeq, StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
            }
            return false;
        }

        public static bool IsConfirmedUefiNvramEntry(MatchedNvramEntry entry)
        {
            if (entry == null) return false;
            string desc = entry.Description ?? "";
            string dev = (entry.Device ?? "").Trim();
            string pth = (entry.Path ?? "").Trim();
            return Regex.IsMatch(desc, @"(?i)\bUEFI\b|\bEFI\b") ||
                   Regex.IsMatch(pth, @"(?i)\.efi$") ||
                   Regex.IsMatch(dev, @"^(?i)partition=");
        }

        internal static string CleanDiskModelName(string rawModel)
        {
            if (string.IsNullOrEmpty(rawModel)) return "";
            string s = Regex.Replace(rawModel, @"(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "");
            s = Regex.Replace(s, @"^[\s_]+|[\s_]+$", "");
            s = Regex.Replace(s, @"\s{2,}", " ");
            return s.Trim();
        }

        private static string BuildResolvedArtifactPath(IBootVolumeInspector inspector, int diskNum, int partNum, string relativePath)
        {
            string rel = (relativePath ?? "").Replace('/', '\\').TrimStart('\\');
            if (inspector != null && !string.IsNullOrEmpty(inspector.MountedRootPath))
            {
                return inspector.MountedRootPath.TrimEnd('\\') + "\\" + rel;
            }
            return string.Format("rawfat://disk{0}/part{1}/{2}", diskNum, partNum, rel.Replace('\\', '/'));
        }

        private static List<string> BuildStrictModelPatterns(string cleanName, IList<string> pnpTokens, HashSet<string> internalWords)
        {
            List<string> list = new List<string>();
            if (string.IsNullOrEmpty(cleanName)) return list;

            AddUnique(list, Regex.Escape(cleanName));
            string noLeadUsb = Regex.Replace(cleanName, @"^(?i)USB\s+", "").Trim();
            if (!string.IsNullOrEmpty(noLeadUsb) && !string.Equals(noLeadUsb, cleanName, StringComparison.OrdinalIgnoreCase) && noLeadUsb.Length >= 4)
            {
                AddUnique(list, Regex.Escape(noLeadUsb));
            }

            List<string> candidateWords = new List<string>();
            candidateWords.AddRange(Regex.Split(cleanName, @"[\s_]+"));
            candidateWords.AddRange(Regex.Split(cleanName, @"[\s_-]+"));
            if (pnpTokens != null)
            {
                for (int i = 0; i < pnpTokens.Count; i++)
                {
                    string pt = pnpTokens[i];
                    if (!string.IsNullOrEmpty(pt))
                    {
                        candidateWords.Add(pt);
                        candidateWords.AddRange(Regex.Split(pt, @"[\s_-]+"));
                    }
                }
            }

            int baseCount = candidateWords.Count;
            for (int i = 0; i < baseCount; i++)
            {
                Match m = Regex.Match(candidateWords[i] ?? "", @"^([A-Za-z]{3,}\d{3,})[A-Za-z]$");
                if (m.Success) candidateWords.Add(m.Groups[1].Value);
            }

            Match brandSeries = Regex.Match(cleanName, @"(?i)\b(Samsung|Crucial|Kingston|SanDisk|SK\s*hynix|Lexar|ADATA)\b.*\b([TX]\d|XS\d{3,4})\b");
            if (brandSeries.Success)
            {
                AddUnique(list, Regex.Escape(brandSeries.Groups[1].Value) + @"\s+" + Regex.Escape(brandSeries.Groups[2].Value));
            }

            for (int i = 0; i < candidateWords.Count; i++)
            {
                string wTrim = (candidateWords[i] ?? "").Trim();
                if (wTrim.Length >= 3 &&
                    !GenericNoiseModelWordRegex.IsMatch(wTrim) &&
                    !internalWords.Contains(wTrim))
                {
                    AddUnique(list, Regex.Escape(wTrim));
                }
            }
            return list;
        }

        internal static string JoinDevicePatterns(IList<string> tokens)
        {
            if (tokens == null || tokens.Count == 0) return "";
            List<string> parts = new List<string>();
            for (int i = 0; i < tokens.Count; i++)
            {
                string conv = ConvertToSafeDeviceRegex(tokens[i]);
                if (!string.IsNullOrEmpty(conv)) AddUnique(parts, conv);
            }
            return string.Join("|", parts);
        }

        private static string JoinWordBoundaryPatterns(IList<string> patterns)
        {
            if (patterns == null || patterns.Count == 0) return "";
            List<string> parts = new List<string>();
            for (int i = 0; i < patterns.Count; i++)
            {
                string p = patterns[i];
                if (!string.IsNullOrEmpty(p))
                    AddUnique(parts, "(?<![A-Za-z0-9])(?:" + p + ")(?![A-Za-z0-9])");
            }
            return string.Join("|", parts);
        }

        private static void AddMatchedEntry(List<MatchedNvramEntry> list, HashSet<string> seen, BcdEntry src, int tier, string tag, bool exact)
        {
            if (src == null || string.IsNullOrEmpty(src.Identifier) || !seen.Add(src.Identifier)) return;
            MatchedNvramEntry item = new MatchedNvramEntry();
            item.Identifier = src.Identifier;
            item.Description = src.Description ?? "";
            item.Device = src.Device ?? "";
            item.Path = src.Path ?? "";
            item.MatchTier = tier;
            item.MatchTag = tag;
            item.IsExact = exact;
            list.Add(item);
        }

        private static void AddUnique(List<string> list, string val)
        {
            if (string.IsNullOrEmpty(val)) return;
            if (!list.Contains(val, StringComparer.OrdinalIgnoreCase))
                list.Add(val);
        }
    }
}
