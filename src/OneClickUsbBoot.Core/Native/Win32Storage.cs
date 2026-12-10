using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using OneClickUsbBoot.Core.Models;

namespace OneClickUsbBoot.Core.Native
{
    public static class Win32Storage
    {
        private static readonly IntPtr InvalidHandle = new IntPtr(-1);
        private const uint GenericRead = 0x80000000;
        private const uint FileShareAll = 7;
        private const uint OpenExisting = 3;

        private const uint StorageGetDeviceNumber = 0x002d1080;
        private const uint StorageQueryProperty = 0x002d1400;
        private const uint DiskGetGeometryEx = 0x000700a0;
        private const uint DiskGetAttributes = 0x000700f0;
        private const uint DiskIsWritable = 0x00070024;
        private const uint DiskGetLayoutEx = 0x00070050;
        private const uint VolumeGetDiskExtents = 0x00560000;

        private const int ErrorNoMoreItems = 259;
        private const int ErrorInsufficientBuffer = 122;
        private const int ErrorMoreData = 234;

        private static readonly string[] BusTypeNames = new string[]
        {
            "Unknown", "SCSI", "ATAPI", "ATA", "1394", "SSA", "Fibre", "USB",
            "RAID", "iSCSI", "SAS", "SATA", "SD", "MMC", "Virtual",
            "File Backed Virtual", "Spaces", "NVMe", "SCM", "UFS", "NVMe-oF"
        };

        [StructLayout(LayoutKind.Sequential)]
        private struct DeviceInterfaceData
        {
            public int Size;
            public Guid ClassGuid;
            public uint Flags;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DeviceInfoData
        {
            public int Size;
            public Guid ClassGuid;
            public uint DevInst;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DevPropKey
        {
            public Guid FormatId;
            public uint PropertyId;

            public DevPropKey(string format, uint property)
            {
                FormatId = new Guid(format);
                PropertyId = property;
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NetResource
        {
            public uint Scope;
            public uint Type;
            public uint DisplayType;
            public uint Usage;
            public IntPtr LocalName;
            public IntPtr RemoteName;
            public IntPtr Comment;
            public IntPtr Provider;
        }

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr SetupDiGetClassDevsW(ref Guid classGuid, string enumerator, IntPtr parent, uint flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr device, ref Guid classGuid, uint index, ref DeviceInterfaceData data);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref DeviceInterfaceData data, IntPtr detail, int size, out int needed, IntPtr device);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref DeviceInterfaceData data, IntPtr detail, int size, out int needed, ref DeviceInfoData device);

        [DllImport("setupapi.dll")]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern uint CM_Get_Device_IDW(uint node, StringBuilder id, uint capacity, uint flags);

        [DllImport("cfgmgr32.dll")]
        private static extern uint CM_Get_Parent(out uint parent, uint node, uint flags);

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        private static extern uint CM_Get_DevNode_PropertyW(uint node, ref DevPropKey key, out uint type, [Out] byte[] data, ref uint size, uint flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern IntPtr CreateFileW(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        internal static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        internal static extern bool SetFilePointerEx(IntPtr handle, long distanceToMove, out long newFilePointer, uint moveMethod);

        [DllImport("kernel32.dll", SetLastError = true)]
        internal static extern bool ReadFile(IntPtr handle, [Out] byte[] buffer, uint numberOfBytesToRead, out uint numberOfBytesRead, IntPtr overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(IntPtr handle, uint code, byte[] source, int sourceSize, [Out] byte[] target, int targetSize, out int returned, IntPtr overlapped);

        [DllImport("kernel32.dll")]
        private static extern ulong GetTickCount64();

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr FindFirstVolumeW(StringBuilder volume, int capacity);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool FindNextVolumeW(IntPtr search, StringBuilder volume, int capacity);

        [DllImport("kernel32.dll")]
        private static extern bool FindVolumeClose(IntPtr search);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetVolumePathNamesForVolumeNameW(string volume, [Out] char[] paths, int capacity, out int needed);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetVolumePathNameW(string path, StringBuilder root, int capacity);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetVolumeNameForVolumeMountPointW(string root, StringBuilder volume, int capacity);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetVolumeInformationW(string root, StringBuilder label, int labelSize, IntPtr serial, IntPtr componentLength, IntPtr flags, StringBuilder fs, int fsSize);

        [DllImport("kernel32.dll")]
        public static extern uint GetLogicalDrives();

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint QueryDosDeviceW(string deviceName, StringBuilder targetPath, uint ucchMax);

        [DllImport("kernel32.dll")]
        private static extern bool SetThreadErrorMode(uint mode, out uint oldMode);

        [DllImport("mpr.dll", ExactSpelling = true)]
        private static extern uint WNetOpenEnumW(uint scope, uint type, uint usage, IntPtr resource, out IntPtr handle);

        [DllImport("mpr.dll", ExactSpelling = true)]
        private static extern uint WNetEnumResourceW(IntPtr handle, ref uint count, IntPtr buffer, ref uint size);

        [DllImport("mpr.dll")]
        private static extern uint WNetCloseEnum(IntPtr handle);

        internal static IntPtr OpenReadOnlyHandle(string path, uint access)
        {
            return CreateFileW(path, access, FileShareAll, IntPtr.Zero, OpenExisting, 0, IntPtr.Zero);
        }

        public static string ResolveDosDeviceTarget(string dosDeviceName)
        {
            if (string.IsNullOrWhiteSpace(dosDeviceName)) return "";
            try
            {
                string clean = dosDeviceName.Trim().TrimEnd('\\');
                if (clean.StartsWith(@"\\?\", StringComparison.Ordinal))
                {
                    clean = clean.Substring(4);
                }
                int[] capacities = new int[] { 512, 2048 };
                for (int i = 0; i < capacities.Length; i++)
                {
                    int cap = capacities[i];
                    StringBuilder sb = new StringBuilder(cap);
                    uint rc = QueryDosDeviceW(clean, sb, (uint)cap);
                    if (rc > 0)
                    {
                        string val = sb.ToString().Trim('\0').Trim();
                        int nullIdx = val.IndexOfAny(new char[] { '\0', '\r', '\n' });
                        if (nullIdx > 0) val = val.Substring(0, nullIdx);
                        return val;
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        public static string[] ReadNetworkDriveLetters()
        {
            List<string> letters = new List<string>();
            int entrySize = Marshal.SizeOf(typeof(NetResource));
            uint[] scopes = new uint[] { 1, 3 };
            for (int s = 0; s < scopes.Length; s++)
            {
                IntPtr handle;
                if (WNetOpenEnumW(scopes[s], 1, 0, IntPtr.Zero, out handle) != 0) continue;
                IntPtr buffer = IntPtr.Zero;
                try
                {
                    uint capacity = 16384;
                    buffer = Marshal.AllocHGlobal((int)capacity);
                    while (true)
                    {
                        uint count = uint.MaxValue;
                        uint size = capacity;
                        uint result = WNetEnumResourceW(handle, ref count, buffer, ref size);
                        if (result == ErrorMoreData && size > capacity && size <= 1048576)
                        {
                            buffer = Marshal.ReAllocHGlobal(buffer, (IntPtr)(int)size);
                            capacity = size;
                            continue;
                        }
                        if (result != 0 || count == 0 || count > capacity / (uint)entrySize) break;
                        for (int index = 0; index < (int)count; index++)
                        {
                            NetResource entry = (NetResource)Marshal.PtrToStructure(IntPtr.Add(buffer, index * entrySize), typeof(NetResource));
                            string localName = Marshal.PtrToStringUni(entry.LocalName);
                            if (!string.IsNullOrEmpty(localName)) letters.Add(localName);
                        }
                    }
                }
                finally
                {
                    if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer);
                    WNetCloseEnum(handle);
                }
            }
            return letters.ToArray();
        }

        private static byte[] QueryIoctl(IntPtr handle, uint code, byte[] source, int size, bool retry, out int error)
        {
            while (true)
            {
                byte[] data = new byte[size];
                int returned;
                if (DeviceIoControl(handle, code, source, source == null ? 0 : source.Length, data, size, out returned, IntPtr.Zero))
                {
                    error = 0;
                    if (returned < 0 || returned > size) return null;
                    Array.Resize(ref data, returned);
                    return data;
                }
                error = Marshal.GetLastWin32Error();
                if (!retry || size >= 1024 * 1024 || (error != ErrorInsufficientBuffer && error != ErrorMoreData)) return null;
                size *= 2;
            }
        }

        private static string ReadGuid(byte[] data, int offset)
        {
            byte[] guid = new byte[16];
            Array.Copy(data, offset, guid, 0, 16);
            return new Guid(guid).ToString("B");
        }

        private static string DescriptorString(byte[] descriptor, int fieldOffset)
        {
            int offset = BitConverter.ToInt32(descriptor, fieldOffset);
            if (offset < 36 || offset >= descriptor.Length) return "";
            int end = Array.IndexOf(descriptor, (byte)0, offset);
            return end < 0 ? "" : Encoding.ASCII.GetString(descriptor, offset, end - offset).Trim();
        }

        private static string ReadDeviceId(uint node)
        {
            StringBuilder id = new StringBuilder(512);
            return CM_Get_Device_IDW(node, id, (uint)id.Capacity, 0) == 0 ? id.ToString() : "";
        }

        private static byte[] ReadDeviceProperty(uint node, DevPropKey key, uint expectedType, int capacity)
        {
            byte[] data = new byte[capacity];
            uint size = (uint)capacity;
            uint type;
            if (CM_Get_DevNode_PropertyW(node, ref key, out type, data, ref size, 0) != 0 || type != expectedType || size > (uint)capacity)
                return null;
            Array.Resize(ref data, (int)size);
            return data;
        }

        public static string ClassifyArrival(long arrivalFileTime, long bootFileTime, long nowFileTime)
        {
            if (arrivalFileTime <= 0 || bootFileTime <= 0 || bootFileTime > nowFileTime || arrivalFileTime > nowFileTime)
                return "Unknown";
            return (arrivalFileTime - bootFileTime) <= (45L * TimeSpan.TicksPerSecond) ? "AtBoot" : "AfterBoot";
        }

        private static void PopulatePnpMetadata(NativeDiskRecord disk, uint node, long bootFileTime, long nowFileTime)
        {
            disk.PnpDeviceId = ReadDeviceId(node);
            byte[] container = ReadDeviceProperty(node, new DevPropKey("8c7ed206-3f8a-4827-b3ab-ae9e1faefc6c", 2), 13, 16);
            if (container != null && container.Length == 16)
                disk.ContainerId = ReadGuid(container, 0);

            byte[] arrival = ReadDeviceProperty(node, new DevPropKey("83da6326-97a6-4088-9453-a1923f573b29", 102), 16, 8);
            if (arrival != null && arrival.Length == 8)
                disk.ArrivalState = ClassifyArrival(BitConverter.ToInt64(arrival, 0), bootFileTime, nowFileTime);

            uint parent = node;
            for (int i = 0; i < 64; i++)
            {
                string id = i == 0 ? disk.PnpDeviceId : ReadDeviceId(parent);
                if (id.StartsWith(@"USB\", StringComparison.OrdinalIgnoreCase) ||
                    id.StartsWith(@"USBSTOR\", StringComparison.OrdinalIgnoreCase) ||
                    id.StartsWith(@"USB4\", StringComparison.OrdinalIgnoreCase))
                {
                    disk.UsbAncestor = true;
                    break;
                }
                if (CM_Get_Parent(out parent, parent, 0) != 0) break;
            }
        }

        private static NativeDiskRecord ReadDiskRecord(string path)
        {
            NativeDiskRecord disk = new NativeDiskRecord();
            disk.Path = path;
            IntPtr handle = OpenReadOnlyHandle(path, 0);
            if (handle == InvalidHandle)
            {
                disk.NeedsFallback = true;
                return disk;
            }
            try
            {
                int error;
                byte[] number = QueryIoctl(handle, StorageGetDeviceNumber, null, 12, false, out error);
                if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
                    disk.Number = BitConverter.ToInt32(number, 4);

                byte[] descriptor = QueryIoctl(handle, StorageQueryProperty, new byte[12], 1024, true, out error);
                if (descriptor != null && descriptor.Length >= 36)
                {
                    int bus = BitConverter.ToInt32(descriptor, 28);
                    if (bus >= 0 && bus < BusTypeNames.Length)
                        disk.BusType = BusTypeNames[bus];
                    disk.IsRemovable = descriptor[10] != 0;
                    disk.FriendlyName = (DescriptorString(descriptor, 12) + " " + DescriptorString(descriptor, 16)).Trim();
                }

                byte[] geometry = QueryIoctl(handle, DiskGetGeometryEx, null, 256, false, out error);
                bool noMedia = (error == 21 || error == 1112);
                if (geometry != null && geometry.Length >= 32)
                {
                    disk.LogicalSectorSize = BitConverter.ToInt32(geometry, 20);
                    disk.Size = BitConverter.ToInt64(geometry, 24);
                }

                byte[] attributes = QueryIoctl(handle, DiskGetAttributes, null, 16, false, out error);
                if (attributes != null && attributes.Length >= 16)
                {
                    long flags = BitConverter.ToInt64(attributes, 8);
                    disk.IsOnline = (flags & 1L) == 0;
                    disk.IsReadOnly = (flags & 2L) != 0;
                }

                QueryIoctl(handle, DiskIsWritable, null, 0, false, out error);
                disk.IsReadOnly |= (error == 19);
                disk.NeedsFallback = disk.Number < 0 || (disk.IsOnline && !noMedia && (disk.Size <= 0 || disk.BusType == "Unknown"));
                return disk;
            }
            finally
            {
                CloseHandle(handle);
            }
        }

        public static NativeDiskRecord[] ReadDisks()
        {
            Guid diskClass = new Guid("53f56307-b6bf-11d0-94f2-00a0c91efb8b");
            List<NativeDiskRecord> disks = new List<NativeDiskRecord>();
            DateTime now = DateTime.UtcNow;
            long bootFileTime = now.AddMilliseconds(-(double)GetTickCount64()).ToFileTimeUtc();
            IntPtr set = SetupDiGetClassDevsW(ref diskClass, null, IntPtr.Zero, 0x12);
            if (set == InvalidHandle) throw new Win32Exception();
            try
            {
                for (uint index = 0; ; index++)
                {
                    DeviceInterfaceData iface = new DeviceInterfaceData();
                    iface.Size = Marshal.SizeOf(typeof(DeviceInterfaceData));
                    if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref diskClass, index, ref iface))
                    {
                        if (Marshal.GetLastWin32Error() == ErrorNoMoreItems) break;
                        throw new Win32Exception();
                    }

                    int needed;
                    SetupDiGetDeviceInterfaceDetailW(set, ref iface, IntPtr.Zero, 0, out needed, IntPtr.Zero);
                    if (needed < 8 || needed > 65536)
                    {
                        NativeDiskRecord fb = new NativeDiskRecord();
                        fb.NeedsFallback = true;
                        disks.Add(fb);
                        continue;
                    }

                    IntPtr detail = Marshal.AllocHGlobal(needed);
                    try
                    {
                        Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
                        DeviceInfoData info = new DeviceInfoData();
                        info.Size = Marshal.SizeOf(typeof(DeviceInfoData));
                        if (SetupDiGetDeviceInterfaceDetailW(set, ref iface, detail, needed, out needed, ref info))
                        {
                            NativeDiskRecord disk = ReadDiskRecord(Marshal.PtrToStringUni(IntPtr.Add(detail, 4)));
                            PopulatePnpMetadata(disk, info.DevInst, bootFileTime, DateTime.UtcNow.ToFileTimeUtc());
                            disks.Add(disk);
                        }
                        else
                        {
                            NativeDiskRecord fb = new NativeDiskRecord();
                            fb.NeedsFallback = true;
                            disks.Add(fb);
                        }
                    }
                    finally
                    {
                        Marshal.FreeHGlobal(detail);
                    }
                }
                return disks.ToArray();
            }
            finally
            {
                SetupDiDestroyDeviceInfoList(set);
            }
        }

        public static NativeDiskRecord ReadDiskByNumber(int diskNumber)
        {
            if (diskNumber < 0) return null;
            NativeDiskRecord disk = ReadDiskRecord(@"\\.\PhysicalDrive" + diskNumber);
            return disk.Number == diskNumber ? disk : null;
        }

        public static NativeDiskLayout ReadLayout(int diskNumber)
        {
            if (diskNumber < 0) return null;
            string path = @"\\.\PhysicalDrive" + diskNumber;
            IntPtr handle = OpenReadOnlyHandle(path, GenericRead);
            if (handle == InvalidHandle) handle = OpenReadOnlyHandle(path, 0);
            if (handle == InvalidHandle) return null;
            try
            {
                int error;
                byte[] data = QueryIoctl(handle, DiskGetLayoutEx, null, 4096, true, out error);
                return DecodeLayout(data);
            }
            finally
            {
                CloseHandle(handle);
            }
        }

        public static NativeDiskLayout DecodeLayout(byte[] data)
        {
            const int headerSize = 48;
            const int partitionSize = 144;
            if (data == null || data.Length < headerSize) return null;
            int style = BitConverter.ToInt32(data, 0);
            int count = BitConverter.ToInt32(data, 4);
            if (style < 0 || style > 2 || count < 0 || count > (data.Length - headerSize) / partitionSize) return null;
            List<NativePartitionRecord> partitions = new List<NativePartitionRecord>();
            for (int i = 0; i < count; i++)
            {
                int entry = headerSize + i * partitionSize;
                int entryStyle = BitConverter.ToInt32(data, entry);
                int number = BitConverter.ToInt32(data, entry + 24);
                long length = BitConverter.ToInt64(data, entry + 16);
                if (number <= 0 || length <= 0 || entryStyle != style || style == 2) continue;

                NativePartitionRecord part = new NativePartitionRecord();
                part.PartitionNumber = number;
                part.Offset = BitConverter.ToInt64(data, entry + 8);
                part.Size = length;
                if (style == 1)
                {
                    part.GptType = ReadGuid(data, entry + 32);
                    part.Guid = ReadGuid(data, entry + 48);
                }
                else
                {
                    byte mbrType = data[entry + 32];
                    if (mbrType == 0 || mbrType == 5 || mbrType == 15 || mbrType == 133) continue;
                    part.MbrType = mbrType;
                    part.IsActive = data[entry + 33] != 0;
                }
                partitions.Add(part);
            }

            NativeDiskLayout layout = new NativeDiskLayout();
            layout.PartitionStyle = style == 1 ? "GPT" : (style == 0 ? "MBR" : "RAW");
            layout.DiskSignature = style == 0 ? BitConverter.ToUInt32(data, 8) : 0U;
            layout.Partitions = partitions.ToArray();
            return layout;
        }

        private static string[] ReadVolumeMountPaths(string volume)
        {
            char[] paths = new char[256];
            int needed;
            if (!GetVolumePathNamesForVolumeNameW(volume, paths, paths.Length, out needed))
            {
                if (needed <= paths.Length || needed > 65536) return new string[0];
                paths = new char[needed];
                if (!GetVolumePathNamesForVolumeNameW(volume, paths, paths.Length, out needed)) return new string[0];
            }
            return new string(paths).Split(new char[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
        }

        private static NativeVolumeRecord ReadVolumeRecord(string root, string device, string[] paths)
        {
            List<NativeVolumeExtent> extents = new List<NativeVolumeExtent>();
            int partition = 0;
            IntPtr handle = OpenReadOnlyHandle(device, 0);
            if (handle == InvalidHandle) return null;
            try
            {
                int error;
                byte[] data = QueryIoctl(handle, VolumeGetDiskExtents, null, 256, true, out error);
                if (data != null && data.Length >= 8)
                {
                    int count = BitConverter.ToInt32(data, 0);
                    if (count < 0 || count > (data.Length - 8) / 24) return null;
                    for (int i = 0; i < count; i++)
                    {
                        int offset = 8 + i * 24;
                        NativeVolumeExtent ext = new NativeVolumeExtent();
                        ext.DiskNumber = BitConverter.ToInt32(data, offset);
                        ext.Offset = BitConverter.ToInt64(data, offset + 8);
                        extents.Add(ext);
                    }
                }

                byte[] number = QueryIoctl(handle, StorageGetDeviceNumber, null, 12, false, out error);
                if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
                {
                    int disk = BitConverter.ToInt32(number, 4);
                    if (disk >= 0 && (extents.Count == 0 || (extents.Count == 1 && extents[0].DiskNumber == disk)))
                    {
                        partition = BitConverter.ToInt32(number, 8);
                        if (extents.Count == 0 && partition > 0)
                        {
                            NativeVolumeExtent ext = new NativeVolumeExtent();
                            ext.DiskNumber = disk;
                            extents.Add(ext);
                        }
                    }
                }
            }
            finally
            {
                CloseHandle(handle);
            }

            if (extents.Count == 0) return null;
            StringBuilder label = new StringBuilder(261);
            StringBuilder fs = new StringBuilder(261);
            uint oldMode;
            bool errorModeChanged = SetThreadErrorMode(1, out oldMode);
            try
            {
                if (!GetVolumeInformationW(root, label, label.Capacity, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, fs, fs.Capacity))
                {
                    label.Length = 0;
                    fs.Length = 0;
                }
            }
            finally
            {
                if (errorModeChanged)
                {
                    uint ignored;
                    SetThreadErrorMode(oldMode, out ignored);
                }
            }

            NativeVolumeRecord rec = new NativeVolumeRecord();
            rec.VolumePath = root.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase) ? root : "";
            rec.AccessPaths = paths != null ? paths : new string[0];
            rec.Extents = extents.ToArray();
            rec.PartitionNumber = partition;
            rec.FileSystem = fs.ToString();
            rec.FileSystemLabel = label.ToString();
            return rec;
        }

        public static NativeVolumeRecord[] ReadVolumes()
        {
            StringBuilder name = new StringBuilder(1024);
            List<NativeVolumeRecord> volumes = new List<NativeVolumeRecord>();
            IntPtr search = FindFirstVolumeW(name, name.Capacity);
            if (search == InvalidHandle) throw new Win32Exception();
            try
            {
                do
                {
                    string volumeName = name.ToString();
                    NativeVolumeRecord volume = ReadVolumeRecord(volumeName, volumeName.TrimEnd('\\'), ReadVolumeMountPaths(volumeName));
                    if (volume != null) volumes.Add(volume);
                } while (FindNextVolumeW(search, name, name.Capacity));
                if (Marshal.GetLastWin32Error() != 18) throw new Win32Exception();
                return volumes.ToArray();
            }
            finally
            {
                FindVolumeClose(search);
            }
        }

        public static NativeVolumeRecord ReadVolumeForPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return null;
            if (path.StartsWith(@"\Device\HarddiskVolume", StringComparison.OrdinalIgnoreCase))
            {
                string device = @"\\?\GLOBALROOT" + path;
                return ReadVolumeRecord(device + @"\", device, new string[0]);
            }
            StringBuilder root = new StringBuilder(32768);
            if (!GetVolumePathNameW(path, root, root.Capacity)) return null;
            string mount = root.ToString();
            StringBuilder name = new StringBuilder(1024);
            if (GetVolumeNameForVolumeMountPointW(mount, name, name.Capacity))
            {
                string volumeName = name.ToString();
                return ReadVolumeRecord(volumeName, volumeName.TrimEnd('\\'), ReadVolumeMountPaths(volumeName));
            }
            if (mount.Length == 3 && mount[1] == ':' && mount[2] == '\\')
                return ReadVolumeRecord(mount, @"\\.\" + mount.Substring(0, 2), new string[] { mount });
            return null;
        }

        public static byte[] ReadAlignedSectorBytes(int diskNumber, long byteOffset, int length)
        {
            if (diskNumber < 0 || byteOffset < 0 || length <= 0) return null;
            IntPtr handle = OpenReadOnlyHandle(@"\\.\PhysicalDrive" + diskNumber, GenericRead);
            if (handle == InvalidHandle) return null;
            try
            {
                const long align = 4096L;
                long alignedStart = (byteOffset / align) * align;
                int lead = (int)(byteOffset - alignedStart);
                long rawTotal = lead + (long)length;
                long alignedLen = ((rawTotal + align - 1L) / align) * align;
                if (alignedLen <= 0 || alignedLen > 64L * 1024L * 1024L) return null;

                long moved;
                if (!SetFilePointerEx(handle, alignedStart, out moved, 0)) return null;
                byte[] buf = new byte[(int)alignedLen];
                uint read;
                if (!ReadFile(handle, buf, (uint)buf.Length, out read, IntPtr.Zero)) return null;
                if (read < (uint)(lead + length)) return null;

                byte[] slice = new byte[length];
                Buffer.BlockCopy(buf, lead, slice, 0, length);
                return slice;
            }
            finally
            {
                CloseHandle(handle);
            }
        }

        public static bool TestMbrZeroSignature(int diskNumber)
        {
            byte[] mbr = ReadAlignedSectorBytes(diskNumber, 0, 512);
            if (mbr == null || mbr.Length < 512) return false;
            if (mbr[510] != 0x55 || mbr[511] != 0xAA) return false;
            return mbr[440] == 0 && mbr[441] == 0 && mbr[442] == 0 && mbr[443] == 0;
        }

        public static string GetRawPartitionFsHint(int diskNumber, long partitionOffset)
        {
            if (diskNumber < 0 || partitionOffset <= 0) return "";
            byte[] vbr = ReadAlignedSectorBytes(diskNumber, partitionOffset, 512);
            return DetectBootSectorFsHint(vbr);
        }

        public static string DetectBootSectorFsHint(byte[] vbr)
        {
            if (vbr == null || vbr.Length < 90) return "";
            if (vbr[510] != 0x55 || vbr[511] != 0xAA) return "";
            string oem = Encoding.ASCII.GetString(vbr, 3, 8);
            string fat16 = Encoding.ASCII.GetString(vbr, 54, 5);
            string fat32 = Encoding.ASCII.GetString(vbr, 82, 5);
            if (string.Equals(fat32, "FAT32", StringComparison.Ordinal)) return "FAT32";
            if (fat16.StartsWith("FAT12", StringComparison.Ordinal)) return "FAT12";
            if (fat16.StartsWith("FAT16", StringComparison.Ordinal) || fat16.StartsWith("FAT ", StringComparison.Ordinal)) return "FAT16";
            if (oem.StartsWith("EXFAT", StringComparison.Ordinal)) return "exFAT";
            if (oem.StartsWith("NTFS", StringComparison.Ordinal)) return "NTFS";
            return "";
        }
    }
}
