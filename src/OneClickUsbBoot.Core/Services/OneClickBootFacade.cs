using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public sealed class OneClickBootFacade
    {
        private static readonly Regex InternalModelNoiseRegex = new Regex(
            @"^(?i)(SATA|NVMe|PCIe|SCSI|ATA|Gen\d|3\.2Gen\d|\d+(\.\d+)?|\d+\s*[KMGT]B|\d+G|SSD|HDD|Disk|Drive|Device)$",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private readonly DiskInventoryService _diskService;
        private readonly UsbClassifierService _usbClassifier;
        private readonly VendorBiosService _biosService;
        private readonly UefiBootService _uefiBootService;
        private readonly RamdiskBootService _ramdiskBootService;
        private readonly IProcessRunner _processRunner;

        public OneClickBootFacade()
        {
            Win32ProcessRunner proc = new Win32ProcessRunner();
            Win32FirmwareProvider fw = new Win32FirmwareProvider();
            Win32AuthenticodeVerifier sig = new Win32AuthenticodeVerifier();
            Win32StorageBackend storage = new Win32StorageBackend();

            _processRunner = proc;
            _diskService = new DiskInventoryService(storage, proc, sig);
            _usbClassifier = new UsbClassifierService(_diskService, sig);
            _biosService = new VendorBiosService(new Win32BiosEnvironmentSource(fw), _diskService, proc);
            _uefiBootService = new UefiBootService(_diskService, fw, proc);
            _ramdiskBootService = new RamdiskBootService(new Win32RamdiskFileSystem(_diskService), proc);
        }

        public OneClickBootFacade(
            DiskInventoryService diskService,
            UsbClassifierService usbClassifier,
            VendorBiosService biosService,
            UefiBootService uefiBootService,
            RamdiskBootService ramdiskBootService,
            IProcessRunner processRunner)
        {
            _processRunner = processRunner ?? new Win32ProcessRunner();
            _diskService = diskService ?? new DiskInventoryService();
            _usbClassifier = usbClassifier ?? new UsbClassifierService(_diskService, null);
            _biosService = biosService ?? new VendorBiosService(null, _diskService, _processRunner);
            _uefiBootService = uefiBootService ?? new UefiBootService(_diskService, null, _processRunner);
            _ramdiskBootService = ramdiskBootService ?? new RamdiskBootService(null, _processRunner);
        }

        public DiskInventoryService DiskService { get { return _diskService; } }
        public UsbClassifierService UsbClassifier { get { return _usbClassifier; } }
        public VendorBiosService BiosService { get { return _biosService; } }
        public UefiBootService UefiBoot { get { return _uefiBootService; } }
        public RamdiskBootService RamdiskBoot { get { return _ramdiskBootService; } }

        /// <summary>
        /// Performs safe startup housekeeping in normal Windows (SystemDrive != X:):
        /// removes stale "OneClick WinPE RAMDISK" BCD entries and C:\_OneClickPE_Tmp folder.
        /// </summary>
        public RamdiskCleanupResult CleanupStaleStartupArtifacts()
        {
            return _ramdiskBootService.CleanupStaleRamdiskArtifacts();
        }

        public UsbBootSnapshot CaptureSnapshot(BootExecutionOptions options)
        {
            if (options == null) options = new BootExecutionOptions();

            SystemHardwareInfo sysInfo = _biosService.GetSystemInfo();
            ProcessRunResult bcdRes = _processRunner.Run("bcdedit.exe", "/enum firmware", null, 30000, null);
            List<BcdEntry> entries = bcdRes.ExitCode == 0
                ? UsbClassifierService.ParseBcdEntries(bcdRes.Lines)
                : new List<BcdEntry>();

            bool isWinPE = string.Equals(_diskService.StorageBackend.GetSystemDrive().Trim().TrimEnd('\\'), "X:", StringComparison.OrdinalIgnoreCase);
            DiskInventory inventory = _diskService.GetDiskInventory();
            ClassifiedDisksResult diskSplit = _diskService.GetClassifiedDisks(isWinPE, inventory);
            List<DiskRecord> usbDisks = new List<DiskRecord>(diskSplit.UsbDisks);
            List<DiskRecord> internalDisks = new List<DiskRecord>(diskSplit.InternalDisks);

            if (options.TargetDisk >= 0)
            {
                for (int i = 0; i < usbDisks.Count; i++)
                {
                    if (usbDisks[i].Number != options.TargetDisk)
                        internalDisks.Add(usbDisks[i]);
                }
                usbDisks = usbDisks.Where(delegate(DiskRecord d) { return d.Number == options.TargetDisk; }).ToList();
            }

            List<string> internalDrivePatterns = new List<string>();
            List<string> internalModelPatterns = new List<string>();
            for (int i = 0; i < internalDisks.Count; i++)
            {
                DiskRecord idisk = internalDisks[i];
                if (idisk == null) continue;
                if (!string.IsNullOrEmpty(idisk.FriendlyName))
                {
                    string iClean = UsbClassifierService.CleanDiskModelName(idisk.FriendlyName);
                    if (iClean.Length >= 4) internalModelPatterns.Add(Regex.Escape(iClean));
                    string[] toks = Regex.Split(iClean, @"[\s_-]+");
                    for (int t = 0; t < toks.Length; t++)
                    {
                        string itok = toks[t];
                        if (itok.Length >= 5 && Regex.IsMatch(itok, @"\d") && !InternalModelNoiseRegex.IsMatch(itok))
                        {
                            internalModelPatterns.Add(Regex.Escape(itok));
                        }
                    }
                }

                List<NormalizedPartition> iParts = _diskService.GetDiskPartitionsNormalized(idisk.Number, inventory);
                for (int p = 0; p < iParts.Count; p++)
                {
                    internalDrivePatterns.AddRange(_usbClassifier.GetPartitionDevicePatterns(iParts[p]));
                }
            }

            bool allowDiskpartHiddenMount = options.ProbeHiddenPartitions && !options.StatusOnly && !options.DryRun;
            PhysicalUsbInspectionResult usbInfo = _usbClassifier.GetPhysicalUsbInfo(usbDisks, internalDisks, allowDiskpartHiddenMount, inventory);

            List<MatchedNvramEntry> matchedEntries = new List<MatchedNvramEntry>();
            if (usbDisks.Count > 0)
            {
                List<UsbDiskBootInfo> bootOnlyUsbs = usbInfo.PhysicalUsbList
                    .Where(delegate(UsbDiskBootInfo u) { return u.IsBootable; })
                    .ToList();

                IList<string> matchDrvPats = bootOnlyUsbs.Count == 1 ? bootOnlyUsbs[0].DevicePatterns : usbInfo.UsbDrivePatterns;
                IList<string> matchModPats = bootOnlyUsbs.Count == 1 ? bootOnlyUsbs[0].ModelPatterns : usbInfo.UsbStrictModelPatterns;
                IList<string> matchPrtPats = options.TargetDisk >= 0
                    ? (IList<string>)new List<string>()
                    : (bootOnlyUsbs.Count == 1 ? bootOnlyUsbs[0].PartPatterns : usbInfo.UsbPartPatterns);
                bool allowGenericFallback = (options.TargetDisk < 0 && usbInfo.AnyEfiReadyUsb);

                matchedEntries = UsbClassifierService.FindMatchedUsbNvramEntries(
                    entries,
                    internalDrivePatterns,
                    matchDrvPats,
                    matchModPats,
                    matchPrtPats,
                    allowGenericFallback,
                    internalModelPatterns);

                if (bootOnlyUsbs.Count == 1 &&
                    UsbClassifierService.TestPreviousDirectBootBounceBack(entries, bootOnlyUsbs[0], matchedEntries.Count))
                {
                    bootOnlyUsbs[0].PreviousDirectBootSkipped = true;
                }
            }

            BiosDiagnostics diag = _biosService.GetBiosDiagnostics(sysInfo, usbDisks, entries, matchedEntries.Count, bcdRes.ExitCode == 0, inventory);
            UsbBootDecision decision = UsbBootDecisionEngine.Resolve(sysInfo, diag, usbInfo, matchedEntries, usbDisks.Count, options);

            if (options.TargetDisk >= 0 && usbDisks.Count == 0)
            {
                decision.ReasonCode = "TARGET_USB_NOT_FOUND";
                decision.Detail = "Disk " + options.TargetDisk + " is not a detected USB disk.";
            }

            UsbBootSnapshot snap = new UsbBootSnapshot();
            snap.TargetDisk = options.TargetDisk >= 0 ? (int?)options.TargetDisk : null;
            snap.SysInfo = sysInfo;
            snap.BiosDiag = diag;
            snap.UsbDisks = usbDisks;
            snap.UsbInfo = usbInfo;
            snap.MatchedEntries = matchedEntries;
            snap.Decision = decision;
            return snap;
        }

        public OneClickBootExecutionResult Execute(BootExecutionOptions options)
        {
            if (options == null) options = new BootExecutionOptions();
            if (!options.DryRun && !options.StatusOnly)
            {
                _ramdiskBootService.CleanupStaleRamdiskArtifacts();
            }
            UsbBootSnapshot snap = CaptureSnapshot(options);
            return ExecuteFromSnapshot(snap, options);
        }

        public OneClickBootExecutionResult ExecuteFromSnapshot(UsbBootSnapshot snapshot, BootExecutionOptions options)
        {
            OneClickBootExecutionResult res = new OneClickBootExecutionResult();
            if (options == null) options = new BootExecutionOptions();
            if (snapshot == null || snapshot.Decision == null)
            {
                res.Error = "MISSING_SNAPSHOT";
                return res;
            }

            UsbBootDecision decision = snapshot.Decision;
            res.Decision = decision;

            if (options.StatusOnly || options.DryRun)
            {
                res.Success = decision.Rule != 1;
                res.Method = decision.DirectBootPath;
                res.UsedRamdisk = decision.UseRamdisk;
                res.FallbackAction = decision.Action;
                return res;
            }

            if (_ramdiskBootService.IsWinPeEnvironment())
            {
                res.Success = false;
                res.Error = "ALREADY_IN_WINPE";
                return res;
            }

            bool isUefiOs = snapshot.BiosDiag != null && snapshot.BiosDiag.BootMode != null && snapshot.BiosDiag.BootMode.IsUefi;

            // Explicit --ramdisk override
            if (options.ForceRamdisk)
            {
                if (options.DisableRamdisk || decision.TargetUsb == null || decision.Rule == 1 || decision.Rule == 3 ||
                    !RamdiskBootService.IsEligibleWinPeUsb(decision.TargetUsb))
                {
                    res.Success = false;
                    res.Error = "RAMDISK_INCOMPATIBLE_MEDIA";
                    return res;
                }

                RamdiskSetupResult forcedRam = _ramdiskBootService.SetupWinPeRamdiskBoot(decision.TargetUsb, isUefiOs, false);
                res.Registered = forcedRam.Success;
                res.UsedRamdisk = forcedRam.Success;
                res.UnsafeToReboot = forcedRam.UnsafeToReboot;
                res.Method = forcedRam.Success ? "WinPE RAMDISK (C:)" : "";
                res.Error = forcedRam.Error;
                if (forcedRam.Success && options.Reboot)
                {
                    TriggerSafeReboot("/r /f /t 0", res);
                }
                else
                {
                    res.Success = forcedRam.Success;
                }
                return res;
            }

            if (decision.Rule == 1)
            {
                res.Success = false;
                res.FallbackAction = BootActions.WarnNoUsb;
                res.Error = decision.ReasonCode;
                return res;
            }

            if (decision.Rule == 3)
            {
                res.Success = false;
                res.FallbackAction = decision.Action;
                return res;
            }

            if (decision.Rule == 2)
            {
                UefiDirectSetupResult uefiRes = _uefiBootService.ExecuteFourStageDirectBoot(snapshot.SysInfo, decision);
                if (uefiRes.Success)
                {
                    res.Registered = true;
                    res.UsedRamdisk = false;
                    res.Method = uefiRes.Method;
                    if (options.Reboot)
                    {
                        TriggerSafeReboot("/r /f /t 0", res);
                    }
                    else
                    {
                        res.Success = true;
                    }
                    return res;
                }

                if (uefiRes.UnsafeToReboot)
                {
                    res.Success = false;
                    res.UnsafeToReboot = true;
                    res.Error = uefiRes.Error;
                    return res;
                }

                // Automatic fallback to WinPE C: RAMDISK when all 4 UEFI NVRAM/BCD stages failed
                if (!options.DisableRamdisk && RamdiskBootService.IsEligibleWinPeUsb(decision.TargetUsb))
                {
                    RamdiskSetupResult fbRam = _ramdiskBootService.SetupWinPeRamdiskBoot(decision.TargetUsb, isUefiOs, false);
                    if (fbRam.Success)
                    {
                        res.Registered = true;
                        res.UsedRamdisk = true;
                        res.Method = "WinPE RAMDISK (C:)";
                        if (options.Reboot)
                        {
                            TriggerSafeReboot("/r /f /t 0", res);
                        }
                        else
                        {
                            res.Success = true;
                        }
                        return res;
                    }
                    if (fbRam.UnsafeToReboot)
                    {
                        res.Success = false;
                        res.UnsafeToReboot = true;
                        res.Error = uefiRes.Error + "; " + fbRam.Error;
                        return res;
                    }
                    res.Error = (uefiRes.Error + "; RAMDISK fallback: " + fbRam.Error).TrimStart(';', ' ');
                }
                else
                {
                    res.Error = uefiRes.Error;
                }

                res.Success = false;
                res.FallbackAction = decision.CanBootMenu ? BootActions.BootMenu : BootActions.BiosSetup;
                return res;
            }

            // Rule 4: BIOS restriction (Legacy MBR OS, Fast Boot, Secure Boot block, etc.)
            // Automatically switch to C: RAMDISK for eligible WinPE/PhoenixPE USBs!
            if (!options.DisableRamdisk && RamdiskBootService.IsEligibleWinPeUsb(decision.TargetUsb))
            {
                RamdiskSetupResult r4Ram = _ramdiskBootService.SetupWinPeRamdiskBoot(decision.TargetUsb, isUefiOs, false);
                if (r4Ram.Success)
                {
                    res.Registered = true;
                    res.UsedRamdisk = true;
                    res.Method = "WinPE RAMDISK (C:)";
                    if (options.Reboot)
                    {
                        TriggerSafeReboot("/r /f /t 0", res);
                    }
                    else
                    {
                        res.Success = true;
                    }
                    return res;
                }
                if (r4Ram.UnsafeToReboot)
                {
                    res.Success = false;
                    res.UnsafeToReboot = true;
                    res.Error = r4Ram.Error;
                    return res;
                }
                res.Error = r4Ram.Error;
            }

            res.Success = false;
            res.FallbackAction = BootActions.BiosSetup;
            return res;
        }

        private void TriggerSafeReboot(string shutdownArgs, OneClickBootExecutionResult targetResult)
        {
            string sysRoot = Environment.GetEnvironmentVariable("SystemRoot");
            if (string.IsNullOrEmpty(sysRoot)) sysRoot = @"C:\Windows";
            string shExe = Path.Combine(sysRoot, @"System32\shutdown.exe");

            ProcessRunResult r = _processRunner.Run(shExe, shutdownArgs, null, 30000, null);
            targetResult.RebootTriggered = true;
            targetResult.RebootExitCode = r.ExitCode;
            targetResult.Success = (r.ExitCode == 0);
            if (r.ExitCode != 0)
            {
                targetResult.Error = string.Join(" ", r.Lines.Where(delegate(string s) { return !string.IsNullOrWhiteSpace(s); })).Trim();
            }
        }

        public static string SerializeSnapshotToJson(UsbBootSnapshot snapshot)
        {
            if (snapshot == null) return "{}";
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            serializer.MaxJsonLength = int.MaxValue;
            return serializer.Serialize(snapshot);
        }
    }
}
