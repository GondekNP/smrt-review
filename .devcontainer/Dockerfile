# bookworm, not bullseye: bullseye's LTS ended in August 2026 and its security packages now 404.
FROM ghcr.io/prefix-dev/pixi:0.66.0-bookworm-slim@sha256:c7c3e414be3dec7df21b7cecdc662ea1974eea5879768c982d11b7beae132b13

ARG USERNAME=vscode
ARG USER_UID=1000
ARG USER_GID=1000

RUN groupadd --gid $USER_GID $USERNAME \
    && useradd --uid $USER_UID --gid $USER_GID -m -s /bin/bash $USERNAME \
    && mkdir -p /home/$USERNAME/.vscode-server /home/$USERNAME/.pixi-env \
    && chown -R $USERNAME:$USERNAME /home/$USERNAME

# Only what has to exist at build time: the OpenCode installer needs curl and unzip, and the
# smrt-* scripts need jq. git, gh and the usual utilities come from devcontainer features.
# pytest, for the playground (scripts/playground.sh): its tests are plain Python, so the lenses
# and smrt-nvim can run them with nothing else installed.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl unzip jq python3-pytest \
    && rm -rf /var/lib/apt/lists/*

# OpenCode installs per user, into ~/.opencode/bin, so this runs after USER. The version is
# pinned in scripts/opencode.version, shared with the standalone image.
COPY scripts/install_opencode.sh scripts/opencode.version /tmp/opencode/
USER $USERNAME
RUN bash /tmp/opencode/install_opencode.sh \
    && mkdir -p /home/$USERNAME/.config/gh /home/$USERNAME/.config/smrt-review/tokens /home/$USERNAME/.config/smrt-review/secrets /home/$USERNAME/.claude
ENV PATH=/home/$USERNAME/.opencode/bin:/home/$USERNAME/.local/bin:$PATH

WORKDIR /workspaces/smrt-review
CMD ["bash"]
