# Ethernet Mode Switcher

Conmutador mínimo para Windows que resuelve una sola tarea: alternar el puerto Ethernet entre **recibir Internet** y **compartir el Internet del Wi‑Fi hacia un access point**.

La aplicación visual y la skill para agentes usan el mismo motor PowerShell. No hay dos implementaciones de la configuración de red.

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

## Compilar

Requisitos: Windows 10/11, Windows PowerShell 5.1 y .NET Framework 4.x incluido con Windows.

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

El build usa `csc.exe`, incrusta el motor de la skill como recurso y produce un único `EthernetModeSwitcher.exe`. No descarga dependencias.

## Seguridad y alcance

- Requiere administrador porque cambia IP, DNS e ICS.
- Solo modifica los adaptadores seleccionados por defecto: `Wi‑Fi` y `Ethernet`.
- Cada transición puede cortar la red durante unos segundos.
- La app no configura el access point ni reemplaza su firmware.
- No pruebes cambios remotos si tu sesión depende del mismo Ethernet.

La explicación técnica completa está en [docs/TECHNICAL.md](docs/TECHNICAL.md).

## Licencia

[MIT](LICENSE). Código libre para usar, estudiar y mejorar.
