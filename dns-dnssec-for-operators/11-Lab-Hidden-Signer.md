# 11 - Laboratorio: hidden signer

Este laboratorio recorre el camino completo de los módulos 3, 4 y 6, en una sola sesión: desde nodos en blanco hasta una zona firmada cuyo servidor de firma deja de ser público, y solo los secundarios responden por ella. Cómo entrar al laboratorio y la página están en el capítulo 08.

Como en el capítulo 08, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su primer nodo es `10.53.3.10`.

## Objetivo y punto de partida

Al empezar, tus tres nodos están en blanco: BIND instalado y corriendo, sin zonas, y `lab.` delega tu zona a `ns0`, `ns1` y `ns2`. El recorrido tiene dos partes:

1. **La zona firmada**: un primario y dos secundarios con TSIG y NOTIFY, la firma con KASP en el primario y el DS publicado en `lab.`. Son los pasos de los capítulos 09 y 10; mientras este capítulo no los incluya, síguelos allí y vuelve aquí con la cadena de confianza completa (`delv-lab` dice `fully validated`).
2. **El hidden signer**, a partir de esa zona: los pasos de este capítulo.

Objetivo: `groupNN-0` sigue firmando, pero deja de ser público: sale del conjunto NS de la zona y de la delegación en `lab.`, y deja de responder consultas. `groupNN-1` y `groupNN-2` quedan como los únicos servidores públicos.

En el libro, `ns1` pasa a ser el signer y se agrega un `ns3` nuevo. En el laboratorio, `ns1` y `ns2` ya son secundarios desde la primera parte, así que el cambio es más simple: `ns0` pasa a llamarse `signer` y sale de la delegación.

| Nodo | Antes | Después |
| --- | --- | --- |
| `groupNN-0` (`10.53.G.10`) | `ns0`, primario público | `signer`, firma y transfiere, no responde consultas |
| `groupNN-1` (`10.53.G.11`) | `ns1`, secundario | `ns1`, público, sin cambios de rol |
| `groupNN-2` (`10.53.G.12`) | `ns2`, secundario | `ns2`, público, sin cambios de rol |

## 1. Archivo de zona: sale `ns0`, el SOA apunta al signer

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
```

```
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
# rndc reload groupNN.lab
# dig @10.53.G.11 groupNN.lab NS +short
```

Los secundarios reciben la zona nueva, ya firmada, por NOTIFY. Por ahora `lab.` todavía delega a los tres: es el paso 1 del procedimiento del módulo 6 ("durante la transición, el padre delega a todos").

## 2. Los públicos: aceptar NOTIFY solo del signer

En `groupNN-1` y `groupNN-2`, agrega dentro de `options { … };` en `/etc/bind/named.conf.options`:

```
	allow-notify { 10.53.G.10; };
```

y recarga con `named-checkconf && rndc reload`.

## 3. Quitar `ns0` de la delegación en `lab.`

Antes de tocar el padre, confirma que los dos públicos sirven la zona firmada:

```
# dig @10.53.G.11 www.groupNN.lab A +dnssec +short
# dig @10.53.G.12 www.groupNN.lab A +dnssec +short
```

Después, en la página del laboratorio, en **Servidores de nombres**, borra la línea de `ns0` y deja las otras dos:

```
ns1.groupNN.lab. 10.53.G.11 fd53::G:11
ns2.groupNN.lab. 10.53.G.12 fd53::G:12
```

y presiona **Guardar delegación**. La página reemplaza la delegación completa en una sola actualización: los NS y el glue de `ns0` salen de `lab.`. (Si la página responde que el laboratorio se creó antes de poder cambiar la delegación, pídele al instructor que lo habilite.) El botón **Valores iniciales** vuelve a cargar `ns0`, `ns1` y `ns2`, por si quieres deshacer el cambio.

```
# dig +norec @10.53.0.1 groupNN.lab NS
```

La referencia de `lab.` ahora lista solo `ns1` y `ns2`, igual que el conjunto NS de la zona.

## 4. Ocultar el signer

En `groupNN-0`, agrega dentro de `options { … };`:

```
	allow-query { none; };
```

y recarga con `named-checkconf && rndc reload`. El signer sigue firmando, notificando y transfiriendo a `ns1` y `ns2`; lo único que deja de hacer es responder consultas.

## 5. Verificar

```
# dig @10.53.G.11 www.groupNN.lab A +dnssec +short    # ns1: responde firmado
# dig @10.53.G.12 www.groupNN.lab A +dnssec +short    # ns2: responde firmado
# dig @10.53.G.10 www.groupNN.lab A                    # el signer
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, …
# delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
```

El signer responde `REFUSED`, no un timeout como en el libro: `allow-query` hace que BIND rechace la consulta, pero el paquete sigue llegando a `named`. Para que ni siquiera llegue hace falta un firewall, la "primera capa" de las buenas prácticas del módulo 6.

La validación no cambió: el DS en `lab.` sigue apuntando a la misma KSK, que nunca salió del signer. Para comprobar que el signer sigue a cargo, agrega un registro en `groupNN-0`, sube el serial, recarga, y consúltalo en `ns1` y `ns2`.

