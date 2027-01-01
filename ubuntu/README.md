# Ethernet Mode Switcher para Ubuntu Server LTS

**1.0.0 · solo terminal · IPv4** · Ubuntu Server 22.04 y 24.04 LTS (amd64). La laptop recibe Internet por Wi-Fi. Su cable alimenta un punto de acceso en modo puente. Para invertir el uso del cable, `receive` crea un perfil Ethernet con DHCP.

## Instalación en la laptop

Haz la primera configuración desde el teclado de la laptop. Necesitas Internet para instalar paquetes. Guarda un respaldo de Netplan si ya hiciste ajustes manuales. Instalar NetworkManager o cambiar el modo del cable puede interrumpir una sesión SSH.

```bash
sudo apt update
sudo apt install -y git
git clone --branch ubuntu-server --single-branch https://github.com/Lizzie-darkness/ethernet-mode-switcher.git
cd ethernet-mode-switcher
sudo bash ubuntu/install.sh
ems devices
```

El instalador habilita NetworkManager y copia el programa y las unidades de systemd. La supervisión nueva empieza cuando ejecutas `ems start`. Los componentes se instalan para todo el equipo. Puedes cerrar la terminal y retirar la copia de Git después de instalar.

Identifica en `ems devices` las dos interfaces físicas. En estos ejemplos son **wlp2s0** (Wi-Fi) y **enp3s0** (Ethernet). Sustitúyelas por los nombres de tu equipo. Si NetworkManager ya administra ambas y el Wi-Fi está conectado, sigue en [Compartir](#compartir).

### Si aparece unmanaged o sin gestionar

En instalaciones con Netplan y systemd-networkd, primero revisa esta propuesta para las dos interfaces. El segundo comando abre una prueba de Netplan de 120 segundos en la consola local. Acepta solo cuando hayas comprobado la conexión desde otra terminal.

```bash
sudo ems prepare --wifi wlp2s0 --lan enp3s0
sudo ems prepare --wifi wlp2s0 --lan enp3s0 --apply
ems devices
```

La propuesta usa DHCP y el renderer NetworkManager solo en los dos nombres seleccionados. Netplan guarda la propuesta aceptada en `/etc/netplan/99-ems*.yaml`. Si cancelas, revisa los archivos y la conectividad antes de reiniciar. Para revertir esa migración, identifica el archivo generado, muévelo fuera de /etc/netplan y usa `sudo netplan try` desde la consola. Para IP fija, interfaces agrupadas, reglas match o identificadores especiales hay que adaptar el Netplan existente manualmente. [Netplan por interfaz](https://netplan.readthedocs.io/en/stable/netplan-yaml/) · [netplan try](https://netplan.readthedocs.io/en/stable/netplan-try/)

Si el Wi-Fi está desconectado, elige una red desde la terminal. La contraseña se pide de forma interactiva.

```bash
sudo nmcli radio wifi on
sudo nmcli device wifi list ifname wlp2s0
sudo nmcli --ask device wifi connect 'NOMBRE_DE_RED' ifname wlp2s0
```

### Compartir

Conecta el cable **solo al AP en modo puente**, con DHCP del AP desactivado y sin otro enlace hacia un router. El Wi-Fi debe ser la salida de Internet y usar un perfil de sistema con DHCP y reconexión automática. El instalador deja las credenciales en NetworkManager.

```bash
sudo ems setup --wifi wlp2s0 --lan enp3s0
sudo ems share --apply
sudo ems verify
sudo ems start
```

`setup` guarda las interfaces y el perfil activo. `share` configura 192.168.137.1/24 sobre Ethernet. [NetworkManager en modo shared](https://networkmanager.pages.freedesktop.org/NetworkManager/NetworkManager/nm-settings-nmcli.html) proporciona DHCP, DNS y NAT IPv4 hacia la salida predeterminada. Si usas VPN u otros enlaces, comprueba las rutas. El monitor se abstiene de reiniciar Wi-Fi si detecta otra ruta de salida. La compartición sigue la ruta predeterminada de NetworkManager.

`verify` devuelve JSON y código 0 con `Online`. Comprueba el perfil y el enlace, IPv4, rutas, salida HTTPS y que el mismo dnsmasq atienda DNS y DHCP. Para validar la ruta completa conecta un teléfono al AP con datos móviles apagados, comprueba una IP 192.168.137.x y abre una página nueva. Si falta DHCP, revisa también los registros de NetworkManager y las reglas locales de reenvío.

## Administrar por terminal

| Comando | Efecto |
|---|---|
| `ems devices` | Lista interfaces, estado y conexión. |
| `sudo ems status` | Muestra versión, estado actual, última revisión y temporizador. |
| `sudo ems verify` | Comprueba el modo compartido. Devuelve 1 si falta un requisito. |
| `sudo ems pause` | Deshabilita el temporizador. Espera a que acabe la revisión en curso antes de intervenir. |
| `sudo ems start` | Habilita la tarea al arranque y cada 30 segundos. |
| `sudo ems receive --apply` | Activa DHCP sobre Ethernet. El monitor se abstiene de reparar en este modo. |
| `sudo ems share --apply` | Reactiva la red del AP después de conectar el cable correcto. |
| `sudo ems restore --apply` | Activa el perfil Ethernet previo o deja el puerto desconectado si no había perfil activo. |
| `sudo ems report` | Resume incidentes, intentos y tiempo hasta recuperar Internet. |
| `sudo ems events --last 120` | Muestra eventos JSON en orden cronológico. |

En `share`, `receive` y `restore` puedes omitir `--apply` para ver el cambio previsto. El programa guarda el UUID previo y solo elimina perfiles Ethernet que creó. Si falla la activación, intenta recuperar el anterior. Para reasignar interfaces o cambiar el perfil Wi-Fi ejecuta `pause`, `restore --apply` y después `setup`. Cuando uses SSH, ten presente que sudo puede descartar SSH_CONNECTION. Usa la consola para las transiciones.

## Qué sucede durante un corte

systemd inicia una revisión a los segundos 00 y 30 de cada minuto. Si hay una revisión larga en curso, omite el disparo que coincide. Se necesitan tres muestras con el mismo fallo y esperas de cinco segundos. El programa reactiva el perfil guardado y, si persiste el problema, puede desconectar y volver a conectar ese adaptador. Vuelve a medir a los 3 y 15 segundos del intento. El primer resultado satisfactorio cierra el incidente.

Los primeros tres intentos Wi-Fi requieren al menos dos minutos entre ellos. Después espera cinco minutos y luego diez minutos entre intentos. El perfil compartido tiene una espera independiente de cinco minutos y una reparación por incidente. Un cambio de perfil, un conflicto de subred, una ruta ajena, una posible red cautiva o la ausencia de un solo servicio se registran para diagnóstico. Las recuperaciones de Wi-Fi pueden interrumpir temporalmente SSH.

Los eventos quedan en `/var/lib/ems/history.db`, con acceso de administrador y rotación en bloques de 64 al alcanzar unas 32 768 entradas. Cada muestra incluye, cuando están disponibles, hora local y UTC, BSSID, señal en dBm, frecuencia, DHCP, direcciones, gateway, rutas y resultados HTTPS. El historial incluye confirmaciones, decisiones, acciones y segundos de recuperación desde la primera falla observada. El archivo contiene identificadores locales. Conserva los informes fuera del clon.

```bash
sudo ems report
sudo ems events --last 600 | less
sudo journalctl -u ems.service -u NetworkManager --since "1 hour ago"
systemctl list-timers ems.timer
```

## Laptop, actualizaciones y retiro

Si la laptop se suspende al cerrar la tapa, la supervisión también se detiene. Para usar la tapa cerrada, verifica la ventilación y configura la política de energía del servidor. El instalador conserva la política elegida por el administrador.

Desde la raíz del clon actualiza el código y reinstala. El estado y el historial viven fuera del clon. Guarda la revisión anterior por si necesitas volver.

```bash
git rev-parse HEAD > "$HOME/.ems-previous"
git pull --ff-only
sudo bash ubuntu/install.sh
sudo ems status
```

Para volver al código anterior ejecuta `git switch --detach "$(cat "$HOME/.ems-previous")"` y repite el instalador. Para seguir recibiendo cambios vuelve a `git switch ubuntu-server`. Para retirar el servicio, ejecuta `sudo ems pause`, espera que `systemctl is-active ems.service` muestre `inactive` y ejecuta `sudo ems restore --apply`. Puedes conservar el historial.

## Pruebas sin cortar la red

```bash
python3 -B -m unittest discover -s ubuntu -p 'test_*.py' -v
```

Para la validación física usa la consola de la laptop. Comprueba un cliente, reinicia con el cable conectado y revisa dos muestras nuevas. Para probar la recuperación, interrumpe el origen de forma controlada, observa el retorno con `sudo ems report` y vuelve a verificar desde el cliente. Un cambio de antena o DHCP que coincide con el corte sirve para comparar incidentes.
