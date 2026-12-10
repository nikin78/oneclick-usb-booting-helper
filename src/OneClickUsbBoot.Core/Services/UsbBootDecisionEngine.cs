using System;
using System.Collections.Generic;
using System.Linq;
using OneClickUsbBoot.Core.Models;

namespace OneClickUsbBoot.Core.Services
{
    public static class UsbBootDecisionEngine
    {
        public static UsbBootDecision Resolve(
            SystemHardwareInfo sysInfo,
            BiosDiagnostics diag,
            PhysicalUsbInspectionResult usbInfo,
            IList<MatchedNvramEntry> matchedEntries,
            int rawUsbDiskCount)
        {
            return Resolve(sysInfo, diag, usbInfo, matchedEntries, rawUsbDiskCount, null);
        }

        public static UsbBootDecision Resolve(
            SystemHardwareInfo sysInfo,
            BiosDiagnostics diag,
            PhysicalUsbInspectionResult usbInfo,
            IList<MatchedNvramEntry> matchedEntries,
            int rawUsbDiskCount,
            BootExecutionOptions options)
        {
            if (options == null) options = new BootExecutionOptions();

            List<UsbDiskBootInfo> allUsbs = (usbInfo != null && usbInfo.PhysicalUsbList != null)
                ? new List<UsbDiskBootInfo>(usbInfo.PhysicalUsbList)
                : new List<UsbDiskBootInfo>();

            List<UsbDiskBootInfo> bootableUsbs = allUsbs
                .Where(delegate(UsbDiskBootInfo u) { return u != null && u.IsBootable; })
                .ToList();

            List<MatchedNvramEntry> cleanMatches = new List<MatchedNvramEntry>();
            if (matchedEntries != null)
            {
                for (int i = 0; i < matchedEntries.Count; i++)
                {
                    if (matchedEntries[i] != null) cleanMatches.Add(matchedEntries[i]);
                }
            }

            if (bootableUsbs.Count == 0 && allUsbs.Count == 1 &&
                cleanMatches.Any(delegate(MatchedNvramEntry m) { return m.IsExact; }))
            {
                allUsbs[0].IsBootable = true;
                allUsbs[0].IsUefiBootable = true;
                allUsbs[0].BootMediaProfile = BootMediaProfiles.StandardWinPE;
                allUsbs[0].BootMediaDetail = "Firmware entry";
                bootableUsbs.Add(allUsbs[0]);
            }

            if (bootableUsbs.Count == 1)
            {
                UsbDiskBootInfo single = bootableUsbs[0];
                if (!single.IsMultiBoot && !single.IsUefiNtfs && !single.IsVentoy &&
                    single.BootMediaProfile != BootMediaProfiles.WindowsToGo &&
                    !single.IsEspPayloadPair)
                {
                    List<MatchedNvramEntry> exactMatches = cleanMatches
                        .Where(delegate(MatchedNvramEntry m) { return m.IsExact && UsbClassifierService.IsConfirmedUefiNvramEntry(m); })
                        .ToList();

                    if (exactMatches.Count >= 2)
                    {
                        HashSet<string> distinctTargets = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                        for (int i = 0; i < exactMatches.Count; i++)
                        {
                            MatchedNvramEntry em = exactMatches[i];
                            string key = (em.Device ?? "").Trim().ToLowerInvariant() + "|" + (em.Path ?? "").Trim().ToLowerInvariant();
                            if (key == "|")
                            {
                                key = "desc:" + (em.Description ?? "").Trim().ToLowerInvariant();
                            }
                            distinctTargets.Add(key);
                        }
                        if (distinctTargets.Count >= 2)
                        {
                            single.IsMultiBoot = true;
                            single.BootMediaProfile = BootMediaProfiles.MultiOsBootManager;
                            single.BootMediaDetail = "Distinct NVRAM entries";
                            single.IsWinPeRamdiskCompatible = false;
                            single.MultiBootReason = string.Format("\uB2E8\uC77C USB\uC5D0 \uB9E4\uCE6D\uB41C \uB2E4\uC911 UEFI \uBD80\uD305 \uD56D\uBAA9 \uAC10\uC9C0 ({0}\uAC1C)", distinctTargets.Count);
                        }
                    }
                }
            }

            // ------------------------------------------------------------------
            // RULE 1: 0 bootable USB disks connected -> Warning & Exit
            // ------------------------------------------------------------------
            if (bootableUsbs.Count == 0)
            {
                int nonBootCount = rawUsbDiskCount > 0 ? rawUsbDiskCount : allUsbs.Count;
                string subMsg = nonBootCount > 0
                    ? string.Format("\uC5F0\uACB0\uB41C \uC678\uC7A5 \uC800\uC7A5\uC7A5\uCE58({0}\uAC1C)\uC5D0\uC11C \uBD80\uD305 \uAC00\uB2A5\uD55C \uC601\uC5ED\uC744 \uCC3E\uC9C0 \uBABB\uD588\uC2B5\uB2C8\uB2E4.", nonBootCount)
                    : "\uBD80\uD305 \uAC00\uB2A5\uD55C USB\uB97C \uC5F0\uACB0\uD55C \uB4A4 \uB2E4\uC2DC \uC2E4\uD589\uD574 \uC8FC\uC138\uC694.";

                UsbBootDecision r1 = new UsbBootDecision();
                r1.Rule = 1;
                r1.Action = BootActions.WarnNoUsb;
                r1.TargetUsb = null;
                r1.ReasonCode = nonBootCount > 0 ? "DATA_USB_ONLY" : "NO_USB";
                r1.Title = "PC\uC5D0 \uC5F0\uACB0\uB41C \uBD80\uD305 \uAC00\uB2A5\uD55C USB \uBD80\uD305 \uB514\uC2A4\uD06C\uAC00 \uC5C6\uC2B5\uB2C8\uB2E4.";
                r1.Detail = subMsg;
                return r1;
            }

            // ------------------------------------------------------------------
            // RULE 3: 2+ bootable USB disks OR 1 USB with Multi-Boot -> Windows Advanced Boot (or BIOS Setup fallback)
            // ------------------------------------------------------------------
            if (bootableUsbs.Count >= 2 || bootableUsbs[0].IsMultiBoot)
            {
                bool canBootMenu = diag != null && diag.CanBootMenu;
                string act = canBootMenu ? BootActions.BootMenu : BootActions.BiosSetup;
                string rCode;
                string ttl;
                string det;

                if (bootableUsbs.Count >= 2)
                {
                    rCode = "MULTIPLE_USB_DISKS";
                    ttl = canBootMenu
                        ? string.Format("\uBD80\uD305 \uAC00\uB2A5\uD55C USB {0}\uAC1C\uAC00 \uAC10\uC9C0\uB418\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.", bootableUsbs.Count)
                        : "\uB2E4\uC911/\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC73C\uB098 \uACE0\uAE09 \uBD80\uD305\uC774 \uC81C\uD55C\uB418\uC5B4 BIOS \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.";
                    string listText = string.Join(" / ", bootableUsbs.Select(delegate(UsbDiskBootInfo u)
                    {
                        return string.Format("Disk {0}: {1} [{2}]", u.DiskNumber, u.DisplayLabel, u.SizeGB);
                    }));
                    det = string.Format("\uAC10\uC9C0 \uBAA9\uB85D : {0}", listText);
                }
                else
                {
                    rCode = "SINGLE_USB_MULTIBOOT";
                    ttl = canBootMenu
                        ? "\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
                        : "\uB2E4\uC911/\uBA40\uD2F0 \uBD80\uD305 USB\uAC00 \uAC10\uC9C0\uB418\uC5C8\uC73C\uB098 \uACE0\uAE09 \uBD80\uD305\uC774 \uC81C\uD55C\uB418\uC5B4 BIOS \uC14B\uC5C5\uC73C\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.";
                    det = string.Format("\uAC10\uC9C0 \uC0AC\uC720 : {0}", bootableUsbs[0].MultiBootReason);
                }

                UsbBootDecision r3 = new UsbBootDecision();
                r3.Rule = 3;
                r3.Action = act;
                r3.TargetUsb = bootableUsbs[0];
                r3.MatchedNvram = cleanMatches;
                r3.CanBootMenu = canBootMenu;
                r3.ReasonCode = rCode;
                r3.Title = ttl;
                r3.Detail = det;
                r3.BootDisks = bootableUsbs;
                return r3;
            }

            // ------------------------------------------------------------------
            // Single non-multiboot bootable USB: Check Rule 4 vs Rule 2
            // ------------------------------------------------------------------
            UsbDiskBootInfo targetUsb = bootableUsbs[0];
            bool canRamdisk = !options.DisableRamdisk && RamdiskBootService.IsEligibleWinPeUsb(targetUsb);

            if (diag == null) diag = new BiosDiagnostics();
            bool secureBootActive = (diag.SecureBootState == "On" || diag.SecureBootState == "Conflict");
            if (secureBootActive && targetUsb.BootMediaProfile == BootMediaProfiles.LinuxLiveOrGrub && !string.IsNullOrEmpty(targetUsb.LinuxShimEfiRelPath))
            {
                targetUsb.BestEfiRelPath = targetUsb.LinuxShimEfiRelPath;
                targetUsb.SecureBootSignStatus = targetUsb.LinuxShimSignStatus;
            }

            string hardReasonCode = "";
            string hardReasonMsg = "";
            bool fastWarnActive = diag.FastBootWarn;
            bool fwEnumOk = diag.FirmwareEnumOk;
            bool prevBounced = targetUsb.PreviousDirectBootSkipped;
            bool zeroMbrSig = targetUsb.HasZeroMbrSignature;
            bool wmiConfirmedEnabled = string.Equals(diag.UsbBootState, "Enabled", StringComparison.OrdinalIgnoreCase) && !fastWarnActive;

            bool verifiedVentoyEsp = targetUsb.IsVentoy &&
                                     string.Equals(targetUsb.BestEfiRelPath, @"\EFI\BOOT\BOOTX64.EFI", StringComparison.OrdinalIgnoreCase) &&
                                     BootConstants.IsUefiFatFileSystem(targetUsb.BestBootFs);

            // v2.0 Enhancement: Verified FAT32/ESP Standard WinPE USBs are also exempted from conservative
            // bootTimeUsbUnenumeratedOnNonWmi blocking on non-WMI boards (e.g., Samsung S8/S9 AMI or broken-WMI PCs)
            bool verifiedStandardWinPeFatEsp =
                targetUsb.BootMediaProfile == BootMediaProfiles.StandardWinPE &&
                targetUsb.HasFatBootPartition &&
                BootConstants.IsUefiFatFileSystem(targetUsb.BestBootFs) &&
                !string.IsNullOrEmpty(targetUsb.BestEfiRelPath) &&
                targetUsb.CanDirectEfiBoot;

            bool bootTimeUsbUnenumeratedOnNonWmi =
                !verifiedVentoyEsp &&
                !verifiedStandardWinPeFatEsp &&
                fwEnumOk &&
                targetUsb.WasPresentAtOsBoot &&
                cleanMatches.Count == 0 &&
                !wmiConfirmedEnabled;

            if (diag.BootMode == null || !diag.BootMode.IsUefi)
            {
                hardReasonCode = "LEGACY_OS_MODE";
                hardReasonMsg = "\uD604\uC7AC Windows\uAC00 Legacy(MBR) \uBAA8\uB4DC\uB77C UEFI \uC77C\uD68C\uC131 \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.";
            }
            else if (diag.IsConfirmedBlocked)
            {
                hardReasonCode = "BIOS_USB_BLOCKED";
                hardReasonMsg = "BIOS \uC124\uC815\uC5D0\uC11C USB \uBD80\uD305 \uB610\uB294 \uC678\uC7A5 USB \uD3EC\uD2B8\uAC00 \uCC28\uB2E8\uB418\uC5B4 \uC788\uC2B5\uB2C8\uB2E4.";
            }
            else if (prevBounced)
            {
                hardReasonCode = "PREVIOUS_DIRECT_BOOT_SKIPPED";
                hardReasonMsg = "\uC9C1\uC804 USB \uC9C1\uC811 \uBD80\uD305\uC774 \uD38C\uC6E8\uC5B4\uC5D0\uC11C \uC0DD\uB7B5\uB418\uC5B4 Windows\uB85C \uBCF5\uADC0\uD55C \uAE30\uB85D\uC774 \uAC10\uC9C0\uB418\uC5C8\uC2B5\uB2C8\uB2E4.";
            }
            else if ((fastWarnActive && cleanMatches.Count == 0) || bootTimeUsbUnenumeratedOnNonWmi)
            {
                hardReasonCode = "BIOS_FASTBOOT_ACTIVE";
                hardReasonMsg = "BIOS \uBE60\uB978 \uBD80\uD305(Fast Boot)\uC774 \uCF1C\uC838 \uC788\uAC70\uB098 POST \uC911 USB \uC778\uC2DD\uC774 \uC0DD\uB7B5\uB418\uC5C8\uC2B5\uB2C8\uB2E4.";
            }
            else if (zeroMbrSig && cleanMatches.Count == 0)
            {
                hardReasonCode = "MBR_ZERO_SIGNATURE";
                hardReasonMsg = "USB \uB514\uC2A4\uD06C\uC758 MBR \uC11C\uBA85(Signature)\uC774 \uBE44\uC5B4 \uC788\uC5B4 UEFI \uC9C1\uC811 \uBD80\uD305 \uACBD\uB85C\uB97C \uC0DD\uC131\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4.";
            }
            else if (targetUsb.BootMediaProfile == BootMediaProfiles.LegacyMbrOnly || (!targetUsb.IsUefiBootable && cleanMatches.Count == 0))
            {
                hardReasonCode = "LEGACY_ONLY_USB";
                hardReasonMsg = "\uC5F0\uACB0\uB41C USB\uAC00 UEFI \uBD80\uD2B8\uB85C\uB354 \uC5C6\uB294 Legacy(MBR) \uC804\uC6A9 \uB514\uC2A4\uD06C\uC785\uB2C8\uB2E4.";
            }
            else if (secureBootActive)
            {
                bool tpCaBlocked = diag.ThirdPartyUefiCaDisabled;
                if (targetUsb.IsVentoy && targetUsb.SecureBootSignStatus != EfiSignatureStatus.SignedUefiCa)
                {
                    hardReasonCode = targetUsb.SecureBootSignStatus == EfiSignatureStatus.Unsigned
                        ? "SECUREBOOT_VENTOY_UNSIGNED"
                        : "SECUREBOOT_VENTOY_SIGNATURE_UNVERIFIED";
                    hardReasonMsg = "VTOYEFI BOOTX64.EFI\uC758 Microsoft UEFI CA \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694.";
                }
                else if (targetUsb.IsVentoy && !targetUsb.VentoySecureBootMarkers)
                {
                    hardReasonCode = "SECUREBOOT_VENTOY_MOK_FILES_MISSING";
                    hardReasonMsg = "VTOYEFI\uC5D0\uC11C Ventoy MOK \uD0A4 \uBC0F MokManager\uB97C \uD655\uC778\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4.";
                }
                else if (targetUsb.BootMediaProfile == BootMediaProfiles.LinuxLiveOrGrub && targetUsb.SecureBootSignStatus != EfiSignatureStatus.SignedUefiCa)
                {
                    hardReasonCode = "SECUREBOOT_LINUX_SHIM_UNVERIFIED";
                    hardReasonMsg = "Linux shim\uC758 Microsoft UEFI CA \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694.";
                }
                else if (targetUsb.BootMediaProfile == BootMediaProfiles.WindowsToGo && targetUsb.SecureBootSignStatus != EfiSignatureStatus.SignedWindowsPca)
                {
                    hardReasonCode = "SECUREBOOT_WINDOWS_TO_GO_SIGNATURE_UNVERIFIED";
                    hardReasonMsg = "Windows To Go bootmgfw.efi\uC758 Microsoft Windows \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694.";
                }
                else if (targetUsb.IsUefiNtfs && targetUsb.SecureBootSignStatus == EfiSignatureStatus.Unknown)
                {
                    hardReasonCode = "SECUREBOOT_UEFI_NTFS_SIGNATURE_UNVERIFIED";
                    hardReasonMsg = "Rufus UEFI:NTFS shim\uACFC \uD30C\uC77C \uC2DC\uC2A4\uD15C \uB4DC\uB77C\uC774\uBC84\uC758 \uC11C\uBA85\uC744 \uD655\uC778\uD574 \uC8FC\uC138\uC694.";
                }
                else if (targetUsb.SecureBootSignStatus == EfiSignatureStatus.Unsigned)
                {
                    hardReasonCode = targetUsb.IsUefiNtfs ? "SECUREBOOT_UEFI_NTFS" : "SECUREBOOT_UNSIGNED_EFI";
                    hardReasonMsg = targetUsb.IsUefiNtfs
                        ? "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uBE44\uC11C\uBA85 UEFI:NTFS \uC2E4\uD589\uC774 \uCC28\uB2E8\uB429\uB2C8\uB2E4."
                        : "\uBCF4\uC548 \uBD80\uD305(Secure Boot)\uC774 \uCF1C\uC838 \uC788\uC5B4 \uBBF8\uC11C\uBA85 USB \uBD80\uD2B8\uB85C\uB354\uAC00 \uCC28\uB2E8\uB429\uB2C8\uB2E4.";
                }
                else if (targetUsb.SecureBootSignStatus == EfiSignatureStatus.SignedUefiCa && tpCaBlocked)
                {
                    hardReasonCode = "SECUREBOOT_3RDPARTY_CA_OFF";
                    hardReasonMsg = "BIOS\uC758 \uC678\uBD80 UEFI CA \uC11C\uBA85 \uD5C8\uC6A9 \uC635\uC158\uC774 \uAEBC\uC838 \uC788\uC5B4 \uBD80\uD2B8\uB85C\uB354\uAC00 \uCC28\uB2E8\uB429\uB2C8\uB2E4.";
                }
            }

            if (string.IsNullOrEmpty(hardReasonCode))
            {
                string venHint = sysInfo != null ? (sysInfo.HintVendor ?? "") : "";
                string bestFs = targetUsb.BestBootFs ?? "";
                if (!targetUsb.HasFatBootPartition && cleanMatches.Count == 0)
                {
                    if (string.Equals(bestFs, "exFAT", StringComparison.OrdinalIgnoreCase))
                    {
                        hardReasonCode = "EXFAT_NO_FAT_ESP";
                        hardReasonMsg = "FAT EFI \uD30C\uD2F0\uC158 \uC5C6\uB294 \uB2E8\uC77C exFAT USB\uB294 UEFI \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.";
                    }
                    else if (UefiBootService.IsStrictFatVendor(venHint))
                    {
                        hardReasonCode = "NO_FAT_ESP_OEM";
                        hardReasonMsg = string.Format("{0} UEFI \uD38C\uC6E8\uC5B4\uB294 FAT EFI \uD30C\uD2F0\uC158 \uC5C6\uB294 \uB2E8\uC77C NTFS USB \uC9C1\uC811 \uBD80\uD305\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.", venHint);
                    }
                }
                if (string.IsNullOrEmpty(hardReasonCode) && !targetUsb.CanDirectEfiBoot && cleanMatches.Count == 0)
                {
                    hardReasonCode = "NO_RESOLVABLE_EFI_TARGET";
                    hardReasonMsg = "USB \uB514\uC2A4\uD06C\uC758 \uC720\uD6A8\uD55C UEFI \uBD80\uD305 \uACBD\uB85C(.efi)\uB97C \uD2B9\uC815\uD560 \uC218 \uC5C6\uC2B5\uB2C8\uB2E4.";
                }
            }

            if (!string.IsNullOrEmpty(hardReasonCode))
            {
                UsbBootDecision r4 = new UsbBootDecision();
                r4.Rule = 4;
                r4.Action = BootActions.BiosSetup;
                r4.TargetUsb = targetUsb;
                r4.MatchedNvram = cleanMatches;
                r4.CanBootMenu = diag.CanBootMenu;
                r4.CanFallbackToRamdisk = canRamdisk;
                r4.UseRamdisk = canRamdisk;
                if (canRamdisk) r4.DirectBootPath = "WinPE RAMDISK (C:)";
                r4.ReasonCode = hardReasonCode;
                r4.Title = "USB \uC9C1\uC811 \uBD80\uD305\uC774 \uC81C\uD55C\uB41C \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5B4 BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.";
                r4.Detail = string.Format("\uAC10\uC9C0 \uC0AC\uC720 : {0}", hardReasonMsg);
                r4.BootDisks = bootableUsbs;
                return r4;
            }

            // ------------------------------------------------------------------
            // RULE 2: Exactly 1 bootable single-boot USB & Direct Boot feasible
            // ------------------------------------------------------------------
            DirectUsbBootPlan bootPlan = UefiBootService.GetDirectUsbBootPlan(sysInfo, targetUsb, cleanMatches);
            UsbBootDecision r2 = new UsbBootDecision();
            r2.Rule = 2;
            r2.Action = BootActions.DirectUsbBoot;
            r2.TargetUsb = targetUsb;
            r2.MatchedNvram = cleanMatches;
            r2.CanBootMenu = diag.CanBootMenu;
            r2.CanFallbackToRamdisk = canRamdisk;
            r2.UseRamdisk = canRamdisk && options.ForceRamdisk;

            if (r2.UseRamdisk)
            {
                r2.DirectBootPath = "WinPE RAMDISK (C:)";
            }
            else
            {
                r2.DirectBootPath = bootPlan.Method;
                r2.DirectBootFallbacks = new List<string>(bootPlan.FallbackMethods);
                if (canRamdisk)
                {
                    r2.DirectBootFallbacks.Add("WinPE RAMDISK (C:)");
                }
            }

            r2.ReasonCode = "READY_SINGLE_USB";
            r2.Title = "";
            r2.Detail = "";
            r2.BootDisks = bootableUsbs;
            return r2;
        }
    }
}
