using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public sealed class UefiBootNextRegisterResult
    {
        public bool Success { get; set; }
        public bool UnsafeToReboot { get; set; }
        public string Slot { get; set; }
        public string Error { get; set; }

        public UefiBootNextRegisterResult()
        {
            Slot = "";
            Error = "";
        }
    }

    public sealed class UefiBootService
    {
        private static readonly string[] StrictFatVendors = new string[]
        {
            "HP", "Dell", "Lenovo", "LG", "Surface"
        };

        private static readonly Regex ValidEfiHardDrivePathRegex = new Regex(
            @"^\\EFI\\(?:[^\\/:*?""<>|\x00-\x1f]+\\)*[^\\/:*?""<>|\x00-\x1f]+\.efi$",
            RegexOptions.IgnoreCase | RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private readonly DiskInventoryService _diskService;
        private readonly IFirmwareProvider _firmware;
        private readonly IProcessRunner _processRunner;

        public UefiBootService()
            : this(new DiskInventoryService(), new Win32FirmwareProvider(), new Win32ProcessRunner())
        {
        }

        public UefiBootService(DiskInventoryService diskService, IFirmwareProvider firmware, IProcessRunner processRunner)
        {
            _diskService = diskService ?? new DiskInventoryService();
            _firmware = firmware ?? new Win32FirmwareProvider();
            _processRunner = processRunner ?? new Win32ProcessRunner();
        }

        public static MatchedNvramEntry SelectPreferredNativeNvramEntry(
            UsbDiskBootInfo targetUsb,
            IList<MatchedNvramEntry> matchedEntries,
            SystemHardwareInfo sysInfo)
        {
            if (targetUsb == null || matchedEntries == null || matchedEntries.Count == 0)
                return null;

            string bestPartRe = UsbClassifierService.JoinDevicePatterns(targetUsb.BestPartPatterns);
            int bestPNum = targetUsb.BestBootPartNum;
            bool strictFatOem = sysInfo != null && IsStrictFatVendor(sysInfo.HintVendor);
            bool strictPath = targetUsb.IsVentoy ||
                              targetUsb.BootMediaProfile == BootMediaProfiles.WindowsToGo ||
                              (!string.IsNullOrEmpty(targetUsb.LinuxShimEfiRelPath) &&
                               string.Equals(targetUsb.BestEfiRelPath, targetUsb.LinuxShimEfiRelPath, StringComparison.OrdinalIgnoreCase));

            List<MatchedNvramEntry> candidates = new List<MatchedNvramEntry>();
            for (int i = 0; i < matchedEntries.Count; i++)
            {
                if (matchedEntries[i] != null) candidates.Add(matchedEntries[i]);
            }

            if (strictPath)
            {
                string expectedPath = targetUsb.IsVentoy ? @"\EFI\BOOT\BOOTX64.EFI" : targetUsb.BestEfiRelPath;
                candidates = candidates.Where(delegate(MatchedNvramEntry e)
                {
                    if (!e.IsExact) return false;
                    if (!string.IsNullOrEmpty(e.Path) && !string.Equals(e.Path, expectedPath, StringComparison.OrdinalIgnoreCase))
                        return false;
                    if (!string.IsNullOrEmpty(e.Device))
                    {
                        return !string.IsNullOrEmpty(bestPartRe) &&
                               Regex.IsMatch(e.Device, bestPartRe, RegexOptions.IgnoreCase) &&
                               string.Equals(e.Path, expectedPath, StringComparison.OrdinalIgnoreCase);
                    }
                    return targetUsb.IsVentoy &&
                           e.MatchTier == 2 &&
                           bestPNum > 0 &&
                           Regex.IsMatch(e.Description ?? "", @"(?i)(?:Partition|Part)\s*" + bestPNum + @"\b");
                }).ToList();
            }

            bool requirePreferredPart = strictPath || (strictFatOem && targetUsb.CanDirectEfiBoot);

            // 1) Tier 1 match pointing explicitly to highest-scored boot partition
            if (!string.IsNullOrEmpty(bestPartRe))
            {
                for (int i = 0; i < candidates.Count; i++)
                {
                    MatchedNvramEntry e = candidates[i];
                    if (e.MatchTier == 1 && Regex.IsMatch(e.Device ?? "", bestPartRe, RegexOptions.IgnoreCase))
                        return e;
                }
            }

            // 2) Exact Tier 2/3 UEFI match (native motherboard PciRoot/USB entry)
            List<MatchedNvramEntry> exactTier23 = new List<MatchedNvramEntry>();
            for (int i = 0; i < candidates.Count; i++)
            {
                MatchedNvramEntry e = candidates[i];
                if (!e.IsExact || (e.MatchTier != 2 && e.MatchTier != 3) || !UsbClassifierService.IsConfirmedUefiNvramEntry(e))
                    continue;

                if (!requirePreferredPart)
                {
                    exactTier23.Add(e);
                    continue;
                }

                string device = (e.Device ?? "").Trim();
                if (!string.IsNullOrEmpty(device))
                {
                    if (!string.IsNullOrEmpty(bestPartRe) && Regex.IsMatch(device, bestPartRe, RegexOptions.IgnoreCase))
                        exactTier23.Add(e);
                    continue;
                }

                if (bestPNum > 0)
                {
                    Match pm = Regex.Match(e.Description ?? "", @"(?i)(?:Partition|Part)\s*(\d+)\b");
                    if (pm.Success)
                    {
                        if (pm.Groups[1].Value == bestPNum.ToString()) exactTier23.Add(e);
                        continue;
                    }
                }
                exactTier23.Add(e);
            }

            if (exactTier23.Count > 0)
            {
                if (bestPNum > 0)
                {
                    MatchedNvramEntry partSpec = exactTier23.FirstOrDefault(delegate(MatchedNvramEntry e)
                    {
                        return Regex.IsMatch(e.Description ?? "", @"(?i)(?:Partition|Part)\s*" + bestPNum + @"\b");
                    });
                    if (partSpec != null) return partSpec;
                }
                MatchedNvramEntry fwHwEntry = exactTier23.FirstOrDefault(delegate(MatchedNvramEntry e)
                {
                    return string.IsNullOrEmpty((e.Device ?? "").Trim());
                });
                if (fwHwEntry != null) return fwHwEntry;
                return exactTier23[0];
            }

            // 3) Remaining confirmed UEFI exact match on sibling partition (skipped on strict FAT-only OEMs when preferred FAT ESP exists)
            if (!requirePreferredPart)
            {
                for (int i = 0; i < candidates.Count; i++)
                {
                    MatchedNvramEntry e = candidates[i];
                    if (e.IsExact && UsbClassifierService.IsConfirmedUefiNvramEntry(e))
                        return e;
                }
            }

            return null;
        }

        public static string GetUefiVariableUsbBootMethod(UsbDiskBootInfo usb)
        {
            if (usb == null || string.IsNullOrEmpty(usb.BestEfiRelPath) || !BootConstants.IsUefiFatFileSystem(usb.BestBootFs))
                return "";
            if (!string.IsNullOrEmpty(usb.BestBootPartGuid))
                return "UEFI Variable GPT";
            if (usb.PartitionStyle == "MBR" && !usb.HasZeroMbrSignature &&
                usb.BestBootPartNum >= 1 && usb.BestBootPartNum <= 4 &&
                BootConstants.IsMbrEfiFatType(usb.BestBootMbrType))
            {
                return "UEFI Variable MBR";
            }
            return "";
        }

        public static DirectUsbBootPlan GetDirectUsbBootPlan(
            SystemHardwareInfo sysInfo,
            UsbDiskBootInfo targetUsb,
            IList<MatchedNvramEntry> matched)
        {
            DirectUsbBootPlan plan = new DirectUsbBootPlan();
            if (targetUsb == null) return plan;

            MatchedNvramEntry preferredNative = SelectPreferredNativeNvramEntry(targetUsb, matched, sysInfo);
            List<MatchedNvramEntry> otherMatches = new List<MatchedNvramEntry>();
            if (matched != null)
            {
                for (int i = 0; i < matched.Count; i++)
                {
                    MatchedNvramEntry m = matched[i];
                    if (m == null || !m.IsExact) continue;
                    if (preferredNative != null && string.Equals(m.Identifier, preferredNative.Identifier, StringComparison.OrdinalIgnoreCase))
                        continue;
                    if (SelectPreferredNativeNvramEntry(targetUsb, new List<MatchedNvramEntry> { m }, sysInfo) != null)
                        otherMatches.Add(m);
                }
            }

            string variableMethod = GetUefiVariableUsbBootMethod(targetUsb);
            List<string> methods = new List<string>();
            if (preferredNative != null) methods.Add("Native NVRAM");
            if (targetUsb.CanDirectEfiBoot) methods.Add("BCD");
            if (otherMatches.Count > 0 && preferredNative == null) methods.Add("Native NVRAM");
            if (!string.IsNullOrEmpty(variableMethod)) methods.Add(variableMethod);

            plan.PreferredNative = preferredNative;
            plan.OtherNative = otherMatches;
            plan.VariableMethod = variableMethod;
            plan.Method = methods.Count > 0 ? methods[0] : "";
            for (int i = 1; i < methods.Count; i++)
            {
                plan.FallbackMethods.Add(methods[i]);
            }
            return plan;
        }

        public BcdEntry GetFirmwareBootManager()
        {
            string[] queries = new string[] { "/enum {fwbootmgr}", "/enum firmware" };
            for (int i = 0; i < queries.Length; i++)
            {
                ProcessRunResult read = _processRunner.Run("bcdedit.exe", queries[i], null, 30000, null);
                if (read.ExitCode != 0) continue;
                List<BcdEntry> managers = UsbClassifierService.ParseBcdEntries(read.Lines)
                    .Where(delegate(BcdEntry x) { return string.Equals(x.Identifier, "{fwbootmgr}", StringComparison.OrdinalIgnoreCase); })
                    .ToList();
                if (managers.Count == 1 && managers[0].BootSequenceReadable)
                    return managers[0];
            }
            return null;
        }

        public BootSequenceWriteResult SetVerifiedBootSequence(string targetGuid)
        {
            BootSequenceWriteResult res = new BootSequenceWriteResult();
            Guid parsedGuid;
            if (string.IsNullOrEmpty(targetGuid) || !Guid.TryParseExact(targetGuid.Trim(), "B", out parsedGuid) || parsedGuid == Guid.Empty)
            {
                res.Success = false;
                res.Error = "INVALID_GUID";
                return res;
            }

            string normGuid = parsedGuid.ToString("B");
            BcdEntry before = GetFirmwareBootManager();
            if (before == null)
            {
                res.Success = false;
                res.Error = "Cannot read fwbootmgr bootsequence before scheduling";
                return res;
            }

            string priorSequence = string.Join(" ", before.BootSequenceIds);
            if (!string.IsNullOrEmpty(priorSequence))
            {
                if (string.Equals(priorSequence, normGuid, StringComparison.OrdinalIgnoreCase))
                {
                    res.Success = true;
                    return res;
                }
                res.Success = false;
                res.UnsafeToReboot = true;
                res.Error = "A different one-time firmware boot is already scheduled";
                return res;
            }

            ProcessRunResult seqRes = _processRunner.Run("bcdedit.exe", "/set {fwbootmgr} bootsequence " + normGuid, null, 30000, null);
            BcdEntry after = GetFirmwareBootManager();
            string afterSeq = after != null ? string.Join(" ", after.BootSequenceIds) : null;

            if (seqRes.ExitCode == 0 && after != null && string.Equals(afterSeq, normGuid, StringComparison.OrdinalIgnoreCase))
            {
                res.Success = true;
                return res;
            }

            string detail = seqRes.ExitCode != 0
                ? ("bcdedit bootsequence write failed: " + string.Join(" ", seqRes.Lines).Trim())
                : "fwbootmgr bootsequence read-back verification failed";

            if (after != null && string.Equals(afterSeq, priorSequence, StringComparison.OrdinalIgnoreCase))
            {
                res.Success = false;
                res.UnsafeToReboot = false;
                res.Error = detail;
                return res;
            }

            if (after != null && string.Equals(afterSeq, normGuid, StringComparison.OrdinalIgnoreCase))
            {
                _processRunner.Run("bcdedit.exe", "/deletevalue {fwbootmgr} bootsequence", null, 30000, null);
                BcdEntry restored = GetFirmwareBootManager();
                string restoredSeq = restored != null ? string.Join(" ", restored.BootSequenceIds) : null;
                if (restored != null && string.Equals(restoredSeq, priorSequence, StringComparison.OrdinalIgnoreCase))
                {
                    res.Success = false;
                    res.UnsafeToReboot = false;
                    res.Error = detail;
                    return res;
                }
            }

            res.Success = false;
            res.UnsafeToReboot = true;
            res.Error = detail + "; could not verify the previous bootsequence";
            return res;
        }

        public static bool IsOneClickBootNextOptionPayload(byte[] optionBytes)
        {
            if (optionBytes == null || optionBytes.Length < 10) return false;
            int maxChars = (optionBytes.Length - 6) / 2;
            if (maxChars <= 0) return false;

            int nullCharIndex = -1;
            for (int i = 0; i < maxChars; i++)
            {
                if (BitConverter.ToUInt16(optionBytes, 6 + (i * 2)) == 0)
                {
                    nullCharIndex = i;
                    break;
                }
            }
            if (nullCharIndex <= 0) return false;

            string desc = Encoding.Unicode.GetString(optionBytes, 6, nullCharIndex * 2);
            return string.Equals(desc, BootConstants.FirmwareBootNextLabel, StringComparison.Ordinal);
        }

        /// <summary>
        /// Cleans up both stale BCD "OneClick USB Boot" firmware entries and stale raw UEFI
        /// "OneClick USB Boot (BootNext)" Boot#### slots when no one-time boot reservation is active.
        /// </summary>
        public int RemoveStaleToolEntries(string keepBcdGuid, string keepUefiSlot)
        {
            int removedCount = 0;
            bool rawBootNextActive = false;
            try
            {
                bool wasEn;
                if (_firmware.AdjustPrivilege(22, true, out wasEn) == 0)
                {
                    UefiVariableValue nextProbe = _firmware.ReadUefiVariable("BootNext");
                    rawBootNextActive = (nextProbe != null && nextProbe.Error == 0);
                    if (!wasEn)
                    {
                        bool ignored;
                        _firmware.AdjustPrivilege(22, false, out ignored);
                    }
                }
            }
            catch
            {
            }

            if (rawBootNextActive)
            {
                return 0;
            }

            // 1) Clean stale BCD "OneClick USB Boot" firmware entries
            try
            {
                BcdEntry manager = GetFirmwareBootManager();
                if (manager != null && manager.BootSequenceIds.Count == 0)
                {
                    ProcessRunResult curFw = _processRunner.Run("bcdedit.exe", "/enum firmware", null, 30000, null);
                    if (curFw.ExitCode == 0)
                    {
                        List<BcdEntry> parsedFw = UsbClassifierService.ParseBcdEntries(curFw.Lines);
                        for (int i = 0; i < parsedFw.Count; i++)
                        {
                            BcdEntry fe = parsedFw[i];
                            if (!string.IsNullOrEmpty(keepBcdGuid) && string.Equals(fe.Identifier, keepBcdGuid, StringComparison.OrdinalIgnoreCase))
                                continue;
                            if (!Regex.IsMatch(fe.Identifier ?? "", @"^\{[0-9a-fA-F-]{36}\}$"))
                                continue;
                            if (string.Equals(fe.Description, BootConstants.FirmwareEntryLabel, StringComparison.Ordinal) ||
                                string.Equals(fe.Description, BootConstants.FirmwareBootNextLabel, StringComparison.Ordinal))
                            {
                                _processRunner.Run("bcdedit.exe", "/set {fwbootmgr} displayorder " + fe.Identifier + " /remove", null, 30000, null);
                                ProcessRunResult delTry = _processRunner.Run("bcdedit.exe", "/delete " + fe.Identifier, null, 30000, null);
                                if (delTry.ExitCode != 0)
                                {
                                    _processRunner.Run("bcdedit.exe", "/delete " + fe.Identifier + " /f", null, 30000, null);
                                }
                                removedCount++;
                            }
                        }
                    }
                }
            }
            catch
            {
            }

            // 2) Clean stale raw UEFI Boot#### slots containing "OneClick USB Boot (BootNext)"
            Mutex mutex = null;
            bool ownsMutex = false;
            bool privAdjusted = false;
            bool privWasEnabled = false;
            try
            {
                mutex = new Mutex(false, @"Global\OneClickUsbBootVariables");
                try { ownsMutex = mutex.WaitOne(0); }
                catch (AbandonedMutexException) { ownsMutex = true; }

                if (ownsMutex && _firmware.AdjustPrivilege(22, true, out privWasEnabled) == 0)
                {
                    privAdjusted = true;
                    UefiVariableValue next = _firmware.ReadUefiVariable("BootNext");
                    // Only clean stale raw Boot#### slots when no active BootNext reservation is pending (Error == 203)
                    if (next != null && next.Error == 203)
                    {
                        HashSet<int> reserved = new HashSet<int>();
                        UefiVariableValue order = _firmware.ReadUefiVariable("BootOrder");
                        if (order != null && order.Error == 0 && order.Bytes != null && order.Bytes.Length >= 2 && (order.Bytes.Length % 2) == 0)
                        {
                            for (int i = 0; i < order.Bytes.Length; i += 2)
                            {
                                reserved.Add(BitConverter.ToUInt16(order.Bytes, i));
                            }
                        }
                        UefiVariableValue current = _firmware.ReadUefiVariable("BootCurrent");
                        if (current != null && current.Error == 0 && current.Bytes != null && current.Bytes.Length == 2)
                        {
                            reserved.Add(BitConverter.ToUInt16(current.Bytes, 0));
                        }

                        int maxSlot = Math.Min(65535, Math.Max(0, _firmware.MaxStaleSlotScanIndex));
                        for (int num = 0; num <= maxSlot; num++)
                        {
                            if (reserved.Contains(num)) continue;
                            string slotName = string.Format("Boot{0:X4}", num);
                            if (!string.IsNullOrEmpty(keepUefiSlot) && string.Equals(slotName, keepUefiSlot, StringComparison.OrdinalIgnoreCase))
                                continue;

                            UefiVariableValue val = _firmware.ReadUefiVariable(slotName);
                            if (val != null && val.Error == 0 && IsOneClickBootNextOptionPayload(val.Bytes))
                            {
                                if (_firmware.WriteUefiBootVariable(slotName, null) == 0)
                                    removedCount++;
                            }
                        }
                    }
                }
            }
            catch
            {
            }
            finally
            {
                if (privAdjusted && !privWasEnabled)
                {
                    bool unused;
                    _firmware.AdjustPrivilege(22, false, out unused);
                }
                if (ownsMutex && mutex != null)
                {
                    try { mutex.ReleaseMutex(); } catch { }
                }
                if (mutex != null) mutex.Dispose();
            }

            return removedCount;
        }

        public string GetBcdPartitionIdentity(string device)
        {
            if (string.IsNullOrWhiteSpace(device)) return "";
            string token = Regex.Replace(device.Trim(), @"^(?i)partition=", "").TrimEnd('\\');
            if (Regex.IsMatch(token, @"^\\Device\\HarddiskVolume[0-9]+$", RegexOptions.IgnoreCase))
                return token;
            if (Regex.IsMatch(token, @"^[A-Za-z]:$"))
            {
                string ntDev = _firmware.ResolveDosDeviceTarget(token);
                if (!string.IsNullOrEmpty(ntDev) && Regex.IsMatch(ntDev, @"^\\Device\\HarddiskVolume[0-9]+$", RegexOptions.IgnoreCase))
                    return ntDev;
                return token.ToUpperInvariant();
            }
            return "";
        }

        private bool RemoveDirectUsbBcdObject(string entryGuid)
        {
            _processRunner.Run("bcdedit.exe", "/delete " + entryGuid + " /f", null, 30000, null);
            ProcessRunResult listed = _processRunner.Run("bcdedit.exe", "/enum all", null, 30000, null);
            return listed.ExitCode == 0 &&
                   string.Join("\n", listed.Lines).IndexOf(entryGuid, StringComparison.OrdinalIgnoreCase) < 0;
        }

        private UefiDirectSetupResult RegisterFirmwareBcdTarget(string devTok, string altDevTok, string efiPath)
        {
            UefiDirectSetupResult res = new UefiDirectSetupResult();
            res.Method = "BCD";
            res.Device = devTok;
            res.Path = efiPath;

            BcdObjectCreateResult crObj = _firmware.CreateFirmwareApplicationBcdObject(BootConstants.FirmwareEntryLabel, _processRunner);
            if (!crObj.Success || string.IsNullOrEmpty(crObj.Guid))
            {
                res.Success = false;
                res.StoreUnavailable = true;
                res.UnsafeToReboot = crObj.UnsafeToReboot;
                res.Error = "BcdCreateFirmware: " + crObj.Error;
                return res;
            }

            string newGuid = crObj.Guid;
            RemoveStaleToolEntries(newGuid, "");

            List<string> tryDevices = new List<string>();
            if (!string.IsNullOrEmpty(devTok)) tryDevices.Add(devTok);
            if (!string.IsNullOrEmpty(altDevTok) && !string.Equals(altDevTok, devTok, StringComparison.OrdinalIgnoreCase))
                tryDevices.Add(altDevTok);

            HashSet<string> expectedDevices = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < tryDevices.Count; i++)
            {
                string id = GetBcdPartitionIdentity(tryDevices[i]);
                if (!string.IsNullOrEmpty(id)) expectedDevices.Add(id);
            }

            bool devVerified = false;
            string usedDev = devTok;
            string lastDevErr = "";

            for (int i = 0; i < tryDevices.Count; i++)
            {
                string candDev = tryDevices[i];
                if (string.IsNullOrEmpty(candDev)) continue;
                usedDev = candDev;

                ProcessRunResult devRes = _processRunner.Run("bcdedit.exe", "/set " + newGuid + " device " + candDev, null, 30000, null);
                if (devRes.ExitCode != 0)
                {
                    lastDevErr = string.Join(" ", devRes.Lines).Trim();
                    continue;
                }

                ProcessRunResult pathRes = _processRunner.Run("bcdedit.exe", "/set " + newGuid + " path \"" + efiPath + "\"", null, 30000, null);
                if (pathRes.ExitCode != 0)
                {
                    lastDevErr = string.Join(" ", pathRes.Lines).Trim();
                    continue;
                }

                ProcessRunResult enumNew = _processRunner.Run("bcdedit.exe", "/enum " + newGuid, null, 30000, null);
                List<BcdEntry> parsedNew = UsbClassifierService.ParseBcdEntries(enumNew.Lines)
                    .Where(delegate(BcdEntry x) { return string.Equals(x.Identifier, newGuid, StringComparison.OrdinalIgnoreCase); })
                    .ToList();
                if (enumNew.ExitCode != 0 || parsedNew.Count != 1)
                {
                    lastDevErr = "BCD enum verification failed";
                    continue;
                }

                string rbDev = (parsedNew[0].Device ?? "").Trim();
                string rbPth = (parsedNew[0].Path ?? "").Trim();
                string readbackIdentity = GetBcdPartitionIdentity(rbDev);
                if (!string.IsNullOrEmpty(readbackIdentity) &&
                    expectedDevices.Contains(readbackIdentity) &&
                    string.Equals(rbPth, efiPath, StringComparison.OrdinalIgnoreCase))
                {
                    devVerified = true;
                    break;
                }
                lastDevErr = "BCD read-back returned device='" + rbDev + "' path='" + rbPth + "'";
            }

            if (!devVerified)
            {
                bool removed = RemoveDirectUsbBcdObject(newGuid);
                res.Success = false;
                res.Device = usedDev;
                res.UnsafeToReboot = !removed;
                res.Error = "bcdedit device verify: " + lastDevErr;
                return res;
            }

            ProcessRunResult orderRes = _processRunner.Run("bcdedit.exe", "/set {fwbootmgr} displayorder " + newGuid + " /addlast", null, 30000, null);
            if (orderRes.ExitCode != 0)
            {
                bool removed = RemoveDirectUsbBcdObject(newGuid);
                res.Success = false;
                res.Device = usedDev;
                res.UnsafeToReboot = !removed;
                res.Error = "bcdedit displayorder: " + string.Join(" ", orderRes.Lines).Trim();
                return res;
            }

            BootSequenceWriteResult seqCheck = SetVerifiedBootSequence(newGuid);
            if (!seqCheck.Success)
            {
                bool removed = RemoveDirectUsbBcdObject(newGuid);
                res.Success = false;
                res.Device = usedDev;
                res.UnsafeToReboot = seqCheck.UnsafeToReboot || !removed;
                res.Error = "bcdedit bootsequence: " + seqCheck.Error;
                return res;
            }

            res.Success = true;
            res.Guid = newGuid;
            res.Device = usedDev;
            return res;
        }

        public UefiDirectSetupResult InvokeDirectUsbEfiBootSetup(UsbDiskBootInfo usbDiskItem, bool allowNonFatFallback)
        {
            UefiDirectSetupResult fail = new UefiDirectSetupResult();
            if (usbDiskItem == null)
            {
                fail.Error = "NO_USB_ITEM";
                return fail;
            }

            int diskNum = usbDiskItem.DiskNumber;
            string targetDev = usbDiskItem.BestBootDevice ?? "";
            string targetNtDev = usbDiskItem.BestBootNtDevice ?? "";
            string targetPath = usbDiskItem.BestEfiRelPath ?? "";

            bool useSelectedEfi = usbDiskItem.IsVentoy ||
                                  usbDiskItem.BootMediaProfile == BootMediaProfiles.WindowsToGo ||
                                  (!string.IsNullOrEmpty(usbDiskItem.LinuxShimEfiRelPath) &&
                                   string.Equals(targetPath, usbDiskItem.LinuxShimEfiRelPath, StringComparison.OrdinalIgnoreCase));

            string selectedPath = targetPath;
            if (usbDiskItem.IsVentoy)
            {
                allowNonFatFallback = false;
                selectedPath = @"\EFI\BOOT\BOOTX64.EFI";
                if (!string.Equals(targetPath, selectedPath, StringComparison.OrdinalIgnoreCase))
                    targetPath = "";
            }

            string lastErr = "USB \uB0B4\uC5D0\uC11C UEFI \uBD80\uD305 \uD30C\uC77C(.efi)\uC744 \uCC3E\uC9C0 \uBABB\uD588\uC2B5\uB2C8\uB2E4.";
            bool targetIsFat = BootConstants.IsUefiFatFileSystem(usbDiskItem.BestBootFs);

            if (!string.IsNullOrEmpty(targetDev) && !string.IsNullOrEmpty(targetPath) && (allowNonFatFallback || targetIsFat))
            {
                UefiDirectSetupResult primaryRes = RegisterFirmwareBcdTarget(targetDev, targetNtDev, targetPath);
                if (primaryRes.Success || primaryRes.StoreUnavailable || primaryRes.UnsafeToReboot)
                    return primaryRes;
                if (!string.IsNullOrEmpty(primaryRes.Error)) lastErr = primaryRes.Error;
            }

            List<int> partsToProbe = new List<int>();
            bool isMountedLetterTarget = Regex.IsMatch(targetDev, @"^(?i)partition=[A-Za-z]:$");
            if (!isMountedLetterTarget || (!allowNonFatFallback && !targetIsFat))
            {
                if (!isMountedLetterTarget && usbDiskItem.BestBootPartNum > 0)
                {
                    partsToProbe.Add(usbDiskItem.BestBootPartNum);
                }
                if (!useSelectedEfi && usbDiskItem.CandidatePartNums != null)
                {
                    for (int i = 0; i < usbDiskItem.CandidatePartNums.Count; i++)
                    {
                        int cpn = usbDiskItem.CandidatePartNums[i];
                        if (cpn > 0 && !partsToProbe.Contains(cpn)) partsToProbe.Add(cpn);
                    }
                }
                if (!useSelectedEfi && partsToProbe.Count == 0)
                {
                    List<NormalizedPartition> normParts = _diskService.GetDiskPartitionsNormalized(diskNum, null);
                    for (int i = 0; i < normParts.Count; i++)
                    {
                        NormalizedPartition up = normParts[i];
                        if (string.IsNullOrEmpty(up.DriveLetter) &&
                            !string.Equals(up.GptType, BootConstants.GptMsrGuid, StringComparison.OrdinalIgnoreCase) &&
                            up.Size > 0)
                        {
                            partsToProbe.Add(up.PartitionNumber);
                        }
                    }
                }
            }

            for (int i = 0; i < partsToProbe.Count; i++)
            {
                int pNum = partsToProbe[i];
                UefiDirectSetupResult mntRes = _diskService.InvokeWithEspMount<UefiDirectSetupResult>(diskNum, pNum, "", delegate(string drv)
                {
                    if (!allowNonFatFallback)
                    {
                        string mountedFs;
                        string mountedLbl;
                        if (!_diskService.StorageBackend.TryGetDriveFormatAndLabel(drv, out mountedFs, out mountedLbl) ||
                            !BootConstants.IsUefiFatFileSystem(mountedFs))
                        {
                            return null;
                        }
                    }

                    DirectoryVolumeInspector dirInsp = new DirectoryVolumeInspector(drv + @":\", "", "", null);
                    string foundEfi = useSelectedEfi
                        ? ((!string.IsNullOrEmpty(selectedPath) && dirInsp.FileExists(selectedPath)) ? selectedPath : "")
                        : UsbClassifierService.FindBestEfiBinary(dirInsp);

                    if (string.IsNullOrEmpty(foundEfi)) return null;
                    string ntD = _firmware.ResolveDosDeviceTarget(drv + ":");
                    string altD = !string.IsNullOrEmpty(ntD) ? ("partition=" + ntD) : "";
                    return RegisterFirmwareBcdTarget("partition=" + drv + ":", altD, foundEfi);
                }, null);

                if (mntRes != null)
                {
                    if (mntRes.Success || mntRes.StoreUnavailable || mntRes.UnsafeToReboot)
                        return mntRes;
                    if (!string.IsNullOrEmpty(mntRes.Error)) lastErr = mntRes.Error;
                }
            }

            if (!useSelectedEfi && allowNonFatFallback &&
                !string.IsNullOrEmpty(usbDiskItem.FallbackBootDevice) &&
                !string.IsNullOrEmpty(usbDiskItem.FallbackEfiRelPath))
            {
                return RegisterFirmwareBcdTarget(usbDiskItem.FallbackBootDevice, usbDiskItem.FallbackBootNtDevice, usbDiskItem.FallbackEfiRelPath);
            }

            fail.Error = lastErr;
            return fail;
        }

        public static byte[] NewGptEfiLoadOption(uint partitionNumber, ulong firstLba, ulong lbaCount, Guid partitionGuid, string efiPath)
        {
            if (partitionGuid == Guid.Empty) throw new ArgumentException("Invalid GPT partition GUID");
            return NewEfiHardDriveLoadOption(partitionNumber, firstLba, lbaCount, partitionGuid.ToByteArray(), 2, efiPath);
        }

        public static byte[] NewMbrEfiLoadOption(uint partitionNumber, ulong firstLba, ulong lbaCount, uint diskSignature, string efiPath)
        {
            if (diskSignature == 0 || partitionNumber > 4)
                throw new ArgumentException("Invalid MBR disk signature or primary partition number");
            byte[] signature = new byte[16];
            BitConverter.GetBytes(diskSignature).CopyTo(signature, 0);
            return NewEfiHardDriveLoadOption(partitionNumber, firstLba, lbaCount, signature, 1, efiPath);
        }

        public static byte[] NewEfiHardDriveLoadOption(uint partitionNumber, ulong firstLba, ulong lbaCount, byte[] signature, byte partitionFormat, string efiPath)
        {
            if (partitionNumber == 0 || firstLba == 0 || lbaCount == 0 ||
                signature == null || signature.Length != 16 ||
                string.IsNullOrEmpty(efiPath) ||
                !ValidEfiHardDrivePathRegex.IsMatch(efiPath) ||
                Regex.IsMatch(efiPath, @"\\\.\.?(?:\\|$)"))
            {
                throw new ArgumentException("Invalid EFI hard drive load option");
            }

            byte[] description = Encoding.Unicode.GetBytes(BootConstants.FirmwareBootNextLabel + "\0");
            byte[] file = Encoding.Unicode.GetBytes(efiPath + "\0");
            int pathLength = 42 + 4 + file.Length + 4;
            if (pathLength > ushort.MaxValue) throw new ArgumentException("EFI device path is too long");

            using (MemoryStream stream = new MemoryStream())
            using (BinaryWriter writer = new BinaryWriter(stream))
            {
                writer.Write((uint)1); // LOAD_OPTION_ACTIVE
                writer.Write((ushort)pathLength);
                writer.Write(description);
                writer.Write(new byte[] { 4, 1, 42, 0 }); // Media Hard Drive device path
                writer.Write(partitionNumber);
                writer.Write(firstLba);
                writer.Write(lbaCount);
                writer.Write(signature);
                writer.Write(partitionFormat);
                writer.Write(partitionFormat);
                writer.Write(new byte[] { 4, 4 }); // Media File Path device path
                writer.Write((ushort)(4 + file.Length));
                writer.Write(file);
                writer.Write(new byte[] { 127, 255, 4, 0 }); // End Entire device path
                return stream.ToArray();
            }
        }

        public static byte[] NewUsbEfiLoadOptionForLayout(UsbDiskBootInfo usb, NativeDiskRecord disk, NativeDiskLayout layout)
        {
            string method = GetUefiVariableUsbBootMethod(usb);
            if (string.IsNullOrEmpty(method) || disk == null || !disk.IsOnline || layout == null || layout.Partitions == null)
                return null;
            if (!string.Equals(method, "UEFI Variable " + layout.PartitionStyle, StringComparison.Ordinal))
                return null;

            NativePartitionRecord part = layout.Partitions.FirstOrDefault(delegate(NativePartitionRecord p) { return p.PartitionNumber == usb.BestBootPartNum; });
            int sectorSize = disk.LogicalSectorSize;
            if (part == null || sectorSize <= 0 || part.Offset <= 0 || part.Size <= 0 ||
                (part.Offset % sectorSize) != 0 || (part.Size % sectorSize) != 0 ||
                (usb.BestBootPartOffset.HasValue && usb.BestBootPartOffset.Value != part.Offset) ||
                (usb.BestBootPartSize.HasValue && usb.BestBootPartSize.Value != part.Size))
            {
                return null;
            }

            ulong firstLba = (ulong)(part.Offset / sectorSize);
            ulong lbaCount = (ulong)(part.Size / sectorSize);
            if (layout.PartitionStyle == "GPT")
            {
                Guid partGuid;
                if (string.IsNullOrEmpty(part.Guid) ||
                    !string.Equals(part.Guid, usb.BestBootPartGuid, StringComparison.OrdinalIgnoreCase) ||
                    !Guid.TryParse(part.Guid, out partGuid))
                {
                    return null;
                }
                return NewGptEfiLoadOption((uint)part.PartitionNumber, firstLba, lbaCount, partGuid, usb.BestEfiRelPath);
            }

            if (!usb.BestBootPartOffset.HasValue || !usb.BestBootPartSize.HasValue ||
                layout.DiskSignature == 0 || part.MbrType != usb.BestBootMbrType ||
                (usb.BestBootDiskSignature.HasValue && usb.BestBootDiskSignature.Value != 0 && layout.DiskSignature != usb.BestBootDiskSignature.Value))
            {
                return null;
            }
            return NewMbrEfiLoadOption((uint)part.PartitionNumber, firstLba, lbaCount, layout.DiskSignature, usb.BestEfiRelPath);
        }

        private static bool ByteArrayEquals(UefiVariableValue value, byte[] expected)
        {
            if (value == null || value.Error != 0 || value.Bytes == null || expected == null) return false;
            if (value.Bytes.Length != expected.Length) return false;
            for (int i = 0; i < expected.Length; i++)
            {
                if (value.Bytes[i] != expected[i]) return false;
            }
            return true;
        }

        private bool UndoUefiBootNextRegistration(string slot, byte[] nextBytes, byte[] option, bool nextAttempted, UefiVariableValue originalOrder)
        {
            UefiVariableValue order = _firmware.ReadUefiVariable("BootOrder");
            bool orderPreserved = order != null && order.Attributes == originalOrder.Attributes && ByteArrayEquals(order, originalOrder.Bytes);
            UefiVariableValue current = _firmware.ReadUefiVariable(slot);
            bool ownsSlot = ByteArrayEquals(current, option);
            UefiVariableValue next = _firmware.ReadUefiVariable("BootNext");

            if (nextAttempted && ownsSlot && ByteArrayEquals(next, nextBytes))
            {
                _firmware.WriteUefiBootVariable("BootNext", null);
                next = _firmware.ReadUefiVariable("BootNext");
            }
            if (next == null || next.Error != 203 || !orderPreserved) return false;

            current = _firmware.ReadUefiVariable(slot);
            if (current != null && current.Error == 203) return true;
            if (!ByteArrayEquals(current, option)) return false;

            _firmware.WriteUefiBootVariable(slot, null);
            UefiVariableValue afterSlot = _firmware.ReadUefiVariable(slot);
            return afterSlot != null && afterSlot.Error == 203;
        }

        public UefiBootNextRegisterResult RegisterUefiBootNext(byte[] option)
        {
            UefiBootNextRegisterResult result = new UefiBootNextRegisterResult();
            UefiVariableValue order = _firmware.ReadUefiVariable("BootOrder");
            UefiVariableValue next = _firmware.ReadUefiVariable("BootNext");
            UefiVariableValue current = _firmware.ReadUefiVariable("BootCurrent");

            result.UnsafeToReboot = (next != null && next.Error == 0);
            if (order == null || order.Error != 0 || order.Bytes == null || order.Bytes.Length < 2 || (order.Bytes.Length % 2) != 0 ||
                current == null || (current.Error != 203 && (current.Error != 0 || current.Bytes == null || current.Bytes.Length != 2)) ||
                next == null || next.Error != 203)
            {
                result.Error = string.Format("Safe UEFI BootNext baseline unavailable (BootOrder={0}, BootCurrent={1}, BootNext={2})",
                    order != null ? order.Error : -1,
                    current != null ? current.Error : -1,
                    next != null ? next.Error : -1);
                return result;
            }

            HashSet<int> reserved = new HashSet<int>();
            for (int i = 0; i < order.Bytes.Length; i += 2)
            {
                reserved.Add(BitConverter.ToUInt16(order.Bytes, i));
            }
            if (current.Error == 0) reserved.Add(BitConverter.ToUInt16(current.Bytes, 0));

            string slot = "";
            int chosenNumber = -1;
            for (int number = 0; number <= ushort.MaxValue; number++)
            {
                if (reserved.Contains(number)) continue;
                string name = string.Format("Boot{0:X4}", number);
                UefiVariableValue probe = _firmware.ReadUefiVariable(name);
                if (probe != null && probe.Error == 203)
                {
                    slot = name;
                    chosenNumber = number;
                    break;
                }
                if (probe == null || (probe.Error != 0 && probe.Error != 122 && probe.Error != 234))
                {
                    result.Error = string.Format("UEFI slot lookup failed for {0} (Win32 {1})", name, probe != null ? probe.Error : -1);
                    return result;
                }
            }

            if (string.IsNullOrEmpty(slot))
            {
                result.Error = "No unused UEFI Boot#### slot";
                return result;
            }

            byte[] nextBytes = BitConverter.GetBytes((ushort)chosenNumber);
            UefiVariableValue bootOrderNow = _firmware.ReadUefiVariable("BootOrder");
            UefiVariableValue nextNow = _firmware.ReadUefiVariable("BootNext");
            UefiVariableValue slotNow = _firmware.ReadUefiVariable(slot);
            if (bootOrderNow == null || bootOrderNow.Attributes != order.Attributes || !ByteArrayEquals(bootOrderNow, order.Bytes) ||
                nextNow == null || nextNow.Error != 203 ||
                slotNow == null || slotNow.Error != 203)
            {
                result.UnsafeToReboot = (nextNow != null && nextNow.Error == 0);
                result.Error = "UEFI boot variables changed before registration";
                return result;
            }

            bool nextAttempted = false;
            try
            {
                int writeErr = _firmware.WriteUefiBootVariable(slot, option);
                if (writeErr != 0) throw new InvalidOperationException("UEFI " + slot + " write failed (Win32 " + writeErr + ")");

                UefiVariableValue saved = _firmware.ReadUefiVariable(slot);
                if (saved == null || saved.Attributes != 7U || !ByteArrayEquals(saved, option))
                    throw new InvalidOperationException("UEFI " + slot + " read-back failed");

                UefiVariableValue midNext = _firmware.ReadUefiVariable("BootNext");
                if (midNext == null || midNext.Error != 203)
                    throw new InvalidOperationException("UEFI BootNext changed during registration");

                nextAttempted = true;
                writeErr = _firmware.WriteUefiBootVariable("BootNext", nextBytes);
                if (writeErr != 0) throw new InvalidOperationException("UEFI BootNext write failed (Win32 " + writeErr + ")");

                UefiVariableValue savedNext = _firmware.ReadUefiVariable("BootNext");
                UefiVariableValue savedOrder = _firmware.ReadUefiVariable("BootOrder");
                saved = _firmware.ReadUefiVariable(slot);
                if (savedNext == null || savedNext.Attributes != 7U || !ByteArrayEquals(savedNext, nextBytes) ||
                    saved == null || saved.Attributes != 7U || !ByteArrayEquals(saved, option) ||
                    savedOrder == null || savedOrder.Attributes != order.Attributes || !ByteArrayEquals(savedOrder, order.Bytes))
                {
                    throw new InvalidOperationException("UEFI BootNext or boot option read-back failed");
                }

                result.Success = true;
                result.Slot = slot;
            }
            catch (Exception ex)
            {
                result.Error = ex.Message;
                bool restored = false;
                try { restored = UndoUefiBootNextRegistration(slot, nextBytes, option, nextAttempted, order); }
                catch { }
                result.UnsafeToReboot = !restored;
                if (!restored) result.Error = result.Error + "; UEFI rollback could not be verified";
            }

            return result;
        }

        public UefiBootNextRegisterResult InvokeUefiVariableUsbBootSetup(UsbDiskBootInfo usb)
        {
            if (string.IsNullOrEmpty(GetUefiVariableUsbBootMethod(usb)))
                return null;

            Mutex mutex = null;
            bool ownsMutex = false;
            bool privAdjusted = false;
            bool privWasEnabled = false;
            try
            {
                NativeDiskRecord disk = _diskService.StorageBackend.ReadDiskByNumber(usb.DiskNumber);
                NativeDiskLayout layout = _diskService.StorageBackend.ReadLayout(usb.DiskNumber);
                byte[] option = NewUsbEfiLoadOptionForLayout(usb, disk, layout);
                if (option == null) return null;

                mutex = new Mutex(false, @"Global\OneClickUsbBootVariables");
                try { ownsMutex = mutex.WaitOne(0); }
                catch (AbandonedMutexException) { ownsMutex = true; }
                if (!ownsMutex) throw new InvalidOperationException("Another UEFI BootNext registration is in progress");

                int status = _firmware.AdjustPrivilege(22, true, out privWasEnabled);
                if (status != 0)
                    throw new InvalidOperationException(string.Format("Cannot enable SeSystemEnvironmentPrivilege (NTSTATUS 0x{0:X8})", status));
                privAdjusted = true;

                // Clean any stale Boot#### slots left by earlier runs before picking a fresh slot
                UefiVariableValue curNext = _firmware.ReadUefiVariable("BootNext");
                if (curNext != null && curNext.Error == 203)
                {
                    CleanStaleBootNextSlotsLocked("");
                }

                return RegisterUefiBootNext(option);
            }
            catch (Exception ex)
            {
                UefiBootNextRegisterResult err = new UefiBootNextRegisterResult();
                err.Success = false;
                err.Error = ex.Message;
                return err;
            }
            finally
            {
                if (privAdjusted && !privWasEnabled)
                {
                    bool unused;
                    _firmware.AdjustPrivilege(22, false, out unused);
                }
                if (ownsMutex && mutex != null)
                {
                    try { mutex.ReleaseMutex(); } catch { }
                }
                if (mutex != null) mutex.Dispose();
            }
        }

        private void CleanStaleBootNextSlotsLocked(string keepUefiSlot)
        {
            HashSet<int> reserved = new HashSet<int>();
            UefiVariableValue order = _firmware.ReadUefiVariable("BootOrder");
            if (order != null && order.Error == 0 && order.Bytes != null && (order.Bytes.Length % 2) == 0)
            {
                for (int i = 0; i < order.Bytes.Length; i += 2)
                    reserved.Add(BitConverter.ToUInt16(order.Bytes, i));
            }
            UefiVariableValue current = _firmware.ReadUefiVariable("BootCurrent");
            if (current != null && current.Error == 0 && current.Bytes != null && current.Bytes.Length == 2)
            {
                reserved.Add(BitConverter.ToUInt16(current.Bytes, 0));
            }
            int maxSlot = Math.Min(65535, Math.Max(0, _firmware.MaxStaleSlotScanIndex));
            for (int num = 0; num <= maxSlot; num++)
            {
                if (reserved.Contains(num)) continue;
                string slotName = string.Format("Boot{0:X4}", num);
                if (!string.IsNullOrEmpty(keepUefiSlot) && string.Equals(slotName, keepUefiSlot, StringComparison.OrdinalIgnoreCase))
                    continue;
                UefiVariableValue val = _firmware.ReadUefiVariable(slotName);
                if (val != null && val.Error == 0 && IsOneClickBootNextOptionPayload(val.Bytes))
                {
                    _firmware.WriteUefiBootVariable(slotName, null);
                }
            }
        }

        /// <summary>
        /// Executes the 4-stage UEFI Direct Boot chain:
        /// 1) Preferred Native NVRAM -> 2) BCD (/addlast + Read-Back) -> 3) Other Native NVRAM -> 4) Raw UEFI Variable (GPT/MBR).
        /// </summary>
        public UefiDirectSetupResult ExecuteFourStageDirectBoot(SystemHardwareInfo sysInfo, UsbBootDecision decision)
        {
            UefiDirectSetupResult output = new UefiDirectSetupResult();
            if (decision == null || decision.TargetUsb == null || (decision.Rule != 0 && decision.Rule != 2))
            {
                output.Error = "DIRECT_USB_BOOT_REQUIRED";
                return output;
            }

            UsbDiskBootInfo targetUsb = decision.TargetUsb;
            DirectUsbBootPlan bootPlan = GetDirectUsbBootPlan(sysInfo, targetUsb, decision.MatchedNvram);
            bool allowNonFatFb = !(sysInfo != null && IsStrictFatVendor(sysInfo.HintVendor));

            bool registeredOk = false;
            bool unsafeToReboot = false;
            string lastErr = "";
            string method = "";
            string guid = "";
            string slot = "";

            // Stage 1: Preferred Native NVRAM
            if (bootPlan.PreferredNative != null)
            {
                BootSequenceWriteResult seqCheck = SetVerifiedBootSequence(bootPlan.PreferredNative.Identifier);
                if (seqCheck.Success)
                {
                    registeredOk = true;
                    method = "Native NVRAM";
                    guid = bootPlan.PreferredNative.Identifier;
                }
                else
                {
                    lastErr = seqCheck.Error;
                    unsafeToReboot = seqCheck.UnsafeToReboot;
                }
            }

            // Stage 2: BCD Firmware Application (/addlast + Read-Back)
            if (!registeredOk && !unsafeToReboot && targetUsb.CanDirectEfiBoot)
            {
                UefiDirectSetupResult dSet = InvokeDirectUsbEfiBootSetup(targetUsb, allowNonFatFb);
                if (dSet.Success)
                {
                    registeredOk = true;
                    method = "BCD";
                    guid = dSet.Guid;
                }
                else
                {
                    lastErr = dSet.Error;
                    unsafeToReboot = dSet.UnsafeToReboot;
                }
            }

            // Stage 3: Other Verified Native NVRAM
            for (int i = 0; i < bootPlan.OtherNative.Count; i++)
            {
                if (registeredOk || unsafeToReboot) break;
                MatchedNvramEntry cand = bootPlan.OtherNative[i];
                BootSequenceWriteResult seqCheck2 = SetVerifiedBootSequence(cand.Identifier);
                registeredOk = seqCheck2.Success;
                if (registeredOk)
                {
                    method = "Native NVRAM";
                    guid = cand.Identifier;
                }
                unsafeToReboot = seqCheck2.UnsafeToReboot;
                if (string.IsNullOrEmpty(lastErr) || unsafeToReboot)
                    lastErr = seqCheck2.Error;
            }

            // Stage 4: Raw UEFI Variable (GPT / MBR)
            if (!registeredOk && !unsafeToReboot && targetUsb.CanDirectEfiBoot)
            {
                UefiBootNextRegisterResult uefiRes = InvokeUefiVariableUsbBootSetup(targetUsb);
                if (uefiRes != null)
                {
                    registeredOk = uefiRes.Success;
                    if (registeredOk)
                    {
                        method = bootPlan.VariableMethod;
                        slot = uefiRes.Slot;
                    }
                    unsafeToReboot = uefiRes.UnsafeToReboot;
                    if (!string.IsNullOrEmpty(uefiRes.Error))
                        lastErr = (lastErr + "; " + uefiRes.Error).TrimStart(';', ' ');
                }
            }

            output.Success = registeredOk;
            output.Method = method;
            output.Guid = guid;
            output.Slot = slot;
            output.UnsafeToReboot = unsafeToReboot;
            output.Error = registeredOk ? "" : lastErr;
            return output;
        }

        public static bool IsStrictFatVendor(string hintVendor)
        {
            if (string.IsNullOrEmpty(hintVendor)) return false;
            for (int i = 0; i < StrictFatVendors.Length; i++)
            {
                if (string.Equals(StrictFatVendors[i], hintVendor, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            return false;
        }
    }
}
