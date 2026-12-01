# Web page

The lab's web page, `dnslab-web`: students log in, see their nodes, open terminals on them, start, stop or restart them, manage their zone's delegation and DS in `lab.`, and read the lab guide. The UI is in neutral Spanish with tú, like the course (#34).

## What it does

- **Login page** (#50): a large card (big type and fields, a wide **Ingresar** button) with a show/hide password button and a Caps Lock warning. A failed login keeps the user name and says what to check. Above the card, the course's branding from `state/branding/` (mounted read-only at `/run/dnslab/branding`; `just` seeds it with the LACNIC logo from `dns-lab/branding/` when it creates it): logos in filename order, `title.txt`, and `intro.txt` in place of the default line about who hands out credentials. It's read per request. `GET /branding/<file>` serves only the logos listed there, with a sandboxing `Content-Security-Policy` so an SVG opened directly can't run script. See the [instructor guide](../README.md#branding-the-login-page).
- **Login** with the passwords in `state/credentials`. Each group (`group01`, `group02` …) sees only its own nodes (four since #79: three authoritative, and the resolver, marked "· resolver" in the list from its `dnslab.kind` label); `instructor` sees every node and the master. Sessions are signed cookies (SameSite=strict) that last 12 hours; **Salir** ends them. Over HTTPS the cookie is also marked Secure (a small middleware adds the flag when Caddy's `X-Forwarded-Proto` says `https`), so the browser never sends it in the clear. The loopback port stays plain HTTP, for the tests and SSH tunnels.
- **Node list:** name, state, IPv4 and IPv6 on `dns-lab`, and time since start. The page polls every 2 s, so changes show without reloading. A stopped container has no addresses, so those columns are empty while it's down. The instructor's list has a filter box above it (#48): it keeps the rows whose name contains what's typed (`group03`, `-0`, `master`), ignoring case, in the browser on the list the poll already brings, so it holds across refreshes; empty shows everything. Groups, with three nodes, don't get it.
- **Iniciar / Detener / Reiniciar** run `docker start`, `stop` and `restart` on the container. A config change inside a node still needs `rndc reload` or `systemctl restart bind9`; the buttons are for whole-container restarts and for recovering a broken node.

## Terminals

Clicking a running node's name opens `/terminal/<name>` in a new tab: a root login shell (`bash -l` in `/root`) in that node, rendered with [xterm.js](https://xtermjs.org/) 5.5. The page's websocket, `/ws/terminal/<name>`, is bridged to `docker exec`:

- Binary frames carry terminal bytes both ways (UTF-8); text frames carry JSON control messages from the browser, so far only `{"type": "resize", "cols": …, "rows": …}`. The page refits the terminal when the window changes size and tells the shell, so vim, less and `journalctl -f` lay out correctly.
- The websocket needs the same session as the page, the same per-node authorization, and an `Origin` matching the host, so a page on another site can't open a shell even if the browser sent the cookie.
- **Closing the tab ends the shell.** Docker keeps an exec'd process running when its connection drops, which would leave shells and their jobs behind. So the shell first reports its PID in an OSC escape sequence (`ESC ] 777;dnslab-pid;<pid> BEL`), which the bridge strips from the output. When the websocket closes, the bridge sends that PID SIGHUP (bash passes it on to its jobs), then SIGKILL a second later if it's still there.
- xterm.js is fetched at image build time from jsDelivr, pinned by SHA-256 (`ADD --checksum` in the Dockerfile), and served by the app, so students' browsers only need to reach the lab.

## Registrar section: NS, glue and DS

The page has two tabs (#47): **Nodos**, the node list, and **Registrador**, a section titled `groupNN.lab. en lab.` that works like a registrar's panel for the group's zone. The open tab is in the URL (`/#registrador`), so a reload or a link keeps it; otherwise the page opens the last tab used in that browser (`localStorage`), or **Nodos**. Opening **Registrador** reloads its lists. The instructor picks any group from a menu at its top. It has two parts.

### Nameservers (NS and glue, #33)

**Servidores de nombres** lists the NS records `lab.` serves for `groupNN.lab.` and the glue addresses of those inside the zone, and puts the same list in a textarea, one server per line: `ns1.group01.lab. 10.53.1.11 fd53::1:11`. Saving replaces the whole delegation.

- **Checks:**
  - at least one server, at most 8, no duplicates;
  - a server inside the zone needs at least one address, and one outside it (e.g. `ns0.group02.lab.`) must have none;
  - glue addresses must be the group's own (`10.53.G.0/24`, `fd53::G:0/112`);
  - the zone's own name isn't a server name.

  Refusals come with a message in Spanish, and nothing is changed.
- **Applying:** one `nsupdate` message deletes the NS set and the A/AAAA of every in-zone server, old or new, then adds the new ones with TTL 60. So the change is atomic, and no stale glue is left. Then `rndc flushtree`, as for DS. Saving the same list (in any order) is a no-op.
- **Valores iniciales** fills the textarea with `ns0`–`ns2` at the group's three authoritative nodes, as `init` created them; saving it restores the original delegation.
- **API:** `GET /api/delegation/<group>` returns `servers` and the same as `text`; `POST /api/delegation/<group>` with `{"text": "…"}` replaces it.
- **Labs created before #33:** their `update-policy` grants only DS, so `lab.` answers REFUSED and the page says the instructor must enable it (see the instructor guide in the main README).

### DS (#10)

**DS** lists the DS records `lab.` serves for the group's zone, takes new ones, and removes them one at a time.

- **Publishing:** paste the line `dnssec-dsfromkey` prints (`group01.lab. IN DS 31028 13 2 3F8A…`); a TTL, several lines, and `;` comments are fine. The app parses each line with dnspython and refuses, with a message in Spanish, anything whose owner isn't the group's own zone, that isn't a DS, or whose digest doesn't parse or doesn't match its type's length (types 1, 2 and 4). All lines are applied or none are. A DS that is already published is left alone.
- **Applying:** the app runs `nsupdate -k /etc/bind/dnslab-webapp.key` inside the master (`docker exec`, the script passed as an argument, not through a shell). The master's `update-policy` lets that key change only DS and NS records at `groupNN.lab.` names and A/AAAA below them, a second fence behind the app's own checks (it can't tell groups apart; the app does). Records are added with lab.'s TTL, 60 s.
- **Seeing the result at once:** after each change the app runs `rndc flushtree groupNN.lab. resolver` on the master, so the lab's resolver drops what it cached under the zone. Otherwise a `dig` just before publishing would keep the zone insecure for up to a minute.
- **API:** `GET /api/ds/<group>` lists, `POST /api/ds/<group>` with `{"text": "…"}` publishes, `POST /api/ds/<group>/delete` with `{"record": "<key tag> <alg> <type> <digest>"}` removes. A group may only use its own name. Requests are JSON, so a page on another site can't post them without a CORS preflight the app never grants, on top of the SameSite cookie.

## Guides (#32, #56)

**Guía**, in the header, opens in a new tab the guide of the **active scenario** (`state/scenario`, see [scenarios/README.md](../scenarios/README.md)): a chapter of the book, so the page and the book never disagree. The **Nodos** tab shows the active scenario's title, and every guide has a bar with it and a link to the common chapter, [08 "El laboratorio"](../../dns-dnssec-for-operators/08-Guia-del-Laboratorio.md) (logging in, the page, the scenarios, the differences from the book), at `GET /guide/lab`. With `blank` active, Guía is that chapter.

- **Built with the image:** `just build` passes the book's directory and `dns-lab/scenarios` to `docker build` as the build contexts `book` and `scenarios`. A build stage runs the scenario catalog's check (`scenarios/catalog.sh`), so a bad scenario or a `CHAPTER` missing from the book fails the build, and renders the common chapter and each scenario's chapter with `guide/render.py` (markdown-it-py, CommonMark plus tables, as Pandoc reads it for the book) to `/srv/guides/<chapter>.html`, with `index.json` mapping each scenario to its title and chapter. The app serves those files and has no Markdown renderer of its own. Changing a chapter or the catalog takes `just build` and recreating `dnslab-web` (`docker rm -f dnslab-web && just _web`).
- **The active scenario** is read on every request from `/run/dnslab/state/scenario` (`state/` is mounted, see below; `_web` creates the file with `blank` for a lab from before #54). `scenario-apply` and the page's switch rewrite the file in place, so a switch shows in Guía at once, without restarting anything. A name that isn't in the image's catalog falls back to `blank`.
- **Who sees what:** a group always gets the active scenario's guide, in its own copy (`?scenario=` and `?group=` are ignored for groups). The instructor has two menus: any scenario (a preview, marked as such, to prepare the next session; `GET /guide?scenario=signing`) and any group, or `groupNN (plantilla)` for the placeholders (`?group=group03`). An unknown scenario or group gets 404.
- **Per group:** chapters write names as `groupNN` and addresses with `G` (`10.53.G.10`, `fd53::G:10`). `app/guide.py`'s `personalize()` fills them in for the group, and replaces the one paragraph in each chapter that explains them. The build fails if a chapter has no such paragraph, or more than one, or a placeholder `personalize()` doesn't fill in.
- **Code blocks:** each has a copy button. A block of commands (lines starting with `# `, the root prompt) copies only the commands, without the prompt and output, with any heredoc body; other blocks (configuration, zone files) copy whole.
- **Diagrams:** mermaid 11.4 (fetched at build time, pinned by checksum, like xterm.js) draws them in the browser; without JavaScript the diagram's source shows instead. Links to other chapters become plain text.

## Scenarios from the page (#57, #58)

- **Escenario**, a tab only the instructor has, lists the catalog (title, name, description, a link to each guide) and switches the whole lab: pick a scenario, type its name, **Cambiar escenario** (`POST /api/scenario` with `{"scenario", "confirm"}`; 403 for groups, 400 if the name doesn't match, 404 for an unknown scenario).
- **Volver al inicio del escenario**, under the node list, puts one group back at the active scenario's start after an inline confirmation (`POST /api/reset/<group>`): a group only itself (403 for another), the instructor any group, from a menu.
- **The same code as the recipes:** each is a job that runs `scenarios/backup.sh` on `state/`, then `scenarios/apply.sh` (`scenario-apply`'s and `scenario-reset`'s scripts), from copies in the image under `/srv/lab/`, laid out as in the repository because `apply.sh` checks the catalog against the book's chapters. They use the image's Docker CLI over the socket. A switch writes `state/scenario` only when every group got there, so after a failure the previous scenario stays active.
- **Following it:** jobs run in a thread, and `/api/nodes` (the page's 2-second poll) carries the active scenario and the latest jobs of the groups the user sees, for 10 minutes after they end: state, groups done and failed, time, and for the instructor the backup's file name and the log. A group sees only its own part of a switch, without the log. While a group's nodes are being reset, their buttons wait. When the active scenario changes, the page says so and links to the new guide.
- **One at a time per group:** a group takes part in one job at a time, so a second switch, or a reset of a group being reset or switched, gets 409. Jobs live in memory, so the app runs as a single uvicorn worker; restarting it mid-job loses the job's progress on the page (the scripts' work is done or not, and the backup is there).

## Backup downloads (#70)

**Copias de seguridad**, under **Volver al inicio**, lets a group download its own part of any of the lab's backups: the ones the page takes before a switch or reset, and the instructor's (`just backup`, `destroy`). The instructor picks the group from a menu. Full backups never leave the host: they hold every group's nodes, the credentials and `lab.`'s keys.

- `GET /api/backups/<group>` lists them, newest first: `{"backups": [{"id": "YYYYMMDD-HHMMSS", "date": …}]}`; the id is the timestamp in the file name, so the host's name isn't shown. The time is the clock of whoever took the backup: the host's for `just backup`, the web container's (UTC) for the page's.
- `GET /api/backups/<group>/<id>` streams `<group>-<id>.tar.gz`, cut from the backup when it's asked for (nothing is stored; a few KB per group): one directory `<group>-<id>/` with `<group>-0/`, `-1/`, `-2/` (each node's `etc-bind/`, `var-lib-bind/`, `var-cache-bind/`, numeric owners) and `lab.txt`. Only ids from the list name a file, so nothing the browser sends becomes a path; unknown ids get 404, another group 403 (`check_group`, as for the DS).
- `lab.txt` is the group's NS, glue (A/AAAA below its zone) and DS in `lab.` at the time, with `lab.`'s serial. The master's zone file and its journal are taken from the backup into a temporary directory and merged with `named-compilezone -j` (the image's `bind9-utils`), since changes from the Registrador may be only in the journal; signatures and NSEC are left out. If that fails, `lab.txt` says why and the download still works.
- Jobs carry the backup's id for everyone (`backup_id`), so the reset message links to its download; the list refreshes when a job ends.
- There's no restore from the page (#71); students copy files back through their terminals.

## Authorization

The browser only ever sends a container name; the server decides. Lab containers carry labels set by the justfile:

| Label | Values |
|---|---|
| `dnslab.role` | `master`, `node`, `web` |
| `dnslab.group` | `groupNN`, on nodes |

A group may act only on containers with `dnslab.role=node` and its own `dnslab.group`; the instructor on any `node` or `master`. Nothing else on the host is reachable through the app, the web container itself included. Unknown and forbidden names both get 403, so a group can't probe what exists.

## Running it

`just build` builds the image (`python:3.12-slim`, FastAPI, the Docker SDK). The justfile's `_web` recipe starts it:

```sh
docker run -d --name dnslab-web --restart unless-stopped \
  --network dns-lab-front -p 127.0.0.1:8080:8000 \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v …/state/credentials:/run/dnslab/credentials:ro \
  -v …/state/web/session-secret:/run/dnslab/session-secret:ro \
  -v …/state/branding:/run/dnslab/branding:ro \
  -v …/state:/run/dnslab/state \
  -e DNSLAB_CREDENTIALS=/run/dnslab/credentials \
  -e DNSLAB_SESSION_SECRET=/run/dnslab/session-secret \
  -e DNSLAB_STATE=/run/dnslab/state \
  -e DNSLAB_NETWORK=dns-lab \
  --label dnslab.role=web dnslab-web
```

Students reach it through Caddy at `https://<host>/` (see `../caddy/Caddyfile` and the main README). The app itself listens on the host's loopback and on `dns-lab-front`, where Caddy proxies to `dnslab-web:8000`. For a quick look without Caddy, use an SSH tunnel:

```sh
ssh -N -L 8080:127.0.0.1:8080 kobe.labs.lacnic.net    # then open http://127.0.0.1:8080
```

**The Docker socket is root on the host.** Whoever controls this app controls Docker, so the app is deliberately small: it only lists, starts, stops and restarts labelled lab containers, opens shells in them, changes DS, NS and glue records in `lab.`, runs the scenario scripts baked into its image (#57, #58), and hands each group its own part of the backups (#70), behind the login. Never publish it without Caddy's TLS in front.

For the scenario scripts it also has, since #57, the Docker CLI and `state/` mounted read-write (backups, `state/scenario`), where the nodes' and master's files, the credentials and the session secret live. That gives it nothing the socket didn't (any container could mount the host), but it does make a compromise of the app simpler to turn into reading the lab's keys. The scripts get only fixed arguments: a scenario name checked against the image's catalog, and group names from the credentials file; nothing the browser sends reaches a shell.

## Credentials

`state/credentials`, generated by the justfile (`_credentials`, called by `init` in #5) and printed by `just credentials`:

```
# Lab web page logins: name password
instructor xxxxxxxxxxxx
group01 xxxxxxxxxxxx
…
```

Passwords are 12 random characters from an alphabet without look-alikes (no `l`, `o`, `0`, `1`), kept in clear text so the instructor can hand them out. The file is mode 600. The app reads it at startup, so after editing it, restart `dnslab-web`.

## Checking it

`just test-web` brings up the master, groups 1–2 and the web page, then checks login, what each user sees, the buttons, authorization and logout through the same HTTP API the page uses, and tears everything down. The DS checks sign `group01.lab.` on `group01-0` (with `-1` and `-2` as secondaries), then check:
- before publishing, `delv-lab` doesn't validate the zone;
- rejections leave `lab.` unchanged: another group's name or form, a malformed or short digest, NS and A records, garbage;
- publishing `dnssec-dsfromkey`'s line shows in `dig @10.53.0.1 group01.lab. DS +norec`, and then `delv-lab` reports the zone fully validated;
- duplicates, a second DS, and removing one or both;
- the instructor publishing for another group.

The delegation checks (#33) then:
- list `group01.lab.`'s initial delegation (`ns0`–`ns2` with A and AAAA glue);
- refuse, leaving `lab.` unchanged: an empty list, another group's or outside addresses (IPv4 and IPv6), glue for an out-of-zone server, an in-zone server without glue, the zone's own name, a bad address, a server twice, another group's zone;
- take `ns0` out (module 6): `lab.` refers to `ns1` and `ns2` only, and the zone still resolves; the same list in another order is a no-op;
- add a new in-zone server and an out-of-zone one, then restore the initial values exactly;
- let the instructor change and restore another group's delegation.

The login page checks (#50): the page has the show-password button, the default intro and the default LACNIC logo, copied into a new `branding/`; with `branding/` emptied, no logos; files added to `branding/` show at once (logo, title, intro); logos are served with the SVG type and a sandbox CSP, while `title.txt` and paths outside the directory get 404; a failed login keeps the user name and shows the error. The guide-per-scenario checks (#56): with `blank` active, Guía is the common chapter; with `tsig` written to the scenario file, group01's Guía is chapter 09 with its own names and a link to the common chapter, the main page shows the scenario, a group's `?scenario=` is ignored, `/guide/lab` is the common chapter with a link back, the instructor previews another scenario for any group, an unknown scenario gets 404, and an unknown active scenario falls back to `blank`. The scenario checks (#57, #58), through the same API as the page: only the instructor's page has **Escenario**; a switch is refused for a group, with a wrong confirmation or an unknown scenario, changing nothing; while a switch runs, a second one and a reset get 409; switching to `tsig` takes a backup first (owned like `state/`), finishes both groups and writes `state/scenario`, and both groups then pass `tsig`'s start checks (`scenarios/run.sh check-start`), as after `scenario-apply`; a group sees the new scenario and only its own part of the job; a group resets itself (a second reset meanwhile gets 409, another group's 403), leaving the other group's nodes untouched, and the instructor resets another group; with a node paused, a switch fails naming the group and node, and the previous scenario stays active; once it's back, switching works. The backup download checks (#70): a group lists every backup of the lab; another group's list and files get 403, an unknown id and a path 404; after a delegation change and a reset, the group downloads that reset's backup, which has only its three nodes and `lab.txt`, with the new NS and glue and nothing of the other group; the instructor downloads the other group's part of it. The node filter check (#48): the instructor's page has the filter box and a group's doesn't. The tab check (#47): the main page has both tabs, with the registrar panel hidden in the second. The guide checks (#32): the main page links to it; a group's copy has its own names and addresses and no placeholders, plus the title, table of contents, diagram and code blocks; a group asking for another group's copy gets its own; the instructor gets any group's, the placeholders without one, and 404 for a group that doesn't exist; the guide needs a session, and `mermaid.min.js` is served.

It then runs `tests/terminal_check.py` inside the web container, a websocket client that checks the terminals:
- root shell on the right node, with no PID mark in the output;
- UTF-8, resize and Ctrl-C (including ending `journalctl -f`);
- closing the terminal ends the shell and its jobs;
- refusals: another group's node, the master, the web container, no session, a foreign Origin;
- the instructor gets a shell on the master;
- 18 terminals at once, with round-trip times.
