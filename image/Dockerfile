# The standalone smrt-review image: reviews a PR from a fresh clone, with read-only lenses that
# never run the PR's code. No VS Code, no dev container, no mounts. Driven from the host by
# scripts/host/review.sh; see PLAN.md, "Two ways to run". Build from the repo root:
#   docker build -t smrt-review -f image/Dockerfile .
FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e

# ripgrep: OpenCode's grep and glob tools need it, and without a system one OpenCode downloads
# its own into the data folder, which is on the noexec tmpfs here, so it can't run.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl unzip jq git gh ripgrep \
    && rm -rf /var/lib/apt/lists/*

# Everything smrt-review ships lives under /opt/smrt, owned by root and read-only at run time.
# Only /work, a tmpfs, is writable: HOME, the clone, OpenCode's data and the results.
RUN useradd --uid 10001 --user-group --no-create-home --home-dir /work/home smrt
COPY scripts/install_opencode.sh scripts/opencode.version /opt/smrt/opencode-install/
RUN HOME=/opt/smrt bash /opt/smrt/opencode-install/install_opencode.sh

COPY bin /opt/smrt/review/bin
COPY lib /opt/smrt/review/lib
COPY agents /opt/smrt/review/agents
COPY prompts /opt/smrt/review/prompts
COPY manifests /opt/smrt/review/manifests
COPY scripts/install.sh scripts/build_agents.sh /opt/smrt/review/scripts/
COPY vendor/claude-plugins-official/plugins/pr-review-toolkit/agents \
     /opt/smrt/review/vendor/claude-plugins-official/plugins/pr-review-toolkit/agents
COPY image/entrypoint.sh /opt/smrt/entrypoint.sh
# OpenCode writes into its config folder on start (a .gitignore, its plugin package), so run it
# once here, and the entrypoint copies the result into the tmpfs.
RUN HOME=/opt/smrt XDG_CONFIG_HOME=/opt/smrt/config /opt/smrt/review/scripts/install.sh --read-only \
    && cd /tmp && HOME=/opt/smrt XDG_CONFIG_HOME=/opt/smrt/config /opt/smrt/.opencode/bin/opencode \
         debug agent review-maintainability > /dev/null \
    && rm -rf /opt/smrt/.local/share/opencode /opt/smrt/.cache \
    && chmod -R a+rX /opt/smrt                       # build files are 600 (mktemp); smrt reads them

ENV PATH=/opt/smrt/.local/bin:/opt/smrt/.opencode/bin:$PATH \
    XDG_CONFIG_HOME=/work/home/.config \
    HOME=/work/home XDG_DATA_HOME=/work/home/.local/share XDG_CACHE_HOME=/work/home/.cache \
    XDG_STATE_HOME=/work/home/.local/state TMPDIR=/work/tmp
USER smrt
WORKDIR /work
ENTRYPOINT ["/opt/smrt/entrypoint.sh"]
