# Scenarios

A scenario is one lab session: a guide (a chapter of the course book) and the state the lab starts in, prepared by scripts so each group begins where the guide does. For example, "zone signing" starts with each group's zone already served by a primary and two secondaries with TSIG, because that's not what it teaches. The whole lab runs one scenario at a time, chosen by the instructor (milestone M1; this format is #53).

`blank` is the default: the nodes as `just init` leaves them (BIND installed and running, no zones) and `lab.` delegating each group's zone to `ns0`–`ns2` with glue.

Starting states are made only by these scripts, run by `just` (#54) and by the web page through the same code (#57). Nothing about them is done by hand.

## Files

```
scenarios/
  catalog.sh            checks every scenario and lists them (`just scenarios`)
  <name>/
    scenario.env        title, description, chapter, order (required)
    setup.sh            brings one node to the starting state (required)
    lab.sh              the group's records in lab. at the start (optional)
    solve.sh, check.sh  the guide's steps and their checks (#55)
```

`<name>` is lowercase letters, digits and `-`, starting with a letter: `tsig`, `signing`, `hidden-signer`. It's what the instructor types (`just scenario=signing …`).

### scenario.env

```sh
TITLE="Transferencias seguras con TSIG"
DESCRIPTION="Un primario y dos secundarios, con transferencias autenticadas y NOTIFY."
CHAPTER="09-Lab-Transferencias-TSIG.md"
ORDER="10"
```

| Key | Meaning |
|---|---|
| `TITLE` | Shown to the instructor and the groups, in Spanish. |
| `DESCRIPTION` | One line for the instructor's list. |
| `CHAPTER` | The guide: a chapter file in `dns-dnssec-for-operators/`, which the web page shows under **Guía** while the scenario is active (#56). |
| `ORDER` | A number for sorting the list; `blank` is 0. |

All four are required, each on a line of its own, exactly `KEY="value"` with double quotes and no `"` or tab inside the value. Comments (`#`) and blank lines are fine. The file is parsed, never run, so shell syntax like `$VAR` or `$(…)` is taken literally. The web app reads it with the same rules.

### setup.sh

Runs once **on each node** of a group, as root inside the container, from a node that `just` has already cleared back to the image's BIND configuration with no zones (#54). It gets these environment variables:

| Variable | Example |
|---|---|
| `GROUP` | `group03` |
| `NN`, `G` | `03`, `3` (as in the guide: names use `NN`, addresses `G`) |
| `NODE` | `0`, `1` or `2` (`groupNN-0` is the first node) |
| `ZONE` | `group03.lab` |
| `IPV4`, `IPV6` | this node's addresses: `10.53.3.10`, `fd53::3:10` |
| `NODE0_IPV4` … `NODE2_IPV6` | all three nodes' addresses |
| `MASTER4`, `MASTER6` | `10.53.0.1`, `fd53::1` |

It may:
- write BIND's configuration and data: `/etc/bind/` (`named.conf.local`, `named.conf.options`, keys), `/var/lib/bind/`, `/var/cache/bind/`;
- start, restart or reload named (`systemctl`, `rndc`), and wait for it;
- run BIND's tools (`tsig-keygen`, `dnssec-keygen`, `dig`, …).

It must:
- be **idempotent**: running it twice gives the same state;
- work **without the Internet** (no `apt`, no downloads);
- touch **only its own node**. Anything shared between a group's nodes, such as a TSIG secret, must be derived the same way on each node (for example from the group and a fixed label), because nodes can't read each other's files;
- exit non-zero, with a message on stderr, if the node didn't reach the state.

`blank/setup.sh` does nothing.

### lab.sh (optional)

Runs **on the host**, once per group, after every node's `setup.sh`, with the same variables except `NODE` and the node's own `IPV4`/`IPV6`. It prints the group's records in `lab.` at the start, one per line in zone-file form without TTL or class:

```
group03.lab. NS ns1.group03.lab.
ns1.group03.lab. A 10.53.3.11
group03.lab. DS 12345 13 2 3F8A…
```

`just` replaces the group's NS, glue and DS records in `lab.` with exactly these (#54). It may read from the group's nodes with `docker exec`, for example to get a DS with `dnssec-dsfromkey` on the signer. Without `lab.sh`, a group starts with the default delegation, `ns0`–`ns2` with A and AAAA glue and no DS.

## Checking the catalog

```sh
just scenarios          # check and list: name, title, chapter, description
just test-catalog       # the checks themselves, on broken examples
```

`just scenarios` fails, listing every problem, if a scenario has a bad name, no `scenario.env` or `setup.sh`, a missing, unknown or repeated key, a non-numeric `ORDER`, a `CHAPTER` that isn't in the book, or a script with a bash syntax error, or if `blank` is missing. The web image's build will run the same check (#56).
