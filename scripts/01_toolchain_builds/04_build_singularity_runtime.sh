#!/bin/bash
#
# build_singularity.sh - Build Singularity CE (Community Edition)
#
# Usage: ./build_singularity.sh [VERSION]
# Default version: 4.1.5
#

set -euo pipefail

# Configuration
SINGULARITY_VERSION="${1:-4.1.5}"
MODULE_ROOT="/staging/modules"
SOFTWARE_DIR="${MODULE_ROOT}/software/Core/singularity"
SRC_DIR="${MODULE_ROOT}/src"
INSTALL_PREFIX="${SOFTWARE_DIR}/${SINGULARITY_VERSION}"

# Go path
export PATH=$PATH:/usr/local/go/bin
export GOPATH="/tmp/go-singularity-${SINGULARITY_VERSION}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() {
    echo -e "${BLUE}[INFO]${NC} $*"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $*"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*"
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi
    if ! command -v go &> /dev/null; then
        log_error "Go not found. Install Go first."
        exit 1
    fi
    mkdir -p "$SRC_DIR" "$SOFTWARE_DIR"
    log_info "Go version: $(go version)"
    log_success "Prerequisites check passed"
}

# Ensure INSTALL_PREFIX is not on a nosuid mount (common on NFS)
check_mount_suid() {
    if command -v findmnt >/dev/null 2>&1; then
        local target parent opts
        parent="$(dirname "$INSTALL_PREFIX")"
        target="$(readlink -f "$parent" || echo "$parent")"
        opts="$(findmnt -no OPTIONS "$target" || true)"
        if echo "$opts" | grep -q "nosuid"; then
            log_error "INSTALL_PREFIX is on a nosuid mount ($opts). Use a local filesystem (e.g., /usr/local)."
            exit 1
        fi
    fi
}

# Download Singularity
download_singularity() {
    log_info "Downloading Singularity CE ${SINGULARITY_VERSION}..."
    cd "$SRC_DIR"
    local tarball="singularity-ce-${SINGULARITY_VERSION}.tar.gz"
    local url="https://github.com/sylabs/singularity/releases/download/v${SINGULARITY_VERSION}/${tarball}"
    if [[ -f "$tarball" ]]; then
        log_info "Tarball already exists: $tarball"
    else
        log_info "Downloading from $url"
        wget -q "$url" || { log_error "Failed to download Singularity ${SINGULARITY_VERSION}"; exit 1; }
    fi
    log_success "Singularity source downloaded"
}

# Extract and build
extract_and_build() {
    log_info "Extracting Singularity CE ${SINGULARITY_VERSION}..."
    cd "$SRC_DIR"
    rm -rf "singularity-ce-${SINGULARITY_VERSION}"
    tar xzf "singularity-ce-${SINGULARITY_VERSION}.tar.gz"
    cd "singularity-ce-${SINGULARITY_VERSION}"
    log_info "Configuring Singularity..."
    ./mconfig --prefix="$INSTALL_PREFIX"
    log_info "Building Singularity..."
    cd builddir
    make -j"$(nproc)"
    log_success "Build complete"
}

# Install
install_singularity() {
    log_info "Installing Singularity to $INSTALL_PREFIX..."
    cd "$SRC_DIR/singularity-ce-${SINGULARITY_VERSION}/builddir"
    make install
    log_success "Installation complete"
}

# Optimize singularity.conf for setuid operation
optimize_singularity_conf() {
    log_info "Optimizing singularity.conf for setuid mode..."
    local conf_file="$INSTALL_PREFIX/etc/singularity/singularity.conf"
    if [[ ! -f "$conf_file" ]]; then
        log_error "Configuration file not found: $conf_file"
        return 1
    fi
    cp "$conf_file" "${conf_file}.backup"
    # Ensure setuid mode is enabled and fakeroot disabled (optional)
    sed -i 's/^# *allow setuid = .*/allow setuid = yes/' "$conf_file"
    sed -i 's/^allow setuid = .*/allow setuid = yes/' "$conf_file"
    if grep -q "^allow fakeroot" "$conf_file"; then
        sed -i 's/^allow fakeroot = .*/allow fakeroot = no/' "$conf_file"
    fi
    log_success "singularity.conf optimized"
}

# Create module file
create_module_file() {
    log_info "Creating module file..."
    local module_dir="${MODULE_ROOT}/modulefiles/Core/containers/singularity"
    local module_file="${module_dir}/${SINGULARITY_VERSION}.lua"
    mkdir -p "$module_dir"

    cat > "$module_file" <<'EOF'
-- -*- lua -*-
-- Singularity CE module (Lmod)
-- This module prefers /scratch/$USER for cache/tmp; falls back to $HOME

help([[
Loads Singularity CE container runtime.

Usage:
  module load containers/singularity/<version>
  singularity --version
]])

whatis("Name: Singularity CE")
whatis("Category: containers")
whatis("Description: Container runtime for HPC (Community Edition)")
whatis("URL: https://sylabs.io/singularity/")

local base = "$(INSTALL_PREFIX)"
prepend_path("PATH", pathJoin(base, "bin"))
prepend_path("MANPATH", pathJoin(base, "share/man"))

-- Version envs
setenv("SINGULARITY_VERSION", "$(SINGULARITY_VERSION)")
setenv("SINGULARITY_CONFDIR", pathJoin(base, "etc/singularity"))

-- Prefer /scratch/$USER if it exists; else use $HOME
local user   = os.getenv("USER") or ""
local home   = os.getenv("HOME") or ""
local scratch= pathJoin("/scratch", user)
local root   = home
if (isDir and isDir(scratch)) then
  root = scratch
end

local cache  = pathJoin(root, ".singularity/cache")
local tmpdir = pathJoin(root, ".singularity/tmp")

setenv("SINGULARITY_CACHEDIR", cache)
setenv("SINGULARITY_TMPDIR",  tmpdir)

-- Do NOT set a global bindpath; bind only what each job needs.
-- Create per-user cache/tmp on load (0700)
execute{cmd="mkdir -p " .. cache .. " " .. tmpdir .. " && chmod 700 " .. cache .. " " .. tmpdir, modeA={"load"}}

if (mode() == "load") then
   LmodMessage("Singularity CE $(SINGULARITY_VERSION) loaded from " .. base)
   LmodMessage("Cache: " .. cache .. "  Tmp: " .. tmpdir)
end
if (mode() == "unload") then
   LmodMessage("Singularity CE $(SINGULARITY_VERSION) unloaded")
end
EOF

    # Substitute variables inside the here-doc
    sed -i "s|\$(INSTALL_PREFIX)|${INSTALL_PREFIX}|g" "$module_file"
    sed -i "s|\$(SINGULARITY_VERSION)|${SINGULARITY_VERSION}|g" "$module_file"

    log_success "Module file created: $module_file"
}

# Verify installation
verify_installation() {
    log_info "Verifying installation..."
    local singularity_bin="$INSTALL_PREFIX/bin/singularity"
    if [[ ! -x "$singularity_bin" ]]; then
        log_error "Singularity binary not found: $singularity_bin"
        exit 1
    fi
    log_info "Singularity version: $("$singularity_bin" --version)"

    local starter_suid="$INSTALL_PREFIX/libexec/singularity/bin/starter-suid"
    if [[ ! -u "$starter_suid" ]]; then
        log_error "starter-suid missing setuid bit: $starter_suid"
        exit 1
    fi
    log_info "starter-suid setuid bit: OK"

    log_info "Testing container execution..."
    if "$singularity_bin" exec docker://alpine:latest echo "Container execution: OK" 2>&1 | grep -q "Container execution: OK"; then
        log_success "Container execution test: PASSED"
    else
        log_info "Container execution test: WARNING - Run manually: singularity exec docker://alpine:latest echo 'test'"
    fi
    log_success "Installation verified"
}

# Cleanup
cleanup() {
    log_info "Cleaning up..."
    rm -rf "$GOPATH"
    log_info "Source preserved in: $SRC_DIR/singularity-ce-${SINGULARITY_VERSION}"
}

# Main
main() {
    log_info "=========================================="
    log_info "Singularity CE ${SINGULARITY_VERSION} Build Script"
    log_info "=========================================="

    check_prerequisites
    check_mount_suid
    download_singularity
    extract_and_build
    install_singularity
    optimize_singularity_conf
    create_module_file
    verify_installation
    cleanup

    cat <<EOF2

${GREEN}╔════════════════════════════════════════════════════════════════╗
║      SINGULARITY CE ${SINGULARITY_VERSION} BUILD COMPLETE                   ║
╚════════════════════════════════════════════════════════════════╝${NC}

Installation: ${INSTALL_PREFIX}
Module file:  ${MODULE_ROOT}/modulefiles/Core/containers/singularity/${SINGULARITY_VERSION}.lua
Configuration: ${INSTALL_PREFIX}/etc/singularity/singularity.conf

${GREEN}✓ Setuid mode enabled
✓ Local FS install (avoids NFS nosuid)
✓ Per-user cache/tmp at /scratch/\$USER (if exists) or \$HOME${NC}

To use:
  ${BLUE}source /etc/profile.d/lmod.sh
  module load containers/singularity/${SINGULARITY_VERSION}
  singularity --version${NC}

Test:
  ${BLUE}singularity pull docker://hello-world
  singularity run hello-world_latest.sif${NC}

Test GPU access:
  ${BLUE}singularity shell --nv your_pytorch_container.sif
  # Inside container: nvidia-smi${NC}

EOF2
    log_success "All done!"
}

main "$@"
