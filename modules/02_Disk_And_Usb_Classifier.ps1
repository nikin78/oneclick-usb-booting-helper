# ==============================================================================
# Module 02: Read-Only Disk Classification, UASP PnP Lookup & Safe Hidden-ESP Probe
# ==============================================================================

$script:NativeStorageInitAttempted = $false

# Native storage queries return fixed-width IOCTL records and release all handles locally.
function Initialize-NativeStorage {
 if ('OneClickStorage.Native' -as [type]) { return $true }
 if ($script:NativeStorageInitAttempted) { return $false }
 $script:NativeStorageInitAttempted = $true
 try {
  $compiler = New-Object System.CodeDom.Compiler.CompilerParameters
  $compiler.CompilerOptions = '/langversion:5'
  [void]$compiler.ReferencedAssemblies.Add('System.dll')
  Add-Type -Language CSharp -CompilerParameters $compiler -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace OneClickStorage
{
 public sealed class Disk
 {
  public int Number = -1;
  public string Path = "";
  public string FriendlyName = "";
  public string PnpDeviceId = "";
  public string ContainerId = "";
  public string BusType = "Unknown";
  public bool UsbAncestor;
  public string ArrivalState = "Unknown";
  public bool IsRemovable;
  public bool IsReadOnly;
  public bool IsOnline = true;
  public bool NeedsFallback;
  public long Size;
  public int LogicalSectorSize;
 }

 public sealed class Partition
 {
  public int PartitionNumber;
  public long Offset;
  public long Size;
  public string GptType = "";
  public string Guid = "";
  public int? MbrType;
  public bool IsActive;
 }

 public sealed class Layout
 {
  public string PartitionStyle;
  public uint DiskSignature;
  public Partition[] Partitions;
 }

 public sealed class Extent
 {
  public int DiskNumber;
  public long Offset = -1;
 }

 public sealed class Volume
 {
  public string VolumePath;
  public string[] AccessPaths;
  public Extent[] Extents;
  public int PartitionNumber;
  public string FileSystem;
  public string FileSystemLabel;
 }

 public static class Native
 {
  private static readonly IntPtr InvalidHandle = new IntPtr(-1);
  private const uint GenericRead = 0x80000000;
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
  private static extern IntPtr CreateFileW(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);

  [DllImport("kernel32.dll")]
  private static extern bool CloseHandle(IntPtr handle);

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

  [StructLayout(LayoutKind.Sequential)]
  private struct NetResource
  {
   public uint Scope, Type, DisplayType, Usage;
   public IntPtr LocalName, RemoteName, Comment, Provider;
  }

  [DllImport("mpr.dll", ExactSpelling = true)]
  private static extern uint WNetOpenEnumW(uint scope, uint type, uint usage, IntPtr resource, out IntPtr handle);

  [DllImport("mpr.dll", ExactSpelling = true)]
  private static extern uint WNetEnumResourceW(IntPtr handle, ref uint count, IntPtr buffer, ref uint size);

  [DllImport("mpr.dll")]
  private static extern uint WNetCloseEnum(IntPtr handle);

  public static string[] ReadNetworkDriveLetters()
  {
   List<string> letters = new List<string>();
   int entrySize = Marshal.SizeOf(typeof(NetResource));
   // RESOURCE_CONNECTED and RESOURCE_REMEMBERED in the caller's logon session.
   foreach (uint scope in new uint[] { 1, 3 })
   {
    IntPtr handle;
    if (WNetOpenEnumW(scope, 1, 0, IntPtr.Zero, out handle) != 0) continue;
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
      if (result == 234 && size > capacity && size <= 1048576)
      {
       buffer = Marshal.ReAllocHGlobal(buffer, (IntPtr)(int)size);
       capacity = size;
       continue;
      }
      if (result != 0 || count == 0 || count > capacity / entrySize) break;
      for (int index = 0; index < count; index++)
      {
       NetResource entry = (NetResource)Marshal.PtrToStructure(IntPtr.Add(buffer, index * entrySize), typeof(NetResource));
       string localName = Marshal.PtrToStringUni(entry.LocalName);
       if (!String.IsNullOrEmpty(localName)) letters.Add(localName);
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

  [DllImport("kernel32.dll")]
  private static extern bool SetThreadErrorMode(uint mode, out uint oldMode);

  private static IntPtr Open(string path, uint access)
  {
   // Share read, write and delete with the OS; this tool opens only query/read handles.
   return CreateFileW(path, access, 7, IntPtr.Zero, 3, 0, IntPtr.Zero);
  }

  private static byte[] Query(IntPtr handle, uint code, byte[] source, int size, bool retry, out int error)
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
   Array.Copy(data, offset, guid, 0, guid.Length);
   return new Guid(guid).ToString("B");
  }

  private static string DescriptorString(byte[] descriptor, int fieldOffset)
  {
   int offset = BitConverter.ToInt32(descriptor, fieldOffset);
   if (offset < 36 || offset >= descriptor.Length) return "";
   int end = Array.IndexOf(descriptor, (byte)0, offset);
   return end < 0 ? "" : Encoding.ASCII.GetString(descriptor, offset, end - offset).Trim();
  }

  private static string DeviceId(uint node)
  {
   StringBuilder id = new StringBuilder(512);
   return CM_Get_Device_IDW(node, id, (uint)id.Capacity, 0) == 0 ? id.ToString() : "";
  }

  private static byte[] DeviceProperty(uint node, DevPropKey key, uint expectedType, int capacity)
  {
   byte[] data = new byte[capacity];
   uint size = (uint)capacity;
   uint type;
   if (CM_Get_DevNode_PropertyW(node, ref key, out type, data, ref size, 0) != 0 || type != expectedType || size > capacity) return null;
   Array.Resize(ref data, (int)size);
   return data;
  }

  public static string ClassifyArrival(long arrivalFileTime, long bootFileTime, long nowFileTime)
  {
   if (arrivalFileTime <= 0 || bootFileTime <= 0 || bootFileTime > nowFileTime || arrivalFileTime > nowFileTime)
    return "Unknown";
   // Allow PnP enumeration to finish for devices connected while Windows starts.
   return arrivalFileTime - bootFileTime <= 45 * TimeSpan.TicksPerSecond ? "AtBoot" : "AfterBoot";
  }

  private static void ReadPnp(Disk disk, uint node, long bootFileTime, long nowFileTime)
  {
   disk.PnpDeviceId = DeviceId(node);
   byte[] container = DeviceProperty(node, new DevPropKey("8c7ed206-3f8a-4827-b3ab-ae9e1faefc6c", 2), 13, 16);
   if (container != null && container.Length == 16) disk.ContainerId = ReadGuid(container, 0);

   byte[] arrival = DeviceProperty(node, new DevPropKey("83da6326-97a6-4088-9453-a1923f573b29", 102), 16, 8);
   if (arrival != null && arrival.Length == 8)
    disk.ArrivalState = ClassifyArrival(BitConverter.ToInt64(arrival, 0), bootFileTime, nowFileTime);

   uint parent = node;
   for (int i = 0; i < 64; i++)
   {
    string id = i == 0 ? disk.PnpDeviceId : DeviceId(parent);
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

  private static Disk ReadDisk(string path)
  {
   Disk disk = new Disk();
   disk.Path = path;
   IntPtr handle = Open(path, 0);
   if (handle == InvalidHandle)
   {
    disk.NeedsFallback = true;
    return disk;
   }
   try
   {
    int error;
    byte[] number = Query(handle, StorageGetDeviceNumber, null, 12, false, out error);
    if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
     disk.Number = BitConverter.ToInt32(number, 4);

    byte[] descriptor = Query(handle, StorageQueryProperty, new byte[12], 1024, true, out error);
    if (descriptor != null && descriptor.Length >= 36)
    {
     string[] busNames = { "Unknown", "SCSI", "ATAPI", "ATA", "1394", "SSA", "Fibre", "USB", "RAID", "iSCSI", "SAS", "SATA", "SD", "MMC", "Virtual", "File Backed Virtual", "Spaces", "NVMe", "SCM", "UFS", "NVMe-oF" };
     int bus = BitConverter.ToInt32(descriptor, 28);
     if (bus >= 0 && bus < busNames.Length) disk.BusType = busNames[bus];
     disk.IsRemovable = descriptor[10] != 0;
     disk.FriendlyName = (DescriptorString(descriptor, 12) + " " + DescriptorString(descriptor, 16)).Trim();
    }

    byte[] geometry = Query(handle, DiskGetGeometryEx, null, 256, false, out error);
    bool noMedia = error == 21 || error == 1112;
    if (geometry != null && geometry.Length >= 32)
    {
     disk.LogicalSectorSize = BitConverter.ToInt32(geometry, 20);
     disk.Size = BitConverter.ToInt64(geometry, 24);
    }
    byte[] attributes = Query(handle, DiskGetAttributes, null, 16, false, out error);
    if (attributes != null && attributes.Length >= 16)
    {
     long flags = BitConverter.ToInt64(attributes, 8);
     disk.IsOnline = (flags & 1) == 0;
     disk.IsReadOnly = (flags & 2) != 0;
    }
    Query(handle, DiskIsWritable, null, 0, false, out error);
    disk.IsReadOnly |= error == 19;
    disk.NeedsFallback = disk.Number < 0 || (disk.IsOnline && !noMedia && (disk.Size <= 0 || disk.BusType == "Unknown"));
    return disk;
   }
   finally { CloseHandle(handle); }
  }

  public static Disk[] ReadDisks()
  {
   Guid diskClass = new Guid("53f56307-b6bf-11d0-94f2-00a0c91efb8b");
   List<Disk> disks = new List<Disk>();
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
      disks.Add(new Disk { NeedsFallback = true });
      continue;
     }

     IntPtr detail = Marshal.AllocHGlobal(needed);
     try
     {
      // Detail cbSize is 8 (64-bit) or 6 (32-bit Unicode); path starts at byte 4 on both.
      Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
      DeviceInfoData info = new DeviceInfoData();
      info.Size = Marshal.SizeOf(typeof(DeviceInfoData));
      if (SetupDiGetDeviceInterfaceDetailW(set, ref iface, detail, needed, out needed, ref info))
      {
       Disk disk = ReadDisk(Marshal.PtrToStringUni(IntPtr.Add(detail, 4)));
       ReadPnp(disk, info.DevInst, bootFileTime, DateTime.UtcNow.ToFileTimeUtc());
       disks.Add(disk);
      }
      else
       disks.Add(new Disk { NeedsFallback = true });
     }
     finally { Marshal.FreeHGlobal(detail); }
    }
    return disks.ToArray();
   }
   finally { SetupDiDestroyDeviceInfoList(set); }
  }

  public static Disk ReadDiskByNumber(int diskNumber)
  {
   if (diskNumber < 0) return null;
   Disk disk = ReadDisk(@"\\.\PhysicalDrive" + diskNumber);
   return disk.Number == diskNumber ? disk : null;
  }

  public static Layout ReadLayout(int diskNumber)
  {
   if (diskNumber < 0) return null;
   string path = @"\\.\PhysicalDrive" + diskNumber;
   IntPtr handle = Open(path, GenericRead);
   if (handle == InvalidHandle) handle = Open(path, 0);
   if (handle == InvalidHandle) return null;
   try
   {
    int error;
    byte[] data = Query(handle, DiskGetLayoutEx, null, 4096, true, out error);
    return DecodeLayout(data);
   }
   finally { CloseHandle(handle); }
  }

  public static Layout DecodeLayout(byte[] data)
  {
   // DRIVE_LAYOUT_INFORMATION_EX and PARTITION_INFORMATION_EX have no pointers.
   // Windows aligns the LARGE_INTEGER/ULONGLONG fields at 8 bytes on x86 and x64.
   const int headerSize = 48;
   const int partitionSize = 144;
   if (data == null || data.Length < headerSize) return null;
   int style = BitConverter.ToInt32(data, 0);
   int count = BitConverter.ToInt32(data, 4);
   if (style < 0 || style > 2 || count < 0 || count > (data.Length - headerSize) / partitionSize) return null;
   List<Partition> partitions = new List<Partition>();
   for (int i = 0; i < count; i++)
   {
    int entry = headerSize + i * partitionSize;
    int entryStyle = BitConverter.ToInt32(data, entry);
    int number = BitConverter.ToInt32(data, entry + 24);
    long length = BitConverter.ToInt64(data, entry + 16);
    if (number <= 0 || length <= 0 || entryStyle != style || style == 2) continue;
    Partition part = new Partition();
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
     part.MbrType = data[entry + 32];
     if (part.MbrType == 0 || part.MbrType == 5 || part.MbrType == 15 || part.MbrType == 133) continue;
     part.IsActive = data[entry + 33] != 0;
    }
    partitions.Add(part);
   }
   return new Layout
   {
    PartitionStyle = style == 1 ? "GPT" : (style == 0 ? "MBR" : "RAW"),
    DiskSignature = style == 0 ? BitConverter.ToUInt32(data, 8) : 0,
    Partitions = partitions.ToArray()
   };
  }

  private static string[] VolumePaths(string volume)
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

  private static Volume ReadVolume(string root, string device, string[] paths)
  {
   List<Extent> extents = new List<Extent>();
   int partition = 0;
   IntPtr handle = Open(device, 0);
   if (handle == InvalidHandle) return null;
   try
   {
    int error;
    byte[] data = Query(handle, VolumeGetDiskExtents, null, 256, true, out error);
    if (data != null && data.Length >= 8)
    {
     int count = BitConverter.ToInt32(data, 0);
     // VOLUME_DISK_EXTENTS and DISK_EXTENT have the same layout on x86 and x64.
     if (count < 0 || count > (data.Length - 8) / 24) return null;
     for (int i = 0; i < count; i++)
     {
      int offset = 8 + i * 24;
      extents.Add(new Extent { DiskNumber = BitConverter.ToInt32(data, offset), Offset = BitConverter.ToInt64(data, offset + 8) });
     }
    }

    byte[] number = Query(handle, StorageGetDeviceNumber, null, 12, false, out error);
    if (number != null && number.Length >= 12 && BitConverter.ToInt32(number, 0) == 7)
    {
     int disk = BitConverter.ToInt32(number, 4);
     if (disk >= 0 && (extents.Count == 0 || (extents.Count == 1 && extents[0].DiskNumber == disk)))
     {
      partition = BitConverter.ToInt32(number, 8);
      if (extents.Count == 0 && partition > 0) extents.Add(new Extent { DiskNumber = disk });
     }
    }
   }
   finally { CloseHandle(handle); }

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

   return new Volume
   {
    VolumePath = root.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase) ? root : "",
    AccessPaths = paths, Extents = extents.ToArray(), PartitionNumber = partition,
    FileSystem = fs.ToString(), FileSystemLabel = label.ToString()
   };
  }

  public static Volume[] ReadVolumes()
  {
   StringBuilder name = new StringBuilder(1024);
   List<Volume> volumes = new List<Volume>();
   IntPtr search = FindFirstVolumeW(name, name.Capacity);
   if (search == InvalidHandle) throw new Win32Exception();
   try
   {
    do
    {
     string volumeName = name.ToString();
     Volume volume = ReadVolume(volumeName, volumeName.TrimEnd('\\'), VolumePaths(volumeName));
     if (volume != null) volumes.Add(volume);
    } while (FindNextVolumeW(search, name, name.Capacity));
    if (Marshal.GetLastWin32Error() != 18) throw new Win32Exception();
    return volumes.ToArray();
   }
   finally { FindVolumeClose(search); }
  }

  public static Volume ReadVolumeForPath(string path)
  {
   if (path.StartsWith(@"\Device\HarddiskVolume", StringComparison.OrdinalIgnoreCase))
   {
    string device = @"\\?\GLOBALROOT" + path;
    return ReadVolume(device + @"\", device, new string[0]);
   }
   StringBuilder root = new StringBuilder(32768);
   if (!GetVolumePathNameW(path, root, root.Capacity)) return null;
   string mount = root.ToString();
   StringBuilder name = new StringBuilder(1024);
   if (GetVolumeNameForVolumeMountPointW(mount, name, name.Capacity))
   {
    string volumeName = name.ToString();
    return ReadVolume(volumeName, volumeName.TrimEnd('\\'), VolumePaths(volumeName));
   }
   if (mount.Length == 3 && mount[1] == ':' && mount[2] == '\\')
    return ReadVolume(mount, @"\\.\" + mount.Substring(0, 2), new string[] { mount });
   return null;
  }
 }
}
'@
  return $true
 } catch {
  Write-Verbose ("Native storage initialization failed: " + $_.Exception.Message)
  return $false
 }
}

# Parse 'diskpart -> list disk' output (English and Korean Windows/WinPE)
function Parse-DiskpartListDisk([array]$lines) {
 $disks = @()
 $gptColIdx = -1
 $reDiskWord = "(?:Disk|" + (U "\uB514\uC2A4\uD06C") + ")"
 $reOnline = "^(Online|" + (U "\uC628\uB77C\uC778") + ")$"

 foreach ($line in $lines) {
  $s = [string]$line
  if ($gptColIdx -lt 0 -and $s -match "\bGpt\b") {
   $gptColIdx = $s.IndexOf("Gpt")
  }
  if ($s -match ("^\s*" + $reDiskWord + "\s+(\d+)\s+(\S+)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)(.*)$")) {
   $diskNum = [int]$matches[1]
   $status = $matches[2].Trim()
   $sizeStr = $matches[3].Trim()
   $tail = $matches[5]
   $isGpt = $false
   if ($gptColIdx -ge 0 -and $s.Length -gt $gptColIdx) {
    $sliceStart = [Math]::Max(0, $gptColIdx - 2)
    if ($s.Substring($sliceStart) -match "\*") { $isGpt = $true }
   } elseif ($tail -match "\*") {
    $isGpt = $true
   }
   $sizeGB = 0.0
   if ($sizeStr -match "^(\d+)\s*([KMGT]?B)$") {
    $num = [double]$matches[1]
    switch ($matches[2].ToUpper()) {
     "TB" { $sizeGB = [math]::Round($num * 1024, 1) }
     "GB" { $sizeGB = [math]::Round($num, 1) }
     "MB" { $sizeGB = [math]::Round($num / 1024, 2) }
     default { $sizeGB = 0.0 }
    }
   }
   $disks += [PSCustomObject]@{
    Number = $diskNum
    Status = $status
    IsOnline = ($status -match $reOnline)
    SizeGB = $sizeGB
    Size = [int64]($sizeGB * 1GB)
    PartitionStyle = if ($isGpt) { "GPT" } else { "MBR" }
   }
  }
 }
 return $disks
}

# Parse 'diskpart -> detail disk' output
function Parse-DiskpartDetailDisk([array]$lines) {
 $model = "Disk"
 $busType = "Unknown"
 $partStyle = ""
 $isReadOnly = $false
 $isBoot = $false
 $isSystem = $false
 $driveLetters = @()
 $reBootDisk = "^(Boot Disk|" + (U "\uBD80\uD305\s*\uB514\uC2A4\uD06C") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reVolume = "^\*?\s*(?:Volume|" + (U "\uBCFC\uB968") + ")\s+\d+\s+"
 $reSystemVolume = "\s(?:System|" + (U "\uC2DC\uC2A4\uD15C") + ")$"
 $reBootVolume = "\s(?:Boot|" + (U "\uBD80\uD305") + ")$"
 $reTypeLine = "^(Type|" + (U "\uC720\uD615") + ")\s*:\s*(.+)$"
 $reDiskIdLine = "^(Disk ID|" + (U "\uB514\uC2A4\uD06C") + "\s*ID)\s*:\s*(.+)$"
 $reRoLine = "^(Current Read-only State|Read-only|" + (U "\uD604\uC7AC \uC77D\uAE30 \uC804\uC6A9 \uC0C1\uD0DC") + "|" + (U "\uC77D\uAE30 \uC804\uC6A9") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reSkipHeader = "^(Microsoft DiskPart|Copyright|On computer|DISKPART>|Disk \d+ is now|\d+\s*" + (U "\uB514\uC2A4\uD06C") + "|" + (U "\uCEF4\uD4E8\uD130") + "|" + (U "\uB514\uC2A4\uD06C") + "\s+\d+)"
 $foundDiskId = $false

 foreach ($line in $lines) {
  $t = ([string]$line).Trim()
  if (-not $t) { continue }
  if ($t -match $reDiskIdLine) {
   $idVal = $matches[2].Trim()
   if ($idVal -match "^\{[0-9a-fA-F-]+\}$") { $partStyle = "GPT" }
   elseif ($idVal -match "^[0-9a-fA-F]{6,8}$") { $partStyle = "MBR" }
   $foundDiskId = $true
  } elseif ($t -match $reTypeLine) {
   $busType = $matches[2].Trim()
  } elseif ($t -match $reRoLine) {
   $isReadOnly = $true
  } elseif ($t -match $reBootDisk) {
   $isBoot = $true
  } elseif ($t -match $reVolume) {
   if ($t -match ($reVolume + "([A-Z])\s{2,}")) { $driveLetters += $matches[1].ToUpperInvariant() }
   if ($t -match $reBootVolume) { $isBoot = $true }
   if ($t -match $reSystemVolume) { $isSystem = $true }
  } elseif (-not $foundDiskId -and $model -eq "Disk") {
   if ($t -notmatch $reSkipHeader) {
    $model = $t
   }
  }
 }

 $isBridgeModel = ($model -match "(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)")
 return [PSCustomObject]@{
  FriendlyName = $model
  BusType = $busType
  IsUsb = (($busType -match "USB|SD|MMC|1394") -or $isBridgeModel)
  IsReadOnly = $isReadOnly
  IsBoot = $isBoot
  IsSystem = $isSystem
  DriveLetters = $driveLetters
  PartitionStyle = $partStyle
 }
}

# Parse 'diskpart -> list partition' output
function Parse-DiskpartListPartition([array]$lines) {
 $parts = @()
 $rePartWord = "(?:Partition|" + (U "\uD30C\uD2F0\uC158") + ")"
 $reSys = "^(System|" + (U "\uC2DC\uC2A4\uD15C") + ")$"
 $rePri = "^(Primary|" + (U "\uC8FC") + ")$"

 foreach ($line in $lines) {
  $s = [string]$line
  if ($s -match ("^\s*" + $rePartWord + "\s+(\d+)\s+(.+?)\s+(\d+\s*[KMGT]?B)\s+(\d+\s*[KMGT]?B)")) {
   $pNum = [int]$matches[1]
   $pType = $matches[2].Trim()
   $pSize = $matches[3].Trim()
   $sizeMB = 0.0
   if ($pSize -match "^(\d+)\s*([KMGT]?B)$") {
    $n = [double]$matches[1]
    switch ($matches[2].ToUpper()) {
     "TB" { $sizeMB = $n * 1024 * 1024 }
     "GB" { $sizeMB = $n * 1024 }
     "MB" { $sizeMB = $n }
     "KB" { $sizeMB = [math]::Round($n / 1024, 2) }
     default { $sizeMB = 0.0 }
    }
   }
   $parts += [PSCustomObject]@{
    PartitionNumber = $pNum
    TypeText = $pType
    IsEsp = ($pType -match $reSys)
    IsPrimary = ($pType -match $rePri)
    SizeMB = $sizeMB
    Size = [int64]($sizeMB * 1MB)
   }
  }
 }
 return $parts
}

# Parse 'diskpart -> detail partition' output
function Parse-DiskpartDetailPartition([array]$lines) {
 $isActive = $false
 $gptType = ""
 $mbrType = $null
 $offset = $null
 $driveLetter = ""
 $ltrColIdx = -1
 $reActive = "^(Active|" + (U "\uD65C\uC131") + ")\s*:\s*(Yes|" + (U "\uC608") + ")$"
 $reVolLine = "^\*?\s*(Volume|" + (U "\uBCFC\uB968") + ")\s+\d+"
 $reLtrHdr = "\b(Ltr|" + (U "\uBB38\uC790") + ")\b"
 $reType = "^(?:Type|" + (U "\uC720\uD615") + ")\s*:\s*"
 $reOffset = "^(?:Offset in Bytes|" + (U "[^:]*\uC624\uD504\uC14B[^:]*") + ")\s*:\s*(\d+)\s*$"

 foreach ($line in $lines) {
  $s = [string]$line
  $t = $s.Trim()
  if ($t -match $reActive) { $isActive = $true }
  if ($t -match ($reType + "\{?([0-9a-f-]{36})\}?$")) { $gptType = "{" + $matches[1] + "}" }
  elseif ($t -match ($reType + "([0-9a-f]{2})$")) { $mbrType = [Convert]::ToInt32($matches[1], 16) }
  if ($t -match $reOffset) { $offset = [int64]$matches[1] }
  if ($ltrColIdx -lt 0 -and $s -match $reLtrHdr) {
   $ltrColIdx = $s.IndexOf($matches[1])
  }
  if ($s -match $reVolLine) {
   if ($s -match ("^\*?\s*(?:Volume|" + (U "\uBCFC\uB968") + ")\s+\d+\s{1,6}([A-Z])\s{2,}")) {
    $driveLetter = $matches[1]
   } elseif ($ltrColIdx -ge 0 -and $s.Length -gt $ltrColIdx) {
    $seg = $s.Substring($ltrColIdx, [Math]::Min(3, $s.Length - $ltrColIdx)).Trim()
    if ($seg -match "^[A-Z]$") { $driveLetter = $seg }
   }
  }
 }

 return [PSCustomObject]@{
  IsActive = $isActive
  IsEspGuid = ($gptType -eq $script:GptEfiGuid)
  GptType = $gptType
  MbrType = $mbrType
  Offset = $offset
  DriveLetter = $driveLetter
 }
}

# Fast filesystem probe supporting both standard paths (C:\, W:\) and unmounted \\?\Volume{GUID}\ paths
function Test-FsEntryExists([string]$fullPath) {
 if ([string]::IsNullOrWhiteSpace($fullPath)) { return $false }
 try {
  return ([System.IO.File]::Exists($fullPath) -or [System.IO.Directory]::Exists($fullPath))
 } catch {
  return $false
 }
}

function Get-NativeDiskList {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadDisks() }
}

function Get-NativeDiskByNumber([int]$diskNumber) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadDiskByNumber($diskNumber) }
}

function Get-NativeDiskLayout([int]$diskNumber) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadLayout($diskNumber) }
}

function Get-NativeVolumeList {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadVolumes() }
}

function Get-NativeVolumeForPath([string]$path) {
 if (Initialize-NativeStorage) { [OneClickStorage.Native]::ReadVolumeForPath($path) }
}

function Get-DiskInventory {
 $nativeDisks = @()
 $volumes = @()
 try { $nativeDisks = @(Get-NativeDiskList) } catch { Write-Verbose $_.Exception.Message }
 try { $volumes = @(Get-NativeVolumeList) } catch { Write-Verbose $_.Exception.Message }

 $needsDiskpart = ($nativeDisks.Count -eq 0 -or @($nativeDisks | Where-Object NeedsFallback).Count -gt 0)
 $byNumber = @{}
 foreach ($disk in $nativeDisks) {
  if ($disk.Number -lt 0) { continue }
  $byNumber[[int]$disk.Number] = [PSCustomObject]@{
   Number = [int]$disk.Number
   FriendlyName = [string]$disk.FriendlyName
   Size = [int64]$disk.Size
   BusType = [string]$disk.BusType
   PartitionStyle = "Unknown"
   Path = [string]$disk.Path
   PnpDeviceId = [string]$disk.PnpDeviceId
   ContainerId = [string]$disk.ContainerId
   UsbAncestor = [bool]$disk.UsbAncestor
   ArrivalState = if ($disk.PSObject.Properties["ArrivalState"] -and $disk.ArrivalState) { [string]$disk.ArrivalState } else { "Unknown" }
   WasPresentAtOsBoot = ($disk.PSObject.Properties["ArrivalState"] -and $disk.ArrivalState -eq "AtBoot")
   IsRemovable = [bool]$disk.IsRemovable
   IsReadOnly = [bool]$disk.IsReadOnly
   IsOnline = [bool]$disk.IsOnline
   IsBoot = $false
   IsSystem = $false
   DriveLetters = @()
  }
 }

 if ($needsDiskpart) {
  $list = Invoke-NativeOem "diskpart.exe" "" ("list disk" + [Environment]::NewLine + "exit" + [Environment]::NewLine)
  if ($list.ExitCode -eq 0) {
   foreach ($listed in @(Parse-DiskpartListDisk $list.Lines)) {
    $number = [int]$listed.Number
    if (-not $listed.IsOnline -or $listed.Size -le 0) { continue }
    $detailRes = Invoke-NativeOem "diskpart.exe" "" ("select disk $number" + [Environment]::NewLine + "detail disk" + [Environment]::NewLine + "exit" + [Environment]::NewLine)
    if ($detailRes.ExitCode -ne 0) { continue }
    $detail = Parse-DiskpartDetailDisk $detailRes.Lines
    if (-not $byNumber.ContainsKey($number)) {
     $byNumber[$number] = [PSCustomObject]@{
      Number = $number; FriendlyName = ""; Size = 0L; BusType = "Unknown"; PartitionStyle = "Unknown"
      Path = ""; PnpDeviceId = ""; ContainerId = ""; UsbAncestor = $false; ArrivalState = "Unknown"; WasPresentAtOsBoot = $false
      IsRemovable = $false; IsReadOnly = $false; IsOnline = $true; IsBoot = $false; IsSystem = $false; DriveLetters = @()
     }
    }
    $disk = $byNumber[$number]
    if ($disk.BusType -eq "Unknown") {
     $descriptor = $null
     try { $descriptor = Get-NativeDiskByNumber $number } catch { Write-Verbose $_.Exception.Message }
     if ($descriptor) {
      $disk.BusType = $descriptor.BusType
      $disk.FriendlyName = $descriptor.FriendlyName
      $disk.Size = $descriptor.Size
      $disk.IsRemovable = $descriptor.IsRemovable
      $disk.IsReadOnly = $descriptor.IsReadOnly
      $disk.IsOnline = $descriptor.IsOnline
     }
    }
    if (-not $disk.FriendlyName) { $disk.FriendlyName = $detail.FriendlyName }
    if ($disk.Size -le 0) { $disk.Size = $listed.Size }
    if ($disk.BusType -eq "Unknown") { $disk.BusType = $detail.BusType }
    $disk.PartitionStyle = if ($detail.PartitionStyle) { $detail.PartitionStyle } else { $listed.PartitionStyle }
    $disk.IsReadOnly = $disk.IsReadOnly -or $detail.IsReadOnly
    $disk.IsBoot = $detail.IsBoot
    $disk.IsSystem = $detail.IsSystem
    $disk.DriveLetters = @($detail.DriveLetters)
   }
  }
 }
 return [PSCustomObject]@{
  Disks = @($byNumber.Values | Where-Object { $_.IsOnline -and $_.Size -gt 0 } | Sort-Object Number)
  Volumes = $volumes
  Partitions = @{}
  UsedFallback = $needsDiskpart
 }
}

function Get-DiskNumbersForPath([string]$path, $inventory = $null) {
 if (-not $path) { return }
 $volume = $null
 try { $volume = Get-NativeVolumeForPath $path } catch { Write-Verbose $_.Exception.Message }
 if ($volume) {
  return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique)
 }
 if (-not $inventory) { return }
 if ($path -match '^\\Device\\HarddiskVolume\d+$') {
  $volume = $inventory.Volumes | Where-Object { (Resolve-DosDeviceTarget $_.VolumePath) -eq $path } | Select-Object -First 1
  if ($volume) { return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique) }
  return
 }
 if ($path -notmatch "^[A-Za-z]:\\") { return }

 # Use the longest known mount path. A folder mount need not reside on its root drive.
 $bestPathLength = 0
 foreach ($candidate in $inventory.Volumes) {
  foreach ($mount in $candidate.AccessPaths) {
   if ($mount.Length -gt $bestPathLength -and $path.StartsWith($mount, [StringComparison]::OrdinalIgnoreCase)) {
    $volume = $candidate
    $bestPathLength = $mount.Length
   }
  }
 }
 if ($volume) { return @($volume.Extents | Select-Object -ExpandProperty DiskNumber -Unique) }
 $letter = $path.Substring(0, 1)
 return @($inventory.Disks | Where-Object { $_.DriveLetters -contains $letter } | Select-Object -ExpandProperty Number -Unique)
}

function Get-DiskPartitionsNormalized([int]$diskNum, $inventory = $null) {
 if ($diskNum -lt 0) { return }
 if (-not $inventory) { $inventory = Get-DiskInventory }
 if ($inventory.Partitions.ContainsKey($diskNum)) { return $inventory.Partitions[$diskNum] }

 $layout = $null
 try { $layout = Get-NativeDiskLayout $diskNum } catch { Write-Verbose $_.Exception.Message }
 $parts = @()
 $diskpartParts = @{}
 if ($layout) {
  $disk = $inventory.Disks | Where-Object Number -eq $diskNum | Select-Object -First 1
  if ($disk) { $disk.PartitionStyle = $layout.PartitionStyle }
  $parts = @($layout.Partitions)
 }
 if (-not $layout -or ($parts.Count -gt 0 -and $inventory.Volumes.Count -eq 0)) {
  $inventory.UsedFallback = $true
  $nl = [Environment]::NewLine
  $list = Invoke-NativeOem "diskpart.exe" "" ("select disk $diskNum" + $nl + "list partition" + $nl + "exit" + $nl)
  if ($list.ExitCode -eq 0) {
   foreach ($listed in @(Parse-DiskpartListPartition $list.Lines)) {
    $detailRes = Invoke-NativeOem "diskpart.exe" "" ("select disk $diskNum" + $nl + "select partition $($listed.PartitionNumber)" + $nl + "detail partition" + $nl + "exit" + $nl)
    if ($detailRes.ExitCode -ne 0) { continue }
    $detail = Parse-DiskpartDetailPartition $detailRes.Lines
    if ($null -ne $detail.MbrType -and $detail.MbrType -in @(0, 5, 15, 133)) { continue }
    $diskpartParts[[int]$listed.PartitionNumber] = [PSCustomObject]@{
     PartitionNumber = $listed.PartitionNumber
     Size = $listed.Size
     Offset = $detail.Offset
     GptType = if ($detail.GptType) { $detail.GptType } elseif ($listed.IsEsp) { $script:GptEfiGuid } else { "" }
     Guid = ""
     MbrType = $detail.MbrType
     IsActive = $detail.IsActive
     DriveLetter = $detail.DriveLetter
    }
   }
  }
  if (-not $layout) { $parts = @($diskpartParts.Values) }
 }

 $volumes = @($inventory.Volumes | Where-Object { $_.Extents.Count -eq 1 -and $_.Extents[0].DiskNumber -eq $diskNum })
 $normalized = @(foreach ($part in ($parts | Sort-Object PartitionNumber)) {
  $volume = $volumes | Where-Object {
   $extent = $_.Extents[0]
   if ($null -ne $part.Offset -and $extent.Offset -ge 0) { $extent.Offset -eq $part.Offset }
   else { $_.PartitionNumber -gt 0 -and $_.PartitionNumber -eq $part.PartitionNumber }
  } | Select-Object -First 1
  $diskpartPart = $diskpartParts[[int]$part.PartitionNumber]
  $letter = ""
  if ($diskpartPart -and ($null -eq $part.Offset -or $diskpartPart.Offset -eq $part.Offset)) {
   $letter = [string]$diskpartPart.DriveLetter
  }
  if (-not $volume -and $letter) {
   try {
    $mapped = Get-NativeVolumeForPath ('{0}:\' -f $letter)
    if ($mapped -and $mapped.Extents.Count -eq 1 -and $mapped.Extents[0].DiskNumber -eq $diskNum -and
        ($mapped.Extents[0].Offset -eq $part.Offset -or ($mapped.Extents[0].Offset -lt 0 -and $mapped.PartitionNumber -eq $part.PartitionNumber))) {
     $volume = $mapped
    }
   } catch { Write-Verbose $_.Exception.Message }
  }
  if ($volume) {
   $driveRoot = $volume.AccessPaths | Where-Object { $_ -match "^[A-Za-z]:\\$" } | Select-Object -First 1
   if ($driveRoot) { $letter = $driveRoot.Substring(0, 1).ToUpperInvariant() }
  }
  $volPath = if ($volume) { [string]$volume.VolumePath } else { "" }
  $paths = @()
  if ($volPath) { $paths += $volPath }
  if ($volume) { $paths += $volume.AccessPaths }
  if ($letter -and ($paths -notcontains "${letter}:\")) { $paths += "${letter}:\" }
  $ntName = if ($volPath) { Resolve-DosDeviceTarget $volPath } else { "" }
  if (-not $ntName -and $letter) { $ntName = Resolve-DosDeviceTarget "${letter}:" }
  $fileSystem = if ($volume) { [string]$volume.FileSystem } else { "" }
  $fileSystemLabel = if ($volume) { [string]$volume.FileSystemLabel } else { "" }
  if ($letter -and (-not $fileSystem -or -not $fileSystemLabel)) {
   try {
    $drive = New-Object System.IO.DriveInfo $letter
    if ($drive.IsReady) {
     if (-not $fileSystem) { $fileSystem = $drive.DriveFormat }
     if (-not $fileSystemLabel) { $fileSystemLabel = $drive.VolumeLabel }
    }
   } catch {}
  }
  [PSCustomObject]@{
   PartitionNumber = [int]$part.PartitionNumber
   Offset = $part.Offset
   DiskSignature = if ($layout -and $layout.PartitionStyle -eq "MBR" -and $layout.PSObject.Properties["DiskSignature"]) { $layout.DiskSignature } else { $null }
   Size = [int64]$part.Size
   DriveLetter = $letter
   VolumePath = $volPath
   AccessPaths = $paths
   NtDevice = $ntName
   FileSystem = $fileSystem
   FileSystemLabel = $fileSystemLabel
   GptType = [string]$part.GptType
   Guid = [string]$part.Guid
   MbrType = $part.MbrType
   IsEsp = ($part.GptType -eq $script:GptEfiGuid)
   IsActive = [bool]$part.IsActive
  }
 })
 $inventory.Partitions[$diskNum] = $normalized
 return $normalized
}

# Correlate present disk device nodes with USB container information.
function Get-UsbPnpDiskLookup([array]$disks) {
 $map = @{}
 $baseContainer = "{00000000-0000-0000-ffff-ffffffffffff}"
 $usbContainers = @{}
 foreach ($usbSubPath in @("SYSTEM\CurrentControlSet\Enum\USB", "SYSTEM\CurrentControlSet\Enum\USBSTOR", "SYSTEM\CurrentControlSet\Enum\USB4")) {
  $usbRoot = $null
  try {
   $usbRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($usbSubPath)
   if ($usbRoot) {
    foreach ($vidName in $usbRoot.GetSubKeyNames()) {
     $vidKey = $null
     try {
      $vidKey = $usbRoot.OpenSubKey($vidName)
      if ($vidKey) {
       foreach ($instName in $vidKey.GetSubKeyNames()) {
        $instKey = $null
        try {
         $instKey = $vidKey.OpenSubKey($instName)
         if ($instKey) {
          $cidRaw = $instKey.GetValue("ContainerID")
          if ($cidRaw) {
           $cid = ([string]$cidRaw).Trim().ToLower()
           if ($cid -and $cid -ne $baseContainer) {
            $usbContainers[$cid] = [string]$instKey.GetValue("Service")
           }
          }
         }
        } finally { if ($instKey) { $instKey.Dispose() } }
       }
      }
     } finally { if ($vidKey) { $vidKey.Dispose() } }
    }
   }
  } catch {} finally { if ($usbRoot) { $usbRoot.Dispose() } }
 }

 $bridgeRegex = "(?i)(RTL9210|RTL9220|JMS583|JMS580|JMS578|JMS576|JMS567|JMS586|JMicron\s+Generic|ASM236|ASM2464|ASM1153|ASM235|ASMedia|HSEN\s*10G|10G-NVME|VL711|VL715|VL716|GL322\d|Norelsys|NS106[68]|SM2320)"
 foreach ($disk in $disks) {
  $pnpId = [string]$disk.PnpDeviceId
  $model = [string]$disk.FriendlyName
  $cid = [string]$disk.ContainerId
  if (-not $cid -and $pnpId) {
   try {
    $devKey = Get-ItemProperty -LiteralPath ("HKLM:\SYSTEM\CurrentControlSet\Enum\" + $pnpId) -ErrorAction Stop
    $cid = [string]$devKey.ContainerID
   } catch {}
  }

  $tokens = @()
  if ($pnpId -match "(?i)VEN_([^&\\]+)") {
   $vendor = ($matches[1] -replace "_+", " ").Trim()
   if ($vendor.Length -ge 3 -and $vendor -notmatch "^(?i)(NVMe|ATA|SCSI|MSFT|USB|Disk|Generic|Realtek)$") { $tokens += $vendor }
  }
  if ($pnpId -match "(?i)PROD_([^&\\]+)") {
   $product = ($matches[1] -replace "_+", " ").Trim()
   if ($product.Length -ge 3 -and $product -notmatch "^(?i)(USB\s*Flash\s*Drive|Virtual\s*Disk|Disk)$") { $tokens += $product }
  }

  $matchedContainer = ($cid -and $usbContainers.ContainsKey($cid))
  $map[[int]$disk.Number] = [PSCustomObject]@{
   IsExternalUsb = ($disk.UsbAncestor -or $matchedContainer -or
                    $pnpId -match "^(?i)(USBSTOR|USB|USB4|SD|MMC|SBP2)\\" -or
                    $disk.Path -match "(?i)USBSTOR|UASP")
   IsInternalContainer = ($cid -eq $baseContainer)
   IsBridgeModel = ($model -match $bridgeRegex -or $pnpId -match $bridgeRegex)
   PnpTokens = @($tokens | Select-Object -Unique)
  }
 }
 return $map
}

function Test-SiblingPartitionsForWinPE([array]$parts) {
 foreach ($p in $parts) {
  $rootsToCheck = New-Object System.Collections.ArrayList
  if ($p.DriveLetter -and (Test-FsEntryExists "$($p.DriveLetter):\")) {
   [void]$rootsToCheck.Add("$($p.DriveLetter):")
   try {
    $di = New-Object System.IO.DriveInfo ($p.DriveLetter)
    if ($di.IsReady -and $di.VolumeLabel -match "^(?i)(VTOYEFI|VENTOY|UEFI_NTFS|PHOENIXPE.*|WINPE.*|HBCD_PE|ESD-USB|ESD-ISO)$") {
     return $true
    }
   } catch {}
  }
  if ($p.PSObject.Properties["VolumePath"] -and $p.VolumePath -and (Test-FsEntryExists $p.VolumePath)) {
   [void]$rootsToCheck.Add($p.VolumePath.TrimEnd('\'))
  }
  foreach ($rt in $rootsToCheck) {
   if ((Test-FsEntryExists "$rt\sources\boot.wim") -or
       (Test-FsEntryExists "$rt\sources\install.wim") -or
       (Test-FsEntryExists "$rt\sources\install.esd") -or
       (Test-FsEntryExists "$rt\ventoy\ventoy.json") -or
       (Test-FsEntryExists "$rt\ventoy.dat") -or
       (Test-FsEntryExists "$rt\EFI\Rufus") -or
       (Test-FsEntryExists "$rt\PhoenixPE.cfg") -or
       (Test-FsEntryExists "$rt\PhoenixPE.ini") -or
       (Test-FsEntryExists "$rt\HBCD_PE.ini") -or
       ((Test-FsEntryExists "$rt\boot\boot.sdi") -and (Test-FsEntryExists "$rt\sources")) -or
       ((Test-FsEntryExists "$rt\bootmgr.efi") -and (Test-FsEntryExists "$rt\sources"))) {
    return $true
   }
  }
 }
 return $false
}

# Apply the same protection and media classification to native and diskpart records.
function Get-ClassifiedDisks([bool]$isWinPE = $false, $inventory = $null) {
 if (-not $inventory) { $inventory = Get-DiskInventory }
 $usbDisks = @()
 $internalDisks = @()
 $pnpMap = Get-UsbPnpDiskLookup $inventory.Disks
 $osDisks = @()
 $systemDisks = @()
 $selfDiskNum = -1
 if (-not $isWinPE) {
  $osRoot = [string]$env:SystemDrive + "\"
  $osDisks = @(Get-DiskNumbersForPath $osRoot $inventory)
  try {
   $systemDevice = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\Setup" -Name SystemPartition -ErrorAction Stop).SystemPartition
   if ($systemDevice -match '^\\Device\\HarddiskVolume\d+$') {
    $systemDisks = @(Get-DiskNumbersForPath $systemDevice $inventory)
   }
  } catch {}
  $selfDiskNum = [int](Get-SelfHostLocationInfo $inventory).DiskNumber
 }

 $osDiskKnown = ($isWinPE -or $osDisks.Count -gt 0 -or @($inventory.Disks | Where-Object IsBoot).Count -gt 0)
 foreach ($disk in $inventory.Disks) {
  $num = [int]$disk.Number
  $pnp = $pnpMap[$num]
  $bus = [string]$disk.BusType
  $isVirtual = ($bus -match "^(?i)(Virtual|File[\s-]+Backed[\s-]+Virtual|VHDX?)$") -or
               ($disk.PnpDeviceId -match "(?i)VEN_MSFT&PROD_VIRTUAL_DISK") -or
               ($disk.FriendlyName -match "(?i)^(MSFT|Microsoft)\s+(Virtual\s+Disk|Virtual\s+HD)")
  $protected = (-not $isWinPE) -and ($disk.IsBoot -or $disk.IsSystem -or $num -in $osDisks -or $num -in $systemDisks)
  $fixedBus = $bus -in @("SATA", "ATA", "RAID", "Spaces", "NVMe", "iSCSI", "SAS")
  $usbTopology = ($bus -in @("USB", "SD", "MMC", "1394", "IEEE 1394")) -or $pnp.IsExternalUsb
  $blocked = (-not $osDiskKnown) -or $protected -or $isVirtual
  $eligibleForHints = (-not $fixedBus) -and (-not $pnp.IsInternalContainer)
  $isUsb = (-not $blocked) -and ($usbTopology -or ($eligibleForHints -and ($pnp.IsBridgeModel -or $disk.IsRemovable)))
  $isSelfDisk = ($num -eq $selfDiskNum -and -not $blocked)

  if (-not $isUsb -and -not $isWinPE -and -not $blocked -and $eligibleForHints) {
   $parts = @(Get-DiskPartitionsNormalized $num $inventory)
   if ($parts.Count -gt 0 -and (Test-SiblingPartitionsForWinPE $parts)) {
    $hasInstalledOs = $false
    foreach ($part in $parts) {
     $root = if ($part.DriveLetter) { "$($part.DriveLetter):\" } else { $part.VolumePath }
     if ($root -and (Test-FsEntryExists ($root.TrimEnd('\') + "\Windows\System32\ntoskrnl.exe"))) {
      $hasInstalledOs = $true
      break
     }
    }
    if (-not $hasInstalledOs) { $isUsb = $true }
   }
  }

  if ($isUsb) { $null = @(Get-DiskPartitionsNormalized $num $inventory) }
  Add-Member -InputObject $disk -NotePropertyName PnpTokens -NotePropertyValue $pnp.PnpTokens -Force
  Add-Member -InputObject $disk -NotePropertyName IsVirtualDisk -NotePropertyValue $isVirtual -Force
  Add-Member -InputObject $disk -NotePropertyName IsSelfHostUsb -NotePropertyValue ($isUsb -and $isSelfDisk) -Force
  if ($isUsb) { $usbDisks += $disk } else { $internalDisks += $disk }
 }

 return [PSCustomObject]@{
  UsedFallback = $inventory.UsedFallback
  UsbDisks = $usbDisks
  InternalDisks = $internalDisks
 }
}

# Gather all drive letters in use (including mapped network drives across UAC split tokens)
function Get-BusyDriveLetters {
 $busy = @{}
 try {
  if (Initialize-NativeStorage) {
   $driveMask = [OneClickStorage.Native]::GetLogicalDrives()
   for ($index = 0; $index -lt 26; $index++) {
    if ($driveMask -band (1 -shl $index)) { $busy[[string][char](65 + $index)] = $true }
   }
  }
 } catch {}
 for ($index = 0; $index -lt 26; $index++) {
  $letter = [string][char](65 + $index)
  if (-not $busy.ContainsKey($letter) -and (Resolve-DosDeviceTarget ($letter + ":"))) { $busy[$letter] = $true }
 }
 try {
  if (Initialize-NativeStorage) {
   foreach ($mapping in [OneClickStorage.Native]::ReadNetworkDriveLetters()) {
    if ($mapping -match "^([A-Za-z]):$") { $busy[$matches[1].ToUpperInvariant()] = $true }
   }
  }
 } catch {}
 try {
  if (Test-Path "HKCU:\Network") {
   foreach ($nk in @(Get-ChildItem "HKCU:\Network" -ErrorAction SilentlyContinue)) {
    if ($nk.PSChildName -match "^[A-Za-z]$") { $busy[$nk.PSChildName.ToUpper()] = $true }
   }
  }
 } catch {}
 try {
  foreach ($uh in @(Get-ChildItem "Registry::HKEY_USERS" -ErrorAction SilentlyContinue)) {
   $netPath = Join-Path $uh.PSPath "Network"
   if (Test-Path $netPath) {
    foreach ($nk in @(Get-ChildItem $netPath -ErrorAction SilentlyContinue)) {
     if ($nk.PSChildName -match "^[A-Za-z]$") { $busy[$nk.PSChildName.ToUpper()] = $true }
    }
   }
  }
 } catch {}
 return $busy
}

# Mount a hidden USB partition temporarily via diskpart, run read/BCD action, and always unmount safely
function Invoke-WithEspMount([int]$diskNum, [int]$partNum, [string]$existingLetter, [scriptblock]$action) {
 $workDrv = ""
 $tempMounted = $false
 if ($existingLetter) {
  if ($existingLetter -match "^[A-Za-z]$" -and (Test-Path "$($existingLetter):\")) {
   $workDrv = $existingLetter
  } else {
   return "MOUNT_FAIL"
  }
 } else {
  $busy = Get-BusyDriveLetters
  $candidates = @("W","V","U","T","S","R","Q","P","O","N","M","Z")
  foreach ($l in $candidates) {
   if ($busy.ContainsKey($l) -or (Test-Path "$($l):\")) { continue }
   $dpScript = "select disk $diskNum`r`nselect part $partNum`r`nassign letter=$l`r`ndetail partition`r`nexit`r`n"
   $dpAssign = Invoke-NativeOem "diskpart.exe" "" $dpScript
   if ($dpAssign.ExitCode -ne 0) { continue }
   $assignment = Parse-DiskpartDetailPartition $dpAssign.Lines
   $mountedOk = $false
   if ($assignment.DriveLetter -eq $l) {
    for ($w = 0; $w -lt 8; $w++) {
     if (Test-Path "$($l):\") { $mountedOk = $true; break }
     Start-Sleep -Milliseconds 150
    }
   }
   if ($mountedOk) {
    $workDrv = $l
    $tempMounted = $true
    break
   } else {
    $dpUndo = "select disk $diskNum`r`nselect part $partNum`r`nremove letter=$l`r`nexit`r`n"
    $null = Invoke-NativeOem "diskpart.exe" "" $dpUndo
   }
  }
 }
 if (-not $workDrv) { return "MOUNT_FAIL" }
 $res = $null
 try {
  $res = & $action $workDrv
 } finally {
  if ($tempMounted) {
   $dpClean = "select disk $diskNum`r`nselect part $partNum`r`nremove letter=$workDrv`r`nexit`r`n"
   $null = Invoke-NativeOem "diskpart.exe" "" $dpClean
  }
 }
 return $res
}
