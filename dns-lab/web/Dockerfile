# The lab web page (see README.md). Runs with the host's Docker socket
# mounted, so it can manage the lab's containers and run nsupdate in the
# master with docker exec; it is not attached to the dns-lab network.
# It also runs the scenario scripts (#57, #58), so it has the Docker CLI,
# and reads lab.'s zone from backups (#70), so it has BIND's zone tools.

# The lab guides (#32, #56), rendered from the book's chapters: the common
# one and each scenario's. `just build` passes the book's directory and
# dns-lab/scenarios as the build contexts "book" and "scenarios"; the
# scenario catalog is checked here, so a bad one fails the build.
FROM python:3.12-slim AS guide
RUN pip install --no-cache-dir markdown-it-py==4.2.0 mdit-py-plugins==0.6.1
WORKDIR /build
COPY app/guide.py guide/render.py ./
COPY --from=book *.md ./book/
COPY --from=scenarios . ./scenarios/
RUN python render.py book scenarios guides

FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1

# The Docker CLI, for the scenario scripts; it talks to the host's socket.
# named-compilezone (bind9-utils), for lab.txt in a group's backup download.
RUN apt-get update && apt-get install -y --no-install-recommends docker-cli bind9-utils \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app ./app
COPY --from=guide /build/guides ./guides
# The scenario scripts the page runs to switch scenarios and reset groups
# (#57, #58), with the book's chapters where they are in the repository,
# since the scripts check the catalog against them.
COPY --from=scenarios . ./lab/dns-lab/scenarios/
COPY --from=book *.md ./lab/dns-dnssec-for-operators/

# xterm.js for the terminals (#9), served from the image rather than a CDN
# so students' browsers only need to reach the lab. Pinned by checksum.
ADD --checksum=sha256:1f991ac3b4b283ebf96e60ae23a00a52765dd3a2e46fa6fdda9f1aab032f7495 \
    https://cdn.jsdelivr.net/npm/@xterm/xterm@5.5.0/lib/xterm.js app/static/vendor/xterm.js
ADD --checksum=sha256:ba8e6985669488981ccf40c0cefe3aba80722cb6c92de7ad628b0bd717faf2b6 \
    https://cdn.jsdelivr.net/npm/@xterm/xterm@5.5.0/css/xterm.css app/static/vendor/xterm.css
ADD --checksum=sha256:bdaefa370b1bfc42ee88d46fe6072400902a4d4b2d45cd93438dda9b23c97089 \
    https://cdn.jsdelivr.net/npm/@xterm/addon-fit@0.10.0/lib/addon-fit.js app/static/vendor/addon-fit.js
# mermaid draws the guide's diagram in the browser.
ADD --checksum=sha256:a43bc1afd446f9c4cc66ac5dd45d02e8d65e26fc5344ec0ef787f88d6ddb6f9e \
    https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js app/static/vendor/mermaid.min.js
RUN chmod 644 app/static/vendor/*

EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--forwarded-allow-ips", "*"]
