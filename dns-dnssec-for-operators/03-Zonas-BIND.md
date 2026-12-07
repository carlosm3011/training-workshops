# 03 - Zonas autoritativas con BIND

Hasta ahora vimos DNSSEC en abstracto: qué problema resuelve y qué registros usa. Antes de firmar nada hace falta un servidor autoritativo funcionando. Este módulo levanta ese servidor con BIND 9 sobre Ubuntu — sin firma todavía, eso es el [módulo 4](04-Firmando-con-BIND-y-KASP.md).

**Los nombres y las direcciones de los ejemplos.** Desde este módulo hasta el 6, los ejemplos usan los del laboratorio del curso ([capítulo 08](08-Guia-del-Laboratorio.md)), para que puedas seguirlos tal cual en tus nodos. **`NN`** es tu número de grupo con dos dígitos (`01`, `02` …) y **`G`** el mismo número sin el cero a la izquierda: el grupo 3 tiene la zona `group03.lab.` y su primer servidor es `10.53.3.10`.

| Servidor | Nombre | IPv4 | IPv6 | Rol en los módulos 3 a 5 |
| --- | --- | --- | --- | --- |
| `groupNN-0` | `ns0.groupNN.lab.` | `10.53.G.10` | `fd53::G:10` | primario (desde el módulo 4, además firma) |
| `groupNN-1` | `ns1.groupNN.lab.` | `10.53.G.11` | `fd53::G:11` | secundario |
| `groupNN-2` | `ns2.groupNN.lab.` | `10.53.G.12` | `fd53::G:12` | secundario |

La zona padre es `lab.`, un TLD que solo existe en el laboratorio, servido por el master (`10.53.0.1`), que además es el resolver validador del laboratorio. Fuera del laboratorio, reemplaza `groupNN.lab.` por tu zona, las direcciones por las de tus servidores, y `lab.` por el TLD de tu dominio.

## Instalando BIND 9 en Ubuntu

```
$ sudo apt update
$ sudo apt install bind9 bind9utils bind9-dnsutils
```

- `bind9` — el propio servidor (`named`).
- `bind9utils` — herramientas de administración: `rndc`, `named-checkzone`, `named-checkconf`, `dnssec-*` (estas últimas se usan recién en el módulo 4).
- `bind9-dnsutils` — `dig`, `nslookup`, `delv`.

Verificación básica:

```
$ named -v
BIND 9.18.39-0ubuntu0.24.04.9-Ubuntu (Extended Support Version) <id:>

$ systemctl status bind9
● named.service - BIND Domain Name Server
     Active: active (running)
```

Un detalle propio de Ubuntu: BIND corre bajo AppArmor con un perfil que restringe a qué directorios puede acceder `named` (por defecto `/etc/bind`, `/var/cache/bind`, `/var/lib/bind`). Si más adelante mueves zonas a otra ruta, hay que actualizar el perfil (`/etc/apparmor.d/usr.sbin.named`) o vas a ver errores de permiso que no aparecen en `named.conf` sino en el log de AppArmor (`journalctl -k | grep apparmor`).

## Repaso del layout de configuración en Ubuntu

Ubuntu separa la configuración de BIND en varios archivos, todos bajo `/etc/bind/`:

| Archivo | Contenido |
| --- | --- |
| `named.conf` | Solo tres líneas `include` hacia los archivos de abajo — no se edita directamente |
| `named.conf.options` | Opciones globales del servidor: recursión, listen-on, forwarders, etc. |
| `named.conf.local` | Donde se declaran las zonas propias (lo que vamos a editar en este módulo) |
| `named.conf.default-zones` | Zonas que Ubuntu preconfigura: `localhost`, reversa de loopback, `root.hints` |

```mermaid
graph LR
    NC["named.conf"] --> OPT["named.conf.options"]
    NC --> LOC["named.conf.local"]
    NC --> DEF["named.conf.default-zones"]
```

Los datos viven aparte de la configuración, en dos directorios con usos distintos:

- `/var/lib/bind/` — los archivos de zona de los que el servidor es **primario**. `named` necesita escribir junto a ellos: journals (`.jnl`) y, con la firma inline del módulo 4, la copia firmada. `/etc/bind`, en cambio, es de `root:bind` con permisos `2755`: `named` lo puede leer pero no escribir en él.
- `/var/cache/bind/` — el directorio de trabajo (`directory` en `named.conf.options`): ahí van las zonas transferidas desde un primario, que el secundario puede volver a pedir cuando quiera.
- `/etc/bind/rndc.key` — clave usada por `rndc` (la herramienta de control remoto de `named`) para autenticarse contra el servidor. Detalle de configuración y errores comunes, a continuación.

## Configurando rndc

`rndc` es el canal por el que se le habla a `named` en caliente (`reload`, `retransfer`, `freeze`, etc.) — no es un simple wrapper de línea de comandos, es un cliente que se conecta por TCP (puerto 953 por defecto) a un canal de control separado del propio DNS, autenticado con una clave compartida en vez de usuario/contraseña. Vale la pena mirarlo de cerca antes de depender de él, porque en la práctica es de lo primero que falla en una instalación nueva.

**Qué trae Ubuntu por defecto.** El paquete `bind9` genera la clave automáticamente al instalarse (`/etc/bind/rndc.key`), y `named` la usa sin que haga falta incluirla en `named.conf`:

```
$ cat /etc/bind/named.conf
include "/etc/bind/named.conf.options";
include "/etc/bind/named.conf.local";
include "/etc/bind/named.conf.default-zones";
```

Si no declaras un bloque `controls` explícito en `named.conf.options`, `named` abre igual, por comportamiento por defecto, un canal de control en `127.0.0.1:953` usando esa clave. Por eso `rndc reload` local suele andar apenas instalado el paquete — pero "andar" acá tiene requisitos que no siempre están cubiertos:

```
$ ls -l /etc/bind/rndc.key
-rw-r----- 1 bind bind 100 ago  4 10:00 /etc/bind/rndc.key
```

El archivo es legible solo por el usuario y el grupo `bind` (y por `root`). Si corres `rndc` como un usuario normal sin `sudo`, va a fallar — y el mensaje de error no dice "permiso denegado", dice algo más genérico:

```
$ rndc reload
rndc: connection to remote host closed
This may indicate that
* the remote server is using an older/higher version of rndc protocol,
* this host is not authorized to connect,
* the clocks are not synchronized, or
* the connection key is invalid.
```

Ese mismo mensaje aparece por varias causas distintas, en orden de probabilidad cuando algo que "debería andar solo" no anda:

1. **Falta de permisos para leer la clave** — el caso más común. Solución: `sudo rndc reload`, o agregar el usuario al grupo `bind` (`sudo usermod -aG bind $USER`, requiere volver a loguear).
2. **Reloj desincronizado** — `rndc` firma el mensaje con timestamp; un desfase grande entre cliente y servidor invalida la firma aunque la clave sea correcta. Si lo anterior no era el problema, revisar `timedatectl`.
3. **La clave de `named.conf` y la de quien corre `rndc` no coinciden** — típicamente porque alguien regeneró `/etc/bind/rndc.key` a mano, o editó el bloque `controls`/`key`, y quedó desactualizado en un lado.

**Regenerar la clave** (por ejemplo, para pasar del HMAC-MD5 que trae por defecto en instalaciones viejas a algo más fuerte):

```
$ sudo rndc-confgen -a -A hmac-sha256
$ sudo systemctl restart bind9
```

`rndc-confgen -a` sobreescribe `/etc/bind/rndc.key` directamente — no hace falta tocar `named.conf.options` a mano si vas a seguir controlando el servidor solo desde localhost.

**Habilitar rndc desde otra máquina.** Este es el caso que hace falta si quieres, por ejemplo, correr el `rndc retransfer` de la próxima sección en un secundario desde el primario, o desde un host de administración: el canal de control, por default, solo escucha en loopback. Nada externo puede hablarle a `named` aunque tenga la clave correcta — hay que declarar `controls` explícitamente en `named.conf.options` **del servidor que se quiere controlar**. Por ejemplo, en `ns1` (`10.53.G.11`), para controlarlo desde `ns0` (`10.53.G.10`):

```
include "/etc/bind/rndc.key";

controls {
    inet 127.0.0.1 port 953 allow { localhost; } keys { "rndc-key"; };
    inet 10.53.G.11 port 953
        allow { 10.53.G.10; } keys { "rndc-key"; };
};
```

Dos detalles: al declarar `controls`, el canal por defecto de `127.0.0.1` deja de existir, así que la primera línea `inet` lo vuelve a abrir; y la clave ya no se carga sola, así que hay que incluir `rndc.key` (si no, `named-checkconf` responde `unknown key 'rndc-key'`).

Y en la máquina desde la que se va a correr `rndc` hace falta un `/etc/bind/rndc.conf` — que Ubuntu no genera por default, hay que crearlo:

```
# /etc/bind/rndc.conf
key "rndc-key" {
    algorithm hmac-sha256;
    secret "misma-clave-base64-que-en-rndc.key==";
};

options {
    default-server 10.53.G.11;
    default-key "rndc-key";
};
```

El secreto tiene que ser textualmente el mismo que en el `/etc/bind/rndc.key` del servidor controlado. Con esto, `rndc -s 10.53.G.11 status` ya no depende de un `rndc.key` local — usa lo declarado en `rndc.conf`. Ojo: con `rndc.conf` presente, `rndc` lo usa en lugar de `rndc.key` también para el servidor local (lo avisa con un `WARNING: key file (/etc/bind/rndc.key) exists, but using default configuration file`), así que `default-server` decide a quién le habla un `rndc` sin `-s`.

## Crear una zona autoritativa primaria

En `named.conf.local` de `ns0`:

```
zone "groupNN.lab" {
    type primary;
    file "/var/lib/bind/db.groupNN.lab";
};
```

(En versiones viejas de BIND — y en gran parte de la documentación dando vueltas — vas a ver `type master;` en vez de `type primary;`. Son sinónimos; `primary`/`secondary` es la terminología actual.)

Archivo de zona `/var/lib/bind/db.groupNN.lab`, con la misma estructura que el `example.com` que vimos sin firmar en el módulo 1:

```zone
$TTL 3600
groupNN.lab.        IN  SOA   ns0.groupNN.lab. admin.groupNN.lab. (
                                     2026112701 ; serial
                                     3600       ; refresh
                                     600        ; retry
                                     1209600    ; expire
                                     3600 )     ; minimum
groupNN.lab.        IN  NS    ns0.groupNN.lab.
groupNN.lab.        IN  NS    ns1.groupNN.lab.
groupNN.lab.        IN  NS    ns2.groupNN.lab.
ns0.groupNN.lab.    IN  A     10.53.G.10
ns0.groupNN.lab.    IN  AAAA  fd53::G:10
ns1.groupNN.lab.    IN  A     10.53.G.11
ns1.groupNN.lab.    IN  AAAA  fd53::G:11
ns2.groupNN.lab.    IN  A     10.53.G.12
ns2.groupNN.lab.    IN  AAAA  fd53::G:12
www.groupNN.lab.    IN  A     10.53.G.10
```

El archivo va en `/var/lib/bind/`, no en `/etc/bind/`: en el módulo 4, `named` va a escribir la copia firmada y sus journals junto a él, y en `/etc/bind` falla con `permission denied`. Dale el archivo al usuario `bind`:

```
$ sudo chown bind:bind /var/lib/bind/db.groupNN.lab
```

Antes de recargar, validar sintaxis:

```
$ named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
zone groupNN.lab/IN: loaded serial 2026112701
OK

$ named-checkconf
```

`named-checkconf` sin salida es éxito. Si algo está mal, avisa con el archivo y número de línea exacto — conviene correrlo siempre antes de recargar, cuesta un segundo y evita tirar el servicio con una zona rota.

Recargar y confirmar que `named` la tomó:

```
$ sudo rndc reload
server reload successful

$ journalctl -u named --since "1 min ago" | grep groupNN
... zone groupNN.lab/IN: loaded serial 2026112701
```

## Verificar el funcionamiento con dig/drill

```
$ dig @127.0.0.1 www.groupNN.lab A +short
10.53.G.10

$ dig @127.0.0.1 groupNN.lab SOA +short
ns0.groupNN.lab. admin.groupNN.lab. 2026112701 3600 600 1209600 3600
```

`drill` (de `ldnsutils`, `apt install ldnsutils`) es una alternativa más compacta a `dig`, útil más adelante para inspeccionar DNSSEC:

```
$ drill @127.0.0.1 www.groupNN.lab A
;; ->>HEADER<<- opcode: QUERY, rcode: NOERROR, id: ...
;; ANSWER SECTION:
www.groupNN.lab.    3600    IN  A   10.53.G.10
```

Si cualquiera de los dos falla, revisar en este orden: `named-checkzone` (sintaxis), `systemctl status bind9` (¿está corriendo?), `journalctl -u named` (mensaje de error concreto), y por último si el puerto 53 está escuchando (`ss -lntu | grep :53`).

## Configurar una zona autoritativa secundaria

**Por qué usar un secundario.** Un único servidor autoritativo es un punto único de falla — si se cae o queda inalcanzable, nadie puede resolver la zona, sin importar cuán bien esté firmada o configurada. Las buenas prácticas (RFC 2182) piden al menos dos servidores autoritativos, en redes y, preferentemente, ubicaciones distintas, para que la caída de uno no tire la zona entera. Como beneficio adicional, servidores dispersos geográficamente acortan la latencia para resolvers cercanos y reparten la carga de consultas.

**Cómo se mantienen sincronizados.** Un secundario no tiene un archivo de zona editado a mano — lo obtiene y actualiza por **transferencia de zona** desde el primario, disparada por dos mecanismos que suelen combinarse:

- **Polling por SOA**: cada `refresh` segundos (el valor del SOA que vimos en el módulo 1), el secundario le pregunta al primario su serial actual. Si es mayor al que tiene guardado, inicia una transferencia.
- **NOTIFY**: el primario avisa proactivamente al secundario apenas cambia el serial, en vez de que este último tenga que esperar el próximo poll — lo configuramos más abajo con `also-notify`/`notify yes`, y acorta la propagación de minutos/horas a segundos.

**El rol de AXFR.** La transferencia en sí ocurre mediante **AXFR** ("Authoritative Transfer"), un tipo de consulta DNS distinto de una consulta normal (A, MX, etc.): en vez de UDP, va por **TCP** — porque la respuesta puede ser arbitrariamente grande, toda la zona en un solo intercambio, algo que UDP no soporta bien — y en vez de devolver un RRset puntual, devuelve **la zona completa**, como una secuencia de mensajes DNS que empieza y termina con el registro SOA (eso le indica al receptor dónde arranca y dónde termina la transferencia). Es el mecanismo que arma la copia inicial del secundario, y al que se recurre si en algún momento pierde sincronía — por ejemplo, si el journal de IXFR (la variante incremental, que solo transfiere los cambios desde el último serial conocido) no está disponible.

```mermaid
sequenceDiagram
    participant P as Primario
    participant S as Secundario

    Note over P: cambia un registro,<br/>sube el serial del SOA
    P->>S: NOTIFY (nuevo serial)
    S->>P: consulta SOA
    P-->>S: serial actual
    alt journal disponible
        S->>P: IXFR (desde último serial)
    else sin journal / primera transferencia
        S->>P: AXFR (zona completa)
    end
    P-->>S: RRsets de la zona
    Note over S: guarda copia local,<br/>actualiza su serial
```

En el `named.conf.local` de **cada secundario** (`ns1` y `ns2`):

```
zone "groupNN.lab" {
    type secondary;
    primaries { 10.53.G.10; };   // IP del servidor primario
    file "/var/cache/bind/groupNN.lab.secondary";
};
```

(`primaries` es el nombre actual del bloque; en configuraciones antiguas aparece como `masters`, mismo significado.)

El archivo `/var/cache/bind/groupNN.lab.secondary` se guarda en formato binario (`raw`), el formato por defecto de BIND para las zonas secundarias: carga más rápido, pero un `cat` muestra basura. Para ver la zona en texto, usa `dig … AXFR` (más abajo), o `named-compilezone -f raw -F text -o - groupNN.lab /var/cache/bind/groupNN.lab.secondary`.

**Los NS tienen que reflejar la topología real.** Fíjate que `10.53.G.11` y `10.53.G.12` — las IP de los secundarios — son las mismas que ya les dimos a `ns1` y `ns2.groupNN.lab.` en el archivo de zona del primario, al principio de este módulo. Eso no es casualidad: es el punto que hace que la alta disponibilidad primario/secundario funcione de verdad. Tener la zona sincronizada en un secundario no alcanza si nadie lo va a consultar — para eso, **cada servidor necesita su propio registro NS, declarado en dos lugares**:

1. **En el archivo de zona** — ya lo tenemos: `NS ns0`, `NS ns1` y `NS ns2`, cada uno con sus A y AAAA.
2. **En la zona padre** (registrador/TLD, cubierto al final de este módulo) — tiene que delegar a los tres, no solo al primario. Si el padre delega solo a `ns0`, `ns1` y `ns2` pueden estar perfectamente sincronizados y aun así ser irrelevantes: los resolvers nunca los van a descubrir, porque nunca les van a preguntar.

Sin los NS coherentes en ambos lugares, un "secundario" deja de ser alta disponibilidad real y pasa a ser, en el mejor de los casos, un respaldo manual que hay que promover a mano si el primario cae.

Con esto solo, la transferencia va a fallar — el primario, por defecto, no deja transferir la zona a nadie que no esté autorizado. Eso se resuelve en la sección siguiente.

Una vez habilitada la transferencia, confirmar en cada secundario:

```
$ sudo rndc retransfer groupNN.lab
$ ls -l /var/cache/bind/groupNN.lab.secondary
$ dig @127.0.0.1 groupNN.lab SOA +short
```

Para ver el AXFR en crudo, tal cual lo recibe el secundario (una vez habilitado el permiso en la sección siguiente, y con la clave TSIG):

```
$ dig -k /etc/bind/transfer-key.key @10.53.G.10 groupNN.lab AXFR
```

El serial debe coincidir con el del primario. Si no aparece el archivo, revisar `journalctl -u named` en el secundario — ahí BIND registra explícitamente por qué rechazó o no pudo completar la transferencia.

### Permitir AXFR/IXFR de forma segura y controlada

En el **primario**, dentro del bloque de la zona (o globalmente en `named.conf.options` si aplica a todas):

```
acl "secundarios" {
    10.53.G.11; 10.53.G.12;   // IP de los secundarios
};

zone "groupNN.lab" {
    type primary;
    file "/var/lib/bind/db.groupNN.lab";
    allow-transfer { key transfer-key; };
    also-notify { 10.53.G.11; 10.53.G.12; };
    notify yes;
};
```

`also-notify` + `notify yes` hacen que el primario avise a los secundarios apenas cambia el serial, en vez de esperar a que pregunten por su cuenta según el `refresh` del SOA.

Restringir por IP (`allow-transfer { secundarios; };`) es un mínimo, pero una IP se puede falsificar. Para autenticar de verdad, TSIG (Transaction Signature — una clave simétrica compartida entre primario y secundarios):

```
$ tsig-keygen transfer-key
key "transfer-key" {
	algorithm hmac-sha256;
	secret "base64...==";
};
```

Ese bloque se copia igual en los tres servidores — mejor en un archivo propio, legible solo por `root` y el grupo `bind` (por ejemplo `/etc/bind/transfer-key.key`, con `chmod 640`), incluido desde `named.conf.local` con `include "/etc/bind/transfer-key.key";` — y luego se referencia en `allow-transfer { key transfer-key; };` en el primario, y en el bloque `primaries` de cada secundario:

```
primaries { 10.53.G.10 key transfer-key; };
```

La elección entre AXFR e IXFR (vistas arriba) es automática: BIND prefiere IXFR si hay journal (`.jnl`) disponible, y solo recurre a AXFR completo si no lo hay — no hace falta configurar nada extra para que el secundario prefiera la incremental, es una negociación automática entre las dos partes. El `dig ... AXFR` manual sigue siendo útil para depurar o inspeccionar la zona completa, aunque el flujo normal en producción use IXFR la mayor parte del tiempo.

## Consideraciones de seguridad

### Prevenir la recursión no deseada

Un servidor autoritativo no debería resolver consultas recursivas para terceros. Mezclar los dos roles en la misma instancia es la fuente más común de servidores mal configurados (open resolvers), y agranda innecesariamente la superficie de ataque del servidor autoritativo. En `named.conf.options`:

```
options {
    recursion no;
    allow-recursion { none; };
    ...
};
```

Regla general: un servidor es **autoritativo** (responde solo por zonas que aloja) o **recursivo/resolver** (resuelve para clientes), nunca las dos cosas a la vez en producción. Con `recursion no`, una consulta por un nombre ajeno (`dig @10.53.G.10 www.lacnic.net A`) recibe `status: REFUSED`.

### Prevenir las respuestas tomadas de caché no deseadas

El cache poisoning (visto en el módulo 1) ataca específicamente a resolvers que cachean respuestas de terceros para reusarlas. Un servidor autoritativo con `recursion no` ya no arma ese tipo de caché — es la mitigación, y en BIND 9.18 la única que hace falta: sin recursión, `named` completa las secciones adicionales de una respuesta (glue, por ejemplo) solo con datos de las zonas que aloja.

Vas a ver en documentación vieja las opciones `additional-from-cache no;` y `additional-from-auth no;` para lo mismo. BIND las eliminó en la versión 9.12: en 9.18, `named-checkconf` las rechaza, así que no las copies.

### Prevenir las transferencias de zona no deseadas

En BIND 9.18, si no declaras `allow-transfer`, el valor por defecto es `any`: cualquiera puede descargar la zona completa con un simple `dig axfr`. Dos problemas: expone toda la zona de una (reconocimiento fácil para un atacante) y permite que un tercero se pare como secundario no autorizado.

Buena práctica: negar por defecto a nivel global, permitir solo por excepción a nivel de zona:

```
options {
    allow-transfer { none; };
};

zone "groupNN.lab" {
    ...
    allow-transfer { key transfer-key; };
};
```

Combinando ACL/TSIG (sección anterior) con este default-deny, solo los secundarios explícitamente autorizados —y autenticados— pueden transferir. Un AXFR sin la clave termina en `Transfer failed.`, y el log del servidor lo registra como `zone transfer 'groupNN.lab/AXFR/IN' denied`.

## Comentarios sobre configurar los NS en la zona padre

Publicar `NS ns0`, `ns1` y `ns2.groupNN.lab.` en la propia zona no alcanza: la zona **padre** (el registrador o el operador del TLD, según cómo esté delegado el dominio; en el laboratorio, `lab.`) necesita el mismo juego de NS para delegar correctamente. Dos puntos donde esto suele salir mal:

- **Glue records**: si el nombre del servidor NS está *dentro* de la zona que delega (`ns0.groupNN.lab.` para la zona `groupNN.lab.`), el padre necesita publicar también el registro A/AAAA de ese NS — si no, hay una referencia circular (para resolver `ns0.groupNN.lab.` hace falta preguntarle a `ns0.groupNN.lab.`). Esto se configura del lado del registrador, normalmente en una sección separada de "glue" o "servidores DNS" del panel de administración; en el laboratorio, en la pestaña **Registrador** de la página.
- **Coherencia de delegación**: el set de NS publicado en el padre y el publicado en la propia zona deben coincidir. Si difieren, es una delegación "lame" — algunos resolvers siguen la del padre, otros terminan confundidos, y el comportamiento puede ser inconsistente según qué servidor conteste primero.

Para ver lo que publica el padre, pregúntale sin recursión: `dig +norec @10.53.0.1 groupNN.lab NS` devuelve una **referencia**, con los NS en la sección AUTHORITY y el glue en ADDITIONAL.

Los cambios de NS en el padre suelen tardar en propagarse (TTL del propio registro NS/glue en el padre, más caché de resolvers ya en tránsito) — no es instantáneo, conviene planificarlo con margen si se está migrando de proveedor de DNS.

## Resumen

| Concepto | Qué logra |
| --- | --- |
| `rndc.key` + grupo `bind` | Autentica el control local de `named`; la causa más común de "rndc no anda" es no poder leer esta clave |
| `controls` + `rndc.conf` | Habilita y autentica el control remoto de `named` desde otro host |
| `type primary` / `type secondary` | Distingue quién tiene la copia autoritativa original de la zona |
| `/var/lib/bind` / `/var/cache/bind` | Zonas primarias, donde `named` puede escribir / zonas transferidas |
| `allow-transfer` + TSIG | Restringe y autentica quién puede copiar la zona completa |
| `also-notify` / `notify yes` | Los secundarios se enteran de cambios sin esperar el `refresh` del SOA |
| `recursion no` | Evita que el servidor autoritativo actúe como resolver abierto |
| Glue records en el padre | Rompe la referencia circular cuando el NS vive dentro de la propia zona |

- Un servidor autoritativo primario aloja el archivo de zona original; uno o más secundarios mantienen una copia sincronizada por AXFR/IXFR.
- Todo lo configurado acá es texto plano, sin firmar — cualquiera puede seguir modificando una respuesta en tránsito sin que el resolver lo note.
- Siguiente: [04-Firmando-con-BIND-y-KASP.md](04-Firmando-con-BIND-y-KASP.md) — firmar esta misma zona con KASP y publicar el DS en el padre.
