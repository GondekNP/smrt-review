# bookworm, not bullseye: bullseye's LTS ended in August 2026 and its security packages now 404.
FROM ghcr.io/prefix-dev/pixi:0.66.0-bookworm-slim@sha256:c7c3e414be3dec7df21b7cecdc662ea1974eea5879768c982d11b7beae132b13

ARG USERNAME=vscode
ARG USER_UID=1000
ARG USER_GID=1000
ARG OPENCODE_VERSION=1.18.28

RUN groupadd --gid $USER_GID $USERNAME \
    && useradd --uid $USER_UID --gid $USER_GID -m -s /bin/bash $USERNAME \
    && mkdir -p /home/$USERNAME/.vscode-server /home/$USERNAME/.pixi-env \
    && chown -R $USERNAME:$USERNAME /home/$USERNAME

# Only what has to exist at build time: the OpenCode installer needs curl and unzip, and the
# smrt-* scripts need jq. git, gh and the usual utilities come from devcontainer features.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl unzip jq \
    && rm -rf /var/lib/apt/lists/*

# OpenCode installs per user, into ~/.opencode/bin, so this runs after USER.
COPY .devcontainer/scripts/on_build/install_opencode.sh /tmp/install_opencode.sh
USER $USERNAME
RUN bash /tmp/install_opencode.sh "$OPENCODE_VERSION" \
    && mkdir -p /home/$USERNAME/.config/gh /home/$USERNAME/.config/smrt-review/tokens /home/$USERNAME/.config/smrt-review/secrets /home/$USERNAME/.claude
ENV PATH=/home/$USERNAME/.opencode/bin:/home/$USERNAME/.local/bin:$PATH

WORKDIR /workspaces/smrt-review
CMD ["bash"]
