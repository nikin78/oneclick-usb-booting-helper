using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public interface IStorageBackend
    {
        NativeDiskRecord[] ReadDisks();
        NativeDiskRecord ReadDiskByNumber(int diskNumber);
        NativeDiskLayout ReadLayout(int diskNumber);
        NativeVolumeRecord[] ReadVolumes();
        NativeVolumeRecord ReadVolumeForPath(string path);
        string ResolveDosDeviceTarget(string dosDeviceName);
        Dictionary<string, string> ReadUsbContainerMap();
        string ReadDeviceContainerIdFromRegistry(string pnpDeviceId);
        string ReadSystemPartitionNtDevice();
        string GetSystemDrive();
        string GetSelfPath();
        bool IsStagedExecution();
        bool PathExists(string fullPath);
        bool TryGetDriveFormatAndLabel(string driveLetter, out string driveFormat, out string volumeLabel);
        HashSet<string> GetBusyDriveLetters();
        bool TestMbrZeroSignature(int diskNumber);
        string GetRawPartitionFsHint(int diskNumber, long partitionOffset);
        bool TryOpenRawFatPartition(int diskNumber, long partitionOffset, long partitionLength, IEfiSignatureVerifier verifier, out IBootVolumeInspector inspector);
    }

    public sealed class Win32StorageBackend : IStorageBackend
    {
        public NativeDiskRecord[] ReadDisks()
        {
            return Win32Storage.ReadDisks();
        }

        public NativeDiskRecord ReadDiskByNumber(int diskNumber)
        {
            return Win32Storage.ReadDiskByNumber(diskNumber);
        }

        public NativeDiskLayout ReadLayout(int diskNumber)
        {
            return Win32Storage.ReadLayout(diskNumber);
        }

        public NativeVolumeRecord[] ReadVolumes()
        {
            return Win32Storage.ReadVolumes();
        }

        public NativeVolumeRecord ReadVolumeForPath(string path)
        {
            return Win32Storage.ReadVolumeForPath(path);
        }

        public string ResolveDosDeviceTarget(string dosDeviceName)
        {
            return Win32Storage.ResolveDosDeviceTarget(dosDeviceName);
        }

        public Dictionary<string, string> ReadUsbContainerMap()
        {
            Dictionary<string, string> usbContainers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            string[] subPaths = new string[]
            {
                @"SYSTEM\CurrentControlSet\Enum\USB",
                @"SYSTEM\CurrentControlSet\Enum\USBSTOR",
                @"SYSTEM\CurrentControlSet\Enum\USB4"
            };

            for (int i = 0; i < subPaths.Length; i++)
            {
                try
                {
                    using (RegistryKey usbRoot = Registry.LocalMachine.OpenSubKey(subPaths[i]))
                    {
                        if (usbRoot == null) continue;
                        string[] vidNames = usbRoot.GetSubKeyNames();
                        for (int v = 0; v < vidNames.Length; v++)
                        {
                            using (RegistryKey vidKey = usbRoot.OpenSubKey(vidNames[v]))
                            {
                                if (vidKey == null) continue;
                                string[] instNames = vidKey.GetSubKeyNames();
                                for (int n = 0; n < instNames.Length; n++)
                                {
                                    using (RegistryKey instKey = vidKey.OpenSubKey(instNames[n]))
                                    {
                                        if (instKey == null) continue;
                                        object cidRaw = instKey.GetValue("ContainerID");
                                        if (cidRaw == null) continue;
                                        string cid = cidRaw.ToString().Trim();
                                        if (!string.IsNullOrEmpty(cid) &&
                                            !string.Equals(cid, BootConstants.BaseInternalContainerGuid, StringComparison.OrdinalIgnoreCase))
                                        {
                                            object svcRaw = instKey.GetValue("Service");
                                            usbContainers[cid] = svcRaw != null ? svcRaw.ToString() : "";
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                catch
                {
                }
            }
            return usbContainers;
        }

        public string ReadDeviceContainerIdFromRegistry(string pnpDeviceId)
        {
            if (string.IsNullOrWhiteSpace(pnpDeviceId)) return "";
            try
            {
                using (RegistryKey devKey = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Enum\" + pnpDeviceId))
                {
                    if (devKey != null)
                    {
                        object val = devKey.GetValue("ContainerID");
                        return val != null ? val.ToString().Trim() : "";
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        public string ReadSystemPartitionNtDevice()
        {
            try
            {
                using (RegistryKey setupKey = Registry.LocalMachine.OpenSubKey(@"SYSTEM\Setup"))
                {
                    if (setupKey != null)
                    {
                        object val = setupKey.GetValue("SystemPartition");
                        return val != null ? val.ToString().Trim() : "";
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        public string GetSystemDrive()
        {
            string sd = Environment.GetEnvironmentVariable("SystemDrive");
            return string.IsNullOrEmpty(sd) ? "C:" : sd.Trim().TrimEnd('\\');
        }

        public string GetSelfPath()
        {
            string envSelf = Environment.GetEnvironmentVariable("SELF_PATH");
            if (!string.IsNullOrEmpty(envSelf)) return envSelf;
            try
            {
                return System.Reflection.Assembly.GetEntryAssembly() != null
                    ? System.Reflection.Assembly.GetEntryAssembly().Location
                    : "";
            }
            catch
            {
                return "";
            }
        }

        public bool IsStagedExecution()
        {
            return string.Equals(Environment.GetEnvironmentVariable("ONECLICK_STAGED"), "1", StringComparison.Ordinal);
        }

        public bool PathExists(string fullPath)
        {
            if (string.IsNullOrWhiteSpace(fullPath)) return false;
            try
            {
                return File.Exists(fullPath) || Directory.Exists(fullPath);
            }
            catch
            {
                return false;
            }
        }

        public bool TryGetDriveFormatAndLabel(string driveLetter, out string driveFormat, out string volumeLabel)
        {
            driveFormat = "";
            volumeLabel = "";
            if (string.IsNullOrWhiteSpace(driveLetter)) return false;
            try
            {
                DriveInfo di = new DriveInfo(driveLetter.Trim().TrimEnd(':', '\\'));
                if (di.IsReady)
                {
                    driveFormat = di.DriveFormat ?? "";
                    volumeLabel = di.VolumeLabel ?? "";
                    return true;
                }
            }
            catch
            {
            }
            return false;
        }

        public HashSet<string> GetBusyDriveLetters()
        {
            HashSet<string> busy = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                uint mask = Win32Storage.GetLogicalDrives();
                for (int i = 0; i < 26; i++)
                {
                    if ((mask & (1U << i)) != 0)
                        busy.Add(((char)('A' + i)).ToString());
                }
            }
            catch
            {
            }

            for (int i = 0; i < 26; i++)
            {
                string letter = ((char)('A' + i)).ToString();
                if (!busy.Contains(letter) && !string.IsNullOrEmpty(ResolveDosDeviceTarget(letter + ":")))
                {
                    busy.Add(letter);
                }
            }

            try
            {
                string[] netLetters = Win32Storage.ReadNetworkDriveLetters();
                for (int i = 0; i < netLetters.Length; i++)
                {
                    string m = netLetters[i];
                    if (!string.IsNullOrEmpty(m) && m.Length == 2 && m[1] == ':' && char.IsLetter(m[0]))
                    {
                        busy.Add(char.ToUpperInvariant(m[0]).ToString());
                    }
                }
            }
            catch
            {
            }

            try
            {
                using (RegistryKey hkcuNet = Registry.CurrentUser.OpenSubKey("Network"))
                {
                    if (hkcuNet != null)
                    {
                        string[] subs = hkcuNet.GetSubKeyNames();
                        for (int i = 0; i < subs.Length; i++)
                        {
                            if (subs[i].Length == 1 && char.IsLetter(subs[i][0]))
                                busy.Add(subs[i].ToUpperInvariant());
                        }
                    }
                }
            }
            catch
            {
            }

            try
            {
                string[] users = Registry.Users.GetSubKeyNames();
                for (int u = 0; u < users.Length; u++)
                {
                    using (RegistryKey uNet = Registry.Users.OpenSubKey(users[u] + @"\Network"))
                    {
                        if (uNet == null) continue;
                        string[] subs = uNet.GetSubKeyNames();
                        for (int i = 0; i < subs.Length; i++)
                        {
                            if (subs[i].Length == 1 && char.IsLetter(subs[i][0]))
                                busy.Add(subs[i].ToUpperInvariant());
                        }
                    }
                }
            }
            catch
            {
            }

            return busy;
        }

        public bool TestMbrZeroSignature(int diskNumber)
        {
            return Win32Storage.TestMbrZeroSignature(diskNumber);
        }

        public string GetRawPartitionFsHint(int diskNumber, long partitionOffset)
        {
            return Win32Storage.GetRawPartitionFsHint(diskNumber, partitionOffset);
        }

        public bool TryOpenRawFatPartition(int diskNumber, long partitionOffset, long partitionLength, IEfiSignatureVerifier verifier, out IBootVolumeInspector inspector)
        {
            inspector = null;
            RawFatReader reader;
            if (RawFatReader.TryOpenPhysicalPartition(diskNumber, partitionOffset, partitionLength, verifier, out reader))
            {
                inspector = reader;
                return true;
            }
            return false;
        }
    }

    public sealed class DiskpartListedDisk
    {
        public int Number { get; set; }
        public string Status { get; set; }
        public bool IsOnline { get; set; }
        public double SizeGB { get; set; }
        public long Size { get; set; }
        public string PartitionStyle { get; set; }
    }

    public sealed class DiskpartDetailedDisk
    {
        public string FriendlyName { get; set; }
        public string BusType { get; set; }
        public bool IsUsb { get; set; }
        public bool IsReadOnly { get; set; }
        public bool IsBoot { get; set; }
        public bool IsSystem { get; set; }
        public List<string> DriveLetters { get; set; }
        public string PartitionStyle { get; set; }

        public DiskpartDetailedDisk()
        {
            FriendlyName = "Disk";
            BusType = "Unknown";
            DriveLetters = new List<string>();
            PartitionStyle = "";
        }
    }

    public sealed class DiskpartListedPartition
    {
        public int PartitionNumber { get; set; }
        public string TypeText { get; set; }
        public bool IsEsp { get; set; }
        public bool IsPrimary { get; set; }
        public double SizeMB { get; set; }
        public long Size { get; set; }
    }

    public sealed class DiskpartDetailedPartition
    {
        public bool IsActive { get; set; }
        public bool IsEspGuid { get; set; }
        public string GptType { get; set; }
        public int? MbrType { get; set; }
        public long? Offset { get; set; }
        public string DriveLetter { get; set; }

        public DiskpartDetailedPartition()
        {
            GptType = "";
            DriveLetter = "";
        }
    }

    public sealed class DiskInventoryService
    {
        public static readonly Regex BridgeModelRegex = new Regex(
            @"(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private static readonly HashSet<string> FixedBuses = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "SATA", "ATA", "RAID", "Spaces", "NVMe", "iSCSI", "SAS"
        };

        private static readonly HashSet<string> UsbTopologyBuses = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "USB", "SD", "MMC", "1394", "IEEE 1394"
        };

        private readonly IStorageBackend _storage;
        private readonly IProcessRunner _processRunner;
        private readonly IEfiSignatureVerifier _signatureVerifier;

        public DiskInventoryService()
            : this(new Win32StorageBackend(), new Win32ProcessRunner(), new Win32AuthenticodeVerifier())
        {
        }

        public DiskInventoryService(IStorageBackend storage, IProcessRunner processRunner, IEfiSignatureVerifier signatureVerifier)
        {
            _storage = storage ?? new Win32StorageBackend();
            _processRunner = processRunner ?? new Win32ProcessRunner();
            _signatureVerifier = signatureVerifier ?? new Win32AuthenticodeVerifier();
        }

        public IStorageBackend StorageBackend
        {
            get { return _storage; }
        }

        public static List<DiskpartListedDisk> ParseDiskpartListDisk(IList<string> lines)
        {
            List<DiskpartListedDisk> disks = new List<DiskpartListedDisk>();
            if (lines == null) return disks;

            int gptColIdx = -1;
            Regex rowRe = new Regex(@"^\s*(?:Disk|\uB514\uC2A4\uD06C)\s+(\d+)\s+(\S+)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)(.*)$", RegexOptions.IgnoreCase);
            Regex onlineRe = new Regex(@"^(Online|\uC628\uB77C\uC778)$", RegexOptions.IgnoreCase);
            Regex sizeRe = new Regex(@"^(\d+)\s*([KMGT]?B)$", RegexOptions.IgnoreCase);

            for (int i = 0; i < lines.Count; i++)
            {
                string s = lines[i] ?? "";
                if (gptColIdx < 0 && Regex.IsMatch(s, @"\bGpt\b", RegexOptions.IgnoreCase))
                {
                    gptColIdx = s.IndexOf("Gpt", StringComparison.OrdinalIgnoreCase);
                }

                Match m = rowRe.Match(s);
                if (!m.Success) continue;

                int diskNum = int.Parse(m.Groups[1].Value);
                string status = m.Groups[2].Value.Trim();
                string sizeStr = m.Groups[3].Value.Trim();
                string tail = m.Groups[5].Value;

                bool isGpt = false;
                if (gptColIdx >= 0 && s.Length > gptColIdx)
                {
                    int sliceStart = Math.Max(0, gptColIdx - 2);
                    if (s.Substring(sliceStart).IndexOf('*') >= 0) isGpt = true;
                }
                else if (tail.IndexOf('*') >= 0)
                {
                    isGpt = true;
                }

                double sizeGB = 0.0;
                Match sm = sizeRe.Match(sizeStr);
                if (sm.Success)
                {
                    double num = double.Parse(sm.Groups[1].Value);
                    string unit = sm.Groups[2].Value.ToUpperInvariant();
                    if (unit == "TB") sizeGB = Math.Round(num * 1024.0, 1);
                    else if (unit == "GB") sizeGB = Math.Round(num, 1);
                    else if (unit == "MB") sizeGB = Math.Round(num / 1024.0, 2);
                }

                DiskpartListedDisk item = new DiskpartListedDisk();
                item.Number = diskNum;
                item.Status = status;
                item.IsOnline = onlineRe.IsMatch(status);
                item.SizeGB = sizeGB;
                item.Size = (long)(sizeGB * 1024.0 * 1024.0 * 1024.0);
                item.PartitionStyle = isGpt ? "GPT" : "MBR";
                disks.Add(item);
            }
            return disks;
        }

        public static DiskpartDetailedDisk ParseDiskpartDetailDisk(IList<string> lines)
        {
            DiskpartDetailedDisk res = new DiskpartDetailedDisk();
            if (lines == null) return res;

            Regex reBootDisk = new Regex(@"^(Boot Disk|\uBD80\uD305\s*\uB514\uC2A4\uD06C)\s*:\s*(Yes|\uC608)$", RegexOptions.IgnoreCase);
            Regex reVolume = new Regex(@"^\*?\s*(?:Volume|\uBCFC\uB968)\s+\d+\s+", RegexOptions.IgnoreCase);
            Regex reVolumeLetter = new Regex(@"^\*?\s*(?:Volume|\uBCFC\uB968)\s+\d+\s+([A-Z])\s{2,}", RegexOptions.IgnoreCase);
            Regex reSystemVolume = new Regex(@"\s(?:System|\uC2DC\uC2A4\uD15C)$", RegexOptions.IgnoreCase);
            Regex reBootVolume = new Regex(@"\s(?:Boot|\uBD80\uD305)$", RegexOptions.IgnoreCase);
            Regex reTypeLine = new Regex(@"^(Type|\uC720\uD615)\s*:\s*(.+)$", RegexOptions.IgnoreCase);
            Regex reDiskIdLine = new Regex(@"^(Disk ID|\uB514\uC2A4\uD06C\s*ID)\s*:\s*(.+)$", RegexOptions.IgnoreCase);
            Regex reRoLine = new Regex(@"^(Current Read-only State|Read-only|\uD604\uC7AC \uC77D\uAE30 \uC804\uC6A9 \uC0C1\uD0DC|\uC77D\uAE30 \uC804\uC6A9)\s*:\s*(Yes|\uC608)$", RegexOptions.IgnoreCase);
            Regex reSkipHeader = new Regex(@"^(Microsoft DiskPart|Copyright|On computer|DISKPART>|Disk \d+ is now|\d+\s*\uB514\uC2A4\uD06C|\uCEF4\uD4E8\uD130|\uB514\uC2A4\uD06C\s+\d+)", RegexOptions.IgnoreCase);

            bool foundDiskId = false;
            for (int i = 0; i < lines.Count; i++)
            {
                string t = (lines[i] ?? "").Trim();
                if (string.IsNullOrEmpty(t)) continue;

                Match mId = reDiskIdLine.Match(t);
                if (mId.Success)
                {
                    string idVal = mId.Groups[2].Value.Trim();
                    if (Regex.IsMatch(idVal, @"^\{[0-9a-fA-F-]+\}$")) res.PartitionStyle = "GPT";
                    else if (Regex.IsMatch(idVal, @"^[0-9a-fA-F]{6,8}$")) res.PartitionStyle = "MBR";
                    foundDiskId = true;
                    continue;
                }

                Match mType = reTypeLine.Match(t);
                if (mType.Success)
                {
                    res.BusType = mType.Groups[2].Value.Trim();
                    continue;
                }

                if (reRoLine.IsMatch(t))
                {
                    res.IsReadOnly = true;
                    continue;
                }

                if (reBootDisk.IsMatch(t))
                {
                    res.IsBoot = true;
                    continue;
                }

                if (reVolume.IsMatch(t))
                {
                    Match mLtr = reVolumeLetter.Match(t);
                    if (mLtr.Success) res.DriveLetters.Add(mLtr.Groups[1].Value.ToUpperInvariant());
                    if (reBootVolume.IsMatch(t)) res.IsBoot = true;
                    if (reSystemVolume.IsMatch(t)) res.IsSystem = true;
                    continue;
                }

                if (!foundDiskId && res.FriendlyName == "Disk" && !reSkipHeader.IsMatch(t))
                {
                    res.FriendlyName = t;
                }
            }

            bool isBridge = BridgeModelRegex.IsMatch(res.FriendlyName);
            res.IsUsb = Regex.IsMatch(res.BusType, @"USB|SD|MMC|1394", RegexOptions.IgnoreCase) || isBridge;
            return res;
        }

        public static List<DiskpartListedPartition> ParseDiskpartListPartition(IList<string> lines)
        {
            List<DiskpartListedPartition> parts = new List<DiskpartListedPartition>();
            if (lines == null) return parts;

            Regex reRow = new Regex(@"^\s*(?:Partition|\uD30C\uD2F0\uC158)\s+(\d+)\s+(.+?)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)", RegexOptions.IgnoreCase);
            Regex reSys = new Regex(@"^(System|\uC2DC\uC2A4\uD15C)$", RegexOptions.IgnoreCase);
            Regex rePri = new Regex(@"^(Primary|\uC8FC)$", RegexOptions.IgnoreCase);
            Regex reSize = new Regex(@"^(\d+)\s*([KMGT]?B)$", RegexOptions.IgnoreCase);

            for (int i = 0; i < lines.Count; i++)
            {
                string s = lines[i] ?? "";
                Match m = reRow.Match(s);
                if (!m.Success) continue;

                int pNum = int.Parse(m.Groups[1].Value);
                string pType = m.Groups[2].Value.Trim();
                string pSize = m.Groups[3].Value.Trim();
                double sizeMB = 0.0;
                Match sm = reSize.Match(pSize);
                if (sm.Success)
                {
                    double n = double.Parse(sm.Groups[1].Value);
                    string unit = sm.Groups[2].Value.ToUpperInvariant();
                    if (unit == "TB") sizeMB = n * 1024.0 * 1024.0;
                    else if (unit == "GB") sizeMB = n * 1024.0;
                    else if (unit == "MB") sizeMB = n;
                    else if (unit == "KB") sizeMB = Math.Round(n / 1024.0, 2);
                }

                DiskpartListedPartition item = new DiskpartListedPartition();
                item.PartitionNumber = pNum;
                item.TypeText = pType;
                item.IsEsp = reSys.IsMatch(pType);
                item.IsPrimary = rePri.IsMatch(pType);
                item.SizeMB = sizeMB;
                item.Size = (long)(sizeMB * 1024.0 * 1024.0);
                parts.Add(item);
            }
            return parts;
        }

        public static DiskpartDetailedPartition ParseDiskpartDetailPartition(IList<string> lines)
        {
            DiskpartDetailedPartition res = new DiskpartDetailedPartition();
            if (lines == null) return res;

            int ltrColIdx = -1;
            Regex reActive = new Regex(@"^(Active|\uD65C\uC131)\s*:\s*(Yes|\uC608)$", RegexOptions.IgnoreCase);
            Regex reVolLine = new Regex(@"^\*?\s*(Volume|\uBCFC\uB968)\s+\d+", RegexOptions.IgnoreCase);
            Regex reVolLetter = new Regex(@"^\*?\s*(?:Volume|\uBCFC\uB968)\s+\d+\s{1,6}([A-Z])\s{2,}", RegexOptions.IgnoreCase);
            Regex reLtrHdr = new Regex(@"\b(Ltr|\uBB38\uC790)\b", RegexOptions.IgnoreCase);
            Regex reTypeGpt = new Regex(@"^(?:Type|\uC720\uD615)\s*:\s*\{?([0-9a-fA-F-]{36})\}?$");
            Regex reTypeMbr = new Regex(@"^(?:Type|\uC720\uD615)\s*:\s*([0-9a-fA-F]{2})$");
            Regex reOffset = new Regex(@"^(?:Offset in Bytes|[^:]*\uC624\uD504\uC14B[^:]*)\s*:\s*(\d+)\s*$", RegexOptions.IgnoreCase);

            for (int i = 0; i < lines.Count; i++)
            {
                string s = lines[i] ?? "";
                string t = s.Trim();
                if (reActive.IsMatch(t)) res.IsActive = true;

                Match mg = reTypeGpt.Match(t);
                if (mg.Success)
                {
                    res.GptType = "{" + mg.Groups[1].Value.ToLowerInvariant() + "}";
                }
                else
                {
                    Match mm = reTypeMbr.Match(t);
                    if (mm.Success)
                    {
                        res.MbrType = Convert.ToInt32(mm.Groups[1].Value, 16);
                    }
                }

                Match mo = reOffset.Match(t);
                if (mo.Success)
                {
                    long parsedOffset;
                    if (long.TryParse(mo.Groups[1].Value, out parsedOffset))
                        res.Offset = parsedOffset;
                }

                if (ltrColIdx < 0)
                {
                    Match mh = reLtrHdr.Match(s);
                    if (mh.Success) ltrColIdx = mh.Groups[1].Index;
                }

                if (reVolLine.IsMatch(s))
                {
                    Match ml = reVolLetter.Match(s);
                    if (ml.Success)
                    {
                        res.DriveLetter = ml.Groups[1].Value.ToUpperInvariant();
                    }
                    else if (ltrColIdx >= 0 && s.Length > ltrColIdx)
                    {
                        string seg = s.Substring(ltrColIdx, Math.Min(3, s.Length - ltrColIdx)).Trim();
                        if (seg.Length == 1 && seg[0] >= 'A' && seg[0] <= 'Z')
                            res.DriveLetter = seg;
                    }
                }
            }

            res.IsEspGuid = string.Equals(res.GptType, BootConstants.GptEfiGuid, StringComparison.OrdinalIgnoreCase);
            return res;
        }

        public DiskInventory GetDiskInventory()
        {
            NativeDiskRecord[] nativeDisks = new NativeDiskRecord[0];
            NativeVolumeRecord[] volumes = new NativeVolumeRecord[0];

            try { nativeDisks = _storage.ReadDisks() ?? new NativeDiskRecord[0]; } catch { }
            try { volumes = _storage.ReadVolumes() ?? new NativeVolumeRecord[0]; } catch { }

            bool needsDiskpart = nativeDisks.Length == 0;
            for (int i = 0; i < nativeDisks.Length; i++)
            {
                if (nativeDisks[i] != null && nativeDisks[i].NeedsFallback)
                {
                    needsDiskpart = true;
                    break;
                }
            }

            Dictionary<int, DiskRecord> byNumber = new Dictionary<int, DiskRecord>();
            for (int i = 0; i < nativeDisks.Length; i++)
            {
                NativeDiskRecord nd = nativeDisks[i];
                if (nd == null || nd.Number < 0) continue;

                DiskRecord rec = new DiskRecord();
                rec.Number = nd.Number;
                rec.FriendlyName = nd.FriendlyName ?? "";
                rec.Size = nd.Size;
                rec.LogicalSectorSize = nd.LogicalSectorSize > 0 ? nd.LogicalSectorSize : 512;
                rec.BusType = string.IsNullOrEmpty(nd.BusType) ? "Unknown" : nd.BusType;
                rec.PartitionStyle = "Unknown";
                rec.Path = nd.Path ?? "";
                rec.PnpDeviceId = nd.PnpDeviceId ?? "";
                rec.ContainerId = nd.ContainerId ?? "";
                rec.UsbAncestor = nd.UsbAncestor;
                rec.ArrivalState = string.IsNullOrEmpty(nd.ArrivalState) ? "Unknown" : nd.ArrivalState;
                rec.WasPresentAtOsBoot = string.Equals(rec.ArrivalState, "AtBoot", StringComparison.OrdinalIgnoreCase);
                rec.IsRemovable = nd.IsRemovable;
                rec.IsReadOnly = nd.IsReadOnly;
                rec.IsOnline = nd.IsOnline;
                byNumber[nd.Number] = rec;
            }

            if (needsDiskpart)
            {
                string nl = Environment.NewLine;
                ProcessRunResult list = _processRunner.Run("diskpart.exe", "", "list disk" + nl + "exit" + nl, 30000, null);
                if (list.ExitCode == 0)
                {
                    List<DiskpartListedDisk> listedDisks = ParseDiskpartListDisk(list.Lines);
                    for (int i = 0; i < listedDisks.Count; i++)
                    {
                        DiskpartListedDisk listed = listedDisks[i];
                        if (!listed.IsOnline || listed.Size <= 0) continue;

                        ProcessRunResult detailRes = _processRunner.Run("diskpart.exe", "", "select disk " + listed.Number + nl + "detail disk" + nl + "exit" + nl, 30000, null);
                        if (detailRes.ExitCode != 0) continue;

                        DiskpartDetailedDisk detail = ParseDiskpartDetailDisk(detailRes.Lines);
                        DiskRecord disk;
                        if (!byNumber.TryGetValue(listed.Number, out disk))
                        {
                            disk = new DiskRecord();
                            disk.Number = listed.Number;
                            byNumber[listed.Number] = disk;
                        }

                        if (disk.BusType == "Unknown")
                        {
                            try
                            {
                                NativeDiskRecord desc = _storage.ReadDiskByNumber(listed.Number);
                                if (desc != null)
                                {
                                    disk.BusType = desc.BusType;
                                    disk.FriendlyName = desc.FriendlyName;
                                    disk.Size = desc.Size;
                                    if (desc.LogicalSectorSize > 0) disk.LogicalSectorSize = desc.LogicalSectorSize;
                                    disk.IsRemovable = desc.IsRemovable;
                                    disk.IsReadOnly = desc.IsReadOnly;
                                    disk.IsOnline = desc.IsOnline;
                                }
                            }
                            catch
                            {
                            }
                        }

                        if (string.IsNullOrEmpty(disk.FriendlyName)) disk.FriendlyName = detail.FriendlyName;
                        if (disk.Size <= 0) disk.Size = listed.Size;
                        if (disk.BusType == "Unknown") disk.BusType = detail.BusType;
                        disk.PartitionStyle = !string.IsNullOrEmpty(detail.PartitionStyle) ? detail.PartitionStyle : listed.PartitionStyle;
                        disk.IsReadOnly = disk.IsReadOnly || detail.IsReadOnly;
                        disk.IsBoot = detail.IsBoot;
                        disk.IsSystem = detail.IsSystem;
                        disk.DriveLetters = new List<string>(detail.DriveLetters);
                    }
                }
            }

            DiskInventory inv = new DiskInventory();
            inv.Disks = byNumber.Values
                .Where(delegate(DiskRecord d) { return d.IsOnline && d.Size > 0; })
                .OrderBy(delegate(DiskRecord d) { return d.Number; })
                .ToList();
            inv.Volumes = new List<NativeVolumeRecord>(volumes);
            inv.UsedFallback = needsDiskpart;
            return inv;
        }

        public List<int> GetDiskNumbersForPath(string path, DiskInventory inventory)
        {
            List<int> result = new List<int>();
            if (string.IsNullOrEmpty(path)) return result;

            NativeVolumeRecord volume = null;
            try { volume = _storage.ReadVolumeForPath(path); } catch { }
            if (volume != null && volume.Extents != null && volume.Extents.Length > 0)
            {
                return ExtractUniqueDiskNumbers(volume.Extents);
            }

            if (inventory == null) return result;

            if (Regex.IsMatch(path, @"^\\Device\\HarddiskVolume\d+$", RegexOptions.IgnoreCase))
            {
                for (int i = 0; i < inventory.Volumes.Count; i++)
                {
                    NativeVolumeRecord v = inventory.Volumes[i];
                    if (!string.IsNullOrEmpty(v.VolumePath) &&
                        string.Equals(_storage.ResolveDosDeviceTarget(v.VolumePath), path, StringComparison.OrdinalIgnoreCase))
                    {
                        return ExtractUniqueDiskNumbers(v.Extents);
                    }
                }
                return result;
            }

            if (path.Length < 3 || !char.IsLetter(path[0]) || path[1] != ':' || path[2] != '\\')
                return result;

            int bestPathLength = 0;
            NativeVolumeRecord bestVol = null;
            for (int i = 0; i < inventory.Volumes.Count; i++)
            {
                NativeVolumeRecord cand = inventory.Volumes[i];
                if (cand.AccessPaths == null) continue;
                for (int j = 0; j < cand.AccessPaths.Length; j++)
                {
                    string mount = cand.AccessPaths[j];
                    if (!string.IsNullOrEmpty(mount) &&
                        mount.Length > bestPathLength &&
                        path.StartsWith(mount, StringComparison.OrdinalIgnoreCase))
                    {
                        bestVol = cand;
                        bestPathLength = mount.Length;
                    }
                }
            }

            if (bestVol != null)
            {
                return ExtractUniqueDiskNumbers(bestVol.Extents);
            }

            string letter = char.ToUpperInvariant(path[0]).ToString();
            for (int i = 0; i < inventory.Disks.Count; i++)
            {
                DiskRecord d = inventory.Disks[i];
                if (d.DriveLetters != null && d.DriveLetters.Contains(letter, StringComparer.OrdinalIgnoreCase))
                {
                    if (!result.Contains(d.Number)) result.Add(d.Number);
                }
            }
            return result;
        }

        private static List<int> ExtractUniqueDiskNumbers(NativeVolumeExtent[] extents)
        {
            List<int> list = new List<int>();
            if (extents == null) return list;
            for (int i = 0; i < extents.Length; i++)
            {
                int n = extents[i].DiskNumber;
                if (!list.Contains(n)) list.Add(n);
            }
            return list;
        }

        public List<NormalizedPartition> GetDiskPartitionsNormalized(int diskNum, DiskInventory inventory)
        {
            if (diskNum < 0) return new List<NormalizedPartition>();
            if (inventory == null) inventory = GetDiskInventory();

            List<NormalizedPartition> existing;
            if (inventory.Partitions.TryGetValue(diskNum, out existing))
                return existing;

            NativeDiskLayout layout = null;
            try { layout = _storage.ReadLayout(diskNum); } catch { }

            List<NativePartitionRecord> rawParts = new List<NativePartitionRecord>();
            Dictionary<int, DiskpartDetailedPartition> diskpartDetails = new Dictionary<int, DiskpartDetailedPartition>();

            DiskRecord disk = inventory.Disks.FirstOrDefault(delegate(DiskRecord d) { return d.Number == diskNum; });
            if (layout != null)
            {
                if (disk != null)
                {
                    disk.PartitionStyle = layout.PartitionStyle;
                    if (layout.PartitionStyle == "MBR") disk.DiskSignature = layout.DiskSignature;
                }
                if (layout.Partitions != null) rawParts.AddRange(layout.Partitions);
            }

            if (layout == null || (rawParts.Count > 0 && inventory.Volumes.Count == 0))
            {
                inventory.UsedFallback = true;
                string nl = Environment.NewLine;
                ProcessRunResult list = _processRunner.Run("diskpart.exe", "", "select disk " + diskNum + nl + "list partition" + nl + "exit" + nl, 30000, null);
                if (list.ExitCode == 0)
                {
                    List<DiskpartListedPartition> listedParts = ParseDiskpartListPartition(list.Lines);
                    for (int i = 0; i < listedParts.Count; i++)
                    {
                        DiskpartListedPartition lp = listedParts[i];
                        ProcessRunResult detRes = _processRunner.Run("diskpart.exe", "",
                            "select disk " + diskNum + nl + "select partition " + lp.PartitionNumber + nl + "detail partition" + nl + "exit" + nl,
                            30000, null);
                        if (detRes.ExitCode != 0) continue;

                        DiskpartDetailedPartition det = ParseDiskpartDetailPartition(detRes.Lines);
                        if (det.MbrType.HasValue)
                        {
                            int mt = det.MbrType.Value;
                            if (mt == 0 || mt == 5 || mt == 15 || mt == 133) continue;
                        }
                        diskpartDetails[lp.PartitionNumber] = det;

                        if (layout == null)
                        {
                            NativePartitionRecord np = new NativePartitionRecord();
                            np.PartitionNumber = lp.PartitionNumber;
                            np.Size = lp.Size;
                            np.Offset = det.Offset.HasValue ? det.Offset.Value : 0L;
                            np.GptType = !string.IsNullOrEmpty(det.GptType) ? det.GptType : (lp.IsEsp ? BootConstants.GptEfiGuid : "");
                            np.Guid = "";
                            np.MbrType = det.MbrType;
                            np.IsActive = det.IsActive;
                            rawParts.Add(np);
                        }
                    }
                }
            }

            List<NativeVolumeRecord> diskVolumes = inventory.Volumes
                .Where(delegate(NativeVolumeRecord v) { return v.Extents != null && v.Extents.Length == 1 && v.Extents[0].DiskNumber == diskNum; })
                .ToList();

            List<NormalizedPartition> normalized = new List<NormalizedPartition>();
            List<NativePartitionRecord> sortedParts = rawParts.OrderBy(delegate(NativePartitionRecord p) { return p.PartitionNumber; }).ToList();

            for (int i = 0; i < sortedParts.Count; i++)
            {
                NativePartitionRecord part = sortedParts[i];
                NativeVolumeRecord matchedVol = null;
                for (int v = 0; v < diskVolumes.Count; v++)
                {
                    NativeVolumeRecord cand = diskVolumes[v];
                    NativeVolumeExtent ext = cand.Extents[0];
                    if (part.Offset > 0 && ext.Offset >= 0)
                    {
                        if (ext.Offset == part.Offset) { matchedVol = cand; break; }
                    }
                    else if (cand.PartitionNumber > 0 && cand.PartitionNumber == part.PartitionNumber)
                    {
                        matchedVol = cand;
                        break;
                    }
                }

                string letter = "";
                DiskpartDetailedPartition dpPart;
                if (diskpartDetails.TryGetValue(part.PartitionNumber, out dpPart))
                {
                    if (!dpPart.Offset.HasValue || part.Offset <= 0 || dpPart.Offset.Value == part.Offset)
                    {
                        letter = dpPart.DriveLetter ?? "";
                    }
                }

                if (matchedVol == null && !string.IsNullOrEmpty(letter))
                {
                    try
                    {
                        NativeVolumeRecord mapped = _storage.ReadVolumeForPath(letter + @":\");
                        if (mapped != null && mapped.Extents != null && mapped.Extents.Length == 1 &&
                            mapped.Extents[0].DiskNumber == diskNum &&
                            (mapped.Extents[0].Offset == part.Offset || (mapped.Extents[0].Offset < 0 && mapped.PartitionNumber == part.PartitionNumber)))
                        {
                            matchedVol = mapped;
                        }
                    }
                    catch
                    {
                    }
                }

                if (matchedVol != null && matchedVol.AccessPaths != null)
                {
                    for (int a = 0; a < matchedVol.AccessPaths.Length; a++)
                    {
                        string ap = matchedVol.AccessPaths[a];
                        if (!string.IsNullOrEmpty(ap) && ap.Length == 3 && char.IsLetter(ap[0]) && ap[1] == ':' && ap[2] == '\\')
                        {
                            letter = char.ToUpperInvariant(ap[0]).ToString();
                            break;
                        }
                    }
                }

                string volPath = matchedVol != null ? (matchedVol.VolumePath ?? "") : "";
                List<string> accessPaths = new List<string>();
                if (!string.IsNullOrEmpty(volPath)) accessPaths.Add(volPath);
                if (matchedVol != null && matchedVol.AccessPaths != null)
                {
                    for (int a = 0; a < matchedVol.AccessPaths.Length; a++)
                    {
                        if (!string.IsNullOrEmpty(matchedVol.AccessPaths[a]) && !accessPaths.Contains(matchedVol.AccessPaths[a], StringComparer.OrdinalIgnoreCase))
                            accessPaths.Add(matchedVol.AccessPaths[a]);
                    }
                }
                if (!string.IsNullOrEmpty(letter))
                {
                    string root = letter + @":\";
                    if (!accessPaths.Contains(root, StringComparer.OrdinalIgnoreCase))
                        accessPaths.Add(root);
                }

                string ntName = !string.IsNullOrEmpty(volPath) ? _storage.ResolveDosDeviceTarget(volPath) : "";
                if (string.IsNullOrEmpty(ntName) && !string.IsNullOrEmpty(letter))
                    ntName = _storage.ResolveDosDeviceTarget(letter + ":");

                string fs = matchedVol != null ? (matchedVol.FileSystem ?? "") : "";
                string fsLabel = matchedVol != null ? (matchedVol.FileSystemLabel ?? "") : "";
                if (!string.IsNullOrEmpty(letter) && (string.IsNullOrEmpty(fs) || string.IsNullOrEmpty(fsLabel)))
                {
                    string df;
                    string dl;
                    if (_storage.TryGetDriveFormatAndLabel(letter, out df, out dl))
                    {
                        if (string.IsNullOrEmpty(fs)) fs = df;
                        if (string.IsNullOrEmpty(fsLabel)) fsLabel = dl;
                    }
                }

                NormalizedPartition npOut = new NormalizedPartition();
                npOut.PartitionNumber = part.PartitionNumber;
                npOut.Offset = part.Offset > 0 ? (long?)part.Offset : (dpPart != null ? dpPart.Offset : null);
                npOut.DiskSignature = (layout != null && layout.PartitionStyle == "MBR") ? (uint?)layout.DiskSignature : null;
                npOut.Size = part.Size;
                npOut.DriveLetter = letter;
                npOut.VolumePath = volPath;
                npOut.AccessPaths = accessPaths;
                npOut.NtDevice = ntName;
                npOut.FileSystem = fs;
                npOut.FileSystemLabel = fsLabel;
                npOut.GptType = part.GptType ?? "";
                npOut.Guid = part.Guid ?? "";
                npOut.MbrType = part.MbrType;
                npOut.IsEsp = string.Equals(npOut.GptType, BootConstants.GptEfiGuid, StringComparison.OrdinalIgnoreCase);
                npOut.IsActive = part.IsActive;
                normalized.Add(npOut);
            }

            inventory.Partitions[diskNum] = normalized;
            return normalized;
        }

        public SelfHostLocationInfo GetSelfHostLocationInfo(DiskInventory inventory)
        {
            SelfHostLocationInfo info = new SelfHostLocationInfo();
            string selfPath = _storage.GetSelfPath();
            info.SelfPath = selfPath ?? "";

            if (!string.IsNullOrEmpty(selfPath) &&
                !selfPath.StartsWith(@"\\", StringComparison.Ordinal) &&
                !_storage.IsStagedExecution())
            {
                try
                {
                    string rt = Path.GetPathRoot(selfPath);
                    if (!string.IsNullOrEmpty(rt) && rt.Length >= 2 && char.IsLetter(rt[0]) && rt[1] == ':')
                    {
                        info.DriveLetter = char.ToUpperInvariant(rt[0]).ToString();
                        if (inventory == null) inventory = GetDiskInventory();
                        List<int> nums = GetDiskNumbersForPath(selfPath, inventory);
                        if (nums.Count == 1)
                        {
                            info.DiskNumber = nums[0];
                            DiskRecord disk = inventory.Disks.FirstOrDefault(delegate(DiskRecord d) { return d.Number == info.DiskNumber; });
                            if (disk != null) info.BusType = disk.BusType ?? "";
                        }
                    }
                }
                catch
                {
                }
            }
            return info;
        }

        public Dictionary<int, UsbPnpInfo> GetUsbPnpDiskLookup(IList<DiskRecord> disks)
        {
            Dictionary<int, UsbPnpInfo> map = new Dictionary<int, UsbPnpInfo>();
            if (disks == null) return map;

            Dictionary<string, string> usbContainers = _storage.ReadUsbContainerMap() ?? new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

            for (int i = 0; i < disks.Count; i++)
            {
                DiskRecord disk = disks[i];
                string pnpId = disk.PnpDeviceId ?? "";
                string model = disk.FriendlyName ?? "";
                string cid = disk.ContainerId ?? "";
                if (string.IsNullOrEmpty(cid) && !string.IsNullOrEmpty(pnpId))
                {
                    cid = _storage.ReadDeviceContainerIdFromRegistry(pnpId) ?? "";
                }

                List<string> tokens = new List<string>();
                Match mVen = Regex.Match(pnpId, @"(?i)VEN_([^&\\]+)");
                if (mVen.Success)
                {
                    string vendor = Regex.Replace(mVen.Groups[1].Value, "_+", " ").Trim();
                    if (vendor.Length >= 3 && !Regex.IsMatch(vendor, @"^(?i)(NVMe|ATA|SCSI|MSFT|USB|Disk|Generic|Realtek)$"))
                        tokens.Add(vendor);
                }
                Match mProd = Regex.Match(pnpId, @"(?i)PROD_([^&\\]+)");
                if (mProd.Success)
                {
                    string prod = Regex.Replace(mProd.Groups[1].Value, "_+", " ").Trim();
                    if (prod.Length >= 3 && !Regex.IsMatch(prod, @"^(?i)(USB\s*Flash\s*Drive|Virtual\s*Disk|Disk)$"))
                        tokens.Add(prod);
                }

                bool matchedContainer = !string.IsNullOrEmpty(cid) && usbContainers.ContainsKey(cid);
                UsbPnpInfo info = new UsbPnpInfo();
                info.IsExternalUsb = disk.UsbAncestor ||
                                     matchedContainer ||
                                     Regex.IsMatch(pnpId, @"^(?i)(USBSTOR|USB|USB4|SD|MMC|SBP2)\\") ||
                                     Regex.IsMatch(disk.Path ?? "", @"(?i)USBSTOR|UASP");
                info.IsInternalContainer = string.Equals(cid, BootConstants.BaseInternalContainerGuid, StringComparison.OrdinalIgnoreCase);
                info.IsBridgeModel = BridgeModelRegex.IsMatch(model) || BridgeModelRegex.IsMatch(pnpId);
                info.PnpTokens = tokens.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                map[disk.Number] = info;
            }
            return map;
        }

        public bool TestSiblingPartitionsForWinPE(int diskNumber, IList<NormalizedPartition> parts)
        {
            if (parts == null) return false;
            Regex bootLabelRe = new Regex(@"^(?i)(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|HBCD_PE|ESD-USB|ESD-ISO)$");

            for (int i = 0; i < parts.Count; i++)
            {
                NormalizedPartition p = parts[i];
                if (!string.IsNullOrEmpty(p.FileSystemLabel) && bootLabelRe.IsMatch(p.FileSystemLabel))
                    return true;

                // Raw FAT fast check without mounting
                if (p.Offset.HasValue && p.Offset.Value > 0 && p.Size > 0 &&
                    (string.IsNullOrEmpty(p.DriveLetter) || BootConstants.IsUefiFatFileSystem(p.FileSystem) || string.IsNullOrEmpty(p.FileSystem)))
                {
                    IBootVolumeInspector rawInspector;
                    if (_storage.TryOpenRawFatPartition(diskNumber, p.Offset.Value, p.Size, _signatureVerifier, out rawInspector))
                    {
                        using (rawInspector as IDisposable)
                        {
                            if (!string.IsNullOrEmpty(rawInspector.VolumeLabel) && bootLabelRe.IsMatch(rawInspector.VolumeLabel))
                                return true;
                            if (InspectorHasWinPeMarkers(rawInspector))
                                return true;
                        }
                    }
                }

                List<string> roots = new List<string>();
                if (!string.IsNullOrEmpty(p.DriveLetter) && _storage.PathExists(p.DriveLetter + @":\"))
                {
                    roots.Add(p.DriveLetter + ":");
                    string df;
                    string dl;
                    if (_storage.TryGetDriveFormatAndLabel(p.DriveLetter, out df, out dl) && !string.IsNullOrEmpty(dl) && bootLabelRe.IsMatch(dl))
                    {
                        return true;
                    }
                }
                if (!string.IsNullOrEmpty(p.VolumePath) && _storage.PathExists(p.VolumePath))
                {
                    roots.Add(p.VolumePath.TrimEnd('\\'));
                }

                for (int r = 0; r < roots.Count; r++)
                {
                    string rt = roots[r];
                    if (_storage.PathExists(rt + @"\sources\boot.wim") ||
                        _storage.PathExists(rt + @"\sources\install.wim") ||
                        _storage.PathExists(rt + @"\sources\install.esd") ||
                        _storage.PathExists(rt + @"\ventoy\ventoy.json") ||
                        _storage.PathExists(rt + @"\ventoy.dat") ||
                        _storage.PathExists(rt + @"\EFI\Rufus") ||
                        _storage.PathExists(rt + @"\PhoenixPE.cfg") ||
                        _storage.PathExists(rt + @"\PhoenixPE.ini") ||
                        _storage.PathExists(rt + @"\HBCD_PE.ini") ||
                        (_storage.PathExists(rt + @"\boot\boot.sdi") && _storage.PathExists(rt + @"\sources")) ||
                        (_storage.PathExists(rt + @"\bootmgr.efi") && _storage.PathExists(rt + @"\sources")))
                    {
                        return true;
                    }
                }
            }
            return false;
        }

        private static bool InspectorHasWinPeMarkers(IBootVolumeInspector inspector)
        {
            return inspector.FileExists(@"sources\boot.wim") ||
                   inspector.FileExists(@"sources\install.wim") ||
                   inspector.FileExists(@"sources\install.esd") ||
                   inspector.FileExists(@"ventoy\ventoy.json") ||
                   inspector.FileExists(@"ventoy.dat") ||
                   inspector.DirectoryExists(@"EFI\Ventoy") ||
                   inspector.FileExists(@"grub\grub.cfg") ||
                   inspector.DirectoryExists(@"EFI\Rufus") ||
                   inspector.FileExists(@"PhoenixPE.cfg") ||
                   inspector.FileExists(@"PhoenixPE.ini") ||
                   inspector.FileExists(@"HBCD_PE.ini") ||
                   (inspector.FileExists(@"boot\boot.sdi") && inspector.DirectoryExists(@"sources")) ||
                   (inspector.FileExists(@"bootmgr.efi") && inspector.DirectoryExists(@"sources"));
        }

        public ClassifiedDisksResult GetClassifiedDisks(bool isWinPE, DiskInventory inventory)
        {
            if (inventory == null) inventory = GetDiskInventory();

            ClassifiedDisksResult result = new ClassifiedDisksResult();
            result.UsedFallback = inventory.UsedFallback;

            Dictionary<int, UsbPnpInfo> pnpMap = GetUsbPnpDiskLookup(inventory.Disks);
            List<int> osDisks = new List<int>();
            List<int> systemDisks = new List<int>();
            int selfDiskNum = -1;

            if (!isWinPE)
            {
                string osRoot = _storage.GetSystemDrive().TrimEnd('\\') + @"\";
                osDisks = GetDiskNumbersForPath(osRoot, inventory);

                string sysDev = _storage.ReadSystemPartitionNtDevice();
                if (!string.IsNullOrEmpty(sysDev) && Regex.IsMatch(sysDev, @"^\\Device\\HarddiskVolume\d+$", RegexOptions.IgnoreCase))
                {
                    systemDisks = GetDiskNumbersForPath(sysDev, inventory);
                }

                selfDiskNum = GetSelfHostLocationInfo(inventory).DiskNumber;
            }

            bool anyBootFlag = inventory.Disks.Any(delegate(DiskRecord d) { return d.IsBoot; });
            bool osDiskKnown = isWinPE || osDisks.Count > 0 || anyBootFlag;

            for (int i = 0; i < inventory.Disks.Count; i++)
            {
                DiskRecord disk = inventory.Disks[i];
                int num = disk.Number;
                UsbPnpInfo pnp;
                if (!pnpMap.TryGetValue(num, out pnp)) pnp = new UsbPnpInfo();

                string bus = disk.BusType ?? "";
                bool isVirtual = Regex.IsMatch(bus, @"^(?i)(Virtual|File[\s-]+Backed[\s-]+Virtual|VHDX?)$") ||
                                 Regex.IsMatch(disk.PnpDeviceId ?? "", @"(?i)VEN_MSFT&PROD_VIRTUAL_DISK") ||
                                 Regex.IsMatch(disk.FriendlyName ?? "", @"(?i)^(MSFT|Microsoft)\s+(Virtual\s+Disk|Virtual\s+HD)");

                bool protectedDisk = !isWinPE && (disk.IsBoot || disk.IsSystem || osDisks.Contains(num) || systemDisks.Contains(num));
                bool fixedBus = FixedBuses.Contains(bus);
                bool usbTopology = UsbTopologyBuses.Contains(bus) || pnp.IsExternalUsb;
                bool blocked = !osDiskKnown || protectedDisk || isVirtual;
                bool eligibleForHints = !fixedBus && !pnp.IsInternalContainer;
                bool isUsb = !blocked && (usbTopology || (eligibleForHints && (pnp.IsBridgeModel || disk.IsRemovable)));
                bool isSelfDisk = (num == selfDiskNum && !blocked);

                if (!isUsb && !isWinPE && !blocked && eligibleForHints)
                {
                    List<NormalizedPartition> parts = GetDiskPartitionsNormalized(num, inventory);
                    if (parts.Count > 0 && TestSiblingPartitionsForWinPE(num, parts))
                    {
                        bool hasInstalledOs = false;
                        for (int p = 0; p < parts.Count; p++)
                        {
                            string root = !string.IsNullOrEmpty(parts[p].DriveLetter)
                                ? (parts[p].DriveLetter + @":\")
                                : parts[p].VolumePath;
                            if (!string.IsNullOrEmpty(root) &&
                                _storage.PathExists(root.TrimEnd('\\') + @"\Windows\System32\ntoskrnl.exe"))
                            {
                                hasInstalledOs = true;
                                break;
                            }
                        }
                        if (!hasInstalledOs) isUsb = true;
                    }
                }

                if (isUsb)
                {
                    GetDiskPartitionsNormalized(num, inventory);
                }

                disk.PnpTokens = new List<string>(pnp.PnpTokens);
                disk.IsVirtualDisk = isVirtual;
                disk.IsSelfHostUsb = isUsb && isSelfDisk;

                if (isUsb) result.UsbDisks.Add(disk);
                else result.InternalDisks.Add(disk);
            }

            result.UsedFallback = inventory.UsedFallback;
            return result;
        }

        public T InvokeWithEspMount<T>(int diskNum, int partNum, string existingLetter, Func<string, T> action, T mountFailSentinel)
        {
            string workDrv = "";
            bool tempMounted = false;

            if (!string.IsNullOrEmpty(existingLetter))
            {
                if (existingLetter.Length == 1 && char.IsLetter(existingLetter[0]) && _storage.PathExists(existingLetter + @":\"))
                {
                    workDrv = char.ToUpperInvariant(existingLetter[0]).ToString();
                }
                else
                {
                    return mountFailSentinel;
                }
            }
            else
            {
                HashSet<string> busy = _storage.GetBusyDriveLetters();
                string[] candidates = new string[] { "W", "V", "U", "T", "S", "R", "Q", "P", "O", "N", "M", "Z" };
                string nl = "\r\n";

                for (int i = 0; i < candidates.Length; i++)
                {
                    string l = candidates[i];
                    if (busy.Contains(l) || _storage.PathExists(l + @":\")) continue;

                    string dpScript = "select disk " + diskNum + nl + "select part " + partNum + nl + "assign letter=" + l + nl + "detail partition" + nl + "exit" + nl;
                    ProcessRunResult dpAssign = _processRunner.Run("diskpart.exe", "", dpScript, 30000, null);
                    if (dpAssign.ExitCode != 0) continue;

                    DiskpartDetailedPartition assignment = ParseDiskpartDetailPartition(dpAssign.Lines);
                    bool mountedOk = false;
                    if (string.Equals(assignment.DriveLetter, l, StringComparison.OrdinalIgnoreCase))
                    {
                        for (int w = 0; w < 8; w++)
                        {
                            if (_storage.PathExists(l + @":\")) { mountedOk = true; break; }
                            Thread.Sleep(150);
                        }
                    }

                    if (mountedOk)
                    {
                        workDrv = l;
                        tempMounted = true;
                        break;
                    }
                    else
                    {
                        string dpUndo = "select disk " + diskNum + nl + "select part " + partNum + nl + "remove letter=" + l + nl + "exit" + nl;
                        _processRunner.Run("diskpart.exe", "", dpUndo, 30000, null);
                    }
                }
            }

            if (string.IsNullOrEmpty(workDrv)) return mountFailSentinel;

            try
            {
                return action(workDrv);
            }
            finally
            {
                if (tempMounted)
                {
                    string nl = "\r\n";
                    string dpClean = "select disk " + diskNum + nl + "select part " + partNum + nl + "remove letter=" + workDrv + nl + "exit" + nl;
                    _processRunner.Run("diskpart.exe", "", dpClean, 30000, null);
                }
            }
        }
    }
}
