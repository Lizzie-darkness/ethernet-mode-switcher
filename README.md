# Ethernet Mode Switcher

**[Ubuntu Server LTS · instalación por terminal](ubuntu/README.md)** · Wi-Fi a Ethernet, modo DHCP, recuperación con systemd y diagnóstico de cortes. Desde la raíz del clon ejecuta `sudo bash ubuntu/install.sh` y luego `ems devices`.

**Windows 11 · Versión 2.2.3** · [Descargar paquete completo](../../releases/latest) · [Migración paso a paso](docs/WINDOWS11.md)

Para instalar en otro equipo descarga [EthernetModeSwitcher-2.2.3-Windows11.zip](../../releases/download/v2.2.3/EthernetModeSwitcher-2.2.3-Windows11.zip), extrae la carpeta y sigue la [guía de Windows 11](docs/WINDOWS11.md). El ejecutable alterna el modo del cable. El monitor opcional se instala por separado y también funciona sin la aplicación abierta.

## Recuperación automática

**Si el corte continúa tras dos intentos**, el monitor vuelve a comprobar si puede intervenir a los 5 minutos del segundo intento y otra vez al menos 5 minutos después del tercero. Desde el quinto intento, espera un mínimo de 10 minutos y solo intenta reconectar el perfil guardado. [Actualizar una tarea existente](docs/WINDOWS11.md#actualizar-una-instalación-anterior).

La tarea revisa el Wi-Fi y la conexión compartida cada minuto. Antes de actuar confirma el mismo fallo tres veces, con 5 segundos entre pruebas. Si hay dirección IP y ruta pero falla Internet, reconecta el perfil guardado y comprueba la salida a los 3 segundos. Si hace falta, vuelve a comprobarla 12 segundos después. También distingue un fallo de la puerta de enlace de una ruta preferente de otra red. [Incidentes y límites de recuperación](docs/RECUPERACION.md).

| Para qué sirve | Archivo |
|---|---|
| Instalar, actualizar, pausar y ver el historial | [Recovery.ps1](skill/maintain-ethernet-sharing/scripts/Recovery.ps1) |
| Vigilar el origen y el acceso compartido en segundo plano | [Monitor.ps1](skill/maintain-ethernet-sharing/scripts/Monitor.ps1) |
| Revisar la última semana y tomar muestras locales | [Report.ps1](skill/maintain-ethernet-sharing/scripts/Report.ps1) |
| Configurar y verificar la pareja física | [ethernet-mode.ps1](skill/switch-ethernet-mode/scripts/ethernet-mode.ps1) |

## Los dos modos

| Modo | Topología | Configuración de Ethernet |
|---|---|---|
| Recibir | `Router/red → Ethernet → PC` | DHCP y DNS automáticos; ICS desactivado |
| Compartir | `Wi‑Fi → PC → Ethernet → access point` | ICS privado; `192.168.137.1/24`; sin gateway propio |

En modo Compartir, el access point debe estar en **AP/bridge**, con su DHCP desactivado y sin otro enlace hacia un router. Sus clientes recibirán direcciones `192.168.137.x` desde Windows ICS.

## Uso visual

1. Ejecuta [`EthernetModeSwitcher.exe`](EthernetModeSwitcher.exe).
2. Acepta UAC.
3. La ventana muestra el modo real detectado.
4. Pulsa el único botón principal para cambiar al modo opuesto.

La app confirma la operación, aplica el cambio y ejecuta verificaciones. Está sin firma digital; Windows puede mostrar “Editor desconocido”.

## Integración con agentes de IA

Instala las dos carpetas dentro de `skill` para usar el conmutador y la [skill de mantenimiento](skill/maintain-ethernet-sharing/SKILL.md). La gestión del monitor también funciona desde PowerShell sin un agente.

> Usa $maintain-ethernet-sharing para revisar el último corte, el estado de la tarea y proponer una mejora comprobable.

La carpeta [`skill/switch-ethernet-mode`](skill/switch-ethernet-mode) contiene una skill instalable para agentes compatibles con skills de Codex. El agente puede diagnosticar, pedir confirmación, cambiar el modo y verificarlo usando el mismo script embebido en el `.exe`.

Para instalarla localmente, copia esa carpeta a:

```text
%USERPROFILE%\.codex\skills\switch-ethernet-mode
```

Ejemplos de solicitud:

```text
Usa $switch-ethernet-mode para compartir el Wi‑Fi por Ethernet.
Usa $switch-ethernet-mode para volver Ethernet a modo router/DHCP.
```

## Compilar y preparar el ZIP

Desde el código fuente, `powershell -NoProfile -File .\package.ps1` después de compilar ejecuta las pruebas, valida el motor y crea el ZIP para Windows 11 con su hash SHA-256. [Diseño y operación](docs/TECHNICAL.md).

Requisitos: Windows 10/11, Windows PowerShell 5.1 y .NET Framework 4.x incluido con Windows.

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

El build usa `csc.exe`, incrusta el motor de la skill como recurso y produce un único `EthernetModeSwitcher.exe`. No descarga dependencias.

## Seguridad y alcance

- Requiere administrador porque cambia IP, DNS e ICS.
- El motor identifica los adaptadores físicos por tipo. Si hay varias opciones, usa los nombres exactos con PowerShell.
- Cada transición puede cortar la red durante unos segundos.
- La app no configura el access point ni reemplaza su firmware.
- No pruebes cambios remotos si tu sesión depende del mismo Ethernet.

La explicación técnica completa está en [docs/TECHNICAL.md](docs/TECHNICAL.md).

## Licencia

[MIT](LICENSE). Código libre para usar, estudiar y mejorar.
