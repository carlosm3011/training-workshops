// Scenarios from the page (#57, #58). "Volver al inicio" puts a group's
// nodes back at the active scenario's start (POST /api/reset/<group>); the
// instructor's Escenario tab switches the whole lab (POST /api/scenario).
// Both run in the background: scenarioUpdate() follows them in each
// /api/nodes poll (app.js), and shows a notice when the scenario changes.

const notice = document.getElementById("scenario-notice");
let shownScenario = notice.dataset.scenario;
let jobs = [];  // the latest jobs of the groups this user sees

function say(el, text, cls) {
  el.textContent = text;
  el.className = cls || "";
  el.hidden = !text;
}

async function postJSON(url, body) {
  const r = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body || {}) });
  if (r.status === 401) { location.href = "/login"; return null; }
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(typeof data.detail === "string" ? data.detail : "No se pudo completar la operación.");
  return data;
}

function backupNote(job) {
  return job.backup ? ` Copia de seguridad: ${job.backup}.` : "";
}

// --- Volver al inicio (#58) ---------------------------------------------------

const resetGroup = document.getElementById("reset-group");  // a menu, or hidden for a group
const resetStart = document.getElementById("reset-start");
const resetConfirm = document.getElementById("reset-confirm");
const resetStatus = document.getElementById("reset-status");

function confirming(on) {
  resetConfirm.hidden = !on;
  resetStart.hidden = on;
}

// The selected group's latest job in the status line.
function showReset() {
  const group = resetGroup.value;
  const job = jobs.filter((j) => j.groups.includes(group)).pop();
  resetStart.disabled = !!job && job.state === "running";
  if (!job) {
    say(resetStatus, "");
  } else if (job.kind === "reset") {
    if (job.state === "running") say(resetStatus, `${group}: volviendo al inicio de «${job.title}»…`);
    else if (job.state === "ok") say(resetStatus, `${group} volvió al inicio de «${job.title}» (${job.seconds} s).${backupNote(job)}`, "ok");
    else say(resetStatus, job.error, "error");
  } else {
    say(resetStatus, job.state === "running" ? `Cambiando el escenario a «${job.title}»: ${group} vuelve a su punto de partida…` : "");
  }
}

resetStart.addEventListener("click", () => confirming(true));
document.getElementById("reset-no").addEventListener("click", () => confirming(false));
document.getElementById("reset-yes").addEventListener("click", async () => {
  confirming(false);
  const group = resetGroup.value;
  try {
    const job = await postJSON(`/api/reset/${encodeURIComponent(group)}`);
    if (job) {
      jobs = jobs.filter((j) => !j.groups.includes(group)).concat(job);
      showReset();
    }
  } catch (e) {
    say(resetStatus, e.message, "error");
  }
});
resetGroup.addEventListener("change", () => { confirming(false); showReset(); });

// --- Escenario, the instructor's tab (#57) ------------------------------------

const scForm = document.getElementById("scenario-form");

function showSwitch(job) {
  document.getElementById("scenario-job").hidden = false;
  const status = document.getElementById("scenario-status");
  if (job.state === "running") say(status, `Cambiando a «${job.title}»… (${job.seconds} s)${backupNote(job)}`);
  else if (job.state === "ok") say(status, `«${job.title}» es el escenario activo: ${job.groups.length} grupos en su punto de partida (${job.seconds} s).${backupNote(job)}`, "ok");
  else say(status, job.error + backupNote(job), "error");
  document.getElementById("scenario-groups").replaceChildren(...job.groups.map((g) => {
    const [text, cls] = job.done.includes(g) ? ["listo", "ok"] : job.failed.includes(g) ? ["falló", "error"] : ["en curso…", "muted"];
    const li = document.createElement("li");
    const span = document.createElement("span");
    span.textContent = text;
    span.className = cls;
    li.append(`${g}: `, span);
    return li;
  }));
  document.getElementById("scenario-log").textContent = job.log.join("\n");
}

if (scForm) {
  const chosen = () => scForm.elements.scenario.value;
  scForm.addEventListener("change", (ev) => {
    if (ev.target.name === "scenario") document.getElementById("scenario-name").textContent = chosen();
  });
  scForm.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const msg = document.getElementById("scenario-message");
    try {
      const job = await postJSON("/api/scenario", { scenario: chosen(), confirm: scForm.elements.confirm.value });
      if (job) {
        scForm.elements.confirm.value = "";
        say(msg, "");
        showSwitch(job);
      }
    } catch (e) {
      say(msg, e.message, "error");
    }
  });
}

// --- Each poll ----------------------------------------------------------------

function scenarioUpdate(data) {
  jobs = data.jobs;
  showReset();
  const sw = jobs.filter((j) => j.kind === "switch").pop();
  if (scForm) {
    scForm.querySelector("button[type=submit]").disabled = !!sw && sw.state === "running";
    if (sw) showSwitch(sw);
  }
  if (data.scenario.name === shownScenario) return;
  shownScenario = data.scenario.name;
  for (const el of document.querySelectorAll(".scenario-title")) el.textContent = data.scenario.title;
  for (const el of document.querySelectorAll("#scenario-list .badge")) el.remove();
  const label = document.querySelector(`label[for="sc-${CSS.escape(shownScenario)}"] code`);
  if (label) {
    const badge = document.createElement("span");
    badge.className = "badge";
    badge.textContent = "activo";
    label.after(" ", badge);
  }
  const guide = document.createElement("a");
  guide.href = "/guide";
  guide.target = "_blank";
  guide.textContent = "Abre la Guía";
  notice.replaceChildren(`El escenario cambió a «${data.scenario.title}». `, guide, " para ver el nuevo punto de partida.");
  notice.hidden = false;
}
