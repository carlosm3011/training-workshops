// Node list: polls /api/nodes every 2 s so state changes show up without
// reloading, and sends Start/Stop/Restart to /api/nodes/<name>/<action>.
// The same poll carries scenario switches and resets, for scenario.js.
// The instructor's filter box (#48) narrows the rows by name as you type;
// it applies to every refresh, so it survives the poll.

const POLL_MS = 2000;
const STATUS = { running: "en marcha", exited: "detenido", created: "creado", restarting: "reiniciando", paused: "pausado" };
const busy = new Set(); // containers with an action in flight
let busyGroups = new Set(); // groups being switched or reset (#57, #58)
const filter = document.getElementById("node-filter"); // the instructor's only
let lastNodes = [];

function uptime(s) {
  if (s == null) return "";
  if (s < 60) return `${s} s`;
  if (s < 3600) return `${Math.floor(s / 60)} min`;
  return `${Math.floor(s / 3600)} h ${Math.floor((s % 3600) / 60)} min`;
}

function cell(text, cls) {
  const td = document.createElement("td");
  td.textContent = text;
  if (cls) td.className = cls;
  return td;
}

function button(node, action, label) {
  const b = document.createElement("button");
  b.textContent = label;
  b.disabled = busy.has(node.name) || busyGroups.has(node.group)
    || (action === "start" && node.status === "running")
    || (action === "stop" && node.status !== "running");
  b.addEventListener("click", () => act(node.name, action));
  return b;
}

function render(all) {
  lastNodes = all;
  const tbody = document.querySelector("#nodes tbody");
  const text = filter ? filter.value.trim().toLowerCase() : "";
  const nodes = text ? all.filter((n) => n.name.toLowerCase().includes(text)) : all;
  if (!nodes.length && all.length) {
    const td = cell(`Ningún nodo tiene «${filter.value.trim()}» en el nombre.`, "muted");
    td.colSpan = 6;
    const tr = document.createElement("tr");
    tr.append(td);
    tbody.replaceChildren(tr);
    return;
  }
  tbody.replaceChildren(...nodes.map((node) => {
    const tr = document.createElement("tr");
    if (node.role === "master") tr.className = "master";
    else if (node.kind === "resolver") tr.className = "resolver";
    const name = cell("", "name");
    if (node.status === "running") {
      const a = document.createElement("a");
      a.href = `/terminal/${encodeURIComponent(node.name)}`;
      a.target = "_blank";
      a.rel = "noopener";
      a.title = "Abrir una terminal en una pestaña nueva";
      a.textContent = node.name;
      name.append(a);
    } else {
      name.textContent = node.name;
    }
    tr.append(
      name,
      cell(busy.has(node.name) ? "…" : (STATUS[node.status] || node.status), `status ${node.status}`),
      cell(node.ipv4, "addr"),
      cell(node.ipv6, "addr"),
      cell(uptime(node.uptime)),
    );
    const actions = document.createElement("td");
    actions.className = "actions";
    actions.append(button(node, "start", "Iniciar"), button(node, "stop", "Detener"), button(node, "restart", "Reiniciar"));
    tr.append(actions);
    return tr;
  }));
}

function showError(text) {
  const p = document.getElementById("message");
  p.textContent = text;
  p.hidden = !text;
}

async function refresh() {
  try {
    const r = await fetch("/api/nodes", { cache: "no-store" });
    if (r.status === 401) { location.href = "/login"; return; }
    const data = await r.json();
    busyGroups = new Set(data.jobs.filter((j) => j.state === "running").flatMap((j) => j.groups));
    render(data.nodes);
    showError("");
    if (typeof scenarioUpdate === "function") scenarioUpdate(data);
  } catch (e) {
    showError("No se pudo actualizar la lista de nodos.");
  }
}

async function act(name, action) {
  busy.add(name);
  refresh();
  try {
    const r = await fetch(`/api/nodes/${encodeURIComponent(name)}/${action}`, { method: "POST" });
    if (r.status === 401) { location.href = "/login"; return; }
    if (!r.ok) showError(`No se pudo ${action === "start" ? "iniciar" : action === "stop" ? "detener" : "reiniciar"} ${name}.`);
  } finally {
    busy.delete(name);
    refresh();
  }
}

if (filter) filter.addEventListener("input", () => render(lastNodes));
refresh();
setInterval(refresh, POLL_MS);
