#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Instalar','Diagnostico','Simular','Autoprueba','Activo','Iniciar','Detener','Desinstalar')]
    [string]$Modo = 'Diagnostico'
)
$ErrorActionPreference = 'Stop'
$nombre = 'CambioDeEquipo'
$carpeta = Join-Path $env:LOCALAPPDATA $nombre
$config = Join-Path $carpeta 'Configuracion.json'
$registro = Join-Path $carpeta 'Estado.log'
$programa = Join-Path $carpeta 'Cambio.ps1'
$monitor = Join-Path $PSScriptRoot 'MonitorDdc.ps1'
$archivos = 'Cambio.ps1','Logitech.cs','MonitorDdc.ps1','THIRD-PARTY-NOTICES.txt'
$inicio = [Environment]::GetFolderPath('Startup')
$enlace = Join-Path $inicio "$nombre.lnk"
$exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$argumentos = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "' + $programa + '" -Modo Activo'
$mutex = "Local\$nombre"
$senal = "Local\Detener$nombre"

function Test-EnEjecucion([string]$Id) {
    try {
        $m = [Threading.Mutex]::OpenExisting($Id)
        $m.Dispose()
        return $true
    } catch [Threading.WaitHandleCannotBeOpenedException] { return $false }
}

function Test-Compatibilidad {
    foreach ($otro in 'CambioLogiLG','RetornoLogiLG','Desk Switch - Logitech LG') {
        if ((Test-EnEjecucion "Local\$otro") -or (Test-Path -LiteralPath (Join-Path $inicio "$otro.lnk"))) {
            throw "Ya existe una automatización anterior ($otro). Desactívala antes de usar esta versión. No se ha modificado."
        }
    }
}

function Test-Rutas {
    # No sobrescribir una carpeta ajena ni seguir vínculos del usuario al desinstalar.
    foreach ($ruta in @($carpeta,$config,$registro,$enlace) + @($archivos | ForEach-Object { Join-Path $carpeta $_ })) {
        $item = Get-Item -LiteralPath $ruta -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Se encontró un vínculo inesperado en $ruta."
        }
        if ($item -and $item.PSIsContainer -and $ruta -ne $carpeta) { throw "Se esperaba un archivo en $ruta." }
    }
    if (Test-Path -LiteralPath $carpeta) {
        if (-not (Test-Path -LiteralPath $config) -or
            (Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).Producto -ne $nombre) {
            throw "La carpeta $carpeta no pertenece a esta instalación."
        }
    }
    if (Test-Path -LiteralPath $enlace) {
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut($enlace)
        if ($link.TargetPath -ne $exe -or -not $link.Arguments.Contains('"' + $programa + '"')) {
            throw "Otro programa usa el acceso de inicio $enlace."
        }
    }
}

function Read-Configuracion {
    if (-not (Test-Path -LiteralPath $config)) { throw 'Primero ejecuta Instalar.cmd.' }
    $c = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    if ($c.Producto -ne $nombre -or $c.Canal -notin 1,2 -or
        $c.Origen -notin (1..255) -or $c.Destino -notin (1..255) -or $c.Origen -eq $c.Destino -or
        $c.Monitor -isnot [string] -or $c.Monitor -notmatch '^[A-Z0-9]{7}-[A-F0-9]{32}$' -or $c.Equipo1 -eq $c.Equipo2) {
        throw 'Configuración no válida. Ejecuta Instalar.cmd para revisar los canales y las entradas.'
    }
    foreach ($n in $c.Equipo1,$c.Equipo2) {
        if ($n -isnot [string] -or $n -notmatch '^[^\x00-\x1f]{1,40}$') { throw 'Nombre de equipo no válido.' }
    }
    return $c
}

function Write-Registro([string]$Texto) {
    $linea = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date),$Texto
    if ((Get-Item -LiteralPath $registro -ErrorAction SilentlyContinue).Length -gt 65536) {
        Set-Content -LiteralPath $registro -Value $linea -Encoding UTF8
    } else {
        Add-Content -LiteralPath $registro -Value $linea -Encoding UTF8
    }
}

function Get-Teclado {
    $bolt = [CambioDeEquipo.Hid]::OpenBolt()
    try { $bolt.FindKeyboard() } finally { $bolt.Dispose() }
}

function Show-Pantallas($Lista) {
    if (-not $Lista.Count) { throw 'No hay monitores con lectura válida. Selecciona la entrada de esta computadora y activa DDC/CI en el monitor.' }
    for ($i=0; $i -lt $Lista.Count; $i++) {
        $m = $Lista[$i]
        Write-Host ("  {0}. {1}   Entrada activa {2}" -f ($i+1),$m.Description,$m.CurrentSource)
        if ($m.SourceCodes.Count) { Write-Host "     Códigos informados por el monitor  $($m.SourceCodes -join ', ')" }
    }
}

function Read-Opcion([string]$Texto, [string]$Defecto, [string]$Patron) {
    if ($Defecto) { $Texto += " [$Defecto]" }
    while ($true) {
        $dato = Read-Host $Texto
        if ($null -eq $dato) { throw 'Se canceló la configuración.' }
        $dato = $dato.Trim()
        if (-not $dato) { $dato = $Defecto }
        if ($dato -match $Patron) { return $dato }
        Write-Host 'Revisa la opción indicada.' -ForegroundColor Yellow
    }
}

function New-Configuracion {
    Write-Host 'Selecciona en el monitor la entrada de este equipo y despierta el teclado.'
    Write-Host 'Buscando el MX Mechanical en el receptor Bolt…'
    $t = Get-Teclado
    if ($t.Channel -notin 1,2) { throw 'Activa el canal 1 o 2 en el teclado y vuelve a instalar.' }
    $local = [int](Read-Opcion 'Canal de esta computadora (1 o 2)' $t.Channel '^[12]$')
    if ($local -ne $t.Channel) { throw "El teclado está en el canal $($t.Channel). Selecciona ese canal en esta computadora." }
    $otro = 3 - $local
    $n1 = Read-Opcion 'Nombre del equipo del canal 1' 'Equipo 1' '^[^\x00-\x1f]{1,40}$'
    $n2 = Read-Opcion 'Nombre del equipo del canal 2' 'Equipo 2' '^[^\x00-\x1f]{1,40}$'
    if ($n1 -eq $n2) { throw 'Elige dos nombres distintos para identificar los equipos.' }
    $lista = @(& $monitor -List)
    Show-Pantallas $lista
    $porDefecto = if ($lista.Count -eq 1) { '1' } else { '' }
    do {
        $seleccion = [int](Read-Opcion 'Número del monitor compartido' $porDefecto '^[1-9][0-9]?$')
    } until ($seleccion -le $lista.Count)
    $m = $lista[$seleccion-1]
    $sugerencia = ''
    if ($m.IsKnownLG -and $m.SuggestedTarget) {
        Write-Host 'Para este LG, HDMI 1 usa 3 y HDMI 2 usa 4. Confirma el cableado.'
        $sugerencia = [string]$m.SuggestedTarget
    } else {
        Write-Host "Comprueba el código decimal con Diagnostico.cmd en el equipo del canal $otro antes de continuar."
    }
    do {
        $destino = [int](Read-Opcion "Código decimal de la entrada del canal $otro" $sugerencia '^[1-9][0-9]{0,2}$')
        $valido = $destino -le 255 -and $destino -ne $m.CurrentSource -and
            (-not $m.IsKnownLG -or $destino -in 3,4) -and
            (-not $m.SourceCodes.Count -or $destino -in $m.SourceCodes)
        if (-not $valido) { Write-Host 'Elige otra entrada válida del monitor (1 a 255).' -ForegroundColor Yellow }
    } until ($valido)
    $null = & $monitor -MonitorId $m.Id -ExpectedSource $m.CurrentSource -SourceCode $destino -WhatIf
    [pscustomobject]@{
        Producto=$nombre; Canal=$local; Equipo1=$n1; Equipo2=$n2
        Monitor=$m.Id; Origen=[int]$m.CurrentSource; Destino=$destino
    }
}

function Show-Ruta($c) {
    $equipos = @('', $c.Equipo1, $c.Equipo2)
    $otro = 3 - $c.Canal
    Write-Host ("{0} (canal {1}, entrada {2}) → {3} (canal {4}, entrada {5})" -f
        $equipos[$c.Canal],$c.Canal,$c.Origen,$equipos[$otro],$otro,$c.Destino)
}

function Stop-Escucha {
    try {
        $parar = [Threading.EventWaitHandle]::OpenExisting($senal)
        try { $null = $parar.Set() } finally { $parar.Dispose() }
    } catch [Threading.WaitHandleCannotBeOpenedException] {
        if (-not (Test-EnEjecucion $mutex)) { 'La escucha ya estaba detenida.'; return }
        throw 'La escucha está iniciando. Vuelve a intentarlo en unos segundos.'
    }
    for ($i=0; $i -lt 80; $i++) {
        if (-not (Test-EnEjecucion $mutex)) { 'Escucha detenida.'; return }
        Start-Sleep -Milliseconds 250
    }
    throw 'No se confirmó la detención. Se conservan los archivos.'
}

function Start-Escucha {
    Test-Compatibilidad
    if (Test-EnEjecucion $mutex) { 'La escucha ya está activa.'; return }
    $null = Read-Configuracion
    $p = Start-Process -FilePath $exe -ArgumentList $argumentos -WindowStyle Hidden -WorkingDirectory $carpeta -PassThru
    for ($i=0; $i -lt 30; $i++) {
        if ($p.WaitForExit(500)) { throw "No fue posible iniciar. Consulta $registro." }
        $ultima = Get-Content -LiteralPath $registro -Tail 1 -ErrorAction SilentlyContinue
        if ($ultima -like "*Escucha lista. Proceso $($p.Id).") { 'Escucha activa.'; return }
    }
    if (Test-EnEjecucion $mutex) { "Escucha iniciada. Esperando el teclado en el canal local. Consulta $registro."; return }
    throw 'No se confirmó el inicio de la escucha.'
}

function Install-Cambio {
    Test-Compatibilidad
    Test-Rutas
    $c = New-Configuracion
    Show-Ruta $c
    if ((Read-Opcion '¿Activar ahora y al iniciar sesión? (S/N)' 'S' '^[sSnN]$') -ne 'S') { 'Sin cambios.'; return }
    if (Test-EnEjecucion $mutex) { Stop-Escucha }
    if (-not (Test-Path -LiteralPath $carpeta)) { $null = New-Item -Path $carpeta -ItemType Directory }
    $c | ConvertTo-Json | Set-Content -LiteralPath $config -Encoding UTF8
    if ($PSScriptRoot -ne $carpeta) {
        foreach ($archivo in $archivos) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $archivo) -Destination $carpeta -Force
        }
    }
    Start-Escucha
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($enlace)
    $link.TargetPath = $exe
    $link.Arguments = $argumentos
    $link.WorkingDirectory = $carpeta
    $link.WindowStyle = 7
    $link.Description = 'Input Relay · Cambio de monitor al pulsar Easy-Switch'
    $link.Save()
    "Instalación por usuario completada. Repite el proceso en la otra computadora con el canal $(3 - $c.Canal)."
}

function Uninstall-Cambio {
    Test-Rutas
    Stop-Escucha
    if (Test-Path -LiteralPath $enlace) { Remove-Item -LiteralPath $enlace }
    if (Test-Path -LiteralPath $carpeta) {
        foreach ($archivo in $archivos + @('Estado.log','Configuracion.json')) {
            $ruta = Join-Path $carpeta $archivo
            if (Test-Path -LiteralPath $ruta) { Remove-Item -LiteralPath $ruta }
        }
        if (-not (Get-ChildItem -LiteralPath $carpeta -Force)) { Remove-Item -LiteralPath $carpeta }
    }
    'Desinstalación completada. Se conservan Logi Options+ y tus emparejamientos.'
}

function Watch-Cambio {
    Test-Compatibilidad
    $c = Read-Configuracion
    $nuevo = $false
    $unico = [Threading.Mutex]::new($true,$mutex,[ref]$nuevo)
    if (-not $nuevo) { $unico.Dispose(); return }
    $parar = [Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::ManualReset,$senal)
    try {
        $ultimo = ''
        # Cargar el controlador en modo lectura antes de la primera pulsación.
        try { $null = & $monitor -List } catch { Write-Registro $_.Exception.GetBaseException().Message }
        while (-not $parar.WaitOne(0)) {
            $bolt = $null
            try {
                $bolt = [CambioDeEquipo.Hid]::OpenBolt()
                $t = $bolt.FindKeyboard()
                if ($t.Channel -ne $c.Canal) { throw "Se espera el teclado en el canal $($c.Canal)." }
                $ultimo = ''
                Write-Registro "Canal $($c.Canal). Escucha lista. Proceso $PID."
                while (-not $parar.WaitOne(0)) {
                    $evento = $bolt.Read(1500)
                    if ($parar.WaitOne(0)) { return }
                    if (-not [CambioDeEquipo.Hid]::IsSwitch($t,$c.Canal,$evento)) { continue }
                    $reloj = [Diagnostics.Stopwatch]::StartNew()
                    try {
                        $null = & $monitor -MonitorId $c.Monitor -ExpectedSource $c.Origen -SourceCode $c.Destino
                        Write-Registro "Orden DDC $($c.Origen) a $($c.Destino) en $($reloj.ElapsedMilliseconds) ms."
                    } catch {
                        Write-Registro "Fallo DDC. $($_.Exception.GetBaseException().Message)"
                    }
                }
            } catch {
                $detalle = $_.Exception.GetBaseException().Message
                if ($detalle -ne $ultimo) { Write-Registro $detalle; $ultimo = $detalle }
            } finally { if ($bolt) { $bolt.Dispose() } }
            $null = $parar.WaitOne(3000)
        }
    } finally {
        $parar.Dispose()
        $unico.ReleaseMutex()
        $unico.Dispose()
    }
}

function Test-Eventos {
    foreach ($local in 1,2) {
        $t = [CambioDeEquipo.Hid+Device]@{Slot=3;Index=9;Version=2;Channel=$local}
        $e = [byte[]]::new(20)
        $e[0]=17; $e[1]=3; $e[2]=9; $e[4]=$local-1; $e[5]=2-$local
        if (-not [CambioDeEquipo.Hid]::IsSwitch($t,$local,$e)) { throw 'Se omitió un cambio válido.' }
        foreach ($par in @(@(0,16),@(1,4),@(2,8),@(3,10),@(4,2),@(5,2),@(5,($local-1)))) {
            $otra = $e.Clone()
            $otra[$par[0]]=$par[1]
            if ([CambioDeEquipo.Hid]::IsSwitch($t,$local,$otra)) { throw 'Se aceptó un evento ajeno.' }
        }
        if ([CambioDeEquipo.Hid]::IsSwitch($t,$local,$null)) { throw 'Se aceptó una desconexión.' }
        $t.Version=1
        if ([CambioDeEquipo.Hid]::IsSwitch($t,$local,$e)) { throw 'Se aceptó firmware sin soporte.' }
    }
    'Simulación correcta de 1 a 2 y de 2 a 1. Ninguna orden de cambio enviada.'
}

try {
    if ($Modo -ne 'Activo') { Write-Host 'Input Relay · Easy-Switch para Windows' -ForegroundColor Cyan }
    if ($Modo -notin 'Detener','Desinstalar','Iniciar') {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'Logitech.cs')
    }
    switch ($Modo) {
        'Instalar' { Install-Cambio }
        'Desinstalar' { Uninstall-Cambio }
        'Iniciar' { Test-Rutas; Start-Escucha }
        'Detener' { Stop-Escucha }
        'Activo' { Watch-Cambio }
        'Autoprueba' { Test-Eventos }
        'Simular' {
            Test-Eventos
            if (Test-Path -LiteralPath $config) {
                $c = Read-Configuracion
                Show-Ruta $c
                $null = & $monitor -MonitorId $c.Monitor -ExpectedSource $c.Origen -SourceCode $c.Destino -WhatIf
            }
        }
        'Diagnostico' {
            try {
                $t = Get-Teclado
                "MX Mechanical en canal $($t.Channel), posición Bolt $($t.Slot), ChangeHost v$($t.Version)."
            } catch { Write-Warning $_.Exception.GetBaseException().Message }
            if (Test-Path -LiteralPath $config) {
                Show-Ruta (Read-Configuracion)
                if (Test-EnEjecucion $mutex) { 'Escucha activa en esta sesión.' } else { 'Escucha detenida.' }
                "Registro en $registro"
            }
            Show-Pantallas @(& $monitor -List)
        }
    }
} catch {
    $mensaje = $_.Exception.GetBaseException().Message
    if ($Modo -eq 'Activo') { Write-Registro $mensaje }
    else { Write-Host $mensaje -ForegroundColor Red }
    exit 1
}
