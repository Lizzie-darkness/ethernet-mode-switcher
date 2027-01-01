# Migrar a otra laptop con Windows 11

Usa el ZIP `EthernetModeSwitcher-2.2.3-Windows11.zip` de la publicación. El EXE funciona solo para conmutar. Los scripts de recuperación y las skills vienen en el ZIP. El ejecutable y los scripts están sin firma.

## 1. Preparar y comprobar

Descarga también el archivo `.zip.sha256` junto al ZIP. Desde esa carpeta ejecuta lo siguiente en Windows PowerShell.

```powershell
$zip = 'EthernetModeSwitcher-2.2.3-Windows11.zip'
if ((Get-FileHash $zip).Hash -ne ((Get-Content "$zip.sha256" -Raw) -split ' ')[0]) { throw 'Hash incorrecto' }
Expand-Archive -LiteralPath $zip -DestinationPath . -ErrorAction Stop
Set-Location ([IO.Path]::GetFileNameWithoutExtension($zip))
```

Para comprobar el contenido extraído sin tocar la conexión puedes ejecutar `powershell.exe -NoProfile -File .\tests\Offline.ps1`. Si la política local bloquea la ejecución, revisa la procedencia y la firma de los archivos en Propiedades antes de desbloquearlos.

Conecta la laptop al Wi‑Fi que recibirá Internet. Guarda la red para todos los usuarios con el nombre del perfil igual al SSID. Usa IPv4 por DHCP. Deja activo un solo Wi‑Fi. Conecta el Ethernet dedicado al AP en modo puente, con DHCP del AP apagado y sin otro enlace al router. Evita conectar simultáneamente las dos laptops al mismo AP con ICS activo. Mantén la laptop despierta.

Desde la carpeta extraída abre **Windows PowerShell de 64 bits** como administrador. Comprueba el hash del ZIP contra el de la publicación, después el del ejecutable y los adaptadores.

```powershell
if ((Get-FileHash .\EthernetModeSwitcher.exe).Hash -ne ((Get-Content .\SHA256SUMS.txt -Raw) -split ' ')[0]) { throw 'Hash incorrecto' }
$engine = '.\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1'
$monitor = '.\skill\maintain-ethernet-sharing\scripts\Recovery.ps1'
Get-NetAdapter -Physical | Format-Table Name,Status,LinkSpeed
& $engine -Action Status
& $monitor -Action Inspect
```

Espera `Online`. Si Windows bloquea los scripts descargados, revisa el origen y el contenido antes de desbloquear los archivos de esta versión. Si Windows restringe la lectura del SSID, revisa los permisos de ubicación. Si hay varios puertos físicos, usa los scripts con nombres exactos en cada paso, por ejemplo `& $engine -Action Status -SourceAdapter 'Wi-Fi 2' -TargetAdapter 'Ethernet 3'`. La app requiere una pareja inequívoca. Los controladores deben identificar los medios físicos como Wi-Fi (1 o 9) y Ethernet (14).

## 2. Compartir y comprobar

Abre `EthernetModeSwitcher.exe`. Si ya indica Compartiendo, pasa a la comprobación. Si indica Recibiendo, pulsa Compartir y confirma. El cambio reemplaza la configuración IPv4 del cable y puede interrumpir el acceso remoto. Si aparece una configuración personalizada, revisa primero IP fija, VPN, otras parejas ICS y conflictos con 192.168.137.0/24.

Si hay varios adaptadores usa la misma pareja en todos los comandos. Por ejemplo, define `$pair = @{SourceAdapter='Wi-Fi 2'; TargetAdapter='Ethernet 3'}` con los nombres de esa PC y usa `& $engine -Action Share @pair -Apply` solo después de revisar el destino. En los demás pasos agrega `@pair` a Inspect, Verify e Install.

```powershell
& $engine -Action Verify
& $monitor -Action Inspect
```

Comprueba modo `Share`, éxito global y todas las pruebas. En un teléfono con los datos móviles apagados, conéctate al AP y abre una página nueva. Espera IP 192.168.137.x y puerta de enlace 192.168.137.1. Si la laptop navega y el teléfono falla, revisa el AP, el cable, DHCP y DNS del cliente.

## 3. Activar la recuperación automática

En la consola anterior espera que la prueba del Wi‑Fi indique `Online` y que, tras activar Compartir, aparezca `ICS ready`. Usa el perfil guardado para todos los usuarios. La tarea de SYSTEM debe poder consultarlo aunque nadie haya iniciado sesión. Si la PC tiene varias interfaces, pasa los nombres exactos también al instalar. En una instalación nueva ejecuta lo siguiente.

```powershell
& $monitor -Action Install -Apply
Start-Sleep -Seconds 25
& $monitor -Action Status | ConvertTo-Json -Depth 4
```

Comprueba que el estado sea `Online` y que la fecha UTC avance al repetir Status después de un minuto. La tarea local `EthernetModeSwitcher-WifiRecovery` corre como SYSTEM al arrancar y cada minuto, también con batería. Guarda una copia del código y de los identificadores locales en la tarea, sin exportar contraseñas. El estado más reciente se guarda en `HKLM:\SOFTWARE\EthernetModeSwitcherWifiRecovery`. El ZIP no incluye los datos de la laptop de origen.

- `Inactive` indica que no se cumplen las condiciones de compartir, por ejemplo modo Recibir, cable desconectado o roles ICS incompletos.
- `Skip` indica otra red o SSID indeterminado. Si persiste, revisa el perfil y los permisos de Windows para consultar WLAN.
- `NoLeaseOrRoute`, `Offline` y `Disconnected` permiten recuperar el origen si se confirma el fallo.
- El monitor comprueba por separado la salida Wi‑Fi y los puertos de ICS. Adapta la reparación al fallo. Consulta [Recuperación y diagnóstico](RECUPERACION.md) para ver los límites y las pruebas.

### Actualizar una instalación anterior

La versión 2.2.3 incluye el ajuste de la revisión local 2.2.2-r1. Si la descripción de tu tarea indica 2.2.2-r1, ya tienes el mismo código de recuperación. La tarea guarda su propia copia del código. Si vienes de 2.2.2 o de una versión anterior, actualiza la tarea con los scripts nuevos. Abre la carpeta nueva, define la variable `$monitor` del paso 1 y usa los comandos de esta sección en una consola de administrador.

Antes de cambiar una instalación, conserva localmente el paquete anterior y exporta la tarea con el Programador de tareas. El XML contiene el perfil e identificadores de esa PC. Pausa los supervisores antiguos que renueven DHCP o cambien ICS por separado. Deja terminar cualquier ejecución en curso. El nuevo monitor asume ambas funciones.

```powershell
& $monitor -Action Pause -Apply
& $monitor -Action Status
# Cuando figure Disabled y el resultado haya dejado de ser 267009
& $monitor -Action Update -Apply
& $monitor -Action Resume -Apply
& $monitor -Action History
```

Después de actualizar, comprueba que la descripción indique 2.2.3 y que dos revisiones seguidas marquen `Online`, con hora UTC creciente y resultado 0. Si falla la validación antes de actualizar, reanuda el monitor anterior. Para volver tras actualizar, pausa la tarea, espera a que termine y restaura la exportación local de confianza con el Programador. Vuelve a activar solo los supervisores que estaban activos antes de la migración. Nunca transfieras ese XML a otra PC.

## 4. Gestión y reversión

Ejecuta una acción por vez desde la carpeta del paquete en PowerShell de administrador.

| Objetivo | Ejecutar solo la acción deseada |
|---|---|
| Pausar antes de apagar Wi‑Fi a mano | `& $monitor -Action Pause -Apply` |
| Volver a vigilar | `& $monitor -Action Resume -Apply` |
| Desinstalar tras la pausa | `& $monitor -Action Remove -Apply` |

Para desinstalar, pausa la tarea, espera a que finalice y usa Remove. Se borran el estado y el historial del monitor. El modo de Ethernet se conserva. Para recibir Internet por cable, conecta el router y selecciona Recibir. Para cambiar la pareja o el perfil, verifica primero la nueva configuración y vuelve a instalar con sus nombres exactos.

## 5. Instalar las dos skills en la cuenta de uso diario

Desde la raíz extraída, con el usuario que utilizará el agente, ejecuta lo siguiente. Si ya existe una skill, revisa las diferencias antes de actualizarla.

```powershell
$base = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$dest = Join-Path $base 'skills'
New-Item -ItemType Directory -Path $dest -Force | Out-Null
foreach ($name in 'switch-ethernet-mode','maintain-ethernet-sharing') {
    $folder = Join-Path $dest $name
    if (Test-Path -LiteralPath $folder) { Write-Warning "Ya existe $name"; continue }
    Copy-Item -LiteralPath ".\skill\$name" -Destination $folder -Recurse
}
```

Prueba con «Usa $maintain-ethernet-sharing para revisar la tarea y diagnosticar el último corte» o «Usa $switch-ethernet-mode para verificar el modo actual». Para contribuir, usa el repositorio completo y ejecuta `build.ps1` y `tests/Offline.ps1` desde la raíz.
