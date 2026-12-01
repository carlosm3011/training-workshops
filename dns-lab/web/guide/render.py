"""Render the lab guides to HTML at image build time (#32, #56).

    python render.py BOOK_DIR SCENARIOS_DIR OUT_DIR

The sources are book chapters, so the page and the book never disagree:
the common chapter (the guide of `blank`, the default scenario: 08, "El
laboratorio") and each scenario's chapter, as the scenario catalog names
them (scenarios/catalog.sh, which also checks the catalog: a bad scenario
or a CHAPTER missing from the book fails the build). Markdown is parsed as
CommonMark plus tables, like Pandoc reads it for the book (code blocks
indented 3 spaces inside a numbered list stay in the list).

Writes OUT_DIR/<chapter>.html for each chapter, an HTML fragment with the
groupNN/G placeholders still in it (the guide in an <article>, with a table
of contents after the title), and OUT_DIR/index.json:

    {"common": "08-…", "scenarios": {"tsig": {"title": "…", "description": "…", "chapter": "09-…"}, …}}

with the scenarios in the catalog's order.

The app fills in a group with guide.personalize(). Each chapter must have
exactly one paragraph explaining the placeholders (with `NN` or `G` in code),
which personalize() replaces, and no placeholder personalize() doesn't fill
in; otherwise the build fails.
"""

import html
import json
import os
import re
import subprocess
import sys

from markdown_it import MarkdownIt
from mdit_py_plugins.anchors import anchors_plugin

from guide import INTRO, LEFTOVER, personalize

book, scenarios, out = sys.argv[1], sys.argv[2], sys.argv[3]


def fail(msg: str) -> None:
    sys.exit(f"render.py: {msg}")


md = MarkdownIt("commonmark").enable("table").use(anchors_plugin, min_level=2, max_level=3)


def render(chapter: str) -> str:
    tokens = md.parse(open(os.path.join(book, chapter), encoding="utf-8").read())

    # Table of contents: the ## headings, which anchors_plugin gave an id.
    toc = []
    for i, t in enumerate(tokens):
        if t.type == "heading_open" and t.tag == "h2":
            toc.append(f'<li><a href="#{t.attrGet("id")}">{md.renderInline(tokens[i + 1].content)}</a></li>')

    body = md.renderer.render(tokens, md.options, {})

    # Mermaid diagrams: the page's mermaid.js draws <pre class="mermaid">; without
    # JavaScript the diagram's source is shown instead.
    body = re.sub(
        r'<pre><code class="language-mermaid">(.*?)</code></pre>',
        lambda m: f'<pre class="mermaid">{m.group(1)}</pre>',
        body,
        flags=re.S,
    )
    # Links to other chapters (05-….md) lead nowhere here: keep their text.
    body = re.sub(r'<a href="(?!https?:|#)[^"]*">(.*?)</a>', r"\1", body, flags=re.S)

    # The paragraph explaining NN and G, which personalize() replaces.
    intros = [m for m in re.finditer(r"<p>(.*?)</p>", body, re.S)
              if "<code>NN</code>" in m.group(1) or "<code>G</code>" in m.group(1)]
    if len(intros) != 1:
        fail(f"{chapter}: expected one paragraph explaining the groupNN/G placeholders, found {len(intros)}")
    m = intros[0]
    body = body[: m.start()] + f'<p id="placeholders">{m.group(1)}</p>' + body[m.end():]
    assert INTRO.search(body)

    left = [html.unescape(x.group(0)) for x in LEFTOVER.finditer(personalize(body, "group07"))]
    if left:
        fail(f"{chapter}: placeholders that personalize() doesn't fill in: {sorted(set(left))}")
    if "```" in body:
        fail(f"{chapter}: a code fence wasn't parsed as one")

    # The table of contents goes right after the title.
    nav = f'<nav class="toc"><ul>\n{"".join(toc)}\n</ul></nav>\n'
    body = re.sub(r"(</h1>\n)", lambda m: m.group(1) + nav, body, count=1)
    return f"<article>\n{body}</article>\n"


catalog = subprocess.run(["bash", os.path.join(scenarios, "catalog.sh"), scenarios, book],
                         capture_output=True, text=True)
if catalog.returncode != 0:
    fail(f"the scenario catalog has problems:\n{catalog.stderr}")
index = {"common": None, "scenarios": {}}
for line in catalog.stdout.splitlines():
    name, _order, title, description, chapter = line.split("\t")
    stem = chapter[: -len(".md")]
    index["scenarios"][name] = {"title": title, "description": description, "chapter": stem}
    if name == "blank":
        index["common"] = stem

os.makedirs(out, exist_ok=True)
for stem in sorted({s["chapter"] for s in index["scenarios"].values()}):
    with open(os.path.join(out, stem + ".html"), "w", encoding="utf-8") as f:
        f.write(render(stem + ".md"))
with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as f:
    json.dump(index, f, ensure_ascii=False, indent=1)
print(f"rendered {len(os.listdir(out)) - 1} chapters for {len(index['scenarios'])} scenarios")
