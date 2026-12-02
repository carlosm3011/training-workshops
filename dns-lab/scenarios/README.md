# Scenarios

A scenario is one lab session: a guide (a chapter of the course book) and the state the lab starts in, prepared by scripts so each group begins where the guide does. For example, "zone signing" starts with each group's zone already served by a primary and two secondaries with TSIG, because that's not what it teaches. The whole lab runs one scenario at a time, chosen by the instructor (milestone M1; this format is #53).

`blank` is the default: the nodes as `just init` leaves them (BIND installed and running, no zones) and `lab.` delegating each group's zone to `ns0`–`ns2` with glue.

Starting states are made only by these scripts. `apply.sh` is the one piece of code that runs them (#54): the `just` recipes call it, and so does the web page (#57, #58). Nothing about them is done by hand.

## Files

```
scenarios/
  catalog.sh            checks every scenario and lists them (`just scenarios`)
  apply.sh              puts groups at a scenario's start (#54)
  run.sh                runs a scenario's solve.sh or check.sh for a group (#55)
  lib.sh                functions for the scripts that run on the host
  <name>/
    scenario.env        title, description, chapter, order (required)
    setup.sh            brings one node to the starting state (required)
    setup-group.sh      brings the group to the starting state, on the host (optional)
    lab.sh              the group's records in lab. at the start (optional)
    solve.sh            does the guide's steps for one group (required by test-scenarios)
    check.sh            checks a group's start or end (required by test-scenarios)
```

`<name>` is lowercase letters, digits and `-`, starting with a letter: `tsig`, `signing`, `hidden-signer`, `resolver`, `resolver-hardening`. It's what the instructor types (`just scenario=signing …`).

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
| `CHAPTER` | The guide: a chapter file in `dns-dnssec-for-operators/`, which the web page shows under **Guía** while the scenario is active (#56). It must have exactly one paragraph explaining `groupNN` and `G` (with `` `G` `` or `` `NN` `` in code), which the page replaces with the group's own names, and no other placeholders than `groupNN`, `10.53.G.` and `fd53::G:`. |
| `ORDER` | A number for sorting the list; `blank` is 0. |

All four are required, each on a line of its own, exactly `KEY="value"` with double quotes and no `"` or tab inside the value. Comments (`#`) and blank lines are fine. The file is parsed, never run, so shell syntax like `$VAR` or `$(…)` is taken literally. The web app reads it with the same rules.

### setup.sh

Runs once **on each node** of a group, as root inside the container, from a node that `just` has already cleared back to the image's BIND configuration with no zones (#54). It gets these environment variables:

| Variable | Example |
|---|---|
| `GROUP` | `group03` |
| `NN`, `G` | `03`, `3` (as in the guide: names use `NN`, addresses `G`) |
| `NODE` | `0`, `1`, `2` or `3` (`groupNN-0` is the first node; `3` is the group's resolver, so a scenario that doesn't use it leaves it alone) |
| `ZONE` | `group03.lab` |
| `IPV4`, `IPV6` | this node's addresses: `10.53.3.10`, `fd53::3:10` |
| `NODE0_IPV4` … `NODE3_IPV6` | all the group's nodes' addresses: `0`–`2` authoritative, `3` the resolver (#79) |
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

### setup-group.sh (optional)

Some starting states can't be built one node at a time: a TSIG secret the three nodes share, say. `setup-group.sh` runs **on the host**, once per group, after every node's `setup.sh` and before `lab.sh`, sourced like `solve.sh` (below): with the group's variables, `lib.sh`'s functions, `set -euo pipefail`, and `$dir`, the catalog's directory. Its output is discarded; a failure stops the group with `groupNN: SCENARIO/setup-group.sh failed`.

**A scenario that starts where another ends reuses that one's code** rather than copying it: `signing/setup-group.sh` is one line, `. "$dir/tsig/solve.sh"`, so signing always starts exactly where tsig's guide leads. Its `check.sh start` likewise runs `tsig`'s `check.sh end`. And a chapter that repeats another's steps has a `solve.sh` that runs the same scripts: `hidden-signer` starts from blank, but its chapter 11 repeats chapters 09 and 10 in its first part, so its `solve.sh` runs `tsig/solve.sh` and `signing/sign.sh` (chapter 10's steps 1–5, split out of `signing/solve.sh` for this) before its own steps. `resolver` (#80) starts where `signing` ends: its `setup-group.sh` runs `tsig/solve.sh` and then `signing/solve.sh`, its `lab.sh` keeps the DS that left in `lab.` (the default delegation plus the KSK's DS, read from `-0`), and its `check.sh` runs `signing`'s `check.sh end` before its own checks, at both ends. `resolver-hardening` (#81) goes one step further: its `setup-group.sh` runs `resolver/setup-group.sh` and then `resolver/solve.sh`, its `lab.sh` runs `resolver/lab.sh`, and its `check.sh` runs `resolver`'s `check.sh end` first.

### lab.sh (optional)

Runs **on the host**, once per group, after every node's `setup.sh`, with the same variables except `NODE` and the node's own `IPV4`/`IPV6`. It prints the group's records in `lab.` at the start, one per line in zone-file form without TTL or class:

```
group03.lab. NS ns1.group03.lab.
ns1.group03.lab. A 10.53.3.11
group03.lab. DS 12345 13 2 3F8A…
```

`just` replaces the group's NS, glue and DS records in `lab.` with exactly these (#54). It may read from the group's nodes with `docker exec`, for example to get a DS with `dnssec-dsfromkey` on the signer. Without `lab.sh`, a group starts with the default delegation, `ns0`–`ns2` with A and AAAA glue and no DS.

### solve.sh and check.sh

Every scenario's guide must keep working as the lab and the book change, so each scenario can be run end to end by scripts (#55). Both run **on the host**, for one group, through `run.sh` (below), which sources them after `lib.sh` with the group's variables set (as for `lab.sh`) and `set -euo pipefail`.

- **`solve.sh`** does the guide's steps for one group, **the way a student would**: the same commands, in the same nodes, with the same files and contents as the chapter shows. Commands typed in a node's terminal go through `node_sh N <<EOF … EOF`; what the guide does in the web page (publishing a DS, changing the delegation) goes through `lab_set`, which changes `lab.` the way the page does. **Rule: a reviewer can follow the chapter side by side with `solve.sh`.** A change to one is a change to the other, in the same PR.
- **`check.sh start|end`** checks one group: `start` is the scenario's starting state (what `setup.sh` and `lab.sh` make), `end` is where the guide leads. One `check "what" cmd…` per fact, so a failure says what's wrong; it stops at the first failure. It only reads: no changes to nodes or `lab.`.

`blank`'s are trivial: nothing to solve, and its start and end are both "named running, no zones, the default delegation".

**A scenario that doesn't start from blank opens its chapter with "Comprueba el punto de partida"** (step 0): what the lab prepared, a few commands to see it (files, serials), one small change that exercises it (a record and a new serial on the primary, checked on the secondaries), and "if something fails, ask the instructor, who can reset the group". Students don't build on a state they haven't seen working. `solve.sh` does step 0 too, and `check.sh start` checks the same facts. See chapter 10, the `signing` scenario.

### lib.sh

Sourced by `apply.sh` and `run.sh`; `solve.sh` and `check.sh` can use:

| Function | Does |
|---|---|
| `node N CMD…` | runs `CMD` in node N of the group (`docker exec -i`), stdin passed through |
| `node_sh N` | runs the shell script on stdin in node N, as typed in a terminal |
| `master CMD…` | runs `CMD` in the master |
| `check WHAT CMD…`, `check_not WHAT CMD…` | runs `CMD` quietly; prints `ok   GROUP: WHAT` or `FAIL GROUP: WHAT` and returns its status (`check_not` expects a failure) |
| `$dir` | the catalog's directory, to source another scenario's script: `. "$dir/tsig/solve.sh"` |
| `retry SECONDS CMD…` | reruns `CMD` every half second until it succeeds or time runs out (transfers, NOTIFY, signing take a moment) |
| `lab_records` | the group's records in `lab.` now, sorted, as `owner TYPE rdata` lines: NS and DS at the zone, A and AAAA below it |
| `lab_default` | the default delegation, in the same form, for comparing |
| `lab_set` | replaces the group's records in `lab.` with the lines on stdin (`lab.sh`'s form), then flushes the zone from the resolver |

## Running solve and check: run.sh

```sh
scenarios/run.sh solve|check-start|check-end SCENARIO group03
```

The recipes use the active scenario: `just group=3 scenario-solve` (the instructor's demo, or to catch a group up), `just group=3 scenario-check` (has the group reached the end?; `phase=start` checks the start). The web page will use the same runner.

`just test-scenarios` runs every scenario on a fresh 2-group lab: apply to both groups, `check start` on both, `solve` group01, `check end` on group01, `check start` still true on group02, reset group01, `check start` on it again. It fails if a scenario has no `solve.sh` or `check.sh`. A throwaway `selftest` scenario, whose end differs from its start, shows that `check end` fails until `solve.sh` has run.

## Provisioning: apply.sh

```sh
scenarios/apply.sh [--no-reset] SCENARIO group01 group02 …
```

For each group, in parallel:

1. **Reset** its four nodes (the resolver, `-3`, included), in the container: stop named, empty `/etc/bind`, `/var/cache/bind` and `/var/lib/bind`, put the image's stock files back (`dnslab-seed`) keeping the node's rndc key, start named. A stopped node is started first. `--no-reset` skips this, for nodes `init` has just created.
2. Run `setup.sh` on nodes 0, 1 and 2, in that order (so a primary on node 0 exists before its secondaries).
3. **Replace the group's records in `lab.`**: delete its NS and DS and every A/AAAA name below its zone (found by a transfer of `lab.` on the master's loopback, so leftovers go too), add `lab.sh`'s records or the default delegation, with `lab.`'s TTL (60 s), in one `nsupdate` with the web page's key. Then `rndc flushtree` the zone from the resolver.

Step 3 is `lib.sh`'s `lab_set`. It prints `groupNN: SCENARIO` per group. On a failure it names the group and node, carries on with the other groups, and exits 1. It needs bash and the docker CLI; it doesn't know about backups or `state/scenario`, which are its callers' job: the recipes (`init`, `scenario-apply`, `scenario-reset`; see the dns-lab README) and the web page, which back up with `backup.sh`, also here so the web image gets it. `DNSLAB_SCENARIOS` points it at another catalog, for the tests.

## Checking the catalog

```sh
just scenarios          # check and list: name, title, chapter, description
just test-catalog       # the checks themselves, on broken examples
```

The web image's build runs the same check, so it fails too. `just scenarios` fails, listing every problem, if a scenario has a bad name, no `scenario.env` or `setup.sh`, a missing, unknown or repeated key, a non-numeric `ORDER`, a `CHAPTER` that isn't in the book, or a script with a bash syntax error, or if `blank` is missing.
