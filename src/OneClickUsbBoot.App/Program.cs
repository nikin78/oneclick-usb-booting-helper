using System;
using System.Text;
using OneClickUsbBoot.Core.Models;
using OneClickUsbBoot.Core.Services;

namespace OneClickUsbBoot.App
{
    internal static class Program
    {
        private static int Main(string[] args)
        {
            try
            {
                Console.OutputEncoding = new UTF8Encoding(false);
            }
            catch
            {
            }

            // Step 1-1 minimal compile-verification CLI stub (full CLI UX is implemented in Step 1-2).
            // Strictly read-only diagnostic mode to protect developer/test machines.
            bool json = false;
            if (args != null)
            {
                for (int i = 0; i < args.Length; i++)
                {
                    string a = (args[i] ?? "").Trim();
                    if (string.Equals(a, "--json", StringComparison.OrdinalIgnoreCase))
                        json = true;
                    if (string.Equals(a, "--version", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(a, "-v", StringComparison.OrdinalIgnoreCase))
                    {
                        Console.WriteLine("OneClick USB Booting Helper Core v" + BootConstants.EngineVersion + " (API " + BootConstants.ApiVersion + ")");
                        return 0;
                    }
                }
            }

            if (args != null && args.Length > 0 &&
                (string.Equals(args[0], "--status", StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(args[0], "/status", StringComparison.OrdinalIgnoreCase)))
            {
                OneClickBootFacade facade = new OneClickBootFacade();
                BootExecutionOptions opts = new BootExecutionOptions();
                opts.StatusOnly = true;
                opts.ProbeHiddenPartitions = false;
                UsbBootSnapshot snap = facade.CaptureSnapshot(opts);
                if (json)
                {
                    Console.WriteLine(OneClickBootFacade.SerializeSnapshotToJson(snap));
                }
                else
                {
                    Console.WriteLine("OneClick USB Boot Core v" + snap.EngineVersion +
                                      " | System=[" + snap.SysInfo.HintVendor + "] " + snap.SysInfo.ModelName +
                                      " | Mode=" + snap.BiosDiag.BootMode.Mode +
                                      " | Rule=" + snap.Decision.Rule + " (" + snap.Decision.Action + ")");
                }
                return 0;
            }

            Console.WriteLine("OneClick USB Booting Helper v" + BootConstants.EngineVersion + " (Step 1-1 Core Build Stub)");
            Console.WriteLine("Usage: OneClickUsbBoot.exe [--version] [--status [--json]]");
            return 0;
        }
    }
}
