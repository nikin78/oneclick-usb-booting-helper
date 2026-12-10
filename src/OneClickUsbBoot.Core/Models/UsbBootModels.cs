using System;
using System.Collections.Generic;

namespace OneClickUsbBoot.Core.Models
{
    public static class EfiSignatureStatus
    {
        public const string Unknown = "Unknown";
        public const string Unsigned = "Unsigned";
        public const string SignedUefiCa = "SignedUefiCa";
        public const string SignedWindowsPca = "SignedWindowsPca";
    }

    public static class BootMediaProfiles
    {
        public const string None = "";
        public const string Ventoy = "Ventoy";
        public const string StandardWinPE = "StandardWinPE";
        public const string RufusUefiNtfs = "RufusUefiNtfs";
        public const string LinuxLiveOrGrub = "LinuxLiveOrGrub";
        public const string WindowsToGo = "WindowsToGo";
        public const string MultiOsBootManager = "MultiOsBootManager";
        public const string LegacyMbrOnly = "LegacyMbrOnly";
    }

    public interface IBootVolumeInspector
    {
        string SourceTag { get; }
        string FileSystem { get; }
        string VolumeLabel { get; }
        string MountedRootPath { get; }
        bool FileExists(string relativePath);
        bool DirectoryExists(string relativePath);
        string[] GetDirectories(string relativePath);
        string[] GetFiles(string relativePath, string searchPattern);
        long GetFileLength(string relativePath);
        byte[] ReadFileBytes(string relativePath, int maxBytes);
        string GetEfiSignatureStatus(string relativePath);
    }

    public sealed class BcdEntry
    {
        public string Identifier { get; set; }
        public string Description { get; set; }
        public string Path { get; set; }
        public string Device { get; set; }
        public string OsDevice { get; set; }
        public string RamdiskSdiDevice { get; set; }
        public string RamdiskSdiPath { get; set; }
        public string WinPe { get; set; }
        public string BootSequence { get; set; }
        public List<string> BootSequenceIds { get; set; }
        public List<string> DisplayOrderIds { get; set; }
        public bool BootSequenceReadable { get; set; }

        public BcdEntry()
        {
            Identifier = "";
            Description = "";
            Path = "";
            Device = "";
            OsDevice = "";
            RamdiskSdiDevice = "";
            RamdiskSdiPath = "";
            WinPe = "";
            BootSequence = "";
            BootSequenceIds = new List<string>();
            DisplayOrderIds = new List<string>();
            BootSequenceReadable = true;
        }
    }

    public sealed class MatchedNvramEntry
    {
        public string Identifier { get; set; }
        public string Description { get; set; }
        public string Device { get; set; }
        public string Path { get; set; }
        public int MatchTier { get; set; }
        public string MatchTag { get; set; }
        public bool IsExact { get; set; }

        public MatchedNvramEntry()
        {
            Identifier = "";
            Description = "";
            Device = "";
            Path = "";
            MatchTag = "";
        }
    }

    public sealed class UsbBootRootSignals
    {
        public bool VentoyData { get; set; }
        public bool VentoyEspMarkers { get; set; }
        public bool VentoySecureBootMarkers { get; set; }
        public bool RufusShim { get; set; }
        public bool LinuxPayload { get; set; }
        public bool HasGrub { get; set; }
        public string LinuxShimPath { get; set; }
        public string WindowsManagerPath { get; set; }
        public bool HasWindowsBcd { get; set; }
        public bool WindowsPayload { get; set; }
        public bool HasDirectBootWim { get; set; }
        public string BootWimRelativePath { get; set; }
        public long BootWimSizeBytes { get; set; }
        public bool HasBootSdi { get; set; }
        public string BootSdiRelativePath { get; set; }
        public bool HasWindowsInstallImage { get; set; }
        public bool HasIsoOrWimImages { get; set; }

        public UsbBootRootSignals()
        {
            LinuxShimPath = "";
            WindowsManagerPath = "";
            BootWimRelativePath = "";
            BootSdiRelativePath = "";
        }
    }

    public sealed class UsbDiskBootInfo
    {
        public int DiskNumber { get; set; }
        public string Model { get; set; }
        public string DisplayLabel { get; set; }
        public string PeVolumeLabel { get; set; }
        public string SizeGB { get; set; }
        public string DriveSummary { get; set; }
        public string Partitions { get; set; }
        public List<string> DevicePatterns { get; set; }
        public List<string> ModelPatterns { get; set; }
        public List<string> PartPatterns { get; set; }
        public bool IsSelfHostUsb { get; set; }
        public string ArrivalState { get; set; }
        public bool WasPresentAtOsBoot { get; set; }
        public bool HasZeroMbrSignature { get; set; }
        public string PartitionStyle { get; set; }
        public bool IsEspPayloadPair { get; set; }
        public bool PreviousDirectBootSkipped { get; set; }
        public bool IsBootable { get; set; }
        public bool IsUefiBootable { get; set; }
        public bool IsLegacyBootable { get; set; }
        public bool HasFatBootPartition { get; set; }
        public string BestBootFs { get; set; }
        public bool IsEfiReady { get; set; }
        public bool CanDirectEfiBoot { get; set; }
        public bool IsMultiBoot { get; set; }
        public string MultiBootReason { get; set; }
        public string BootMediaProfile { get; set; }
        public string BootMediaDetail { get; set; }
        public string SecureBootSignStatus { get; set; }
        public bool VentoySecureBootMarkers { get; set; }
        public string LinuxShimEfiRelPath { get; set; }
        public string LinuxShimSignStatus { get; set; }
        public int BestBootPartNum { get; set; }
        public long? BestBootPartOffset { get; set; }
        public long? BestBootPartSize { get; set; }
        public int? BestBootMbrType { get; set; }
        public uint? BestBootDiskSignature { get; set; }
        public string BestBootPartGuid { get; set; }
        public string BestBootPartDisplay { get; set; }
        public string BestBootDevice { get; set; }
        public string BestBootNtDevice { get; set; }
        public List<string> BestPartPatterns { get; set; }
        public string BestEfiRelPath { get; set; }
        public string FallbackBootDevice { get; set; }
        public string FallbackBootNtDevice { get; set; }
        public string FallbackEfiRelPath { get; set; }
        public List<int> CandidatePartNums { get; set; }
        public bool IsVentoy { get; set; }
        public bool IsUefiNtfs { get; set; }
        public bool IsReadOnly { get; set; }
        public bool UsedRawFatProbe { get; set; }

        public bool HasDirectBootWim { get; set; }
        public int BootWimPartNum { get; set; }
        public string BootWimSourcePath { get; set; }
        public long BootWimSizeBytes { get; set; }
        public string BootSdiSourcePath { get; set; }
        public bool HasWindowsInstallImage { get; set; }
        public bool IsWinPeRamdiskCompatible { get; set; }

        public UsbDiskBootInfo()
        {
            DiskNumber = -1;
            Model = "";
            DisplayLabel = "";
            PeVolumeLabel = "";
            SizeGB = "";
            DriveSummary = "";
            Partitions = "";
            DevicePatterns = new List<string>();
            ModelPatterns = new List<string>();
            PartPatterns = new List<string>();
            ArrivalState = "Unknown";
            PartitionStyle = "Unknown";
            BestBootFs = "";
            MultiBootReason = "";
            BootMediaProfile = "";
            BootMediaDetail = "";
            SecureBootSignStatus = EfiSignatureStatus.Unknown;
            LinuxShimEfiRelPath = "";
            LinuxShimSignStatus = EfiSignatureStatus.Unknown;
            BestBootPartGuid = "";
            BestBootPartDisplay = "";
            BestBootDevice = "";
            BestBootNtDevice = "";
            BestPartPatterns = new List<string>();
            BestEfiRelPath = "";
            FallbackBootDevice = "";
            FallbackBootNtDevice = "";
            FallbackEfiRelPath = "";
            CandidatePartNums = new List<int>();
            BootWimSourcePath = "";
            BootSdiSourcePath = "";
        }
    }

    public sealed class PhysicalUsbInspectionResult
    {
        public List<UsbDiskBootInfo> PhysicalUsbList { get; set; }
        public List<string> UsbDrivePatterns { get; set; }
        public List<string> UsbStrictModelPatterns { get; set; }
        public List<string> UsbPartPatterns { get; set; }
        public bool AnyEfiReadyUsb { get; set; }
        public bool AnyDirectBootUsb { get; set; }
        public bool IsVentoy { get; set; }
        public bool IsUefiNtfs { get; set; }

        public PhysicalUsbInspectionResult()
        {
            PhysicalUsbList = new List<UsbDiskBootInfo>();
            UsbDrivePatterns = new List<string>();
            UsbStrictModelPatterns = new List<string>();
            UsbPartPatterns = new List<string>();
        }
    }

    public sealed class DirectUsbBootPlan
    {
        public MatchedNvramEntry PreferredNative { get; set; }
        public List<MatchedNvramEntry> OtherNative { get; set; }
        public string Method { get; set; }
        public List<string> FallbackMethods { get; set; }
        public string VariableMethod { get; set; }

        public DirectUsbBootPlan()
        {
            OtherNative = new List<MatchedNvramEntry>();
            Method = "";
            FallbackMethods = new List<string>();
            VariableMethod = "";
        }
    }
}
