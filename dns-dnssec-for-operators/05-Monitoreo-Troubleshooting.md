# 05 - Monitoreo y troubleshooting

Con `groupNN.lab.` firmada y funcionando desde el [módulo 4](04-Firmando-con-BIND-y-KASP.md), toca la pregunta operativa: ¿qué hay que vigilar para que siga funcionando, y qué hacer cuando algo se rompe? La mayoría de los incidentes de DNSSEC en producción no son ataques — son firmas que vencieron sin que nadie se diera cuenta, un DS mal copiado al registrador, o un secundario que quedó desincronizado en silencio. Este módulo cubre los tres, reproduciéndolos deliberadamente sobre la misma `groupNN.lab.` de los módulos 3 y 4 (con los nombres y direcciones del laboratorio, como desde el módulo 3), más una tabla de referencia para el resto de los síntomas comunes.

## Qué monitorear, y cada cuánto

| Parámetro | Cómo chequearlo | Frecuencia sugerida |
| --- | --- | --- |
| Tiempo restante antes de que venza el RRSIG más próximo | `dig +dnssec` sobre el RRset, o un script (más abajo) | Diario |
| DS del padre vs. DNSKEY vigente de la zona | `dig DS` al padre + `dnssec-dsfromkey` sobre la KSK activa | Tras cualquier rollover de KSK; rutina semanal igual |
| Serial del primario vs. cada secundario | `dig SOA` a cada servidor | Cada pocos minutos, o alertar directamente sobre fallos de NOTIFY/transferencia en el log |
| NS y glue del padre vs. la propia zona | `dig NS` al padre + `dig NS` a la zona | Tras cualquier cambio de NS; rutina mensual |
| Si hay un rollover en curso | `rndc dnssec -status` (mecánica completa en el módulo 7) | Según el calendario de la `dnssec-policy` |

## Árbol de diagnóstico rápido

Ante un reporte de "esto no resuelve" o `SERVFAIL`, el orden que ahorra más tiempo:

```mermaid
graph TD
    A["Reporte: groupNN.lab no resuelve / SERVFAIL"] --> B{"dig +cd responde?"}
    B -->|No responde nada| C["Servicio caído o inalcanzable
(ver troubleshooting del módulo 3)"]
    B -->|Responde datos| D["delv @resolver nombre +cdflag"]
    D --> E{"Qué dice delv?"}
    E -->|"RRSIG has expired"| F["Firma vencida — Escenario 1"]
    E -->|"no DNSKEY matching DS"| G["DS no coincide con DNSKEY — Escenario 2"]
    E -->|"unsigned answer"| H["Falta el DS en el padre (módulo 4)"]
    D --> I{"Serial del secundario distinto al primario?"}
    I -->|Sí| J["Transferencia rota — Escenario 3"]
```

## Herramientas

Lo que ya venimos usando desde los módulos 3 y 4 sigue siendo la base:

| Herramienta | Para qué |
| --- | --- |
| `dig +dnssec` | Ver RRSIG/DNSKEY tal cual los recibe un cliente |
| `delv` (en el laboratorio, `delv-lab`) | Validar la cadena de confianza completa, igual que un resolver validador |
| `rndc zonestatus` / `rndc dnssec -status` | Estado de firmado de una zona y de sus claves sin ir al log |
| `named-checkzone` / `dnssec-verify` | Validar sintaxis y firma antes de confiar en que algo "debería andar" |

**Un script simple de alerta**, para no depender de acordarse de correr `dig` a mano:

```bash
#!/bin/bash
# chequea-rrsig.sh — alerta si una firma vence en menos de N días
ZONA="groupNN.lab"
UMBRAL_DIAS=3

VENCE=$(dig +dnssec @127.0.0.1 "$ZONA" SOA | awk '$4 == "RRSIG" {print $9; exit}')
VENCE_EPOCH=$(date -d "${VENCE:0:8} ${VENCE:8:2}:${VENCE:10:2}:${VENCE:12:2}" +%s)
AHORA_EPOCH=$(date +%s)
DIAS_RESTANTES=$(( (VENCE_EPOCH - AHORA_EPOCH) / 86400 ))

if [ "$DIAS_RESTANTES" -lt "$UMBRAL_DIAS" ]; then
    echo "ALERTA: RRSIG de $ZONA vence en $DIAS_RESTANTES día(s)" | logger -t dnssec-check
fi
```

Corrido por `cron` una vez al día, esto cubre el escenario más común de todos: nadie se entera de que la firma automática dejó de renovarse hasta que un resolver empieza a rechazar la zona.

**Herramientas externas** (fuera del CLI local, útiles sobre todo contra un dominio realmente delegado):

- **DNSViz** (`dnsviz.net`, o el paquete `dnsviz` por línea de comandos) — grafica la cadena de confianza completa de una zona, marcando en rojo exactamente qué eslabón falla. Es probablemente la herramienta más rápida para entender un problema de validación que no es obvio con `delv`.
- **Zonemaster** (`zonemaster.net`) — batería de chequeos más amplia, no solo DNSSEC: delegación, glue, consistencia entre servidores, etc. Bueno como chequeo periódico de salud general de una zona delegada.
- **Monitoreo continuo** — `named` expone estadísticas por `statistics-channels` (JSON/XML) que un exporter de Prometheus (`bind_exporter`) puede scrapear; Zabbix tiene templates de comunidad para alertar sobre vencimiento de firmas. No entramos en la configuración de ninguno de los dos acá — alcanza con saber que existen si el script de cron se queda corto para una operación con muchas zonas.

## El hueco entre el laboratorio y un dominio real

`groupNN.lab.` tiene un DS real publicado en su padre, `lab.` (módulo 4), así que el resolver del laboratorio y `delv-lab` la validan exactamente como un resolver de internet valida un dominio de verdad. Lo que no tiene es visibilidad desde afuera: `lab.` no cuelga de la raíz real, así que DNSViz o un resolver público no la ven. Contra un dominio de verdad, conviene además chequear con algo que vea la zona desde afuera: DNSViz (arriba) o directamente un resolver público. En los dos casos, la comparación clave es con y sin `+cd` (*checking disabled*, "no valides, dame los datos"):

```
$ dig @10.53.0.1 www.groupNN.lab A        # como lo ve el resolver validador del laboratorio
$ dig @10.53.0.1 www.groupNN.lab A +cd    # con la validación desactivada, para comparar
$ dig @1.1.1.1 tu-dominio.example A       # lo mismo, contra un resolver público,
$ dig @1.1.1.1 tu-dominio.example A +cd   # para un dominio real
```

Si la primera falla (devuelve `SERVFAIL`) y la segunda funciona, el problema es específicamente de DNSSEC — no de DNS en general. Es el mismo patrón que vamos a reproducir con `delv` en los tres escenarios siguientes.

## Escenario 1: firma vencida

La causa más común en la práctica: el primario —el que firma— estuvo caído (mantenimiento largo, falla de hardware, lo que sea) más tiempo del que dura la validez de las firmas. Los secundarios siguen respondiendo con la última zona firmada que recibieron, pero nadie renueva esas firmas, y una firma tiene fecha de vencimiento absoluta — no le importa si el servidor estuvo vivo o no mientras tanto.

Para reproducir esto en minutos en vez de semanas, achicamos temporalmente la política en `ns0` **solo para este ejercicio**:

```
dnssec-policy "operadores" {
    keys {
        ksk lifetime unlimited algorithm ecdsap256sha256;
        zsk lifetime P90D algorithm ecdsap256sha256;
    };
    signatures-validity PT10M;   // 10 minutos — normalmente P2W, ver módulo 4
    signatures-refresh PT5M;     // normalmente P5D
    signatures-jitter PT1M;      // normalmente 12 horas, el valor por defecto
    dnskey-ttl PT1H;
    ...
};
```

`signatures-jitter` reparte los vencimientos de las firmas en una ventana, para que no venzan todas a la vez; por defecto son 12 horas, y BIND exige que no supere la validez (`named-checkconf` rechaza la política: `signatures-jitter cannot be larger than signatures-validity`).

Con `rndc reconfig`, la política nueva se aplica a las firmas que `named` haga de ahora en más; las que ya existen siguen valiendo dos semanas. Para tener una firma corta enseguida, cambiamos algo en la zona: con un serial nuevo, `named` vuelve a firmar el SOA. Edita `/var/lib/bind/db.groupNN.lab`, sube el serial y recarga:

```
$ sudo rndc reconfig
$ sudo rndc reload groupNN.lab
$ dig @127.0.0.1 groupNN.lab SOA +dnssec +short | tail -1
SOA 13 2 3600 20261207223855 20261207212855 41230 groupNN.lab. ...
```

(El primer timestamp es el vencimiento, en UTC — ahora a solo 10 minutos; el segundo, el comienzo de la validez, que BIND pone una hora antes de la firma para tolerar relojes atrasados. Los demás registros conservan sus firmas de dos semanas: `dig www.groupNN.lab A +dnssec` lo muestra.) Simulamos la caída del primario:

```
$ sudo systemctl stop bind9   # en ns0
$ sleep 720                   # 12 minutos — más que la validez de 10
```

Los secundarios siguen sirviendo la zona, con la firma ya vencida. El resolver, que valida, la rechaza:

```
$ dig @10.53.G.11 groupNN.lab SOA +dnssec +short | tail -1
SOA 13 2 3600 20261207223855 20261207212855 41230 groupNN.lab. ...   # la misma, vencida

$ dig @10.53.0.1 groupNN.lab SOA
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, ...

$ delv-lab @10.53.0.1 groupNN.lab SOA +cdflag
;; validating groupNN.lab/SOA: verify failed due to bad signature
   (keyid=41230): RRSIG has expired
;; validating groupNN.lab/SOA: no valid signature found
;; RRSIG has expired resolving 'groupNN.lab/SOA/IN': 10.53.0.1#53
;; resolution failed: RRSIG has expired
```

`+cdflag` le pide al resolver que no valide, para que `delv` reciba los datos y haga la validación por su cuenta: sin él, el resolver solo le contesta `SERVFAIL` y `delv` no puede decir por qué.

Este `SERVFAIL` es distinto del `unsigned answer` que vimos en el módulo 4: acá el DS sí existe y la cadena de confianza está armada — lo que falla es la firma en sí. Un validador real trata esto como **bogus**, no como zona sin firmar, y por eso corta en seco con `SERVFAIL` en vez de simplemente ignorar DNSSEC.

Al volver el primario, `named` nota que hay firmas vencidas o por vencer y las renueva (el ciclo de mantenimiento de KASP corre también al cargar la zona); el serial sube y los secundarios reciben la zona nueva por NOTIFY:

```
$ sudo systemctl start bind9   # en ns0
$ delv-lab @10.53.0.1 groupNN.lab SOA
; fully validated
groupNN.lab.  3600  IN  SOA  ns0.groupNN.lab. admin.groupNN.lab. ...
```

**No olvidar revertir la política** a los valores reales del módulo 4 (`signatures-validity P2W`, `signatures-refresh P5D`) y hacer `rndc reconfig` antes de seguir — quedarse con una validez de 10 minutos en cualquier entorno que no sea este ejercicio puntual es buscarse este mismo incidente todas las semanas.

## Escenario 2: DS que no coincide con la DNSKEY

Esto reproduce, sin tocar ninguna clave, el error más común al publicar el DS: copiar mal un carácter al pegarlo en el panel del registrador. El síntoma es idéntico al de un rollover de KSK donde el DS no se actualizó a tiempo (eso se opera en detalle en el módulo 7) — la causa cambia, el diagnóstico es el mismo.

En el panel del registrador (en el laboratorio, la parte **DS** de la pestaña **Registrador**), quita el DS correcto del módulo 4 y publica el mismo con un carácter del digest cambiado. El panel solo revisa el formato, igual que un registrador real. Ahora el resolver rechaza la zona entera, y con `+cd` los datos vuelven a aparecer:

```
$ dig @10.53.0.1 www.groupNN.lab A
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, ...

$ dig @10.53.0.1 www.groupNN.lab A +cd +short
10.53.G.10

$ delv-lab @10.53.0.1 groupNN.lab SOA +vtrace +cdflag
...
;; validating groupNN.lab/DS: marking as secure, noqname proof not needed
;; validating groupNN.lab/DNSKEY: no DNSKEY matching DS
;; validating groupNN.lab/DNSKEY: no valid signature found (DS)
;; resolution failed: broken trust chain
```

El DS es auténtico (`lab.` lo firmó), pero ninguna DNSKEY de la zona coincide con él, así que el resolver no puede confiar en nada de la zona. Para arreglarlo, quita el DS equivocado y vuelve a publicar el correcto.

Lo inquietante de este fallo: `dnssec-verify` sobre la zona (módulo 4) sigue diciendo que todo está perfectamente firmado — porque lo está. El problema no está en la zona, está en lo que el padre publica. Es exactamente por eso que conviene, después de cargar el DS en el registrador, volver a chequear con algo que mire desde afuera (DNSViz, o `dig` contra un resolver como en la sección anterior) en vez de confiar en que "la zona firma bien" es suficiente.

## Escenario 3: secundario desincronizado

Rompemos la transferencia hacia uno de los secundarios, simulando un cambio de ACL accidental: en el primario, alguien reemplaza la clave TSIG por una lista de direcciones y se olvida de `ns2`:

```
# en ns0, named.conf.local
zone "groupNN.lab" {
    ...
    allow-transfer { 10.53.G.11; };   // antes: { key transfer-key; }
};
```

```
$ sudo rndc reconfig
```

Hacemos un cambio cualquiera en la zona (sube el serial) y recargamos:

```
$ sudo rndc reload groupNN.lab
```

`ns1` recibe el cambio; en `ns2`, la transferencia falla en silencio — sigue respondiendo consultas con su última copia buena, sin avisar por sí solo que quedó atrás:

```
$ dig @10.53.G.11 groupNN.lab SOA +short   # ns1, al día
ns0.groupNN.lab. admin.groupNN.lab. 2026120702 ...

$ dig @10.53.G.12 groupNN.lab SOA +short   # ns2 — serial viejo
ns0.groupNN.lab. admin.groupNN.lab. 2026120701 ...

$ sudo rndc retransfer groupNN.lab   # corrido en ns2
$ journalctl -u named --since "1 min ago" | grep transfer
... transfer of 'groupNN.lab/IN' from 10.53.G.10#53: failed while receiving responses: REFUSED
```

Y en el log del primario, del otro lado: `zone transfer 'groupNN.lab/AXFR/IN' denied`. Con un firewall roto en lugar de una ACL, el síntoma en el secundario es otro (`failed to connect: timed out`), pero el efecto es el mismo.

Diagnóstico: mismo orden que en el módulo 3 (ACL/TSIG del lado del primario, conectividad, logs de ambos lados). La combinación peligrosa con el escenario 1: un secundario desincronizado que sigue sirviendo RRSIGs cada vez más viejos, sin que nadie lo note hasta que esas firmas también vencen — dos fallas independientes que se potencian.

Arreglo y verificación: vuelve a poner `allow-transfer { key transfer-key; };` en el primario, y

```
$ sudo rndc reconfig                 # en ns0
$ sudo rndc retransfer groupNN.lab   # en ns2
$ dig @10.53.G.12 groupNN.lab SOA +short
ns0.groupNN.lab. admin.groupNN.lab. 2026120702 ...   # ya sincronizado
```

## Tabla de referencia: otros síntomas comunes

| Síntoma | Causa probable | Cómo confirmarlo | Solución |
| --- | --- | --- | --- |
| Delegación "lame" — algunos resolvers fallan, otros no | NS del padre no coincide con el de la zona | `dig NS` al padre vs. a la zona (módulo 3) | Corregir NS/glue en el registrador |
| Validación falla solo para algunos resolvers, no todos | TTL viejo del DS/DNSKEY todavía en caché en tránsito tras una corrección reciente | Repetir la consulta desde varios resolvers, comparar | Esperar el TTL — no es un problema nuevo, es propagación |
| Zona no vuelve a firmar tras un cambio manual al archivo fuente | Se perdió la asociación `dnssec-policy`/`inline-signing` en la zona | `named-checkconf`, `rndc zonestatus groupNN.lab` | Revisar que la zona siga referenciando la política (módulo 4) |
| `rndc` deja de responder justo después de un cambio de hora del sistema | Reloj desincronizado — mismo problema que ya vimos con `rndc` en el módulo 3, pero también rompe la validación de firmas | `timedatectl` | Sincronizar con NTP; revisar si además hay RRSIGs afectados |
| Un algoritmo de firma nuevo no valida en algunos resolvers | El resolver es viejo y no soporta ese algoritmo todavía | `dig +dnssec` desde ese resolver puntual | Evaluar si conviene esperar antes de migrar de algoritmo en producción |

## Resumen

- La mayoría de los incidentes de DNSSEC son operativos, no ataques: firmas que no se renovaron, un DS mal publicado, un secundario que se quedó atrás en silencio.
- `delv` distingue tres resultados que no son lo mismo: `unsigned answer` (no hay DS, módulo 4), `SERVFAIL`/bogus por firma vencida (escenario 1), y `SERVFAIL`/bogus por DS que no coincide con la DNSKEY (escenario 2) — el mensaje exacto de `delv` dice cuál es cuál.
- Una zona puede firmar perfectamente (`dnssec-verify` conforme) y aun así fallar la validación para todo el mundo, si el problema está en lo que el padre publica.
- Un secundario desincronizado no avisa solo — hay que vigilar el serial activamente, no asumir que "si responde, está al día".
- Siguiente: [06-Arquitectura-Hidden-Signer.md](06-Arquitectura-Hidden-Signer.md) — separar el firmado de la publicación en servidores distintos.
