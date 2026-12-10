using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Management;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;

namespace OneClickUsbBoot.Core.Services
{
    public interface IBiosEnvironmentSource
    {
        Dictionary<string, string> ReadSmbiosInfo();
        Dictionary<string, string> ReadRegistryBiosInfo();
        string ReadCpuName();
        string GetComputerName();
        string GetNativeFirmwareMode();
        int? ReadPeFirmwareTypeRegistry();
        bool DoesSecureBootStateKeyExist();
        int? ReadUefiSecureBootEnabledRegistry();
        string GetSecureBootApiSignal();
        string ReadReAgentInstallState();
        List<VendorBiosSettingItem> QueryHpBiosSettings(out List<VendorBiosSettingItem> orderedList);
        List<VendorBiosSettingItem> QueryDellBiosSettings();
        List<VendorBiosSettingItem> QueryLenovoBiosSettings();
    }

    public sealed class Win32BiosEnvironmentSource : IBiosEnvironmentSource
    {
        private readonly IFirmwareProvider _firmwareProvider;

        public Win32BiosEnvironmentSource()
            : this(new Win32FirmwareProvider())
        {
        }

        public Win32BiosEnvironmentSource(IFirmwareProvider firmwareProvider)
        {
            _firmwareProvider = firmwareProvider ?? new Win32FirmwareProvider();
        }

        public Dictionary<string, string> ReadSmbiosInfo()
        {
            return Win32Smbios.ReadSystemSmbios();
        }

        public Dictionary<string, string> ReadRegistryBiosInfo()
        {
            Dictionary<string, string> map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DESCRIPTION\System\BIOS"))
                {
                    if (key != null)
                    {
                        string[] names = key.GetValueNames();
                        for (int i = 0; i < names.Length; i++)
                        {
                            object val = key.GetValue(names[i]);
                            if (val != null)
                            {
                                string[] arr = val as string[];
                                map[names[i]] = arr != null ? string.Join(" ", arr) : val.ToString();
                            }
                        }
                    }
                }
            }
            catch
            {
            }
            return map;
        }

        public string ReadCpuName()
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DESCRIPTION\System\CentralProcessor\0"))
                {
                    if (key != null)
                    {
                        object val = key.GetValue("ProcessorNameString");
                        if (val != null) return val.ToString().Trim();
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        public string GetComputerName()
        {
            return Environment.GetEnvironmentVariable("COMPUTERNAME") ?? Environment.MachineName ?? "";
        }

        public string GetNativeFirmwareMode()
        {
            return _firmwareProvider.GetNativeFirmwareMode();
        }

        public int? ReadPeFirmwareTypeRegistry()
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control"))
                {
                    if (key != null)
                    {
                        object val = key.GetValue("PEFirmwareType");
                        if (val != null) return Convert.ToInt32(val);
                    }
                }
            }
            catch
            {
            }
            return null;
        }

        public bool DoesSecureBootStateKeyExist()
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\SecureBoot\State"))
                {
                    return key != null;
                }
            }
            catch
            {
                return false;
            }
        }

        public int? ReadUefiSecureBootEnabledRegistry()
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\SecureBoot\State"))
                {
                    if (key != null)
                    {
                        object val = key.GetValue("UEFISecureBootEnabled");
                        if (val != null) return Convert.ToInt32(val);
                    }
                }
            }
            catch
            {
            }
            return null;
        }

        public string GetSecureBootApiSignal()
        {
            return _firmwareProvider.GetSecureBootApiSignal();
        }

        public string ReadReAgentInstallState()
        {
            try
            {
                string xmlPath = Path.Combine(Win32Firmware.GetNativeSystemDirectory(), @"Recovery\ReAgent.xml");
                if (!File.Exists(xmlPath)) return "";
                string raw = File.ReadAllText(xmlPath);
                string withoutComments = Regex.Replace(raw, @"<!--[\s\S]*?-->", "");
                Match m = Regex.Match(withoutComments, @"<InstallState\b[^>]*\bstate\s*=\s*[""']([^""']+)[""']", RegexOptions.IgnoreCase);
                return m.Success ? m.Groups[1].Value.Trim() : "";
            }
            catch
            {
                return "";
            }
        }

        public List<VendorBiosSettingItem> QueryHpBiosSettings(out List<VendorBiosSettingItem> orderedList)
        {
            orderedList = new List<VendorBiosSettingItem>();
            List<VendorBiosSettingItem> list = new List<VendorBiosSettingItem>();
            string[] classes = new string[] { "HP_BIOSEnumeration", "HPBIOS_BIOSEnumeration", "HP_BIOSSetting" };
            for (int i = 0; i < classes.Length; i++)
            {
                QueryWmiClassSafe(@"root\HP\InstrumentedBIOS", classes[i], list);
            }
            QueryWmiClassSafe(@"root\HP\InstrumentedBIOS", "HP_BIOSOrderedList", orderedList);
            return list;
        }

        public List<VendorBiosSettingItem> QueryDellBiosSettings()
        {
            List<VendorBiosSettingItem> list = new List<VendorBiosSettingItem>();
            QueryWmiClassSafe(@"root\dcim\sysman", "DCIM_BIOSEnumeration", list);
            QueryWmiClassSafe(@"root\dcim\sysman\biosattributes", "EnumerationAttribute", list);
            QueryWmiClassSafe(@"root\dcim\sysman\biosattributes", "BooleanAttribute", list);
            return list;
        }

        public List<VendorBiosSettingItem> QueryLenovoBiosSettings()
        {
            List<VendorBiosSettingItem> list = new List<VendorBiosSettingItem>();
            QueryWmiClassSafe(@"root\WMI", "Lenovo_BiosSetting", list);
            return list;
        }

        private static void QueryWmiClassSafe(string ns, string className, List<VendorBiosSettingItem> target)
        {
            try
            {
                EnumerationOptions opts = new EnumerationOptions();
                opts.Timeout = TimeSpan.FromSeconds(4);
                opts.ReturnImmediately = true;
                using (ManagementObjectSearcher searcher = new ManagementObjectSearcher(ns, "SELECT * FROM " + className, opts))
                using (ManagementObjectCollection col = searcher.Get())
                {
                    foreach (ManagementBaseObject obj in col)
                    {
                        using (obj)
                        {
                            VendorBiosSettingItem item = new VendorBiosSettingItem();
                            item.Name = GetPropString(obj, "Name");
                            item.AttributeName = GetPropString(obj, "AttributeName");
                            item.CurrentValue = GetPropJoined(obj, "CurrentValue");
                            item.AttributeValue = GetPropJoined(obj, "AttributeValue");
                            item.Value = GetPropJoined(obj, "Value");
                            item.CurrentSetting = GetPropString(obj, "CurrentSetting");
                            item.PossibleValues = GetPropArray(obj, "PossibleValues");
                            item.PossibleValuesDescription = GetPropArray(obj, "PossibleValuesDescription");
                            target.Add(item);
                        }
                    }
                }
            }
            catch
            {
                // Golden-image WMI damage or missing vendor WMI namespace -> silently degrade
            }
        }

        private static string GetPropString(ManagementBaseObject obj, string propName)
        {
            try
            {
                PropertyData pd = obj.Properties[propName];
                if (pd != null && pd.Value != null) return pd.Value.ToString().Trim();
            }
            catch { }
            return "";
        }

        private static string GetPropJoined(ManagementBaseObject obj, string propName)
        {
            try
            {
                PropertyData pd = obj.Properties[propName];
                if (pd == null || pd.Value == null) return "";
                Array arr = pd.Value as Array;
                if (arr != null)
                {
                    List<string> vals = new List<string>();
                    foreach (object elem in arr)
                    {
                        if (elem != null) vals.Add(elem.ToString());
                    }
                    return string.Join(",", vals).Trim();
                }
                return pd.Value.ToString().Trim();
            }
            catch { }
            return "";
        }

        private static string[] GetPropArray(ManagementBaseObject obj, string propName)
        {
            try
            {
                PropertyData pd = obj.Properties[propName];
                if (pd == null || pd.Value == null) return null;
                Array arr = pd.Value as Array;
                if (arr != null)
                {
                    List<string> vals = new List<string>();
                    foreach (object elem in arr)
                    {
                        vals.Add(elem != null ? elem.ToString() : "");
                    }
                    return vals.ToArray();
                }
                return new string[] { pd.Value.ToString() };
            }
            catch { }
            return null;
        }
    }

    public sealed class VendorBiosService
    {
        private static readonly string[] SamsungAssetCodes = new string[] { "S3", "S4", "S5", "S8", "S9", "NS" };
        private static readonly string[] HpStrictAssetCodes = new string[] { "H1", "H2", "H4", "HS", "H6", "H8", "H9", "HB", "HC", "HE", "NH" };
        private static readonly string[] DellAssetCodes = new string[] { "D1", "D4", "D7", "D8", "DP", "DC", "ND" };
        private static readonly string[] LgAssetCodes = new string[] { "L6", "L7", "NL" };

        private readonly IBiosEnvironmentSource _env;
        private readonly DiskInventoryService _diskService;
        private readonly IProcessRunner _processRunner;

        public VendorBiosService()
            : this(new Win32BiosEnvironmentSource(), new DiskInventoryService(), new Win32ProcessRunner())
        {
        }

        public VendorBiosService(IBiosEnvironmentSource env, DiskInventoryService diskService, IProcessRunner processRunner)
        {
            _env = env ?? new Win32BiosEnvironmentSource();
            _diskService = diskService ?? new DiskInventoryService();
            _processRunner = processRunner ?? new Win32ProcessRunner();
        }

        /// <summary>
        /// Asan Medical Center PC asset matrix resolver (AGENTS.md Section 5).
        /// Cross-checks asset code, purchase year, SMBIOS manufacturer/product, and CPU generation
        /// while preventing H0/H7/HD/H3 mixed/reused asset codes from misclassifying non-HP boards.
        /// </summary>
        public static HospitalModelProfile ResolveHospitalModelProfile(string vendor, string hintVendor, string modelName, string cpuName, string compName)
        {
            HospitalModelProfile prof = new HospitalModelProfile();
            string assetCode = "";
            int assetYear = -1;

            if (!string.IsNullOrEmpty(compName))
            {
                Match m = Regex.Match(compName.Trim(), @"^(?i)[CX](\d{2})\d{3,5}([A-Z0-9]{2})$");
                if (m.Success)
                {
                    int yy = int.Parse(m.Groups[1].Value);
                    assetYear = yy <= 40 ? (2000 + yy) : (1900 + yy);
                    assetCode = m.Groups[2].Value.ToUpperInvariant();
                }
            }

            string cpu = cpuName ?? "";
            string mod = string.IsNullOrEmpty(modelName) ? "Desktop PC" : modelName;

            bool h3Legacy = assetCode == "H3" && (assetYear == 2013 || assetYear == 2014) && Regex.IsMatch(cpu, @"\b(?:i5-3470|i7-3770)\b", RegexOptions.IgnoreCase);
            bool h3Modern = assetCode == "H3" && assetYear == 2024 && Regex.IsMatch(cpu, @"\bi5-13500\b", RegexOptions.IgnoreCase);

            string effVendor = (vendor != "Standard" && !string.IsNullOrEmpty(vendor))
                ? vendor
                : ((hintVendor != "Standard" && !string.IsNullOrEmpty(hintVendor)) ? hintVendor : "");

            if (string.IsNullOrEmpty(effVendor) && !string.IsNullOrEmpty(assetCode))
            {
                if (ContainsIgnoreCase(SamsungAssetCodes, assetCode)) effVendor = "Samsung";
                else if (ContainsIgnoreCase(HpStrictAssetCodes, assetCode) || h3Legacy || h3Modern) effVendor = "HP";
                else if (ContainsIgnoreCase(DellAssetCodes, assetCode)) effVendor = "Dell";
                else if (ContainsIgnoreCase(LgAssetCodes, assetCode)) effVendor = "LG";
            }

            string genFamily = "";
            string resolvedModel = mod;
            bool isGenericModel = Regex.IsMatch(resolvedModel, @"^(?i)(Desktop PC|Samsung Desktop System|HP Desktop|Dell System)$");

            if (effVendor == "Samsung")
            {
                if (Regex.IsMatch(mod, @"(?i)DB400T9A|DM500T9A") || assetCode == "S9" || Regex.IsMatch(cpu, @"i[3579]-9\d{3}", RegexOptions.IgnoreCase))
                {
                    genFamily = "SAMSUNG_DB400T";
                    if (isGenericModel && assetCode == "S9") resolvedModel = "Samsung Desktop (S9)";
                }
                else if (Regex.IsMatch(mod, @"(?i)DB400T8A|DB400T7B|DM500T8A") || assetCode == "S8" || Regex.IsMatch(cpu, @"i[3579]-8\d{3}", RegexOptions.IgnoreCase))
                {
                    genFamily = "SAMSUNG_DB400T";
                    if (isGenericModel && assetCode == "S8") resolvedModel = "Samsung Desktop (S8)";
                }
                else if (assetCode == "S3" || assetCode == "S4" || assetCode == "S5" || Regex.IsMatch(cpu, @"i[357]-(650|2\d{3})\b", RegexOptions.IgnoreCase))
                {
                    genFamily = "SAMSUNG_LEGACY";
                    if (isGenericModel) resolvedModel = "Samsung Desktop (" + (!string.IsNullOrEmpty(assetCode) ? assetCode : "Legacy") + ")";
                }
                else
                {
                    genFamily = "SAMSUNG_DB400T";
                }
            }
            else if (effVendor == "HP" && assetCode == "H3" && isGenericModel)
            {
                if (h3Legacy)
                {
                    genFamily = "HP_PRODESK_G1_G5";
                    resolvedModel = "HP Compaq Pro 6300";
                }
                else if (h3Modern)
                {
                    genFamily = "HP_G8_G9";
                    resolvedModel = "HP Elite Tower 800 G9";
                }
            }
            else if (effVendor == "HP")
            {
                bool isModernCpu = Regex.IsMatch(cpu, @"i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra|Core\s+[3579]\s+\d{3}|Ryzen\s+[3579]\s+(?:PRO\s+)?[4-9]\d{3}", RegexOptions.IgnoreCase);
                bool isLegacyOrProDeskCpu = Regex.IsMatch(cpu, @"i[3579]-[2-9]\d{3}", RegexOptions.IgnoreCase);

                if (Regex.IsMatch(mod, @"(?i)\bG(6|7|8|9|10|11)\b|Elite\s+Tower\s+[68]00|Pro\s+Tower\s+[24]00|Elite\s+(Mini|SFF)\s+[68]00") ||
                    isModernCpu ||
                    (!isLegacyOrProDeskCpu && (ContainsIgnoreCase(new string[] { "H1", "H2", "HB", "HC", "HE" }, assetCode) || (assetCode == "H3" && assetYear >= 2022))))
                {
                    genFamily = "HP_G8_G9";
                    if (isGenericModel)
                    {
                        if (assetCode == "H1" || (assetCode == "H2" && assetYear < 2024))
                            resolvedModel = "HP Desktop (" + assetCode + ")";
                        else if (Regex.IsMatch(cpu, @"i[3579]-10\d{3}", RegexOptions.IgnoreCase))
                            resolvedModel = "HP EliteDesk 800 G6";
                        else if (Regex.IsMatch(cpu, @"i[3579]-1[2-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra", RegexOptions.IgnoreCase) ||
                                 ((assetCode == "H2" || assetCode == "H3") && assetYear >= 2024))
                            resolvedModel = "HP Elite Tower 800 G9";
                        else
                            resolvedModel = "HP EliteDesk 800 G8";
                    }
                }
                else if (Regex.IsMatch(mod, @"(?i)ProDesk\s+[46]00\s*G[1-5]|EliteDesk\s+[78]00\s*G[1-5]|Compaq\s+(Pro\s+6300|Elite\s+8300)") ||
                         isLegacyOrProDeskCpu ||
                         ContainsIgnoreCase(new string[] { "H3", "H4", "HS", "H6", "HD", "H8", "H9", "H0" }, assetCode))
                {
                    genFamily = "HP_PRODESK_G1_G5";
                    if (isGenericModel)
                    {
                        if (assetCode == "H8")
                            resolvedModel = Regex.IsMatch(cpu, @"\bi5-7500\b", RegexOptions.IgnoreCase) ? "HP ProDesk 600 G3" : "HP ProDesk 600 (H8, G2/G3)";
                        else if (assetCode == "H6")
                            resolvedModel = "HP ProDesk 600 G2";
                        else if (assetCode == "HD")
                            resolvedModel = "HP ProDesk 600 G2 DM";
                        else if (assetCode == "H4" || assetCode == "HS")
                            resolvedModel = "HP ProDesk 600 G1";
                        else
                            resolvedModel = "HP ProDesk Desktop";
                    }
                }
            }
            else if (effVendor == "Dell")
            {
                if (Regex.IsMatch(mod, @"(?i)OptiPlex\s*(Tower|Plus|SFF|Micro)?\s*(7010|7020|5090|7090|3090|3080|5080|7080)|Dell\s+Pro\s+(Tower|Max|Slim|Micro)|Precision\s+\d{4}") ||
                    assetCode == "D8" || assetCode == "DP" ||
                    Regex.IsMatch(cpu, @"i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra", RegexOptions.IgnoreCase))
                {
                    genFamily = "DELL_MODERN";
                    if (isGenericModel)
                    {
                        if (assetCode == "DP") resolvedModel = "Dell Precision Tower (DP)";
                        else if (assetCode == "D8") resolvedModel = "Dell Desktop (D8)";
                        else resolvedModel = "Dell Desktop";
                    }
                }
                else if (Regex.IsMatch(mod, @"(?i)OptiPlex\s*(3070|5070|7070|3060|5060|7060|3050|5050|7050|3040|5040|7040)") ||
                         assetCode == "D1" ||
                         Regex.IsMatch(cpu, @"i[3579]-[6-9]\d{3}", RegexOptions.IgnoreCase))
                {
                    genFamily = "DELL_OPTIPLEX_70";
                    if (isGenericModel)
                        resolvedModel = assetCode == "D1" ? "Dell Desktop (D1)" : "Dell Desktop";
                }
            }

            prof.EffectiveVendor = effVendor;
            prof.AssetCode = assetCode;
            prof.AssetYear = assetYear;
            prof.GenFamily = genFamily;
            prof.ModelName = resolvedModel;
            return prof;
        }

        public SystemHardwareInfo GetSystemInfo()
        {
            Dictionary<string, string> smbios = _env.ReadSmbiosInfo() ?? new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Dictionary<string, string> rb = _env.ReadRegistryBiosInfo() ?? new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            string cpuName = _env.ReadCpuName() ?? "";
            string compName = _env.GetComputerName() ?? "";

            string[] vendorCandidates = new string[]
            {
                GetMapVal(rb, "SystemManufacturer"), GetMapVal(smbios, "SystemManufacturer"),
                GetMapVal(rb, "BaseBoardManufacturer"), GetMapVal(smbios, "BaseBoardManufacturer"),
                GetMapVal(rb, "BIOSVendor"), GetMapVal(smbios, "BIOSVendor")
            };

            string rawVendor = string.Join(" ", vendorCandidates.Where(delegate(string s) { return !string.IsNullOrWhiteSpace(s); }).Distinct(StringComparer.OrdinalIgnoreCase)).Trim();

            Regex placeholderRe = new Regex(@"^(?i)(System Product Name|To be filled.*|Default string|All Series|Not Specified|None|OEM|Desktop|Samsung Desktop System|HP Desktop|Dell System|Standard PC.*)$");
            string[] modelCandidates = new string[]
            {
                GetMapVal(rb, "SystemProductName"), GetMapVal(smbios, "SystemProductName"),
                GetMapVal(rb, "SystemVersion"), GetMapVal(smbios, "SystemVersion"),
                GetMapVal(rb, "SystemFamily"), GetMapVal(smbios, "SystemFamily"),
                GetMapVal(rb, "BaseBoardProduct"), GetMapVal(smbios, "BaseBoardProduct")
            };

            string modelName = "Desktop PC";
            for (int i = 0; i < modelCandidates.Length; i++)
            {
                string mc = (modelCandidates[i] ?? "").Trim();
                if (!string.IsNullOrEmpty(mc) && !placeholderRe.IsMatch(mc))
                {
                    modelName = mc;
                    break;
                }
            }

            string vendor = "Standard";
            List<string> probeSources = new List<string>(vendorCandidates);
            probeSources.Add(modelName);
            for (int i = 0; i < probeSources.Count; i++)
            {
                string src = probeSources[i];
                if (string.IsNullOrEmpty(src)) continue;
                if (Regex.IsMatch(src, @"(?i)Samsung|\bSEC\b|\bDB400T|\bDM500T")) { vendor = "Samsung"; break; }
                if (Regex.IsMatch(src, @"(?i)\bHP\b|Hewlett-Packard|HP Inc|\bProDesk\b|\bEliteDesk\b|\bElite\s+Tower\b")) { vendor = "HP"; break; }
                if (Regex.IsMatch(src, @"(?i)\bDell\b|\bOptiPlex\b")) { vendor = "Dell"; break; }
            }

            string hintVendor = vendor;
            if (vendor == "Standard")
            {
                if (Regex.IsMatch(rawVendor, @"(?i)\bLenovo\b|ThinkCentre|ThinkPad")) hintVendor = "Lenovo";
                else if (Regex.IsMatch(rawVendor, @"(?i)\bLG\b|LG Electronics")) hintVendor = "LG";
                else if (Regex.IsMatch(rawVendor, @"(?i)ASUS|ASUSTeK")) hintVendor = "ASUS";
                else if (Regex.IsMatch(rawVendor, @"(?i)ASRock")) hintVendor = "ASRock";
                else if (Regex.IsMatch(rawVendor, @"(?i)Gigabyte")) hintVendor = "Gigabyte";
                else if (Regex.IsMatch(rawVendor, @"(?i)Micro-Star|\bMSI\b")) hintVendor = "MSI";
                else if (Regex.IsMatch(rawVendor, @"(?i)Microsoft Corporation") && Regex.IsMatch(modelName, @"(?i)Surface")) hintVendor = "Surface";
            }

            HospitalModelProfile hospProf = ResolveHospitalModelProfile(vendor, hintVendor, modelName, cpuName, compName);
            if (vendor == "Standard" && (hospProf.EffectiveVendor == "Samsung" || hospProf.EffectiveVendor == "HP" || hospProf.EffectiveVendor == "Dell"))
            {
                vendor = hospProf.EffectiveVendor;
                hintVendor = vendor;
            }
            else if (hintVendor == "Standard" && !string.IsNullOrEmpty(hospProf.EffectiveVendor))
            {
                hintVendor = hospProf.EffectiveVendor;
            }
            modelName = hospProf.ModelName;

            SystemHardwareInfo info = new SystemHardwareInfo();
            info.Vendor = vendor;
            info.HintVendor = hintVendor;
            info.ModelName = modelName;
            info.AssetCode = hospProf.AssetCode;
            info.AssetYear = hospProf.AssetYear;
            info.GenFamily = hospProf.GenFamily;
            info.CpuName = cpuName;
            info.ComputerName = compName;
            info.RawVendor = rawVendor;
            string regBiosVer = GetMapVal(rb, "BIOSVersion");
            info.BiosVersion = !string.IsNullOrEmpty(regBiosVer) ? regBiosVer : GetMapVal(smbios, "BIOSVersion");
            PopulateVendorHotkeyGuides(info);
            return info;
        }

        private static void PopulateVendorHotkeyGuides(SystemHardwareInfo info)
        {
            string hv = info.HintVendor ?? "Standard";
            switch (hv)
            {
                case "HP":
                    if (info.GenFamily == "HP_G8_G9")
                        info.BiosHint = "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCCB4\uD06C, Fast Boot \uCCB4\uD06C \uD574\uC81C";
                    else if (info.GenFamily == "HP_PRODESK_G1_G5")
                        info.BiosHint = "HP BIOS Esc/F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uB610\uB294 Removable Media Boot \uD65C\uC131\uD654";
                    else
                        info.BiosHint = "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uD65C\uC131\uD654, Fast Boot \uBE44\uD65C\uC131\uD654";
                    info.BiosGuideShort = "HP \u00B7 BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9";
                    info.BootMenuKey = "F9";
                    info.BiosSetupKey = info.GenFamily == "HP_PRODESK_G1_G5" ? "Esc/F10" : "F10";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30";
                    break;
                case "Dell":
                    info.BiosHint = "Dell BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot Configuration\uC5D0\uC11C Enable USB Boot Support \uCF1C\uAE30, Fastboot\uB294 Thorough \uAD8C\uC7A5";
                    info.BiosGuideShort = "Dell \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12";
                    info.BootMenuKey = "F12";
                    info.BiosSetupKey = "F2";
                    info.BiosSaveKey = "Apply/Exit";
                    info.BiosShortAction = "Boot Configuration\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fastboot\uC740 Thorough \uC124\uC815";
                    break;
                case "Samsung":
                    info.BiosHint = "\uC0BC\uC131 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10/F12 \u00B7 Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, Secure Boot Control \uB044\uAE30";
                    info.BiosGuideShort = "\uC0BC\uC131 \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \uB610\uB294 F12";
                    info.BootMenuKey = "F10/F12";
                    info.BiosSetupKey = "F2";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot Control \uB044\uAE30";
                    break;
                case "Lenovo":
                    info.BiosHint = "Lenovo BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "Lenovo \u00B7 BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12";
                    info.BootMenuKey = "F12";
                    info.BiosSetupKey = "F1";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fast Boot\u00B7Secure Boot \uB044\uAE30";
                    break;
                case "LG":
                    info.BiosHint = "LG BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "LG \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10";
                    info.BootMenuKey = "F10";
                    info.BiosSetupKey = "F2";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                case "ASUS":
                    info.BiosHint = "ASUS BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot\uB294 Other OS \uC120\uD0DD";
                    info.BiosGuideShort = "ASUS \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8";
                    info.BootMenuKey = "F8";
                    info.BiosSetupKey = "F2/Del";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                case "ASRock":
                    info.BiosHint = "ASRock BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "ASRock \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11";
                    info.BootMenuKey = "F11";
                    info.BiosSetupKey = "F2/Del";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                case "Gigabyte":
                    info.BiosHint = "Gigabyte BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "Gigabyte \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12";
                    info.BootMenuKey = "F12";
                    info.BiosSetupKey = "Del";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                case "MSI":
                    info.BiosHint = "MSI BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Settings > Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "MSI \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11";
                    info.BootMenuKey = "F11";
                    info.BiosSetupKey = "Del";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                case "Surface":
                    info.BiosHint = "Surface UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0 \u00B7 Boot Configuration\uC5D0\uC11C USB Storage \uCF1C\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "Surface \u00B7 UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0";
                    info.BootMenuKey = "\uBCFC\uB968 \uC5C5+\uC804\uC6D0";
                    info.BiosSetupKey = "\uBCFC\uB968 \uC5C5+\uC804\uC6D0";
                    info.BiosSaveKey = "Exit";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
                default:
                    info.BiosHint = "BIOS F2/Del \u00B7 USB Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    info.BiosGuideShort = "BIOS F2 \uB610\uB294 Del \u00B7 \uBD80\uD305 \uBA54\uB274 \uB2E8\uCD95\uD0A4";
                    info.BootMenuKey = "F12/F11/F9";
                    info.BiosSetupKey = "F2/Del";
                    info.BiosSaveKey = "F10";
                    info.BiosShortAction = "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30";
                    break;
            }
        }

        public BootModeDiagnostics GetBootModeDiagnostics(DiskInventory inventory)
        {
            BootModeDiagnostics diag = new BootModeDiagnostics();
            string apiSignal = _env.GetNativeFirmwareMode();
            string bcdSignal = "Unknown";
            string regSignal = "Unknown";
            string diskSignal = "Unknown";
            bool hasRecoverySeq = false;
            bool recoveryDisabled = false;

            diag.Signals.Add("GetFirmwareType = " + apiSignal);

            ProcessRunResult res = _processRunner.Run("bcdedit.exe", "/enum {current}", null, 30000, null);
            bool bcdCurrentReadOk = (res.ExitCode == 0);
            if (bcdCurrentReadOk && res.Lines != null)
            {
                for (int i = 0; i < res.Lines.Count; i++)
                {
                    string s = res.Lines[i] ?? "";
                    string t = s.Trim();
                    if (bcdSignal == "Unknown")
                    {
                        if (Regex.IsMatch(s, @"winload\.efi", RegexOptions.IgnoreCase)) bcdSignal = "UEFI";
                        else if (Regex.IsMatch(s, @"winload\.exe", RegexOptions.IgnoreCase)) bcdSignal = "Legacy";
                    }
                    if (Regex.IsMatch(t, @"^(?i)recoverysequence\s+\{[0-9a-fA-F-]{36}\}"))
                        hasRecoverySeq = true;
                    if (Regex.IsMatch(t, @"^(?i)recoveryenabled\s+(No|\uC544\uB2C8\uC624|\uC544\uB2C8\uC694)\b"))
                        recoveryDisabled = true;
                }
            }
            diag.Signals.Add("bcdedit /enum {current} = " + bcdSignal);

            string installState = _env.ReadReAgentInstallState();
            bool reagentDisabled = installState == "0";
            bool reagentEnabled = installState == "1";

            string regSource = "none";
            int? peFw = _env.ReadPeFirmwareTypeRegistry();
            if (peFw.HasValue)
            {
                if (peFw.Value == 2) { regSignal = "UEFI"; regSource = "PEFirmwareType=2"; }
                else if (peFw.Value == 1) { regSignal = "Legacy"; regSource = "PEFirmwareType=1"; }
            }
            if (regSignal == "Unknown" && _env.DoesSecureBootStateKeyExist())
            {
                regSignal = "UEFI";
                regSource = @"SecureBoot\State exists";
            }
            diag.Signals.Add("Registry Firmware = " + regSignal + " (" + regSource + ")");

            try
            {
                if (inventory == null) inventory = _diskService.GetDiskInventory();
                string sysDrive = _diskService.StorageBackend.GetSystemDrive().TrimEnd('\\') + @"\";
                List<int> osDisks = _diskService.GetDiskNumbersForPath(sysDrive, inventory);
                if (osDisks.Count == 1)
                {
                    int diskNumber = osDisks[0];
                    _diskService.GetDiskPartitionsNormalized(diskNumber, inventory);
                    DiskRecord bootDisk = inventory.Disks.FirstOrDefault(delegate(DiskRecord d) { return d.Number == diskNumber; });
                    if (bootDisk != null)
                    {
                        if (bootDisk.PartitionStyle == "GPT") diskSignal = "UEFI";
                        else if (bootDisk.PartitionStyle == "MBR") diskSignal = "Legacy";
                    }
                }
            }
            catch
            {
            }
            diag.Signals.Add("Boot Disk PartitionStyle = " + diskSignal);

            int uefiCount = 0;
            int legacyCount = 0;
            string[] allSigs = new string[] { apiSignal, bcdSignal, regSignal, diskSignal };
            for (int i = 0; i < allSigs.Length; i++)
            {
                if (allSigs[i] == "UEFI") uefiCount++;
                else if (allSigs[i] == "Legacy") legacyCount++;
            }

            string mode = "Unknown";
            string confidence = "Unverifiable";
            if (uefiCount > 0 && legacyCount > 0)
            {
                if (apiSignal != "Unknown") mode = apiSignal;
                else if (bcdSignal != "Unknown") mode = bcdSignal;
                else mode = uefiCount >= legacyCount ? "UEFI" : "Legacy";
                confidence = "Conflict";
            }
            else if (uefiCount > 0)
            {
                mode = "UEFI";
                confidence = uefiCount >= 2 ? "CrossConfirmed" : "SingleSource";
            }
            else if (legacyCount > 0)
            {
                mode = "Legacy";
                confidence = legacyCount >= 2 ? "CrossConfirmed" : "SingleSource";
            }

            bool isUefi = (mode == "UEFI");
            bool winReReady = bcdCurrentReadOk
                ? (hasRecoverySeq && !recoveryDisabled && !reagentDisabled)
                : reagentEnabled;

            diag.IsUefi = isUefi;
            diag.Mode = mode;
            diag.Confidence = confidence;
            diag.ApiSignal = apiSignal;
            diag.BcdSignal = bcdSignal;
            diag.RegSignal = regSignal;
            diag.DiskSignal = diskSignal;
            diag.CanBootMenu = isUefi && winReReady;
            return diag;
        }

        public static VendorWmiEvalResult ResolveHpBiosDiagnostics(IList<VendorBiosSettingItem> hpSettings, IList<VendorBiosSettingItem> hpOrdered)
        {
            VendorWmiEvalResult res = new VendorWmiEvalResult();
            bool hasSettings = hpSettings != null && hpSettings.Count > 0;
            bool hasOrdered = hpOrdered != null && hpOrdered.Count > 0;
            if (!hasSettings && !hasOrdered)
            {
                res.UsbState = "UnverifiableHP";
                res.UsbDetail = "HP WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C";
                return res;
            }

            Regex reOnVal = new Regex(@"^(?i)(Enable|Enabled|Yes|On|Checked|True|Available|Allow|Allowed)$|^(\uD65C\uC131|\uD65C\uC131\uD654|\uC0AC\uC6A9|\uC0AC\uC6A9\uD568|\uC608|\uC120\uD0DD\uB428|\uCCB4\uD06C\uB428|\uCCB4\uD06C|\uD5C8\uC6A9)$");
            Regex reOffVal = new Regex(@"^(?i)(Disable|Disabled|No|Off|Unchecked|False|Hidden|Deny|Denied|Block|Blocked)$|^(\uBE44\uD65C\uC131|\uBE44\uD65C\uC131\uD654|\uC0AC\uC6A9\s*\uC548\s*\uD568|\uC544\uB2C8\uC624|\uC544\uB2C8\uC694|\uC120\uD0DD\s*\uC548\s*\uD568|\uCCB4\uD06C\s*\uD574\uC81C|\uCCB4\uD06C\uD574\uC81C\uB428|\uD574\uC81C\uB428|\uC228\uAE40|\uCC28\uB2E8)$");
            Regex rePrimaryUsbName = new Regex(@"(?i)(USB\s*Storage\s*Boot|Removable\s*Media\s*Boot|External\s*Media\s*Boot|USB\s*Flash\s*Drive\s*Boot|USB\s*Device\s*Boot|UEFI\s*USB\s*Boot|USB\s*Flash\s*Media|Boot\s*from\s*USB|\bUSB\s*Boot\b|USB\s*\uC800\uC7A5\uC18C\s*\uBD80\uD305|USB\s*\uC2A4\uD1A0\uB9AC\uC9C0\s*\uBD80\uD305|\uC774\uB3D9\uC2DD\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|\uC678\uBD80\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|USB\s*\uC7A5\uCE58\s*\uBD80\uD305|USB\s*\uBD80\uD305)");
            Regex rePrimaryExclude = new Regex(@"(?i)(Legacy|\uB808\uAC70\uC2DC|Charge|\uCDA9\uC804|Wake|\uC808\uC804|Security|Provisioning|Redirection|Network|\uB124\uD2B8\uC6CC\uD06C|PXE|Optical|\uAD11\uD559|CD|DVD|Order|\uC21C\uC11C)");
            Regex rePortAllName = new Regex(@"^(?i)(USB\s*Ports?|External\s*USB(\s*Ports?)?|USB\s*\uD3EC\uD2B8|\uC678\uBD80\s*USB(\s*\uD3EC\uD2B8)?)$");
            Regex rePortInfoName = new Regex(@"(?i)(Legacy.*USB|USB.*Legacy|Front\s*USB|Rear\s*USB|USB\s*Port\s*\d+|\uB808\uAC70\uC2DC.*USB|USB.*\uB808\uAC70\uC2DC|\uC804\uBA74\s*USB|\uD6C4\uBA74\s*USB)");
            Regex reFastBootName = new Regex(@"^(?i)((HP\s+)?Fast\s*Boot(\s*\(.*\))?|\uACE0\uC18D\s*\uBD80\uD305|\uBE60\uB978\s*\uBD80\uD305)$");
            Regex reSecSimpleName = new Regex(@"^(?i)(Secure\s*Boot|\uBCF4\uC548\s*\uBD80\uD305)$");
            Regex reSecCompName = new Regex(@"^(?i)(Configure\s+Legacy\s+Support\s+and\s+Secure\s+Boot|\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0\s*\uBC0F\s*\uBCF4\uC548\s*\uBD80\uD305\s*\uAD6C\uC131)$");
            Regex reLegacySupName = new Regex(@"^(?i)(Legacy\s*Support|\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0)$");

            List<string> primaryEnabled = new List<string>();
            List<string> primaryDisabled = new List<string>();
            HashSet<string> seenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            bool secCompoundLocked = false;

            if (hpSettings != null)
            {
                for (int i = 0; i < hpSettings.Count; i++)
                {
                    VendorBiosSettingItem item = hpSettings[i];
                    if (item == null) continue;
                    string name = (item.Name ?? "").Trim();
                    if (string.IsNullOrEmpty(name) || seenKeys.Contains(name)) continue;

                    string curVal = (item.CurrentValue ?? "").Trim();
                    string valStr = (item.Value ?? "").Trim();
                    string activeVal = "";
                    if (!string.IsNullOrEmpty(curVal))
                    {
                        Match mStar = Regex.Match(curVal, @"\*([^,;]+)");
                        activeVal = mStar.Success ? mStar.Groups[1].Value.Trim() : curVal;
                    }
                    else if (!string.IsNullOrEmpty(valStr))
                    {
                        Match mStar = Regex.Match(valStr, @"\*([^,;]+)");
                        if (mStar.Success) activeVal = mStar.Groups[1].Value.Trim();
                        else if (valStr.IndexOfAny(new char[] { ',', ';' }) < 0) activeVal = valStr;
                    }

                    if (string.IsNullOrEmpty(activeVal) || Regex.IsMatch(activeVal, @"^(?i)(Not\s*Implemented|N/A)$"))
                        continue;
                    seenKeys.Add(name);

                    if (rePrimaryUsbName.IsMatch(name) && !rePrimaryExclude.IsMatch(name))
                    {
                        res.Evidence.Add("HP Primary USB: " + name + " = " + activeVal);
                        if (reOffVal.IsMatch(activeVal)) primaryDisabled.Add(name + "=" + activeVal);
                        else if (reOnVal.IsMatch(activeVal)) primaryEnabled.Add(name + "=" + activeVal);
                    }
                    else if (rePortAllName.IsMatch(name))
                    {
                        res.Evidence.Add("HP All USB Ports: " + name + " = " + activeVal);
                        if (reOffVal.IsMatch(activeVal))
                        {
                            res.PortWarn = true;
                            res.PortDetail = "HP WMI: " + name + " = " + activeVal;
                        }
                    }
                    else if (rePortInfoName.IsMatch(name))
                    {
                        res.Evidence.Add("HP Secondary USB/Port: " + name + " = " + activeVal);
                    }

                    if (reFastBootName.IsMatch(name) && !Regex.IsMatch(name, @"(?i)Memory|SATA"))
                    {
                        res.Evidence.Add("HP Fast Boot: " + name + " = " + activeVal);
                        if (reOnVal.IsMatch(activeVal))
                        {
                            res.FastBootWarn = true;
                            res.FastBootDetail = "HP WMI: " + name + " = " + activeVal;
                        }
                    }

                    // H6 / G1~G3 CSM grayed-out Secure Boot false-positive prevention
                    if (reSecCompName.IsMatch(name))
                    {
                        res.Evidence.Add("HP Secure Boot (Compound): " + name + " = " + activeVal);
                        if (Regex.IsMatch(activeVal, @"(?i)Secure\s*Boot\s*Disable|Legacy\s*Support\s*Enable") ||
                            Regex.IsMatch(activeVal, @"\uBCF4\uC548\s*\uBD80\uD305\s*(\uBE44\uD65C\uC131|\uC0AC\uC6A9\s*\uC548\s*\uD568)"))
                        {
                            res.SecureBootWmi = "Off";
                            secCompoundLocked = true;
                        }
                        else if (Regex.IsMatch(activeVal, @"(?i)Secure\s*Boot\s*Enable") ||
                                 Regex.IsMatch(activeVal, @"\uBCF4\uC548\s*\uBD80\uD305\s*(\uD65C\uC131|\uC0AC\uC6A9)"))
                        {
                            res.SecureBootWmi = "On";
                            secCompoundLocked = true;
                        }
                    }
                    else if (reLegacySupName.IsMatch(name))
                    {
                        res.Evidence.Add("HP Legacy Support: " + name + " = " + activeVal);
                        if (reOnVal.IsMatch(activeVal))
                        {
                            res.SecureBootWmi = "Off";
                            secCompoundLocked = true;
                        }
                    }
                    else if (!secCompoundLocked && reSecSimpleName.IsMatch(name))
                    {
                        res.Evidence.Add("HP Secure Boot: " + name + " = " + activeVal);
                        if (reOnVal.IsMatch(activeVal) || Regex.IsMatch(activeVal, @"(?i)Secure\s*Boot\s*Enable")) res.SecureBootWmi = "On";
                        else if (reOffVal.IsMatch(activeVal) || Regex.IsMatch(activeVal, @"(?i)Secure\s*Boot\s*Disable")) res.SecureBootWmi = "Off";
                    }

                    if (Regex.IsMatch(name, @"(?i)(Allow\s*Third\s*Party\s*UEFI\s*CA|Microsoft\s*UEFI\s*CA|Third-?Party\s*UEFI)"))
                    {
                        res.Evidence.Add("HP UEFI CA: " + name + " = " + activeVal);
                        if (reOffVal.IsMatch(activeVal)) res.ThirdPartyCaDisabled = true;
                    }
                }
            }

            if (hpOrdered != null)
            {
                for (int i = 0; i < hpOrdered.Count; i++)
                {
                    VendorBiosSettingItem ol = hpOrdered[i];
                    if (ol == null) continue;
                    string oName = (ol.Name ?? "").Trim();
                    string oVal = (ol.Value ?? "").Trim();
                    if (Regex.IsMatch(oName, @"(?i)UEFI\s*Boot\s*Order|^Boot\s*Order$|\uBD80\uD305\s*\uC21C\uC11C"))
                    {
                        res.Evidence.Add("HP Boot Order (" + oName + "): " + oVal);
                    }
                }
            }

            if (primaryDisabled.Count > 0 && primaryEnabled.Count > 0)
            {
                res.UsbState = "Conflict";
                List<string> merged = new List<string>(primaryDisabled);
                merged.AddRange(primaryEnabled);
                res.UsbDetail = "HP WMI Conflict: " + string.Join("; ", merged);
            }
            else if (primaryDisabled.Count > 0)
            {
                res.UsbState = "Disabled";
                res.UsbDetail = "HP WMI: " + string.Join("; ", primaryDisabled);
            }
            else if (primaryEnabled.Count > 0)
            {
                res.UsbState = "Enabled";
                res.UsbDetail = "HP WMI: " + string.Join("; ", primaryEnabled);
            }
            else
            {
                res.UsbState = "UnverifiableHP";
                res.UsbDetail = "HP WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (" + seenKeys.Count + "\uAC1C \uC124\uC815 \uC2A4\uCE94)";
            }

            return res;
        }

        private static string ResolveDellEnumValue(VendorBiosSettingItem item)
        {
            string raw = "";
            if (!string.IsNullOrEmpty(item.CurrentValue)) raw = item.CurrentValue.Trim();
            else if (!string.IsNullOrEmpty(item.AttributeValue)) raw = item.AttributeValue.Trim();
            else if (!string.IsNullOrEmpty(item.Value)) raw = item.Value.Trim();
            if (string.IsNullOrEmpty(raw)) return "";

            if (item.PossibleValues != null && item.PossibleValuesDescription != null)
            {
                int count = Math.Min(item.PossibleValues.Length, item.PossibleValuesDescription.Length);
                for (int i = 0; i < count; i++)
                {
                    if (string.Equals((item.PossibleValues[i] ?? "").Trim(), raw, StringComparison.OrdinalIgnoreCase))
                        return (item.PossibleValuesDescription[i] ?? "").Trim();
                }
            }
            return raw;
        }

        public static VendorWmiEvalResult ResolveDellBiosDiagnostics(IList<VendorBiosSettingItem> dellSettings)
        {
            VendorWmiEvalResult res = new VendorWmiEvalResult();
            if (dellSettings == null || dellSettings.Count == 0)
            {
                res.UsbState = "UnverifiableDell";
                res.UsbDetail = "Dell WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C";
                return res;
            }

            List<string> primaryEnabled = new List<string>();
            List<string> primaryDisabled = new List<string>();
            HashSet<string> seenAttrs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            for (int i = 0; i < dellSettings.Count; i++)
            {
                VendorBiosSettingItem item = dellSettings[i];
                if (item == null) continue;
                string name = !string.IsNullOrEmpty(item.AttributeName) ? item.AttributeName.Trim() : (item.Name ?? "").Trim();
                if (string.IsNullOrEmpty(name) || seenAttrs.Contains(name)) continue;

                string val = ResolveDellEnumValue(item);
                if (string.IsNullOrEmpty(val)) continue;
                seenAttrs.Add(name);

                if (Regex.IsMatch(name, @"^(?i)(EnableUsbBootSupport|UsbBootSupport|UsbBoot|BootUsb|ExternalUsbBoot|EnableExternalUsbBoot|ExtUsbBoot|UsbStorageBoot|UsbPortsBoot)$") &&
                    !Regex.IsMatch(name, @"(?i)Wake|PowerShare|Legacy"))
                {
                    res.Evidence.Add("Dell Primary USB: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Disable|Disabled|Off|None|No|False|DisableUsbBoot)$|(?i)Disable"))
                        primaryDisabled.Add(name + "=" + val);
                    else if (Regex.IsMatch(val, @"^(?i)(Enable|Enabled|On|All|AllEnable|Yes|True|EnableUsbBoot)$|(?i)Enable"))
                        primaryEnabled.Add(name + "=" + val);
                }
                else if (Regex.IsMatch(name, @"^(?i)(UsbPortsExternal|ExternalUsbPorts|ExternalUsb|UsbPorts)$"))
                {
                    res.Evidence.Add("Dell USB Port: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Disable|Disabled|Off|None|AllDisable|DisableAllPorts)$"))
                    {
                        res.PortWarn = true;
                        res.PortDetail = "Dell WMI: " + name + " = " + val;
                    }
                }

                if (Regex.IsMatch(name, @"^(?i)Fastboot$"))
                {
                    res.Evidence.Add("Dell Fastboot: " + name + " = " + val);
                    res.FastBootMode = val;
                    if (Regex.IsMatch(val, @"(?i)Minimal"))
                    {
                        res.FastBootWarn = true;
                        res.FastBootDetail = "Dell WMI: Fastboot = " + val;
                    }
                }

                if (Regex.IsMatch(name, @"^(?i)(SecureBoot|SecBoot|SecureBootEnable)$"))
                {
                    res.Evidence.Add("Dell SecureBoot: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"(?i)Enable|On|True|DeployedMode")) res.SecureBootWmi = "On";
                    else if (Regex.IsMatch(val, @"(?i)Disable|Off|False|AuditMode")) res.SecureBootWmi = "Off";
                }

                if (Regex.IsMatch(name, @"^(?i)(EnableMicrosoftUefiCa|MicrosoftUefiCa)$"))
                {
                    res.Evidence.Add("Dell MicrosoftUefiCA: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Disable|Disabled|Off|No|False)$"))
                        res.ThirdPartyCaDisabled = true;
                }
            }

            if (primaryDisabled.Count > 0 && primaryEnabled.Count > 0)
            {
                res.UsbState = "Conflict";
                List<string> merged = new List<string>(primaryDisabled);
                merged.AddRange(primaryEnabled);
                res.UsbDetail = "Dell WMI Conflict: " + string.Join("; ", merged);
            }
            else if (primaryDisabled.Count > 0)
            {
                res.UsbState = "Disabled";
                res.UsbDetail = "Dell WMI: " + string.Join("; ", primaryDisabled);
            }
            else if (primaryEnabled.Count > 0)
            {
                res.UsbState = "Enabled";
                res.UsbDetail = "Dell WMI: " + string.Join("; ", primaryEnabled);
            }
            else
            {
                res.UsbState = "UnverifiableDell";
                res.UsbDetail = "Dell WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (" + seenAttrs.Count + "\uAC1C \uC124\uC815 \uC2A4\uCE94)";
            }

            return res;
        }

        public static VendorWmiEvalResult ResolveLenovoBiosDiagnostics(IList<VendorBiosSettingItem> lenovoSettings)
        {
            VendorWmiEvalResult res = new VendorWmiEvalResult();
            if (lenovoSettings == null) return res;

            List<string> primaryEnabled = new List<string>();
            List<string> primaryDisabled = new List<string>();

            for (int i = 0; i < lenovoSettings.Count; i++)
            {
                VendorBiosSettingItem item = lenovoSettings[i];
                if (item == null) continue;
                string cs = (item.CurrentSetting ?? "").Trim();
                Match m = Regex.Match(cs, @"^([^,]+),([^,;]+)");
                if (!m.Success) continue;
                string name = m.Groups[1].Value.Trim();
                string val = m.Groups[2].Value.Trim();
                if (string.IsNullOrEmpty(name) || string.IsNullOrEmpty(val)) continue;

                if (Regex.IsMatch(name, @"^(?i)(USB\s*Boot|USB\s*Boot\s*Support|Boot\s*from\s*USB)$"))
                {
                    res.Evidence.Add("Lenovo USB: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Disable|Disabled|Off|No)$")) primaryDisabled.Add(name + "=" + val);
                    else if (Regex.IsMatch(val, @"^(?i)(Enable|Enabled|On|Yes)$")) primaryEnabled.Add(name + "=" + val);
                }
                else if (Regex.IsMatch(name, @"^(?i)(Quick\s*Boot|Fast\s*Boot)$"))
                {
                    res.Evidence.Add("Lenovo FastBoot: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Enable|Enabled|On|Yes)$"))
                    {
                        res.FastBootWarn = true;
                        res.FastBootDetail = "Lenovo WMI: " + name + " = " + val;
                    }
                }
                else if (Regex.IsMatch(name, @"^(?i)Secure\s*Boot$"))
                {
                    res.Evidence.Add("Lenovo SecureBoot: " + name + " = " + val);
                    if (Regex.IsMatch(val, @"^(?i)(Enable|Enabled|On|Yes)$")) res.SecureBootWmi = "On";
                    else if (Regex.IsMatch(val, @"^(?i)(Disable|Disabled|Off|No)$")) res.SecureBootWmi = "Off";
                }
            }

            if (primaryDisabled.Count > 0)
            {
                res.UsbState = "Disabled";
                res.UsbDetail = "Lenovo WMI: " + string.Join("; ", primaryDisabled);
            }
            else if (primaryEnabled.Count > 0)
            {
                res.UsbState = "Enabled";
                res.UsbDetail = "Lenovo WMI: " + string.Join("; ", primaryEnabled);
            }
            return res;
        }

        public static SecureBootCrossCheckResult ResolveSecureBootCrossCheck(string apiSignal, string regSignal, bool isLegacyMode)
        {
            SecureBootCrossCheckResult res = new SecureBootCrossCheckResult();
            res.Signals.Add("UEFI SecureBoot Variable = " + apiSignal);
            res.Signals.Add("Registry UEFISecureBootEnabled = " + regSignal);

            int onCount = 0;
            int offCount = 0;
            if (apiSignal == "On") onCount++;
            else if (apiSignal == "Off") offCount++;

            if (regSignal == "On") onCount++;
            else if (regSignal == "Off") offCount++;

            if (isLegacyMode && apiSignal != "On")
            {
                res.State = "Off";
                res.Confidence = "LegacyNotSupported";
            }
            else if (onCount > 0 && offCount > 0)
            {
                res.State = "Conflict";
                res.Confidence = "Conflict";
            }
            else if (onCount > 0)
            {
                res.State = "On";
                res.Confidence = onCount >= 2 ? "CrossConfirmed" : "SingleSource";
            }
            else if (offCount > 0)
            {
                res.State = "Off";
                res.Confidence = offCount >= 2 ? "CrossConfirmed" : "SingleSource";
            }

            res.IsOnOrRisk = (res.State == "On" || res.State == "Conflict");
            return res;
        }

        public static BiosCrossCheckVerdict ResolveBiosCrossCheckVerdict(
            string vendor,
            string wmiState,
            string wmiDetail,
            bool portWarn,
            string portDetail,
            bool nvramHasStrictUsb,
            int physicalUsbCount,
            int matchedNvramCount)
        {
            BiosCrossCheckVerdict v = new BiosCrossCheckVerdict();
            string finalState = wmiState ?? "Unknown";
            string confidence = "Unverifiable";
            string summary = wmiDetail ?? "";
            bool hasConflict = false;

            if (wmiState == "Conflict")
            {
                finalState = "Conflict";
                confidence = "Conflict";
                hasConflict = true;
            }
            else if (wmiState == "Enabled")
            {
                if (portWarn && physicalUsbCount == 0 && !nvramHasStrictUsb && matchedNvramCount <= 0)
                {
                    finalState = "PortBlocked";
                    confidence = "CrossChecked";
                    summary = summary + " | " + portDetail;
                }
                else if (matchedNvramCount > 0 || nvramHasStrictUsb)
                {
                    finalState = "Enabled";
                    confidence = "CrossConfirmed";
                }
                else
                {
                    finalState = "Enabled";
                    confidence = "WmiOnly";
                }
            }
            else if (wmiState == "Disabled")
            {
                if (matchedNvramCount > 0 || (physicalUsbCount > 0 && nvramHasStrictUsb))
                {
                    finalState = "Conflict";
                    confidence = "Conflict";
                    hasConflict = true;
                    summary = summary + " / \uB2E8, UEFI NVRAM\uC5D0\uC11C USB \uBD80\uD305 \uD56D\uBAA9\uC774 \uC2E4\uC81C \uAC10\uC9C0\uB428";
                }
                else
                {
                    finalState = "Disabled";
                    confidence = physicalUsbCount > 0 ? "CrossConfirmed" : "WmiOnly";
                }
            }
            else
            {
                if (vendor == "Samsung")
                {
                    finalState = (physicalUsbCount > 0 && !(matchedNvramCount > 0 || nvramHasStrictUsb)) ? "SuspectedDisabled" : "UnverifiableAMI";
                    confidence = (matchedNvramCount > 0 || nvramHasStrictUsb) ? "NvramObserved" : "Unverifiable";
                    summary = "Samsung/AMI BIOS WMI \uBBF8\uC9C0\uC6D0";
                }
                else if (wmiState == "UnverifiableHP" || wmiState == "UnverifiableDell")
                {
                    finalState = (physicalUsbCount > 0 && !(matchedNvramCount > 0 || nvramHasStrictUsb)) ? "SuspectedDisabled" : wmiState;
                    confidence = (matchedNvramCount > 0 || nvramHasStrictUsb) ? "NvramObserved" : "Unverifiable";
                }
                else
                {
                    if (matchedNvramCount > 0 || nvramHasStrictUsb) finalState = "UnverifiableNVRAM";
                    else if (physicalUsbCount > 0) finalState = "SuspectedDisabled";
                    else finalState = "UnverifiableAMI";
                    confidence = (matchedNvramCount > 0 || nvramHasStrictUsb) ? "NvramObserved" : "Unverifiable";
                    summary = "WMI \uBBF8\uC9C0\uC6D0";
                }
            }

            v.UsbBootState = finalState;
            v.UsbBootConfidence = confidence;
            v.UsbBootDetail = summary;
            v.HasSignalConflict = hasConflict;
            v.IsConfirmedBlocked = (finalState == "Disabled" || finalState == "PortBlocked");
            return v;
        }

        public BiosDiagnostics GetBiosDiagnostics(
            SystemHardwareInfo sysInfo,
            IList<DiskRecord> usbDisks,
            IList<BcdEntry> bcdEntries,
            int matchedNvramCount,
            bool firmwareEnumOk,
            DiskInventory inventory)
        {
            if (sysInfo == null) sysInfo = GetSystemInfo();
            if (usbDisks == null) usbDisks = new List<DiskRecord>();
            if (bcdEntries == null) bcdEntries = new List<BcdEntry>();

            string vendor = sysInfo.Vendor ?? "Standard";
            const string koBootMgr = "Windows \uBD80\uD305 \uAD00\uB9AC\uC790";
            Regex unknownDevRe = new Regex(@"^(?i)(unknown|\uC54C\s*\uC218\s*\uC5C6\uC74C)(\s|$)");
            Regex excludeDescPattern = new Regex(
                @"(?i)(Windows Boot Manager|" + Regex.Escape(koBootMgr) +
                @"|Hard Drive \(SATA|Hard Drive \(NVMe|PXE|IPV4|IPV6|IP4|IP6|HTTPs?\s*Boot|Network|Onboard NIC|Ethernet|GbE\s+Family|FE\s+Family|\bLAN\b|Wi-?Fi|Bluetooth|Built-in\s+EFI\s+Shell|SupportAssist|Sure\s*Recover|BIOS\s*Connect|Firmware\s*Update)");

            List<string> connectedUsbHints = new List<string>();
            for (int i = 0; i < usbDisks.Count; i++)
            {
                DiskRecord ud = usbDisks[i];
                if (ud != null && !string.IsNullOrEmpty(ud.FriendlyName))
                {
                    string cn = UsbClassifierService.CleanDiskModelName(ud.FriendlyName);
                    if (cn.Length >= 3) connectedUsbHints.Add(Regex.Escape(cn));
                }
            }
            string usbHintRe = connectedUsbHints.Count > 0
                ? string.Join("|", connectedUsbHints.Distinct(StringComparer.OrdinalIgnoreCase))
                : "";

            int nvramUsbCount = 0;
            for (int i = 0; i < bcdEntries.Count; i++)
            {
                BcdEntry entry = bcdEntries[i];
                if (entry == null) continue;
                string desc = entry.Description ?? "";
                string dev = (entry.Device ?? "").Trim();
                string pth = (entry.Path ?? "").Trim();
                string id = entry.Identifier ?? "";

                if (string.Equals(id, "{fwbootmgr}", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(id, "{bootmgr}", StringComparison.OrdinalIgnoreCase))
                    continue;
                if (desc == BootConstants.FirmwareEntryLabel ||
                    desc == BootConstants.FirmwareBootNextLabel ||
                    desc == BootConstants.LegacySidAuxEntryLabel)
                    continue;

                bool isBarePlaceholder = (string.IsNullOrEmpty(dev) && string.IsNullOrEmpty(pth)) ||
                                         Regex.IsMatch(desc, @"(?i)USB\s*Floppy|Floppy/CD");
                if (isBarePlaceholder) continue;
                if (!string.IsNullOrEmpty(dev) && unknownDevRe.IsMatch(dev)) continue;
                if (excludeDescPattern.IsMatch(desc)) continue;

                bool matchesConnUsb = !string.IsNullOrEmpty(usbHintRe) && Regex.IsMatch(desc, usbHintRe, RegexOptions.IgnoreCase);
                bool isInternalBusOnly = !matchesConnUsb &&
                                         Regex.IsMatch(desc, @"(?i)\b(SATA\d*|NVMe\d*)\b") &&
                                         !Regex.IsMatch(desc, @"(?i)\bUSB\b|External|Removable");
                if (isInternalBusOnly) continue;

                if (matchesConnUsb || Regex.IsMatch(desc, @"(?i)\bUSB\b|Removable|External|Flash|SanDisk|Ventoy|Phoenix|RTL9210|RTL9220|JMicron|ASMedia|HSEN|FireCuda|ADATA|Kingston|JetFlash|PMAP|UDisk|VendorCo|ProductCode"))
                {
                    nvramUsbCount++;
                }
            }

            bool nvramHasStrictUsbEntry = (nvramUsbCount > 0 || matchedNvramCount > 0);
            int effectiveMatchCount = matchedNvramCount >= 0 ? matchedNvramCount : nvramUsbCount;

            BootModeDiagnostics bootModeDiag = GetBootModeDiagnostics(inventory);
            List<string> evidence = new List<string>();
            for (int i = 0; i < bootModeDiag.Signals.Count; i++)
            {
                evidence.Add("BootMode: " + bootModeDiag.Signals[i]);
            }

            string wmiState = "Unknown";
            string wmiDetail = "";
            bool fastBootWarn = false;
            string fastBootDetail = "";
            bool thirdPartyCaDisabled = false;
            bool portWarn = false;
            string portDetail = "";

            if (vendor == "HP")
            {
                List<VendorBiosSettingItem> hpOrdered;
                List<VendorBiosSettingItem> hpRaw = _env.QueryHpBiosSettings(out hpOrdered) ?? new List<VendorBiosSettingItem>();
                if (hpRaw.Count > 0 || (hpOrdered != null && hpOrdered.Count > 0))
                {
                    VendorWmiEvalResult hpRes = ResolveHpBiosDiagnostics(hpRaw, hpOrdered);
                    wmiState = hpRes.UsbState;
                    wmiDetail = hpRes.UsbDetail;
                    fastBootWarn = hpRes.FastBootWarn;
                    fastBootDetail = hpRes.FastBootDetail;
                    thirdPartyCaDisabled = hpRes.ThirdPartyCaDisabled;
                    portWarn = hpRes.PortWarn;
                    portDetail = hpRes.PortDetail;
                    evidence.AddRange(hpRes.Evidence);
                }
                else
                {
                    wmiState = "UnverifiableHP";
                    wmiDetail = "HP WMI \uC870\uD68C \uC2E4\uD328";
                }
            }
            else if (vendor == "Dell")
            {
                List<VendorBiosSettingItem> dellRaw = _env.QueryDellBiosSettings() ?? new List<VendorBiosSettingItem>();
                if (dellRaw.Count > 0)
                {
                    VendorWmiEvalResult dellRes = ResolveDellBiosDiagnostics(dellRaw);
                    wmiState = dellRes.UsbState;
                    wmiDetail = dellRes.UsbDetail;
                    fastBootWarn = dellRes.FastBootWarn;
                    fastBootDetail = dellRes.FastBootDetail;
                    if (!fastBootWarn &&
                        string.Equals(dellRes.FastBootMode, "Auto", StringComparison.OrdinalIgnoreCase) &&
                        usbDisks.Count > 0 &&
                        effectiveMatchCount == 0)
                    {
                        fastBootWarn = true;
                        fastBootDetail = "Dell WMI: Fastboot = Auto";
                    }
                    thirdPartyCaDisabled = dellRes.ThirdPartyCaDisabled;
                    portWarn = dellRes.PortWarn;
                    portDetail = dellRes.PortDetail;
                    evidence.AddRange(dellRes.Evidence);
                }
                else
                {
                    wmiState = "UnverifiableDell";
                    wmiDetail = "Dell WMI \uBBF8\uC9C0\uC6D0";
                }
            }
            else if (sysInfo.HintVendor == "Lenovo")
            {
                List<VendorBiosSettingItem> lenRaw = _env.QueryLenovoBiosSettings() ?? new List<VendorBiosSettingItem>();
                if (lenRaw.Count > 0)
                {
                    VendorWmiEvalResult lenRes = ResolveLenovoBiosDiagnostics(lenRaw);
                    if (lenRes.UsbState != "Unknown")
                    {
                        wmiState = lenRes.UsbState;
                        wmiDetail = lenRes.UsbDetail;
                    }
                    fastBootWarn = lenRes.FastBootWarn;
                    fastBootDetail = lenRes.FastBootDetail;
                    evidence.AddRange(lenRes.Evidence);
                }
            }

            string secApi = _env.GetSecureBootApiSignal() ?? "Unavailable";
            string secReg = "Unavailable";
            int? regSb = _env.ReadUefiSecureBootEnabledRegistry();
            if (regSb.HasValue)
            {
                if (regSb.Value == 1) secReg = "On";
                else if (regSb.Value == 0) secReg = "Off";
            }

            bool isLegMode = (bootModeDiag.Mode == "Legacy");
            SecureBootCrossCheckResult secDiag = ResolveSecureBootCrossCheck(secApi, secReg, isLegMode);
            for (int i = 0; i < secDiag.Signals.Count; i++)
            {
                evidence.Add("SecureBoot: " + secDiag.Signals[i]);
            }

            BiosCrossCheckVerdict verdict = ResolveBiosCrossCheckVerdict(
                vendor, wmiState, wmiDetail, portWarn, portDetail,
                nvramHasStrictUsbEntry, usbDisks.Count, effectiveMatchCount);

            if (!firmwareEnumOk && verdict.UsbBootState == "SuspectedDisabled")
            {
                verdict.UsbBootState = "UnverifiableAccess";
                verdict.UsbBootConfidence = "Unverifiable";
            }

            BiosDiagnostics outDiag = new BiosDiagnostics();
            outDiag.BootMode = bootModeDiag;
            outDiag.FirmwareEnumOk = firmwareEnumOk;
            outDiag.SecureBoot = secDiag.IsOnOrRisk;
            outDiag.SecureBootState = secDiag.State;
            outDiag.SecureBootConfidence = secDiag.Confidence;
            outDiag.ThirdPartyUefiCaDisabled = thirdPartyCaDisabled;
            outDiag.UsbBootState = verdict.UsbBootState;
            outDiag.UsbBootConfidence = verdict.UsbBootConfidence;
            outDiag.UsbBootDetail = verdict.UsbBootDetail;
            outDiag.HasSignalConflict = verdict.HasSignalConflict || secDiag.State == "Conflict" || bootModeDiag.Confidence == "Conflict";
            outDiag.IsConfirmedBlocked = verdict.IsConfirmedBlocked;
            outDiag.FastBootWarn = fastBootWarn;
            outDiag.FastBootDetail = fastBootDetail;
            outDiag.PortWarn = portWarn;
            outDiag.PortDetail = portDetail;
            outDiag.CanBootMenu = bootModeDiag.CanBootMenu && !verdict.IsConfirmedBlocked;
            outDiag.BiosHint = sysInfo.BiosHint;
            outDiag.BiosGuideShort = sysInfo.BiosGuideShort;
            outDiag.Evidence = evidence;
            return outDiag;
        }

        private static bool ContainsIgnoreCase(string[] arr, string val)
        {
            if (arr == null || string.IsNullOrEmpty(val)) return false;
            for (int i = 0; i < arr.Length; i++)
            {
                if (string.Equals(arr[i], val, StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }

        private static string GetMapVal(Dictionary<string, string> map, string key)
        {
            string val;
            return (map != null && map.TryGetValue(key, out val)) ? (val ?? "") : "";
        }
    }
}
