FROM mcr.microsoft.com/devcontainers/base:2-trixie

# Stable apt cache layer — rarely-changing packages form a cached layer
# libmagic1 is for reuse: python-magic cannot detect file encodings without it.
# clang-19 and libclang-rt-19-dev carry libFuzzer and the sanitiser runtimes
# for fuzzing the Nim-generated C; llvm-19 provides llvm-symbolizer, without
# which crash reports name no functions, and llvm-ar, which Nim's clang
# profile calls by that bare name to build a static library.
# libcurl4-openssl-dev and pkgconf are the driver's libcurl headers and the
# pkg-config it is found through; the base image happens to carry them, but
# nothing pins that, so they are listed here.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential gcc fzf fd-find jq curl wget xz-utils tree libssl-dev \
       ripgrep bat shellcheck shfmt git-delta python3 sd \
       eza du-dust hyperfine tokei bubblewrap socat ccache libmagic1 strace \
       clang-19 libclang-rt-19-dev llvm-19 libcurl4-openssl-dev pkgconf \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# libpcre3 (PCRE1) — required by nimalyzer at runtime. Debian Trixie dropped
# PCRE1; fetch the Bookworm package directly (ABI-compatible with Trixie).
RUN ARCH="$(dpkg --print-architecture)" \
    && curl -sLO "http://deb.debian.org/debian/pool/main/p/pcre3/libpcre3_8.39-15_${ARCH}.deb" \
    && dpkg -i "libpcre3_8.39-15_${ARCH}.deb" \
    && rm "libpcre3_8.39-15_${ARCH}.deb"

# Debian installs fd as "fdfind" and bat as "batcat"; symlink to standard names
RUN ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && ln -sf /usr/bin/batcat /usr/local/bin/bat

# Docker named volumes inherit ownership from the mount-point at creation time.
# Pre-creating these directories ensures the vscode user owns them from the start.
RUN mkdir -p /home/vscode/.nimble \
             /home/vscode/.local/share/mise \
             /home/vscode/.local/share/mise/state \
             /home/vscode/.config/gh \
             /home/vscode/.claude \
             /home/vscode/.cache/uv \
             /home/vscode/.local/share/uv \
             /home/vscode/.cache/ccache \
             /home/vscode/.local/bin \
             /home/vscode/.local/share/claude \
             /home/vscode/.local/share/opencode \
             /home/vscode/.config/opencode \
             /home/vscode/.opencode \
             /home/vscode/.bun \
             /home/vscode/.pi \
             /home/vscode/.agents \
    && chown -R vscode:vscode /home/vscode/.nimble \
                               /home/vscode/.local \
                               /home/vscode/.config \
                               /home/vscode/.cache \
                               /home/vscode/.claude \
                               /home/vscode/.opencode \
                               /home/vscode/.bun \
                               /home/vscode/.pi \
                               /home/vscode/.agents \
    && chmod 700 /home/vscode/.claude

# Antidote (zsh plugin manager) — pinned tag for reproducibility
# Cloning a tag leaves a detached HEAD by design; silence git's advice about it.
RUN git -c advice.detachedHead=false clone --depth=1 --branch v2.3.0 https://github.com/mattmc3/antidote.git /home/vscode/.antidote \
    && chown -R vscode:vscode /home/vscode/.antidote

# Install Nim from source (only tool that requires source build)
# No default: the version comes from mise.toml through initialize.sh and
# compose, so a missing value fails the build instead of picking a stale one.
ARG NIM_VERSION
USER vscode
WORKDIR /home/vscode
RUN curl -LO "https://nim-lang.org/download/nim-${NIM_VERSION}.tar.xz" \
    && tar xf "nim-${NIM_VERSION}.tar.xz" \
    && cd "nim-${NIM_VERSION}" && sh build.sh \
    && ./bin/nim c -d:release koch && ./koch boot -d:release \
    && ./koch nimble \
    && ./bin/nim c -d:release -o:bin/testament testament/testament.nim \
    && ./bin/nim c -d:release -o:bin/nimsuggest nimsuggest/nimsuggest.nim \
    && cd .. && rm -f "nim-${NIM_VERSION}.tar.xz" \
    && ln -s ~/nim-${NIM_VERSION} ~/nim

# PATH for mise shims, Nim, nimble, locally installed binaries and the
# agents. Lifecycle hooks and `docker exec` read no shell rc file, so the
# image has to carry what shell-env.sh adds for interactive shells.
ENV PATH="/home/vscode/.local/bin:/home/vscode/.local/share/mise/shims:/home/vscode/nim/bin:/home/vscode/.nimble/bin:/home/vscode/.opencode/bin:/home/vscode/.bun/bin:${PATH}"

USER root

# CLAUDE.md points at /.nim-reference for the stdlib and compiler sources
# that scripts/api_oracle.nim's use of compiler-internal API has to be
# audited against on every Nim bump. Nothing created it until now, so the
# audit had no sources to read.
RUN ln -s /home/vscode/nim /.nim-reference

# GitHub's host keys are pinned from a committed file rather than
# ssh-keyscan at build time, which would trust whatever answered first.
# ~/.ssh is a read-only host mount, so other hosts' keys are recorded in
# container-local state instead.
# Plain COPY + chmod rather than COPY --chmod: VS Code's compose build can
# fall back to the legacy builder, which rejects --chmod without BuildKit.
COPY .devcontainer/config/github_known_hosts /etc/ssh/ssh_known_hosts
COPY .devcontainer/config/ssh_config /etc/ssh/ssh_config.d/50-jmap-client.conf
RUN chmod 644 /etc/ssh/ssh_known_hosts /etc/ssh/ssh_config.d/50-jmap-client.conf \
    && install -d -m 700 -o vscode -g vscode /home/vscode/.local/state /home/vscode/.local/state/ssh

# Host git settings, filtered by initialize.sh on the host. Git ignores an
# include whose file is missing, so the image works before the first
# initializeCommand has run.
RUN git config --system include.path /workspaces/jmap-client/.devcontainer/host.gitconfig

WORKDIR /workspaces/jmap-client
