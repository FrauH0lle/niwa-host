# Headless niwa host image: Emacs and dependencies only.  niwa and
# gptel are git clones under src/, compiled by ./update and mounted
# read-only at /src,
# so updating them needs ./update, not a rebuild.  `./update --rebuild'
# rebuilds when Emacs or the ELPA dependencies change; ./update rebuilds by
# itself when EXTRA_PACKAGES in .env changes.
FROM docker.io/library/archlinux:latest

# niwa's requirements (README): Python for the Claude MCP bridge, npm
# for its managed ACP adapter, Bubblewrap for Bash confinement, Poppler and
# ImageMagick for reading PDFs and images, diff for settling a turn's edits
# (the base image has none).  OpenSSH for git over ssh.  uv for the
# projects' Python environments.  Pandoc for converting documents.
# base-devel (gcc, make, patch, which) and
# unzip for the model's own commands, e.g. Python and npm packages that
# compile native code on install; its sudo grants niwa nothing.
RUN pacman -Syu --noconfirm --needed emacs-nox git openssh ripgrep nodejs npm \
      bash ca-certificates curl util-linux diffutils python uv bubblewrap \
      poppler imagemagick base-devel unzip pandoc-cli \
 && pacman -Scc --noconfirm

# micromamba (not in the Arch repositories) for scientific environments with
# compiled dependencies (R, GDAL, ...) that a project describes in an
# environment.yml and rebuilds on any host.  A single static binary, pinned;
# raise the default of MICROMAMBA_VERSION to update it (`latest' also works).
ARG MICROMAMBA_VERSION=2.10.0
RUN case "$(uname -m)" in x86_64) p=linux-64 ;; aarch64) p=linux-aarch64 ;; \
      *) echo "no micromamba for $(uname -m)" >&2; exit 1 ;; esac \
 && curl -fsSL "https://micro.mamba.pm/api/micromamba/$p/$MICROMAMBA_VERSION" \
    | tar -xjC /usr/local bin/micromamba

# Your uid (HOST_UID in .env), so the projects and src/ stay yours.  The
# state and tools directories and the parent of the git configuration's
# mount exist up front: the runtime would otherwise create them owned by
# root.
ARG HOST_UID=1000
RUN useradd -m -u "$HOST_UID" -s /bin/bash niwa \
 && install -d -o niwa -g niwa /home/niwa/.emacs.d /home/niwa/.config \
      /home/niwa/tools

# The GitHub App's signer: a second account that holds the App key and the
# renewed tokens (a volume at /var/lib/niwa-github), which the model's
# commands, running as niwa, cannot read.  niwa may run only its two helper
# modes as that account.  /var/lib/niwa-handoff is where it hands files to niwa.
RUN useradd -r -M -g niwa -s /usr/bin/nologin niwa-app \
 && install -d -o niwa-app -g niwa -m 0711 /var/lib/niwa-github \
 && install -d -o niwa-app -g niwa -m 0775 /var/lib/niwa-handoff \
 && echo 'niwa ALL=(niwa-app) NOPASSWD: /opt/niwa-app/signer onboarding, /opt/niwa-app/signer connector' \
      > /etc/sudoers.d/niwa-app && chmod 440 /etc/sudoers.d/niwa-app
COPY --chmod=0755 github-signer /opt/niwa-app/signer

COPY install.el /opt/install.el
RUN emacs --batch -l /opt/install.el && chown -R niwa:niwa /opt/elpa

# Modes pinned: a checkout with private modes would leave them unreadable to
# the container user.
COPY --chmod=0644 compile.el /opt/
COPY --chmod=0755 entrypoint.sh /opt/

# Further Arch packages the projects need (EXTRA_PACKAGES in .env).  The
# model cannot install system packages itself; the label tells ./update
# which list this image was built with.
ARG EXTRA_PACKAGES=
LABEL niwa-host.extra-packages="$EXTRA_PACKAGES"
RUN [ -z "$EXTRA_PACKAGES" ] \
 || { pacman -Syu --noconfirm --needed $EXTRA_PACKAGES && pacman -Scc --noconfirm; }

# The ACP adapter Claude Code needs, at the release niwa requires at minimum
# (niwa-claude-code--adapter-version), so a fresh host is ready for a browser
# sign-in at once.  In /usr/local, as ~/tools is a volume that would hide it;
# niwa's own maintenance stages newer adapters on the state volume.
ARG CLAUDE_AGENT_ACP_VERSION=0.86.0
RUN npm install -g --prefix /usr/local --no-audit --no-fund \
      "@agentclientprotocol/claude-agent-acp@$CLAUDE_AGENT_ACP_VERSION" \
 && npm cache clean --force

USER niwa
# The native Claude Code CLI; niwa keeps it updated from here.  Its
# login lives on the state volume (CLAUDE_CONFIG_DIR in compose.yaml).
RUN curl -fsSL https://claude.ai/install.sh | bash
# What the model installs outside a project (uv's Pythons and tools,
# `npm install -g', micromamba's environments) goes to the tools volume, so
# it survives the nightly recreate.  The caches go to /tmp.  A volume that
# is removed is rebuilt from the project's environment.yml or lock file.
ENV PATH=/home/niwa/tools/bin:/home/niwa/tools/npm/bin:/home/niwa/.local/bin:$PATH \
    UV_PYTHON_INSTALL_DIR=/home/niwa/tools/python \
    UV_PYTHON_BIN_DIR=/home/niwa/tools/bin \
    UV_TOOL_DIR=/home/niwa/tools/uv \
    UV_TOOL_BIN_DIR=/home/niwa/tools/bin \
    UV_CACHE_DIR=/tmp/uv-cache \
    UV_LINK_MODE=copy \
    NPM_CONFIG_PREFIX=/home/niwa/tools/npm \
    NPM_CONFIG_CACHE=/tmp/npm-cache \
    MAMBA_ROOT_PREFIX=/home/niwa/tools/mamba \
    CONDA_PKGS_DIRS=/tmp/mamba-pkgs
WORKDIR /projects
ENTRYPOINT ["/opt/entrypoint.sh"]
# The kit files this image was built from, so ./update notices changes.
ARG KIT=
LABEL niwa-host.kit="$KIT"
