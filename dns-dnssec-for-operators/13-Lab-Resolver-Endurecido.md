# 13 - Laboratorio: endurecer el resolver

En el capítulo 12 armaste el resolver de tu grupo: atiende solo a tu grupo y valida DNSSEC. Eso es lo indispensable. Este laboratorio agrega lo que un operador cuida además: qué dice el resolver de sí mismo, qué deja registrado, qué les cuenta a los demás servidores sobre lo que preguntan tus usuarios, cómo aguanta un abuso o una caída, y cómo bloquea nombres. Cómo entrar al laboratorio y la página están en el capítulo 08.

Como en el capítulo 08, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su resolver es `10.53.3.13`.

## Objetivo y punto de partida

Al empezar, tu grupo está como al final del capítulo 12, sin que hayas hecho nada: el laboratorio lo preparó. Tu zona está firmada y validada, y `groupNN-3` (`10.53.G.13`, `fd53::G:13`) es un resolver validador que atiende solo a tu grupo, encuentra `lab.` con un `static-stub` y es el resolver de `groupNN-0`.

Objetivo: el mismo resolver, endurecido. Al terminar:

- no dice qué software ni qué versión corre, ni cómo se llama;
- deja en un archivo propio lo que rechaza, y tiene el registro de consultas apagado, listo para cuando lo necesites;
- no transfiere zonas;
- pregunta a cada servidor solo lo necesario (minimización de QNAME);
- limita las ráfagas de respuestas, las consultas simultáneas hacia afuera y el tamaño de su caché;
- sigue respondiendo con datos vencidos de su caché cuando los autoritativos no responden;
- bloquea y reescribe nombres con una zona RPZ local.

Todos los cambios son en `groupNN-3`, salvo un registro nuevo en tu zona, en `groupNN-0`, en el paso 6. Casi todos son líneas nuevas dentro del bloque `options { … }` de `/etc/bind/named.conf.options`. Agrégalas antes de la línea `listen-on-v6 { any; };`, que queda al final. Después de cada cambio, valida y recarga:

```
# named-checkconf
# rndc reconfig
```

## 0. Comprueba el punto de partida

Desde `groupNN-0`:

```
# dig @10.53.G.13 www.groupNN.lab A
```

La respuesta trae el flag `ad`, como al final del capítulo 12.

## 1. Lo que el resolver dice de sí mismo

BIND responde unas preguntas sobre sí mismo, en la clase `CH` (*chaos*) en vez de `IN`. Desde `groupNN-0`:

```
# dig @10.53.G.13 version.bind CH TXT +short
# dig @10.53.G.13 hostname.bind CH TXT +short
# dig @10.53.G.13 id.server CH TXT +short
```

La primera responde la versión exacta de BIND y la de Ubuntu, y la segunda el nombre del servidor, `groupNN-3`. Le sirven a un operador para saber quién le responde, pero también a un atacante: con la versión exacta busca las vulnerabilidades conocidas de esa versión. Ocultarla no arregla nada (lo que arregla es actualizar), pero no hay por qué regalarla.

En `groupNN-3`, agrega a `options`:

```
	version none;
	hostname none;
	server-id none;
```

`server-id` es lo que responde `id.server`: por omisión, nada, así que esa línea solo lo deja explícito. Valida, recarga y repite las tres consultas: ninguna trae respuesta (`+short` no imprime nada). Sin `+short` vas a ver `status: NOERROR`, sin respuesta y con un SOA en la sección de autoridad.

## 2. Un registro de lo que rechazas

BIND escribe lo que rechaza en la categoría `security` de su registro. Por omisión va al registro del sistema (`journalctl -u named`), mezclado con todo lo demás. Un archivo propio es más fácil de revisar y de pasarle a otra herramienta. En `groupNN-3`, crea el directorio:

```
# mkdir -p /var/log/named
# chown bind:bind /var/log/named
```

Agrega al final de `/etc/bind/named.conf.options`, después del `};` que cierra `options`:

```
logging {
	channel seguridad {
		file "/var/log/named/seguridad.log" versions 3 size 5m;
		print-time yes;
	};
	channel consultas {
		file "/var/log/named/consultas.log" versions 3 size 20m;
		print-time yes;
	};
	category security { seguridad; default_syslog; };
	category queries { consultas; };
};
```

Y dentro de `options`:

```
	querylog no;
```

- **`channel`** es un destino: un archivo, con `versions` y `size` para que BIND lo rote solo y nunca llene el disco.
- **`category security`** va a `seguridad.log` y, además, al registro del sistema (`default_syslog`), como antes.
- **`category queries`** es el registro de consultas: una línea por cada consulta que recibe el resolver. Es una herramienta para diagnosticar, no algo para dejar prendido: en un resolver con tráfico real escribe sin parar, y guarda qué nombres consultó cada cliente, que es información personal de tus usuarios.
- **`querylog no`** importa por una razón poco obvia: si `logging` tiene una categoría `queries` y `options` no dice nada, BIND enciende el registro de consultas al arrancar.

Valida, recarga y comprueba que está apagado:

```
# rndc status | grep "query logging"
```

Dice `query logging is OFF`. Cuando necesites ver qué preguntan tus clientes, lo enciendes, miras y lo apagas. En `groupNN-3`:

```
# rndc querylog on
```

Desde `groupNN-0`, `dig @10.53.G.13 www.groupNN.lab A`. En `groupNN-3`:

```
# tail /var/log/named/consultas.log
# rndc querylog off
```

La última línea es tu consulta: la hora, la dirección de `groupNN-0`, el nombre, el tipo y los flags. `seguridad.log` va a tener contenido en el paso siguiente.

## 3. Solo un resolver

Desde `groupNN-0`, pídele a tu resolver una transferencia de zona:

```
# dig @10.53.G.13 localhost AXFR
```

Te la da. `localhost` es una de las zonas que Ubuntu configura en todo BIND (`named.conf.default-zones`), y `allow-transfer` vale `any` por omisión en esta versión de BIND. En un resolver no hay nada que transferir: las zonas que tiene son locales y nadie las necesita afuera. En `groupNN-3`, agrega a `options`:

```
	allow-transfer { none; };
	minimal-responses yes;
```

- **`allow-transfer { none; }`** rechaza toda transferencia.
- **`minimal-responses yes`** hace que las respuestas lleven solo lo que se preguntó, sin las secciones de autoridad y adicional cuando no son necesarias. Las respuestas más chicas sirven menos para amplificación. El valor por omisión, `no-auth-recursive`, ya lo hace con las respuestas recursivas; `yes` lo hace con todas.

Valida, recarga y repite la transferencia desde `groupNN-0`: ahora dice `; Transfer failed.` En `groupNN-3`:

```
# cat /var/log/named/seguridad.log
```

Ahí está el rechazo: `zone transfer 'localhost/AXFR/IN' denied`, con la dirección de `groupNN-0`. Si otro grupo consulta tu resolver, como en el capítulo 12, el `REFUSED` también queda en este archivo: `query (cache) … denied`.

## 4. Minimización de QNAME

Cuando el resolver busca `uno.dos.www.groupNN.lab`, ¿qué le pregunta a cada servidor de la cadena? Sin minimización, a todos les pregunta el nombre completo: la raíz, `net.` o `lab.` se enteran de cada nombre que consultan tus usuarios, aunque solo necesitan decir a quién delegan. Con **minimización de QNAME** (RFC 9156), el resolver le pregunta a cada uno solo lo que le corresponde: al servidor de `lab.` le pide los NS de `groupNN.lab.`, la delegación, y nada más.

BIND la trae encendida por omisión, en modo `relaxed`. Mírala funcionar. En `groupNN-3`, vacía la caché y captura lo que el resolver le manda al master (`10.53.0.1`, el servidor de `lab.`) mientras le preguntas por un nombre:

```
# rndc flush
# timeout 6 tcpdump -lni eth0 -c 10 'udp and dst host 10.53.0.1 and dst port 53' &
# sleep 1; dig +short @127.0.0.1 uno.dos.www.groupNN.lab TXT; wait
```

`tcpdump` queda escuchando en segundo plano (`&`) durante 6 segundos, y `wait` espera a que termine.

El master recibe `NS? groupNN.lab.` y `DNSKEY? lab.`: nunca ve `uno.dos.www`. Ahora apágala para comparar. Agrega a `options`:

```
	qname-minimization off;
```

Valida, recarga y repite el `rndc flush` y la captura: el master recibe `TXT? uno.dos.www.groupNN.lab.`, el nombre completo. Con un nombre de internet pasa lo mismo con la raíz y el TLD: con minimización, la raíz recibe `NS? net.`; sin ella, `A? www.lacnic.net.` con el nombre completo.

Vuelve a encenderla, cambiando esa línea por:

```
	qname-minimization relaxed;
```

Es el valor por omisión, escrito para que quede claro. `relaxed` vuelve a preguntar el nombre completo si un servidor responde mal a las preguntas minimizadas; `strict` no, y algunos dominios con servidores viejos dejan de resolver. Valida y recarga.

## 5. Límites

Un resolver atiende a muchos clientes con recursos finitos. Tres límites lo protegen de un cliente que abusa, por error o a propósito. Agrega a `options`:

```
	rate-limit {
		responses-per-second 10;
	};
	fetches-per-zone 200;
	fetches-per-server 400;
	max-cache-size 256m;
```

- **`rate-limit`** (RRL, *response rate limiting*) limita cuántas respuestas iguales recibe por segundo una misma red de clientes (`/24` en IPv4, `/56` en IPv6): pasado el límite, descarta respuestas. ISC lo diseñó para los autoritativos, donde la amplificación es el riesgo principal. En un resolver que ya atiende solo a sus clientes, frena a un cliente (o a una dirección falsificada dentro de tu red) que inunda con la misma pregunta.
- **`fetches-per-zone`** y **`fetches-per-server`** limitan cuántas consultas simultáneas hace el resolver hacia una misma zona y hacia un mismo servidor. Protegen de los ataques de subdominios al azar (`xk3j9.ejemplo.com`, `q8z1p.ejemplo.com`…), que no están en ninguna caché y obligan al resolver a preguntarle cada uno al autoritativo: sin límite, el resolver se queda sin recursos para el resto y, de paso, ataca al autoritativo. Los dos valen `0` (sin límite) por omisión.
- **`max-cache-size`** fija el tamaño máximo de la caché. Por omisión es el 90 % de la memoria del equipo: demasiado en un servidor que corre otras cosas, o en un contenedor que comparte el equipo con otros, como en el laboratorio.

Los números son ejemplos para el laboratorio. En tu red, mira el tráfico real antes de fijarlos: un límite muy bajo corta a clientes legítimos. Valida y recarga. Prueba el límite de respuestas con 40 consultas iguales al mismo tiempo, desde `groupNN-0`:

```
# for i in $(seq 40); do
    dig +ignore +tries=1 +time=2 @10.53.G.13 prueba.groupNN.lab TXT &
  done 2>&1 | grep -oE 'flags: [a-z ]+|timed out' | sort | uniq -c; wait
```

Una parte llega con `flags: qr rd ra ad`, y el resto termina en `timed out`: el resolver descartó esas respuestas. En `groupNN-3`, `rndc stats` escribe los contadores en `/var/cache/bind/named.stats`, y `grep "rate limit" /var/cache/bind/named.stats` muestra cuántas respuestas descartó. Fíjate que todo tu grupo comparte el mismo `/24`: el límite es por red, no por equipo.

## 6. Responder con datos vencidos

Cuando los autoritativos de una zona dejan de responder, el resolver sigue respondiendo de su caché hasta que vence el TTL de cada registro. Después, `SERVFAIL`. Con **serve-stale** (RFC 8767), puede seguir respondiendo con el dato vencido mientras los autoritativos no vuelvan. Es una decisión de operador: un dato viejo suele ser mejor que ninguno, pero sigue siendo viejo.

Para verlo hace falta un registro con un TTL corto. En `groupNN-0`, agrega al final de `/var/lib/bind/db.groupNN.lab`:

```
efimero.groupNN.lab. 20 IN TXT "vive 20 segundos"
```

Sube el serial en uno y recarga la zona:

```
# rndc reload groupNN.lab
```

Comprueba que los tres servidores lo tienen: en cada nodo, `dig +norec @127.0.0.1 efimero.groupNN.lab TXT`. Primero, sin serve-stale. Desde `groupNN-0`, pregúntale a tu resolver, para que lo guarde en su caché:

```
# dig @10.53.G.13 efimero.groupNN.lab TXT
```

Ahora apaga los tres servidores de tu zona, con `systemctl stop named` en `groupNN-0`, `groupNN-1` y `groupNN-2`. Espera más de 20 segundos y repite el `dig` desde `groupNN-0`: `status: SERVFAIL`. El dato venció y no hay a quién preguntarle. Vuelve a encender los tres con `systemctl start named`.

En `groupNN-3`, agrega a `options`:

```
	stale-answer-enable yes;
	stale-cache-enable yes;
```

- **`stale-cache-enable`** hace que la caché guarde los registros después de vencer, hasta `max-stale-ttl` (un día por omisión).
- **`stale-answer-enable`** permite responder con ellos cuando la resolución falla.

Valida y recarga. Repite la prueba: el `dig` desde `groupNN-0` mientras los servidores están encendidos, `systemctl stop named` en los tres, más de 20 segundos de espera y otra vez el `dig`. Ahora la respuesta es `NOERROR`, con el dato, un TTL de 30 segundos (`stale-answer-ttl`) y esta línea:

```
; EDE: 3 (Stale Answer): (resolver failure)
```

Es un *Extended DNS Error* (RFC 8914): el resolver le avisa al cliente que el dato está vencido. El registro de `groupNN-3` también lo dice: `efimero.groupNN.lab resolver failure, stale answer used`. Y la respuesta sigue trayendo `ad`: el dato vencido es el mismo que se validó al guardarlo. Vuelve a encender los tres servidores con `systemctl start named`. `rndc serve-stale status` muestra la configuración.

## 7. Bloquear nombres con RPZ

Una **zona de políticas de respuesta** (RPZ, *response policy zone*) le dice al resolver que responda otra cosa para ciertos nombres: `NXDOMAIN` para un dominio de malware, o una dirección propia para un nombre interno. Las listas de bloqueo comerciales se distribuyen como zonas RPZ que el resolver recibe por transferencia. Aquí escribes una local.

En `groupNN-3`, crea `/var/lib/bind/db.rpz.local`:

```
$TTL 60
@                   SOA   localhost. root.localhost. 1 3600 600 86400 60
@                   NS    localhost.

; Bloquear un dominio y todo lo que está debajo: NXDOMAIN.
example.com         CNAME .
*.example.com       CNAME .

; Reescribir un nombre: una respuesta local.
www.example.net     A     192.0.2.53
```

En una RPZ, el dueño de cada registro es el nombre que se reescribe, sin el punto final y relativo a la zona: `example.com` dentro de `rpz.local` es la regla para `example.com.`. `CNAME .` significa "responde `NXDOMAIN`"; un registro común, como el `A` de `www.example.net`, es la respuesta que se entrega en lugar de la verdadera.

Agrega la zona al final de `/etc/bind/named.conf.local`:

```
zone "rpz.local" {
	type primary;
	file "/var/lib/bind/db.rpz.local";
	allow-query { localhost; };
};
```

`allow-query { localhost; }`: la zona es una herramienta del resolver, nadie la consulta directamente. Y en `options`:

```
	response-policy { zone "rpz.local"; };
```

Valida y recarga. Desde `groupNN-0`:

```
# dig @10.53.G.13 www.example.com A
# dig @10.53.G.13 www.example.net A
# dig @10.53.G.13 www.example.org A
```

`www.example.com` da `NXDOMAIN` y `www.example.net` responde `192.0.2.53`. Las dos respuestas llegan sin `ad` y con el SOA de `rpz.local` en la sección adicional: así un cliente atento sabe que la respuesta viene de una política, no del dueño del nombre. `www.example.org` no está en la RPZ y se resuelve como siempre, con `ad`. El registro de `groupNN-3` anota cada reescritura (`journalctl -u named | grep rpz`): `rpz QNAME NXDOMAIN rewrite www.example.com/A/IN via www.example.com.rpz.local`.

## Al terminar

El bloque `options` de `groupNN-3` queda así, seguido del bloque `logging` del paso 2:

```
options {
	directory "/var/cache/bind";

	recursion yes;
	allow-query { grupo; };
	allow-recursion { grupo; };
	allow-query-cache { grupo; };

	dnssec-validation auto;
	synth-from-dnssec no;
	max-recursion-queries 200;

	version none;
	hostname none;
	server-id none;

	querylog no;

	allow-transfer { none; };
	minimal-responses yes;

	qname-minimization relaxed;

	rate-limit {
		responses-per-second 10;
	};
	fetches-per-zone 200;
	fetches-per-server 400;
	max-cache-size 256m;

	stale-answer-enable yes;
	stale-cache-enable yes;

	response-policy { zone "rpz.local"; };

	listen-on-v6 { any; };
};
```

- Todo lo del final del capítulo 12 sigue funcionando: `ad` para tu zona y para `www.lacnic.net`, `REFUSED` fuera de tu grupo, `SERVFAIL` para `www.vencida.lab`.
- `version.bind`, `hostname.bind` e `id.server` no traen respuesta.
- `dig @10.53.G.13 localhost AXFR` dice `Transfer failed.`, y el rechazo está en `/var/log/named/seguridad.log`.
- `rndc status` dice `query logging is OFF`.
- `rndc serve-stale status` dice `stale cache enabled; stale answers enabled`, y los tres servidores de tu zona tienen `efimero.groupNN.lab` y están encendidos.
- `www.example.com` da `NXDOMAIN` y `www.example.net` responde `192.0.2.53`.
- Una ráfaga de 40 consultas iguales tiene respuestas descartadas.

## Resumen

| Qué | Dónde | Cómo se comprueba |
| --- | --- | --- |
| No decir qué es | `version none`, `hostname none`, `server-id none` | `dig version.bind CH TXT` sin respuesta |
| Registro de rechazos | `logging`: canal `seguridad`, categoría `security` | `/var/log/named/seguridad.log` |
| Registro de consultas, apagado | `logging`: canal `consultas`, categoría `queries`; `querylog no` | `rndc status`; `rndc querylog on`/`off` para diagnosticar |
| Sin transferencias | `allow-transfer { none; }` | `localhost AXFR`: `Transfer failed.` |
| Respuestas mínimas | `minimal-responses yes` | Sin secciones de autoridad y adicional de más |
| Minimización de QNAME | `qname-minimization relaxed` (por omisión) | `tcpdump`: el master ve `NS? groupNN.lab.` |
| Límite de respuestas | `rate-limit { responses-per-second 10; }` | Una ráfaga: `timed out`; `rndc stats` |
| Límite de consultas hacia afuera | `fetches-per-zone`, `fetches-per-server` | `named-checkconf -p` |
| Tamaño de la caché | `max-cache-size` | `named-checkconf -p` |
| Datos vencidos | `stale-answer-enable`, `stale-cache-enable` | Servidores apagados: `NOERROR` con `EDE: 3 (Stale Answer)` |
| Bloqueo de nombres | Zona `rpz.local` y `response-policy` | `NXDOMAIN` o la respuesta local, sin `ad` |
