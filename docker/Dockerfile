FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    bc bison build-essential ca-certificates ccache cpio curl device-tree-compiler \
    diffutils findutils flex git kmod libelf-dev libssl-dev lz4 ncurses-dev patch perl \
    python3 rsync tar unzip xz-utils zip zstd \
    && rm -rf /var/lib/apt/lists/*

# Install Neutron Clang toolchain & AOSP libufdt (mkdtboimg.py)
ARG CLANG_RELEASE=06092026
ARG CLANG_URL=https://github.com/Neutron-Toolchains/clang-build-catalogue/releases/download/${CLANG_RELEASE}/neutron-clang-${CLANG_RELEASE}.tar.zst
ARG LIBUFDT_URL=https://android.googlesource.com/platform/system/libufdt/+archive/refs/heads/main/utils/src.tar.gz

RUN mkdir -p /opt/clang /opt/tools/libufdt \
    && curl -fsSL "${CLANG_URL}" -o /tmp/clang.tar.zst \
    && tar --zstd -xf /tmp/clang.tar.zst -C /opt/clang \
    && rm -f /tmp/clang.tar.zst \
    && curl -fsSL "${LIBUFDT_URL}" | tar -xz -C /opt/tools/libufdt \
    && chmod +x /opt/tools/libufdt/*.py

ENV PATH="/opt/clang/bin:/opt/tools/libufdt:${PATH}"
WORKDIR /workspace
