using System;
using System.Collections.Generic;

namespace OneClickUsbBoot.Core.Models
{
    public static class BootActions
    {
        public const string WarnNoUsb = "WARN_NO_USB";
        public const string DirectUsbBoot = "DIRECT_USB_BOOT";
        public const string BootMenu = "BOOT_MENU";
        public const string BiosSetup = "BIOS_SETUP";
        public const string RamdiskWinPeBoot = "RAMDISK_WINPE_BOOT";
    }

    public sealed class BootExecutionOptions
    {
        public bool ProbeHiddenPartitions { get; set; }
        public int TargetDisk { get; set; }
        public bool DryRun { get; set; }
        public bool StatusOnly { get; set; }
        public bool Reboot { get; set; }
        public bool ForceRamdisk { get; set; }
        public bool DisableRamdisk { get; set; }
        public int DelaySeconds { get; set; }

        public BootExecutionOptions()
        {
            ProbeHiddenPartitions = true;
            TargetDisk = -1;
            DelaySeconds = 7;
        }
    }

    public sealed class UsbBootDecision
    {
        public int Rule { get; set; }
        public string Action { get; set; }
        public UsbDiskBootInfo TargetUsb { get; set; }
        public List<MatchedNvramEntry> MatchedNvram { get; set; }
        public bool CanBootMenu { get; set; }
        public string DirectBootPath { get; set; }
        public List<string> DirectBootFallbacks { get; set; }
        public bool CanFallbackToRamdisk { get; set; }
        public bool UseRamdisk { get; set; }
        public string ReasonCode { get; set; }
        public string Title { get; set; }
        public string Detail { get; set; }
        public List<UsbDiskBootInfo> BootDisks { get; set; }

        public UsbBootDecision()
        {
            Action = "";
            MatchedNvram = new List<MatchedNvramEntry>();
            DirectBootPath = "";
            DirectBootFallbacks = new List<string>();
            ReasonCode = "";
            Title = "";
            Detail = "";
            BootDisks = new List<UsbDiskBootInfo>();
        }
    }

    public sealed class ProcessRunResult
    {
        public int ExitCode { get; set; }
        public string StdOut { get; set; }
        public string StdErr { get; set; }
        public List<string> Lines { get; set; }

        public ProcessRunResult()
        {
            ExitCode = -1;
            StdOut = "";
            StdErr = "";
            Lines = new List<string>();
        }
    }

    public sealed class BootSequenceWriteResult
    {
        public bool Success { get; set; }
        public bool UnsafeToReboot { get; set; }
        public string Error { get; set; }

        public BootSequenceWriteResult()
        {
            Error = "";
        }
    }

    public sealed class UefiDirectSetupResult
    {
        public bool Success { get; set; }
        public string Method { get; set; }
        public string Guid { get; set; }
        public string Slot { get; set; }
        public string Device { get; set; }
        public string Path { get; set; }
        public bool StoreUnavailable { get; set; }
        public bool UnsafeToReboot { get; set; }
        public string Error { get; set; }

        public UefiDirectSetupResult()
        {
            Method = "";
            Guid = "";
            Slot = "";
            Device = "";
            Path = "";
            Error = "";
        }
    }

    public sealed class RamdiskSetupResult
    {
        public bool Success { get; set; }
        public string Guid { get; set; }
        public string StagedWimPath { get; set; }
        public string StagedSdiPath { get; set; }
        public bool UnsafeToReboot { get; set; }
        public string ReasonCode { get; set; }
        public string Error { get; set; }

        public RamdiskSetupResult()
        {
            Guid = "";
            StagedWimPath = "";
            StagedSdiPath = "";
            ReasonCode = "";
            Error = "";
        }
    }

    public sealed class RamdiskCleanupResult
    {
        public bool Executed { get; set; }
        public bool SkippedInWinPe { get; set; }
        public List<string> RemovedBcdGuids { get; set; }
        public bool RemovedTempFolder { get; set; }
        public List<string> Errors { get; set; }

        public RamdiskCleanupResult()
        {
            RemovedBcdGuids = new List<string>();
            Errors = new List<string>();
        }
    }

    public sealed class OneClickBootExecutionResult
    {
        public bool Success { get; set; }
        public bool Registered { get; set; }
        public bool UsedRamdisk { get; set; }
        public string Method { get; set; }
        public string FallbackAction { get; set; }
        public bool UnsafeToReboot { get; set; }
        public bool RebootTriggered { get; set; }
        public int RebootExitCode { get; set; }
        public string Error { get; set; }
        public UsbBootDecision Decision { get; set; }

        public OneClickBootExecutionResult()
        {
            Method = "";
            FallbackAction = "";
            Error = "";
        }
    }

    public sealed class UsbBootSnapshot
    {
        public string EngineVersion { get; set; }
        public string ApiVersion { get; set; }
        public int? TargetDisk { get; set; }
        public SystemHardwareInfo SysInfo { get; set; }
        public BiosDiagnostics BiosDiag { get; set; }
        public List<DiskRecord> UsbDisks { get; set; }
        public PhysicalUsbInspectionResult UsbInfo { get; set; }
        public List<MatchedNvramEntry> MatchedEntries { get; set; }
        public UsbBootDecision Decision { get; set; }

        public UsbBootSnapshot()
        {
            EngineVersion = BootConstants.EngineVersion;
            ApiVersion = BootConstants.ApiVersion;
            SysInfo = new SystemHardwareInfo();
            BiosDiag = new BiosDiagnostics();
            UsbDisks = new List<DiskRecord>();
            UsbInfo = new PhysicalUsbInspectionResult();
            MatchedEntries = new List<MatchedNvramEntry>();
            Decision = new UsbBootDecision();
        }
    }
}
