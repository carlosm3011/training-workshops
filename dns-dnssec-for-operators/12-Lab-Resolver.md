# 12 - Laboratorio: un resolver recursivo seguro

Hasta ahora el libro miró DNSSEC desde el lado del que publica: firmar la zona, publicar el DS. Este laboratorio lo mira desde el otro lado, el del resolver que valida. Vas a armar el resolver recursivo de tu grupo en su cuarto nodo, `groupNN-3`: que resuelva solo para tu grupo, que valide DNSSEC con el ancla de la raíz y con la de `lab.`, y que valide tu propia zona firmada. Después lo rompes a propósito. Cómo entrar al laboratorio y la página están en el capítulo 08.

Como en el capítulo 08, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su resolver es `10.53.3.13`.

## Objetivo y punto de partida

Al empezar, tu zona `groupNN.lab.` está como al final del capítulo 10, sin que hayas hecho nada: el laboratorio la preparó. `groupNN-0` la firma con la política `operadores`, `groupNN-1` y `groupNN-2` la sirven como secundarios, el DS está publicado en `lab.` y la cadena de confianza está completa. El cuarto nodo, `groupNN-3` (`10.53.G.13`, `fd53::G:13`), tiene BIND tal como lo instala Ubuntu: corriendo, sin zonas y con la configuración de fábrica.

Objetivo: `groupNN-3` es un resolver validador que:

- resuelve solo para los nodos de tu grupo y rechaza al resto;
- valida DNSSEC con el ancla de la raíz, para los nombres de internet;
- encuentra `lab.` y lo valida con su propia ancla, así que valida también tu zona;
- da `SERVFAIL` para un nombre con firmas vencidas;
- es el resolver de `groupNN-0`.

## Un resolver no es un servidor autoritativo

Un servidor **autoritativo** responde por las zonas que tiene: tus tres nodos responden por `groupNN.lab.` y por nada más. Un **resolver recursivo** responde por cualquier nombre: recibe la pregunta de un cliente, recorre la jerarquía desde la raíz (la raíz, luego `net.`, luego `lacnic.net.`), guarda las respuestas en su caché y se las devuelve al cliente. El módulo 3 ya dio la regla: un servidor es una cosa o la otra, nunca las dos. Por eso el resolver va en un nodo aparte.

Un resolver tiene que cuidar tres cosas que a un autoritativo no le preocupan:

- **A quién atiende.** Un resolver que responde a cualquiera en internet es un *resolver abierto*. Además de regalar su servicio, sirve para ataques de amplificación: el atacante manda consultas pequeñas con la dirección de origen falsificada (la de su víctima), y el resolver le manda a la víctima respuestas mucho más grandes. Con DNSSEC las respuestas crecen todavía más, por las firmas y las claves. Un resolver tiene que atender solo a sus clientes.
- **Su caché.** El envenenamiento de caché del módulo 1 ataca justamente al resolver: una respuesta falsa que entra en la caché les llega a todos sus clientes hasta que vence el TTL. Validar DNSSEC es la defensa: el resolver descarta lo que no tiene una cadena de confianza correcta.
- **Qué les dice a sus clientes.** Cuando valida una respuesta, el resolver marca el flag `ad` (*authenticated data*). El cliente no valida nada: confía en el resolver y en el camino hasta él. Por eso el resolver tiene que estar cerca de sus clientes, en una red de confianza.

El BIND de Ubuntu ya es un resolver: `recursion` vale `yes` por omisión. Y por omisión atiende a `localnets`, las redes a las que está conectado el servidor. En el laboratorio, eso es `10.53.0.0/16`: todos los grupos. Es un resolver abierto para todo el laboratorio, y eso es lo primero que vas a cambiar.

## 0. Comprueba el punto de partida

Tu zona ya valida a través del resolver del laboratorio, el master. En `groupNN-0`:

```
# dig www.groupNN.lab A
```

La respuesta trae el flag `ad`. Ahora mira la configuración de `groupNN-3`. En `groupNN-3`:

```
# cat /etc/bind/named.conf.options
```

Fuera de los comentarios, solo hay tres líneas: `directory`, `dnssec-validation auto;` y `listen-on-v6 { any; };`. No dice nada sobre a quién atiende, así que valen los valores por omisión: recursión para `localnets`.

## 1. Solo para tu grupo

En `groupNN-3`, reemplaza `/etc/bind/named.conf.options` completo por esto:

```
acl grupo {
	10.53.G.0/24;
	fd53::G:0/112;
	localhost;
};

options {
	directory "/var/cache/bind";

	recursion yes;
	allow-query { grupo; };
	allow-recursion { grupo; };
	allow-query-cache { grupo; };

	dnssec-validation auto;
	max-recursion-queries 200;

	listen-on-v6 { any; };
};
```

- **`acl grupo`** le pone nombre a las direcciones de tu grupo: `10.53.G.0/24` en IPv4 y `fd53::G:0/112` en IPv6 (de `fd53::G:0` a `fd53::G:ffff`), más el propio servidor (`localhost`).
- **`recursion yes`** ya era el valor por omisión. Escribirlo deja claro qué es este servidor.
- **`allow-recursion`** dice quién puede pedirle que resuelva. **`allow-query-cache`** dice quién puede recibir respuestas de su caché; si no lo pones, BIND usa el mismo valor que `allow-recursion`, pero conviene que sea explícito. **`allow-query`** cierra todo lo demás: fuera de tu grupo, el servidor no responde nada, ni siquiera consultas sin recursión.
- **`max-recursion-queries 200`** es propio del laboratorio. Los nodos no tienen ruta IPv6 a internet, y cada intento contra un servidor IPv6 cuenta para el límite de consultas que BIND hace por cada resolución. Con la caché vacía, algunos nombres llegan al límite y dan `SERVFAIL`. En una red con IPv6 funcionando no hace falta.

Valida y recarga:

```
# named-checkconf
# rndc reconfig
```

Prueba desde `groupNN-0`, por IPv4 y por IPv6:

```
# dig @10.53.G.13 www.lacnic.net A
# dig @fd53::G:13 www.lacnic.net A
```

Las dos respuestas son `NOERROR` y traen el flag `ad`. Pide a otro grupo que consulte tu resolver desde uno de sus nodos (o consulta tú el de ellos): la respuesta es `status: REFUSED`. Antes de este paso, la habría resuelto.

## 2. La validación, con el ancla de la raíz

`dnssec-validation auto` le dice a BIND que valide usando el ancla de confianza de la raíz que trae incorporada, y que la mantenga al día solo: cuando la raíz cambia su KSK, BIND sigue el procedimiento del RFC 5011 y adopta la nueva clave sin que tengas que tocar nada. La otra opción, `dnssec-validation yes`, valida pero solo con las anclas que configures a mano. En `groupNN-3`:

```
# rndc managed-keys status
```

Muestra el ancla de `.` (la raíz): cada KSK con su `keyid` y desde cuándo confía en ella (`trusted since`). Puede haber más de una: la raíz publica su KSK nueva mucho antes de empezar a usarla, justamente para que los resolvers la adopten con el RFC 5011 a tiempo. Compara un nombre firmado con uno que no lo está, desde `groupNN-0`:

```
# dig @10.53.G.13 www.lacnic.net A
# dig @10.53.G.13 www.google.com A
```

`lacnic.net` está firmado: la respuesta trae `ad`. `google.com` no está firmado: la respuesta llega igual, sin `ad`. Validar no bloquea las zonas sin firmar; solo rechaza las firmadas cuya cadena no cierra.

## 3. `lab.` y tu propia zona

Pregúntale a tu resolver por tu zona, desde `groupNN-0`:

```
# dig @10.53.G.13 www.groupNN.lab A
```

La respuesta es `status: NXDOMAIN`, y con el flag `ad`: tu resolver comprobó, con firmas válidas, que `lab.` no existe. Es cierto en internet: `lab.` es un TLD que solo existe en el laboratorio, y la raíz lo niega con un NSEC firmado. Para encontrarlo, tu resolver necesita dos cosas: saber a quién preguntarle por `lab.`, y un ancla de confianza para `lab.`, porque la cadena desde la raíz no puede llegar a un TLD que la raíz dice que no existe.

En `groupNN-3`, escribe `/etc/bind/named.conf.local` así:

```
include "/etc/dnslab/lab-anchor.conf";

zone "lab" {
	type static-stub;
	server-addresses { 10.53.0.1; };
};
```

- **`lab-anchor.conf`** es el ancla de `lab.`: el laboratorio la deja en todos los nodos. Mírala con `cat /etc/dnslab/lab-anchor.conf`: es un bloque `trust-anchors` con el DS de la KSK de `lab.`, el mismo tipo de ancla que usaste con `delv -a` en el módulo 5.
- **`static-stub`** le dice al resolver que, para todo lo que está bajo `lab.`, le pregunte directamente al master (`10.53.0.1`), que es el autoritativo de `lab.`, en vez de empezar por la raíz.

Valida, recarga y vuelve a preguntar:

```
# named-checkconf
# rndc reconfig
# dig @127.0.0.1 www.groupNN.lab A
```

Sigue dando `NXDOMAIN` con `ad`, aunque ahora el resolver sabe dónde está `lab.`. La causa es el uso agresivo de la caché validada (RFC 8198): tu resolver guardó el NSEC firmado de la raíz que prueba que no existe ningún TLD entre dos nombres, y `lab` cae en ese hueco. Con esa prueba en la caché, el resolver contesta `NXDOMAIN` él mismo, sin preguntarle a nadie. En internet es una buena idea: ahorra consultas a la raíz y frena ataques con nombres inventados. Para un TLD privado como `lab.`, no.

Desactívalo en `named.conf.options`, agregando esta línea debajo de `dnssec-validation auto;`:

```
	synth-from-dnssec no;
```

Valida, recarga y vacía la caché, que todavía tiene la prueba de la raíz:

```
# named-checkconf
# rndc reconfig
# rndc flush
```

Ahora, desde `groupNN-0`:

```
# dig @10.53.G.13 lab SOA
# dig @10.53.G.13 www.groupNN.lab A
# delv-lab @10.53.G.13 www.groupNN.lab A
```

Las dos respuestas de `dig` traen `ad`, y `delv-lab` dice `; fully validated`. Tu resolver valida tu zona desde el ancla de `lab.`: el DS que publicaste en el capítulo 10, la KSK, la ZSK y la firma del registro.

## 4. Romperlo a propósito

### Una firma vencida

El master sirve `vencida.lab.`, una zona firmada con firmas que vencieron en 2025, delegada desde `lab.` con un DS correcto. Desde `groupNN-0`:

```
# dig @10.53.G.13 www.vencida.lab A
# dig @10.53.G.13 www.vencida.lab A +cd
```

La primera da `status: SERVFAIL`: la cadena llega hasta la zona, pero las firmas ya no valen. Con `+cd` (*checking disabled*) le pides al resolver que no valide, y aparece el dato: el registro está, lo que falla es la firma. El registro del servidor dice por qué. En `groupNN-3`:

```
# journalctl -u named --since "5 min ago" | grep vencida
```

Entre las líneas aparece `verify failed due to bad signature (keyid=…): RRSIG has expired` y, después, `broken trust chain`. Es el mismo error del módulo 5, escenario 1, visto ahora desde el resolver: para los clientes, una zona con las firmas vencidas desaparece.

### Un ancla de confianza negativa

Cuando el que rompe DNSSEC es otro (una zona que tus usuarios necesitan, con las firmas vencidas o un DS equivocado), tu resolver tiene una salida temporal: un **ancla de confianza negativa** (NTA), que deja de validar ese nombre por un tiempo. En `groupNN-3`:

```
# rndc nta vencida.lab
# rndc nta -dump
```

`rndc nta` responde con la hora en que vence (`Negative trust anchor added: vencida.lab/_default, expires …`). Desde `groupNN-0`, `dig @10.53.G.13 www.vencida.lab A` ahora da `NOERROR`, sin el flag `ad`: la respuesta llega, pero no está validada. Por omisión, la NTA dura una hora (`-lifetime` la cambia) y BIND la quita sola al vencer; mientras tanto, revisa cada tanto si la zona se arregló. Quítala ahora:

```
# rndc nta -remove vencida.lab
```

Y la respuesta vuelve a ser `SERVFAIL`. Una NTA es para zonas ajenas, mientras su operador las arregla. Para tu propia zona, la salida es arreglarla.

### Un DS equivocado para tu zona

Repite el error del capítulo 10, ahora contra tu resolver. En la página, pestaña **Registrador**, **DS**: publica tu DS con un carácter del digest cambiado y quita el correcto. Tu resolver tiene el DS correcto en la caché por su TTL (60 segundos en `lab.`); para no esperar, en `groupNN-3`:

```
# rndc flushtree groupNN.lab
```

Desde `groupNN-0`, `dig @10.53.G.13 www.groupNN.lab A` da `SERVFAIL`. Vuelve a publicar el DS correcto en la página, quita el equivocado, vacía otra vez con `rndc flushtree groupNN.lab`, y la respuesta vuelve a traer `ad`. Fíjate que `flushtree` limpia solo tu zona: el resto de la caché del resolver sigue intacta.

## 5. Un cliente para tu resolver

Hasta ahora consultaste tu resolver con `dig @10.53.G.13`. Haz que `groupNN-0` lo use siempre. En `groupNN-0`:

```
# printf 'nameserver 10.53.G.13\noptions edns0 trust-ad\n' > /etc/resolv.conf
# dig www.groupNN.lab A
# dig www.lacnic.net A
```

La línea `;; SERVER:` de `dig` ahora muestra `10.53.G.13`, y las dos respuestas traen `ad`. `options edns0 trust-ad` le dice a la biblioteca del sistema que confíe en el flag `ad` de ese resolver, porque está en tu red.

Escribe el archivo con `printf … >`, como arriba, y no lo reemplaces con un editor: el contenedor lo recibe montado desde afuera, y hay que sobrescribirlo en su lugar. Al reiniciar el nodo, o con **Volver al inicio del escenario**, `groupNN-0` vuelve a usar el master.

## Al terminar

- `groupNN-3` resuelve y valida para tu grupo, por IPv4 y por IPv6, y rechaza (`REFUSED`) a cualquier otra dirección.
- Un nombre firmado de internet (`www.lacnic.net`) trae `ad`; uno sin firmar llega sin `ad`.
- `lab SOA` y `www.groupNN.lab` traen `ad` a través de tu resolver, y `delv-lab @10.53.G.13` dice `fully validated`.
- `www.vencida.lab` da `SERVFAIL` (y `NOERROR` con `+cd`), y no queda ninguna NTA (`rndc nta -dump`).
- El DS de tu zona en `lab.` es el correcto, como al final del capítulo 10.
- `groupNN-0` usa `groupNN-3` como resolver.

## Resumen

| Qué | Dónde | Cómo se comprueba |
| --- | --- | --- |
| Recursión solo para el grupo | `named.conf.options` de `groupNN-3`: `acl grupo`, `allow-query`, `allow-recursion`, `allow-query-cache` | Desde otro grupo, `REFUSED` |
| Validación con el ancla de la raíz | `dnssec-validation auto` | `rndc managed-keys status`; `ad` en `www.lacnic.net` |
| `lab.` | `named.conf.local`: `include` de `lab-anchor.conf` y la zona `static-stub`; `synth-from-dnssec no` | `ad` en `lab SOA` y en `www.groupNN.lab` |
| Firmas vencidas | `vencida.lab.`, en el master | `SERVFAIL`; `NOERROR` con `+cd`; el motivo en `journalctl -u named` |
| Ancla negativa | `rndc nta`, `rndc nta -dump`, `rndc nta -remove` | `NOERROR` sin `ad` mientras dura |
| DS equivocado | Página, **Registrador**; `rndc flushtree groupNN.lab` | `SERVFAIL` hasta corregir el DS |
| Un cliente | `/etc/resolv.conf` de `groupNN-0` | `;; SERVER: 10.53.G.13` y `ad` |
