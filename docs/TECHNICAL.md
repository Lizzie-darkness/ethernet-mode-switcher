# Diseño técnico y operación

## Problema resuelto

Windows conserva configuraciones incompatibles cuando un mismo puerto cambia entre dos funciones:

1. cliente de un router que entrega IP, DNS y gateway por DHCP;
2. lado privado de Internet Connection Sharing (ICS), que entrega una red a otro dispositivo.

Cambiar solo la dirección IP no es suficiente. También deben coincidir DHCP, DNS, rutas, roles ICS y el servicio `SharedAccess`. Este proyecto modela únicamente esos dos estados y considera cualquier combinación intermedia como `Custom` o `ShareUnconfirmed`.

## Topologías

### Receive

```text
Internet ── router/red ── Ethernet ── PC
```

Invariantes:

- `Ethernet` tiene DHCP IPv4 habilitado.
- IP, gateway y DNS provienen de la red upstream.
- `Wi‑Fi` y `Ethernet` no forman la pareja ICS administrada.
- Una dirección `169.254.x.x` indica que no se obtuvo concesión DHCP.

### Share

```text
Internet ── Wi‑Fi ── PC/ICS ── Ethernet ── access point ── clientes
```

Invariantes:

- `Wi‑Fi` es la conexión ICS pública (`SharingConnectionType = 0`).
- `Ethernet` es la conexión ICS privada (`SharingConnectionType = 1`).
- `Ethernet` tiene `192.168.137.1/24`, sin gateway predeterminado propio.
- El servicio `SharedAccess` está ejecutándose.
- El access point está en modo AP/bridge, sin servidor DHCP propio.

Windows ICS proporciona NAT y DHCP a la red privada. Un router o AP que siga usando `192.168.137.1` o sirviendo DHCP en el mismo segmento provoca conflictos.

## Motor único

El archivo canónico es:

```text
skill/switch-ethernet-mode/scripts/ethernet-mode.ps1
```

Expone cuatro acciones:

| Acción | Escritura | Función |
|---|---:|---|
| `Status` | No | Detecta adaptadores, IP, rutas, DNS, servicio y roles ICS |
| `Receive` | Sí | Desactiva ICS para la pareja y devuelve Ethernet a DHCP/DNS automáticos |
| `Share` | Sí | Configura la red privada y habilita los roles ICS público/privado |
| `Verify` | No | Evalúa invariantes y prueba HTTP enlazado a la interfaz pertinente |

`Receive` y `Share` requieren `-Apply`. Sin ese parámetro terminan antes de cualquier mutación. `-Elevate` abre UAC cuando el proceso actual no es administrador.

La aplicación compila ese mismo archivo como recurso `EthernetModeSwitcher.ethernet-mode.ps1`. Al abrirse, lo extrae temporalmente, ejecuta PowerShell oculto y elimina la copia al cerrar. Por tanto, cambiar el comportamiento de red requiere modificar un solo motor y recompilar.

## Secuencia de transición

### A Receive

1. Enumerar la pareja ICS con el objeto COM de Internet Connection Sharing.
2. Desactivar sharing solamente en `SourceAdapter` y `TargetAdapter`.
3. Habilitar DHCP IPv4 en Ethernet.
4. Restaurar DNS automático.
5. Eliminar direcciones IPv4 manuales del target.
6. Renovar la concesión con `ipconfig /renew`.
7. Volver a consultar el estado y verificar dirección, gateway, DNS y HTTP por la IP de Ethernet.

### A Share

1. Confirmar que Wi‑Fi está conectado y tiene ruta predeterminada.
2. Desactivar cualquier rol ICS anterior de la pareja.
3. Deshabilitar DHCP en Ethernet y conservar la dirección privada válida si ya existe.
4. Retirar el resto de direcciones IPv4 y crear `192.168.137.1/24` si falta.
5. Habilitar Wi‑Fi como ICS público y Ethernet como ICS privado.
6. Iniciar `SharedAccess`.
7. Verificar enlace, roles, ruta, IP, servicio, DHCP y DNS del proceso SharedAccess y salida HTTP enlazada al Wi-Fi.

No se usa el ping al gateway como prueba decisiva: muchos routers ignoran ICMP aunque enruten correctamente.

## Tarea de recuperación 2.2.2

[Política de recuperación e incidentes](RECUPERACION.md). El instalador identifica ambos adaptadores físicos y captura los GUID y el perfil de la máquina destino. El código se incrusta en la acción con la configuración serializada aparte. La ejecución usa Windows PowerShell 5.1, límite de tres minutos y exclusión de instancias simultáneas. El historial solo contiene horas UTC y estados. Actualizar los archivos en disco requiere también actualizar la tarea.

La supervisión del Wi-Fi y la de ICS comparten un proceso. Un fallo del origen bloquea la reparación del lado privado. Solo se puede restablecer una pareja ya confirmada. Si Windows pierde los roles completos después del arranque, verificar el modo y la pareja localmente. La tarea se inhibe al recibir Internet por cable o al detectar otra pareja.

## Aplicación visual

La UI es intencionalmente cerrada:

- muestra el modo observado, no un supuesto;
- ofrece un único botón para pasar al modo opuesto;
- en estado desconocido solo ofrece recuperar Ethernet a DHCP;
- no expone selectores ni ajustes avanzados;
- confirma antes de mutar;
- verifica automáticamente después de aplicar.

El manifiesto usa `requireAdministrator`, por lo que UAC aparece al iniciar. El binario no está firmado.

## Skill para agentes

`skill/switch-ethernet-mode/SKILL.md` obliga al agente a:

1. leer estado antes de interpretar la petición;
2. explicar la transición;
3. obtener autorización justo antes de mutar;
4. ejecutar el motor con elevación;
5. verificar y detenerse ante un fallo, sin alternar repetidamente.

La skill es portátil: no contiene rutas de usuario ni secretos. `agents/openai.yaml` aporta metadatos de interfaz, no permisos adicionales.

## Build reproducible

`build.ps1` localiza el compilador .NET Framework incluido en Windows, compila WinForms, adjunta el manifiesto y embebe el motor PowerShell.

Validaciones mínimas antes de publicar:

1. analizar sintaxis PowerShell;
2. ejecutar `Status` sin modificar la red;
3. validar `SKILL.md` con `quick_validate.py`;
4. compilar el `.exe`;
5. cargar el assembly y comprobar versión/recurso embebido;
6. confirmar que el modo de red final no cambió durante las pruebas de build.

Las pruebas reales de `Receive` y `Share` afectan conectividad y deben hacerse manualmente en un equipo de laboratorio o con acceso local.

## Solución de problemas

### El AP no entrega Internet

- Confirma modo AP/bridge.
- Desactiva su DHCP.
- Evita un segundo cable hacia el router.
- Comprueba que un cliente recibe `192.168.137.x`, gateway y DNS `192.168.137.1`.

### Ethernet recibe `169.254.x.x`

El modo DHCP está activo pero no respondió ningún servidor. Revisa cable, puerto y DHCP upstream.

### “Acceso denegado” al consultar ICS

La API COM de ICS requiere elevación para enumerar roles. Ejecuta la app o el script con UAC.

### Windows muestra editor desconocido

El binario es reproducible pero no está firmado. Verifica el código, compílalo localmente o valida el hash publicado en una release.

## Límites conocidos

- La UI detecta un Wi-Fi físico y un Ethernet físico. Con varias opciones usa los nombres exactos mediante PowerShell.
- La recuperación automática es opcional. Consulta [instalación y mantenimiento](WINDOWS11.md).
- ICS usa por defecto `192.168.137.0/24` en las versiones de Windows objetivo.
- El test HTTP depende de `curl.exe` y `msftconnecttest.com`.
- El proyecto no administra el AP, sus credenciales, SSID ni seguridad inalámbrica.
