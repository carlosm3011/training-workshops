// Login page (#50): show/hide the password, and warn about Caps Lock.

const pw = document.getElementById("password");
const show = document.getElementById("show-password");
const caps = document.getElementById("caps");

show.addEventListener("click", () => {
  const visible = pw.type === "password";
  pw.type = visible ? "text" : "password";
  show.textContent = visible ? "Ocultar" : "Mostrar";
  show.setAttribute("aria-pressed", visible);
  pw.focus();
});
// Back to a password field before submitting, so the browser offers to save it.
pw.form.addEventListener("submit", () => { pw.type = "password"; });

for (const ev of ["keydown", "keyup"]) {
  pw.addEventListener(ev, (e) => { caps.hidden = !(e.getModifierState && e.getModifierState("CapsLock")); });
}
