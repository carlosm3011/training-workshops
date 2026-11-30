"""Render the lab guide to HTML at image build time (#32).

    python render.py GUIDE.md OUT.html

The source is the book chapter (dns-dnssec-for-operators/08-Guia-del-
Laboratorio.md), so the page and the book never disagree. It's parsed as
CommonMark plus tables, like Pandoc reads it for the book (code blocks
indented 3 spaces inside a numbered list stay in the list). The output is
an HTML fragment with the groupNN/G placeholders still in it: the guide
in an <article>, with a table of contents (<nav>) after the title. The
app fills in a group with guide.personalize(). The build fails if the chapter changed in a way the
page can't handle: no placeholder paragraph, or a placeholder that
personalize() doesn't fill in.
"""

import html
import re
import sys

from markdown_it import MarkdownIt
from mdit_py_plugins.anchors import anchors_plugin

from guide import INTRO, LEFTOVER, personalize

src, out = sys.argv[1], sys.argv[2]


def fail(msg: str) -> None:
    sys.exit(f"render.py: {msg}")


md = MarkdownIt("commonmark").enable("table").use(anchors_plugin, min_level=2, max_level=3)
tokens = md.parse(open(src, encoding="utf-8").read())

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
intros = [m for m in re.finditer(r"<p>(.*?)</p>", body, re.S) if "<code>NN</code>" in m.group(1)]
if len(intros) != 1:
    fail(f"expected one paragraph explaining NN and G, found {len(intros)}")
m = intros[0]
body = body[: m.start()] + f'<p id="placeholders">{m.group(1)}</p>' + body[m.end():]
assert INTRO.search(body)

left = [html.unescape(x.group(0)) for x in LEFTOVER.finditer(personalize(body, "group07"))]
if left:
    fail(f"placeholders that personalize() doesn't fill in: {sorted(set(left))}")
if "```" in body:
    fail("a code fence wasn't parsed as one")

# The table of contents goes right after the title.
nav = f'<nav class="toc"><ul>\n{"".join(toc)}\n</ul></nav>\n'
body = re.sub(r"(</h1>\n)", lambda m: m.group(1) + nav, body, count=1)
with open(out, "w", encoding="utf-8") as f:
    f.write(f"<article>\n{body}</article>\n")
