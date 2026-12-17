<#
.SYNOPSIS
    Lista las pantallas con selector DDC/CI 0x60 o selecciona una entrada concreta.
.EXAMPLE
    .\MonitorDdc.ps1 -List
    .\MonitorDdc.ps1 -MonitorId $id -ExpectedSource 3 -SourceCode 4 -WhatIf
#>
[CmdletBinding(DefaultParameterSetName = 'List', SupportsShouldProcess)]
param(
    [Parameter(ParameterSetName = 'List')]
    [switch]$List,
    [Parameter(Mandatory,ParameterSetName = 'Set')]
    [ValidateNotNullOrEmpty()]
    [string]$MonitorId,
    [Parameter(Mandatory,ParameterSetName = 'Set')]
    [ValidateRange(1,255)]
    [int]$ExpectedSource,
    [Parameter(Mandatory,ParameterSetName = 'Set')]
    [ValidateRange(1,255)]
    [int]$SourceCode
)
$ErrorActionPreference = 'Stop'

if (-not ('CambioCompartido.MonitorDdc' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace CambioCompartido {
    public static class MonitorDdc {
        private const byte InputSourceVcpCode = 0x60;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct MonitorInfo {
            public int size;
            public int left, top, right, bottom, workLeft, workTop, workRight, workBottom, flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DisplayDevice {
            public int size;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string description;
            public int flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string key;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplayDevices(string device, int index, ref DisplayDevice info, int flags);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PHYSICAL_MONITOR {
            public IntPtr hPhysicalMonitor;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string szPhysicalMonitorDescription;
        }

        private enum MC_VCP_CODE_TYPE {
            Momentary,
            SetParameter
        }

        private delegate bool MonitorEnumProc(
            IntPtr hMonitor,
            IntPtr hdcMonitor,
            IntPtr lprcMonitor,
            IntPtr dwData);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool EnumDisplayMonitors(
            IntPtr hdc,
            IntPtr clip,
            MonitorEnumProc callback,
            IntPtr data);

        [DllImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            out uint numberOfPhysicalMonitors);

        [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            uint physicalMonitorArraySize,
            [Out] PHYSICAL_MONITOR[] physicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DestroyPhysicalMonitors(
            uint physicalMonitorArraySize,
            PHYSICAL_MONITOR[] physicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetVCPFeatureAndVCPFeatureReply(
            IntPtr physicalMonitor,
            byte vcpCode,
            out MC_VCP_CODE_TYPE codeType,
            out uint currentValue,
            out uint maximumValue);

        [DllImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetVCPFeature(
            IntPtr physicalMonitor,
            byte vcpCode,
            uint newValue);

        private static List<IntPtr> LogicalMonitors() {
            var handles = new List<IntPtr>();
            MonitorEnumProc callback = delegate(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data) {
                handles.Add(monitor);
                return true;
            };
            if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero)) {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "No se pudieron enumerar las pantallas.");
            }
            return handles;
        }

        [DllImport("dxva2.dll")]
        private static extern bool GetCapabilitiesStringLength(IntPtr monitor, out uint length);

        [DllImport("dxva2.dll", CharSet = CharSet.Ansi)]
        private static extern bool CapabilitiesRequestAndCapabilitiesReply(
            IntPtr monitor, StringBuilder text, uint length);

        public sealed class Panel {
            internal IntPtr Logical;
            internal string Model;
            public string Id { get; internal set; }
            public string Description { get; internal set; }
            public int CurrentSource { get; internal set; }
            public int[] SourceCodes { get; internal set; }
            public bool IsKnownLG { get; internal set; }
            public int? SuggestedTarget { get; internal set; }
        }

        // DISPLAYn can change after sleep. Bind to the local plug-and-play path
        // and a fingerprint of the EDID base block, not the display number.
        private static Panel Describe(IntPtr logical) {
            var info = new MonitorInfo { size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (!GetMonitorInfo(logical, ref info)) return null;
            var display = new DisplayDevice { size = Marshal.SizeOf(typeof(DisplayDevice)) };
            const int EDD_GET_DEVICE_INTERFACE_NAME = 1;
            if (!EnumDisplayDevices(info.name, 0, ref display, EDD_GET_DEVICE_INTERFACE_NAME)) return null;
            string path = display.id.ToUpperInvariant();
            if (EnumDisplayDevices(info.name, 1, ref display, EDD_GET_DEVICE_INTERFACE_NAME)) return null;
            string[] parts = path.Split('#');
            if (parts.Length != 4 || parts[0] != @"\\?\DISPLAY" ||
                !Regex.IsMatch(parts[1], @"^[A-Z0-9]{7}$") ||
                !Regex.IsMatch(parts[2], @"^[A-Z0-9&_.-]+$")) return null;
            string model = parts[1];
            string key = @"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\DISPLAY\" +
                model + "\\" + parts[2] + @"\Device Parameters";
            byte[] edid = Registry.GetValue(key, "EDID", null) as byte[];
            string name = model;
            string identity = path;
            if (edid != null && edid.Length >= 128) {
                identity += BitConverter.ToString(edid, 0, 128);
                for (int n = 54; n <= 108; n += 18) {
                    if (edid[n] != 0 || edid[n+1] != 0 || edid[n+2] != 0 || edid[n+3] != 0xFC) continue;
                    string label = Regex.Replace(Encoding.ASCII.GetString(edid, n+5, 13), @"[^ -~]", "").Trim();
                    if (label.Length > 0) name = label + " (" + model + ")";
                    break;
                }
            }
            using (var hash = SHA256.Create()) {
                var fingerprint = hash.ComputeHash(Encoding.UTF8.GetBytes(identity));
                return new Panel {
                    Logical = logical, Model = model,
                    Id = model + "-" + BitConverter.ToString(fingerprint, 0, 16).Replace("-", ""),
                    Description = name + " / " + info.name.Substring(info.name.LastIndexOf('\\')+1)
                };
            }
        }

        // Parse both 60(0F 11 12) and compact MCCS lists such as 4F5260(010304).
        public static int[] ParseSources(string capabilities) {
            var match = Regex.Match(capabilities, @"60\s*\(([0-9a-fA-F\s]+)\)");
            string hex = Regex.Replace(match.Groups[1].Value, @"\s", "");
            if (hex.Length % 2 != 0) return new int[0];
            var codes = new List<int>();
            for (int i = 0; i < hex.Length; i += 2) {
                int code = Convert.ToInt32(hex.Substring(i, 2), 16);
                if (code > 0 && !codes.Contains(code)) codes.Add(code);
            }
            return codes.ToArray();
        }

        // Reading capabilities can take seconds. Cache only successful replies,
        // never the active input or an open physical monitor handle.
        private static readonly Dictionary<string,int[]> cache = new Dictionary<string,int[]>();
        private static int[] Sources(IntPtr handle, string id) {
            int[] known;
            if (cache.TryGetValue(id, out known)) return (int[])known.Clone();
            uint length;
            if (!GetCapabilitiesStringLength(handle, out length) || length == 0 || length > 65536)
                return new int[0];
            var caps = new StringBuilder((int)length);
            if (!CapabilitiesRequestAndCapabilitiesReply(handle, caps, length)) return new int[0];
            known = ParseSources(caps.ToString());
            cache[id] = known;
            return (int[])known.Clone();
        }

        private static List<Panel> Panels() {
            var panels = new List<Panel>();
            foreach (IntPtr logical in LogicalMonitors()) {
                Panel panel = Describe(logical);
                if (panel == null) continue;
                if (panels.Exists(p => p.Id == panel.Id))
                    throw new InvalidOperationException("Dos pantallas comparten identificador. Desconecta una y vuelve a comprobar.");
                panels.Add(panel);
            }
            return panels;
        }

        public static void ValidateTarget(int current, int expected, int target, int[] codes) {
            if (expected < 1 || expected > 255 || target < 1 || target > 255 || expected == target)
                throw new ArgumentException("Usa códigos de entrada distintos entre 1 y 255.");
            if (current != expected)
                throw new InvalidOperationException("Entrada actual " + current + ", se esperaba " + expected + ". Se conserva la entrada.");
            if (codes.Length > 0 && Array.IndexOf(codes, target) < 0)
                throw new ArgumentException("El monitor no anuncia la entrada de destino " + target + ".");
        }

        private static bool Access(Panel panel, int expected, int target, bool write) {
            uint count;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(panel.Logical, out count) || count != 1) return false;
            var group = new PHYSICAL_MONITOR[1];
            if (!GetPhysicalMonitorsFromHMONITOR(panel.Logical, 1, group)) return false;
            try {
                IntPtr handle = group[0].hPhysicalMonitor;
                uint current, maximum;
                MC_VCP_CODE_TYPE type;
                if (!GetVCPFeatureAndVCPFeatureReply(handle, InputSourceVcpCode, out type, out current, out maximum)
                    || current == 0 || current > 255) return false;
                panel.CurrentSource = (int)current;
                panel.SourceCodes = Sources(handle, panel.Id);
                panel.IsKnownLG = panel.Model == "GSM59F1" && (current == 3 || current == 4) &&
                    (panel.SourceCodes.Length == 0 ||
                     (Array.IndexOf(panel.SourceCodes, 3) >= 0 && Array.IndexOf(panel.SourceCodes, 4) >= 0));
                if (panel.IsKnownLG) {
                    if (panel.SourceCodes.Length == 0) panel.SourceCodes = new int[] {3, 4};
                    panel.SuggestedTarget = current == 3 ? 4 : 3;
                }
                if (target == 0 && !write) return true;
                if (panel.IsKnownLG && target != 3 && target != 4)
                    throw new ArgumentException("Para este LG selecciona HDMI 1 (3) o HDMI 2 (4).");
                ValidateTarget(panel.CurrentSource, expected, target, panel.SourceCodes);
                if (write) {
                    Panel check = Describe(panel.Logical);
                    if (check == null || check.Id != panel.Id)
                        throw new InvalidOperationException("Se modificó la conexión de la pantalla.");
                    if (!SetVCPFeature(handle, InputSourceVcpCode, (uint)target))
                        throw new Win32Exception(Marshal.GetLastWin32Error(), "El monitor rechazó la orden DDC/CI.");
                }
                return true;
            } finally { DestroyPhysicalMonitors(1, group); }
        }

        public static List<Panel> List() {
            return Panels().FindAll(panel => Access(panel, 0, 0, false));
        }

        public static void Select(string id, int expected, int target, bool write) {
            Panel panel = Panels().Find(p => p.Id == id);
            if (panel == null || !Access(panel, expected, target, write))
                throw new InvalidOperationException("El monitor elegido no está disponible o no responde a DDC/CI.");
        }
    }
}
'@
}
if ($PSCmdlet.ParameterSetName -eq 'List') {
    [CambioCompartido.MonitorDdc]::List()
    return
}
$write = $PSCmdlet.ShouldProcess($MonitorId, "Seleccionar la entrada $SourceCode desde $ExpectedSource")
[CambioCompartido.MonitorDdc]::Select($MonitorId,$ExpectedSource,$SourceCode,$write)
if ($write) { "Orden de entrada enviada al monitor de $ExpectedSource a $SourceCode." }

