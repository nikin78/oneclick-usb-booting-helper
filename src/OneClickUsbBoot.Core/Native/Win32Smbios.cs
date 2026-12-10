using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace OneClickUsbBoot.Core.Native
{
    public static class Win32Smbios
    {
        private const uint RsmbProvider = 0x52534D42U; // 'RSMB'

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint GetSystemFirmwareTable(uint firmwareTableProviderSignature, uint firmwareTableID, IntPtr pFirmwareTableBuffer, uint bufferSize);

        public static Dictionary<string, string> ReadSystemSmbios()
        {
            IntPtr buffer = IntPtr.Zero;
            try
            {
                uint size = GetSystemFirmwareTable(RsmbProvider, 0, IntPtr.Zero, 0);
                if (size < 8 || size > 16U * 1024U * 1024U)
                {
                    return new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                }

                buffer = Marshal.AllocHGlobal((int)size);
                uint read = GetSystemFirmwareTable(RsmbProvider, 0, buffer, size);
                if (read < 8 || read > size)
                {
                    return new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                }

                byte[] bytes = new byte[(int)read];
                Marshal.Copy(buffer, bytes, 0, (int)read);
                return ParseRawSmbios(bytes);
            }
            catch
            {
                return new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            }
            finally
            {
                if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer);
            }
        }

        public static Dictionary<string, string> ParseRawSmbios(byte[] data)
        {
            Dictionary<string, string> result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (data == null || data.Length < 8) return result;

            uint length = BitConverter.ToUInt32(data, 4);
            if (length > (uint)(data.Length - 8)) return result;

            int limit = 8 + (int)length;
            int offset = 8;
            while (offset + 4 <= limit)
            {
                int recordType = data[offset];
                int recordLength = data[offset + 1];
                int stringStart = offset + recordLength;
                if (recordType == 127 || recordLength < 4 || stringStart + 1 >= limit) break;

                int end = stringStart;
                while (end + 1 < limit && (data[end] != 0 || data[end + 1] != 0))
                {
                    end++;
                }
                if (end + 1 >= limit) break;

                if ((recordType == 0 || recordType == 1 || recordType == 2) && end > stringStart)
                {
                    string[] strings = Encoding.UTF8.GetString(data, stringStart, end - stringStart).Split('\0');
                    if (recordType == 0)
                    {
                        TryStoreField(result, data, offset, recordLength, strings, "BIOSVendor", 4);
                        TryStoreField(result, data, offset, recordLength, strings, "BIOSVersion", 5);
                    }
                    else if (recordType == 1)
                    {
                        TryStoreField(result, data, offset, recordLength, strings, "SystemManufacturer", 4);
                        TryStoreField(result, data, offset, recordLength, strings, "SystemProductName", 5);
                        TryStoreField(result, data, offset, recordLength, strings, "SystemVersion", 6);
                        TryStoreField(result, data, offset, recordLength, strings, "SystemFamily", 26);
                    }
                    else if (recordType == 2)
                    {
                        TryStoreField(result, data, offset, recordLength, strings, "BaseBoardManufacturer", 4);
                        TryStoreField(result, data, offset, recordLength, strings, "BaseBoardProduct", 5);
                    }
                }
                offset = end + 2;
            }
            return result;
        }

        private static void TryStoreField(Dictionary<string, string> result, byte[] data, int offset, int recordLength, string[] strings, string key, int fieldOffset)
        {
            if (fieldOffset >= recordLength || result.ContainsKey(key)) return;
            int index = data[offset + fieldOffset];
            if (index > 0 && index <= strings.Length)
            {
                result[key] = (strings[index - 1] ?? "").Trim();
            }
        }
    }
}
