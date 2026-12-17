if ('CambioCompartido.MonitorDdc' -as [type]) { throw 'Ejecuta esta prueba en una sesión de PowerShell nueva.' }
# Standalone simulation. No native monitor or registry calls are compiled into the stub.
$ErrorActionPreference='Stop'
$file=Join-Path $PSScriptRoot '..\MonitorDdc.ps1'
$text=Get-Content -LiteralPath $file -Raw
$start=$text.IndexOf('        [StructLayout')
$end=$text.IndexOf('        public sealed class Panel')
$definitions=@'
        public static int[] Active = {1,2,3};
        public static int[] Current = {0,3,15,0};
        public static int Writes;
        public static int LastPanel;
        public static int LastTarget;
        public static bool SimulateIdentityChange;
        public static bool FalseDuplicate;
        public static bool Clone;
        public static int Freed;
        private static List<IntPtr> LogicalMonitors() {
            var list = new List<IntPtr>();
            foreach (int i in Active) list.Add(new IntPtr(i));
            return list;
        }
        struct PHYSICAL_MONITOR { public IntPtr hPhysicalMonitor; }
        private enum MC_VCP_CODE_TYPE { SetParameter }
        private static bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr logical, out uint count) {
            count = Clone ? 2U : 1U;
            return true;
        }
        private static bool GetPhysicalMonitorsFromHMONITOR(IntPtr logical, uint count, PHYSICAL_MONITOR[] group) {
            group[0].hPhysicalMonitor=logical;
            return true;
        }
        private static bool DestroyPhysicalMonitors(uint count, PHYSICAL_MONITOR[] data) { Freed++; return true; }
        private static bool GetVCPFeatureAndVCPFeatureReply(IntPtr handle, byte code, out MC_VCP_CODE_TYPE type, out uint current, out uint maximum) {
            if (code!=0x60) throw new Exception("VCP");
            current=(uint)Current[(int)handle];
            type=MC_VCP_CODE_TYPE.SetParameter;
            maximum=3;
            return current>0;
        }
        private static bool SetVCPFeature(IntPtr handle, byte code,uint target) {
            if (code!=0x60) throw new Exception("VCP");
            Writes++;
            LastPanel=(int)handle;
            LastTarget=(int)target;
            return true;
        }
        private static bool GetCapabilitiesStringLength(IntPtr handle,out uint length) { length=128;return true; }
        private static bool CapabilitiesRequestAndCapabilitiesReply(IntPtr handle,StringBuilder caps,uint length) {
            caps.Append((int)handle==1 ? "(vcp(4F5260(01 03 04)626C))" : "(vcp(60(0f 11 12 11)))");
            return true;
        }
        private static Panel Describe(IntPtr logical) {
            int number=(int)logical;
            string id = "Test"+(FalseDuplicate ? 1 : number);
            if (SimulateIdentityChange && number==1) {
                SimulateIdentityChange=false;
                id="Changed";
            }
            return new Panel { Model = number==1 ? "GSM59F1" : "SIM1234", Logical=logical, Id=id, Description="Display "+number };
        }
'@ + "`n"
$stub=$text.Substring(0,$start)+$definitions+$text.Substring($end)
$stub=$stub.Substring(0,$stub.IndexOf('        // DISPLAYn'))+$stub.Substring($stub.IndexOf('        // Parse both'))
if ($stub.Contains('DllImport') -or $stub.Contains('Registry.GetValue') -or $stub.Contains('extern ')) { throw 'El aislamiento de la prueba fallo.' }
$script=[scriptblock]::Create($stub)
function Assert-Fails([scriptblock]$Action) {
    try { & $Action } catch { return }
    throw "Action should have failed: $Action"
}
$results=@(& $script -List)
if ($results.Count -ne 2 -or $results[0].CurrentSource -ne 3 -or $results[0].SuggestedTarget -ne 4 -or !$results[0].IsKnownLG) { throw 'Fallo de detección del LG o de filtrado DDC.' }
if ($results[1].IsKnownLG -or $null -ne $results[1].SuggestedTarget -or ($results[1].SourceCodes -join ',') -ne '15,17,18') { throw 'Other monitor' }
$api=[CambioCompartido.MonitorDdc]
if (($api::ParseSources('4F5260(010304)') -join ',') -ne '1,3,4') { throw 'Compact MCCS' }
if ($api::ParseSources('60(123)').Length -ne 0) { throw 'Malformed MCCS' }
if ($api::ParseSources('vcp(10 12 60 62)').Length -ne 0) { throw 'Missing list' }
& $script -MonitorId Test1 -ExpectedSource 3 -SourceCode 4 -WhatIf
& $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 17 -WhatIf
Assert-Fails { & $script -MonitorId Test3 -ExpectedSource 3 -SourceCode 4 }
Assert-Fails { & $script -MonitorId Test1 -ExpectedSource 4 -SourceCode 3 }
Assert-Fails { & $script -MonitorId Test1 -ExpectedSource 3 -SourceCode 1 }
Assert-Fails { & $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 15 }
Assert-Fails { & $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 255 }
Assert-Fails { & $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 256 }
Assert-Fails { & $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 0 }
Assert-Fails { & $script -MonitorId Test0 -ExpectedSource 3 -SourceCode 4 }
$api::FalseDuplicate=$true
Assert-Fails { & $script -MonitorId Test1 -ExpectedSource 3 -SourceCode 4 }
$api::FalseDuplicate=$false
$api::Clone=$true
Assert-Fails { & $script -MonitorId Test1 -ExpectedSource 3 -SourceCode 4 }
$api::Clone=$false
$api::SimulateIdentityChange=$true
Assert-Fails { & $script -MonitorId Test1 -ExpectedSource 3 -SourceCode 4 }
if ($api::Writes -ne 0) {throw 'Unexpected write'}
$api::Active=[int[]]@(2,1)
$null = & $script -MonitorId Test2 -ExpectedSource 15 -SourceCode 17
if ($api::Writes -ne 1 -or $api::LastPanel -ne 2 -or $api::LastTarget -ne 17) { throw 'Wrong panel' }
$api::Current[1]=4
$null = & $script -MonitorId Test1 -ExpectedSource 4 -SourceCode 3
if ($api::Writes -ne 2 -or $api::LastPanel -ne 1 -or $api::LastTarget -ne 3) { throw 'Wrong direction' }
if ($api::Freed -lt 10) { throw 'Handle cleanup' }
'Pruebas correctas de selección, validación y regreso con monitores simulados. Sin acceso al hardware.'


