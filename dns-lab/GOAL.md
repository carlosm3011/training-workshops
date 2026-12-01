# DNS Lab

## Goal

A hands-on lab environment for the "DNS y DNSSEC para Operadores" course (`../dns-dnssec-for-operators/`). Each group of students gets its own containers running authoritative DNS software (BIND to start with), reachable from a web page, so the course's exercises can be done for real: setting up primary and secondary servers, signing a zone with KASP, publishing a DS in a parent zone, validating, troubleshooting, and running a hidden signer.

## Requirements

- **Nodes.** Students work on containers named `groupNN-0` to `groupNN-3`: four per group (`group01-0` … `group06-3` by default). `-0` to `-2` are the group's authoritative servers; `-3` is its recursive resolver (#79).
- **Size.** The number of groups is a parameter of each environment. Default: 6 groups, i.e. 24 nodes.
- **Network.** All containers are attached to one Docker network called `dns-lab`.
- **Config on the host.** Each container has its own bind mount, named after the container, holding its BIND configuration and data, so it survives restarts and can be backed up.
- **Master.** One special container, the master, also runs DNS software and is attached to `dns-lab`, but it is the only one also connected to the Internet. Every other container reaches the Internet through it.
- **Web page.** A lab page lists the running containers. Clicking one opens a web terminal on it in a new tab. Each container has Start, Stop and Restart buttons, so students can make the DNS software pick up configuration changes or recover a broken node.
- **Lifecycle.** A justfile initializes a new environment, removes an environment completely, and backs up the configuration students produced.
- **Host.** The lab runs on a host with Docker preinstalled. The host is a parameter; default `kobe.labs.lacnic.net`.

## Decisions

Agreed on 2026-11-25.

| Topic | Decision | Why |
|---|---|---|
| Size parameter | Counts **groups**, not containers. Default 6 groups = 24 nodes + master. | Matches how a class is organized; container count is always a multiple of 4. |
| Node roles | All nodes in a group start **identical and blank**: bind9 installed, nothing configured. `-0` to `-2` are for the authoritative roles, `-3` for the group's resolver (#79), on its own image setting (`resolver_image`, BIND for now). | Students build each role themselves (primary, secondary, hidden signer, resolver), as in modules 3–6 and the resolver scenarios. A separate resolver container lets another implementation (Unbound, #27) replace it alone. |
| Node image | **Ubuntu 24.04 with systemd** and apt's `bind9`, `bind9utils`, `bind9-dnsutils`. | Paths, packages, `systemctl`, `journalctl` and `rndc` match the course text exactly. |
| Master's DNS role | Authoritative for a lab-only **`lab.` TLD** that delegates `groupNN.lab.` to each group's three authoritative nodes, plus a **validating resolver** for the lab with `lab.`'s key as trust anchor. | Students can publish a DS in a real parent and see validation succeed or fail end to end (module 4). |
| Master's network role | NAT gateway: `dns-lab` is an internal network, and nodes route to the Internet only through the master. | As required; stopping the master cuts the nodes off, with no bypass. |
| Addressing | Fixed **IPv4 and IPv6** per node. | Exercises can hardcode `allow-transfer`, `also-notify` and AAAA glue. |
| DS publication | A registrar-style **form on the web page**, which also manages the group's NS and glue (#33). The web app applies it to `lab.` with a TSIG key the nodes never see, limited to the group's own name. | Mirrors publishing a DS through a registrar's panel. |
| Web access | **Per-group login**: a group sees only its own nodes; an instructor login sees all nodes and the master. | Groups can't break each other's nodes. |
| Web terminal | **xterm.js** in the browser, bridged over a websocket to `docker exec` on the host. | One small service, with authorization handled in the same app. |
| Buttons | Start/Stop/Restart act on the **container** (`docker start/stop/restart`). | Also recovers a node a student broke. Routine reloads stay inside the node (`rndc`, `systemctl`). |
| HTTPS | **Caddy** in front of the web app, with an automatic **Let's Encrypt** certificate for the host name (#11). Until then, a **self-signed** certificate (#20). | Group passwords never cross the network in the clear. Let's Encrypt needs ports 80 and 443 reachable from the Internet. |
| Where `just` runs | **On the lab host itself** (clone the repo on kobe). The host parameter sets the web page's name and certificate. | Bind mounts, backups and the web app all live on the host. |
| Environments per host | **One.** The network is literally `dns-lab`; `init` refuses to run if one exists. | Simple; matches the requirement's fixed network name. |
| Backup | A timestamped tarball of every node's configuration, zones and keys (including KASP `.state` files), the master's state and the credentials, kept on the host. `just restore` puts one back. | Key material and zone state are what students lose otherwise. |
| Code and issues | Here, in `dns-lab/` of this repository; GitHub milestone **M0-Initial-Lab**. | The lab lives next to the course it serves. |

### Defaults pending confirmation

Chosen while planning and written into the issues; change them here first if needed.

- **Addresses:** network `10.53.0.0/16` and `fd53::/64`. Master `10.53.0.1` / `fd53::1`. Node `groupGG-N` is `10.53.GG.(10+N)` / `fd53::GG:(10+N)`, e.g. `group01-0` is `10.53.1.10` / `fd53::1:10` and the resolver `group01-3` is `10.53.1.13` / `fd53::1:13`. This caps the lab at 99 groups (two-digit names).
- **IPv6** is lab-internal only in M0. Nodes reach the Internet over IPv4 through the master's NAT. The master's resolver tries IPv6 servers, fails at once (no route) and uses IPv4; it still answers the lab over IPv6. With a cold cache, names whose nameservers live in other domains (`archive.ubuntu.com`) used to SERVFAIL for a while after the master started, because every attempt at an unreachable IPv6 server address counts toward BIND's per-lookup query limit (#40). The master allows 200 upstream queries per lookup (`max-recursion-queries`, default 50) and warms its cache at boot (`dnslab-warm-cache`: `com`/`net`/`org` NS and Ubuntu's mirrors), and `init` waits for that. `server ::/0 { bogus yes; }`, used before, made it worse.
- **Master's DNS on one address** (#4): `10.53.0.1` is both the `lab.` authoritative server and the lab's resolver. Two BIND views split them: recursive queries from the lab go to a validating resolver, everything else to the authoritative `lab.` zone. The resolver finds `lab.` through a static-stub pointing back at the master.
- **lab.'s trust anchor and delv** (#4): the master generates `lab.`'s key on first boot and publishes its DS to `/etc/dnslab/lab-anchor.conf`, shared read-only with the nodes. `delv` needs that anchor for `lab.` names, so nodes have a `delv-lab` wrapper; `dig` needs nothing, since the resolver validates.
- **Where lab. is generated** (#4): the `lab.` zone, views and web page TSIG key are generated by the master on the environment's first boot, from the group count `just init` passes in, not by `init` itself. The host needs no BIND tools. Changing the number of groups means a new environment.
- **Routing via the master** (#3): `dns-lab` is a Docker internal network. The master also joins a normal bridge, `dns-lab-uplink`, and masquerades the lab out through it. Nodes get `NET_ADMIN` so a boot service can set their default route via `10.53.0.1`. Their `/etc/resolv.conf` points straight at the master, so Docker's embedded DNS (container names) isn't used.
- **systemd without `--privileged`** (#2): nodes run with `--cap-add SYS_ADMIN --security-opt apparmor=unconfined` and a private cgroup namespace, so the entrypoint can remount the container's own cgroup subtree read-write for systemd. Narrower than `--privileged`, but more than a default container; the alternatives (sysbox, user-namespace remapping) change the host's Docker setup. Details in `images/node/README.md`.
- **Web app stack:** Python (FastAPI with the Docker SDK) in a container with the Docker socket mounted, not attached to `dns-lab`.
- **Web page** (#8): UI in neutral Spanish with tú, like the student guide (#34). Credentials in `state/credentials`, one `name password` line for `instructor` and each `groupNN`, in clear text so `just credentials` can print them. Lab containers carry `dnslab.role` and `dnslab.group` labels, and the app authorizes by label, never by what the browser sends. It listens only on `127.0.0.1:8080` (tests, SSH tunnels); the public entry point is Caddy. The app has the Docker socket, which is root on the host, so it is kept minimal.
- **Terminals** (#9): xterm.js 5.5, served by the web app (fetched at build time, pinned by checksum), not from a CDN. Closing a terminal tab hangs up the shell, because Docker would otherwise keep exec'd shells running.
- **NS and glue from the page** (#33): the registrar section also edits the group's delegation: one server per line, in-zone servers with glue from the group's own addresses only, the whole set replaced in one update. The master's `update-policy` grants the web app's key DS and NS at each `groupNN.lab.` and A/AAAA below it. Module 6 (taking `ns0` out) needs no hand edit of `lab.`.
- **Login page branding** (#50): logos and texts from `state/branding/`, a directory outside the environment (kept by `destroy`, not in backups), read per request so an instructor can change them during a course without restarting anything. It starts with the LACNIC logo (`dns-lab/branding/`), copied in when the directory is created and never again, so removing it sticks. The logo is cut from the LACNIC slide template's title background and recolored in the brand red on transparent, so it reads on light and dark pages.
- **Guide in the page** (#32): rendered from the book's chapter when the image is built (a build stage with markdown-it-py; the book's directory is a named build context), so there's one source and the app needs no Markdown renderer. The app fills in each group's `groupNN`/`G` placeholders per request; the instructor picks a group. Mermaid runs in the browser from the image, with the source as fallback.
- **DS form** (#10): the form takes the line `dnssec-dsfromkey` prints (one or more DS lines, digest type 1, 2 or 4). The app checks the owner name and parses the record itself, so it can say what's wrong, then runs `nsupdate` with the `dnslab-webapp` key inside the master via `docker exec`; the web container stays off `dns-lab`. After each change it flushes the resolver's cache under that zone (`rndc flushtree`), so validation reflects the change at once instead of after `lab.`'s 60 s TTLs.
- **Self-signed certificate** (#20): until #11, `just` generates one certificate per environment with `openssl` (P-256, one year, `CN` and SAN = `host`) in `state/caddy/`, and Caddy serves it. Caddy's own internal CA was not used because it reissues its certificates every 12 hours, so students would see the browser warning again each time. A one-year certificate means one warning per environment. Switching to Let's Encrypt means dropping the `tls` line from `caddy/Caddyfile`. The session cookie gets the Secure flag on HTTPS requests, but not on the loopback port.
- **`just init`** (#5): refuses to run if any part of an environment exists (lab containers, its three networks, or state files other than backups), so it never half-overwrites one. It records the group count and host in `state/env`, which `status`, `backup` and `restore` read.
- **Host inotify limits** (#28): the containers' systemds share the host's per-user inotify limits, which Docker can't set per container. `just init` raises them (8192 instances, 524288 watches) in `/etc/sysctl.d/90-dns-lab.conf` with `sudo` if they're lower, rather than only telling the instructor, since `init` already uses `sudo` and a lab without it breaks `systemctl` in the nodes.
- **Backup and restore** (#6): the tarball holds everything in `state/` except other backups (also `lab.`'s trust anchor, the session secret and the certificate), with numeric owners, so a restore brings back a working environment, not only the students' files. `just restore` only goes into an environment with the same group count and host, backs up first, and restarts the lab around the swap. Restoring into a different group count isn't supported.
- **`just destroy`** (#7) asks for confirmation (type `yes`; `yes=true` skips it), then backs up (`skip_backup=true` skips it) and removes containers, networks and all of `state/` but `backups/`, `branding/` and the credentials; it keeps the images unless `images=true`, and the credentials unless `remove_credentials=true`. It asks before backing up, so a "no" leaves no stray backup.
- **Credentials:** `just init` generates one password per group plus an instructor password, stored on the host in `state/credentials` (mode 600). They outlive a lab (#73, decided 2026-12-01): `destroy` keeps them and says so, and the next `init` reuses them (adding or dropping groups to match), so passwords handed out keep working; `destroy remove_credentials=true` removes them, and `just reset-credentials` (everyone, or `group=NN`) gives new ones and logs everyone out.

## Scenarios (M1)

Agreed on 2026-11-30, milestone **M1-Lab-Scenarios** (#53–#61).

- **A scenario is a guide plus a starting state.** Each one prepares what it doesn't teach (e.g. "zone signing" starts with primary, secondaries and TSIG working). The first ones: secure zone transfers with TSIG (#59, from blank), zone signing and the DS (#60, from the end of TSIG), and the full hidden signer roadmap (#61): self-contained, from blank nodes through TSIG, signing, the DS and the hidden signer in one session, its chapter repeating the steps of the other two rather than starting where signing ends (decided 2026-11-30).
- **Starting states are scripted:** shell run by `just` recipes, and by the web page through the same code. Deterministic, with no manual or LLM steps.
- **Choosing:** the instructor picks the scenario at `init`, and can switch later by recipe or from the web page. One scenario for the whole lab at a time, not per group.
- **Switching from the page** (#57, decided 2026-11-30): a switch backs up the lab, then puts every group at the new scenario's start, the only state its guide can count on. The page runs the same `backup.sh` and `apply.sh` as the recipes, from copies in its image, with the Docker CLI; it gets `state/` mounted for the backups and `state/scenario`, which adds nothing to what the Docker socket already gives it.
- **Resetting a group from the page** (#58, decided 2026-11-30): a group can reset its own nodes, and the instructor any group, after a backup. It saves the instructor's time, and touches only that group.
- **Downloading backups** (#70, decided 2026-12-01): a group downloads its own part of every lab backup from the page (its nodes' BIND files, and `lab.txt` with its NS, glue and DS in `lab.` then), in one `.tar.gz`, cut from the full backup when asked for; full backups, with the credentials and `lab.`'s keys, never leave the host. No restore from the page yet (#71).
- **Students see only the active scenario's guide.** Guides are book chapters (single source, also in the PDF), rendered into the page as today.
- **Format** (#53): one directory per scenario under `scenarios/`, with `scenario.env` (title, description, book chapter, order; parsed, never run, so the web app reads it the same way), `setup.sh` run on each node with the group's and node's names and addresses in the environment, and an optional `lab.sh` printing the group's starting NS/glue/DS records in `lab.`. `blank`, the nodes as `init` leaves them, is the default. `scenarios/catalog.sh` checks and lists them (`just scenarios`). See [scenarios/README.md](scenarios/README.md).
- **Provisioning** (#54): `scenarios/apply.sh` is the only code that provisions; recipes and the web page call it, so the logic exists once. It resets nodes in place, inside the container (stop named, empty BIND's three directories, re-seed from the image, keep the rndc key), rather than recreating containers: that needs only `docker exec`, which the web app can do too. Packages and files outside BIND's directories aren't reset. A group's records in `lab.` are replaced wholesale, every A/AAAA name below its zone included (found by a transfer of `lab.` on the master's loopback). Backups (`scenarios/backup.sh`) and the active scenario (`state/scenario`, in backups) are the callers' job: the recipes' and the page's.
- **Guides per scenario** (#56): the book's chapter 08 is the part common to every scenario ("El laboratorio"), and each scenario has a chapter of its own (09 on). The web image renders the common chapter and every scenario's, after checking the catalog (a bad `CHAPTER` fails the build); the app reads `state/scenario` (rewritten in place) per request, so Guía follows a switch at once. Groups see only the active scenario's guide; the instructor can preview any.
- **Building on another scenario** (#60): a scenario that starts where another ends builds its start with that one's own `solve.sh` (an optional `setup-group.sh`, run on the host per group, because a state like a shared TSIG key can't be built one node at a time), and checks it with that one's `check.sh end`. Its chapter opens with "Comprueba el punto de partida": what the lab prepared, how to see it, and a small change that exercises it, so students don't build on a state they haven't seen working.
- **Testable guides** (#55): each scenario has `solve.sh` (the guide's steps, as a student does them: a reviewer reads the chapter and the script side by side, and changes both together) and `check.sh start|end`, both run on the host by `scenarios/run.sh` with `lib.sh`'s helpers. `just test-scenarios` runs every scenario end to end; the instructor gets `scenario-solve` and `scenario-check` for one group.

## Out of scope for M0

- Authoritative software other than BIND.
- Internet access over IPv6 from the nodes.
- Several environments on one host.
- Publishing lab zones on the real Internet.

## How we work

- Plans and progress are tracked on GitHub with `gh`, in milestones **M0-Initial-Lab** (issues #1–#12) and **M1-Lab-Scenarios** (#53–#61).
- Ideas for later go to milestone **Backlog** as issues, unscheduled until a later milestone picks them up.
- Every issue has acceptance criteria.
- Issues are closed only with Carlos's OK.
