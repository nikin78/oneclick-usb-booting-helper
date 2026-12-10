using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Microsoft.Win32;
using OneClickUsbBoot.Core.Models;

namespace OneClickUsbBoot.Core.Native
{
    public sealed class UefiVariableValue
    {
        public int Error { get; set; }
        public uint Attributes { get; set; }
        public byte[] Bytes { get; set; }

        public UefiVariableValue()
        {
            Bytes = new byte[0];
        }
    }

    public sealed class BcdObjectCreateResult
    {
        public bool Success { get; set; }
        public string Guid { get; set; }
        public bool UnsafeToReboot { get; set; }
        public string Error { get; set; }

        public BcdObjectCreateResult()
        {
            Guid = "";
            Error = "";
        }
    }

    public interface IProcessRunner
    {
        ProcessRunResult Run(string fileName, string arguments, string stdinText, int timeoutMs, Encoding stdoutEncoding);
    }

    public interface IFirmwareProvider
    {
        string GetNativeFirmwareMode();
        string GetSecureBootApiSignal();
        string ResolveDosDeviceTarget(string dosDeviceName);
        int AdjustPrivilege(uint privilegeId, bool enable, out bool wasEnabled);
        void EnableFirmwarePrivileges();
        BcdObjectCreateResult CreateFirmwareApplicationBcdObject(string entryLabel, IProcessRunner processRunner);
        UefiVariableValue ReadUefiVariable(string name);
        int WriteUefiBootVariable(string name, byte[] data);
        int MaxStaleSlotScanIndex { get; }
    }

    public interface IEfiSignatureVerifier
    {
        string VerifyFile(string filePath);
        string VerifyBytes(byte[] peBytes);
    }

    public static class Win32Firmware
    {
        private static readonly Regex AllowedBootVariableRegex = new Regex(@"^Boot(?:Next|[0-9A-F]{4})$", RegexOptions.Compiled | RegexOptions.CultureInvariant);

        [DllImport("kernel32.dll")]
        private static extern int GetFirmwareType(out uint firmwareType);

        [DllImport("kernel32.dll")]
        private static extern uint GetConsoleProcessList([Out] uint[] processList, uint processCount);

        [DllImport("ntdll.dll")]
        private static extern int RtlAdjustPrivilege(uint privilege, bool enablePrivilege, bool isThreadPrivilege, out bool previousValue);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern uint GetFirmwareEnvironmentVariableExW(string name, string ns, [Out] byte[] data, uint size, out uint attributes);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetFirmwareEnvironmentVariableExW(string name, string ns, byte[] data, uint size, uint attributes);

        [StructLayout(LayoutKind.Sequential)]
        private struct TrustFile
        {
            public uint Size;
            public IntPtr Path;
            public IntPtr FileHandle;
            public IntPtr KnownSubject;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct TrustData
        {
            public uint Size;
            public IntPtr PolicyCallback;
            public IntPtr SipClient;
            public uint UiChoice;
            public uint RevocationChecks;
            public uint UnionChoice;
            public IntPtr File;
            public uint StateAction;
            public IntPtr StateData;
            public IntPtr UrlReference;
            public uint ProviderFlags;
            public uint UiContext;
            public IntPtr SignatureSettings;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ProviderCertificate
        {
            public uint Size;
            public IntPtr Context;
        }

        [DllImport("wintrust.dll", ExactSpelling = true)]
        private static extern int WinVerifyTrust(IntPtr window, ref Guid action, ref TrustData data);

        [DllImport("wintrust.dll", ExactSpelling = true)]
        private static extern IntPtr WTHelperProvDataFromStateData(IntPtr state);

        [DllImport("wintrust.dll", ExactSpelling = true)]
        private static extern IntPtr WTHelperGetProvSignerFromChain(IntPtr provider, uint signer, bool counterSigner, uint counterIndex);

        [DllImport("wintrust.dll", ExactSpelling = true)]
        private static extern IntPtr WTHelperGetProvCertFromChain(IntPtr signer, uint certificate);

        public static string GetNativeSystemDirectory()
        {
            string sysRoot = Environment.GetEnvironmentVariable("SystemRoot");
            if (string.IsNullOrEmpty(sysRoot)) sysRoot = @"C:\Windows";
            string sub = (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess) ? "Sysnative" : "System32";
            return Path.Combine(sysRoot, sub);
        }

        public static Encoding GetSystemOemEncoding()
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Nls\CodePage"))
                {
                    if (key != null)
                    {
                        object raw = key.GetValue("OEMCP");
                        int cp;
                        if (raw != null && int.TryParse(raw.ToString(), out cp) && cp > 0)
                        {
                            return Encoding.GetEncoding(cp);
                        }
                    }
                }
            }
            catch
            {
            }

            try
            {
                int uiCp = CultureInfo.InstalledUICulture.TextInfo.OEMCodePage;
                if (uiCp > 0) return Encoding.GetEncoding(uiCp);
            }
            catch
            {
            }

            try
            {
                int curCp = CultureInfo.CurrentCulture.TextInfo.OEMCodePage;
                if (curCp > 0) return Encoding.GetEncoding(curCp);
            }
            catch
            {
            }

            return Encoding.Default;
        }

        public static bool IsStandaloneConsoleWindow()
        {
            try
            {
                uint[] pids = new uint[16];
                uint count = GetConsoleProcessList(pids, 16);
                return count == 1;
            }
            catch
            {
                return false;
            }
        }

        public static string GetNativeFirmwareMode()
        {
            try
            {
                uint fwType = 0;
                if (GetFirmwareType(out fwType) != 0)
                {
                    if (fwType == 2) return "UEFI";
                    if (fwType == 1) return "Legacy";
                }
            }
            catch
            {
            }
            return "Unknown";
        }

        public static int AdjustPrivilege(uint privilegeId, bool enable, out bool wasEnabled)
        {
            wasEnabled = false;
            try
            {
                return RtlAdjustPrivilege(privilegeId, enable, false, out wasEnabled);
            }
            catch
            {
                return -1;
            }
        }

        public static void EnableFirmwarePrivileges()
        {
            uint[] privs = new uint[] { 17, 18, 19, 22 };
            for (int i = 0; i < privs.Length; i++)
            {
                bool prev;
                AdjustPrivilege(privs[i], true, out prev);
            }
        }

        public static UefiVariableValue ReadUefiVariable(string name)
        {
            UefiVariableValue value = new UefiVariableValue();
            byte[] data = new byte[256];
            while (true)
            {
                uint attrs;
                uint size = GetFirmwareEnvironmentVariableExW(name, BootConstants.UefiGlobalVariableGuid, data, (uint)data.Length, out attrs);
                value.Attributes = attrs;
                value.Error = size == 0 ? Marshal.GetLastWin32Error() : 0;
                if ((value.Error == 122 || value.Error == 234) && data.Length < 65536)
                {
                    data = new byte[65536];
                    continue;
                }
                Array.Resize(ref data, (int)size);
                value.Bytes = data;
                return value;
            }
        }

        public static int WriteUefiBootVariable(string name, byte[] data)
        {
            if (string.IsNullOrEmpty(name) || !AllowedBootVariableRegex.IsMatch(name))
            {
                throw new ArgumentException("Unexpected UEFI boot variable: " + name);
            }
            return SetFirmwareEnvironmentVariableExW(name, BootConstants.UefiGlobalVariableGuid, data, data == null ? 0U : (uint)data.Length, 7U)
                ? 0
                : Marshal.GetLastWin32Error();
        }

        public static string ReadSecureBootUefiState()
        {
            try
            {
                bool wasEnabled;
                AdjustPrivilege(22, true, out wasEnabled);
                UefiVariableValue val = ReadUefiVariable("SecureBoot");
                if (val.Error == 0 && val.Bytes != null && val.Bytes.Length >= 1)
                {
                    return val.Bytes[0] == 1 ? "On" : "Off";
                }
            }
            catch
            {
            }
            return "Unavailable";
        }

        public static bool HasEmbeddedPeCertificateTable(byte[] peBytes)
        {
            if (peBytes == null || peBytes.Length < 192) return false;
            if (peBytes[0] != 0x4D || peBytes[1] != 0x5A) return false; // "MZ"
            int peOffset = BitConverter.ToInt32(peBytes, 0x3C);
            if (peOffset < 0x40 || peOffset > peBytes.Length - 180) return false;
            if (peBytes[peOffset] != 0x50 || peBytes[peOffset + 1] != 0x45 ||
                peBytes[peOffset + 2] != 0x00 || peBytes[peOffset + 3] != 0x00)
                return false;

            int optOffset = peOffset + 24;
            ushort magic = BitConverter.ToUInt16(peBytes, optOffset);
            int numRvaOffset;
            int secDirOffset;
            if (magic == 0x010B)
            {
                numRvaOffset = optOffset + 92;
                secDirOffset = optOffset + 128;
            }
            else if (magic == 0x020B)
            {
                numRvaOffset = optOffset + 108;
                secDirOffset = optOffset + 144;
            }
            else
            {
                return false;
            }

            if (secDirOffset + 8 > peBytes.Length) return false;
            uint numRva = BitConverter.ToUInt32(peBytes, numRvaOffset);
            if (numRva <= 4) return false;
            uint certOffset = BitConverter.ToUInt32(peBytes, secDirOffset);
            uint certSize = BitConverter.ToUInt32(peBytes, secDirOffset + 4);
            return certOffset > 0 && certSize > 0 && (ulong)certOffset + certSize <= (ulong)peBytes.Length;
        }

        public static string VerifyEfiFileSignature(string efiFilePath)
        {
            if (string.IsNullOrWhiteSpace(efiFilePath) || !File.Exists(efiFilePath))
                return EfiSignatureStatus.Unknown;

            const uint UntrustedRoot = 0x800B0109;
            const uint CertChaining = 0x800B010A;
            const uint NoSignature = 0x800B0100;
            const uint BadDigest = 0x80096010;
            const uint SubjectFormUnknown = 0x800B0003;
            const uint CacheOnlyUrlRetrieval = 0x1000;

            Guid action = new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE");
            TrustFile file = new TrustFile();
            file.Size = (uint)Marshal.SizeOf(typeof(TrustFile));

            TrustData data = new TrustData();
            data.Size = (uint)Marshal.SizeOf(typeof(TrustData));
            data.UiChoice = 2; // WTD_UI_NONE
            data.RevocationChecks = 0; // WTD_REVOKE_NONE
            data.UnionChoice = 1; // WTD_CHOICE_FILE
            data.StateAction = 1; // WTD_STATEACTION_VERIFY
            data.ProviderFlags = CacheOnlyUrlRetrieval;

            try
            {
                file.Path = Marshal.StringToHGlobalUni(efiFilePath);
                data.File = Marshal.AllocHGlobal((int)file.Size);
                Marshal.StructureToPtr(file, data.File, false);
                uint result = unchecked((uint)WinVerifyTrust(new IntPtr(-1), ref action, ref data));

                if (result == NoSignature || result == BadDigest || result == SubjectFormUnknown)
                {
                    return EfiSignatureStatus.Unsigned;
                }
                if ((result != 0 && result != UntrustedRoot && result != CertChaining) || data.StateData == IntPtr.Zero)
                {
                    try
                    {
                        byte[] headerProbe = ReadFirstBytesOrAll(efiFilePath);
                        if (headerProbe != null && !HasEmbeddedPeCertificateTable(headerProbe))
                            return EfiSignatureStatus.Unsigned;
                    }
                    catch
                    {
                    }
                    return EfiSignatureStatus.Unknown;
                }

                IntPtr provider = WTHelperProvDataFromStateData(data.StateData);
                if (provider == IntPtr.Zero) return EfiSignatureStatus.Unknown;
                IntPtr signer = WTHelperGetProvSignerFromChain(provider, 0, false, 0);
                if (signer == IntPtr.Zero) return EfiSignatureStatus.Unknown;

                IntPtr leafPtr = WTHelperGetProvCertFromChain(signer, 0);
                if (leafPtr == IntPtr.Zero) return EfiSignatureStatus.Unknown;
                ProviderCertificate leafProv = (ProviderCertificate)Marshal.PtrToStructure(leafPtr, typeof(ProviderCertificate));
                if (leafProv.Context == IntPtr.Zero) return EfiSignatureStatus.Unknown;

                string subject;
                string issuer;
                using (X509Certificate2 leafCert = new X509Certificate2(leafProv.Context))
                {
                    subject = leafCert.Subject ?? "";
                    issuer = leafCert.Issuer ?? "";
                }

                if ((result == 0 || result == UntrustedRoot) &&
                    (Regex.IsMatch(issuer, @"(?i)Microsoft\s+Windows\s+Production\s+PCA|Windows\s+UEFI\s+CA\s+2023") ||
                     (result == 0 && Regex.IsMatch(subject, @"(?i)CN=Microsoft\s+Windows(?:,|$)"))))
                {
                    return EfiSignatureStatus.SignedWindowsPca;
                }

                bool issuerLooksUefiCa = Regex.IsMatch(issuer, @"(?i)CN=Microsoft(?:\s+Corporation)?\s+UEFI\s+CA\b");
                if (result == 0 && issuerLooksUefiCa)
                {
                    return EfiSignatureStatus.SignedUefiCa;
                }

                for (uint certIdx = 1; certIdx <= 6; certIdx++)
                {
                    IntPtr caPtr = WTHelperGetProvCertFromChain(signer, certIdx);
                    if (caPtr == IntPtr.Zero) break;
                    ProviderCertificate caProv = (ProviderCertificate)Marshal.PtrToStructure(caPtr, typeof(ProviderCertificate));
                    if (caProv.Context == IntPtr.Zero) break;
                    using (X509Certificate2 caCert = new X509Certificate2(caProv.Context))
                    {
                        string tp = (caCert.Thumbprint ?? "").ToUpperInvariant();
                        if (tp == "46DEF63B5CE61CF8BA0DE2E6639C1019D0ED14F3" || // Microsoft Corporation UEFI CA 2011
                            tp == "B5EEB4A6706048073F0ED296E7F580A790B59EAA")   // Microsoft UEFI CA 2023
                        {
                            return EfiSignatureStatus.SignedUefiCa;
                        }
                    }
                }

                return EfiSignatureStatus.Unknown;
            }
            catch
            {
                return EfiSignatureStatus.Unknown;
            }
            finally
            {
                if (data.StateData != IntPtr.Zero)
                {
                    data.StateAction = 2; // WTD_STATEACTION_CLOSE
                    WinVerifyTrust(new IntPtr(-1), ref action, ref data);
                }
                if (data.File != IntPtr.Zero) Marshal.FreeHGlobal(data.File);
                if (file.Path != IntPtr.Zero) Marshal.FreeHGlobal(file.Path);
            }
        }

        private static byte[] ReadFirstBytesOrAll(string path)
        {
            FileInfo fi = new FileInfo(path);
            if (!fi.Exists || fi.Length <= 0 || fi.Length > 32L * 1024L * 1024L) return null;
            return File.ReadAllBytes(path);
        }
    }

    public sealed class Win32AuthenticodeVerifier : IEfiSignatureVerifier
    {
        public string VerifyFile(string filePath)
        {
            return Win32Firmware.VerifyEfiFileSignature(filePath);
        }

        public string VerifyBytes(byte[] peBytes)
        {
            if (peBytes == null || peBytes.Length == 0) return EfiSignatureStatus.Unsigned;
            if (!Win32Firmware.HasEmbeddedPeCertificateTable(peBytes))
                return EfiSignatureStatus.Unsigned;

            string tempFile = Path.Combine(Path.GetTempPath(), "OneClickEfiVerify_" + Guid.NewGuid().ToString("N") + ".efi");
            try
            {
                File.WriteAllBytes(tempFile, peBytes);
                return Win32Firmware.VerifyEfiFileSignature(tempFile);
            }
            catch
            {
                return EfiSignatureStatus.Unknown;
            }
            finally
            {
                try
                {
                    if (File.Exists(tempFile)) File.Delete(tempFile);
                }
                catch
                {
                }
            }
        }
    }

    public sealed class Win32ProcessRunner : IProcessRunner
    {
        public ProcessRunResult Run(string fileName, string arguments, string stdinText, int timeoutMs, Encoding stdoutEncoding)
        {
            ProcessRunResult res = new ProcessRunResult();
            if (timeoutMs <= 0) timeoutMs = 30000;
            Encoding oemEnc = Win32Firmware.GetSystemOemEncoding();

            string resolvedExe = fileName ?? "";
            if (!string.IsNullOrEmpty(resolvedExe) && resolvedExe.IndexOfAny(new char[] { '\\', '/' }) < 0)
            {
                string sysCand = Path.Combine(Win32Firmware.GetNativeSystemDirectory(), resolvedExe);
                if (File.Exists(sysCand)) resolvedExe = sysCand;
            }

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = resolvedExe;
            psi.Arguments = arguments ?? "";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = stdoutEncoding ?? oemEnc;
            psi.StandardErrorEncoding = oemEnc;
            if (stdinText != null) psi.RedirectStandardInput = true;

            Process proc = null;
            bool started = false;
            try
            {
                proc = new Process();
                proc.StartInfo = psi;
                started = proc.Start();
                if (!started)
                {
                    res.StdErr = "Process did not start: " + fileName;
                    res.ExitCode = -1;
                    return res;
                }

                Stopwatch sw = Stopwatch.StartNew();
                Task<string> outTask = proc.StandardOutput.ReadToEndAsync();
                Task<string> errTask = proc.StandardError.ReadToEndAsync();
                bool inputReady = true;
                if (stdinText != null)
                {
                    Task inputTask = proc.StandardInput.WriteAsync(stdinText);
                    inputReady = inputTask.Wait(timeoutMs);
                    if (inputReady) proc.StandardInput.Close();
                }

                int remaining = (int)Math.Max(0L, timeoutMs - sw.ElapsedMilliseconds);
                bool exited = inputReady && proc.WaitForExit(remaining);
                remaining = (int)Math.Max(0L, timeoutMs - sw.ElapsedMilliseconds);
                if (exited && Task.WaitAll(new Task[] { outTask, errTask }, remaining))
                {
                    res.StdOut = outTask.Result ?? "";
                    res.StdErr = errTask.Result ?? "";
                    res.ExitCode = proc.ExitCode;
                }
                else
                {
                    res.StdErr = string.Format("Command timed out after {0}ms: {1} {2}", timeoutMs, fileName, arguments);
                    res.ExitCode = -2;
                }
            }
            catch (Exception ex)
            {
                res.StdErr = ex.Message;
                res.ExitCode = -1;
            }
            finally
            {
                if (proc != null)
                {
                    if (started && res.ExitCode < 0)
                    {
                        try { if (!proc.HasExited) proc.Kill(); } catch { }
                    }
                    try { proc.Dispose(); } catch { }
                }
            }

            AppendLines(res.Lines, res.StdOut);
            AppendLines(res.Lines, res.StdErr);
            return res;
        }

        private static void AppendLines(List<string> target, string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            string[] split = text.Split(new string[] { "\r\n", "\n" }, StringSplitOptions.None);
            for (int i = 0; i < split.Length; i++)
            {
                target.Add(split[i]);
            }
        }
    }

    public sealed class Win32FirmwareProvider : IFirmwareProvider
    {
        public int MaxStaleSlotScanIndex
        {
            get { return 255; }
        }

        public string GetNativeFirmwareMode()
        {
            return Win32Firmware.GetNativeFirmwareMode();
        }

        public string GetSecureBootApiSignal()
        {
            return Win32Firmware.ReadSecureBootUefiState();
        }

        public string ResolveDosDeviceTarget(string dosDeviceName)
        {
            return Win32Storage.ResolveDosDeviceTarget(dosDeviceName);
        }

        public int AdjustPrivilege(uint privilegeId, bool enable, out bool wasEnabled)
        {
            return Win32Firmware.AdjustPrivilege(privilegeId, enable, out wasEnabled);
        }

        public void EnableFirmwarePrivileges()
        {
            Win32Firmware.EnableFirmwarePrivileges();
        }

        public UefiVariableValue ReadUefiVariable(string name)
        {
            return Win32Firmware.ReadUefiVariable(name);
        }

        public int WriteUefiBootVariable(string name, byte[] data)
        {
            return Win32Firmware.WriteUefiBootVariable(name, data);
        }

        public BcdObjectCreateResult CreateFirmwareApplicationBcdObject(string entryLabel, IProcessRunner processRunner)
        {
            BcdObjectCreateResult result = new BcdObjectCreateResult();
            EnableFirmwarePrivileges();
            const uint firmwareApplicationType = 0x1010000AU;
            string newGuid = Guid.NewGuid().ToString("B");
            bool created = false;
            string wmiError = "OpenStore returned false";

            ManagementClass cls = null;
            ManagementBaseObject inOpen = null;
            ManagementBaseObject outOpen = null;
            ManagementBaseObject store = null;
            ManagementObject mo = null;
            ManagementBaseObject inCr = null;
            ManagementBaseObject outCr = null;

            try
            {
                ConnectionOptions co = new ConnectionOptions();
                co.EnablePrivileges = true;
                co.Impersonation = ImpersonationLevel.Impersonate;
                ManagementScope scope = new ManagementScope(@"\\.\root\wmi", co);
                scope.Connect();
                cls = new ManagementClass(scope, new ManagementPath("BcdStore"), null);
                inOpen = cls.GetMethodParameters("OpenStore");
                inOpen["File"] = "";
                outOpen = cls.InvokeMethod("OpenStore", inOpen, null);
                if (outOpen != null && Convert.ToBoolean(outOpen["ReturnValue"]))
                {
                    store = outOpen["Store"] as ManagementBaseObject;
                }
                if (store != null)
                {
                    string fp = Convert.ToString(store["FilePath"]) ?? "";
                    mo = new ManagementObject(scope, new ManagementPath("BcdStore.FilePath=\"" + fp.Replace("\\", "\\\\") + "\""), null);
                    inCr = cls.GetMethodParameters("CreateObject");
                    inCr["Id"] = newGuid;
                    inCr["Type"] = firmwareApplicationType;
                    outCr = mo.InvokeMethod("CreateObject", inCr, null);
                    if (outCr != null && Convert.ToBoolean(outCr["ReturnValue"]))
                    {
                        created = true;
                    }
                    else
                    {
                        wmiError = "CreateObject returned false";
                    }
                }
            }
            catch (Exception ex)
            {
                wmiError = ex.Message;
            }
            finally
            {
                DisposeQuietly(outCr);
                DisposeQuietly(inCr);
                DisposeQuietly(mo);
                DisposeQuietly(store);
                DisposeQuietly(outOpen);
                DisposeQuietly(inOpen);
                DisposeQuietly(cls);
            }

            if (!created)
            {
                result.Success = false;
                result.Error = "BcdStore creation failed (WMI: " + wmiError + ")";
                return result;
            }

            ProcessRunResult descRes = processRunner.Run("bcdedit.exe", "/set " + newGuid + " description \"" + entryLabel + "\"", null, 30000, null);
            if (descRes.ExitCode != 0)
            {
                processRunner.Run("bcdedit.exe", "/delete " + newGuid + " /f", null, 30000, null);
                ProcessRunResult check = processRunner.Run("bcdedit.exe", "/enum all", null, 30000, null);
                bool stillPresent = check.ExitCode != 0 || (string.Join("\n", check.Lines).IndexOf(newGuid, StringComparison.OrdinalIgnoreCase) >= 0);
                result.Success = false;
                result.UnsafeToReboot = stillPresent;
                result.Error = "bcdedit /set description: " + string.Join(" ", descRes.Lines).Trim();
                return result;
            }

            result.Success = true;
            result.Guid = newGuid;
            return result;
        }

        private static void DisposeQuietly(IDisposable obj)
        {
            if (obj != null)
            {
                try { obj.Dispose(); } catch { }
            }
        }
    }
}
