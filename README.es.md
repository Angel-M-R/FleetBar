<p align="center">
  <img src="docs/images/icon.png" width="100" alt="">
</p>
<h1 align="center">FleetBar</h1>
<p align="center">
  <strong>Tu Mac y tus servidores, en la barra de menús.</strong><br>
  App nativa para macOS · Conexión directa por SSH · Licencia MIT
</p>
<p align="center">
  <a href="https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-universal.zip"><strong>Descargar para Mac</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/Angel-M-R/FleetBar/releases/tag/v0.1.0-beta.5">Agentes remotos</a> &nbsp;·&nbsp;
  <a href="README.md">English</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/fleet-dark.png">
  <img src="docs/images/fleet-light.png" width="100%" alt="Vista de cinco equipos y detalle de un servidor Linux con 16 gráficas de procesadores lógicos, memoria, temperatura, disco y tráfico de red">
</picture>
<p align="center"><sub>Capturas de la interfaz de FleetBar con datos de ejemplo.</sub></p>

Abre FleetBar para ver cómo va tu Mac. Si tienes un servidor Linux, un NAS compatible u otro Mac, añade su alias SSH. Cada equipo ejecuta su propio agente mientras lo consultas. Funciona sin cuenta, sin servidor central y sin límite de equipos impuesto por la aplicación.

- **CPU por procesador lógico.** Despliega la CPU y mueve el cursor sobre un gráfico para comparar la carga de todos en el mismo instante.
- **Procesos.** Ordena los diez que más consumen por CPU o memoria residente. Puedes pausar la lista mientras la lees y cerrar un proceso tuyo, siempre con confirmación.
- **Disco.** Despliega la sección para ver una barra por volumen local, los GiB usados del total y el espacio libre. El porcentaje y el espacio libre tienen avisos independientes.
- **Red.** Sigue la bajada y la subida en directo. También puedes activar el ping, la pérdida de paquetes y una prueba de velocidad manual.
- **Tu resumen.** Elige qué métricas aparecen en la lista con el engranaje. Cambia el nombre de cada equipo, arrastra las filas para ordenarlas o fija su CPU en la barra de menús.

<details>
<summary>Ver un equipo con varios discos</summary>
<br>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/disks-dark.png">
    <img src="docs/images/disks-light.png" width="362" alt="Dos volúmenes en sda, una unidad NVMe y un disco sin montar con su capacidad">
  </picture>
</p>

**Principal** identifica el volumen del resumen. Varias particiones pueden pertenecer al mismo disco. En APFS, los volúmenes que comparten espacio aparecen juntos para que la capacidad se cuente una sola vez. Si ves **Sin montar**, solo se conoce el tamaño del disco. FleetBar nunca monta unidades.

Con los agentes anteriores seguirás viendo el resumen. Instala el actual en cada equipo remoto para activar el desplegable.
</details>

<details>
<summary>Ver los procesos y los ajustes de la lista</summary>
<br>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/processes-dark.png">
    <img src="docs/images/processes-light.png" width="46%" alt="Procesos ordenados por CPU, con PID, consumo de memoria y un botón para cerrar los propios">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
    <img src="docs/images/settings-light.png" width="46%" alt="Selección de métricas con vista previa del resumen">
  </picture>
</p>

El botón ⓧ pide confirmación y después solicita al proceso que termine. Si sigue abierto, puedes forzar el cierre con una segunda confirmación. Solo aparece en los procesos de la cuenta que ejecuta el agente y requiere el agente de la Beta 3 o posterior en cada equipo.
</details>

## Instalar en el Mac

1. [Descarga FleetBar 0.1.0 Beta 5](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-universal.zip). Requiere macOS 14 o posterior, en Apple Silicon o Intel. El agente de tu Mac ya viene incluido.
2. Descomprime el ZIP, mueve `FleetBar.app` a Aplicaciones y ábrela. Pulsa el icono de la barra de menús para ver **Este Mac**.

> [!IMPORTANT]
> Esta versión preliminar tiene firma local y aún no está notarizada por Apple. macOS puede avisar o impedir que se abra. También puedes [compilarla desde el código fuente](#compilar-desde-el-código-fuente). Dispones de las [sumas SHA-256](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/SHA256SUMS) de todas las descargas.

## Añadir otro equipo

### 1. Comprueba el acceso por SSH

Usa un alias que ya tengas configurado en el Mac. En esta guía usaremos `studio`. Si lo necesitas, añade un bloque como este en `~/.ssh/config` con tus propios datos.

```sshconfig
Host studio
    HostName studio.example.com
    User monitor
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

En la primera conexión, verifica la identidad del equipo con `ssh studio`. Sal de la sesión y ejecuta desde el Mac el siguiente comando. Debe mostrar el sistema y la arquitectura sin pedir contraseña ni confirmación.

```sh
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes studio uname -sm
```

### 2. Descarga el agente del equipo remoto

Según la salida del comando, descarga y descomprime el archivo correspondiente **en tu Mac**.

| Resultado | Agente |
| --- | --- |
| `Linux x86_64` | [Linux · AMD64](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-linux-amd64.tar.gz) |
| `Linux aarch64` o `Linux arm64` | [Linux · ARM64](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-linux-arm64.tar.gz) |
| `Darwin arm64` o `Darwin x86_64` | [macOS 14+ · Universal](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-darwin-universal.tar.gz) |

### 3. Instálalo desde el Mac

Abre la carpeta descomprimida en Terminal y sustituye `studio` por tu alias. El primer comando instala el ejecutable en `~/.local/bin/fleetbar-agent` del equipo remoto. El segundo comprueba que devuelve una muestra.

```sh
./install.sh studio
ssh studio '~/.local/bin/fleetbar-agent sample'
```

El instalador verifica la arquitectura y la suma SHA-256 de la transferencia antes de sustituir el ejecutable. Funciona con tu usuario, sin `sudo`. Para actualizarlo, repite el paso con la nueva descarga y vuelve a abrir FleetBar después de salir de la app.

### 4. Añádelo a FleetBar

Pulsa **Equipos** o ⌘N, escribe `studio` y pulsa **Añadir**. Introduce solo el alias. El usuario, puerto y clave están en la configuración SSH del Mac.

**Si aparece desconectado**, comprueba que los comandos anteriores funcionan sin intervención y que tu shell remoto no imprime mensajes adicionales al abrir una sesión sin terminal. Las claves que solo están disponibles en una ventana de Terminal pueden requerir que las cargues en el agente SSH que usa macOS.

## Red opcional

La bajada y la subida del resumen miden el tráfico real de una interfaz en bytes por segundo, incluidas las transferencias locales. El ping y la prueba de velocidad vienen desactivados.

Para activarlos, crea `~/.config/fleetbar/agent.json` en el equipo que vas a medir. Sustituye estos ejemplos por tus destinos. Puedes omitir cualquier campo. Sal de FleetBar y vuelve a abrirla después de guardar los cambios.

```json
{
  "volume": "/",
  "interface": "eth0",
  "ping": "192.0.2.1",
  "speedTestURL": "https://speed.example.com/backend/"
}
```

- **`volume`** elige la ruta del volumen a medir. De forma predeterminada se usa el que contiene la carpeta del usuario.
- **`interface`** fija la interfaz, por ejemplo `en0` o `eth0`. Por defecto, el agente mide la que lleva la ruta predeterminada a Internet.
- **`ping`** envía tres sondas a una dirección IPv4 cada 30 segundos aproximadamente mientras se consulta el equipo. Requiere tener instalado `ping`.
- **`speedTestURL`** apunta al directorio HTTPS de un servidor [LibreSpeed](https://github.com/librespeed/speedtest) que tengas permiso para usar, con `garbage.php` y `empty.php`. El servidor debe aceptar subidas de 2 MiB sin redirecciones.

**Medir** inicia la prueba con un clic. Mide los Mbps entre ese equipo y el servidor elegido. Puede transferir hasta **1 GiB de datos por prueba**, 512 MiB por sentido más la sobrecarga de red, y ralentizar la conexión durante unos segundos. El agente procesa el tráfico en memoria y solo guarda el último resultado y el tiempo de espera de un minuto en `~/.local/state/fleetbar/`.

## Privacidad y consumo

La [app de macOS](mac/) ejecuta el [agente](service/) localmente o mediante SSH. El agente no abre ningún puerto nuevo. FleetBar reutiliza la conexión y consulta las métricas aproximadamente cada cinco segundos con el panel abierto. Si fijas una CPU, las consultas continúan cada diez segundos con el panel cerrado. Sin CPU fija, cerrar el panel detiene las consultas. Una prueba manual en curso puede terminar en segundo plano.

El historial de gráficos permanece en memoria hasta cinco minutos. Los procesos solo se consultan al abrir **Procesos** y se omiten los argumentos de los comandos. FleetBar no cierra ninguno sin tu confirmación. El Mac conserva los alias, los nombres visibles y los ajustes. Las credenciales las gestiona SSH. La disponibilidad de la temperatura depende de los sensores de cada equipo.

Para dejar de consultar un equipo, pulsa **Equipos → Quitar**. Si también quieres desinstalar el agente, elimina `~/.local/bin/fleetbar-agent` de ese equipo. La configuración opcional y el último resultado se conservan por separado.

## iOS y Android

La app móvil está en desarrollo en [`app/`](app/). Lee los mismos agentes directamente por SSH con una clave propia y restringida. Hay una primera [descarga para Android](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-android.apk), que requiere Android 7 o posterior. No está en Google Play, así que el móvil pedirá permiso para instalarla desde ese origen. Aún no hay descarga para iOS.

Desde la Beta 6 puedes pasar tus equipos al móvil con un código QR. En el Mac, abre **Equipos → Añadir móvil**, escanea el código con el móvil y elige qué equipos podrá ver. Consulta [qué funciona y cómo compilarla](app/README.md), en inglés.

## Compilar desde el código fuente

Necesitas un Mac con Xcode seleccionado, Swift 6 o posterior y Go 1.26 o posterior.

```sh
git clone https://github.com/Angel-M-R/FleetBar.git
cd FleetBar
./mac/Scripts/build-app.sh
open mac/dist/FleetBar.app
```

Desde el repositorio puedes ejecutar `./service/install.sh studio` para compilar o seleccionar el agente correspondiente. Las [notas de desarrollo](docs/development.md) explican cómo ejecutar las pruebas y generar los paquetes y las capturas.

## Licencia

[MIT](LICENSE) © 2026 Angel-M-R. Las dependencias conservan sus [licencias y avisos](service/THIRD_PARTY_NOTICES.txt).
