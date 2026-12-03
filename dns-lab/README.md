# DNS Lab

A containerized lab for the hands-on parts of [DNS y DNSSEC para Operadores](../dns-dnssec-for-operators/README.md). Each student group gets four BIND nodes on a shared `dns-lab` network (three authoritative servers and a recursive resolver, `groupNN-3`), reachable through a web page with browser terminals. A master container is the lab's gateway to the Internet, its `lab.` parent zone and its validating resolver.

**Students:** the lab guide is a chapter of the course book, [08-Guia-del-Laboratorio.md](../dns-dnssec-for-operators/08-Guia-del-Laboratorio.md) (Spanish): logging in, the certificate warning, each group's nodes and addresses, and modules 3, 4 and 6 done in the lab, with `delv-lab` to check the chain of trust. The lab's web page shows the same chapter (**Guía**), with each group's names and addresses filled in.

[GOAL.md](GOAL.md) holds the requirements and every design decision. Work is tracked in GitHub milestones: [M0-Initial-Lab](https://github.com/carlosm3011/training-workshops/milestone/1) and [M1-Lab-Scenarios](https://github.com/carlosm3011/training-workshops/milestone/3) and M2-Resolver-Scenarios, done, and [Backlog](https://github.com/carlosm3011/training-workshops/milestone/2).

> **Status:** v2.0.0, usable for courses: the lab with a resolver per group, scenarios switched and reset from the page (up to `resolver-hardening`, chapter 13), backup downloads. Open: Let's Encrypt (#11). See [Versions and releases](#versions-and-releases).

## Instructor guide

The rest of this README is reference. This section is the order of things for running a course.

### Setting up a lab host (once)

- **Ubuntu 24.04** (other Linux hosts with cgroup v2 should work, but only Ubuntu 24.04 is tested; checked on kobe and lebron) with **Docker** and your user in the `docker` group, and `sudo`. The recipes call `sudo` (host settings, files the containers own), so run them in an interactive session where `sudo` can ask for your password, or give your account passwordless `sudo`. A running group takes about 160 MB of RAM (40 MB per node, four nodes); kobe (4 CPUs, 8 GB) runs 6 groups using about 1 GB in all.
- **[just](https://just.systems) 1.15 or later**: `sudo apt install just`.
- A **DNS name** for the host, and **ports 80 and 443** free (stop any other web server or proxy on the host) and reachable from where the students are. Nothing else needs to be open; the web app's port 8080 listens on loopback only.
- Clone this repository on the host and work in `dns-lab/`, or download a release's package instead of cloning ([Versions and releases](#versions-and-releases)). Optionally, put the defaults for this host in `dns-lab/.env` ([Parameters](#parameters)).
- `just init` raises the host's inotify limits the first time it runs (see below); nothing else on the host needs setting up.

### Before a course

```sh
cd ~/training-workshops && git pull && cd dns-lab
just build                 # rebuild the images: picks up changes and fresh apt package lists (2-3 min)
just groups=6 init         # one group per 2-3 students; about 40 s
just status                # every container running, with its addresses
just credentials           # one line per group, plus the instructor (kept from the last lab, #73)
just cert                  # the certificate's SHA-256 fingerprint
```

- `init` only builds images that are missing, so run `just build` first to get image changes (for example `htop` or apt's package lists) into a new lab.
- Hand each group its line from `just credentials` and the URL, `https://<host>/`. The passwords outlive a lab: `destroy` keeps `state/credentials`, and the next `init` reuses it, adding passwords for new groups and dropping those of groups the lab no longer has, so passwords already handed out keep working. For new ones, `just reset-credentials` (everyone's) or `just group=3 reset-credentials` (one group's); either logs everyone out of the page. The `instructor` login sees every node and the master, and its **Registrador** tab has a menu to act for any group.
- Show the students the fingerprint from `just cert`: until #11, the certificate is self-signed, and the student guide tells them to compare the fingerprint before accepting the browser's warning.
- Point the students to the student guide, chapter 08 of the book ([08-Guia-del-Laboratorio.md](../dns-dnssec-for-operators/08-Guia-del-Laboratorio.md), also in the book's PDF, and under **Guía** in the web page with each group's own names and addresses; the instructor picks a group there).
- Optionally, brand the login page for the course: put logos and texts in `state/branding/` (see [Branding the login page](#branding-the-login-page)).
- Log in once as a group yourself and open a terminal, to check the page end to end from the students' network.

### Branding the login page

The login page shows whatever is in `state/branding/` on the lab host (#50). The web container's first start creates it with the defaults from `dns-lab/branding/`, the LACNIC logo (`10-lacnic.png`); from then on it's yours: add logos next to it, replace it, or empty the directory for no logos (it isn't seeded again while it exists). Without `title.txt` or `intro.txt` the page uses its default texts. The app reads it on every request, so changes show at once, with no restart. `destroy` keeps it, so a course's branding survives rebuilding the lab; backups don't include it.

| File | Shown |
|---|---|
| `*.svg`, `*.png`, `*.jpg`, `*.webp` | Logos, in a row above the login box, in filename order (`10-lacnic.svg`, `20-sponsor.png`). The name without its number prefix is the alt text. |
| `title.txt` | The course or event name above the box, and in the browser tab (first line). |
| `intro.txt` | Replaces the line under **Ingresar al laboratorio** that says who hands out the credentials. |

```sh
mkdir -p state/branding
cp ~/lacnic-logo.svg state/branding/10-lacnic.svg
echo "DNS y DNSSEC para Operadores · LACNIC 46" > state/branding/title.txt
```

Seeing the LACNIC logo again after deleting it: `cp branding/10-lacnic.png state/branding/`.

A lab created before #50 has no `branding/` mount: recreate the web container to get it (`just build`, then `docker rm -f dnslab-web && just _web`).

### During a course

- **Back up at the end of each day**: `just backup`, then copy the tarball off the host (`scp`). It holds every group's keys and zones, and the passwords.
- **Finding a node**: the instructor's node list has a filter box (#48): type `group03` for one group's nodes, `-0` for every group's first node, `master` for the master.
- **A node that misbehaves**: **Reiniciar** in the page (or `docker restart groupNN-N`). Everything students configured survives a restart.
- **A group that wants to start over**: the group can do it itself, with **Volver al inicio del escenario** under its node list (#58); the instructor can do it for any group there, or with `just group=3 scenario-reset`. Either puts group03 back at the start of the active scenario, after a backup: its four nodes' BIND configuration, zones and keys, and its NS, glue and DS in `lab.` (see [Scenarios](#scenarios)). Nothing outside BIND's directories is reset (packages installed with `apt`, files elsewhere); for that, a node can be recreated by hand: stop it, move `state/nodes/groupNN-N/` aside, create the three empty directories, start it.
- **A group's DS or delegation**: the instructor login can change any group's DS, NS and glue in the page, which also clears the resolver's cache for that zone.
- **Common student problems**:
  - `systemctl` fails with `Too many open files`: the host's inotify limits are too low (see below). `init` fixes this on new labs.
  - `apt install` says `Unable to locate package`: run `apt update` first (images built before #30 have no package lists).
  - `apt install` or `curl` says `Temporary failure resolving` in the first minutes of a lab created before #40 was fixed: its master gives up on some Internet names with a cold cache. To fix such a lab without restarting anything, in the master add `max-recursion-queries 200;` inside `options { … };` in `/etc/bind/named.conf.options`, delete the `server ::/0 { bogus yes; };` block, and run `named-checkconf && rndc reconfig`.
  - A closed terminal tab kills the shell and its jobs; long-running commands need the tab left open.
  - `delv` on `lab.` names needs `delv-lab`, and `+cdflag` to see where a broken chain fails (see the student guide).

### Scenarios

A scenario is one lab session: a guide (a chapter of the book) and the state every group starts in, prepared by scripts (milestone M1; the format is in [scenarios/README.md](scenarios/README.md)). The whole lab runs one scenario at a time.

```sh
just scenarios                              # the catalog: name, title, chapter, description
just scenario=tsig groups=6 init            # a new lab, every group at tsig's start (default: blank)
just scenario                               # the active scenario
just scenario=signing scenario-apply        # switch: asks for the name, backs up, then puts every group at signing's start
just scenario=resolver scenario-apply       # the same for chapter 12: each group builds a validating resolver on groupNN-3 (#80)
just scenario=resolver-hardening scenario-apply  # chapter 13: the same resolver, hardened (#81)
just group=3 scenario-reset                 # back up, then put group03 back at the active scenario's start
just group=3 scenario-check                 # has group03 reached the end of the guide? (phase=start: is it at the start?)
just group=3 scenario-solve                 # bring group03 to the end, as the guide does (a demo, or to catch a group up)
```

- **Switching replaces every group's work**: each node's BIND configuration (`/etc/bind`), zones and keys (`/var/lib/bind`, `/var/cache/bind`) are emptied, put back to the image's, and the scenario's `setup.sh` runs; each group's NS, glue and DS in `lab.` become the scenario's. The backup taken first is the way back (`just restore`). `yes=true` skips the question.
- **What it doesn't touch**: anything outside those directories (packages, other files), the passwords, the web page, the certificate, `lab.`'s key. Nodes keep their rndc key. Stopped nodes are started.
- It takes a few seconds per group, groups in parallel. A failure names the group and node (`group03-1: signing/setup.sh failed`); the other groups are still provisioned, the active scenario stays the old one, and the backup is there to restore.
- The active scenario is in `state/scenario`, and in backups; a lab created before #54 has none and runs `blank`.
- **From the web page** (#57, #58): the instructor's **Escenario** tab lists the catalog (each scenario's guide one click away) and switches the lab, confirmed by typing the scenario's name, with the same scripts as `scenario-apply`: a backup first (the page shows its file name), then every group, with each group's progress, the failures and the log. **Volver al inicio del escenario**, under the node list, is `scenario-reset` for one group: a group can reset only itself, the instructor any group. A group takes part in one switch or reset at a time; the page refuses a second one meanwhile. Groups see a notice when the scenario changes, and their node buttons wait while their nodes are being reset.
- **Guía** in the web page shows the active scenario's chapter, and changes as soon as you switch (#56). As instructor, Guía has a menu to preview any scenario's guide, for any group. A lab created before #56 needs its web container recreated for this (`just build`, then `docker rm -f dnslab-web && just _web`), and so does one created before #57 for switching and resetting from the page, or before #70 for backup downloads.

### Module 6: changing a group's delegation

Module 6 takes `ns0.groupNN.lab.` out of the group's delegation in `lab.`. Groups do it themselves in the page's **Servidores de nombres** form, and the instructor can do it for any group. The form's **Valores iniciales** button restores `ns0`–`ns2`.

**A lab created before #33** needs two things first. Running containers keep working throughout; only the web page restarts, for about 3 seconds, which closes open terminal tabs:

```sh
git pull && just build                       # new web page image (other images too; running containers keep theirs)
docker rm -f dnslab-web && just _web         # replace the web page only
docker exec dnslab-master sh -c 'sed -i "s/^\(\s*\)grant dnslab-webapp name \(group[0-9]*\.lab\.\) DS;$/&\n\1grant dnslab-webapp name \2 NS;\n\1grant dnslab-webapp wildcard *.\2 A AAAA;/" /etc/bind/named.conf.lab && named-checkconf && rndc reconfig'
```

The last line adds the NS and glue grants for every group to `lab.`'s `update-policy`; run it once. Without it, saving the form answers REFUSED and the page says the instructor has to enable it.

### Changing lab. by hand

Should you need to change `lab.` in a way the page doesn't offer, edit it through `rndc freeze`/`thaw`, since it's a dynamic, signed zone. **`rndc freeze` reports success before named has written the zone file**, so wait until the file's serial matches the one named serves before editing. Otherwise the edit goes into an old file, and the thaw discards every change since that file was written, DS records included. While `lab.` is frozen, no group can publish a DS or change its delegation, so keep it short.

```sh
docker exec -it dnslab-master bash
rndc freeze lab in authoritative
live=$(dig +short @127.0.0.1 lab SOA | awk '{print $3}')
until grep -qE "^\s+$live\s+; serial" /var/lib/bind/db.lab; do sleep 1; done; echo "file at serial $live"
cp /var/lib/bind/db.lab /root/db.lab.$(date +%H%M%S)      # a copy, just in case
vi /var/lib/bind/db.lab
named-checkzone lab /var/lib/bind/db.lab
rndc thaw lab in authoritative
rndc flushtree groupNN.lab resolver
```

In the file, named has rewritten everything with `$ORIGIN` lines and relative names. Records you add must use fully qualified names ending in a dot; increase the number on the `; serial` line; leave every `RRSIG`, `NSEC` and `DNSKEY` alone, since named re-signs what changed. Afterwards, check that the thaw loaded your serial and kept the journal: `journalctl -u named -n 20` must not say `has gone backwards` or `journal file is out of date`.

### After a course

```sh
just destroy               # asks, backs up, removes containers, networks and state (not backups or the credentials)
just remove_credentials=true destroy   # the same, the credentials too: a lab that's really over
```

Copy the last backup off the host if the students' work matters. Groups can also download their own part of any backup from the page, under **Copias de seguridad** (#70): their nodes' files and their records in `lab.`, without anything of other groups or the lab's secrets. `just restore` puts a backup back into a matching environment ([Restoring](#restoring)).

### Security notes

- The web app has the Docker socket, which is root on the host. Never publish port 8080; Caddy on 443 is the only way in.
- `state/credentials` and the backups hold passwords and private keys in clear text (mode 600). Treat the host's `dns-lab/state/` like a password file.
- Students are `root` in their nodes, and every node can reach every other group's nodes: the lab is for a class that trusts itself, not an isolation boundary.

## Usage

Run everything on the lab host itself (default `kobe.labs.lacnic.net`), from this directory. It needs Docker and [just](https://just.systems).

```sh
just                # list the recipes
just status         # show the parameters, the lab version and the environment's containers
just init           # create a new environment (scenario=NAME: start every group at a scenario, default blank)
just scenario       # print the active scenario
just scenario-apply # switch to scenario=NAME: ask, back up, put every group at its start (yes=true: don't ask)
just scenario-reset # back up, put group=NN back at the active scenario's start
just scenario-check # check whether group=NN reached the active scenario's end (phase=start: its start)
just scenario-solve # bring group=NN to the active scenario's end, as its guide does
just credentials    # print the web page's passwords
just reset-credentials  # ask, then new passwords for everyone, or for group=NN; logs everyone out (yes=true: don't ask)
just cert           # print the web page's certificate: path, expiry, SHA-256 fingerprint
just scenarios      # list the lab scenarios (see scenarios/README.md); fails if the catalog has a problem
just backup         # save every node's config, zones and keys, the master's state and the passwords
just restore FILE   # put a backup back into a matching environment
just destroy        # ask, back up, then remove the environment completely
just build          # build the lab images
just release        # tag main as dns-lab/<VERSION> and push the tag (on your machine; see Versions and releases)
just test-catalog   # check the scenario catalog's validation on broken copies; needs no lab
just test-provision # bring up master + 2 groups, provision test scenarios: reset, setup, lab. records, isolation, idempotency, failures; tear down
just test-scenarios # every scenario end to end on master + 2 groups: apply, check start, solve, check end, reset; tear down
just test-node      # boot a throwaway node and check it
just test-net       # bring up master + 2 groups, check addressing and routing, tear down
just test-master    # bring up master + group01, check lab., the resolver and DS publishing, tear down
just test-web       # bring up master + 2 groups + web page, check login, controls, delegation and DS forms, scenario switches and resets, terminals and authorization, tear down
just test-https     # bring up master + group01-0 + web page + Caddy, check HTTPS, tear down
just test-init      # run the real init with 2 groups, check it, status, the scenario recipes and reset-credentials, tear down
just test-destroy   # destroy with no environment, answering no, destroy + init again (same credentials), options; removes the images
just test-backup    # init, sign a group zone, back up, tear down, init, restore, check it validates, tear down
```

`just init` takes about 40 seconds for 6 groups on kobe:
- it builds any missing images, then creates the networks;
- it starts the master and waits until its resolver validates `lab.`;
- it starts the nodes, the web page and Caddy;
- it records the group count and host in `state/env`.

It refuses to run, and changes nothing, if any part of an environment exists: lab containers, the networks, or state files other than backups and the credentials. `just status` lists every lab container with its state and fixed addresses; stopped nodes show their addresses too. `just destroy` removes it:
- it lists what it will remove and asks you to type `yes`; any other answer, or no answer, changes nothing;
- it runs `just backup`, then removes every lab container, the three networks, and everything under `state/` except `state/backups/`, `state/branding/` and `state/credentials`, and says it kept the credentials (#73);
- it keeps the images, so the next `init` starts in seconds.

Options: `just yes=true destroy` doesn't ask, `skip_backup=true` doesn't back up, `images=true` also removes the lab images (`init` builds or pulls them again), `remove_credentials=true` also removes the credentials (the backup still has them). With no environment, it says so and exits.

The `test-*` recipes (except `test-node`) use the real names (`dns-lab`, `dnslab-master`, `group01-0` …), so it refuses to run while an environment exists.

The host also needs [just](https://just.systems) 1.15 or later; Ubuntu 24.04's package (`sudo apt install just`) is enough.

Every lab container runs systemd as root, and they all share the host's per-user inotify limits. Ubuntu's default of 128 instances runs out at about 19 containers, and `systemctl` inside a node then fails with `Failed to allocate directory watch: Too many open files`. So `just init` first makes sure `fs.inotify.max_user_instances` is at least 8192 and `fs.inotify.max_user_watches` at least 524288. If either is lower, it writes `/etc/sysctl.d/90-dns-lab.conf`, applies it with `sudo` and says so; it never lowers a higher value. On a host where a lab is already running, the same can be done by hand, without restarting anything:

```sh
printf 'fs.inotify.max_user_instances = 8192\nfs.inotify.max_user_watches = 524288\n' | sudo tee /etc/sysctl.d/90-dns-lab.conf
sudo sysctl -p /etc/sysctl.d/90-dns-lab.conf
```

### Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `groups` | `6` | Number of student groups, 1–99. Each gets nodes `groupNN-0`, `-1` and `-2` (authoritative) and `groupNN-3` (the resolver, #79). |
| `host` | `kobe.labs.lacnic.net` | Public name of the lab host: the web page's URL and certificate. |

Set them on the command line (`just groups=3 host=lab.example.org init`) or, to make them stick on a host, in a `.env` file next to the justfile:

```sh
DNSLAB_GROUPS=3
DNSLAB_HOST=lab.example.org
```

The command line wins over `.env`, which wins over the defaults.

## Backups

`just backup` writes `state/backups/dns-lab-<host>-<YYYYmmdd-HHMMSS>.tar.gz`, mode 600 because it holds private keys, and prints its path and size. Containers can be running or stopped. The tarball holds the environment's part of `state/`, with paths relative to it:

```
env  credentials
nodes/groupNN-N/{etc-bind,var-cache-bind,var-lib-bind}/   config, zones, journals, KASP keys and .state files
master/                                                   lab. (with every published DS), its keys, the web page's TSIG key
shared/lab-anchor.conf                                    lab.'s trust anchor, which must match master/'s keys
web/  caddy/                                              session secret, certificate
```

KASP keys live in BIND's working directory, `var-cache-bind`, unless a student sets `key-directory`; any of the three directories is covered. Files keep their numeric owners, so the containers' `bind` user owns them again after a restore. A backup of a running lab is taken while named works; BIND replays its journals, so a zone updated mid-backup comes back at the state its journal reached.

### Restoring

`just restore state/backups/<file>.tar.gz` puts a backup back into an environment with the **same group count and host** (it compares `env`); otherwise it says which `init` to run first. It refuses a backup from v1.x, whose groups have three nodes (#82), before doing anything. It:
1. runs `just backup`, so the state it replaces can be restored in turn;
2. stops every lab container;
3. replaces `state/`'s environment files with the tarball's (backups untouched);
4. starts the master, waits for its resolver, starts the nodes, the web page and Caddy.

Nodes that were stopped at backup time come back running. After `just destroy` (or on another host), first create a matching environment:

```sh
tar -xzOf state/backups/<file>.tar.gz env        # the backup's DNSLAB_GROUPS and DNSLAB_HOST
just groups=N host=H init
just restore state/backups/<file>.tar.gz
```

The passwords, the certificate and `lab.`'s key are the backup's again, so students keep their logins, and published DS records still match their zones. `just test-backup` checks this whole cycle.

## Versions and releases

The lab is versioned apart from the book: `VERSION` holds it (`v2.0.0`), and a release is the git tag `dns-lab/vX.Y.Z`, as a course's is `<course>/vX.Y.Z`.

- **Releasing:** bump `VERSION` in a PR, merge it, then on a clean, up-to-date `main` run `just release` (on your machine, not the lab host): it tags the commit `dns-lab/<VERSION>` and pushes the tag. CI (`.github/workflows/release.yml`) publishes a GitHub release with generated notes and the package `package.sh` makes from the tag.
- **The package**, `dns-lab-vX.Y.Z.tar.gz`, runs the lab without cloning the repository. It holds `dns-lab/` (with a `COMMIT` file, for `just status`) and the book's chapters in `dns-dnssec-for-operators/`, at the same relative path, because the web image renders the guides from them and the scenario catalog checks them. On a lab host: download it from the release, `tar -xzf dns-lab-vX.Y.Z.tar.gz`, `cd dns-lab-vX.Y.Z/dns-lab`, write `.env` with `DNSLAB_HOST` and `DNSLAB_GROUPS` (or pass `host=` and `groups=`), then `just build` and `just init` as in [Before a course](#before-a-course). `just release` needs git, so it works only in a clone. To try a package before a release: `./package.sh OUT [REF]`.
- **Numbering:** the major version changes when a lab can't carry over (a fresh `init` is needed, or `state/` or backups change incompatibly), the minor one for features, the patch for fixes.
- **The book:** the lab's web image renders the guide chapters (08 on) from the commit it's built from, so a lab release pins its guides; the book's own releases (`dns-dnssec-for-operators/vX.Y.Z`, with the PDF) are separate. dns-lab v1.0.0's chapters (08–11) and v2.0.0's (12 and 13) go out in the book's v0.7.0.
- **On a host:** `init` records the version and commit in `state/version`, and `just status` shows them, plus the checkout's if it has moved on since. To run a release, use its package, or in a clone check out its tag (`git checkout dns-lab/v2.0.0`) or `main`, then `just build` and a new environment.
- **From v1.x to v2.0.0:** a group has four nodes since v2.0.0 (#79), so a v1.x environment doesn't carry over: `just backup`, `just yes=true destroy` (the credentials are kept), get v2.0.0, `just build`, `just groups=N init`, and hand out the new certificate's fingerprint (`just cert`). `just restore` refuses a v1.x backup; groups can still download their part of it from the page.

## Layout

```
justfile        lifecycle recipes (init, destroy, backup, status, credentials, release)
VERSION         the lab's version, released as the tag dns-lab/<VERSION>
package.sh      makes the release package: this directory and the book chapters it needs
GOAL.md         requirements and design decisions
images/node/    node image: Ubuntu 24.04, systemd, bind9 (see its README)
images/master/  master image: NAT gateway, lab. zone, resolver (see its README)
web/            web page: login, node list, controls, terminals, NS/glue and DS forms (see its README)
caddy/          Caddyfile: HTTPS for the web page on ports 80 and 443
scenarios/      the lab scenarios (M1): one directory per scenario, catalog.sh (see its README)
branding/       the login page's default branding, copied to state/branding/ when that's created (the LACNIC logo)
state/          generated per environment, gitignored:
  env                 the environment's group count and host, written by init
  version             the lab version and commit init ran from (just status shows it)
  scenario            the active scenario's name (#54)
  nodes/<container>/  each node's bind mount (/etc/bind, /var/cache/bind, /var/lib/bind)
  master/             the master's bind mount, incl. the lab. zone and the web page's TSIG key
  shared/             mounted at /etc/dnslab: lab.'s trust anchor (master rw, nodes ro)
  credentials         web page logins: instructor and one per group (mode 600; kept by destroy, #73)
  web/session-secret  signs the web page's session cookies
  caddy/              the web page's self-signed certificate and key, until #11
  backups/            tarballs from `just backup` (never removed by the recipes)
  branding/           the login page's logos, title.txt and intro.txt (#50; seeded from branding/, kept by destroy, not backed up)
```

Directories marked with an issue number are created by that issue.

## Network and addressing

```
            Internet
               │
     dns-lab-uplink (Docker bridge, NAT by Docker)
               │
        ┌──────┴───────┐
        │ dnslab-master│  NAT for 10.53.0.0/16, lab. zone, resolver
        └──────┬───────┘
               │ 10.53.0.1 / fd53::1
   dns-lab (internal: no route out except via the master)
     ┌─────────┼──────────┬──────────┬── … ──┐
 group01-0  group01-1  group01-2  group01-3   groupNN-N
```

| Container | IPv4 | IPv6 |
|---|---|---|
| master | `10.53.0.1` | `fd53::1` |
| `groupGG-N` | `10.53.GG.(10+N)` | `fd53::GG:(10+N)` |
| e.g. `group01-0` | `10.53.1.10` | `fd53::1:10` |
| e.g. `group01-3`, group01's resolver | `10.53.1.13` | `fd53::1:13` |
| host's end of the bridge | `10.53.255.254` | `fd53::ffff` |

- Nodes route to the Internet only through the master, and use it as their resolver. If the master is stopped, the nodes are cut off.
- IPv6 works between all containers on `dns-lab`, but there's no IPv6 route to the Internet in M0.
- All nodes share one subnet, so groups can reach each other's nodes directly.
- Each group has four nodes (#79): `groupNN-0` to `-2` for its zone, and `groupNN-3` for the group's own recursive resolver, used by the resolver scenarios. The resolver node is labelled `dnslab.kind=resolver` (the others `authoritative`), and the page marks it "· resolver". It runs the justfile's `resolver_image`, the node image for now (BIND), so that another resolver (Unbound, #27) can replace it without touching the authoritative nodes. Scenarios that don't use it leave it blank.
- Each group's zone is `groupNN.lab.`, delegated from the master's `lab.` zone to `ns0`, `ns1` and `ns2.groupNN.lab.`, the group's three authoritative nodes in order; the resolver isn't in the delegation. Students change their NS, glue and DS in `lab.` through the web page's registrar section.
- The master's resolver validates `lab.` names with `lab.`'s own trust anchor. `dig` shows the `ad` flag as usual; for `delv`, use the nodes' `delv-lab` wrapper (see [images/node](images/node/README.md)).

## Web page

The page is at `https://<host>/` (`https://kobe.labs.lacnic.net/` by default): Caddy (`dnslab-caddy`) listens on ports 443 and 80, redirects HTTP to HTTPS and proxies to `dnslab-web` over a small bridge network, `dns-lab-front`, which the lab can't reach. Until Let's Encrypt (#11), the certificate is self-signed, generated per environment for `host` and valid for a year, so students accept the browser's warning once. `just cert` prints its SHA-256 fingerprint, so you can tell students what the warning should show. `dnslab-web` itself only listens on `127.0.0.1:8080`, for the tests and SSH tunnels. Groups log in with the passwords from `just credentials` (on a login page that can carry the course's logos, see [Branding the login page](#branding-the-login-page)) and see only their own nodes; the instructor sees everything. Clicking a node's name opens a root shell on it in a new tab. A **Registrador** tab edits the group's delegation (NS and glue) and its DS records in `lab.`. See [web/README.md](web/README.md).

## DNS names in the lab

| Name | Served by | Points to |
|---|---|---|
| `lab.` | master (`ns.lab.`, `10.53.0.1`) | lab-only TLD, signed |
| `groupNN.lab.` | the group's nodes, once students configure them | delegated to `ns0-2.groupNN.lab.` |
| `ns0.groupNN.lab.` … `ns2.groupNN.lab.` | glue in `lab.` | `10.53.NN.10-12`, `fd53::NN:10-12` |
