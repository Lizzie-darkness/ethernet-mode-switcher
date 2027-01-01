# Recuperación del Wi‑Fi y de la conexión compartida en Windows 11

La tarea `EthernetModeSwitcher-WifiRecovery` ejecuta [Monitor.ps1](../skill/maintain-ethernet-sharing/scripts/Monitor.ps1) al iniciar y cada minuto. [Recovery.ps1](../skill/maintain-ethernet-sharing/scripts/Recovery.ps1) instala, actualiza, pausa, reanuda o retira esa tarea. [Report.ps1](../skill/maintain-ethernet-sharing/scripts/Report.ps1) permite observar la red durante un período y resumir incidencias. Para instalar en otra PC sigue [la guía de Windows 11](WINDOWS11.md).

## Qué aprendimos del 21 al 28 de diciembre de 2026

El análisis abarcó siete días hasta la tarde del 28, hora del centro de México. Las horas de Windows son locales. Las bitácoras de las tareas usan UTC.

| Evidencia observada | Respuesta de la versión 2.2.0 |
|---|---|
| Windows registró 15 rechazos de concesión y 15 errores de renovación DHCP en Wi‑Fi. Varios eventos pueden pertenecer al mismo corte. En dos incidentes se alternaron dos subredes bajo el mismo SSID. | Verificar IP del Wi‑Fi, ruta y HTTPS antes de decidir. La detección evita depender del proveedor, de una IP pública o de un punto de acceso concreto. |
| El 27, después de reiniciar, Windows conservaba los roles pero el servicio estaba detenido. Al arrancarlo pasaron las pruebas antiguas. Aun así, hubo ocho paquetes DHCP entrantes y cero salientes. | Examinar el servicio y los puertos UDP de su proceso. Revalidar después de arrancarlo. Si persiste la ausencia de ambos puertos, recuperar la pareja compartida. |
| Durante la reparación, Windows rechazó crear de nuevo la dirección que Ethernet ya tenía. Conservarla y volver a habilitar los roles recuperó las respuestas DHCP y el cliente confirmó navegación. | El conmutador conserva la dirección privada válida al reaplicar Compartir. Verify incluye UDP 67 y 53. |
| El 28 a las 19:19 falló HTTPS por nombre y por IP. Después de reconectar hubo fallos al resolver nombres y alcanzar Internet. A las 19:22:49 Windows volvió a confirmar Internet. | Distinguir caída del origen y fallo de la red privada. Comprobar el resultado de cada acción y permitir reiniciar solo el adaptador de origen si persiste el corte. |
| Dos tareas recuperaban el Wi‑Fi cada minuto con criterios y temporizadores diferentes. Una tercera comprobaba ICS cada diez minutos. Se encontraron errores de perfil y de lectura de fechas. | Una sola tarea coordina ambas recuperaciones. Guarda tiempos UTC, compara intervalos y registra cambios de estado. |

Olvidar la red y restablecer el contador de datos precedió a un reinicio. La evidencia no permite atribuirles la recuperación. El monitor usa el perfil guardado. Conserva las credenciales, los contadores y la configuración del AP.

## Cuándo actúa

Primero comprueba los dos dispositivos físicos por nombre e identificador, el enlace, DHCP, la dirección privada sin ruta predeterminada y los dos roles de ICS. Ante otra pareja, modo Recibir o cable desconectado queda inactivo. Comprueba la red elegida y enlaza las pruebas HTTPS a la IPv4 del Wi‑Fi. Consulta Google, Microsoft y, como alternativa por dirección IP, Cloudflare. Las pruebas dependen de la salida directa y de certificados TLS válidos.

Desde 2.2.1, si detecta un fallo que permite actuar y ya venció la espera, el monitor hace otras dos pruebas en la misma ejecución. Deja 5 segundos entre el fin de una prueba y el inicio de la siguiente. Solo actúa si obtiene el mismo fallo tres veces y la pareja sigue siendo válida. Si cambia el fallo o se recupera la red, registra `Changed` y cancela esa intervención.

La revisión ordinaria corre cada minuto. Con un fallo de detección inmediata, como perder la dirección IP, se agregan 10 segundos de espera desde la primera detección. Al tiempo total se suman la espera hasta la próxima revisión, las pruebas de red y la recuperación. Las conexiones HTTPS que agotan su tiempo de espera pueden alargar la detección. La primera acción no tiene espera adicional si no hay un intento reciente. Las pausas de 2 minutos para el Wi‑Fi y 5 para ICS se miden desde el inicio del último intento de cada lado. Cada intervención puede interrumpir brevemente a los clientes.

| Estado | Acción y límite |
|---|---|
| `Disconnected` | Intenta conectar el perfil local guardado. Para desconectarte voluntariamente, pausa la tarea. |
| `GatewayDown` | Si Windows eligió otra ruta predeterminada de mayor costo y la ruta preferida de Wi-Fi está muerta o el adaptador no logra resolver su puerta de enlace, reinicia directamente el adaptador de origen tras tres confirmaciones. Conserva el intervalo mínimo de 2 minutos. Si Windows sigue sin salida tras reiniciar y se reconfirma el fallo, desconecta y vuelve a conectar el perfil guardado. |
| `NoLeaseOrRoute` | Renueva DHCP solo en el Wi-Fi elegido y reevalúa el enlace. Si persiste un fallo confirmado, puede reconectar el perfil. |
| `Offline` | Con IP y ruta válidas, si fallan las tres series HTTPS, reconecta directamente el perfil Wi-Fi guardado en el primer intento. Si persiste el corte, la siguiente intervención puede reiniciar el adaptador de origen. Consulta el calendario de reintentos de Wi-Fi. |
| `StoppedICS` | Con el origen disponible, arranca SharedAccess. Si faltan los dos puertos tras el arranque, continúa la reparación dentro del mismo intento. |
| `MissingPorts` | Con Internet de origen, vuelve a verificar los roles, desactiva y restaura exclusivamente esa pareja y comprueba el resultado. Un intento por episodio y al menos 5 minutos entre reparaciones de ICS. |
| `MissingDHCP`, `MissingDNS` | Solo falta un puerto. Revisar qué proceso atiende UDP 67 y 53 en la interfaz privada. |
| `DnsOrPortal`, `OtherRoute`, `MissingProfile`, `Skip` | Revisar DNS, inicio de sesión del proveedor, VPN, perfil o permisos. El monitor se abstiene de reiniciar la radio en esos estados. |
| `Inactive`, `Changed`, `CheckRoles`, `Error` | Revisar el enlace, las dos interfaces y los roles actuales. Un error de ejecución también se refleja en el resultado de la tarea. |

## Corte del 29 de diciembre de 2026 y ajuste 2.2.1-r1

En hora local, el monitor registró `OtherRoute` a las 16:34:28. A las 16:34:41 Windows indicó pérdida de Internet por un fallo de la comprobación ARP del Wi-Fi. El historial carece de intentos automáticos durante el corte. El usuario reinició la interfaz a las 16:42. DHCP rechazó la dirección anterior después de esa intervención. Tras reconectar el perfil a las 16:42:41 Windows confirmó Internet a las 16:42:48. Falta una captura de la tabla de rutas durante el corte para identificar la ruta que Windows eligió y la causa inicial.

La revisión r1 distingue una ruta ausente de una ruta en otra interfaz. Solo evalúa la puerta de enlace si hay una única ruta Wi-Fi predeterminada y la alternativa predeterminada tiene mayor costo total. Una ruta específica, métricas desconocidas, una alternativa preferente o una puerta de enlace sin evidencia de fallo conservan la protección `OtherRoute`. Si la sesión se recupera durante las pruebas se cancela el reinicio. No se modifica la configuración de otras interfaces.

Para volver a 2.2.1 sigue la sección de actualización de [Windows 11](WINDOWS11.md) usando el paquete 2.2.1 y el perfil original o restaura la tarea de confianza respaldada en la misma PC.

## Recuperación del 29 de diciembre a las 19:32 y ajuste 2.2.1-r2

Windows registró pérdida de Internet a las 19:31:47.761 y el monitor inició la reparación de `Offline` a las 19:32:00.551. WLAN registró desconexión a las 19:32:25 y reconexión a las 19:32:30. La prueba HTTP de Windows confirmó Internet a las 19:32:31.525. El monitor confirmó `Reconnect Online` a las 19:32:47.962. La recuperación según Windows tomó 43.8 segundos desde su primer aviso. El monitor tardó 47.4 segundos desde el inicio de su intervención hasta declararla exitosa. El intento anterior, a las 18:00, tomó 53.8 segundos entre esos mismos estados. Son dos mediciones locales de la revisión r1. La hora exacta de la primera pérdida de tráfico de un cliente del AP se desconoce.

La revisión r2 evita renovar DHCP antes de reconectar cuando el equipo ya conserva su dirección y su ruta. Tras pedir la conexión, espera 3 segundos y verifica Internet. Si todavía falla, deja otros 12 segundos y vuelve a comprobarlo sin iniciar una segunda reconexión. La revisión ordinaria sigue siendo cada minuto. Estas pausas se suman al tiempo de las consultas, de las tres comprobaciones del fallo y de la respuesta del proveedor.

Para volver a r1, pausa la tarea, espera a que termine y restaura el XML respaldado en la misma PC antes de esta actualización. Verifica la descripción y dos ejecuciones del monitor.

## Reintentos de Wi-Fi en 2.2.3

El 31 de diciembre se reprodujo una caída de la puerta de enlace. El origen volvió a asociarse dos veces y mantuvo solo acceso local. La versión anterior entraba en espera indefinida al llegar a la segunda etapa. El cambio entre `GatewayDown` y `OtherRoute` no restablecía el contador. La reconexión manual recuperó la salida. En otro incidente posterior el monitor reconectó por sí mismo.

La versión 2.2.3 incorpora la revisión local 2.2.2-r1. Los primeros dos intentos están separados por un mínimo de 2 minutos. Si el fallo persiste y se puede intervenir, el tercer intento queda habilitado 5 minutos después del segundo. Tras otros 5 minutos, el cuarto intenta reconectar el perfil. En adelante solo intenta reconectar el perfil cada 10 minutos como mínimo, sin reinicios físicos adicionales. Si el adaptador ya está desconectado, intenta conectar el perfil guardado. Cada plazo se mide desde el inicio del intento anterior, y se suman el intervalo del programador, las pruebas y el tiempo de conexión.

Cada acción exige tres comprobaciones coincidentes, la pareja física y los roles esperados. Una ruta alternativa intencional (`OtherRoute`), un portal o el cambio a otra red inhiben la reparación. Al comprobar Internet de nuevo, el contador de etapas vuelve a cero. Los límites del servicio compartido se administran por separado.

Para verificar la revisión activa, ejecuta `Recovery.ps1 -Action Status` como administrador y revisa la descripción, dos lecturas UTC crecientes y el último resultado. Para volver a la versión previa, pausa, espera el fin de la ejecución, restaura el XML de confianza exportado en esa PC y los scripts correspondientes y revisa la tarea tras reanudarla. Evita compartir el XML o los datos de la instalación.

## Si vuelve a ocurrir

En Windows PowerShell de 64 bits como administrador, desde la carpeta extraída, toma esta lectura antes de apagar el Wi‑Fi.

```powershell
$scripts = '.\skill\maintain-ethernet-sharing\scripts'
& "$scripts\Recovery.ps1" -Action Status | ConvertTo-Json -Depth 4
& "$scripts\Recovery.ps1" -Action History | Select-Object -Last 20
& "$scripts\Recovery.ps1" -Action Inspect
& ".\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1" -Action Verify
& "$scripts\Report.ps1" -Days 7
```

El historial conserva las últimas 512 transiciones y acciones en el registro local. El informe resume eventos DHCP y WLAN disponibles. Una desconexión puede haberse iniciado manualmente. Los conteos pueden cubrir un período menor si Windows rotó sus registros. Para observar ocho horas, deja abierta una consola local. Los contadores acumulados pueden volver a cero si se reinicia un adaptador.

```powershell
& "$scripts\Report.ps1" -Days 7 -Samples 480 -Interval 60 |
    ConvertTo-Json -Depth 4 | Set-Content "$env:USERPROFILE\observacion.local.json" -Encoding UTF8
```

El intervalo se suma al tiempo de cada prueba. Usa Ctrl+C para detener la observación. Los scripts de diagnóstico e historial sustituyen la captura y el informe nocturnos con fecha fija. Los respaldos de alimentación, XML, perfiles e informes privados pertenecen al equipo donde se crearon.

**Prueba desde el AP.** Conecta un teléfono con datos móviles apagados. Comprueba que recibe una IP de la red privada y abre una página nueva. Si el monitor marca Online pero falla el teléfono, anota si falta la red, falla la contraseña, se queda obteniendo dirección o se conecta sin navegar. Contrasta esos datos con el historial. Los puertos y el tráfico de Ethernet por sí solos no prueban navegación de extremo a extremo.
