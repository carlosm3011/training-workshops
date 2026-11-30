// The lab guide (#32, #56): copy buttons on code blocks, the mermaid diagram,
// and the instructor's scenario and group menus.

// A block of commands ("# dig …" lines, the root prompt) copies only the
// commands, without the prompt or their output; a heredoc's body
// ("<<'EOF'" … "EOF") goes with its command. Other blocks copy whole.
function copyText(text) {
  const lines = text.replace(/\n$/, "").split("\n");
  if (!lines[0].startsWith("# ")) return lines.join("\n");
  const out = [];
  let eof = null;
  for (const line of lines) {
    if (eof) {
      out.push(line);
      if (line === eof) eof = null;
    } else if (line.startsWith("# ")) {
      const cmd = line.slice(2);
      out.push(cmd);
      const m = cmd.match(/<<-?\s*['"]?(\w+)['"]?/);
      if (m) eof = m[1];
    }
  }
  return out.join("\n");
}

async function copy(text) {
  try {
    await navigator.clipboard.writeText(text);
  } catch (e) {
    // Without the clipboard API (plain http on a non-local address).
    const ta = document.createElement("textarea");
    ta.value = text;
    document.body.append(ta);
    ta.select();
    document.execCommand("copy");
    ta.remove();
  }
}

for (const pre of document.querySelectorAll(".guide pre:not(.mermaid)")) {
  const code = pre.textContent;
  const commands = code.startsWith("# ");
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = "copy";
  btn.textContent = commands ? "Copiar comandos" : "Copiar";
  if (commands) btn.title = "Copia los comandos sin el «# » ni su salida";
  btn.addEventListener("click", async () => {
    await copy(copyText(code));
    btn.textContent = "Copiado";
    setTimeout(() => { btn.textContent = commands ? "Copiar comandos" : "Copiar"; }, 1500);
  });
  pre.append(btn);
}

if (window.mermaid) {
  const dark = matchMedia("(prefers-color-scheme: dark)").matches;
  mermaid.initialize({ startOnLoad: false, theme: dark ? "dark" : "default", securityLevel: "strict" });
  mermaid.run({ querySelector: ".guide pre.mermaid" });
}

// The instructor's scenario and group menus reload the page.
const pickForm = document.getElementById("guide-pick");
if (pickForm) for (const sel of pickForm.querySelectorAll("select")) sel.addEventListener("change", () => pickForm.submit());
