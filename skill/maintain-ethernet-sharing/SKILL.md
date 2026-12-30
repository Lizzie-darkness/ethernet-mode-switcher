---
name: maintain-ethernet-sharing
description: Mantén, migra, diagnostica y mejora Ethernet Mode Switcher en Windows 11, su recuperación automática de Wi-Fi, tarea programada, ICS y versiones del proyecto. Para cambiar solamente el modo Ethernet usa switch-ethernet-mode.
---

# Mantenimiento de Ethernet Mode Switcher

Resuelve [Recovery.ps1](scripts/Recovery.ps1) y [Monitor.ps1](scripts/Monitor.ps1) desde esta carpeta. Usa Windows PowerShell 5.1 de 64 bits. La skill funciona sin acceso a GitHub para el diagnóstico y la gestión local.

## Diagnóstico y gestión

1. Ejecuta `Recovery.ps1 -Action Status`. Interpreta `Checked` en UTC, comprueba que avance durante dos intervalos y distingue falta de permisos de tarea ausente. `Inspect` identifica la pareja física y prueba el Wi-Fi actual mediante HTTPS sin escribir estado. Ejecuta el motor hermano `switch-ethernet-mode/scripts/ethernet-mode.ps1 -Action Status` y, con UAC, `-Action Verify -Elevate`. Lee los campos JSON de éxito y los checks, además del código de salida.
2. Para cortes, correlaciona hora local e interfaz en DHCP-Client/Admin (1003, 1002), NCSI/Operational (4042), WLAN-AutoConfig/Operational (8003, 8001) y el último estado del monitor. Distingue caída del origen, roles ICS, enlace Ethernet y navegación de un cliente del AP. Pide una prueba con datos móviles apagados antes de afirmar que un cliente navega.
3. En una laptop nueva, identifica un Wi-Fi físico conectado con perfil guardado para todos los usuarios y un Ethernet físico dedicado al AP en puente, sin DHCP del AP. Si hay ambigüedad, usa nombres exactos con `-SourceAdapter` y `-TargetAdapter` en ambos scripts. Revisa IP manual, posible conflicto de subred y dependencia de acceso remoto. Para transiciones con autorización explícita usa la skill de conmutación y verifica Share antes de instalar el monitor.
4. Para gestionar la tarea ejecuta `Recovery.ps1 -Action Install|Update|Pause|Resume|Remove -Apply` eligiendo una sola acción, en consola de administrador. Obtén autorización para el cambio concreto. Pausar evita nuevas ejecuciones, espera a que termine la actual. Detente ante un fallo o cancelación. Comprueba tarea, registro y conectividad. Si cambió el perfil o hardware, vuelve a instalar tras revisar la nueva pareja. Evita alternar ICS a ciegas.

## Supervisión 2.2.2

Ejecuta `Recovery.ps1 -Action History` y [Report.ps1](scripts/Report.ps1) con `-Days 7`. Correlaciona los cambios de estado con DHCP del adaptador de origen. Verifica si hay otras tareas que renueven IPv4, reinicien Wi-Fi o alternen ICS. Para actualizar, respalda la tarea, pausa la versión previa y espera a que termine. Ejecuta Update y después Resume con -Apply. Comprueba que SYSTEM haya ejecutado la versión esperada y que el estado avance dos veces. Mantén fuera del repositorio XML, perfiles, bitácoras y datos de la máquina.

Distingue GatewayDown de OtherRoute. Comprueba la ruta seleccionada, las métricas y el vecino IPv4 de la puerta de enlace antes de atribuir el corte a Wi-Fi. Ante Offline con IP y ruta, verifica el resultado de la reconexión y las pruebas a los 3 y 15 segundos. Revisa servicio, propiedad de los puertos UDP 67 y 53 y roles. Un puerto ausente, una ruta ajena o un portal requieren diagnóstico. El monitor comparte solo la pareja verificada. Las pruebas simuladas cubren tres fallos, 5 segundos entre pruebas de confirmación, 2 minutos entre intentos de Wi-Fi y 5 minutos para ICS. Para comprobar el AP usa también un cliente.

## Mejoras y versiones

Localiza el checkout por su remoto de Git y el nombre del proyecto. Si solo hay copia instalada, trabaja en un clon separado. Distingue el código instalado, la copia incrustada en la tarea SYSTEM y los archivos de Git. Conserva los límites de tres fallas en una misma ejecución, dos minutos entre intentos de Wi-Fi y cinco entre reparaciones de ICS, el aislamiento por interfaz, el modo Receive y la protección frente a datos interpretados como código. Prueba con fallas simuladas mediante `tests/Offline.ps1` y compila con `build.ps1` si cambia el motor o la UI. Revisa el hash del recurso, el diff y la privacidad del paquete. Solicita autorización para pruebas disruptivas, reemplazar la tarea o publicar si el pedido no cubre esas acciones. Documenta qué versión quedó activa y cómo volver a la anterior.
