// Transporte HID adaptado de mxswitch. See THIRD-PARTY-NOTICES.txt.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using System.IO;
using System.Threading.Tasks;

namespace CambioDeEquipo {
    public sealed class Hid : IDisposable {
        private const int DIGCF_PRESENT = 0x02;
        private const int DIGCF_DEVICEINTERFACE = 0x10;
        private const uint GENERIC_READ = 0x80000000;
        private const uint GENERIC_WRITE = 0x40000000;
        private const uint FILE_SHARE_RW = 0x03;
        private const uint OPEN_EXISTING = 3;
        private const uint FILE_FLAG_OVERLAPPED = 0x40000000;
        private const int HIDP_STATUS_SUCCESS = 0x00110000;

        [StructLayout(LayoutKind.Sequential)]
        private struct GUID {
            public uint a;
            public ushort b, c;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8)]
            public byte[] d;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_DEVICE_INTERFACE_DATA {
            public int cbSize;
            public GUID guid;
            public int flags;
            public IntPtr reserved;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct SP_DEVICE_INTERFACE_DETAIL_DATA_W {
            public int cbSize;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 512)]
            public string DevicePath;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct HIDD_ATTRIBUTES {
            public int Size;
            public ushort Vid, Pid, Ver;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct HIDP_CAPS {
            public ushort Usage, UsagePage, InputLen, OutputLen, FeatureLen;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)]
            public ushort[] Reserved;
            public ushort LinkNodes, InBtn, InVal, InIdx, OutBtn, OutVal, OutIdx;
            public ushort FtBtn, FtVal, FtIdx;
        }

        [DllImport("hid.dll")]
        private static extern void HidD_GetHidGuid(ref GUID guid);

        [DllImport("hid.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool HidD_GetAttributes(SafeFileHandle handle, ref HIDD_ATTRIBUTES attributes);

        [DllImport("hid.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool HidD_GetPreparsedData(SafeFileHandle handle, out IntPtr preparsedData);

        [DllImport("hid.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool HidD_FreePreparsedData(IntPtr preparsedData);

        [DllImport("hid.dll")]
        private static extern int HidP_GetCaps(IntPtr preparsedData, ref HIDP_CAPS capabilities);



        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr SetupDiGetClassDevsW(
            ref GUID classGuid,
            IntPtr enumerator,
            IntPtr parent,
            int flags);

        [DllImport("setupapi.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiEnumDeviceInterfaces(
            IntPtr deviceInfoSet,
            IntPtr deviceInfoData,
            ref GUID interfaceClassGuid,
            int memberIndex,
            ref SP_DEVICE_INTERFACE_DATA interfaceData);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiGetDeviceInterfaceDetailW(
            IntPtr deviceInfoSet,
            ref SP_DEVICE_INTERFACE_DATA interfaceData,
            ref SP_DEVICE_INTERFACE_DETAIL_DATA_W detail,
            int detailSize,
            IntPtr requiredSize,
            IntPtr deviceInfoData);

        [DllImport("setupapi.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr deviceInfoSet);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(
            string path,
            uint access,
            uint share,
            IntPtr security,
            uint disposition,
            uint flags,
            IntPtr template);

        public sealed class Interface {
            public string Path { get; set; }
            public ushort UsagePage { get; set; }
            public ushort Usage { get; set; }
            public ushort ProductId { get; set; }
            public ushort InputLength { get; set; }
            public ushort OutputLength { get; set; }
        }

        public static List<Interface> Enumerate(ushort vendorId) {
            var result = new List<Interface>();
            var guid = new GUID();
            HidD_GetHidGuid(ref guid);
            IntPtr deviceSet = SetupDiGetClassDevsW(
                ref guid,
                IntPtr.Zero,
                IntPtr.Zero,
                DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
            try {
                var interfaceData = new SP_DEVICE_INTERFACE_DATA();
                interfaceData.cbSize = Marshal.SizeOf(interfaceData);
                for (int index = 0; SetupDiEnumDeviceInterfaces(
                        deviceSet,
                        IntPtr.Zero,
                        ref guid,
                        index,
                        ref interfaceData); index++) {
                    var detail = new SP_DEVICE_INTERFACE_DETAIL_DATA_W();
                    detail.cbSize = IntPtr.Size == 8 ? 8 : 6;
                    if (!SetupDiGetDeviceInterfaceDetailW(
                            deviceSet,
                            ref interfaceData,
                            ref detail,
                            Marshal.SizeOf(detail),
                            IntPtr.Zero,
                            IntPtr.Zero)) {
                        continue;
                    }
                    using (SafeFileHandle handle = CreateFileW(
                            detail.DevicePath,
                            0,
                            FILE_SHARE_RW,
                            IntPtr.Zero,
                            OPEN_EXISTING,
                            0,
                            IntPtr.Zero)) {
                        if (handle.IsInvalid) continue;
                        var attributes = new HIDD_ATTRIBUTES();
                        attributes.Size = Marshal.SizeOf(attributes);
                        if (!HidD_GetAttributes(handle, ref attributes) || attributes.Vid != vendorId) {
                            continue;
                        }
                        IntPtr preparsedData;
                        if (!HidD_GetPreparsedData(handle, out preparsedData)) continue;
                        var caps = new HIDP_CAPS();
                        int status = HidP_GetCaps(preparsedData, ref caps);
                        HidD_FreePreparsedData(preparsedData);
                        if (status != HIDP_STATUS_SUCCESS || caps.UsagePage < 0xFF00 || caps.OutputLen == 0) {
                            continue;
                        }
                        result.Add(new Interface {
                            Path = detail.DevicePath,
                            UsagePage = caps.UsagePage,
                            Usage = caps.Usage,
                            ProductId = attributes.Pid,
                            InputLength = caps.InputLen,
                            OutputLength = caps.OutputLen
                        });
                    }
                }
            } finally {
                SetupDiDestroyDeviceInfoList(deviceSet);
            }
            return result;
        }

        private FileStream stream;
        private readonly int inputLength;
        private readonly int outputLength;


        public Hid(Interface deviceInterface) {
            SafeFileHandle handle = CreateFileW(
                deviceInterface.Path,
                GENERIC_READ | GENERIC_WRITE,
                FILE_SHARE_RW,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_OVERLAPPED,
                IntPtr.Zero);
            if (handle.IsInvalid) {
                throw new IOException("No se puede abrir la interfaz Logitech.");
            }
            inputLength = deviceInterface.InputLength;
            outputLength = deviceInterface.OutputLength;
            stream = new FileStream(handle, FileAccess.ReadWrite, 1, true);
        }

        // Keep exactly one read pending after a timeout. Starting another one
        // would silently lose the next packet to the first, abandoned read.
        private Task<int> pending;
        private byte[] buffer;
        public byte[] Read(int timeout) {
            if (pending == null) {
                buffer = new byte[inputLength];
                pending = stream.ReadAsync(buffer, 0, inputLength);
            }
            if (!pending.Wait(timeout)) return null;
            int count = pending.Result;
            pending = null;
            if (count != inputLength) throw new IOException("Lectura incompleta de Logitech.");
            return buffer;
        }

        public void Dispose() {
            stream.Dispose();
        }

        private void Write(byte[] frame) {
            var buffer = new byte[outputLength];
            Array.Copy(frame, buffer, frame.Length);
            stream.Write(buffer, 0, outputLength);
            stream.Flush();
        }

        // Only the long HID++ collection on the Bolt receiver. This is not
        // a keyboard/mouse input collection and carries no typed characters.
        public static Hid OpenBolt() {
            var receivers = Enumerate(0x046D).FindAll(i =>
                i.ProductId == 0xC548 && i.UsagePage == 0xFF00 && i.Usage == 2 &&
                i.InputLength == 20 && i.OutputLength == 20);
            if (receivers.Count != 1)
                throw new IOException("Conecta exactamente un receptor Logi Bolt C548 en este equipo.");
            return new Hid(receivers[0]);
        }

        private byte requestId = 4;
        private byte[] Query(byte slot, byte feature, byte function, byte a, byte b) {
            for (int attempt = 0; attempt < 3; ++attempt) {
                // Ignore traffic from Options+ and late replies to our previous request.
                requestId = (byte)(requestId == 7 ? 4 : requestId + 1);
                byte tag = (byte)((function << 4) | requestId);
                Write(new byte[] {0x11, slot, feature, tag, a, b});
                var watch = System.Diagnostics.Stopwatch.StartNew();
                while (watch.ElapsedMilliseconds < 420) {
                    byte[] r = Read(Math.Max(1, 420 - (int)watch.ElapsedMilliseconds));
                    if (r == null) break;
                    if (r[0] == 0x11 && r[1] == slot && r[2] == feature && r[3] == tag) return r;
                }
            }
            throw new TimeoutException("El dispositivo Logitech no responde.");
        }

        public sealed class Device {
            public byte Slot, Index, Version;
            public int Channel;
        }

        // Validate the model at the actual receiver slot, then resolve the
        // feature index dynamically. Options+ caches can contain stale slots.
        private Device Identify(byte slot) {
            byte id = Query(slot, 0, 0, 0, 3)[4];
            if (id == 0) throw new IOException("Sin identificacion del dispositivo.");
            byte[] result = Query(slot, id, 0, 0, 0);
            if ((result[11] << 8 | result[12]) != 0xB366)
                throw new IOException("El modelo de dispositivo no coincide.");
            byte[] feature = Query(slot, 0, 0, 0x18, 0x14);
            if (feature[4] == 0) throw new IOException("Easy-Switch no disponible.");
            byte[] host = Query(slot, feature[4], 0, 0, 0);
            if (host[4] != 3 || host[5] >= 3) throw new IOException("Canal Logitech no valido.");
            return new Device { Slot = slot, Index = feature[4], Version = feature[6], Channel = host[5] + 1 };
        }

        // Los números de posición del receptor son independientes en cada equipo.
        public Device FindKeyboard() {
            for (byte slot = 1; slot <= 6; ++slot) {
                Device keyboard;
                try { keyboard = Identify(slot); }
                catch (TimeoutException) { continue; }
                catch (IOException) { continue; }
                if (keyboard.Version < 2)
                    throw new IOException("Actualiza el firmware del MX Mechanical en Logi Options+ para obtener ChangeHost v2.");
                return keyboard;
            }
            throw new IOException("No se encontró un MX Mechanical B366 activo. Despiértalo en el canal local y revisa el receptor Bolt.");
        }

        // Evento 0 de ChangeHost. Los dos canales vienen numerados desde cero.
        public static bool IsSwitch(Device keyboard, int local, byte[] packet) {
            return (local == 1 || local == 2) && keyboard != null &&
                keyboard.Version >= 2 && keyboard.Index != 0 && keyboard.Channel == local &&
                keyboard.Slot >= 1 && keyboard.Slot <= 6 && packet != null &&
                packet.Length == 20 && packet[0] == 0x11 && packet[1] == keyboard.Slot &&
                packet[2] == keyboard.Index && packet[3] == 0 &&
                packet[4] == local - 1 && packet[5] == 2 - local;
        }
    }
}
