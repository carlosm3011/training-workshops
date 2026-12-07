# 04 - Firmando una zona con BIND y KASP

Con el primario y los secundarios de `groupNN.lab.` del [módulo 3](03-Zonas-BIND.md) ya funcionando —pero sirviendo la zona en texto plano—, toca firmarla. Este módulo convierte ese mismo primario en un **inline-signer**: sigue siendo el mismo servidor, pero a partir de acá `named` gestiona las claves y produce automáticamente la versión firmada de la zona. Los secundarios no necesitan ningún cambio — siguen transfiriendo por AXFR/IXFR exactamente como en el módulo 3, solo que ahora lo que transfiere ya viene firmado.

## Repaso: KSK vs ZSK, y por qué el rollover

En el [módulo 2](02-Registros.md) vimos, con `isc.org`, que hay dos DNSKEY con roles distintos: la KSK firma únicamente el DNSKEY RRset, la ZSK firma todo lo demás. La razón de separar los roles:

- El **DS** en el padre apunta al hash de la **KSK**, no de la ZSK. Rotar la ZSK es un asunto puramente interno de la zona — no requiere tocar nada en el padre. Rotar la KSK sí implica actualizar el DS en el padre, un paso manual fuera del control de la zona misma.
- Por eso, en la práctica, la ZSK rota con más frecuencia (menor costo operativo por rotación) y la KSK se mantiene más tiempo estable (cada rotación cuesta una coordinación externa).

El **rollover** en sí —reemplazar una clave por otra sin romper la validación mientras el cambio se propaga— es lo que motiva la automatización que viene a continuación. La mecánica completa (estados de una clave, períodos de doble firma, cómo se ve un rollover en curso) se cubre en detalle en el módulo 7; acá alcanza con entender que existe y por qué.

## Qué es KASP

KASP (Key and Signing Policy) es el mecanismo con el que BIND automatiza todo el ciclo de vida de las claves y la firma: generación, publicación, uso, rotación y retiro — sin que haga falta correr `dnssec-keygen` y `dnssec-signzone` a mano cada vez, que era el flujo de trabajo antes de que KASP se integrara al propio `named` (BIND ≥ 9.16). Una `dnssec-policy` es, en esencia, un perfil reutilizable: algoritmo, tiempos de vida de cada clave, y varios parámetros de la firma, todo declarado una vez y aplicado a una o más zonas.

## Migrar el primario a firmado inline

Hasta el módulo 3, `/var/lib/bind/db.groupNN.lab` era el archivo que editas a mano y que `named` cargaba tal cual. Con **inline-signing**, ese archivo pasa a ser la **fuente sin firmar**: la sigues editando tú (agregar un registro, cambiar una IP), pero `named` ya no la sirve directamente. En su lugar, mantiene una copia interna firmada — separada, gestionada por él — y es esa copia la que efectivamente se responde en las consultas y se transfiere a los secundarios.

```mermaid
graph LR
    A["db.groupNN.lab
(fuente sin firmar, la editas tú)"] -->|KASP firma internamente| B["copia firmada
(gestionada por named)"]
    B -->|AXFR/IXFR, sin cambios desde el módulo 3| C["Secundarios"]
```

Esta separación entre "fuente sin firmar" y "copia firmada" —hoy interna, dentro del mismo proceso `named`— es exactamente el concepto que el [módulo 6](06-Arquitectura-Hidden-Signer.md) lleva un paso más allá, separándolas en dos servidores físicos distintos.

Por eso el archivo de zona está en `/var/lib/bind/` desde el módulo 3: `named` escribe la copia firmada (`db.groupNN.lab.signed`) y sus journals en el mismo directorio que la fuente, y en `/etc/bind` no puede (`permission denied`).

Antes de activar la política hace falta un directorio para las claves, con permisos correctos para el usuario `bind` (mismo tipo de detalle de permisos que vimos con AppArmor en el módulo 3 — si usas una ruta fuera de `/etc/bind`, `/var/cache/bind` o `/var/lib/bind`, hay que actualizar el perfil):

```
$ sudo mkdir -p /etc/bind/keys/groupNN.lab
$ sudo chown bind:bind /etc/bind/keys/groupNN.lab
```

## Configurando una dnssec-policy

En `named.conf.options` (o un archivo separado incluido desde ahí), **fuera** del bloque `options { … };`, se declara la política:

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

Algunas notas sobre esta política de ejemplo:

- **Algoritmo `ecdsap256sha256`** — el mismo algoritmo 13 que vimos en los RRSIG de `isc.org` en el módulo 2. Vas a ver el mismo número en el `dig` más abajo.
- **`ksk lifetime unlimited`** — no rota automáticamente; el rollover de KSK, cuando se necesite, se dispara a mano (tiene sentido: cada rollover de KSK implica coordinar el DS en el padre, no es algo para dejar en piloto automático).
- **`zsk lifetime P90D`** — rota cada 90 días sin intervención.
- **Sin `nsec3param`** — al no declararlo, la política usa **NSEC**, lo mismo que vimos en el módulo 2. NSEC3 es una opción explícita (`nsec3param ...`) que se cubre en el módulo 7.

> Nota sobre el formato de duración: todos esos valores (`P90D`, `PT1H`, `P5D`...) son duraciones ISO 8601, no una sintaxis propia de BIND. La `P` inicial marca "período"; lo que sigue son dígitos y una letra de unidad. Si en el medio aparece una `T`, todo lo que va después de la `T` son unidades de tiempo del día (horas/minutos/segundos) en vez de unidades de fecha (días/semanas/meses/años) — la `T` existe porque `M` sola es ambigua entre "meses" y "minutos", y separa un lado del otro.
>
> | Notación | Significado |
> | --- | --- |
> | `P90D` | 90 días |
> | `P2W` | 2 semanas |
> | `P1D` | 1 día |
> | `PT1H` | 1 hora |
> | `PT10M` | 10 minutos (la `T` la distingue de `P10M`, que serían 10 *meses*) |
>
> Vas a ver esta misma notación en cada `dnssec-policy` del resto del curso, y con valores bien cortos (minutos en vez de días o semanas) cuando en el módulo 5 achiquemos `signatures-validity`/`signatures-refresh` a propósito, para forzar un escenario de firma vencida sin esperar semanas.

Y en la zona, dentro de `named.conf.local`:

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

Todo lo demás (`allow-transfer`, `also-notify`, la ACL/TSIG) es exactamente lo que configuramos en el módulo 3 — no cambia nada del lado de la transferencia de zona.

## Firmado automático de zona

Validar y aplicar la configuración nueva:

```
$ named-checkconf
$ sudo rndc reconfig
```

Ojo con el comando: lo que cambió es la **configuración** de la zona (`named.conf.local`), no sus datos, así que hace falta `rndc reconfig` (o `rndc reload` sin nombre de zona). `rndc reload groupNN.lab` solo vuelve a leer el archivo de zona: responde `zone reload up-to-date`, la política no se aplica, y `rndc dnssec -status groupNN.lab` dice `Zone does not have dnssec-policy`.

En el log, `named` va a mostrar que generó las claves y empezó a firmar:

```
$ journalctl -u named --since "1 min ago" | grep groupNN
... zone groupNN.lab/IN (signed): reconfiguring zone keys
... keymgr: DNSKEY groupNN.lab/ECDSAP256SHA256/54915 (KSK) created for policy operadores
... keymgr: DNSKEY groupNN.lab/ECDSAP256SHA256/41230 (ZSK) created for policy operadores
... DNSKEY groupNN.lab/ECDSAP256SHA256/54915 (KSK) is now published
... DNSKEY groupNN.lab/ECDSAP256SHA256/54915 (KSK) is now active
... DNSKEY groupNN.lab/ECDSAP256SHA256/41230 (ZSK) is now published
... DNSKEY groupNN.lab/ECDSAP256SHA256/41230 (ZSK) is now active
... zone groupNN.lab/IN (signed): next key event: ...
```

Las claves quedan en el directorio que declaramos, y la copia firmada junto a la fuente:

```
$ ls /etc/bind/keys/groupNN.lab/
KgroupNN.lab.+013+41230.key  KgroupNN.lab.+013+41230.private  KgroupNN.lab.+013+41230.state
KgroupNN.lab.+013+54915.key  KgroupNN.lab.+013+54915.private  KgroupNN.lab.+013+54915.state

$ ls /var/lib/bind/
db.groupNN.lab  db.groupNN.lab.jbk  db.groupNN.lab.signed  db.groupNN.lab.signed.jnl
```

`+013+` en el nombre del archivo es justamente el algoritmo (13 = ECDSAP256SHA256) — el mismo número que veníamos rastreando desde el módulo 2. Los key id (41230, 54915) son arbitrarios, generados al crear cada clave — no se eligen a mano, y los tuyos van a ser otros. Cada clave tiene tres archivos: la clave pública (`.key`), la privada (`.private`) y el estado de KASP (`.state`), del que se habla en el módulo 6.

Para ver el estado de las claves en cualquier momento sin ir al log:

```
$ sudo rndc dnssec -status groupNN.lab
dnssec-policy: operadores
current time:  ...

key: 54915 (ECDSAP256SHA256), KSK
  published:      yes - since ...
  key signing:    yes - since ...

  No rollover scheduled
  - goal:           omnipresent
  - dnskey:         rumoured
  - ds:             hidden
  - key rrsig:      rumoured

key: 41230 (ECDSAP256SHA256), ZSK
  published:      yes - since ...
  zone signing:   yes - since ...

  Next rollover scheduled on ...
  - goal:           omnipresent
  - dnskey:         rumoured
  - zone rrsig:     rumoured
```

`rumoured` quiere decir que la clave recién se publicó y todavía puede no estar en todas las cachés; `ds: hidden`, que el DS todavía no está en el padre. Estos estados se ven en detalle en el módulo 7.

(En documentación anterior a KASP vas a ver `rndc signing -list` para esto. Con `dnssec-policy`, BIND lo rechaza: `zone uses dnssec-policy, use rndc dnssec command instead`.)

## Verificación de la firma

Con `dig`, ahora `groupNN.lab.` responde con RRSIG y DNSKEY, igual que vimos con `isc.org` en el módulo 2 — y con el mismo patrón: la KSK (54915) firma el DNSKEY RRset, la ZSK (41230) firma todo lo demás:

```
$ dig @127.0.0.1 groupNN.lab DNSKEY +dnssec +multiline
groupNN.lab.  3600 IN DNSKEY 256 3 13 (
              ...base64...
              ) ; ZSK; alg = ECDSAP256SHA256 ; key id = 41230
groupNN.lab.  3600 IN DNSKEY 257 3 13 (
              ...base64...
              ) ; KSK; alg = ECDSAP256SHA256 ; key id = 54915
groupNN.lab.  3600 IN RRSIG DNSKEY 13 2 3600 (
              ... 54915 groupNN.lab. ... )

$ dig @127.0.0.1 www.groupNN.lab A +dnssec +short
10.53.G.10
A 13 3 3600 20261221185048 20261207212738 41230 groupNN.lab. ...
```

Los secundarios sirven la misma zona firmada sin que hayas tocado su configuración: `dig @10.53.G.11 www.groupNN.lab A +dnssec +short` devuelve lo mismo.

`delv` valida la cadena de confianza de punta a punta, no solo que la firma exista. Para eso necesita un resolver recursivo que le traiga cada eslabón (el DS del padre, las DNSKEY), así que no se le pregunta al autoritativo sino a un resolver. En internet, `delv @<tu resolver> …` valida desde el ancla de la raíz que trae incorporada; en el laboratorio, `lab.` no cuelga de la raíz real, así que se usa `delv-lab`, que es `delv` con el ancla de confianza de `lab.` (capítulo 08), contra el resolver del master:

```
$ delv-lab @10.53.0.1 www.groupNN.lab A
; unsigned answer
www.groupNN.lab.	3600	IN	A	10.53.G.10
```

Ese `unsigned answer` (zona insegura) es **esperado en este punto** — no es un error. `delv` (y cualquier validador real) no tiene forma de confiar en la KSK de `groupNN.lab.` todavía, porque el DS que la certificaría no está publicado en el padre: `lab.` prueba, con un NSEC firmado, que no hay DS para tu zona, y el validador la trata como no firmada. La zona está firmada y es internamente consistente, pero la cadena de confianza del módulo 1 todavía tiene un eslabón roto — falta el próximo paso.

`dnssec-verify` chequea la firma completa sin depender del padre — sirve para confirmar que la firma es correcta antes de publicar nada. Dos detalles antes de correrlo: dale a `named` un minuto para terminar de firmar la zona completa (antes de eso, `dnssec-verify` responde `No valid NSEC/NSEC3 chain`), y vuelca al archivo los cambios que todavía están en el journal con `rndc sync`. El archivo firmado, además, está en formato binario (`raw`), así que hay que indicarlo con `-I raw`:

```
$ sudo rndc sync groupNN.lab
$ dnssec-verify -I raw -o groupNN.lab /var/lib/bind/db.groupNN.lab.signed
Loading zone 'groupNN.lab' from file '/var/lib/bind/db.groupNN.lab.signed'

Verifying the zone using the following algorithms:
- ECDSAP256SHA256
Zone fully signed:
Algorithm: ECDSAP256SHA256: KSKs: 1 active, 0 stand-by, 0 revoked
                            ZSKs: 1 active, 0 stand-by, 0 revoked
```

## Publicación del DS en el padre

El DS es un hash de la KSK — se genera a partir del archivo de clave pública de la KSK, no de la zona firmada. Para encontrar ese archivo, busca el comentario que BIND pone en cada `.key`:

```
$ grep -l "key-signing" /etc/bind/keys/groupNN.lab/*.key
/etc/bind/keys/groupNN.lab/KgroupNN.lab.+013+54915.key
$ dnssec-dsfromkey /etc/bind/keys/groupNN.lab/KgroupNN.lab.+013+54915.key
groupNN.lab. IN DS 54915 13 2 A94C3B1F...
```

Ese registro (key tag, algoritmo, tipo de digest — 2 es SHA-256 —, hash) es lo que se sube al **padre** — el registrador o el operador del TLD, en el mismo lugar donde se gestionan los NS y el glue vistos en el módulo 3; en el laboratorio, la parte **DS** de la pestaña **Registrador** de la página. El flujo:

1. Confirmar que la zona ya está sirviendo RRSIG/DNSKEY válidos (paso anterior) — **nunca publicar el DS antes de esto**. Si el DS está en el padre pero la zona no firma correctamente, cualquier resolver validador empieza a rechazar toda la zona.
2. Cargar el DS en el panel del registrador/TLD, y comprobar que el padre lo publica: `dig +norec @10.53.0.1 groupNN.lab DS`.
3. Esperar propagación (TTL del DS en el padre + caché de resolvers, igual que con los NS en el módulo 3).
4. Volver a correr `delv` — con el DS ya propagado, el resultado debería pasar de `unsigned answer` a validado:

```
$ delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
www.groupNN.lab.	3600	IN	A	10.53.G.10
www.groupNN.lab.	3600	IN	RRSIG	A 13 3 3600 ...
```

Un `dig www.groupNN.lab A` contra el resolver muestra ahora el flag `ad`: el resolver validó la respuesta. Con esto, la cadena de confianza del módulo 1 queda completa: en internet, raíz → TLD → tu zona; en el laboratorio, ancla de `lab.` → `lab.` → `groupNN.lab.`

## Rollovers: panorama general

KASP ya está rotando la ZSK cada 90 días según la política, sin que haga falta ningún paso manual — el rollover completo (publicar la clave nueva, empezar a firmar con ella, retirar la vieja) ocurre solo, con superposición suficiente para que no haya ventana donde una firma sea inválida.

La KSK es distinta: como su rollover implica actualizar el DS en el padre, y KASP no tiene acceso al panel del registrador, ese paso siempre requiere intervención humana — es la única parte del ciclo que no se puede dejar en automático. Si se rota la KSK sin actualizar el DS a tiempo, la validación se rompe para toda la zona.

Los estados internos de una clave durante un rollover, los tiempos de seguridad entre cada estado, y cómo observar un rollover en curso con `dnssec-settime`/`rndc dnssec -status`, se ven en detalle en el [módulo 7](07-DNSSEC-Avanzado.md).

## Resumen

| Concepto | Qué logra |
| --- | --- |
| `dnssec-policy` | Perfil reutilizable: algoritmo, tiempos de vida de KSK/ZSK, parámetros de firma |
| `inline-signing yes` | El archivo de zona pasa a ser fuente sin firmar; `named` mantiene la copia firmada por separado, en el mismo directorio |
| `rndc reconfig` | Aplica un cambio en la configuración de una zona; `rndc reload zona` solo relee sus datos |
| `rndc dnssec -status` | Estado de las claves de una zona con `dnssec-policy` |
| `dnssec-dsfromkey` | Genera el registro DS a partir de la KSK, para publicar en el padre |
| DS en el padre | Cierra la cadena de confianza — sin esto, la zona firma pero nadie la valida |
| Rollover de ZSK vs KSK | El de ZSK es automático e interno; el de KSK requiere actualizar el DS a mano |

- El mismo primario del módulo 3 ahora firma la zona; los secundarios siguen funcionando sin cambios.
- Firmar la zona no alcanza por sí solo — sin el DS publicado en el padre, un validador real la sigue viendo como insegura (`unsigned answer`).
- Siguiente: [05-Monitoreo-Troubleshooting.md](05-Monitoreo-Troubleshooting.md) — qué vigilar en una zona firmada y cómo diagnosticar cuando algo falla.
