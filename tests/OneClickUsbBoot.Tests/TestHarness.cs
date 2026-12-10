using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Tests
{
    [AttributeUsage(AttributeTargets.Method, AllowMultiple = false)]
    public sealed class FactAttribute : Attribute
    {
    }

    public sealed class AssertionFailedException : Exception
    {
        public AssertionFailedException(string message) : base(message) { }
    }

    public static class Assert
    {
        public static void True(bool condition, string message)
        {
            if (!condition)
                throw new AssertionFailedException("Assert.True failed: " + message);
        }

        public static void False(bool condition, string message)
        {
            if (condition)
                throw new AssertionFailedException("Assert.False failed: " + message);
        }

        public static void Equal<T>(T expected, T actual, string message)
        {
            if (!EqualityComparer<T>.Default.Equals(expected, actual))
            {
                throw new AssertionFailedException(string.Format(
                    "{0} (expected: '{1}', actual: '{2}')",
                    message,
                    expected != null ? expected.ToString() : "<null>",
                    actual != null ? actual.ToString() : "<null>"));
            }
        }

        public static void NotNull(object value, string message)
        {
            if (value == null)
                throw new AssertionFailedException("Assert.NotNull failed: " + message);
        }

        public static void Null(object value, string message)
        {
            if (value != null)
                throw new AssertionFailedException("Assert.Null failed: " + message);
        }

        public static void Contains(string expectedSubstring, string actualText, string message)
        {
            string hay = actualText ?? "";
            if (hay.IndexOf(expectedSubstring ?? "", StringComparison.OrdinalIgnoreCase) < 0)
            {
                throw new AssertionFailedException(string.Format(
                    "{0} (missing '{1}' in '{2}')", message, expectedSubstring, hay));
            }
        }

        public static void SequenceEqual(byte[] expected, byte[] actual, string message)
        {
            if (expected == null || actual == null || expected.Length != actual.Length)
            {
                throw new AssertionFailedException(string.Format(
                    "{0} (byte length expected={1}, actual={2})",
                    message,
                    expected != null ? expected.Length : -1,
                    actual != null ? actual.Length : -1));
            }
            for (int i = 0; i < expected.Length; i++)
            {
                if (expected[i] != actual[i])
                {
                    throw new AssertionFailedException(string.Format(
                        "{0} (byte mismatch at offset {1}: expected 0x{2:X2}, got 0x{3:X2})",
                        message, i, expected[i], actual[i]));
                }
            }
        }
    }

    public sealed class MockEfiSignatureVerifier : IEfiSignatureVerifier
    {
        public Dictionary<string, string> StatusByPathOrToken { get; private set; }
        public string DefaultStatus { get; set; }
        public int VerifyBytesCalls { get; private set; }
        public int VerifyFileCalls { get; private set; }

        public MockEfiSignatureVerifier(string defaultStatus)
        {
            StatusByPathOrToken = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            DefaultStatus = defaultStatus ?? EfiSignatureStatus.SignedUefiCa;
        }

        public string VerifyFile(string filePath)
        {
            VerifyFileCalls++;
            foreach (KeyValuePair<string, string> kv in StatusByPathOrToken)
            {
                if ((filePath ?? "").IndexOf(kv.Key, StringComparison.OrdinalIgnoreCase) >= 0)
                    return kv.Value;
            }
            return DefaultStatus;
        }

        public string VerifyBytes(byte[] peBytes)
        {
            VerifyBytesCalls++;
            if (peBytes == null || peBytes.Length == 0) return EfiSignatureStatus.Unsigned;
            string ascii = Encoding.ASCII.GetString(peBytes);
            foreach (KeyValuePair<string, string> kv in StatusByPathOrToken)
            {
                if (ascii.IndexOf(kv.Key, StringComparison.OrdinalIgnoreCase) >= 0)
                    return kv.Value;
            }
            return DefaultStatus;
        }
    }

    public sealed class InMemoryVolumeInspector : IBootVolumeInspector
    {
        private readonly string _fileSystem;
        private readonly string _volumeLabel;
        private readonly string _mountedRootPath;
        private readonly Dictionary<string, byte[]> _files;
        private readonly HashSet<string> _directories;
        private readonly Dictionary<string, string> _signatures;
        private readonly string _defaultSignature;

        public InMemoryVolumeInspector(string fileSystem, string volumeLabel, string mountedRootPath, string defaultSignature)
        {
            _fileSystem = fileSystem ?? "FAT32";
            _volumeLabel = volumeLabel ?? "";
            _mountedRootPath = mountedRootPath ?? "";
            _defaultSignature = defaultSignature ?? EfiSignatureStatus.SignedUefiCa;
            _files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            _directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            _signatures = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            _directories.Add("");
        }

        public string SourceTag { get { return "InMemoryMock"; } }
        public string FileSystem { get { return _fileSystem; } }
        public string VolumeLabel { get { return _volumeLabel; } }
        public string MountedRootPath { get { return _mountedRootPath; } }

        public InMemoryVolumeInspector AddFile(string relativePath, string content, string signatureStatus)
        {
            return AddFileBytes(relativePath, Encoding.UTF8.GetBytes(content ?? "fixture"), signatureStatus);
        }

        public InMemoryVolumeInspector AddFileBytes(string relativePath, byte[] bytes, string signatureStatus)
        {
            string norm = Normalize(relativePath);
            _files[norm] = bytes ?? new byte[0];
            if (!string.IsNullOrEmpty(signatureStatus))
                _signatures[norm] = signatureStatus;

            string[] parts = norm.Split(new char[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
            string accum = "";
            for (int i = 0; i < parts.Length - 1; i++)
            {
                accum = accum.Length == 0 ? parts[i] : (accum + "\\" + parts[i]);
                _directories.Add(accum);
            }
            return this;
        }

        public InMemoryVolumeInspector AddDirectory(string relativePath)
        {
            string norm = Normalize(relativePath);
            string[] parts = norm.Split(new char[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
            string accum = "";
            for (int i = 0; i < parts.Length; i++)
            {
                accum = accum.Length == 0 ? parts[i] : (accum + "\\" + parts[i]);
                _directories.Add(accum);
            }
            return this;
        }

        private static string Normalize(string path)
        {
            return (path ?? "").Replace('/', '\\').Trim('\\').Trim();
        }

        public bool FileExists(string relativePath)
        {
            return _files.ContainsKey(Normalize(relativePath));
        }

        public bool DirectoryExists(string relativePath)
        {
            return _directories.Contains(Normalize(relativePath));
        }

        public string[] GetDirectories(string relativePath)
        {
            string parent = Normalize(relativePath);
            string prefix = parent.Length == 0 ? "" : (parent + "\\");
            List<string> result = new List<string>();
            foreach (string d in _directories)
            {
                if (d.Length == 0) continue;
                if (prefix.Length == 0)
                {
                    if (d.IndexOf('\\') < 0) result.Add(d);
                }
                else if (d.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                {
                    string rem = d.Substring(prefix.Length);
                    if (rem.Length > 0 && rem.IndexOf('\\') < 0) result.Add(rem);
                }
            }
            result.Sort(StringComparer.OrdinalIgnoreCase);
            return result.ToArray();
        }

        public string[] GetFiles(string relativePath, string searchPattern)
        {
            string parent = Normalize(relativePath);
            string prefix = parent.Length == 0 ? "" : (parent + "\\");
            Regex pat = RawFatReader.WildcardToRegex(searchPattern);
            List<string> result = new List<string>();
            foreach (string f in _files.Keys)
            {
                string leaf = null;
                if (prefix.Length == 0)
                {
                    if (f.IndexOf('\\') < 0) leaf = f;
                }
                else if (f.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                {
                    string rem = f.Substring(prefix.Length);
                    if (rem.IndexOf('\\') < 0) leaf = rem;
                }

                if (!string.IsNullOrEmpty(leaf) && pat.IsMatch(leaf))
                    result.Add(leaf);
            }
            result.Sort(StringComparer.OrdinalIgnoreCase);
            return result.ToArray();
        }

        public long GetFileLength(string relativePath)
        {
            byte[] data;
            return _files.TryGetValue(Normalize(relativePath), out data) ? data.Length : -1;
        }

        public byte[] ReadFileBytes(string relativePath, int maxBytes)
        {
            byte[] data;
            if (!_files.TryGetValue(Normalize(relativePath), out data)) return null;
            int len = maxBytes > 0 ? Math.Min(maxBytes, data.Length) : data.Length;
            byte[] copy = new byte[len];
            Buffer.BlockCopy(data, 0, copy, 0, len);
            return copy;
        }

        public string GetEfiSignatureStatus(string relativePath)
        {
            string norm = Normalize(relativePath);
            string sig;
            if (_signatures.TryGetValue(norm, out sig)) return sig;
            return _files.ContainsKey(norm) ? _defaultSignature : EfiSignatureStatus.Unknown;
        }
    }

    /// <summary>
    /// Builds spec-compliant binary FAT16 and FAT32 partition images in memory
    /// (supporting BPB & Root Volume ID labels, 8.3 short names, VFAT Long File Names,
    /// nested subdirectories, and fragmented multi-cluster file chains).
    /// </summary>
    public sealed class SyntheticFatBuilder
    {
        private sealed class Node
        {
            public string Name;
            public bool IsDirectory;
            public byte[] Data = new byte[0];
            public int ClusterStep = 1;
            public uint AssignedCluster;
            public Dictionary<string, Node> Children = new Dictionary<string, Node>(StringComparer.OrdinalIgnoreCase);
        }

        private readonly bool _isFat32;
        private string _bpbLabel = "NO NAME";
        private string _rootEntryLabel = "";
        private readonly Node _root = new Node { Name = "", IsDirectory = true };
        private int _shortAliasCounter = 1;

        public SyntheticFatBuilder(bool isFat32)
        {
            _isFat32 = isFat32;
        }

        public SyntheticFatBuilder SetBpbLabel(string label)
        {
            _bpbLabel = label ?? "";
            return this;
        }

        public SyntheticFatBuilder SetRootVolumeLabel(string label)
        {
            _rootEntryLabel = label ?? "";
            return this;
        }

        public SyntheticFatBuilder AddDirectory(string path)
        {
            EnsureDirectoryNode(path);
            return this;
        }

        public SyntheticFatBuilder AddFile(string path, byte[] content, int clusterStep)
        {
            string clean = (path ?? "").Replace('/', '\\').Trim('\\');
            string[] parts = clean.Split(new char[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
            Node cur = _root;
            for (int i = 0; i < parts.Length - 1; i++)
            {
                Node next;
                if (!cur.Children.TryGetValue(parts[i], out next))
                {
                    next = new Node { Name = parts[i], IsDirectory = true };
                    cur.Children[parts[i]] = next;
                }
                cur = next;
            }
            Node fileNode = new Node();
            fileNode.Name = parts[parts.Length - 1];
            fileNode.IsDirectory = false;
            fileNode.Data = content ?? new byte[0];
            fileNode.ClusterStep = Math.Max(1, clusterStep);
            cur.Children[fileNode.Name] = fileNode;
            return this;
        }

        private Node EnsureDirectoryNode(string path)
        {
            string clean = (path ?? "").Replace('/', '\\').Trim('\\');
            string[] parts = clean.Split(new char[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
            Node cur = _root;
            for (int i = 0; i < parts.Length; i++)
            {
                Node next;
                if (!cur.Children.TryGetValue(parts[i], out next))
                {
                    next = new Node { Name = parts[i], IsDirectory = true };
                    cur.Children[parts[i]] = next;
                }
                cur = next;
            }
            return cur;
        }

        public byte[] Build()
        {
            const int bytesPerSector = 512;
            const int sectorsPerCluster = 1;
            const int bytesPerCluster = 512;

            int reservedSectors = _isFat32 ? 32 : 1;
            int numFats = 2;
            int rootEntries = _isFat32 ? 0 : 512;
            int rootDirSectors = ((rootEntries * 32) + 511) / 512;
            int dataClusters = _isFat32 ? 66000 : 4500; // Strictly >= 65525 for FAT32, 4085..65524 for FAT16
            int fatSectors = _isFat32 ? 520 : 20;
            int firstDataSector = reservedSectors + (numFats * fatSectors) + rootDirSectors;
            int totalSectors = firstDataSector + (dataClusters * sectorsPerCluster);

            byte[] image = new byte[totalSectors * bytesPerSector];
            uint[] fat = new uint[dataClusters + 2];
            bool[] usedClusters = new bool[dataClusters + 2];
            fat[0] = _isFat32 ? 0x0FFFFFF8U : 0xFFF8U;
            fat[1] = _isFat32 ? 0x0FFFFFFFU : 0xFFFFU;
            usedClusters[0] = true;
            usedClusters[1] = true;

            uint nextSearch = 2;
            if (_isFat32)
            {
                _root.AssignedCluster = 2;
                usedClusters[2] = true;
                fat[2] = 0x0FFFFFFFU;
                nextSearch = 3;
            }

            // Write BPB
            image[0] = 0xEB;
            image[1] = 0x58;
            image[2] = 0x90;
            WriteAsciiPadded(image, 3, "MSWIN4.1", 8);
            BitConverter.GetBytes((ushort)bytesPerSector).CopyTo(image, 11);
            image[13] = (byte)sectorsPerCluster;
            BitConverter.GetBytes((ushort)reservedSectors).CopyTo(image, 14);
            image[16] = (byte)numFats;
            BitConverter.GetBytes((ushort)rootEntries).CopyTo(image, 17);

            if (_isFat32)
            {
                BitConverter.GetBytes((ushort)0).CopyTo(image, 19);
                image[21] = 0xF8;
                BitConverter.GetBytes((ushort)0).CopyTo(image, 22);
                BitConverter.GetBytes((uint)totalSectors).CopyTo(image, 32);
                BitConverter.GetBytes((uint)fatSectors).CopyTo(image, 36);
                BitConverter.GetBytes((uint)2).CopyTo(image, 44); // RootCluster = 2
                BitConverter.GetBytes((ushort)1).CopyTo(image, 48);
                BitConverter.GetBytes((ushort)6).CopyTo(image, 50);
                image[66] = 0x29;
                BitConverter.GetBytes(0x12345678U).CopyTo(image, 67);
                WriteAsciiPadded(image, 71, _bpbLabel, 11);
                WriteAsciiPadded(image, 82, "FAT32   ", 8);
            }
            else
            {
                if (totalSectors <= 65535)
                    BitConverter.GetBytes((ushort)totalSectors).CopyTo(image, 19);
                else
                    BitConverter.GetBytes((uint)totalSectors).CopyTo(image, 32);
                image[21] = 0xF8;
                BitConverter.GetBytes((ushort)fatSectors).CopyTo(image, 22);
                image[38] = 0x29;
                BitConverter.GetBytes(0x87654321U).CopyTo(image, 39);
                WriteAsciiPadded(image, 43, _bpbLabel, 11);
                WriteAsciiPadded(image, 54, "FAT16   ", 8);
            }
            image[510] = 0x55;
            image[511] = 0xAA;

            // Allocate file & subdirectory clusters recursively
            SerializeDirectoryTree(_root, true, image, fat, usedClusters, ref nextSearch, firstDataSector, reservedSectors + numFats * fatSectors, bytesPerCluster);

            // Serialize FAT tables
            for (int f = 0; f < numFats; f++)
            {
                int fatBase = (reservedSectors + (f * fatSectors)) * bytesPerSector;
                for (int c = 0; c < fat.Length; c++)
                {
                    if (_isFat32)
                    {
                        BitConverter.GetBytes(fat[c] & 0x0FFFFFFFU).CopyTo(image, fatBase + (c * 4));
                    }
                    else
                    {
                        BitConverter.GetBytes((ushort)(fat[c] & 0xFFFFU)).CopyTo(image, fatBase + (c * 2));
                    }
                }
            }

            return image;
        }

        private void SerializeDirectoryTree(
            Node dir,
            bool isRoot,
            byte[] image,
            uint[] fat,
            bool[] used,
            ref uint nextSearch,
            int firstDataSector,
            int rootDirStartSector,
            int bytesPerCluster)
        {
            uint eoc = _isFat32 ? 0x0FFFFFFFU : 0xFFFFU;

            // First allocate clusters for all child files and child directories
            foreach (Node child in dir.Children.Values)
            {
                if (child.IsDirectory)
                {
                    uint c = AllocateSingleCluster(used, fat, ref nextSearch, 1, eoc);
                    child.AssignedCluster = c;
                    SerializeDirectoryTree(child, false, image, fat, used, ref nextSearch, firstDataSector, rootDirStartSector, bytesPerCluster);
                }
                else
                {
                    if (child.Data.Length > 0)
                    {
                        child.AssignedCluster = WriteChainData(child.Data, child.ClusterStep, image, fat, used, ref nextSearch, firstDataSector, bytesPerCluster, eoc);
                    }
                    else
                    {
                        child.AssignedCluster = 0;
                    }
                }
            }

            // Build directory entry bytes for dir
            using (MemoryStream ms = new MemoryStream())
            {
                if (isRoot && !string.IsNullOrEmpty(_rootEntryLabel))
                {
                    byte[] volEntry = new byte[32];
                    WriteAsciiPadded(volEntry, 0, _rootEntryLabel, 11);
                    volEntry[11] = 0x08; // ATTR_VOLUME_ID
                    ms.Write(volEntry, 0, 32);
                }

                if (!isRoot)
                {
                    byte[] dot = new byte[32];
                    WriteAsciiPadded(dot, 0, ".", 11);
                    dot[11] = 0x10;
                    WriteClusterToEntry(dot, dir.AssignedCluster);
                    ms.Write(dot, 0, 32);

                    byte[] dotdot = new byte[32];
                    WriteAsciiPadded(dotdot, 0, "..", 11);
                    dotdot[11] = 0x10;
                    ms.Write(dotdot, 0, 32);
                }

                foreach (Node child in dir.Children.Values)
                {
                    WriteNodeDirectoryEntries(ms, child);
                }

                byte[] dirBytes = ms.ToArray();
                if (isRoot && !_isFat32)
                {
                    Buffer.BlockCopy(dirBytes, 0, image, rootDirStartSector * 512, dirBytes.Length);
                }
                else
                {
                    WriteDataIntoExistingStartCluster(dir.AssignedCluster, dirBytes, image, fat, used, ref nextSearch, firstDataSector, bytesPerCluster, eoc);
                }
            }
        }

        private void WriteNodeDirectoryEntries(MemoryStream ms, Node child)
        {
            byte[] short11 = new byte[11];
            bool needsLfn = !TryFormatPure83(child.Name, short11);
            if (needsLfn)
            {
                string alias = "LFN" + (_shortAliasCounter++).ToString("D4") + "~1";
                WriteAsciiPadded(short11, 0, alias.Substring(0, Math.Min(8, alias.Length)), 8);
                int dotIdx = child.Name.LastIndexOf('.');
                string ext = (dotIdx >= 0 && dotIdx < child.Name.Length - 1) ? child.Name.Substring(dotIdx + 1) : "";
                ext = Regex.Replace(ext.ToUpperInvariant(), @"[^A-Z0-9]", "");
                if (ext.Length > 3) ext = ext.Substring(0, 3);
                WriteAsciiPadded(short11, 8, ext, 3);

                byte checksum = ComputeChecksum(short11);
                int chunkCount = (child.Name.Length + 12) / 13;
                for (int ord = chunkCount; ord >= 1; ord--)
                {
                    byte[] lfn = new byte[32];
                    for (int k = 0; k < 32; k++) lfn[k] = 0xFF;
                    lfn[0] = (byte)(ord | (ord == chunkCount ? 0x40 : 0x00));
                    lfn[11] = 0x0F;
                    lfn[12] = 0x00;
                    lfn[13] = checksum;
                    lfn[26] = 0x00;
                    lfn[27] = 0x00;

                    int charBase = (ord - 1) * 13;
                    int[] slotOffsets = new int[] { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };
                    for (int s = 0; s < 13; s++)
                    {
                        int cIdx = charBase + s;
                        ushort val;
                        if (cIdx < child.Name.Length) val = child.Name[cIdx];
                        else if (cIdx == child.Name.Length) val = 0x0000;
                        else val = 0xFFFF;
                        BitConverter.GetBytes(val).CopyTo(lfn, slotOffsets[s]);
                    }
                    ms.Write(lfn, 0, 32);
                }
            }

            byte[] entry = new byte[32];
            Buffer.BlockCopy(short11, 0, entry, 0, 11);
            entry[11] = child.IsDirectory ? (byte)0x10 : (byte)0x20;
            WriteClusterToEntry(entry, child.AssignedCluster);
            if (!child.IsDirectory)
            {
                BitConverter.GetBytes((uint)child.Data.Length).CopyTo(entry, 28);
            }
            ms.Write(entry, 0, 32);
        }

        private void WriteClusterToEntry(byte[] entry, uint cluster)
        {
            if (_isFat32)
            {
                BitConverter.GetBytes((ushort)((cluster >> 16) & 0xFFFFU)).CopyTo(entry, 20);
            }
            else
            {
                // Intentionally place non-zero EA/OS2 noise at offset 20 in FAT16 to verify RawFatReader masks high word on FAT16!
                BitConverter.GetBytes((ushort)0xCAFE).CopyTo(entry, 20);
            }
            BitConverter.GetBytes((ushort)(cluster & 0xFFFFU)).CopyTo(entry, 26);
        }

        private static bool TryFormatPure83(string name, byte[] out11)
        {
            if (string.IsNullOrEmpty(name) || name.IndexOf(' ') >= 0) return false;
            int firstDot = name.IndexOf('.');
            int lastDot = name.LastIndexOf('.');
            if (firstDot != lastDot) return false;

            string basePart = firstDot >= 0 ? name.Substring(0, firstDot) : name;
            string extPart = firstDot >= 0 ? name.Substring(firstDot + 1) : "";
            if (basePart.Length < 1 || basePart.Length > 8 || extPart.Length > 3) return false;
            if (!string.Equals(name, name.ToUpperInvariant(), StringComparison.Ordinal)) return false;
            if (!Regex.IsMatch(basePart, @"^[A-Z0-9_-]+$")) return false;
            if (extPart.Length > 0 && !Regex.IsMatch(extPart, @"^[A-Z0-9_-]+$")) return false;

            WriteAsciiPadded(out11, 0, basePart, 8);
            WriteAsciiPadded(out11, 8, extPart, 3);
            return true;
        }

        private static byte ComputeChecksum(byte[] short11)
        {
            byte sum = 0;
            for (int i = 0; i < 11; i++)
            {
                sum = (byte)(((sum & 1) != 0 ? 0x80 : 0) + (sum >> 1) + short11[i]);
            }
            return sum;
        }

        private static uint AllocateSingleCluster(bool[] used, uint[] fat, ref uint nextSearch, int step, uint eoc)
        {
            uint candidate = nextSearch;
            for (int tries = 0; tries < used.Length; tries++)
            {
                if (candidate >= 2 && candidate < (uint)used.Length && !used[candidate])
                {
                    used[candidate] = true;
                    fat[candidate] = eoc;
                    nextSearch = candidate + (uint)Math.Max(1, step);
                    if (nextSearch >= (uint)used.Length) nextSearch = 2;
                    return candidate;
                }
                candidate++;
                if (candidate >= (uint)used.Length) candidate = 2;
            }
            throw new InvalidOperationException("Synthetic FAT image ran out of clusters.");
        }

        private static uint WriteChainData(byte[] data, int step, byte[] image, uint[] fat, bool[] used, ref uint nextSearch, int firstDataSector, int bytesPerCluster, uint eoc)
        {
            uint first = AllocateSingleCluster(used, fat, ref nextSearch, step, eoc);
            WriteDataIntoExistingStartCluster(first, data, image, fat, used, ref nextSearch, firstDataSector, bytesPerCluster, eoc, step);
            return first;
        }

        private static void WriteDataIntoExistingStartCluster(uint firstCluster, byte[] data, byte[] image, uint[] fat, bool[] used, ref uint nextSearch, int firstDataSector, int bytesPerCluster, uint eoc, int step = 1)
        {
            int pos = 0;
            uint cur = firstCluster;
            while (true)
            {
                int toCopy = Math.Min(bytesPerCluster, data.Length - pos);
                if (toCopy > 0)
                {
                    int byteOffset = (firstDataSector * 512) + ((int)(cur - 2) * bytesPerCluster);
                    Buffer.BlockCopy(data, pos, image, byteOffset, toCopy);
                    pos += toCopy;
                }
                if (pos >= data.Length)
                {
                    fat[cur] = eoc;
                    break;
                }
                uint next = AllocateSingleCluster(used, fat, ref nextSearch, step, eoc);
                fat[cur] = next;
                cur = next;
            }
        }

        private static void WriteAsciiPadded(byte[] target, int offset, string text, int width)
        {
            string s = text ?? "";
            for (int i = 0; i < width; i++)
            {
                target[offset + i] = i < s.Length ? (byte)s[i] : (byte)' ';
            }
        }
    }

    internal static class TestRunnerProgram
    {
        private static int Main()
        {
            try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }

            Console.WriteLine("=== OneClickUsbBoot.Core Native Unit Test Suite (.NET Framework 4.8) ===");
            Assembly asm = Assembly.GetExecutingAssembly();
            Type[] types = asm.GetTypes()
                .OrderBy(delegate(Type t) { return t.FullName; })
                .ToArray();

            int passed = 0;
            int failed = 0;
            List<string> failures = new List<string>();

            for (int tIdx = 0; tIdx < types.Length; tIdx++)
            {
                Type t = types[tIdx];
                MethodInfo[] methods = t.GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.Static)
                    .Where(delegate(MethodInfo m) { return m.GetCustomAttributes(typeof(FactAttribute), false).Length > 0; })
                    .OrderBy(delegate(MethodInfo m) { return m.Name; })
                    .ToArray();

                if (methods.Length == 0) continue;
                Console.WriteLine();
                Console.WriteLine("[" + t.Name + "]");

                for (int mIdx = 0; mIdx < methods.Length; mIdx++)
                {
                    MethodInfo m = methods[mIdx];
                    object instance = m.IsStatic ? null : Activator.CreateInstance(t);
                    try
                    {
                        m.Invoke(instance, null);
                        passed++;
                        Console.ForegroundColor = ConsoleColor.Green;
                        Console.WriteLine("  [PASS] " + m.Name);
                        Console.ResetColor();
                    }
                    catch (TargetInvocationException tie)
                    {
                        failed++;
                        Exception inner = tie.InnerException ?? tie;
                        string detail = t.Name + "." + m.Name + ": " + inner.Message;
                        failures.Add(detail);
                        Console.ForegroundColor = ConsoleColor.Red;
                        Console.WriteLine("  [FAIL] " + m.Name + " -> " + inner.Message);
                        Console.ResetColor();
                    }
                    catch (Exception ex)
                    {
                        failed++;
                        string detail = t.Name + "." + m.Name + ": " + ex.Message;
                        failures.Add(detail);
                        Console.ForegroundColor = ConsoleColor.Red;
                        Console.WriteLine("  [FAIL] " + m.Name + " -> " + ex.Message);
                        Console.ResetColor();
                    }
                }
            }

            Console.WriteLine();
            Console.WriteLine("========================================================================");
            if (failed > 0)
            {
                Console.ForegroundColor = ConsoleColor.Red;
                Console.WriteLine(string.Format("[TEST FAILED] Passed: {0} | Failed: {1}", passed, failed));
                for (int i = 0; i < failures.Count; i++)
                {
                    Console.WriteLine("  - " + failures[i]);
                }
                Console.ResetColor();
                return 1;
            }

            Console.ForegroundColor = ConsoleColor.Green;
            Console.WriteLine(string.Format("[ALL TESTS PASSED] {0} / {0} unit tests succeeded (0 external DLLs, 0 live mutations).", passed));
            Console.ResetColor();
            return 0;
        }
    }
}
