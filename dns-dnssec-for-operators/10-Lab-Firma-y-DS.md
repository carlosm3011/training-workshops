# 10 - Laboratorio: firma de la zona y publicación del DS

Este laboratorio lleva al terreno el módulo 4: firmar tu zona con KASP en BIND, publicar el DS en `lab.` desde la página, y verificar la cadena de confianza con `delv-lab`, también rota a propósito. Cómo entrar al laboratorio, la página y `delv-lab` están en el capítulo 08.

Como en el capítulo 08, `groupNN` es tu grupo con dos dígitos y `G` el mismo número sin el cero: el grupo 3 tiene la zona `group03.lab.` y su primer nodo es `10.53.3.10`.

## Objetivo y punto de partida

Al empezar, tu zona `groupNN.lab.` ya funciona como al final del capítulo 09, sin que hayas hecho nada: el laboratorio la preparó. `groupNN-0` es el primario y `groupNN-1` y `groupNN-2` son secundarios, con transferencias autenticadas con la clave TSIG `transfer-key` y NOTIFY; la zona tiene el registro `mail` y el serial `2026112702`. La zona no está firmada y no hay DS en `lab.`.

Objetivo: `groupNN-0` firma `groupNN.lab.` con KASP (firma inline), los secundarios sirven la zona firmada sin cambios, y publicas el DS en `lab.` desde la página. Al final, la cadena de confianza está completa desde `lab.`.

## 0. Comprueba el punto de partida

Antes de firmar, confirma que lo que el laboratorio preparó funciona. Si algo de esto falla, avisa al instructor: puede devolver tu grupo al punto de partida.

La clave TSIG está en los tres nodos, y `named.conf.local` la incluye. En cada nodo:

```
# ls -l /etc/bind/transfer-key.key
# grep -n transfer-key /etc/bind/named.conf.local
```

El archivo es de `root:bind` con permisos `-rw-r-----`. `grep` la encuentra en el `include` de la línea 1 y, además, en el primario en `allow-transfer { key transfer-key; }` y en los secundarios en `primaries { 10.53.G.10 key transfer-key; }`. Los tres nodos sirven la zona con el mismo serial:

```
# dig @10.53.G.10 groupNN.lab SOA +short
# dig @10.53.G.11 groupNN.lab SOA +short
# dig @10.53.G.12 groupNN.lab SOA +short
```

Un cambio en el primario llega a los secundarios. En `groupNN-0`, agrega al final de `/var/lib/bind/db.groupNN.lab` la línea

```zone
prueba.groupNN.lab. IN  TXT   "punto de partida"
```

cambia el serial de `2026112702` a `2026112703` y recarga la zona:

```
# named-checkzone groupNN.lab /var/lib/bind/db.groupNN.lab
# rndc reload groupNN.lab
# dig @10.53.G.11 prueba.groupNN.lab TXT +short
# dig @10.53.G.12 prueba.groupNN.lab TXT +short
```

En unos segundos, los dos secundarios responden `"punto de partida"`. Y la zona sigue cerrada para quien no tiene la clave: `dig @10.53.G.10 groupNN.lab AXFR` termina en `Transfer failed.`

Con eso, tu zona está lista para firmar.

## 1. Directorio de claves y política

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

## 2. Activar la firma inline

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

## 3. Verificar la firma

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

## 4. Publicar el DS en `lab.`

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

## 5. La cadena completa

```
# dig www.groupNN.lab A +dnssec
# delv-lab @10.53.0.1 www.groupNN.lab A
; fully validated
```

`dig` muestra el flag `ad` (el resolver del master validó la respuesta) y `delv-lab` dice `fully validated`. La cadena de confianza del módulo 1 está completa: ancla de `lab.` → `lab.` → `groupNN.lab.`

## Ver cada paso

`+vtrace` muestra el razonamiento del validador. Con la cadena completa, filtrando las líneas importantes:

```
# delv-lab @10.53.0.1 groupNN.lab SOA +vtrace
;; fetch: groupNN.lab/SOA
;; fetch: groupNN.lab/DNSKEY
;; fetch: groupNN.lab/DS
;; fetch: lab/DNSKEY
;; validating lab/DNSKEY: verify rdataset (keyid=57909): success
;; validating lab/DNSKEY: marking as secure (DS)
;; validating groupNN.lab/DS: verify rdataset (keyid=57909): success
;; validating groupNN.lab/DS: marking as secure, noqname proof not needed
;; validating groupNN.lab/DNSKEY: verify rdataset (keyid=33060): success
;; validating groupNN.lab/DNSKEY: marking as secure (DS)
;; validating groupNN.lab/SOA: verify rdataset (keyid=21131): success
;; validating groupNN.lab/SOA: marking as secure, noqname proof not needed
; fully validated
```

Las líneas `fetch` suben desde tu registro hasta `lab.`: para validar el SOA, `delv` necesita la DNSKEY de tu zona; para confiar en ella, el DS en `lab.`; para confiar en el DS, la DNSKEY de `lab.`. Las líneas `validating` bajan de nuevo, y cada una es un eslabón de la cadena:

1. **Ancla → DNSKEY de `lab.`**: la clave de `lab.` (keyid 57909) coincide con el ancla de confianza (`marking as secure (DS)`).
2. **`lab.` → DS de tu zona**: el DS que publicaste está firmado por la clave de `lab.`
3. **DS → tu KSK**: tu KSK (33060 en el ejemplo) coincide con ese DS, y firma el conjunto DNSKEY de tu zona.
4. **Tu ZSK → el dato**: tu ZSK (21131 en el ejemplo) firma el SOA.

Los key tags de tu zona son otros; los de `lab.` son los mismos para todos los grupos de un mismo laboratorio.

Otras dos opciones útiles:

- `+rtrace` muestra solo las consultas que hace `delv`.
- `+mtrace` muestra además las respuestas completas.

## Una respuesta negativa también se valida

```
# delv-lab @10.53.0.1 noexiste.groupNN.lab A +vtrace
...
;; validating noexiste.groupNN.lab/A: nonexistence proof(s) found
; negative response, fully validated
```

`delv` valida los registros NSEC (módulo 2) que prueban que el nombre no existe, y también que no hay un comodín que lo cubra.

## Romperla a propósito

Estos ejercicios muestran cómo se ve una cadena rota. El panel limpia la caché del resolver del master después de cada cambio, así que el efecto se ve enseguida. Al terminar, deja publicado el DS correcto.

1. **Sin DS**: en el panel, **Quitar** tu DS. Vuelve a correr `delv-lab @10.53.0.1 groupNN.lab SOA +vtrace` y `dig www.groupNN.lab A`. La respuesta sigue llegando, pero sin `ad`, y `delv` termina en `; unsigned answer`: en la traza, `lab.` prueba con un NSEC firmado que no hay DS para tu zona (`nonexistence proof(s) found`, `falling back to insecurity proof`). La zona pasa a ser insegura: firmada, pero sin nadie que la certifique.
2. **DS equivocado**: quita tu DS y publica uno con un carácter del digest cambiado (el panel solo revisa el formato, igual que un registrador real). Ahora `dig www.groupNN.lab A` devuelve `SERVFAIL`: el DS dice que la zona está firmada, pero ninguna clave coincide, así que el resolver no puede confiar en nada de la zona. Con `dig +cd` (*checking disabled*: "no valides, dame los datos") la respuesta vuelve a aparecer: los datos están, lo que falla es la cadena.

   `delv-lab … +vtrace` a secas solo dice `resolution failed: failure`, porque el resolver del master, que valida, se niega a entregarle los datos. Pídele que no valide con `+cdflag`, y `delv` hace toda la validación por su cuenta y muestra dónde se rompe:

   ```
   # delv-lab @10.53.0.1 groupNN.lab SOA +vtrace +cdflag
   ...
   ;; validating groupNN.lab/DS: marking as secure, noqname proof not needed
   ;; validating groupNN.lab/DNSKEY: no DNSKEY matching DS
   ;; validating groupNN.lab/DNSKEY: no valid signature found (DS)
   ;; resolution failed: broken trust chain
   ```

   El DS es auténtico (`lab.` lo firmó), pero ninguna DNSKEY de tu zona coincide con él. Es el escenario 2 del [módulo 5](05-Monitoreo-Troubleshooting.md).
3. **Arreglarlo**: quita el DS equivocado, publica el correcto y comprueba que vuelve `fully validated`.

