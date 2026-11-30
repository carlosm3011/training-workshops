"""The lab guide's group placeholders (#32).

The guide (the book's 08-Guia-del-Laboratorio.md) writes a group's names
with ``groupNN`` and its addresses with ``G``: ``10.53.G.10``,
``fd53::G:10``. ``personalize()`` fills them in for one group. The image
build renders the guide to HTML and runs this on it to check that no
placeholder is left (guide/render.py); the app runs it per request.
"""

import re

# The paragraph that explains NN and G; render.py gives it this id.
INTRO = re.compile(r'<p id="placeholders">.*?</p>', re.S)
# Anything a group's copy must not contain.
LEFTOVER = re.compile(r"groupNN|\bNN\b|10\.53\.G\b|fd53::G\b|<code>G</code>")


def personalize(html: str, group: str) -> str:
    g = int(group[len("group"):])
    intro = (
        f'<p id="placeholders">Esta copia de la guía ya tiene los nombres y las direcciones '
        f"de <strong>{group}</strong>: la zona es <code>{group}.lab.</code> y el primer nodo "
        f"es <code>10.53.{g}.10</code>. En el libro, esos lugares tienen un número de grupo "
        f"genérico.</p>"
    )
    html = html.replace("groupNN", group).replace("10.53.G.", f"10.53.{g}.").replace("fd53::G:", f"fd53::{g}:")
    return INTRO.sub(lambda _: intro, html, count=1)
