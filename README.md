# Input Relay

**Cambia de computadora con un botón del MX Mechanical.** Pulsa **Easy-Switch 2** para pasar el teclado, el mouse y la imagen al segundo equipo. Pulsa **1** para volver. F1 y F2 quedan libres.

**[Descargar Input Relay v1.0.0 para Windows (.zip)](https://github.com/Gdays/input-relay/releases/download/v1.0.0/Input-Relay-Windows.zip)** · [SHA-256](https://github.com/Gdays/input-relay/releases/download/v1.0.0/Input-Relay-Windows.zip.sha256) · [Notas de la versión](https://github.com/Gdays/input-relay/releases/tag/v1.0.0)

Instala Input Relay en **ambos equipos Windows**. Al pulsar el botón, el equipo que dejas le indica al monitor que cambie de entrada por el cable de video aún activo. [Logi Options+](https://www.logitech.com/es-mx/software/logi-options-plus) se encarga del mouse.

## Compatibilidad

- **Dos equipos con Windows 10 o posterior y Windows PowerShell 5.1**, conectados a entradas distintas del mismo monitor. Activa **DDC/CI** en el menú del monitor. Debe permitir leer y cambiar la entrada mediante VCP `0x60`.
- **MX Mechanical de tamaño completo** (`B366`) en los canales 1 y 2, con un único receptor Logi Bolt (`C548`) por equipo. Input Relay requiere que `Diagnostico.cmd` detecte HID++ ChangeHost v2 o superior.
- **MX Master 4** emparejado con los mismos equipos y canales. Mantén Logi Options+ actualizado y en ejecución en ambos. [Logitech documenta Easy-Switch mejorado con el firmware 71.3.21 del teclado y Options+ 2.5](https://support.logi.com/hc/en-us/articles/12143361585815-MX-Mechanical-Firmware-Release-Notes).

**Alcance de las pruebas.** El cambio físico de ida y vuelta funcionó con estos dispositivos, un LG UltraWide `GSM59F1` y dos instalaciones anteriores configuradas para esos equipos. Con el paquete público v1.0.0 se comprobó el diagnóstico del hardware real. La instalación, el arranque, la pausa, la desinstalación y los cambios en ambos sentidos se probaron con dispositivos simulados. Queda pendiente repetir el recorrido físico completo con este instalador.

## Prepara los dos equipos

1. Desactiva cualquier automatización anterior que use los mismos botones. Para activar [Easy-Switch mejorado](https://support.logi.com/hc/es-mx/articles/38848802088855-What-is-Enhanced-Easy-Switch-in-Logi-Options-and-how-do-I-set-it-up), abre **MX Mechanical → Easy-Switch → Configurar** en Options+ en uno de los equipos. Marca el mouse en **Vincular dispositivos compatibles**. Si Logitech solicita actualizar el teclado, completa primero su asistente.
2. Descarga `Input-Relay-Windows.zip`. En la carpeta de descarga, abre PowerShell y ejecuta el siguiente comando. Compara el resultado con el [SHA-256 publicado](https://github.com/Gdays/input-relay/releases/download/v1.0.0/Input-Relay-Windows.zip.sha256). Si difieren, descarta ese archivo.

   ```powershell
   Get-FileHash -Algorithm SHA256 -LiteralPath .\Input-Relay-Windows.zip
   ```

3. Extrae el ZIP completo en ambos equipos. Si Windows bloquea los scripts, comprueba el origen y el hash del ZIP. Solo si confías en él, abre sus **Propiedades**, selecciona **Desbloquear** si aparece y vuelve a extraerlo. Conserva la carpeta para los controles y la [guía sin conexión](LEEME.md).

## Identifica las entradas

Usa el control del monitor para mostrar el primer equipo, selecciona su canal en el teclado y abre **`Diagnostico.cmd`**. Anota el código decimal de entrada activa. Repite en el segundo equipo.

### Ejemplo comprobado en el LG UltraWide `GSM59F1`

| Equipo que estás configurando | Canal local | Entrada visible | Código local | Código de destino |
| --- | --- | --- | --- | --- |
| Laptop | 1 | HDMI 1 | 3 | 4 |
| PC | 2 | HDMI 2 | 4 | 3 |

**El destino de cada equipo es el código local del otro.** Usa los valores de tu monitor. Si falta una lectura o las dos coinciden, comprueba DDC/CI y el cableado antes de continuar.

## Instala y prueba

1. En **cada equipo**, con su imagen visible y el teclado en su canal, haz doble clic en **`Instalar.cmd`**. Confirma el canal local, acepta o cambia los nombres, elige el monitor y revisa el código de destino. Comprueba el resumen antes de aceptar el inicio automático.
2. Ejecuta **`Simular.cmd`** en cada equipo con su entrada activa. Valida la orden sin enviarla. Antes de instalar, solo prueba la lógica de ambos sentidos.
3. Deja ambos equipos despiertos y con sesión iniciada. Desde el 1, mueve el mouse y pulsa brevemente **Easy-Switch 2**. Verifica la imagen y el puntero. Espera unos segundos, pulsa **1** y comprueba el regreso. Mantener pulsado un botón puede iniciar el emparejamiento.

## Si algo falla

| Síntoma | Qué revisar |
| --- | --- |
| Se pierde la imagen | Recupera la entrada con el control del monitor. Revisa el código de destino y prueba un cable directo si usas un adaptador. |
| Solo funciona en un sentido | Ejecuta `Diagnostico.cmd` en el equipo de salida. Para 2 → 1, revisa el equipo 2. Vuelve a ejecutar `Instalar.cmd` para reconfigurarlo o si cambiaste el cable a otro puerto. |
| Falta el teclado | Despiértalo en el canal local. Verifica el firmware y el receptor. La detección del teclado requiere Bolt, incluso si el mouse usa Bluetooth. |
| El mouse se queda atrás | Recupera el canal con su botón inferior. Despiértalo y revisa el vínculo y los canales en Options+. |
| El monitor no aparece | Comprueba la entrada activa y DDC/CI. Si estás duplicando pantallas, prueba **Windows + P → Extender**. Input Relay descarta las pantallas que no puede identificar de forma individual. |

## Pausar o quitar

En cada equipo, `Detener.cmd` detiene la ejecución actual e `Iniciar.cmd` la reanuda. La pausa dura hasta el siguiente inicio de sesión. **`Desinstalar.cmd`** retira el programa, la configuración, el registro y el inicio automático de esa cuenta. El vínculo del mouse se administra por separado desde Logi Options+.

## Cómo funciona

```text
Pulsación breve de Easy-Switch en el teclado
├─ Logi Options+ → cambia el MX Master 4 vinculado
└─ Receptor Bolt del equipo de salida → aviso HID++ ChangeHost
   └─ Filtro de canal local → solo 1 a 2 o 2 a 1
      └─ Verificación del monitor y su entrada activa
         └─ Orden DDC/CI al monitor → entrada del otro equipo
```

Una desconexión por sí sola no activa el cambio. El canal 3, los teclados Mini y los receptores Unifying quedan fuera del alcance. Otros monitores pueden rechazar el cambio aunque informen la entrada correcta.

### Datos locales

El acceso `CambioDeEquipo.lnk` de la carpeta Inicio de Windows abre el programa al iniciar sesión. Input Relay funciona sin red, no registra lo que escribes y guarda sus archivos en `%LOCALAPPDATA%\CambioDeEquipo`. Logi Options+ es una aplicación independiente.

| Archivo | Contenido |
| --- | --- |
| `Configuracion.json` | Producto, canal local, nombres elegidos, identificador del monitor y códigos de origen y destino. |
| `Estado.log` | Fecha y hora, canal, número de proceso, órdenes de entrada, duración y errores. El registro se reinicia al superar 64 KiB. |

### Diagnóstico y pruebas

`Diagnostico.cmd` consulta el teclado y las entradas sin cambiarlas. Tras instalar, muestra también la configuración y si el programa está activo. Una orden registrada confirma el envío. Verifica la imagen en el monitor.

Desde la carpeta extraída, el primer comando de PowerShell prueba el filtro de eventos y el segundo usa pantallas simuladas. Ninguno abre el receptor ni el monitor.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Cambio.ps1 -Modo Autoprueba
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Pruebas\Monitor.ps1
```

### Créditos

Parte de la comunicación con el receptor en [Logitech.cs](Logitech.cs) se adaptó de [mxswitch](https://github.com/marcocosta97/mxswitch), de Marco Costa. La licencia MIT de esas partes se incluye en [los avisos de terceros](THIRD-PARTY-NOTICES.txt).
