# 11 - Laboratorio: hidden signer

Este laboratorio recorre el camino completo de los módulos 3, 4 y 6, en una sola sesión: desde nodos en blanco hasta una zona firmada cuyo servidor de firma deja de ser público, y solo los secundarios responden por ella. Cómo entrar al laboratorio y la página están en el capítulo 08.

Como en el capítulo 08, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su primer nodo es `10.53.3.10`.

## Objetivo y punto de partida

Al empezar, tus tres nodos autoritativos están en blanco (`groupNN-3`, el resolver, no se usa en este escenario): BIND instalado y corriendo, sin zonas, y `lab.` delega tu zona a `ns0`, `ns1` y `ns2`. El recorrido tiene dos partes:

1. **La zona firmada** (pasos 1 a 11): un primario y dos secundarios con TSIG y NOTIFY, la firma con KASP en el primario y el DS publicado en `lab.`. Son los mismos pasos de los capítulos 09 y 10, sin sus ejercicios; allí están explicados con más detalle.
2. **El hidden signer** (pasos 1 a 5 de la parte 2): el primario sigue firmando, pero deja de ser público.

Al terminar la parte 1, `delv-lab @10.53.0.1 www.groupNN.lab A` dice `fully validated`: es el punto de partida de la parte 2.

## Parte 1: la zona firmada

### 1. Opciones de seguridad en los tres nodos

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

### 2. La zona primaria en `groupNN-0`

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

### 3. La clave TSIG, en los tres nodos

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

### 4. Declarar la zona en el primario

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

### 5. Los secundarios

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

### 6. Probar NOTIFY, AXFR y TSIG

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

### 7. Directorio de claves y política

En `groupNN-0`:

```
# mkdir -p /etc/bind/keys/groupNN.lab
# chown bind:bind /etc/bind/keys/groupNN.lab
```

Agrega la `dnssec-policy` del módulo 4 al final de `/etc/bind/named.conf.options`, **fuera** del bloque `options { … };`:

```
dnssec-policy "operadores" {
    keys {
        ksk lifetime unlimited algorithm ecdsap256sha256;
        zsk lifetime P90D algorithm ecdsap256sha256;
    };

    dnskey-ttl PT1H;
    publish-safety PT1H;
    retire-safety PT1H;
    signatures-refresh P5D;
    signatures-validity P2W;
    signatures-validity-dnskey P2W;
    max-zone-ttl P1D;
    purge-keys P90D;
};
```

### 8. Activar la firma inline

En `/etc/bind/named.conf.local` de `groupNN-0`, agrega tres líneas a la zona:

```
zone "groupNN.lab" {
    type primary;
    file "/var/lib/bind/db.groupNN.lab";
    key-directory "/etc/bind/keys/groupNN.lab";
    dnssec-policy "operadores";
    inline-signing yes;

    allow-transfer { key transfer-key; };
    also-notify { 10.53.G.11; 10.53.G.12; };
    notify yes;
};
```

```
# named-checkconf
# rndc reconfig
# journalctl -u named --since "1 min ago" | grep groupNN
# ls /etc/bind/keys/groupNN.lab/ /var/lib/bind/
# rndc dnssec -status groupNN.lab
```

Ojo con el comando de recarga: cambiaste la **configuración** de la zona (`named.conf.local`), no sus datos, así que hace falta `rndc reconfig` (o `rndc reload` sin nombre de zona). `rndc reload groupNN.lab` solo vuelve a leer el archivo de zona: responde `zone reload up-to-date`, la política no se aplica, y `rndc dnssec -status` dice `Zone does not have dnssec-policy`.

En el directorio de claves vas a ver dos claves, cada una con sus archivos `.key`, `.private` y `.state` (el estado de KASP del que habla el módulo 6). En `/var/lib/bind/`, junto a tu archivo de zona, aparecen `db.groupNN.lab.signed` y los journals: esos son los archivos que `named` no habría podido crear en `/etc/bind`.

### 9. Verificar la firma

```
# dig @127.0.0.1 groupNN.lab DNSKEY +dnssec +multiline
# dig @127.0.0.1 www.groupNN.lab A +dnssec
# dig @10.53.G.11 www.groupNN.lab A +dnssec
```

La tercera consulta va a un secundario: sirve la zona firmada sin que hayas tocado su configuración.

`dnssec-verify` revisa el archivo firmado. Dale a `named` un minuto para terminar de firmar la zona completa (antes de eso, `dnssec-verify` responde `No valid NSEC/NSEC3 chain`). Luego, `rndc sync` vuelca los cambios pendientes del journal al archivo, que además está en formato binario (`-I raw`):

```
# rndc sync groupNN.lab
# dnssec-verify -I raw -o groupNN.lab /var/lib/bind/db.groupNN.lab.signed
...
Zone fully signed:
Algorithm: ECDSAP256SHA256: KSKs: 1 active, 0 stand-by, 0 revoked
                            ZSKs: 1 active, 0 stand-by, 0 revoked
```

Y `delv`, con la variante del laboratorio:

```
# delv-lab @10.53.0.1 www.groupNN.lab A
```

Responde `; unsigned answer`: la zona está firmada y es consistente, pero `lab.` no tiene un DS que certifique tu KSK. Es el "eslabón roto" del módulo 4.

### 10. Publicar el DS en `lab.`

Genera el DS a partir de la KSK. Para encontrar su archivo, busca el comentario que BIND pone en cada `.key`:

```
# grep -l "key-signing" /etc/bind/keys/groupNN.lab/*.key
/etc/bind/keys/groupNN.lab/KgroupNN.lab.+013+54915.key
# dnssec-dsfromkey /etc/bind/keys/groupNN.lab/KgroupNN.lab.+013+54915.key
groupNN.lab. IN DS 54915 13 2 A94C3B1F…
```

(El key tag, `54915` en el ejemplo, es distinto en cada grupo.)

En la página del laboratorio, en la parte **DS** de la pestaña **Registrador**, pega esa línea completa y presiona **Publicar DS**. El panel funciona como el de un registrador: revisa que el DS sea para tu zona y que el digest tenga el formato correcto, lo publica en `lab.` y lo muestra en la tabla. Compruébalo con DNS:

```
# dig +norec @10.53.0.1 groupNN.lab DS
```

### 11. La cadena completa

```
# dig www.groupNN.lab A +dnssec
# delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
```

`dig` muestra el flag `ad` (el resolver del master validó la respuesta) y `delv-lab` dice `fully validated`. La cadena de confianza del módulo 1 está completa: ancla de `lab.` → `lab.` → `groupNN.lab.`

## Parte 2: el hidden signer

Objetivo: `groupNN-0` sigue firmando, pero deja de ser público: sale del conjunto NS de la zona y de la delegación en `lab.`, y deja de responder consultas. `groupNN-1` y `groupNN-2` quedan como los únicos servidores públicos.

En el libro, `ns1` pasa a ser el signer y se agrega un `ns3` nuevo. En el laboratorio, `ns1` y `ns2` ya son secundarios desde la primera parte, así que el cambio es más simple: `ns0` pasa a llamarse `signer` y sale de la delegación.

| Nodo | Antes | Después |
| --- | --- | --- |
| `groupNN-0` (`10.53.G.10`) | `ns0`, primario público | `signer`, firma y transfiere, no responde consultas |
| `groupNN-1` (`10.53.G.11`) | `ns1`, secundario | `ns1`, público, sin cambios de rol |
| `groupNN-2` (`10.53.G.12`) | `ns2`, secundario | `ns2`, público, sin cambios de rol |

### 1. Archivo de zona: sale `ns0`, el SOA apunta al signer

En `groupNN-0`, edita la fuente sin firmar `/var/lib/bind/db.groupNN.lab` (con firma inline, es la que sigues editando a mano) y sube el serial:

```zone
$TTL 3600
groupNN.lab.        IN  SOA   signer.groupNN.lab. admin.groupNN.lab. (
                                     2026112801 ; serial
                                     3600       ; refresh
                                     600        ; retry
                                     1209600    ; expire
                                     3600 )     ; minimum
groupNN.lab.        IN  NS    ns1.groupNN.lab.
groupNN.lab.        IN  NS    ns2.groupNN.lab.
ns1.groupNN.lab.    IN  A     10.53.G.11
ns1.groupNN.lab.    IN  AAAA  fd53::G:11
ns2.groupNN.lab.    IN  A     10.53.G.12
ns2.groupNN.lab.    IN  AAAA  fd53::G:12
www.groupNN.lab.    IN  A     10.53.G.10
mail.groupNN.lab.   IN  A     10.53.G.10
```

Respecto del archivo de la parte 1 cambian el SOA (`signer` en lugar de `ns0`), el serial, y salen el NS de `ns0` y sus direcciones. Los demás registros quedan.

```
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
# rndc reload groupNN.lab
# dig @10.53.G.11 groupNN.lab NS +short
```

Los secundarios reciben la zona nueva, ya firmada, por NOTIFY. Por ahora `lab.` todavía delega a los tres: es el paso 1 del procedimiento del módulo 6 ("durante la transición, el padre delega a todos").

### 2. Los públicos: aceptar NOTIFY solo del signer

En `groupNN-1` y `groupNN-2`, agrega dentro de `options { … };` en `/etc/bind/named.conf.options`:

```
	allow-notify { 10.53.G.10; };
```

y recarga con `named-checkconf && rndc reload`.

Desde ahora, el log de `ns1` y `ns2` muestra `refused notify from non-primary` para algunos avisos: los del otro secundario (como en el capítulo 09) y los que el signer manda por IPv6, porque los secundarios conocen a su primario por su dirección IPv4 (`primaries { 10.53.G.10 … }`). Es normal: el aviso por IPv4 llega y la transferencia se hace.

### 3. Quitar `ns0` de la delegación en `lab.`

Antes de tocar el padre, confirma que los dos públicos sirven la zona firmada:

```
# dig @10.53.G.11 www.groupNN.lab A +dnssec +short
# dig @10.53.G.12 www.groupNN.lab A +dnssec +short
```

Después, en la página del laboratorio, en la parte **Servidores de nombres** de la pestaña **Registrador**, borra la línea de `ns0` y deja las otras dos:

```
ns1.groupNN.lab. 10.53.G.11 fd53::G:11
ns2.groupNN.lab. 10.53.G.12 fd53::G:12
```

y presiona **Guardar delegación**. La página reemplaza la delegación completa en una sola actualización: los NS y el glue de `ns0` salen de `lab.`. (Si la página responde que el laboratorio se creó antes de poder cambiar la delegación, pídele al instructor que lo habilite.) El botón **Valores iniciales** vuelve a cargar `ns0`, `ns1` y `ns2`, por si quieres deshacer el cambio.

```
# dig +norec @10.53.0.1 groupNN.lab NS
```

La referencia de `lab.` ahora lista solo `ns1` y `ns2`, igual que el conjunto NS de la zona.

### 4. Ocultar el signer

En `groupNN-0`, agrega dentro de `options { … };`:

```
	allow-query { none; };
```

y recarga con `named-checkconf && rndc reload`. El signer sigue firmando, notificando y transfiriendo a `ns1` y `ns2`; lo único que deja de hacer es responder consultas.

### 5. Verificar

```
# dig @10.53.G.11 www.groupNN.lab A +dnssec +short    # ns1: responde firmado
# dig @10.53.G.12 www.groupNN.lab A +dnssec +short    # ns2: responde firmado
# dig @10.53.G.10 www.groupNN.lab A                    # el signer
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, …
# delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
```

El signer responde `REFUSED`, no un timeout como en el libro: `allow-query` hace que BIND rechace la consulta, pero el paquete sigue llegando a `named`. Para que ni siquiera llegue hace falta un firewall, la "primera capa" de las buenas prácticas del módulo 6.

La validación no cambió: el DS en `lab.` sigue apuntando a la misma KSK, que nunca salió del signer.

Para comprobar que el signer sigue a cargo, aunque no responda consultas, agrega en `groupNN-0` al final de `/var/lib/bind/db.groupNN.lab` la línea

```zone
nuevo.groupNN.lab.  IN  A     10.53.G.10
```

cambia el serial de `2026112801` a `2026112802`, y recarga la zona:

```
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
# rndc reload groupNN.lab
# dig @10.53.G.11 nuevo.groupNN.lab A +dnssec +short
# dig @10.53.G.12 nuevo.groupNN.lab A +dnssec +short
```

En unos segundos, `ns1` y `ns2` responden el registro nuevo, firmado: el signer lo firmó y se lo transfirió, aunque nadie más puede consultarlo.

