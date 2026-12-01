# 08 - El laboratorio

Este capítulo explica el laboratorio del curso: un entorno en containers donde cada grupo tiene tres servidores con BIND para hacer, de verdad, lo que enseñan los módulos [3](03-Zonas-BIND.md), [4](04-Firmando-con-BIND-y-KASP.md) y [6](06-Arquitectura-Hidden-Signer.md). Cuenta cómo entrar y usar la página, qué tiene cada grupo, y en qué difiere el laboratorio del texto de los módulos. Los ejercicios están en los capítulos siguientes, uno por escenario (ver "Los escenarios").

## Tu grupo, tus nombres y tus direcciones

En toda la guía, **`NN`** es tu número de grupo con dos dígitos (`01`, `02` …) y **`G`** es el mismo número sin el cero a la izquierda (`1`, `2` …). Los nombres usan `NN`; las direcciones IP usan `G`. Por ejemplo, el grupo 3 tiene la zona `group03.lab.` y su primer nodo es `10.53.3.10`.

| Nodo | Nombre | IPv4 | IPv6 |
| --- | --- | --- | --- |
| `groupNN-0` | `ns0.groupNN.lab.` | `10.53.G.10` | `fd53::G:10` |
| `groupNN-1` | `ns1.groupNN.lab.` | `10.53.G.11` | `fd53::G:11` |
| `groupNN-2` | `ns2.groupNN.lab.` | `10.53.G.12` | `fd53::G:12` |
| `groupNN-3` | (resolver, sin nombre en `lab.`) | `10.53.G.13` | `fd53::G:13` |

Los tres primeros son tus servidores autoritativos. En los módulos 3 y 4, `groupNN-0` es el primario (y después el que firma) y los otros dos son secundarios. En el módulo 6, `groupNN-0` pasa a ser el hidden signer y los otros dos quedan como los servidores públicos. El cuarto, `groupNN-3`, es para el resolver recursivo de tu grupo: lo usan los escenarios de resolver, y en los demás queda en blanco, sin usar.

Además, todos los grupos comparten el **master** del laboratorio, `10.53.0.1` (`fd53::1`), que cumple tres funciones:

- **Zona padre**: es autoritativo para `lab.`, un TLD que solo existe en el laboratorio, firmado con DNSSEC. `lab.` ya delega `groupNN.lab.` a tus tres nodos autoritativos (`ns0`, `ns1` y `ns2.groupNN.lab.`), con los registros glue A y AAAA.
- **Resolver validador**: tus nodos lo usan como resolver (`/etc/resolv.conf`). Valida DNSSEC con la clave de `lab.` como ancla de confianza, así que un `dig` sin `@` te muestra el flag `ad` cuando la cadena de confianza está completa.
- **Salida a internet**: tus nodos llegan a internet (por ejemplo, para `apt`) solo a través de él, por IPv4.

```mermaid
graph TD
    M["master 10.53.0.1
zona lab. + resolver validador"]
    M -->|"delega groupNN.lab."| N0["groupNN-0
ns0 · 10.53.G.10"]
    M -->|"delega groupNN.lab."| N1["groupNN-1
ns1 · 10.53.G.11"]
    M -->|"delega groupNN.lab."| N2["groupNN-2
ns2 · 10.53.G.12"]
    N0 -->|"AXFR/IXFR"| N1
    N0 -->|"AXFR/IXFR"| N2
    N3["groupNN-3
resolver · 10.53.G.13"]
```

Todos los nodos de todos los grupos están en la misma red (`10.53.0.0/16`, `fd53::/64`): puedes consultar los servidores de otros grupos, y ellos los tuyos.

## Entrar al laboratorio

### Lo que te da el instructor

- La **dirección** de la página del laboratorio, por ejemplo `https://lab.ejemplo.org/`.
- Tu **usuario** (`groupNN`) y tu **contraseña**, uno por grupo.
- La **huella SHA-256** del certificado de la página (ver más abajo).

### La advertencia del certificado

Por ahora la página usa un certificado autofirmado, así que el navegador muestra una advertencia la primera vez ("La conexión no es privada", "Advertencia: riesgo potencial de seguridad"). Antes de aceptarla, comprueba que el certificado es el del laboratorio:

1. En la advertencia, abre los detalles del certificado (en Chrome: clic en "No seguro" o en el texto del error, luego "El certificado no es válido"; en Firefox: "Avanzado", luego "Ver certificado").
2. Busca la huella **SHA-256** y compárala con la que te dio el instructor. Tienen que coincidir carácter por carácter.
3. Si coinciden, continúa ("Avanzado" → "Continuar al sitio" en Chrome, "Aceptar el riesgo y continuar" en Firefox). Si no coinciden, no ingreses tu contraseña y avisa al instructor.

Es la misma lógica que DNSSEC, a otra escala: confías en una clave porque la comparaste con un dato que obtuviste por un canal en el que ya confías.

### La página

Ingresa con tu usuario y contraseña; **Mostrar**, junto a la contraseña, deja ver lo que escribes. La sesión dura 12 horas; **Salir** la cierra.

La página tiene dos pestañas: **Nodos**, la que se abre primero, y **Registrador**.

- En **Nodos**, la tabla muestra tus cuatro nodos (el resolver, `groupNN-3`, marcado con «· resolver»): **Nodo**, **Estado**, **IPv4**, **IPv6** y **Activo hace**. Se actualiza sola cada dos segundos.
- **Iniciar**, **Detener** y **Reiniciar** actúan sobre el container completo, como encender, apagar o reiniciar el servidor. Sirven para recuperar un nodo que quedó mal. Para que BIND tome un cambio de configuración no hacen falta: usa `rndc reload` o `systemctl restart bind9` dentro del nodo.
- **Volver al inicio del escenario**, debajo de la tabla, devuelve tus nodos al punto de partida del escenario activo, y tus NS, glue y DS en `lab.` a los iniciales. Pide confirmación (**Sí, volver al inicio**), porque se pierde lo que configuraste en los nodos; antes, el laboratorio guarda una copia de seguridad. Tarda unos segundos, y no toca a los demás grupos.
- **Copias de seguridad**, debajo, lista las copias de seguridad del laboratorio: se guarda una antes de cada vuelta al inicio y de cada cambio de escenario. Cada enlace descarga la parte de tu grupo, `groupNN-AAAAMMDD-HHMMSS.tar.gz`, con una carpeta por nodo (`etc-bind`, `var-lib-bind` y `var-cache-bind`: configuración, zonas y claves) y `lab.txt`, con tus NS, glue y DS en `lab.` en ese momento. Ábrela en tu computadora con `tar -xzf groupNN-….tar.gz`. La página no la restaura: si quieres recuperar un archivo, cópialo de vuelta desde la terminal del nodo.
- **Clic en el nombre de un nodo** abre una terminal en una pestaña nueva: una shell de `root` en ese nodo. Puedes abrir varias a la vez, una por nodo.
- **Guía**, arriba a la derecha, abre en una pestaña nueva la guía del escenario que el instructor activó (ver "Los escenarios", más abajo), con los nombres y las direcciones de tu grupo ya puestos. Desde ella llegas también a este capítulo. Los bloques de comandos tienen un botón **Copiar comandos**, que copia solo los comandos, sin el `#` del prompt ni la salida.
- La pestaña **Registrador** es el panel de "registrador" de tu zona en `lab.`, con dos partes: **Servidores de nombres**, los NS y el glue con que `lab.` delega tu zona (lo usas en el módulo 6), y **DS**, para publicar y quitar los DS de tu zona (lo usas en el módulo 4).

Dos cosas a tener en cuenta con las terminales:

- **Cerrar la pestaña termina la shell** y todo lo que estaba corriendo en ella. Si dejas algo largo corriendo (un `tcpdump`, un `journalctl -f`), deja la pestaña abierta.
- Para copiar, selecciona el texto con el mouse; para copiar y pegar usa el menú contextual del navegador (clic derecho) o, en macOS, `Cmd+C` y `Cmd+V`. `Ctrl+C` en la terminal interrumpe el comando, como siempre.

## Los escenarios

Cada sesión de laboratorio es un **escenario**: una guía y un punto de partida. El instructor elige el escenario de la sesión, y el laboratorio prepara los nodos de todos los grupos para que empiecen donde empieza la guía. Por ejemplo, el laboratorio de firma empieza con la zona ya servida por un primario y dos secundarios con TSIG, porque eso no es lo que enseña.

| Escenario | Capítulo | Punto de partida |
| --- | --- | --- |
| Laboratorio libre | este capítulo | Nodos en blanco: BIND instalado y corriendo, sin zonas |
| Transferencias seguras con TSIG | 09 | Nodos en blanco |
| Firma de la zona y publicación del DS | 10 | La zona de tu grupo con primario y secundarios (el final del capítulo 09) |
| Hidden signer: el camino completo | 11 | Nodos en blanco: la zona con TSIG, la firma, el DS y el hidden signer, en una sesión |

Un escenario que no empieza en blanco abre su capítulo con "Comprueba el punto de partida": unos pasos para ver qué preparó el laboratorio y confirmar que funciona antes de seguir.

**Guía**, en la página, muestra siempre el capítulo del escenario activo. Cuando el instructor cambia de escenario, los nodos de todos los grupos vuelven a empezar: lo que configuraste en el escenario anterior se reemplaza por el punto de partida del nuevo (antes se guarda una copia de seguridad), y la página avisa del cambio. Si tu grupo rompe algo y quiere empezar de nuevo, **Volver al inicio del escenario**, en **Nodos**, lo devuelve al punto de partida, sin tocar a los demás grupos.

## Antes de empezar: qué cambia respecto del libro

Los nodos son Ubuntu 24.04 con BIND 9.18 y systemd, igual que los servidores del libro, así que `systemctl`, `journalctl -u named`, `rndc` y las rutas de `/etc/bind` funcionan como en el texto. Lo que cambia:

| En el libro | En el laboratorio |
| --- | --- |
| `example.com` | `groupNN.lab.` |
| `192.0.2.1`, `.2`, `.3` | `10.53.G.10`, `.11`, `.12` (tus tres nodos autoritativos) |
| `ns1`, `ns2`, `ns3.example.com` | `ns0`, `ns1`, `ns2.groupNN.lab.` (ya delegados en `lab.`) |
| `sudo …` | No hace falta: en la terminal ya eres `root`. |
| Instalar BIND (`apt install bind9 …`) | Ya está instalado y corriendo, con la configuración de Ubuntu sin tocar. `rndc` ya funciona en cada nodo. |
| Archivo de zona en `/etc/bind/db.example.com` | En `/var/lib/bind/db.groupNN.lab`. Con firma inline (módulo 4), `named` escribe archivos junto al de la zona (`.signed`, `.jnl`), y no puede escribir en `/etc/bind`: falla con `permission denied`. `/var/lib/bind` es el directorio que Ubuntu prevé para eso. |
| AppArmor | No está activo dentro de los containers; los errores de AppArmor del módulo 3 no aparecen. |
| Delegación y glue en el padre | Ya están hechos para `ns0`, `ns1` y `ns2`. Los cambias, y publicas el DS, en la pestaña **Registrador** de la página. |
| `rndc reload example.com` tras activar la política | `rndc reconfig`: un cambio en `named.conf.local` no se aplica recargando solo la zona. |
| `rndc signing -list` | `rndc dnssec -status groupNN.lab` (con `dnssec-policy`, BIND rechaza `signing -list`). |
| `dnssec-verify … example.com.signed` | `rndc sync` primero y `-I raw` (ver el capítulo 10). |
| `delv @127.0.0.1 …` | `delv-lab @10.53.0.1 …` (ver "Validar con `delv-lab`", más abajo). |
| `allow-query { none; }` produce un timeout | Produce `status: REFUSED`. Un timeout requeriría además un firewall. |

Si `apt install` responde `Unable to locate package`, corre `apt update` primero.

## Validar con `delv-lab`

`lab.` no está en la raíz real de internet, así que `delv` no puede validarla con su ancla de confianza incorporada (la de la raíz). En cada nodo hay un comando `delv-lab`, que es `delv` con dos opciones agregadas:

- `-a /etc/dnslab/lab-anchor.conf`: usa como ancla de confianza el DS de la clave de `lab.`, que el master publica en ese archivo.
- `+root=lab`: trata a `lab.` como la cima de la cadena, en lugar de la raíz.

Siempre se consulta al master (`@10.53.0.1`): `delv` necesita un servidor que resuelva recursivamente, y tus nodos solo responden por su propia zona.

El laboratorio de firma (capítulo 10) recorre la cadena paso a paso con `+vtrace` y la rompe a propósito.

## Si algo se rompe

- **BIND no arranca o no toma un cambio**: `named-checkconf` y `named-checkzone` muestran el archivo y la línea del error. Después, `systemctl status bind9` y `journalctl -u named -e`.
- **Un nodo no responde o la terminal no abre**: usa **Reiniciar** en la página. Si sigue mal, **Detener** e **Iniciar**.
- **Empezar de nuevo**: **Volver al inicio del escenario**, en **Nodos**, devuelve tus nodos y tus registros en `lab.` al punto de partida, sin tocar a los demás grupos. Lo que configuraste en los nodos se pierde, pero queda en la copia de seguridad que se guarda antes: descárgala en **Copias de seguridad**.
- **Lo que configuraste no se pierde** al reiniciar o detener un nodo: `/etc/bind`, `/var/cache/bind` y `/var/lib/bind` viven fuera del container. El instructor además puede hacer copias de seguridad de todos los nodos, claves incluidas.
- **`dig` sin `@` no resuelve nada**: el resolver es el master; si no responde, avisa al instructor.

## Resumen

| Tarea | Dónde | Cómo |
| --- | --- | --- |
| Leer la guía del escenario | Página del laboratorio | **Guía** |
| Abrir una terminal | Página del laboratorio | Clic en el nombre del nodo |
| Recargar BIND | En el nodo | `named-checkconf && rndc reload` |
| Recuperar un nodo | Página del laboratorio | **Reiniciar** |
| Empezar el escenario de nuevo | Página, pestaña **Nodos** | **Volver al inicio…**, **Sí, volver al inicio** |
| Descargar el trabajo de tu grupo | Página, pestaña **Nodos** | **Copias de seguridad**, el enlace de la copia |
| Publicar o quitar el DS | Página, pestaña **Registrador**, **DS** | Pegar la salida de `dnssec-dsfromkey`; **Quitar** |
| Cambiar NS y glue en `lab.` | Página, pestaña **Registrador**, **Servidores de nombres** | Un servidor por línea, con sus direcciones; **Guardar delegación** |
| Ver el estado de las claves | `groupNN-0` | `rndc dnssec -status groupNN.lab` |
| Validar de punta a punta | Cualquier nodo | `delv-lab @10.53.0.1 nombre.groupNN.lab A` |
| Ver la cadena de confianza | Cualquier nodo | `delv-lab … +vtrace` |

- Cada grupo tiene cuatro nodos BIND: tres autoritativos, `groupNN-0/1/2`, en `10.53.G.10–12`, y su resolver, `groupNN-3`, en `10.53.G.13`; el master `10.53.0.1` es la zona padre `lab.`, el resolver validador y la salida a internet.
- Los archivos de zona van en `/var/lib/bind`, para que la firma inline pueda escribir junto a ellos.
- El DS se publica en la página, como en el panel de un registrador; `delv-lab` y `+vtrace` muestran la cadena desde el ancla de `lab.` hasta tus datos.
