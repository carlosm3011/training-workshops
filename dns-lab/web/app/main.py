"""The lab web page: login, the node list, and container controls.

A group logs in and sees only its own nodes (three authoritative servers and
its resolver, #79); the instructor sees every node and the master. All container access goes through
``allowed()``: the browser only ever names a container, and the server
decides whether this session may touch it.

Configuration (environment, set by the justfile):
  DNSLAB_CREDENTIALS     path to the credentials file: one "name password"
                         per line, names "instructor" and "groupNN"
  DNSLAB_SESSION_SECRET  path to a file holding the session-signing secret
  DNSLAB_NETWORK         Docker network whose addresses are shown (dns-lab)
  DNSLAB_BRANDING        directory with the login page's logos, title.txt and
                         intro.txt (/run/dnslab/branding); may be empty
  DNSLAB_STATE           the lab's state/ directory (/run/dnslab/state): its
                         "scenario" file holds the active scenario's name
                         (missing means blank); the page writes it, and
                         backs up the lab, when it switches scenarios (#57);
                         groups download their part of backups/ (#70)
"""

import asyncio
import io
import ipaddress
import json
import os
import re
import secrets
import subprocess
import tarfile
import tempfile
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

import dns.exception
import dns.name
import dns.rdata
import dns.rdataclass
import dns.rdatatype
import docker
from docker.errors import APIError, NotFound
from fastapi import Body, FastAPI, Form, HTTPException, Request, WebSocket
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates
from markupsafe import Markup
from starlette.middleware.sessions import SessionMiddleware

from .guide import personalize

HERE = Path(__file__).parent
NETWORK = os.environ.get("DNSLAB_NETWORK", "dns-lab")
GROUP_RE = re.compile(r"^group\d{2}$")
ACTIONS = {"start", "stop", "restart"}
PARENT = dns.name.from_text("lab.")  # the parent zone groups publish their DS in
DS_TTL = 60  # lab.'s TTL


def load_credentials(path: str) -> dict[str, str]:
    creds = {}
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        name, password = line.split(None, 1)
        if name == "instructor" or GROUP_RE.match(name):
            creds[name] = password
    return creds


CREDENTIALS = load_credentials(os.environ["DNSLAB_CREDENTIALS"])
SECRET = Path(os.environ["DNSLAB_SESSION_SECRET"]).read_text().strip()

client = docker.from_env()
app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
# SameSite=strict: a page on another site can't make a logged-in browser
# start or stop containers.
app.add_middleware(SessionMiddleware, secret_key=SECRET, same_site="strict",
                   https_only=False, max_age=12 * 3600)


class SecureCookieOverHTTPS:
    """Mark the session cookie Secure on requests that came in over HTTPS
    (through Caddy, which sets X-Forwarded-Proto), so the browser never
    sends it over plain HTTP. The loopback port the tests and the SSH
    tunnel use stays plain HTTP and gets the cookie without the flag."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope.get("scheme") != "https":
            return await self.app(scope, receive, send)

        async def send_secure(message):
            if message["type"] == "http.response.start":
                message["headers"] = [
                    (k, v + b"; secure" if k == b"set-cookie" and v.startswith(b"session=") else v)
                    for k, v in message["headers"]]
            await send(message)

        await self.app(scope, receive, send_secure)


# Added last, so it wraps SessionMiddleware and sees its Set-Cookie.
app.add_middleware(SecureCookieOverHTTPS)
app.mount("/static", StaticFiles(directory=HERE / "static"), name="static")
templates = Jinja2Templates(directory=HERE / "templates")


def current_user(request: Request) -> str | None:
    user = request.session.get("user")
    return user if user in CREDENTIALS else None


def require_user(request: Request) -> str:
    user = current_user(request)
    if user is None:
        raise HTTPException(status_code=401, detail="not logged in")
    return user


def lab_containers():
    """Every container the lab created (labels set by the justfile)."""
    return client.containers.list(all=True, filters={"label": "dnslab.role"})


def allowed(user: str, container) -> bool:
    labels = container.labels
    role = labels.get("dnslab.role")
    if user == "instructor":
        return role in ("node", "master")
    return role == "node" and labels.get("dnslab.group") == user


def describe(container) -> dict:
    attrs = container.attrs
    net = attrs["NetworkSettings"]["Networks"].get(NETWORK, {})
    state = attrs["State"]
    started = None
    if state.get("Running"):
        # Docker gives nanoseconds ("…T19:44:03.123456789Z"); seconds will do.
        started = datetime.strptime(state["StartedAt"][:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
    return {
        "name": container.name,
        "role": container.labels.get("dnslab.role"),
        "group": container.labels.get("dnslab.group"),
        # A node's job (#79): "authoritative" (0-2) or "resolver" (3).
        "kind": container.labels.get("dnslab.kind", "authoritative"),
        "status": state.get("Status"),
        "ipv4": net.get("IPAddress") or "",
        "ipv6": net.get("GlobalIPv6Address") or "",
        "uptime": int((datetime.now(timezone.utc) - started).total_seconds()) if started else None,
    }


def get_allowed(user: str, name: str):
    """The container called ``name`` if this user may touch it; 403 otherwise.
    Unknown and forbidden names get the same answer, so a group can't probe
    which containers exist."""
    try:
        container = client.containers.get(name)
    except NotFound:
        container = None
    if container is None or not allowed(user, container):
        raise HTTPException(status_code=403, detail="forbidden")
    return container


@app.get("/", response_class=HTMLResponse)
def index(request: Request):
    user = current_user(request)
    if user is None:
        return RedirectResponse("/login", status_code=303)
    active = active_scenario()
    return templates.TemplateResponse(request, "index.html", {
        "user": user, "groups": visible_groups(user), "active": active,
        "scenario": GUIDES["scenarios"][active], "scenarios": GUIDES["scenarios"]})


def visible_groups(user: str) -> list[str]:
    return sorted(g for g in CREDENTIALS if GROUP_RE.match(g)) if user == "instructor" else [user]


# The lab guides (#32, #56): the book's common chapter and each scenario's,
# rendered when the image is built (guide/render.py), with groupNN/G
# placeholders that personalize() fills in. guides/index.json maps each
# scenario to its title and chapter.
GUIDES_DIR = HERE.parent / "guides"
GUIDES = json.loads((GUIDES_DIR / "index.json").read_text(encoding="utf-8"))
CHAPTERS = {p.stem: p.read_text(encoding="utf-8") for p in GUIDES_DIR.glob("*.html")}
STATE = Path(os.environ.get("DNSLAB_STATE", "/run/dnslab/state"))
SCENARIO_FILE = STATE / "scenario"


def active_scenario() -> str:
    """The scenario the lab runs, read on each request so a switch shows at once."""
    try:
        name = SCENARIO_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        name = ""
    return name if name in GUIDES["scenarios"] else "blank"


def guide_response(request: Request, chapter: str, scenario: str, group: str, common: bool):
    """A group always gets its own copy; the instructor picks a group, or none for the placeholders."""
    user = current_user(request)
    if user is None:
        return RedirectResponse("/login", status_code=303)
    groups = visible_groups(user)
    if user != "instructor":
        group = user
    elif group and group not in groups:
        raise HTTPException(status_code=404, detail="no such group")
    text = CHAPTERS[chapter]
    return templates.TemplateResponse(request, "guide.html", {
        "user": user, "groups": groups, "group": group, "guide": Markup(personalize(text, group) if group else text),
        "scenario": scenario, "scenarios": GUIDES["scenarios"], "active": active_scenario(),
        "chapter": chapter, "common_chapter": GUIDES["common"], "common": common,
    })


@app.get("/guide", response_class=HTMLResponse)
def guide_page(request: Request, group: str = "", scenario: str = ""):
    """The active scenario's guide; the instructor can view any scenario's."""
    if current_user(request) != "instructor" or not scenario:
        scenario = active_scenario()
    elif scenario not in GUIDES["scenarios"]:
        raise HTTPException(status_code=404, detail="no such scenario")
    return guide_response(request, GUIDES["scenarios"][scenario]["chapter"], scenario, group, common=False)


@app.get("/guide/lab", response_class=HTMLResponse)
def guide_common(request: Request, group: str = ""):
    """The common chapter (El laboratorio), whatever the scenario."""
    return guide_response(request, GUIDES["common"], active_scenario(), group, common=True)


# The login page's branding (#50): state/branding/ on the host. Read on each
# request, so a new logo or title shows without restarting the app.
BRANDING = Path(os.environ.get("DNSLAB_BRANDING", "/run/dnslab/branding"))
LOGO_TYPES = {".svg": "image/svg+xml", ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp"}


def branding() -> dict:
    def text(name: str) -> str:
        try:
            return (BRANDING / name).read_text(encoding="utf-8").strip()
        except OSError:
            return ""

    try:
        files = sorted(p.name for p in BRANDING.iterdir() if p.is_file() and p.suffix.lower() in LOGO_TYPES)
    except OSError:
        files = []
    # Logos in filename order; the alt text is the name: 10-lacnic.svg -> "lacnic".
    logos = [{"file": f, "alt": re.sub(r"^\d+[-_ ]*", "", f.rsplit(".", 1)[0]).replace("-", " ").replace("_", " ")} for f in files]
    return {"title": text("title.txt").split("\n")[0], "intro": text("intro.txt"), "logos": logos}


def login_page(request: Request, error: str | None = None, username: str = "", status_code: int = 200):
    return templates.TemplateResponse(
        request, "login.html", {"error": error, "username": username, "brand": branding()}, status_code=status_code)


@app.get("/branding/{name}")
def branding_file(name: str):
    """A logo for the login page; only files branding() lists, nothing else in the directory."""
    if name not in {logo["file"] for logo in branding()["logos"]}:
        raise HTTPException(status_code=404, detail="not found")
    # An SVG opened directly could run script in the page's origin: sandbox it.
    return FileResponse(BRANDING / name, media_type=LOGO_TYPES[Path(name).suffix.lower()], headers={
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox",
        "Cache-Control": "no-cache"})


@app.get("/login", response_class=HTMLResponse)
def login_form(request: Request):
    return login_page(request)


@app.post("/login")
def login(request: Request, username: str = Form(...), password: str = Form(...)):
    expected = CREDENTIALS.get(username.strip())
    # Compare against a dummy for unknown users so timing doesn't reveal names.
    ok = secrets.compare_digest(password.encode(), (expected or secrets.token_hex(16)).encode())
    if expected is None or not ok:
        return login_page(request, "Usuario o contraseña incorrectos. Revisa las mayúsculas y vuelve a intentarlo.",
                          username.strip(), status_code=401)
    request.session.clear()
    request.session["user"] = username.strip()
    return RedirectResponse("/", status_code=303)


@app.post("/logout")
def logout(request: Request):
    request.session.clear()
    return RedirectResponse("/login", status_code=303)


@app.get("/api/nodes")
def api_nodes(request: Request):
    user = require_user(request)
    nodes = [describe(c) for c in lab_containers() if allowed(user, c)]
    # Master first, then nodes in name order.
    nodes.sort(key=lambda n: (n["role"] != "master", n["name"]))
    active = active_scenario()
    # The page follows scenario switches and resets (#57, #58) in this poll too.
    return {"user": user, "nodes": nodes,
            "scenario": {"name": active, "title": GUIDES["scenarios"][active]["title"]},
            "jobs": visible_jobs(user)}


@app.post("/api/nodes/{name}/{action}")
def api_action(request: Request, name: str, action: str):
    user = require_user(request)
    if action not in ACTIONS:
        raise HTTPException(status_code=404, detail="unknown action")
    container = get_allowed(user, name)
    if action == "start":
        container.start()
    elif action == "stop":
        container.stop(timeout=10)
    else:
        container.restart(timeout=10)
    container.reload()
    return JSONResponse(describe(container))


# --- DS records in lab. (#10) -------------------------------------------------
#
# A registrar's panel in miniature: each group lists, adds and removes the
# DS records of groupNN.lab. in lab.; the instructor does it for any group.
# The app checks the owner and parses the record itself, so it can explain
# what's wrong, then runs nsupdate inside the master with the dnslab-webapp
# TSIG key. named's update-policy is the second fence: that key may only
# change DS records at groupNN.lab. names. After each change the lab's
# resolver forgets what it cached under the zone, so the result (validated,
# insecure or bogus) shows at once instead of after lab.'s 60 s TTLs.

DS_TYPE_NAMES = {1: "SHA-1", 2: "SHA-256", 4: "SHA-384"}


class FormError(ValueError):
    """Form input we refuse (a DS line, a delegation); the message is shown
    to the student."""


def zone_of(group: str) -> dns.name.Name:
    return dns.name.Name((group.encode(),)).concatenate(PARENT)


def ds_text(rd) -> str:
    """Canonical presentation: one unbroken upper-case digest."""
    return f"{rd.key_tag} {rd.algorithm} {rd.digest_type} {rd.digest.hex().upper()}"


def ds_json(rd) -> dict:
    return {"text": ds_text(rd), "key_tag": rd.key_tag, "algorithm": rd.algorithm,
            "digest_type": rd.digest_type, "digest": rd.digest.hex().upper()}


def parse_ds_line(line: str, zone: dns.name.Name):
    """Parse one "owner [TTL] [IN] DS keytag alg type digest" line, as
    dnssec-dsfromkey or dig print it, and check it belongs to ``zone``."""
    tokens = line.split()
    if len(tokens) < 2:
        raise FormError(f"No es un registro DS: «{line}».")
    try:
        owner = dns.name.from_text(tokens[0])
    except dns.exception.DNSException:
        raise FormError(f"Nombre inválido: «{tokens[0]}».") from None
    rest = tokens[1:]
    # TTL and class, in either order, as in a zone file
    while rest and (rest[0].isdigit() or rest[0].upper() == "IN"):
        rest = rest[1:]
    if not rest:
        raise FormError(f"No es un registro DS: «{line}».")
    if rest[0].upper() != "DS":
        raise FormError(f"Es un registro {rest[0].upper()}, no DS. Pega la salida de dnssec-dsfromkey.")
    if owner != zone:
        raise FormError(f"Solo puedes publicar DS para {zone.to_text()} y este es para {owner.to_text()}")
    try:
        rd = dns.rdata.from_text(dns.rdataclass.IN, dns.rdatatype.DS, " ".join(rest[1:]))
    except dns.exception.DNSException as e:
        raise FormError(f"El DS no es válido ({e}).") from None
    if rd.digest_type not in DS_TYPE_NAMES:
        raise FormError(f"Tipo de digest {rd.digest_type} desconocido: usa 2 (SHA-256) o 4 (SHA-384).")
    return rd


def parse_ds_input(text: str, zone: dns.name.Name) -> list:
    """Every non-empty, non-comment line of the form; all or nothing."""
    lines = [l.strip() for l in text.splitlines()]
    lines = [l for l in lines if l and not l.startswith(";")]
    if not lines:
        raise FormError("Pega al menos un registro DS.")
    if len(lines) > 10:
        raise FormError("Demasiadas líneas: pega solo los registros DS.")
    return [parse_ds_line(l, zone) for l in lines]


def master():
    found = client.containers.list(filters={"label": "dnslab.role=master", "status": "running"})
    if not found:
        raise HTTPException(status_code=503, detail="El servidor maestro no está en marcha.")
    return found[0]


def master_run(cmd: list[str]) -> tuple[int, str]:
    try:
        code, (out, err) = master().exec_run(cmd, demux=True)
    except APIError as e:
        raise HTTPException(status_code=503, detail="No se pudo contactar al servidor maestro.") from e
    return code, ((out or b"") + (err or b"")).decode(errors="replace")


def current_ds(zone: dns.name.Name) -> list:
    """The DS RRset at ``zone`` as lab.'s authoritative view serves it
    (RD=0 from the master's loopback lands there)."""
    code, out = master_run(["dig", "+norec", "+noall", "+answer", "@127.0.0.1", zone.to_text(), "DS"])
    if code != 0:
        raise HTTPException(status_code=503, detail="No se pudo consultar lab. en el servidor maestro.")
    records = []
    for line in out.splitlines():
        f = line.split()
        if len(f) > 4 and f[3] == "DS" and dns.name.from_text(f[0]) == zone:
            records.append(dns.rdata.from_text(dns.rdataclass.IN, dns.rdatatype.DS, " ".join(f[4:])))
    return sorted(records, key=ds_text)


def nsupdate(lines: list[str]) -> None:
    script = "server 127.0.0.1\nzone {}\n{}\nsend\n".format(PARENT.to_text(), "\n".join(lines))
    # The script travels as an argument, never through the shell's parser.
    code, out = master_run(["sh", "-c", 'printf "%s" "$1" | nsupdate -k /etc/bind/dnslab-webapp.key', "sh", script])
    if code != 0:
        raise HTTPException(status_code=502, detail=f"lab. rechazó el cambio: {out.strip() or code}")


def flush_resolver(zone: dns.name.Name) -> None:
    master_run(["rndc", "flushtree", zone.to_text(), "resolver"])


def check_group(user: str, group: str) -> None:
    """403 unless ``group`` exists and is this user's (the instructor's: any)."""
    if not GROUP_RE.match(group) or group not in CREDENTIALS or user not in ("instructor", group):
        raise HTTPException(status_code=403, detail="forbidden")


def ds_zone_for(user: str, group: str) -> dns.name.Name:
    check_group(user, group)
    return zone_of(group)


def ds_response(zone: dns.name.Name, message: str = "") -> dict:
    return {"zone": zone.to_text(), "records": [ds_json(rd) for rd in current_ds(zone)], "message": message}


@app.get("/api/ds/{group}")
def api_ds(request: Request, group: str):
    zone = ds_zone_for(require_user(request), group)
    return ds_response(zone)


@app.post("/api/ds/{group}")
def api_ds_add(request: Request, group: str, text: str = Body(..., embed=True)):
    zone = ds_zone_for(require_user(request), group)
    try:
        new = parse_ds_input(text, zone)
    except FormError as e:
        raise HTTPException(status_code=400, detail=str(e)) from None
    have = {ds_text(rd) for rd in current_ds(zone)}
    add = [rd for rd in new if ds_text(rd) not in have]
    if not add:
        return ds_response(zone, "Ese DS ya estaba publicado.")
    nsupdate([f"update add {zone.to_text()} {DS_TTL} IN DS {ds_text(rd)}" for rd in add])
    flush_resolver(zone)
    n = len(add)
    return ds_response(zone, f"{n} DS publicado{'s' if n > 1 else ''} en {PARENT.to_text()}")


@app.post("/api/ds/{group}/delete")
def api_ds_delete(request: Request, group: str, record: str = Body(..., embed=True)):
    zone = ds_zone_for(require_user(request), group)
    try:
        rd = dns.rdata.from_text(dns.rdataclass.IN, dns.rdatatype.DS, record)
    except dns.exception.DNSException:
        raise HTTPException(status_code=400, detail="DS inválido.") from None
    if ds_text(rd) not in {ds_text(r) for r in current_ds(zone)}:
        raise HTTPException(status_code=404, detail="Ese DS no está publicado.")
    nsupdate([f"update delete {zone.to_text()} IN DS {ds_text(rd)}"])
    flush_resolver(zone)
    return ds_response(zone, f"DS {rd.key_tag} quitado de {PARENT.to_text()}")


# --- Delegation in lab. (#33) -------------------------------------------------
#
# The other half of a registrar's panel: the NS records of groupNN.lab. in
# lab., and the glue (A/AAAA) for servers inside the zone. The form takes
# the whole delegation, one server per line, and replaces it in a single
# update, so module 6 can take ns0 out of the delegation. The app checks
# names and addresses; update-policy lets the key change only NS at
# groupNN.lab. and A/AAAA below it.

MAX_SERVERS = 8
MAX_ADDRESSES = 4


def group_networks(group: str) -> tuple:
    """The group's own addresses, the only ones allowed as glue:
    10.53.G.0/24 and fd53::G:0/112 (G = the group number, as in the
    nodes' addresses)."""
    g = int(group[len("group"):])
    return ipaddress.ip_network(f"10.53.{g}.0/24"), ipaddress.ip_network(f"fd53::{g}:0/112")


def current_delegation(zone: dns.name.Name) -> list[dict]:
    """The referral lab. hands out for ``zone``: its NS names, with the glue
    addresses for those inside the zone. Sorted by name."""
    code, out = master_run(["dig", "+norec", "+noall", "+authority", "+additional",
                            "@127.0.0.1", zone.to_text(), "NS"])
    if code != 0:
        raise HTTPException(status_code=503, detail="No se pudo consultar lab. en el servidor maestro.")
    servers, glue = [], {}
    for line in out.splitlines():
        f = line.split()
        if len(f) < 5:
            continue
        owner = dns.name.from_text(f[0])
        if f[3] == "NS" and owner == zone:
            servers.append(dns.name.from_text(f[4]))
        elif f[3] in ("A", "AAAA"):
            glue.setdefault(owner, []).append(f[4])
    return [{"name": n.to_text(),
             "addresses": sorted(glue.get(n, []), key=lambda a: (":" in a, ipaddress.ip_address(a))) if n.is_subdomain(zone) else []}
            for n in sorted(set(servers))]


def delegation_text(servers: list[dict]) -> str:
    return "\n".join(" ".join([s["name"], *s["addresses"]]) for s in servers)


def parse_delegation(text: str, zone: dns.name.Name, group: str) -> list[dict]:
    """One "name [address …]" per line; all or nothing."""
    lines = [l.split(";", 1)[0].strip() for l in text.splitlines()]
    lines = [l for l in lines if l]
    if not lines:
        raise FormError("La delegación necesita al menos un servidor.")
    if len(lines) > MAX_SERVERS:
        raise FormError(f"Demasiados servidores: como máximo {MAX_SERVERS}.")
    net4, net6 = group_networks(group)
    servers, seen = [], set()
    for line in lines:
        tokens = line.split()
        try:
            name = dns.name.from_text(tokens[0])
        except dns.exception.DNSException:
            raise FormError(f"Nombre inválido: «{tokens[0]}».") from None
        if name in seen:
            raise FormError(f"{name.to_text()} aparece dos veces.")
        seen.add(name)
        if name == zone:
            raise FormError(f"El servidor no puede llamarse igual que la zona ({zone.to_text()}).")
        inside = name.is_subdomain(zone)
        addresses = []
        for a in tokens[1:]:
            try:
                ip = ipaddress.ip_address(a)
            except ValueError:
                raise FormError(f"«{a}» no es una dirección IPv4 ni IPv6 ({name.to_text()}).") from None
            if ip not in (net4 if ip.version == 4 else net6):
                raise FormError(f"{a} no es una dirección de tu grupo: usa {net4} o {net6}.")
            addresses.append(ip.compressed)
        if inside and not addresses:
            raise FormError(f"{name.to_text()} está dentro de {zone.to_text()}: necesita al menos una dirección (glue).")
        if not inside and addresses:
            raise FormError(f"{name.to_text()} está fuera de {zone.to_text()}: sus direcciones no van en lab. (sin glue).")
        if len(addresses) > MAX_ADDRESSES:
            raise FormError(f"Demasiadas direcciones para {name.to_text()}: como máximo {MAX_ADDRESSES}.")
        servers.append({"name": name.to_text(), "addresses": sorted(set(addresses), key=lambda a: (":" in a, ipaddress.ip_address(a)))})
    return sorted(servers, key=lambda s: dns.name.from_text(s["name"]))


def delegation_response(zone: dns.name.Name, message: str = "") -> dict:
    servers = current_delegation(zone)
    return {"zone": zone.to_text(), "servers": servers, "text": delegation_text(servers), "message": message}


@app.get("/api/delegation/{group}")
def api_delegation(request: Request, group: str):
    zone = ds_zone_for(require_user(request), group)
    return delegation_response(zone)


@app.post("/api/delegation/{group}")
def api_delegation_set(request: Request, group: str, text: str = Body(..., embed=True)):
    zone = ds_zone_for(require_user(request), group)
    try:
        new = parse_delegation(text, zone, group)
    except FormError as e:
        raise HTTPException(status_code=400, detail=str(e)) from None
    old = current_delegation(zone)
    if new == old:
        return delegation_response(zone, "Sin cambios: la delegación ya era esa.")
    z = zone.to_text()
    lines = [f"update delete {z} IN NS"]
    # Glue of every in-zone server, old or new, is rewritten from scratch.
    for name in {s["name"] for s in old + new if dns.name.from_text(s["name"]).is_subdomain(zone)}:
        lines += [f"update delete {name} IN A", f"update delete {name} IN AAAA"]
    for s in new:
        lines.append(f"update add {z} {DS_TTL} IN NS {s['name']}")
        for a in s["addresses"]:
            lines.append(f"update add {s['name']} {DS_TTL} IN {'AAAA' if ':' in a else 'A'} {a}")
    try:
        nsupdate(lines)
    except HTTPException as e:
        if "REFUSED" in str(e.detail):
            # A lab created before #33: its update-policy only grants DS.
            raise HTTPException(status_code=502, detail="lab. rechazó el cambio (REFUSED). Este laboratorio se "
                                "creó antes de que la página pudiera cambiar la delegación: pídele al instructor "
                                "que lo habilite (guía del instructor) o que haga el cambio.") from None
        raise
    flush_resolver(zone)
    n = len(new)
    return delegation_response(zone, f"Delegación actualizada en {PARENT.to_text()}: {n} servidor{'es' if n > 1 else ''}.")


# --- Scenarios from the page (#57, #58) ----------------------------------------
#
# The instructor switches the lab's scenario, and a group puts its
# nodes back at the active scenario's start, with the same scripts as `just
# scenario-apply` and `just scenario-reset`: scenarios/backup.sh, then
# scenarios/apply.sh, copied into the image (lab/, laid out as in the
# repository) and run with the Docker CLI over the socket. A switch writes
# state/scenario only once every group is at the new start, so after a
# failure the previous scenario is still the active one.
#
# Each switch or reset is a job, run in a thread; the page follows it in
# /api/nodes. A group takes part in one job at a time, so a second switch,
# or resetting a group that's being reset, is refused (409). Jobs live in
# this process's memory: the app runs as a single uvicorn worker.

SCRIPTS = HERE.parent / "lab" / "dns-lab" / "scenarios"
JOB_SHOWN_FOR = 600  # seconds a finished job stays on the page


class Job:
    def __init__(self, kind: str, scenario: str, groups: list[str]):
        self.kind = kind  # "switch" or "reset"
        self.scenario = scenario
        self.groups = groups
        self.state = "running"  # then "ok" or "failed"
        self.done: set[str] = set()
        self.failed: set[str] = set()
        self.backup = ""
        self.error = ""
        self.log: list[str] = []
        self.started = time.time()
        self.finished: float | None = None

    def json(self, user: str) -> dict:
        """What ``user`` sees: a group, only its own part, without the log,
        the backup's name, or a switch's error (which names other groups)."""
        instructor = user == "instructor"
        mine = self.groups if instructor else [user]
        d = {"kind": self.kind, "scenario": self.scenario, "title": GUIDES["scenarios"][self.scenario]["title"],
             "state": self.state, "groups": mine,
             "done": [g for g in mine if g in self.done], "failed": [g for g in mine if g in self.failed],
             "error": self.error if instructor or self.kind == "reset" else "",
             "seconds": int((self.finished or time.time()) - self.started),
             # The backup's id: a group downloads only its own part of it (#70).
             "backup_id": backup_id(self.backup) or ""}
        if instructor:
            d.update(backup=self.backup, log=self.log[-200:])
        return d


jobs_lock = threading.Lock()
running: dict[str, Job] = {}  # group -> the job it's taking part in
latest: dict[str, Job] = {}  # group -> the last job it took part in


def visible_jobs(user: str) -> list[dict]:
    """The user's groups' latest jobs: running, or finished in the last JOB_SHOWN_FOR seconds."""
    now = time.time()
    with jobs_lock:
        jobs = {id(j): j for g in visible_groups(user) if (j := latest.get(g))}.values()
    shown = [j for j in jobs if j.finished is None or now - j.finished < JOB_SHOWN_FOR]
    return [j.json(user) for j in sorted(shown, key=lambda j: j.started)]


def start_job(kind: str, scenario: str, groups: list[str]) -> Job:
    with jobs_lock:
        if busy := sorted(g for g in groups if g in running):
            raise HTTPException(status_code=409, detail=(
                "Ya hay un cambio de escenario o una vuelta al inicio en curso; espera a que termine."
                if kind == "switch" else
                f"{busy[0]} ya está volviendo al inicio o cambiando de escenario; espera a que termine."))
        job = Job(kind, scenario, groups)
        for g in groups:
            running[g] = latest[g] = job
    threading.Thread(target=run_job, args=(job,), daemon=True).start()
    return job


def run_job(job: Job) -> None:
    previous = active_scenario()
    try:
        backup = subprocess.run([SCRIPTS / "backup.sh", STATE], capture_output=True, text=True)
        job.log += (backup.stdout + backup.stderr).splitlines()
        if backup.returncode != 0:
            job.failed.update(job.groups)
            job.error = "No se pudo guardar la copia de seguridad, así que no se cambió nada."
            return
        if m := re.match(r"saved (\S+)", backup.stdout):
            job.backup = Path(m.group(1)).name
        apply = subprocess.Popen([SCRIPTS / "apply.sh", job.scenario, *job.groups],
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        for line in apply.stdout:
            line = line.rstrip()
            job.log.append(line)
            # apply.sh prints "groupNN: SCENARIO" as each group gets there.
            if (m := re.match(r"(group\d\d): (\S+)$", line)) and m.group(2) == job.scenario:
                job.done.add(m.group(1))
        if apply.wait() != 0:
            job.failed.update(g for g in job.groups if g not in job.done)
            if job.kind == "switch":
                job.error = (f"Falló para {' '.join(sorted(job.failed))} (mira el registro). El escenario activo "
                             f"sigue siendo «{GUIDES['scenarios'][previous]['title']}».")
            else:
                job.error = "No se pudo volver al inicio del escenario. Avísale al instructor."
            return
        if job.kind == "switch":
            # Written in place, as scenario-apply does.
            SCENARIO_FILE.write_text(job.scenario + "\n", encoding="utf-8")
    except Exception as e:  # anything unexpected still ends the job, as failed
        job.log.append(f"error: {e}")
        job.failed.update(g for g in job.groups if g not in job.done)
        job.error = job.error or "Error inesperado (mira el registro)."
    finally:
        job.state = "failed" if job.error else "ok"
        job.finished = time.time()
        with jobs_lock:
            for g in job.groups:
                running.pop(g, None)


@app.post("/api/scenario", status_code=202)
def api_scenario(request: Request, scenario: str = Body(...), confirm: str = Body(...)):
    """Switch the lab to ``scenario``: every group back to its start. The
    instructor only, confirming with the scenario's name."""
    if require_user(request) != "instructor":
        raise HTTPException(status_code=403, detail="forbidden")
    if scenario not in GUIDES["scenarios"]:
        raise HTTPException(status_code=404, detail="No existe ese escenario.")
    if confirm.strip() != scenario:
        raise HTTPException(status_code=400, detail=f"Para confirmar, escribe el nombre del escenario: {scenario}")
    return start_job("switch", scenario, visible_groups("instructor")).json("instructor")


@app.post("/api/reset/{group}", status_code=202)
def api_reset(request: Request, group: str):
    """Put ``group``'s nodes back at the active scenario's start: the group
    itself, or the instructor for any group."""
    user = require_user(request)
    check_group(user, group)
    return start_job("reset", active_scenario(), [group]).json(user)


# --- Backups (#70) ------------------------------------------------------------
#
# The lab's backups (backup.sh) hold every group's nodes, the credentials and
# lab.'s keys, so they never leave the host. A group downloads its own part
# of any of them, cut when it's asked for: its nodes' BIND files and
# lab.txt, its records in lab. at the time. The instructor, any group's part.

BACKUPS = STATE / "backups"
BACKUP_RE = re.compile(r"^dns-lab-.+-(\d{8}-\d{6})\.tar\.gz$")
LAB_TYPES = {"NS", "DS", "A", "AAAA"}  # a group's records in lab.: delegation, glue, DS


def backup_id(name: str) -> str | None:
    """A backup's id is its timestamp: dns-lab-HOST-YYYYMMDD-HHMMSS.tar.gz."""
    m = BACKUP_RE.match(name)
    return m.group(1) if m else None


def backups() -> dict[str, Path]:
    """id -> file, newest first."""
    try:
        files = [p for p in BACKUPS.iterdir() if p.is_file() and backup_id(p.name)]
    except OSError:
        return {}
    return {backup_id(p.name): p for p in sorted(files, key=lambda p: backup_id(p.name), reverse=True)}


def lab_records(full: tarfile.TarFile, group: str) -> str:
    """lab.txt: the group's records in lab. as the backup has them. lab.'s
    zone file and its journal (the Registrador's changes may be only there),
    merged by named-compilezone."""
    zone = zone_of(group).to_text()
    with tempfile.TemporaryDirectory() as tmp:
        for name in ("db.lab", "db.lab.jnl"):
            try:
                data = full.extractfile(f"master/var-lib-bind/{name}")
            except KeyError:
                continue
            if data:
                Path(tmp, name).write_bytes(data.read())
        if not Path(tmp, "db.lab").exists():
            return "; No se pudo leer lab. de esta copia de seguridad: no tiene su archivo de zona.\n"
        out = subprocess.run(["named-compilezone", "-j", "-i", "none", "-k", "ignore", "-s", "full",
                              "-o", "lab.out", "lab.", "db.lab"], cwd=tmp, capture_output=True, text=True)
        if out.returncode != 0:
            return f"; No se pudo leer lab. de esta copia de seguridad: {(out.stdout + out.stderr).strip()}\n"
        lines = Path(tmp, "lab.out").read_text(encoding="utf-8").splitlines()
    mine, serial = [], ""
    for line in lines:
        f = line.split()
        if len(f) < 5:
            continue
        if f[3] == "SOA" and f[0] == "lab.":
            serial = f[6]
        elif f[3] in LAB_TYPES and (f[0] == zone or f[0].endswith("." + zone)):
            mine.append(line)
    head = (f"; {zone} en lab. según esta copia de seguridad (serial de lab.: {serial}):\n"
            "; la delegación (NS), el glue (A, AAAA) y los DS.\n")
    return head + ("\n".join(mine) + "\n" if mine else "; Ninguno.\n")


def group_slice(path: Path, group: str, root: str) -> bytes:
    """The group's part of a backup, as a .tar.gz under ROOT/: groupNN-N/ for
    each of its nodes (etc-bind, var-lib-bind, var-cache-bind; three in a
    backup from before #79, four since) and lab.txt."""
    out = io.BytesIO()
    with tarfile.open(path) as full, tarfile.open(fileobj=out, mode="w:gz") as part:
        top = tarfile.TarInfo(root)
        top.type, top.mode, top.mtime = tarfile.DIRTYPE, 0o755, int(time.time())
        part.addfile(top)
        prefix = re.compile(rf"^nodes/({group}-\d(/.*)?)$")
        for m in full:
            if not (m.isfile() or m.isdir()) or not (match := prefix.match(m.name.rstrip("/"))):
                continue
            data = full.extractfile(m) if m.isfile() else None
            m.name = f"{root}/{match.group(1)}"
            m.uname = m.gname = ""
            part.addfile(m, data)
        text = lab_records(full, group).encode()
        info = tarfile.TarInfo(f"{root}/lab.txt")
        info.size, info.mode, info.mtime = len(text), 0o644, top.mtime
        part.addfile(info, io.BytesIO(text))
    return out.getvalue()


@app.get("/api/backups/{group}")
def api_backups(request: Request, group: str):
    check_group(require_user(request), group)
    return {"backups": [{"id": i, "date": f"{i[:4]}-{i[4:6]}-{i[6:8]} {i[9:11]}:{i[11:13]}:{i[13:15]}"}
                        for i in backups()]}


@app.get("/api/backups/{group}/{backup}")
def api_backup_download(request: Request, group: str, backup: str):
    """Only ids from the list name a file, so no path reaches the disk."""
    check_group(require_user(request), group)
    path = backups().get(backup)
    if path is None:
        raise HTTPException(status_code=404, detail="No existe esa copia de seguridad.")
    name = f"{group}-{backup}"
    return Response(group_slice(path, group, name), media_type="application/gzip",
                    headers={"Content-Disposition": f'attachment; filename="{name}.tar.gz"'})


# --- Terminals ---------------------------------------------------------------
#
# /terminal/<name> is an xterm.js page; its websocket, /ws/terminal/<name>,
# is bridged to `docker exec -it <name> bash -l`. Binary frames carry
# terminal bytes both ways; text frames carry JSON control messages from
# the browser ({"type": "resize", "cols": …, "rows": …}).
#
# Docker keeps an exec'd process running when its connection closes, so a
# closed tab would leave the shell and its jobs behind. The shell therefore
# starts by reporting its PID in an OSC escape sequence the bridge strips
# from the output, and the bridge hangs it up when the websocket closes.

PID_MARK = re.compile(rb"\x1b\]777;dnslab-pid;(\d+)\x07")
SHELL = ["bash", "-c", r"printf '\033]777;dnslab-pid;%s\007' $$; exec bash -l"]


@app.get("/terminal/{name}", response_class=HTMLResponse)
def terminal_page(request: Request, name: str):
    user = current_user(request)
    if user is None:
        return RedirectResponse("/login", status_code=303)
    get_allowed(user, name)
    return templates.TemplateResponse(request, "terminal.html", {"name": name})


def same_origin(ws: WebSocket) -> bool:
    """Refuse websockets opened by pages on other sites (cross-site
    websocket hijacking); the SameSite cookie is the first line."""
    origin = ws.headers.get("origin")
    return origin is not None and urlsplit(origin).netloc == ws.headers.get("host")


def hang_up(container, pid: int) -> None:
    """SIGHUP the shell (bash passes it on to its jobs), SIGKILL if it lingers."""
    ex = client.api.exec_create(container.id, ["sh", "-c",
        f"kill -HUP {pid} 2>/dev/null || exit 0; sleep 1; kill -KILL {pid} 2>/dev/null; true"])
    client.api.exec_start(ex["Id"])


@app.websocket("/ws/terminal/{name}")
async def terminal_ws(ws: WebSocket, name: str):
    user = ws.session.get("user")
    if user not in CREDENTIALS or not same_origin(ws):
        await ws.close(code=4401)
        return
    try:
        container = await asyncio.to_thread(get_allowed, user, name)
    except HTTPException:
        await ws.close(code=4403)
        return
    await ws.accept()

    api = client.api
    ex = await asyncio.to_thread(api.exec_create, container.id, SHELL, tty=True, stdin=True,
                                 workdir="/root", environment={"TERM": "xterm-256color"})
    conn = await asyncio.to_thread(api.exec_start, ex["Id"], tty=True, socket=True)
    sock = conn._sock
    sock.setblocking(False)
    loop = asyncio.get_running_loop()
    pid = None

    async def container_to_browser():
        nonlocal pid
        head = b""  # output held back until the PID mark has been stripped
        while data := await loop.sock_recv(sock, 65536):
            if pid is None:
                head += data
                if m := PID_MARK.search(head):
                    pid, data = int(m.group(1)), head[:m.start()] + head[m.end():]
                elif len(head) < 512:
                    continue
                else:  # no mark: send everything, give up on hanging up
                    pid, data = 0, head
            if data:
                await ws.send_bytes(data)

    async def browser_to_container():
        while True:
            msg = await ws.receive()
            if msg["type"] == "websocket.disconnect":
                return
            if msg.get("bytes"):
                await loop.sock_sendall(sock, msg["bytes"])
            elif msg.get("text"):
                ctl = json.loads(msg["text"])
                if ctl.get("type") == "resize":
                    cols, rows = int(ctl["cols"]), int(ctl["rows"])
                    if 0 < cols <= 1000 and 0 < rows <= 1000:
                        await asyncio.to_thread(api.exec_resize, ex["Id"], height=rows, width=cols)

    tasks = [asyncio.create_task(container_to_browser()), asyncio.create_task(browser_to_container())]
    try:
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    finally:
        for t in tasks:
            t.cancel()
        sock.close()
        if pid:
            await asyncio.to_thread(hang_up, container, pid)
        try:
            await ws.close()
        except RuntimeError:
            pass  # already closed by the browser
