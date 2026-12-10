using System;
using System.Collections.Generic;

namespace OneClickUsbBoot.Core.Models
{
    public sealed class HospitalModelProfile
    {
        public string EffectiveVendor { get; set; }
        public string AssetCode { get; set; }
        public int AssetYear { get; set; }
        public string GenFamily { get; set; }
        public string ModelName { get; set; }

        public HospitalModelProfile()
        {
            EffectiveVendor = "";
            AssetCode = "";
            AssetYear = -1;
            GenFamily = "";
            ModelName = "";
        }
    }

    public sealed class SystemHardwareInfo
    {
        public string Vendor { get; set; }
        public string HintVendor { get; set; }
        public string ModelName { get; set; }
        public string AssetCode { get; set; }
        public int AssetYear { get; set; }
        public string GenFamily { get; set; }
        public string CpuName { get; set; }
        public string ComputerName { get; set; }
        public string RawVendor { get; set; }
        public string BiosVersion { get; set; }
        public string BiosHint { get; set; }
        public string BiosGuideShort { get; set; }
        public string BootMenuKey { get; set; }
        public string BiosSetupKey { get; set; }
        public string BiosSaveKey { get; set; }
        public string BiosShortAction { get; set; }

        public SystemHardwareInfo()
        {
            Vendor = "Standard";
            HintVendor = "Standard";
            ModelName = "Desktop PC";
            AssetCode = "";
            AssetYear = -1;
            GenFamily = "";
            CpuName = "";
            ComputerName = "";
            RawVendor = "";
            BiosVersion = "";
            BiosHint = "";
            BiosGuideShort = "";
            BootMenuKey = "F12/F11/F9";
            BiosSetupKey = "F2/Del";
            BiosSaveKey = "F10";
            BiosShortAction = "";
        }
    }

    public sealed class BootModeDiagnostics
    {
        public bool IsUefi { get; set; }
        public string Mode { get; set; }
        public string Confidence { get; set; }
        public string ApiSignal { get; set; }
        public string BcdSignal { get; set; }
        public string RegSignal { get; set; }
        public string DiskSignal { get; set; }
        public bool CanBootMenu { get; set; }
        public List<string> Signals { get; set; }

        public BootModeDiagnostics()
        {
            Mode = "Unknown";
            Confidence = "Unverifiable";
            ApiSignal = "Unknown";
            BcdSignal = "Unknown";
            RegSignal = "Unknown";
            DiskSignal = "Unknown";
            Signals = new List<string>();
        }
    }

    public sealed class VendorBiosSettingItem
    {
        public string Name { get; set; }
        public string AttributeName { get; set; }
        public string CurrentValue { get; set; }
        public string AttributeValue { get; set; }
        public string Value { get; set; }
        public string CurrentSetting { get; set; }
        public string[] PossibleValues { get; set; }
        public string[] PossibleValuesDescription { get; set; }

        public VendorBiosSettingItem()
        {
            Name = "";
            AttributeName = "";
            CurrentValue = "";
            AttributeValue = "";
            Value = "";
            CurrentSetting = "";
        }
    }

    public sealed class VendorWmiEvalResult
    {
        public string UsbState { get; set; }
        public string UsbDetail { get; set; }
        public bool FastBootWarn { get; set; }
        public string FastBootDetail { get; set; }
        public string FastBootMode { get; set; }
        public string SecureBootWmi { get; set; }
        public bool ThirdPartyCaDisabled { get; set; }
        public bool PortWarn { get; set; }
        public string PortDetail { get; set; }
        public List<string> Evidence { get; set; }

        public VendorWmiEvalResult()
        {
            UsbState = "Unknown";
            UsbDetail = "";
            FastBootDetail = "";
            FastBootMode = "";
            SecureBootWmi = "Unavailable";
            PortDetail = "";
            Evidence = new List<string>();
        }
    }

    public sealed class SecureBootCrossCheckResult
    {
        public string State { get; set; }
        public bool IsOnOrRisk { get; set; }
        public string Confidence { get; set; }
        public List<string> Signals { get; set; }

        public SecureBootCrossCheckResult()
        {
            State = "Unknown";
            Confidence = "Unverifiable";
            Signals = new List<string>();
        }
    }

    public sealed class BiosCrossCheckVerdict
    {
        public string UsbBootState { get; set; }
        public string UsbBootConfidence { get; set; }
        public string UsbBootDetail { get; set; }
        public bool HasSignalConflict { get; set; }
        public bool IsConfirmedBlocked { get; set; }

        public BiosCrossCheckVerdict()
        {
            UsbBootState = "Unknown";
            UsbBootConfidence = "Unverifiable";
            UsbBootDetail = "";
        }
    }

    public sealed class BiosDiagnostics
    {
        public BootModeDiagnostics BootMode { get; set; }
        public bool FirmwareEnumOk { get; set; }
        public bool SecureBoot { get; set; }
        public string SecureBootState { get; set; }
        public string SecureBootConfidence { get; set; }
        public bool ThirdPartyUefiCaDisabled { get; set; }
        public string UsbBootState { get; set; }
        public string UsbBootConfidence { get; set; }
        public string UsbBootDetail { get; set; }
        public bool HasSignalConflict { get; set; }
        public bool IsConfirmedBlocked { get; set; }
        public bool FastBootWarn { get; set; }
        public string FastBootDetail { get; set; }
        public bool PortWarn { get; set; }
        public string PortDetail { get; set; }
        public bool CanBootMenu { get; set; }
        public string BiosHint { get; set; }
        public string BiosGuideShort { get; set; }
        public List<string> Evidence { get; set; }

        public BiosDiagnostics()
        {
            BootMode = new BootModeDiagnostics();
            FirmwareEnumOk = true;
            SecureBootState = "Unknown";
            SecureBootConfidence = "Unverifiable";
            UsbBootState = "Unknown";
            UsbBootConfidence = "Unverifiable";
            UsbBootDetail = "";
            FastBootDetail = "";
            PortDetail = "";
            BiosHint = "";
            BiosGuideShort = "";
            Evidence = new List<string>();
        }
    }
}
