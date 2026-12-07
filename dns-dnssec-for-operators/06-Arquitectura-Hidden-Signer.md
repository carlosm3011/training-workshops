# 06 - Arquitectura con hidden signer

En el [módulo 4](04-Firmando-con-BIND-y-KASP.md) señalamos algo que quedó pendiente: dentro del mismo proceso `named`, inline-signing ya separa la **fuente sin firmar** de la **copia firmada** — son dos cosas distintas, solo que conviven en el mismo servidor. Este módulo lleva esa misma separación un paso más allá: a dos servidores físicos distintos, donde el que firma **nunca** es alcanzable directamente desde internet.

## Motivación: separar la firma de la publicación

Hasta acá, `ns0` (`10.53.G.10`, el primario del módulo 3, firmando desde el módulo 4) hace dos trabajos a la vez: sostiene las claves privadas y firma la zona, **y** está públicamente delegado como `ns0.groupNN.lab.`, respondiendo consultas de cualquiera en internet. Eso significa que cualquier vulnerabilidad en el servicio DNS público — un bug de `named`, una consulta malformada, un ataque de denegación de servicio — pone en juego, en el peor caso, al mismo proceso que tiene las claves privadas cargadas en memoria.

Un **hidden signer** (o *hidden master*) rompe esa combinación: el servidor que firma no publica nada directamente. Solo un puñado de servidores públicos, de confianza explícita, lo consultan por transferencia de zona — y son esos servidores públicos, sin ninguna clave privada, los que efectivamente responden a internet.

## Ventajas

- **Superficie de ataque reducida**: el signer no acepta consultas DNS comunes de nadie. No hay superficie pública para bugs de parseo, amplificación, ni reconocimiento — el único protocolo que expone es la transferencia de zona, y solo hacia IPs específicas y autenticadas.
- **Aislamiento de claves privadas**: comprometer un servidor público (`ns1`, `ns2`) no expone ninguna clave — esas máquinas nunca tuvieron una KSK ni una ZSK, solo la zona ya firmada.
- **Disponibilidad**: los servidores públicos pueden multiplicarse y distribuirse geográficamente sin multiplicar el riesgo de exposición de claves. Si el signer queda temporalmente inalcanzable, los públicos siguen respondiendo con la última zona firmada que tienen — hasta que las firmas se acerquen a vencer (el mismo escenario que reprodujimos en el módulo 5).

## Componentes y flujo

```mermaid
graph TD
    subgraph "Red de administración, sin acceso público"
        SRC["Zona sin firmar
(editada a mano)"] --> SIGNER["signer.groupNN.lab
10.53.G.10 — hidden signer
KSK + ZSK privadas"]
    end
    SIGNER -->|"AXFR/IXFR, solo con la clave TSIG"| NS1["ns1.groupNN.lab
10.53.G.11 — público"]
    SIGNER -->|"AXFR/IXFR, solo con la clave TSIG"| NS2["ns2.groupNN.lab
10.53.G.12 — público"]
    NS1 --> INTERNET["Resolvers / internet"]
    NS2 --> INTERNET
```

Observa que el signer no tiene ninguna flecha hacia "Resolvers / internet" — esa es exactamente la propiedad que estamos construyendo.

## Migrar `groupNN.lab.` a esta arquitectura

`10.53.G.10` deja de llamarse `ns0.groupNN.lab.` — ese nombre implica "nameserver público", y ya no lo es. Pasa a ser `signer.groupNN.lab.`, y sale por completo del NS RRset de la zona. `ns1` y `ns2` (`10.53.G.11` y `.12`) siguen exactamente igual — ya eran secundarios de `10.53.G.10` desde el módulo 3, y eso no cambia; solo cambia qué es `10.53.G.10` de cara al mundo. Como son dos, la zona no queda con un único punto público (la misma razón del módulo 3 para tener más de un servidor autoritativo); si tuvieras un solo secundario, habría que agregar otro antes de esconder al primario.

| Servidor | Antes | Después |
| --- | --- | --- |
| `groupNN-0` (`10.53.G.10`) | `ns0`, primario público | `signer`, firma y transfiere, no responde consultas |
| `groupNN-1` (`10.53.G.11`) | `ns1`, secundario | `ns1`, público, sin cambios de rol |
| `groupNN-2` (`10.53.G.12`) | `ns2`, secundario | `ns2`, público, sin cambios de rol |

### 1. Archivo de zona: sale `ns0`, y el SOA apunta al signer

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

Es la fuente sin firmar, `/var/lib/bind/db.groupNN.lab` en el signer: con firma inline es la que sigues editando a mano, y `named` firma la versión nueva al recargarla (`rndc reload groupNN.lab`). Dos cambios respecto al módulo 3, además del serial, y los dos son intencionales:

- **El MNAME del SOA (`signer.groupNN.lab.`) no aparece en el NS RRset.** No es un error — el MNAME identifica al servidor donde se originan los cambios de la zona, no tiene por qué ser público, y en una arquitectura hidden-signer casi nunca lo es. Vale la pena dejarlo explícito en la documentación del equipo, porque a primera vista parece una inconsistencia.
- **`ns0.groupNN.lab.` desaparece**, con sus direcciones. No se apunta a otra IP, no queda como alias — se borra. Dejar un NS "fantasma" apuntando a un host que ya no responde consultas públicas es peor que no tenerlo: un resolver que todavía lo recuerde va a intentar consultarlo y fallar antes de probar con `ns1`/`ns2`.

### 2. El signer: firma, pero no atiende consultas públicas

`named.conf.local` en `10.53.G.10`, sin cambios respecto del módulo 4:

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

Lo nuevo va en `named.conf.options`:

```
options {
    recursion no;
    allow-recursion { none; };
    allow-query { none; };
    ...
};
```

`allow-query { none; }` es la pieza que realmente hace a este servidor "hidden": en el módulo 3 controlamos quién puede *transferir* la zona completa (`allow-transfer`), pero el servidor seguía respondiendo consultas normales (`dig A`) a cualquiera. Acá se lo negamos incluso eso — el signer rechaza (`REFUSED`) cualquier consulta DNS común, de cualquiera, incluso por su propia zona. Su única función de red es firmar, notificar y transferir a `ns1`/`ns2`. (Conviene hacer este paso al final, después de cambiar la delegación en el padre — paso 4 —, para que el signer no deje de responder mientras todavía figura como servidor público.)

### 3. Los servidores públicos: aceptar NOTIFY solo del signer

La zona de `ns1` y `ns2` no necesita ningún cambio — ya eran secundarios de `10.53.G.10` (`primaries { 10.53.G.10 key transfer-key; };`), y siguen siéndolo; lo único que cambió es qué es `10.53.G.10` puertas afuera.

Un endurecimiento nuevo acá, del lado de los públicos: restringir de quién aceptan un NOTIFY, para que nadie pueda gatillarles una retransferencia con un NOTIFY falsificado:

```
options {
    allow-notify { 10.53.G.10; };
};
```

### 4. Actualizar NS y glue en el padre

Mismo procedimiento del módulo 3, ahora con contenido real que cambia: quitar el NS y el glue de `ns0` (`10.53.G.10`, `fd53::G:10`), mantener los de `ns1` y `ns2`. El orden importa para no dejar una ventana de delegación rota:

1. Mientras cambias la zona (paso 1), el padre sigue delegando a los tres: `ns0` todavía responde.
2. Confirmar que `ns1` y `ns2` ya están sirviendo la zona firmada correctamente (`dig`/`delv` contra ambos).
3. Recién ahí, quitar `ns0` del padre — en el laboratorio, en la parte **Servidores de nombres** de la pestaña **Registrador**, dejando solo las líneas de `ns1` y `ns2` — y comprobarlo con `dig +norec @10.53.0.1 groupNN.lab NS`.
4. Esperar el TTL del NS/glue viejo antes de esconder al signer (`allow-query { none; }`, paso 2) y dar la migración por terminada — algunos resolvers van a seguir intentando `ns0` hasta que ese TTL expire.

Si la zona tuviera un solo secundario, el paso previo sería agregar el nuevo público (glue + NS) al padre **antes** de sacar `ns0`: sacarlo primero deja a la zona con un único servidor público durante la transición — exactamente el escenario de punto único de falla que el módulo 3 buscaba evitar.

### 5. Verificar

```
$ dig @10.53.G.11 www.groupNN.lab A +dnssec +short    # ns1, responde firmado
$ dig @10.53.G.12 www.groupNN.lab A +dnssec +short    # ns2, responde firmado
$ dig @10.53.G.10 www.groupNN.lab A                    # el signer
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, ...
$ delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
```

Ese `REFUSED` **es el resultado esperado** — si `10.53.G.10` contesta esa consulta con datos, `allow-query { none; }` no está funcionando como debería. Fíjate que es una negativa, no un silencio: `named` recibe el paquete y lo rechaza. Para que la consulta ni siquiera llegue —y el `dig` termine en `connection timed out`— hace falta un firewall delante, que es la primera capa de las buenas prácticas de abajo. La validación no cambió: el DS en el padre sigue apuntando a la misma KSK, que nunca salió del signer.

## Buenas prácticas

**Control de acceso**, más allá de lo ya configurado arriba: el firewall (o el security group, según dónde viva esto) debería negar por completo el tráfico entrante al signer salvo desde las IPs de `ns1` y `ns2` — `allow-query`/`allow-transfer` en `named.conf` son la segunda capa, no la única. Si alguien puede llegar por red al puerto 53 del signer aunque `named` se niegue a responder, sigue habiendo superficie (el propio proceso `named` recibiendo paquetes y contestando `REFUSED`). El acceso administrativo (SSH, `rndc` remoto si aplica) merece el mismo tratamiento: red de gestión separada, no la misma que usan los clientes DNS.

**Monitoreo**: nada nuevo que agregar acá — todo lo del módulo 5 (vencimiento de firmas, sincronía de seriales, DS vs. DNSKEY) aplica igual, salvo que ahora hay que vigilarlo contra `ns1`/`ns2`, no contra el signer, porque el signer es precisamente el servidor al que no se le hacen consultas normales.

**Backups de claves**:

- Lo que hay que respaldar no es solo `KgroupNN.lab.+013+*.key`/`.private` — KASP también mantiene archivos de estado (`.state`: metadata de cada clave, cuándo se publicó, cuándo entra en uso, próximos eventos) en el mismo directorio. Un backup que solo copia las claves y no ese estado puede reconstruir la criptografía pero pierde el historial que KASP usa para decidir el próximo paso de un rollover.
- Cifrado en reposo (el `key-directory` completo, no archivo por archivo) y al menos una copia fuera del propio signer — si el disco del signer se pierde sin backup, se pierde la zona firmable, no solo el servicio.
- La severidad de perder una clave no es la misma para las dos: perder la ZSK sin backup es molesto pero recuperable — KASP genera una nueva y rota, sin depender de nadie más. Perder la **KSK** sin backup es mucho peor: como el DS en el padre certifica esa KSK específica, no hay forma de "generar una nueva" sin repetir el procedimiento completo de publicación del DS del módulo 4 — con la zona efectivamente insegura mientras tanto.
- Probar la restauración, no solo hacerla. Un backup que nunca se restauró es una suposición, no una garantía.

## Resumen

| Concepto | Qué logra |
| --- | --- |
| `allow-query { none; }` en el signer | El signer responde `REFUSED` a las consultas DNS comunes — su única función de red es firmar y transferir; un firewall evita que lleguen |
| `allow-notify` en los públicos | Evita que un NOTIFY falsificado dispare una retransferencia no autorizada |
| MNAME del SOA ≠ un NS público | Normal en hidden-signer — el MNAME identifica el origen de los cambios, no implica reachability pública |
| Backup del `key-directory` completo | Incluye el estado de KASP, no solo las claves — necesario para no perder el historial de rollover |

- El signer nunca aparece en el NS RRset ni en el glue del padre — solo `ns1` y `ns2` lo hacen.
- La migración de un primario público a hidden signer es, en esencia, la misma disciplina de coherencia de NS/glue del módulo 3, aplicada a un cambio real: confirmar que los públicos sirven la zona antes de sacar al primario de la delegación.
- Siguiente: [07-DNSSEC-Avanzado.md](07-DNSSEC-Avanzado.md) — NSEC3 y la mecánica completa de rollovers gestionados por KASP.
