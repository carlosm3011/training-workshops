// The main page's tabs (#47): "Nodos", "Registrador", and the instructor's
// "Escenario" (#57). The open tab is in the URL (#registrador), so reloading
// or a link keeps it, and otherwise the last one used in this browser.
// Opening Registrador reloads its lists.

const TABS = { nodos: "nodos", registrador: "registrar" };  // hash -> panel id
if (document.getElementById("tab-escenario")) TABS.escenario = "escenario";

function showTab(name, remember) {
  if (!(name in TABS)) name = "nodos";
  for (const [tab, panel] of Object.entries(TABS)) {
    const on = tab === name;
    document.getElementById(`tab-${tab}`).setAttribute("aria-selected", on);
    document.getElementById(panel).hidden = !on;
  }
  if (remember) {
    history.replaceState(null, "", name === "nodos" ? location.pathname : `#${name}`);
    try { localStorage.setItem("dnslab-tab", name); } catch (e) { /* private mode */ }
  }
  if (name === "registrador") { dsLoad(); delegCall(); }
}

for (const tab of Object.keys(TABS)) {
  document.getElementById(`tab-${tab}`).addEventListener("click", () => showTab(tab, true));
}
window.addEventListener("hashchange", () => showTab(location.hash.slice(1), false));

let saved = null;
try { saved = localStorage.getItem("dnslab-tab"); } catch (e) { /* private mode */ }
showTab(location.hash.slice(1) || saved || "nodos", false);
