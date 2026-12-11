using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Native;
using OneClickUsbBoot.Core.Services;

namespace OneClickUsbBoot.App
{
    internal static class Program
    {
        private const string Restart = "/r /f /t 0";
        private const string AdvancedBoot = "/r /o /f /t 0";
        private const string FirmwareSetup = "/r /fw /f /t 0";

        [DllImport("kernel32.dll")]
        private static extern uint GetConsoleProcessList([Out] uint[] processList, uint processCount);

        private sealed class CliOptions
        {
            public readonly BootExecutionOptions Boot = new BootExecutionOptions
            {
                ProbeHiddenPartitions = false,
                Reboot = true
            };

            public bool Json;
            public bool NoPause;
            public bool Help;
            public bool Version;
            public bool Cleanup;
            public string InvalidArgument;

            public bool IsDiagnostic { get { return Boot.StatusOnly || Boot.DryRun || Json; } }
        }

        private static int Main(string[] args)
        {
            Console.OutputEncoding = new UTF8Encoding(false);
            CliOptions options = ParseOptions(args);
            try
            {
                if (!options.Json && options.Help)
                {
                    ShowHelp();
                    return 0;
                }
                if (!options.Json && options.Version)
                {
                    Console.WriteLine("OneClick USB Booting Helper v" + BootConstants.EngineVersion +
                                      " (API " + BootConstants.ApiVersion + ")");
                    return 0;
                }
                if (options.InvalidArgument != null)
                {
                    if (options.Json)
                    {
                        WriteJson(new { ApiVersion = BootConstants.ApiVersion, Error = "INVALID_ARGUMENT", Argument = options.InvalidArgument });
                        return 1;
                    }
                    Write("[오류] 실행 옵션을 확인하세요. " + options.InvalidArgument, ConsoleColor.Red);
                    ShowHelp();
                    return ExitWithPause(options, 1);
                }

                var facade = new OneClickBootFacade();
                bool isWinPe = facade.RamdiskBoot.IsWinPeEnvironment();
                if (!options.IsDiagnostic && isWinPe)
                {
                    Write("[경고] 현재 WinPE(X:)에서 실행 중입니다. Windows에서 실행하세요.", ConsoleColor.Red);
                    return ExitWithPause(options, 1);
                }

                string systemDirectory = Win32Firmware.GetNativeSystemDirectory();
                Directory.SetCurrentDirectory(systemDirectory);
                if (!isWinPe && !options.Json && !(options.IsDiagnostic && options.NoPause) && !IsAdministrator())
                {
                    return RelaunchAsAdministrator(args, systemDirectory, options);
                }

                if (!options.IsDiagnostic)
                {
                    RamdiskCleanupResult cleanup = facade.CleanupStaleStartupArtifacts();
                    if (options.Cleanup)
                    {
                        foreach (string error in cleanup.Errors)
                            Write("[오류] " + error, ConsoleColor.Red);
                        if (cleanup.Errors.Count > 0)
                            return ExitWithPause(options, 1);
                        Console.WriteLine("RAMDISK 정리 완료. BCD 항목 {0}개 삭제 | 임시 폴더 {1}",
                            cleanup.RemovedBcdGuids.Count, cleanup.RemovedTempFolder ? "삭제" : "없음");
                        return ExitWithPause(options, 0);
                    }
                }

                UsbBootSnapshot snapshot = facade.CaptureSnapshot(options.Boot);
                return options.IsDiagnostic
                    ? ShowDiagnostic(snapshot, options)
                    : RunBoot(facade, new Win32ProcessRunner(), snapshot, options);
            }
            catch (Exception ex)
            {
                if (options.Json)
                {
                    WriteJson(new { ApiVersion = BootConstants.ApiVersion, Error = ex.Message });
                    return 1;
                }
                Write("[오류] " + ex.Message, ConsoleColor.Red);
                return ExitWithPause(options, 1);
            }
        }

        private static CliOptions ParseOptions(string[] args)
        {
            var options = new CliOptions();
            string[] values = args.Select(arg => arg.Trim()).Where(arg => arg.Length > 0).ToArray();
            for (int i = 0; i < values.Length; i++)
            {
                string value = values[i];
                string option = value.ToLowerInvariant();
                switch (option)
                {
                    case "--status": case "/status": case "-s":
                        options.Boot.StatusOnly = true;
                        break;
                    case "--dry-run": case "/dry-run": case "--dryrun": case "/dryrun": case "-n":
                        options.Boot.DryRun = true;
                        break;
                    case "--json":
                        options.Json = true;
                        options.NoPause = true;
                        break;
                    case "--target-disk":
                        int diskNumber;
                        if (i + 1 < values.Length && IsUnsignedNumber(values[i + 1]) &&
                            int.TryParse(values[i + 1], NumberStyles.None, CultureInfo.InvariantCulture, out diskNumber))
                            options.Boot.TargetDisk = diskNumber;
                        else
                        {
                            RememberInvalid(options, value);
                            break;
                        }
                        i++;
                        break;
                    case "--delay": case "/delay": case "-t":
                        if (i + 1 < values.Length && IsUnsignedNumber(values[i + 1]))
                            options.Boot.DelaySeconds = ParseDelay(values[++i]);
                        else
                            RememberInvalid(options, value);
                        break;
                    case "--no-pause": case "/no-pause": case "--nopause": case "/nopause":
                        options.NoPause = true;
                        break;
                    case "--ramdisk":
                        options.Boot.ForceRamdisk = true;
                        break;
                    case "--no-ramdisk":
                        options.Boot.DisableRamdisk = true;
                        break;
                    case "--cleanup-ramdisk":
                        options.Cleanup = true;
                        break;
                    case "--help": case "/help": case "-h": case "/?":
                        options.Help = true;
                        break;
                    case "--version": case "-v":
                        options.Version = true;
                        break;
                    default:
                        int equals = option.IndexOf('=');
                        if (equals >= 0 && (option.StartsWith("--delay=", StringComparison.Ordinal) ||
                                            option.StartsWith("/delay=", StringComparison.Ordinal)) &&
                            IsUnsignedNumber(value.Substring(equals + 1)))
                            options.Boot.DelaySeconds = ParseDelay(value.Substring(equals + 1));
                        else
                            RememberInvalid(options, value);
                        break;
                }
            }
            if (options.Json && !options.Boot.StatusOnly && !options.Boot.DryRun)
                RememberInvalid(options, "--json");
            if (options.Boot.ForceRamdisk && options.Boot.DisableRamdisk)
                RememberInvalid(options, "--ramdisk / --no-ramdisk");
            if (options.Cleanup && (options.IsDiagnostic || options.Boot.ForceRamdisk || options.Boot.DisableRamdisk))
                RememberInvalid(options, "--cleanup-ramdisk");
            return options;
        }

        private static bool IsUnsignedNumber(string value)
        {
            return value.Length > 0 && value.All(ch => ch >= '0' && ch <= '9');
        }

        private static int ParseDelay(string value)
        {
            int seconds;
            return int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out seconds)
                ? Math.Min(seconds, 60) : 60;
        }

        private static void RememberInvalid(CliOptions options, string argument)
        {
            if (options.InvalidArgument == null)
                options.InvalidArgument = argument;
        }

        private static bool IsAdministrator()
        {
            using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
            {
                return new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
            }
        }

        private static int RelaunchAsAdministrator(string[] args, string workingDirectory, CliOptions options)
        {
            var startInfo = new ProcessStartInfo
            {
                FileName = typeof(Program).Assembly.Location,
                Arguments = string.Join(" ", args.Select(QuoteWindowsArgument)),
                WorkingDirectory = workingDirectory,
                UseShellExecute = true,
                Verb = "runas"
            };
            try
            {
                using (Process process = Process.Start(startInfo))
                {
                    process.WaitForExit();
                    return process.ExitCode;
                }
            }
            catch (Win32Exception ex)
            {
                if (ex.NativeErrorCode != 1223) throw;
                Write("[안내] 관리자 권한 요청을 취소했습니다.", ConsoleColor.Yellow);
                return ExitWithPause(options, 2);
            }
        }

        private static string QuoteWindowsArgument(string argument)
        {
            var result = new StringBuilder("\"");
            int backslashes = 0;
            foreach (char ch in argument)
            {
                if (ch == '\\')
                {
                    backslashes++;
                    continue;
                }
                result.Append('\\', ch == '"' ? backslashes * 2 + 1 : backslashes);
                result.Append(ch);
                backslashes = 0;
            }
            return result.Append('\\', backslashes * 2).Append('"').ToString();
        }

        private static int ShowDiagnostic(UsbBootSnapshot snapshot, CliOptions options)
        {
            UsbBootDecision decision = snapshot.Decision;
            bool incompatibleRamdisk = options.Boot.ForceRamdisk && !decision.UseRamdisk;
            if (options.Json)
            {
                string mode = options.Boot.StatusOnly ? "status" : "dry-run";
                if (!options.Boot.StatusOnly && incompatibleRamdisk)
                {
                    WriteJson(new { snapshot.EngineVersion, snapshot.ApiVersion, Mode = mode, Snapshot = snapshot, Error = "RAMDISK_INCOMPATIBLE_MEDIA" });
                    return 1;
                }
                WriteJson(new { snapshot.EngineVersion, snapshot.ApiVersion, Mode = mode, Snapshot = snapshot });
                return options.Boot.StatusOnly || decision.Rule != 1 ? 0 : 1;
            }

            if (options.Boot.StatusOnly)
            {
                ShowStatus(snapshot);
                return 0;
            }
            if (decision.Rule == 1)
                return ShowNoUsb(decision, options);
            if (incompatibleRamdisk)
                return ShowRamdiskError("RAMDISK_INCOMPATIBLE_MEDIA", options);

            if (decision.Rule == 2 || decision.UseRamdisk)
            {
                UsbDiskBootInfo usb = decision.TargetUsb;
                string action = decision.UseRamdisk ? BootActions.RamdiskWinPeBoot : decision.Action;
                string method = decision.UseRamdisk ? decision.DirectBootPath : DescribeDirectBoot(snapshot);
                Write(string.Format("[DRY-RUN] Rule={0} Action={1} | Target=Disk {2} ({3}) | Profile={4} | Path={5} | Method={6} | Command: shutdown.exe {7}",
                    decision.Rule, action, usb.DiskNumber, usb.DisplayLabel, GetProfileLabel(usb), FormatDirectPath(decision), method, Restart), ConsoleColor.Green);
                return 0;
            }

            foreach (UsbDiskBootInfo usb in decision.BootDisks)
                Console.WriteLine("[DRY-RUN] Disk {0} | Profile={1}", usb.DiskNumber, GetProfileLabel(usb));
            bool bootMenu = decision.Action == BootActions.BootMenu;
            ShowMenuNotice(snapshot.SysInfo, bootMenu, decision.Title, decision.Detail);
            Write("[DRY-RUN] Action=" + decision.Action + " | Command: shutdown.exe " +
                  (bootMenu ? AdvancedBoot : FirmwareSetup), ConsoleColor.Magenta);
            return 0;
        }

        private static int RunBoot(OneClickBootFacade facade, IProcessRunner processRunner, UsbBootSnapshot snapshot, CliOptions options)
        {
            UsbBootDecision decision = snapshot.Decision;
            bool forceRamdisk = options.Boot.ForceRamdisk;
            if (decision.Rule == 1)
                return ShowNoUsb(decision, options);

            string title = decision.Title;
            string detail = decision.Detail;
            string fallback = decision.Action;
            bool confirmed = false;
            if (decision.Rule == 2 || decision.UseRamdisk || forceRamdisk)
            {
                if (forceRamdisk && !decision.UseRamdisk)
                    return ShowRamdiskError("RAMDISK_INCOMPATIBLE_MEDIA", options);

                if (decision.Rule == 4)
                {
                    Write("[안내] WinPE RAMDISK 부팅을 시도합니다.", ConsoleColor.Yellow);
                    if (!ConfirmReboot(options.Boot.DelaySeconds))
                        return ExitWithPause(options, 2);
                    confirmed = true;
                }

                OneClickBootExecutionResult result = facade.ExecuteFromSnapshot(snapshot, options.Boot);
                if (result.Success)
                    return 0;
                if (result.UnsafeToReboot)
                    return Fail("[오류] 부팅 예약의 복구 상태를 확인할 수 없어 재부팅을 중단했습니다. " + result.Error, options);
                if (result.RebootTriggered)
                    return Fail("[오류] 재부팅 명령에 실패했습니다 (종료 코드 " + result.RebootExitCode + "). " + result.Error, options);
                if (forceRamdisk)
                    return ShowRamdiskError(result.Error, options);

                fallback = result.FallbackAction;
                if (decision.Rule == 2)
                {
                    title = fallback == BootActions.BootMenu
                        ? "USB 직접 부팅 예약에 실패했습니다. Windows 고급 부팅 메뉴로 진입합니다."
                        : "USB 직접 부팅 예약에 실패했습니다. BIOS 설정으로 진입합니다.";
                }
                if (!string.IsNullOrEmpty(result.Error))
                    Write("[경고] 부팅 예약 실패. " + result.Error, ConsoleColor.Red);
            }

            bool bootMenu = fallback == BootActions.BootMenu;
            ShowMenuNotice(snapshot.SysInfo, bootMenu, title, detail);
            if (!confirmed && !ConfirmReboot(options.Boot.DelaySeconds))
                return ExitWithPause(options, 2);

            string shutdownPath = Path.Combine(Win32Firmware.GetNativeSystemDirectory(), "shutdown.exe");
            if (bootMenu)
            {
                Write("Windows 고급 부팅 메뉴로 진입합니다.", ConsoleColor.Cyan);
                if (processRunner.Run(shutdownPath, AdvancedBoot, null, 30000, null).ExitCode == 0)
                    return 0;
                Write("[경고] Windows 고급 부팅 메뉴를 열 수 없어 BIOS 설정으로 전환합니다.", ConsoleColor.Red);
                ShowMenuNotice(snapshot.SysInfo, false, "BIOS 설정에서 USB 부팅을 확인하세요.", "");
            }

            if (decision.Rule == 4 || (decision.Rule == 2 && !bootMenu))
                facade.UefiBoot.RemoveStaleToolEntries("", "");
            Write("BIOS 설정으로 진입합니다.", ConsoleColor.Cyan);
            if (processRunner.Run(shutdownPath, FirmwareSetup, null, 30000, null).ExitCode == 0)
                return 0;

            return Fail(string.Format("[경고] BIOS 설정 자동 진입에 실패했습니다. 재시작 직후 BIOS 키 [{0}] 또는 부팅 메뉴 키 [{1}]를 연타하세요.",
                snapshot.SysInfo.BiosSetupKey, snapshot.SysInfo.BootMenuKey), options);
        }

        private static bool ConfirmReboot(int seconds)
        {
            var elapsed = Stopwatch.StartNew();
            bool interactive = !Console.IsInputRedirected;
            for (int remaining = seconds; remaining > 0; remaining--)
            {
                string message = remaining + "초 후 재부팅합니다.";
                if (interactive)
                    message += "  [Enter] 즉시 실행  |  [Esc] 취소";
                Write((Console.IsOutputRedirected ? "" : "\r") + message + "   ", ConsoleColor.Cyan, Console.IsOutputRedirected);
                long deadline = (seconds - remaining + 1L) * 1000;
                while (elapsed.ElapsedMilliseconds < deadline)
                {
                    if (interactive)
                    {
                        ConsoleKey key = 0;
                        try
                        {
                            if (Console.KeyAvailable)
                                key = Console.ReadKey(true).Key;
                        }
                        catch (InvalidOperationException) { interactive = false; }
                        catch (IOException) { interactive = false; }
                        if (key == ConsoleKey.Enter || key == ConsoleKey.Spacebar ||
                            key == ConsoleKey.Escape || key == ConsoleKey.Q)
                        {
                            Console.WriteLine();
                            if (key == ConsoleKey.Enter || key == ConsoleKey.Spacebar)
                                return true;
                            Write("[안내] 재부팅을 취소했습니다.", ConsoleColor.Yellow);
                            return false;
                        }
                    }
                    Thread.Sleep(50);
                }
            }
            if (seconds > 0 && !Console.IsOutputRedirected)
                Console.WriteLine();
            return true;
        }

        private static int ShowNoUsb(UsbBootDecision decision, CliOptions options)
        {
            Write("[경고] " + decision.Title, ConsoleColor.Red);
            if (!string.IsNullOrEmpty(decision.Detail))
                Write(" - " + decision.Detail, ConsoleColor.Yellow);
            return ExitWithPause(options, 1);
        }

        private static int ShowRamdiskError(string error, CliOptions options)
        {
            string message = error == "RAMDISK_INCOMPATIBLE_MEDIA"
                ? "boot.wim이 있는 단일 WinPE USB를 연결하세요. Ventoy 및 멀티부팅 USB는 RAMDISK 대상으로 사용할 수 없습니다."
                : "WinPE RAMDISK 부팅을 준비하지 못했습니다. " + error;
            return Fail("[오류] " + message, options);
        }

        private static int Fail(string message, CliOptions options)
        {
            Write(message, ConsoleColor.Red);
            return ExitWithPause(options, 1);
        }

        private static int ExitWithPause(CliOptions options, int exitCode)
        {
            if (options.NoPause || Console.IsInputRedirected || Console.IsOutputRedirected ||
                GetConsoleProcessList(new uint[1], 1) != 1)
                return exitCode;
            Console.WriteLine();
            Write("종료하려면 아무 키나 누르세요.", ConsoleColor.DarkGray);
            try { Console.ReadKey(true); }
            catch (InvalidOperationException) { }
            catch (IOException) { }
            return exitCode;
        }

        private static void ShowMenuNotice(SystemHardwareInfo system, bool bootMenu, string title, string detail)
        {
            Console.WriteLine();
            Write("[안내] " + title, ConsoleColor.Yellow);
            if (!string.IsNullOrEmpty(detail))
                Console.WriteLine(" - " + detail);
            if (bootMenu)
                Console.WriteLine(" - [장치 사용]에서 USB를 선택하세요. 메인보드 부팅 메뉴 키는 [{0}]입니다.", system.BootMenuKey);
            else
            {
                string action = string.IsNullOrEmpty(system.BiosShortAction)
                    ? "USB 부팅을 켜고 Fast Boot를 확인한" : system.BiosShortAction + "을 확인한";
                Console.WriteLine(" - {0} 후 [{1}]으로 저장하고 재시작하세요. 메인보드 부팅 메뉴 키는 [{2}]입니다.",
                    action, system.BiosSaveKey, system.BootMenuKey);
            }
        }

        private static void ShowStatus(UsbBootSnapshot snapshot)
        {
            SystemHardwareInfo system = snapshot.SysInfo;
            BiosDiagnostics bios = snapshot.BiosDiag;
            UsbBootDecision decision = snapshot.Decision;
            Write("=== OneClick USB Boot Status (v" + BootConstants.EngineVersion + ") ===", ConsoleColor.Cyan);
            Console.WriteLine("System      : [{0}] {1} (BIOS: {2} / BootMenu: {3})",
                system.HintVendor, system.ModelName, system.BiosSetupKey, system.BootMenuKey);
            Console.WriteLine("Boot Mode   : {0} ({1}) | AdvBootMenu={2}", bios.BootMode.Mode, bios.BootMode.Confidence, bios.CanBootMenu);
            Console.WriteLine("Secure Boot : {0} ({1}) | USB Boot={2} | FastBootWarn={3}",
                bios.SecureBootState, bios.SecureBootConfidence, bios.UsbBootState, bios.FastBootWarn);
            if (snapshot.UsbInfo.PhysicalUsbList.Count == 0)
                Write("USB Disks   : (none)", ConsoleColor.Yellow);
            foreach (UsbDiskBootInfo usb in snapshot.UsbInfo.PhysicalUsbList)
            {
                string arrival = usb.ArrivalState == "AtBoot" ? "부팅 시 연결" :
                    usb.ArrivalState == "AfterBoot" ? "부팅 후 연결" : "확인 불가";
                Console.WriteLine("USB Disk {0}  : {1} [{2}] | Bootable={3} | UEFI={4} | Profile={5} | MultiBoot={6} | Arrival={7} | Parts={8}",
                    usb.DiskNumber, usb.DisplayLabel, usb.SizeGB, usb.IsBootable, usb.IsUefiBootable,
                    GetProfileLabel(usb), usb.IsMultiBoot, arrival, usb.Partitions);
            }
            Write(string.Format("Decision    : Rule {0} -> {1} ({2})", decision.Rule, decision.Action, decision.ReasonCode), ConsoleColor.Green);
            if (!string.IsNullOrEmpty(decision.DirectBootPath))
                Console.WriteLine("Direct Path : " + FormatDirectPath(decision));
            if (!string.IsNullOrEmpty(decision.Title))
                Console.WriteLine("Message     : " + decision.Title +
                                  (string.IsNullOrEmpty(decision.Detail) ? "" : " / " + decision.Detail));
        }

        private static string GetProfileLabel(UsbDiskBootInfo usb)
        {
            if (string.IsNullOrEmpty(usb.BootMediaProfile)) return "-";
            return string.IsNullOrEmpty(usb.BootMediaDetail)
                ? usb.BootMediaProfile : usb.BootMediaProfile + "/" + usb.BootMediaDetail;
        }

        private static string FormatDirectPath(UsbBootDecision decision)
        {
            return string.Join(" -> ", new[] { decision.DirectBootPath }.Concat(decision.DirectBootFallbacks).Where(path => !string.IsNullOrEmpty(path)));
        }

        private static string DescribeDirectBoot(UsbBootSnapshot snapshot)
        {
            UsbBootDecision decision = snapshot.Decision;
            UsbDiskBootInfo usb = decision.TargetUsb;
            DirectUsbBootPlan plan = UefiBootService.GetDirectUsbBootPlan(snapshot.SysInfo, usb, decision.MatchedNvram);
            if (plan.PreferredNative != null)
                return "NATIVE_NVRAM_BOOTSEQUENCE (" + plan.PreferredNative.Identifier + " / " + plan.PreferredNative.Description + ")";
            if (!string.IsNullOrEmpty(usb.BestEfiRelPath))
                return "DIRECT_EFI_REGISTER (" + usb.BestBootPartDisplay + usb.BestEfiRelPath + ")";
            return "DIRECT_EFI_PROBE (" + usb.BestBootPartDisplay + ")";
        }

        private static void ShowHelp()
        {
            Write("OneClick USB Booting Helper v" + BootConstants.EngineVersion, ConsoleColor.Cyan);
            Console.WriteLine(@"사용법  OneClick_USB_Boot_v{0}.exe [옵션]

  인자 없음          USB와 BIOS 상태에 따라 Rule 1~4 자동 실행
  --status           시스템, BIOS, USB 및 부팅 판정 표시
  --dry-run          상태를 변경하지 않고 부팅 경로 확인
  --json             --status 또는 --dry-run 결과를 UTF-8 JSON으로 출력
  --target-disk N    지정한 USB 디스크 번호만 평가
  --delay N          재부팅 대기 시간(0~60초, 기본 7초)
  --no-pause         종료 대기 생략, 진단 시 관리자 권한 요청 생략
  --ramdisk          표준 WinPE를 시스템 드라이브 RAMDISK로 부팅
  --no-ramdisk       RAMDISK 자동 폴백 끄기
  --cleanup-ramdisk  남은 RAMDISK BCD 항목과 임시 파일 정리
  --help             도움말 표시
  --version          엔진 및 API 버전 표시", BootConstants.EngineVersion);
        }

        private static void WriteJson(object value)
        {
            var serializer = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            Console.WriteLine(serializer.Serialize(value));
        }

        private static void Write(string message, ConsoleColor color, bool newLine = true)
        {
            bool useColor = !Console.IsOutputRedirected;
            ConsoleColor original = ConsoleColor.Gray;
            if (useColor)
            {
                original = Console.ForegroundColor;
                Console.ForegroundColor = color;
            }
            try
            {
                if (newLine) Console.WriteLine(message);
                else Console.Write(message);
            }
            finally
            {
                if (useColor) Console.ForegroundColor = original;
            }
        }
    }
}
