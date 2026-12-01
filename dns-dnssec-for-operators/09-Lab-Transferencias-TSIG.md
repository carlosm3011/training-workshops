# 09 - Laboratorio: transferencias seguras con TSIG

Este laboratorio lleva al terreno la primera mitad del módulo 3: un servidor primario y dos secundarios para tu zona, con transferencias autenticadas con TSIG y NOTIFY. No hay DNSSEC todavía; eso viene en el laboratorio de firma.

Cómo entrar al laboratorio, la página, las terminales y las diferencias generales con el libro están en el capítulo 08 ("El laboratorio").

Como allí, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su primer nodo es `10.53.3.10`.

## Objetivo y punto de partida

Al empezar, tus tres nodos autoritativos están en blanco (`groupNN-3`, el resolver, no se usa en este escenario): BIND instalado y corriendo con la configuración de Ubuntu, sin zonas. `lab.` ya delega `groupNN.lab.` a `ns0`, `ns1` y `ns2.groupNN.lab.`, con el glue A y AAAA:

| Nodo | Nombre | IPv4 | IPv6 | Rol en este laboratorio |
| --- | --- | --- | --- | --- |
| `groupNN-0` | `ns0.groupNN.lab.` | `10.53.G.10` | `fd53::G:10` | primario |
| `groupNN-1` | `ns1.groupNN.lab.` | `10.53.G.11` | `fd53::G:11` | secundario |
| `groupNN-2` | `ns2.groupNN.lab.` | `10.53.G.12` | `fd53::G:12` | secundario |

Al terminar:

- `groupNN-0` sirve `groupNN.lab.` como primario; `groupNN-1` y `groupNN-2` la sirven como secundarios, con el mismo serial.
- El primario solo transfiere la zona a quien presenta la clave TSIG `transfer-key`, y avisa con NOTIFY a los secundarios cuando la zona cambia.
- Ningún nodo hace recursión, ni transfiere zonas sin la clave.
- El resolver del laboratorio resuelve `www.groupNN.lab.` siguiendo la delegación de `lab.`.

## 1. Opciones de seguridad en los tres nodos

En **cada uno** de los tres nodos, edita `/etc/bind/named.conf.options` (con `vim` o `nano`) y agrega dentro del bloque `options { … };` las tres líneas que el módulo 3 explica en "Consideraciones de seguridad". Sin los comentarios de Ubuntu, el archivo queda así:

```
options {
	directory "/var/cache/bind";
	dnssec-validation auto;
	listen-on-v6 { any; };

	recursion no;
	allow-recursion { none; };
	allow-transfer { none; };
};
```

Valida y recarga: `named-checkconf && rndc reload`.

`allow-transfer { none; }` es la regla por defecto para todas las zonas del servidor: más adelante, la zona del primario la abre solo para la clave TSIG.

## 2. La zona primaria en `groupNN-0`

Crea `/var/lib/bind/db.groupNN.lab`:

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

Los tres NS y sus direcciones coinciden con la delegación y el glue que `lab.` ya publica: es la "coherencia de delegación" del final del módulo 3.

En el laboratorio, las zonas van en `/var/lib/bind`, no en `/etc/bind` como en el libro: ahí `named` puede escribir archivos junto a la zona (journals y, en el laboratorio de firma, la copia firmada). Dale el archivo al usuario `bind` y revísalo:

```
# chown bind:bind /var/lib/bind/db.groupNN.lab
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
```

## 3. La clave TSIG, en los tres nodos

En `groupNN-0`, genera la clave en un archivo propio:

```
# tsig-keygen transfer-key > /etc/bind/transfer-key.key
# chown root:bind /etc/bind/transfer-key.key
# chmod 640 /etc/bind/transfer-key.key
# cat /etc/bind/transfer-key.key
```

Copia la salida del `cat` y crea el mismo archivo en `groupNN-1` y `groupNN-2`, pegando el contenido:

```
# cat > /etc/bind/transfer-key.key <<'EOF'
key "transfer-key" {
	algorithm hmac-sha256;
	secret "…el mismo secreto…";
};
EOF
# chown root:bind /etc/bind/transfer-key.key
# chmod 640 /etc/bind/transfer-key.key
```

La clave es un secreto compartido: quien la tiene puede pedir la zona completa. Por eso va en un archivo propio, legible solo por `root` y el grupo `bind`, y no dentro de `named.conf.local`.

En los tres nodos, inclúyela al principio de `/etc/bind/named.conf.local`:

```
include "/etc/bind/transfer-key.key";
```

## 4. Declarar la zona en el primario

En `groupNN-0`, agrega a `/etc/bind/named.conf.local`:

```
zone "groupNN.lab" {
    type primary;
    file "/var/lib/bind/db.groupNN.lab";
    allow-transfer { key transfer-key; };
    also-notify { 10.53.G.11; 10.53.G.12; };
    notify yes;
};
```

Valida, recarga y confirma:

```
# named-checkconf
# rndc reload
# journalctl -u named --since "1 min ago" | grep groupNN
# dig @127.0.0.1 groupNN.lab SOA +short
# dig @127.0.0.1 www.groupNN.lab A +short
```

## 5. Los secundarios

En `groupNN-1` y en `groupNN-2`, agrega a `/etc/bind/named.conf.local`:

```
zone "groupNN.lab" {
    type secondary;
    primaries { 10.53.G.10 key transfer-key; };
    file "/var/cache/bind/groupNN.lab.secondary";
};
```

Recarga y comprueba que transfirieron la zona:

```
# named-checkconf && rndc reload
# journalctl -u named --since "1 min ago" | grep -i transfer
# dig @127.0.0.1 groupNN.lab SOA +short
```

El serial tiene que ser el mismo que en el primario. El archivo `/var/cache/bind/groupNN.lab.secondary` está en formato binario (`raw`), el formato por defecto de BIND para las zonas secundarias; para verla en texto usa `dig … AXFR`, como en el paso siguiente.

## 6. Probar NOTIFY, AXFR y TSIG

**NOTIFY.** En `groupNN-0`, agrega al final de `/var/lib/bind/db.groupNN.lab` la línea

```zone
mail.groupNN.lab.   IN  A     10.53.G.10
```

cambia el serial de `2026112701` a `2026112702` y recarga solo la zona:

```
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
# rndc reload groupNN.lab
```

En pocos segundos los secundarios tienen el serial nuevo y el registro:

```
# dig @10.53.G.11 mail.groupNN.lab A +short
# dig @10.53.G.12 groupNN.lab SOA +short
```

En el log de un secundario (`journalctl -u named -f`, abierto antes de recargar) vas a ver el NOTIFY y la transferencia, normalmente IXFR. Si olvidas subir el serial, los secundarios reciben el NOTIFY pero no transfieren nada: para ellos la zona no cambió.

En ese mismo log aparece también `refused notify from non-primary`, con la dirección del otro secundario. No es un error: un secundario que recibe una versión nueva también avisa a los demás servidores NS de la zona, y el otro secundario descarta ese aviso porque solo acepta NOTIFY de su primario.

**AXFR sin clave.** Desde cualquier nodo, `dig @10.53.G.10 groupNN.lab AXFR` termina en `Transfer failed.`: el primario solo transfiere a quien presenta la clave. Prueba también contra uno de tus secundarios (`@10.53.G.11`), que tiene `allow-transfer { none; }`, y contra el primario de otro grupo.

**AXFR con clave.** `dig -k /etc/bind/transfer-key.key @10.53.G.10 groupNN.lab AXFR` muestra la zona completa, del SOA al SOA. La última línea antes del resumen es un registro `TSIG` con el nombre de la clave: la respuesta venía firmada, y `dig` verificó la firma con el mismo secreto (si no coincidiera, lo diría). En el log del primario, la transferencia aparece como `AXFR started: TSIG transfer-key`.

**AXFR con otra clave.** Una clave con el mismo nombre pero otro secreto no sirve:

```
# tsig-keygen transfer-key > /tmp/otra.key
# dig -k /tmp/otra.key @10.53.G.10 groupNN.lab AXFR
# rm /tmp/otra.key
```

La transferencia falla: `dig` muestra `BADSIG` en el registro TSIG de la respuesta y termina en `Transfer failed.`, y el log del primario (`journalctl -u named --since "1 min ago"`) dice `tsig verify failure (BADSIG)`. El nombre de la clave no alcanza: lo que autentica es el secreto. Compáralo con el AXFR sin clave, que el log registra como `zone transfer … denied`.

## 7. Tu zona, vista desde afuera

Hasta ahora consultaste cada servidor directamente. Ahora, el camino que sigue un resolver:

```
# dig +norec @10.53.0.1 groupNN.lab NS
# dig www.groupNN.lab A
```

La primera consulta, sin recursión, le pregunta a `lab.`: la respuesta es una **referencia** (sección AUTHORITY con tus tres NS, sección ADDITIONAL con el glue). La segunda va al resolver del master, que sigue esa delegación hasta tus servidores. La respuesta llega sin el flag `ad`: la zona no está firmada.

Tus servidores, en cambio, ya no resuelven para nadie: `dig @10.53.G.10 www.lacnic.net A` devuelve `status: REFUSED`, por el `recursion no` del paso 1.

## Resumen

| Qué | Dónde | Cómo se comprueba |
| --- | --- | --- |
| Sin recursión ni transferencias por defecto | `named.conf.options`, los tres nodos | `dig @10.53.G.1x www.lacnic.net` → `REFUSED`; AXFR a un secundario → `Transfer failed.` |
| Zona primaria | `groupNN-0`: `/var/lib/bind/db.groupNN.lab` y `named.conf.local` | `dig @10.53.G.10 groupNN.lab SOA` con el flag `aa` |
| Clave TSIG compartida | `/etc/bind/transfer-key.key`, los tres nodos, `root:bind` 640 | AXFR con `-k` funciona; sin clave o con otra clave, no |
| Secundarios | `groupNN-1` y `-2`: `named.conf.local`, zona en `/var/cache/bind` | mismo serial que el primario |
| NOTIFY | `also-notify` y `notify yes` en el primario | un cambio con serial nuevo llega a los secundarios en segundos |
| Delegación | `lab.` (ya hecha) | `dig www.groupNN.lab A` desde cualquier nodo |

Las ideas, en una línea cada una:

- Un secundario es una copia: solo sirve la zona que el primario le transfiere, y solo pide una transferencia nueva cuando el serial sube.
- TSIG autentica cada mensaje con un secreto compartido; restringir por dirección IP no alcanza cuando cualquiera en la red puede pedir la zona.
- `allow-transfer { none; }` global y una excepción por zona es más seguro que lo contrario: una zona nueva no queda abierta por olvido.
