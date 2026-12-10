using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using OneClickUsbBoot.Core.Models;

namespace OneClickUsbBoot.Core.Native
{
    public interface IRawByteSource : IDisposable
    {
        long Length { get; }
        int Read(long relativeOffset, byte[] destination, int destinationOffset, int count);
    }

    public sealed class MemoryByteSource : IRawByteSource
    {
        private readonly byte[] _data;
        private readonly long _baseOffset;
        private readonly long _length;

        public MemoryByteSource(byte[] data, long baseOffset, long length)
        {
            if (data == null) throw new ArgumentNullException("data");
            if (baseOffset < 0 || baseOffset > data.Length) throw new ArgumentOutOfRangeException("baseOffset");
            _data = data;
            _baseOffset = baseOffset;
            long avail = data.Length - baseOffset;
            _length = (length < 0 || length > avail) ? avail : length;
        }

        public long Length
        {
            get { return _length; }
        }

        public int Read(long relativeOffset, byte[] destination, int destinationOffset, int count)
        {
            if (relativeOffset < 0 || count <= 0 || relativeOffset >= _length) return 0;
            int toCopy = (int)Math.Min((long)count, _length - relativeOffset);
            Buffer.BlockCopy(_data, (int)(_baseOffset + relativeOffset), destination, destinationOffset, toCopy);
            return toCopy;
        }

        public void Dispose()
        {
        }
    }

    public sealed class Win32PhysicalPartitionSource : IRawByteSource
    {
        private const uint GenericRead = 0x80000000U;
        private const int CacheBlockSize = 16384; // Multiple of both 512 and 4096 physical sector sizes
        private const int MaxCachedBlocks = 64;

        private IntPtr _handle;
        private readonly long _partitionOffset;
        private readonly long _partitionLength;
        private readonly Dictionary<long, byte[]> _blockCache;
        private readonly Queue<long> _cacheOrder;

        private Win32PhysicalPartitionSource(IntPtr handle, long partitionOffset, long partitionLength)
        {
            _handle = handle;
            _partitionOffset = partitionOffset;
            _partitionLength = partitionLength;
            _blockCache = new Dictionary<long, byte[]>();
            _cacheOrder = new Queue<long>();
        }

        public static Win32PhysicalPartitionSource TryOpen(int diskNumber, long partitionOffset, long partitionLength)
        {
            if (diskNumber < 0 || partitionOffset < 0 || partitionLength <= 0) return null;
            IntPtr handle = Win32Storage.OpenReadOnlyHandle(@"\\.\PhysicalDrive" + diskNumber, GenericRead);
            if (handle == new IntPtr(-1) || handle == IntPtr.Zero) return null;
            return new Win32PhysicalPartitionSource(handle, partitionOffset, partitionLength);
        }

        public long Length
        {
            get { return _partitionLength; }
        }

        public int Read(long relativeOffset, byte[] destination, int destinationOffset, int count)
        {
            if (_handle == IntPtr.Zero || _handle == new IntPtr(-1)) return 0;
            if (relativeOffset < 0 || count <= 0 || relativeOffset >= _partitionLength) return 0;

            int remaining = (int)Math.Min((long)count, _partitionLength - relativeOffset);
            int totalCopied = 0;
            long absPos = _partitionOffset + relativeOffset;

            while (remaining > 0)
            {
                long blockBase = (absPos / CacheBlockSize) * CacheBlockSize;
                int offsetInBlock = (int)(absPos - blockBase);
                byte[] block = GetOrReadAlignedBlock(blockBase);
                if (block == null || offsetInBlock >= block.Length) break;

                int chunk = Math.Min(remaining, block.Length - offsetInBlock);
                if (chunk <= 0) break;
                Buffer.BlockCopy(block, offsetInBlock, destination, destinationOffset + totalCopied, chunk);
                totalCopied += chunk;
                absPos += chunk;
                remaining -= chunk;
            }

            return totalCopied;
        }

        private byte[] GetOrReadAlignedBlock(long alignedOffset)
        {
            byte[] cached;
            if (_blockCache.TryGetValue(alignedOffset, out cached))
            {
                return cached;
            }

            long moved;
            if (!Win32Storage.SetFilePointerEx(_handle, alignedOffset, out moved, 0))
                return null;

            byte[] buffer = new byte[CacheBlockSize];
            uint bytesRead;
            if (!Win32Storage.ReadFile(_handle, buffer, (uint)CacheBlockSize, out bytesRead, IntPtr.Zero) || bytesRead == 0)
                return null;

            if (bytesRead < CacheBlockSize)
            {
                Array.Resize(ref buffer, (int)bytesRead);
            }

            if (_blockCache.Count >= MaxCachedBlocks)
            {
                long evict = _cacheOrder.Dequeue();
                _blockCache.Remove(evict);
            }
            _blockCache[alignedOffset] = buffer;
            _cacheOrder.Enqueue(alignedOffset);
            return buffer;
        }

        public void Dispose()
        {
            if (_handle != IntPtr.Zero && _handle != new IntPtr(-1))
            {
                Win32Storage.CloseHandle(_handle);
                _handle = IntPtr.Zero;
            }
            _blockCache.Clear();
            _cacheOrder.Clear();
        }
    }

    public sealed class RawFatEntry
    {
        public string Name { get; set; }
        public string ShortName { get; set; }
        public bool IsDirectory { get; set; }
        public uint FirstCluster { get; set; }
        public long Size { get; set; }

        public RawFatEntry()
        {
            Name = "";
            ShortName = "";
        }
    }

    /// <summary>
    /// Zero-write, read-only FAT12/FAT16/FAT32 parser reading BPB, FAT chains,
    /// root/subdirectories (8.3 + VFAT LFN), volume labels, and file bytes directly
    /// from a physical drive partition offset or in-memory image without diskpart mounting.
    /// </summary>
    public sealed class RawFatReader : IBootVolumeInspector, IDisposable
    {
        private const int MaxDirectoryBytes = 4 * 1024 * 1024;
        private const int DefaultMaxFileReadBytes = 32 * 1024 * 1024;

        private readonly IRawByteSource _source;
        private readonly bool _ownsSource;
        private readonly IEfiSignatureVerifier _signatureVerifier;

        private int _bytesPerSector;
        private int _sectorsPerCluster;
        private int _bytesPerCluster;
        private int _reservedSectors;
        private int _numFats;
        private int _rootEntryCount;
        private uint _fatSectors;
        private long _fatByteOffset;
        private long _rootDirByteOffset;
        private int _rootDirByteLength;
        private long _firstDataByteOffset;
        private uint _countOfClusters;
        private uint _fat32RootCluster;
        private string _fatType;
        private string _bpbLabel;
        private string _rootEntryLabel;
        private string _effectiveLabel;

        private byte[] _cachedFatTable;
        private readonly Dictionary<uint, List<RawFatEntry>> _dirCache;

        private RawFatReader(IRawByteSource source, bool ownsSource, IEfiSignatureVerifier signatureVerifier)
        {
            _source = source;
            _ownsSource = ownsSource;
            _signatureVerifier = signatureVerifier ?? new Win32AuthenticodeVerifier();
            _fatType = "";
            _bpbLabel = "";
            _rootEntryLabel = "";
            _effectiveLabel = "";
            _dirCache = new Dictionary<uint, List<RawFatEntry>>();
        }

        public string SourceTag
        {
            get { return "RawFat"; }
        }

        public string FileSystem
        {
            get { return _fatType; }
        }

        public string BpbVolumeLabel
        {
            get { return _bpbLabel; }
        }

        public string RootDirectoryVolumeLabel
        {
            get { return _rootEntryLabel; }
        }

        public string VolumeLabel
        {
            get { return _effectiveLabel; }
        }

        public string MountedRootPath
        {
            get { return ""; }
        }

        public int BytesPerSector
        {
            get { return _bytesPerSector; }
        }

        public int SectorsPerCluster
        {
            get { return _sectorsPerCluster; }
        }

        public uint ClusterCount
        {
            get { return _countOfClusters; }
        }

        public static bool TryOpenPhysicalPartition(int diskNumber, long partitionOffset, long partitionLength, IEfiSignatureVerifier signatureVerifier, out RawFatReader reader)
        {
            reader = null;
            Win32PhysicalPartitionSource src = Win32PhysicalPartitionSource.TryOpen(diskNumber, partitionOffset, partitionLength);
            if (src == null) return false;

            RawFatReader candidate = new RawFatReader(src, true, signatureVerifier);
            if (!candidate.InitializeBpbAndRoot())
            {
                candidate.Dispose();
                return false;
            }

            reader = candidate;
            return true;
        }

        public static bool TryOpenBytes(byte[] imageBytes, long partitionOffset, long partitionLength, IEfiSignatureVerifier signatureVerifier, out RawFatReader reader)
        {
            reader = null;
            if (imageBytes == null || partitionOffset < 0 || partitionOffset >= imageBytes.Length)
                return false;

            MemoryByteSource src = new MemoryByteSource(imageBytes, partitionOffset, partitionLength);
            RawFatReader candidate = new RawFatReader(src, true, signatureVerifier);
            if (!candidate.InitializeBpbAndRoot())
            {
                candidate.Dispose();
                return false;
            }

            reader = candidate;
            return true;
        }

        public static RawFatReader OpenBytes(byte[] fatImageBytes, IEfiSignatureVerifier signatureVerifier)
        {
            RawFatReader reader;
            if (!TryOpenBytes(fatImageBytes, 0, -1, signatureVerifier, out reader))
            {
                throw new InvalidDataException("Invalid FAT12/FAT16/FAT32 boot sector image.");
            }
            return reader;
        }

        private static bool IsPowerOfTwo(int v)
        {
            return v > 0 && (v & (v - 1)) == 0;
        }

        private bool InitializeBpbAndRoot()
        {
            byte[] bpb = new byte[512];
            if (_source.Read(0, bpb, 0, 512) < 512) return false;
            if (bpb[510] != 0x55 || bpb[511] != 0xAA) return false;
            if (bpb[0] != 0xEB && bpb[0] != 0xE9) return false;

            string oem = Encoding.ASCII.GetString(bpb, 3, 8);
            if (oem.StartsWith("NTFS", StringComparison.OrdinalIgnoreCase) ||
                oem.StartsWith("EXFAT", StringComparison.OrdinalIgnoreCase))
                return false;

            _bytesPerSector = BitConverter.ToUInt16(bpb, 11);
            _sectorsPerCluster = bpb[13];
            _reservedSectors = BitConverter.ToUInt16(bpb, 14);
            _numFats = bpb[16];
            _rootEntryCount = BitConverter.ToUInt16(bpb, 17);

            if (!IsPowerOfTwo(_bytesPerSector) || _bytesPerSector < 512 || _bytesPerSector > 4096) return false;
            if (!IsPowerOfTwo(_sectorsPerCluster) || _sectorsPerCluster < 1 || _sectorsPerCluster > 128) return false;
            if (_reservedSectors < 1 || _numFats < 1 || _numFats > 4) return false;

            uint totalSectors16 = BitConverter.ToUInt16(bpb, 19);
            uint fatSize16 = BitConverter.ToUInt16(bpb, 22);
            uint totalSectors32 = BitConverter.ToUInt32(bpb, 32);
            uint totalSectors = totalSectors16 != 0 ? totalSectors16 : totalSectors32;
            uint fatSectors = fatSize16 != 0 ? fatSize16 : BitConverter.ToUInt32(bpb, 36);
            if (totalSectors == 0 || fatSectors == 0) return false;

            uint rootDirSectors = (uint)(((_rootEntryCount * 32) + (_bytesPerSector - 1)) / _bytesPerSector);
            ulong firstDataSector = (ulong)_reservedSectors + ((ulong)_numFats * fatSectors) + rootDirSectors;
            if (firstDataSector >= totalSectors) return false;

            ulong dataSectors = totalSectors - firstDataSector;
            ulong clusterCount = dataSectors / (ulong)_sectorsPerCluster;
            if (clusterCount == 0 || clusterCount > 0x0FFFFFF0UL) return false;

            _fatSectors = fatSectors;
            _countOfClusters = (uint)clusterCount;
            _bytesPerCluster = _bytesPerSector * _sectorsPerCluster;
            _fatByteOffset = (long)_reservedSectors * _bytesPerSector;
            _rootDirByteOffset = ((long)_reservedSectors + ((long)_numFats * _fatSectors)) * _bytesPerSector;
            _rootDirByteLength = (int)(rootDirSectors * (uint)_bytesPerSector);
            _firstDataByteOffset = (long)firstDataSector * _bytesPerSector;

            if (fatSize16 == 0 && _rootEntryCount == 0)
            {
                _fatType = "FAT32";
            }
            else if (_countOfClusters < 4085U)
            {
                _fatType = "FAT12";
            }
            else if (_countOfClusters < 65525U || fatSize16 != 0)
            {
                _fatType = "FAT16";
            }
            else
            {
                _fatType = "FAT32";
            }

            if (_fatType == "FAT32")
            {
                if (_rootEntryCount != 0) return false;
                _fat32RootCluster = BitConverter.ToUInt32(bpb, 44) & 0x0FFFFFFFU;
                if (_fat32RootCluster < 2 || _fat32RootCluster >= _countOfClusters + 2) return false;
                if (bpb[66] == 0x29)
                {
                    _bpbLabel = DecodeFatLabelBytes(bpb, 71, 11);
                }
            }
            else
            {
                if (_rootEntryCount == 0) return false;
                if (bpb[38] == 0x29)
                {
                    _bpbLabel = DecodeFatLabelBytes(bpb, 43, 11);
                }
            }

            // Eagerly parse root directory to capture root volume label entry and verify structural readability
            List<RawFatEntry> rootEntries = GetParsedDirectoryEntries(0);
            if (rootEntries == null) return false;

            if (!string.IsNullOrEmpty(_rootEntryLabel))
            {
                _effectiveLabel = _rootEntryLabel;
            }
            else if (!string.IsNullOrEmpty(_bpbLabel) && !string.Equals(_bpbLabel, "NO NAME", StringComparison.OrdinalIgnoreCase))
            {
                _effectiveLabel = _bpbLabel;
            }
            else
            {
                _effectiveLabel = "";
            }

            return true;
        }

        private static string DecodeFatLabelBytes(byte[] data, int offset, int count)
        {
            if (data == null || offset + count > data.Length) return "";
            byte[] copy = new byte[count];
            Buffer.BlockCopy(data, offset, copy, 0, count);
            if (copy[0] == 0x05) copy[0] = 0xE5;
            int actualLen = count;
            for (int i = 0; i < count; i++)
            {
                if (copy[i] == 0) { actualLen = i; break; }
            }
            if (actualLen <= 0) return "";
            Encoding enc = Win32Firmware.GetSystemOemEncoding();
            return enc.GetString(copy, 0, actualLen).TrimEnd(' ');
        }

        private uint GetNextCluster(uint cluster)
        {
            if (cluster < 2 || cluster >= _countOfClusters + 2) return 0xFFFFFFFFU;

            if (_fatType == "FAT12")
            {
                EnsureSmallFatLoaded();
                int offset = (int)(cluster + (cluster / 2));
                if (_cachedFatTable == null || offset + 2 > _cachedFatTable.Length) return 0xFFFFFFFFU;
                ushort raw = BitConverter.ToUInt16(_cachedFatTable, offset);
                uint val = ((cluster & 1U) != 0) ? (uint)(raw >> 4) : (uint)(raw & 0x0FFF);
                if (val >= 0x0FF8U || val < 2U || val == 0x0FF7U) return 0xFFFFFFFFU;
                return val;
            }
            else if (_fatType == "FAT16")
            {
                EnsureSmallFatLoaded();
                int offset = (int)(cluster * 2U);
                if (_cachedFatTable == null || offset + 2 > _cachedFatTable.Length) return 0xFFFFFFFFU;
                ushort val = BitConverter.ToUInt16(_cachedFatTable, offset);
                if (val >= 0xFFF8U || val < 2U || val == 0xFFF7U) return 0xFFFFFFFFU;
                return val;
            }
            else
            {
                long entryByteOffset = _fatByteOffset + ((long)cluster * 4L);
                byte[] buf = new byte[4];
                if (_source.Read(entryByteOffset, buf, 0, 4) < 4) return 0xFFFFFFFFU;
                uint val = BitConverter.ToUInt32(buf, 0) & 0x0FFFFFFFU;
                if (val >= 0x0FFFFFF8U || val < 2U || val == 0x0FFFFFF7U) return 0xFFFFFFFFU;
                return val;
            }
        }

        private void EnsureSmallFatLoaded()
        {
            if (_cachedFatTable != null) return;
            long fatBytes = (long)_fatSectors * _bytesPerSector;
            if (fatBytes <= 0 || fatBytes > 2 * 1024 * 1024) return;
            byte[] buf = new byte[(int)fatBytes];
            int read = _source.Read(_fatByteOffset, buf, 0, buf.Length);
            if (read > 0)
            {
                if (read < buf.Length) Array.Resize(ref buf, read);
                _cachedFatTable = buf;
            }
        }

        private byte[] ReadClusterChainBytes(uint startCluster, long maxBytes)
        {
            if (startCluster < 2 || startCluster >= _countOfClusters + 2 || maxBytes <= 0)
                return new byte[0];

            using (MemoryStream ms = new MemoryStream())
            {
                HashSet<uint> visited = new HashSet<uint>();
                uint current = startCluster;
                byte[] clusterBuf = new byte[_bytesPerCluster];

                while (current >= 2 && current < _countOfClusters + 2 && ms.Length < maxBytes)
                {
                    if (!visited.Add(current)) break; // Cycle protection

                    long dataOffset = _firstDataByteOffset + ((long)(current - 2) * _bytesPerCluster);
                    int toRead = (int)Math.Min((long)_bytesPerCluster, maxBytes - ms.Length);
                    int read = _source.Read(dataOffset, clusterBuf, 0, toRead);
                    if (read <= 0) break;
                    ms.Write(clusterBuf, 0, read);
                    if (read < toRead) break;

                    current = GetNextCluster(current);
                }

                return ms.ToArray();
            }
        }

        private List<RawFatEntry> GetParsedDirectoryEntries(uint dirKey)
        {
            List<RawFatEntry> cached;
            if (_dirCache.TryGetValue(dirKey, out cached)) return cached;

            byte[] rawDirBytes;
            bool isRoot = (dirKey == 0);
            if (isRoot)
            {
                if (_fatType == "FAT32")
                {
                    rawDirBytes = ReadClusterChainBytes(_fat32RootCluster, MaxDirectoryBytes);
                }
                else
                {
                    rawDirBytes = new byte[_rootDirByteLength];
                    int read = _source.Read(_rootDirByteOffset, rawDirBytes, 0, _rootDirByteLength);
                    if (read <= 0) return null;
                    if (read < rawDirBytes.Length) Array.Resize(ref rawDirBytes, read);
                }
            }
            else
            {
                rawDirBytes = ReadClusterChainBytes(dirKey, MaxDirectoryBytes);
            }

            List<RawFatEntry> list = ParseDirectoryBuffer(rawDirBytes, isRoot);
            _dirCache[dirKey] = list;
            return list;
        }

        private List<RawFatEntry> ParseDirectoryBuffer(byte[] buffer, bool isRoot)
        {
            List<RawFatEntry> entries = new List<RawFatEntry>();
            if (buffer == null || buffer.Length < 32) return entries;

            Encoding oemEnc = Win32Firmware.GetSystemOemEncoding();
            bool isFat32 = (_fatType == "FAT32");

            string[] lfnParts = null;
            byte lfnChecksum = 0;
            int lfnExpectedNext = 0;

            for (int pos = 0; pos + 32 <= buffer.Length; pos += 32)
            {
                byte first = buffer[pos];
                if (first == 0x00) break; // End of directory
                if (first == 0xE5)
                {
                    lfnParts = null;
                    continue;
                }

                byte attr = buffer[pos + 11];
                if (attr == 0x0F)
                {
                    int ord = first & 0x3F;
                    byte chk = buffer[pos + 13];
                    if ((first & 0x40) != 0)
                    {
                        if (ord >= 1 && ord <= 20)
                        {
                            lfnParts = new string[ord];
                            lfnChecksum = chk;
                            lfnExpectedNext = ord;
                        }
                        else
                        {
                            lfnParts = null;
                        }
                    }

                    if (lfnParts != null && ord == lfnExpectedNext && chk == lfnChecksum && ord >= 1)
                    {
                        lfnParts[ord - 1] = ExtractLfnSegment(buffer, pos);
                        lfnExpectedNext = ord - 1;
                    }
                    else
                    {
                        lfnParts = null;
                    }
                    continue;
                }

                // Volume ID attribute
                if ((attr & 0x08) != 0)
                {
                    if (isRoot && (attr & 0x10) == 0 && string.IsNullOrEmpty(_rootEntryLabel))
                    {
                        _rootEntryLabel = DecodeFatLabelBytes(buffer, pos, 11);
                    }
                    lfnParts = null;
                    continue;
                }

                string shortName = DecodeShortName(buffer, pos, oemEnc);
                string fullName = shortName;
                if (lfnParts != null && lfnExpectedNext == 0 && ComputeShortNameChecksum(buffer, pos) == lfnChecksum)
                {
                    StringBuilder sb = new StringBuilder();
                    for (int i = 0; i < lfnParts.Length; i++)
                    {
                        if (lfnParts[i] != null) sb.Append(lfnParts[i]);
                    }
                    string candidateLfn = sb.ToString().TrimEnd(' ', '.');
                    if (!string.IsNullOrEmpty(candidateLfn))
                    {
                        fullName = candidateLfn;
                    }
                }
                lfnParts = null;

                if (string.IsNullOrEmpty(fullName) || fullName == "." || fullName == "..")
                    continue;

                ushort hiCluster = isFat32 ? BitConverter.ToUInt16(buffer, pos + 20) : (ushort)0;
                ushort loCluster = BitConverter.ToUInt16(buffer, pos + 26);
                uint startCluster = ((uint)hiCluster << 16) | loCluster;
                uint size = BitConverter.ToUInt32(buffer, pos + 28);

                RawFatEntry item = new RawFatEntry();
                item.Name = fullName;
                item.ShortName = shortName;
                item.IsDirectory = (attr & 0x10) != 0;
                item.FirstCluster = startCluster;
                item.Size = size;
                entries.Add(item);
            }

            return entries;
        }

        private static byte ComputeShortNameChecksum(byte[] buffer, int pos)
        {
            byte sum = 0;
            for (int i = 0; i < 11; i++)
            {
                sum = (byte)(((sum & 1) != 0 ? 0x80 : 0) + (sum >> 1) + buffer[pos + i]);
            }
            return sum;
        }

        private static string DecodeShortName(byte[] buffer, int pos, Encoding oemEnc)
        {
            byte[] baseBytes = new byte[8];
            Buffer.BlockCopy(buffer, pos, baseBytes, 0, 8);
            if (baseBytes[0] == 0x05) baseBytes[0] = 0xE5;

            byte[] extBytes = new byte[3];
            Buffer.BlockCopy(buffer, pos + 8, extBytes, 0, 3);

            string basePart = oemEnc.GetString(baseBytes).TrimEnd(' ');
            string extPart = oemEnc.GetString(extBytes).TrimEnd(' ');

            byte ntRes = buffer[pos + 12];
            if ((ntRes & 0x08) != 0) basePart = basePart.ToLowerInvariant();
            if ((ntRes & 0x10) != 0) extPart = extPart.ToLowerInvariant();

            return extPart.Length > 0 ? (basePart + "." + extPart) : basePart;
        }

        private static string ExtractLfnSegment(byte[] buffer, int pos)
        {
            int[] offsets = new int[] { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };
            StringBuilder sb = new StringBuilder(13);
            for (int i = 0; i < offsets.Length; i++)
            {
                ushort ch = BitConverter.ToUInt16(buffer, pos + offsets[i]);
                if (ch == 0x0000 || ch == 0xFFFF) break;
                sb.Append((char)ch);
            }
            return sb.ToString();
        }

        private RawFatEntry ResolveEntry(string relativePath)
        {
            if (string.IsNullOrWhiteSpace(relativePath)) return null;
            string clean = relativePath.Replace('/', '\\').Trim('\\').Trim();
            if (string.IsNullOrEmpty(clean))
            {
                RawFatEntry rootNode = new RawFatEntry();
                rootNode.Name = "";
                rootNode.IsDirectory = true;
                rootNode.FirstCluster = 0;
                return rootNode;
            }

            string[] segments = clean.Split(new char[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
            uint currentDirKey = 0;

            for (int i = 0; i < segments.Length; i++)
            {
                string seg = segments[i];
                List<RawFatEntry> entries = GetParsedDirectoryEntries(currentDirKey);
                if (entries == null) return null;

                RawFatEntry matched = null;
                for (int j = 0; j < entries.Count; j++)
                {
                    RawFatEntry e = entries[j];
                    if (string.Equals(e.Name, seg, StringComparison.OrdinalIgnoreCase) ||
                        (!string.IsNullOrEmpty(e.ShortName) && string.Equals(e.ShortName, seg, StringComparison.OrdinalIgnoreCase)))
                    {
                        matched = e;
                        break;
                    }
                }

                if (matched == null) return null;
                if (i == segments.Length - 1) return matched;
                if (!matched.IsDirectory || matched.FirstCluster < 2) return null;
                currentDirKey = matched.FirstCluster;
            }

            return null;
        }

        private List<RawFatEntry> GetDirectoryChildren(string relativeDirPath)
        {
            string clean = (relativeDirPath ?? "").Replace('/', '\\').Trim('\\').Trim();
            if (string.IsNullOrEmpty(clean))
            {
                return GetParsedDirectoryEntries(0) ?? new List<RawFatEntry>();
            }

            RawFatEntry dir = ResolveEntry(clean);
            if (dir == null || !dir.IsDirectory) return new List<RawFatEntry>();
            if (dir.FirstCluster < 2) return new List<RawFatEntry>();
            return GetParsedDirectoryEntries(dir.FirstCluster) ?? new List<RawFatEntry>();
        }

        public bool FileExists(string relativePath)
        {
            RawFatEntry entry = ResolveEntry(relativePath);
            return entry != null && !entry.IsDirectory;
        }

        public bool DirectoryExists(string relativePath)
        {
            string clean = (relativePath ?? "").Replace('/', '\\').Trim('\\').Trim();
            if (string.IsNullOrEmpty(clean)) return true;
            RawFatEntry entry = ResolveEntry(clean);
            return entry != null && entry.IsDirectory;
        }

        public string[] GetDirectories(string relativePath)
        {
            List<RawFatEntry> children = GetDirectoryChildren(relativePath);
            List<string> dirs = new List<string>();
            for (int i = 0; i < children.Count; i++)
            {
                if (children[i].IsDirectory)
                {
                    dirs.Add(children[i].Name);
                }
            }
            return dirs.ToArray();
        }

        public string[] GetFiles(string relativePath, string searchPattern)
        {
            List<RawFatEntry> children = GetDirectoryChildren(relativePath);
            Regex patternRegex = WildcardToRegex(searchPattern);
            List<string> files = new List<string>();
            for (int i = 0; i < children.Count; i++)
            {
                if (!children[i].IsDirectory && patternRegex.IsMatch(children[i].Name))
                {
                    files.Add(children[i].Name);
                }
            }
            return files.ToArray();
        }

        public long GetFileLength(string relativePath)
        {
            RawFatEntry entry = ResolveEntry(relativePath);
            if (entry == null || entry.IsDirectory) return -1;
            return entry.Size;
        }

        public byte[] ReadFileBytes(string relativePath, int maxBytes)
        {
            if (maxBytes <= 0) maxBytes = DefaultMaxFileReadBytes;
            RawFatEntry entry = ResolveEntry(relativePath);
            if (entry == null || entry.IsDirectory) return null;
            if (entry.Size == 0 || entry.FirstCluster < 2) return new byte[0];

            long toRead = Math.Min(entry.Size, (long)maxBytes);
            return ReadClusterChainBytes(entry.FirstCluster, toRead);
        }

        public string GetEfiSignatureStatus(string relativePath)
        {
            byte[] bytes = ReadFileBytes(relativePath, DefaultMaxFileReadBytes);
            if (bytes == null) return EfiSignatureStatus.Unknown;
            return _signatureVerifier.VerifyBytes(bytes);
        }

        public static Regex WildcardToRegex(string pattern)
        {
            if (string.IsNullOrEmpty(pattern) || pattern == "*" || pattern == "*.*")
            {
                return new Regex("^.*$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
            }
            string escaped = Regex.Escape(pattern).Replace(@"\*", ".*").Replace(@"\?", ".");
            return new Regex("^" + escaped + "$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        }

        public void Dispose()
        {
            if (_ownsSource && _source != null)
            {
                _source.Dispose();
            }
        }
    }

    public sealed class DirectoryVolumeInspector : IBootVolumeInspector
    {
        private readonly string _rootPath;
        private readonly string _fileSystem;
        private readonly string _volumeLabel;
        private readonly IEfiSignatureVerifier _signatureVerifier;

        public DirectoryVolumeInspector(string rootPath, string fileSystem, string volumeLabel, IEfiSignatureVerifier signatureVerifier)
        {
            _rootPath = (rootPath ?? "").TrimEnd('\\');
            _fileSystem = fileSystem ?? "";
            _volumeLabel = volumeLabel ?? "";
            _signatureVerifier = signatureVerifier ?? new Win32AuthenticodeVerifier();
        }

        public string SourceTag
        {
            get { return "MountedFs"; }
        }

        public string FileSystem
        {
            get { return _fileSystem; }
        }

        public string VolumeLabel
        {
            get { return _volumeLabel; }
        }

        public string MountedRootPath
        {
            get { return string.IsNullOrEmpty(_rootPath) ? "" : (_rootPath + "\\"); }
        }

        private string CombineFull(string relativePath)
        {
            string rel = (relativePath ?? "").Replace('/', '\\').TrimStart('\\');
            if (string.IsNullOrEmpty(rel)) return _rootPath + "\\";
            return _rootPath + "\\" + rel;
        }

        public bool FileExists(string relativePath)
        {
            if (string.IsNullOrEmpty(_rootPath) || string.IsNullOrWhiteSpace(relativePath)) return false;
            try { return File.Exists(CombineFull(relativePath)); }
            catch { return false; }
        }

        public bool DirectoryExists(string relativePath)
        {
            if (string.IsNullOrEmpty(_rootPath)) return false;
            try { return Directory.Exists(CombineFull(relativePath)); }
            catch { return false; }
        }

        public string[] GetDirectories(string relativePath)
        {
            if (string.IsNullOrEmpty(_rootPath)) return new string[0];
            try
            {
                string full = CombineFull(relativePath);
                if (!Directory.Exists(full)) return new string[0];
                string[] raw = Directory.GetDirectories(full);
                string[] names = new string[raw.Length];
                for (int i = 0; i < raw.Length; i++)
                {
                    names[i] = Path.GetFileName(raw[i]);
                }
                Array.Sort(names, StringComparer.OrdinalIgnoreCase);
                return names;
            }
            catch
            {
                return new string[0];
            }
        }

        public string[] GetFiles(string relativePath, string searchPattern)
        {
            if (string.IsNullOrEmpty(_rootPath)) return new string[0];
            try
            {
                string full = CombineFull(relativePath);
                if (!Directory.Exists(full)) return new string[0];
                string pat = string.IsNullOrEmpty(searchPattern) ? "*" : searchPattern;
                string[] raw = Directory.GetFiles(full, pat);
                string[] names = new string[raw.Length];
                for (int i = 0; i < raw.Length; i++)
                {
                    names[i] = Path.GetFileName(raw[i]);
                }
                Array.Sort(names, StringComparer.OrdinalIgnoreCase);
                return names;
            }
            catch
            {
                return new string[0];
            }
        }

        public long GetFileLength(string relativePath)
        {
            if (string.IsNullOrEmpty(_rootPath) || string.IsNullOrWhiteSpace(relativePath)) return -1;
            try
            {
                FileInfo fi = new FileInfo(CombineFull(relativePath));
                return fi.Exists ? fi.Length : -1;
            }
            catch
            {
                return -1;
            }
        }

        public byte[] ReadFileBytes(string relativePath, int maxBytes)
        {
            if (string.IsNullOrEmpty(_rootPath) || string.IsNullOrWhiteSpace(relativePath)) return null;
            try
            {
                string full = CombineFull(relativePath);
                if (!File.Exists(full)) return null;
                using (FileStream fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    int len = (int)Math.Min(fs.Length, (long)(maxBytes > 0 ? maxBytes : 32 * 1024 * 1024));
                    byte[] buf = new byte[len];
                    int read = fs.Read(buf, 0, len);
                    if (read < len) Array.Resize(ref buf, read);
                    return buf;
                }
            }
            catch
            {
                return null;
            }
        }

        public string GetEfiSignatureStatus(string relativePath)
        {
            if (string.IsNullOrEmpty(_rootPath) || string.IsNullOrWhiteSpace(relativePath))
                return EfiSignatureStatus.Unknown;
            return _signatureVerifier.VerifyFile(CombineFull(relativePath));
        }
    }
}
