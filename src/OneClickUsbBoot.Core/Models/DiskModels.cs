using System;
using System.Collections.Generic;

namespace OneClickUsbBoot.Core.Models
{
    public static class BootConstants
    {
        public const string EngineVersion = "2.0.0";
        public const string ApiVersion = "2.0";

        public const string FirmwareEntryLabel = "OneClick USB Boot";
        public const string FirmwareBootNextLabel = "OneClick USB Boot (BootNext)";
        public const string LegacySidAuxEntryLabel = "SID Aux Tool - WinPE USB";
        public const string RamdiskEntryLabel = "OneClick WinPE RAMDISK";
        public const string RamdiskTempFolderName = "_OneClickPE_Tmp";
        public const string RamdiskOptionsId = "{ramdiskoptions}";

        public const string GptEfiGuid = "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}";
        public const string GptRecoveryGuid = "{de94bba4-06d1-4d40-a16a-bfd50179d6ac}";
        public const string GptMsrGuid = "{e3c9e316-0b5c-4db8-817d-f92df00215ae}";
        public const string BaseInternalContainerGuid = "{00000000-0000-0000-ffff-ffffffffffff}";
        public const string UefiGlobalVariableGuid = "{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}";

        public const long MinVentoyEspSizeBytes = 16L * 1024L * 1024L;
        public const long MaxVentoyEspSizeBytes = 128L * 1024L * 1024L;
        public const long MinRamdiskExtraFreeBytes = 512L * 1024L * 1024L;

        private static readonly int[] MbrEfiFatTypeArray = new int[]
        {
            1, 4, 6, 11, 12, 14, 17, 18, 20, 22, 23, 27, 28, 30, 39, 239
        };

        public static bool IsMbrEfiFatType(int? mbrType)
        {
            if (!mbrType.HasValue) return false;
            int value = mbrType.Value;
            for (int i = 0; i < MbrEfiFatTypeArray.Length; i++)
            {
                if (MbrEfiFatTypeArray[i] == value) return true;
            }
            return false;
        }

        public static bool IsUefiFatFileSystem(string fileSystem)
        {
            if (string.IsNullOrEmpty(fileSystem)) return false;
            string fs = fileSystem.Trim();
            return string.Equals(fs, "FAT", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(fs, "FAT12", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(fs, "FAT16", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(fs, "FAT32", StringComparison.OrdinalIgnoreCase);
        }
    }

    public sealed class NativeDiskRecord
    {
        public int Number;
        public string Path;
        public string FriendlyName;
        public string PnpDeviceId;
        public string ContainerId;
        public string BusType;
        public bool UsbAncestor;
        public string ArrivalState;
        public bool IsRemovable;
        public bool IsReadOnly;
        public bool IsOnline;
        public bool NeedsFallback;
        public long Size;
        public int LogicalSectorSize;

        public NativeDiskRecord()
        {
            Number = -1;
            Path = "";
            FriendlyName = "";
            PnpDeviceId = "";
            ContainerId = "";
            BusType = "Unknown";
            ArrivalState = "Unknown";
            IsOnline = true;
        }
    }

    public sealed class NativePartitionRecord
    {
        public int PartitionNumber;
        public long Offset;
        public long Size;
        public string GptType;
        public string Guid;
        public int? MbrType;
        public bool IsActive;

        public NativePartitionRecord()
        {
            GptType = "";
            Guid = "";
        }
    }

    public sealed class NativeDiskLayout
    {
        public string PartitionStyle;
        public uint DiskSignature;
        public NativePartitionRecord[] Partitions;

        public NativeDiskLayout()
        {
            PartitionStyle = "Unknown";
            Partitions = new NativePartitionRecord[0];
        }
    }

    public sealed class NativeVolumeExtent
    {
        public int DiskNumber;
        public long Offset;

        public NativeVolumeExtent()
        {
            Offset = -1;
        }
    }

    public sealed class NativeVolumeRecord
    {
        public string VolumePath;
        public string[] AccessPaths;
        public NativeVolumeExtent[] Extents;
        public int PartitionNumber;
        public string FileSystem;
        public string FileSystemLabel;

        public NativeVolumeRecord()
        {
            VolumePath = "";
            AccessPaths = new string[0];
            Extents = new NativeVolumeExtent[0];
            FileSystem = "";
            FileSystemLabel = "";
        }
    }

    public sealed class DiskRecord
    {
        public int Number { get; set; }
        public string FriendlyName { get; set; }
        public long Size { get; set; }
        public int LogicalSectorSize { get; set; }
        public string BusType { get; set; }
        public string PartitionStyle { get; set; }
        public uint? DiskSignature { get; set; }
        public string Path { get; set; }
        public string PnpDeviceId { get; set; }
        public string ContainerId { get; set; }
        public bool UsbAncestor { get; set; }
        public string ArrivalState { get; set; }
        public bool WasPresentAtOsBoot { get; set; }
        public bool IsRemovable { get; set; }
        public bool IsReadOnly { get; set; }
        public bool IsOnline { get; set; }
        public bool IsBoot { get; set; }
        public bool IsSystem { get; set; }
        public List<string> DriveLetters { get; set; }
        public List<string> PnpTokens { get; set; }
        public bool IsVirtualDisk { get; set; }
        public bool IsSelfHostUsb { get; set; }
        public bool? MockZeroMbrSignature { get; set; }
        public List<NormalizedPartition> MockPartitions { get; set; }

        public DiskRecord()
        {
            Number = -1;
            FriendlyName = "";
            LogicalSectorSize = 512;
            BusType = "Unknown";
            PartitionStyle = "Unknown";
            Path = "";
            PnpDeviceId = "";
            ContainerId = "";
            ArrivalState = "Unknown";
            IsOnline = true;
            DriveLetters = new List<string>();
            PnpTokens = new List<string>();
        }
    }

    public sealed class NormalizedPartition
    {
        public int PartitionNumber { get; set; }
        public long? Offset { get; set; }
        public uint? DiskSignature { get; set; }
        public long Size { get; set; }
        public string DriveLetter { get; set; }
        public string VolumePath { get; set; }
        public List<string> AccessPaths { get; set; }
        public string NtDevice { get; set; }
        public string FileSystem { get; set; }
        public string FileSystemLabel { get; set; }
        public string GptType { get; set; }
        public string Guid { get; set; }
        public int? MbrType { get; set; }
        public bool IsEsp { get; set; }
        public bool IsActive { get; set; }

        public string MockProbeRoot { get; set; }
        public IBootVolumeInspector MockInspector { get; set; }

        public NormalizedPartition()
        {
            DriveLetter = "";
            VolumePath = "";
            AccessPaths = new List<string>();
            NtDevice = "";
            FileSystem = "";
            FileSystemLabel = "";
            GptType = "";
            Guid = "";
            MockProbeRoot = "";
        }
    }

    public sealed class UsbPnpInfo
    {
        public bool IsExternalUsb { get; set; }
        public bool IsInternalContainer { get; set; }
        public bool IsBridgeModel { get; set; }
        public List<string> PnpTokens { get; set; }

        public UsbPnpInfo()
        {
            PnpTokens = new List<string>();
        }
    }

    public sealed class SelfHostLocationInfo
    {
        public string SelfPath { get; set; }
        public string DriveLetter { get; set; }
        public int DiskNumber { get; set; }
        public string BusType { get; set; }

        public SelfHostLocationInfo()
        {
            SelfPath = "";
            DriveLetter = "";
            DiskNumber = -1;
            BusType = "";
        }
    }

    public sealed class DiskInventory
    {
        public List<DiskRecord> Disks { get; set; }
        public List<NativeVolumeRecord> Volumes { get; set; }
        public Dictionary<int, List<NormalizedPartition>> Partitions { get; set; }
        public bool UsedFallback { get; set; }

        public DiskInventory()
        {
            Disks = new List<DiskRecord>();
            Volumes = new List<NativeVolumeRecord>();
            Partitions = new Dictionary<int, List<NormalizedPartition>>();
        }
    }

    public sealed class ClassifiedDisksResult
    {
        public bool UsedFallback { get; set; }
        public List<DiskRecord> UsbDisks { get; set; }
        public List<DiskRecord> InternalDisks { get; set; }

        public ClassifiedDisksResult()
        {
            UsbDisks = new List<DiskRecord>();
            InternalDisks = new List<DiskRecord>();
        }
    }
}
