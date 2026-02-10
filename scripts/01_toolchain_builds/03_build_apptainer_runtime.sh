#!/bin/bash
#
# build_apptainer.sh - Build Apptainer container runtime
#
# Usage: ./build_apptainer.sh [VERSION]
# Default version: 1.3.4
#

set -euo pipefail

# Configuration
APPTAINER_VERSION="${1:-1.3.4}"
MODULE_ROOT="/staging/modules"
SOFTWARE_DIR="${MODULE_ROOT}/software/Core/apptainer"
SRC_DIR="${MODULE_ROOT}/src"
INSTALL_PREFIX="${SOFTWARE_DIR}/${APPTAINER_VERSION}"

# Go path
export PATH=$PATH:/usr/local/go/bin
export GOPATH="/tmp/go-apptainer-${APPTAINER_VERSION}"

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

    log_info "Go version: $(go version)"
    log_success "Prerequisites check passed"
}

# Download Apptainer
download_apptainer() {
    log_info "Downloading Apptainer ${APPTAINER_VERSION}..."

    mkdir -p "$SRC_DIR"
    cd "$SRC_DIR"

    local tarball="apptainer-${APPTAINER_VERSION}.tar.gz"
    local url="https://github.com/apptainer/apptainer/releases/download/v${APPTAINER_VERSION}/${tarball}"

    if [[ -f "$tarball" ]]; then
        log_info "Tarball already exists: $tarball"
    else
        log_info "Downloading from $url"
        wget "$url" || {
            log_error "Failed to download Apptainer ${APPTAINER_VERSION}"
            exit 1
        }
    fi

    log_success "Apptainer source downloaded"
}

# Extract and build
extract_and_build() {
    log_info "Extracting Apptainer ${APPTAINER_VERSION}..."

    cd "$SRC_DIR"
    tar xzf "apptainer-${APPTAINER_VERSION}.tar.gz"
    cd "apptainer-${APPTAINER_VERSION}"

    log_info "Configuring Apptainer..."
    ./mconfig --prefix="$INSTALL_PREFIX" --with-suid

    log_info "Building Apptainer (this may take 5-10 minutes)..."
    cd builddir
    make -j$(nproc)

    log_success "Build complete"
}

# Install
install_apptainer() {
    log_info "Installing Apptainer to $INSTALL_PREFIX..."

    cd "$SRC_DIR/apptainer-${APPTAINER_VERSION}/builddir"
    make install

    log_success "Installation complete"
}

# Create module file
create_module_file() {
    log_info "Creating module file..."

    local module_dir="${MODULE_ROOT}/modulefiles/Core/containers/apptainer"
    local module_file="${module_dir}/${APPTAINER_VERSION}.lua"

    mkdir -p "$module_dir"

    cat > "$module_file" <<EOF
-- -*- lua -*-
-- Apptainer ${APPTAINER_VERSION} module file
-- Generated on $(date)

help([[
This module loads Apptainer ${APPTAINER_VERSION} container runtime.

Apptainer (formerly Singularity) is a container platform designed for HPC.
It allows unprivileged users to run containers with your own user permissions.

Version: ${APPTAINER_VERSION}

Usage:
  module load containers/apptainer/${APPTAINER_VERSION}
  apptainer --version
  apptainer pull docker://ubuntu:22.04
  apptainer shell ubuntu_22.04.sif
  apptainer exec ubuntu_22.04.sif cat /etc/os-release

Common Commands:
  apptainer build    - Build container from definition file
  apptainer pull     - Download container from registry
  apptainer exec     - Execute command in container
  apptainer shell    - Interactive shell in container
  apptainer run      - Run container's default command
]])

whatis("Name: Apptainer")
whatis("Version: ${APPTAINER_VERSION}")
whatis("Category: containers")
whatis("Description: Container runtime for HPC")
whatis("URL: https://apptainer.org/")

local version = "${APPTAINER_VERSION}"
local base = "${INSTALL_PREFIX}"

-- Update PATH
prepend_path("PATH", pathJoin(base, "bin"))
prepend_path("MANPATH", pathJoin(base, "share/man"))

-- Set Apptainer environment variables
setenv("APPTAINER_VERSION", version)
setenv("APPTAINER_CACHEDIR", "${MODULE_ROOT}/containers/.apptainer_cache")
setenv("APPTAINER_CONFDIR", pathJoin(base, "etc/apptainer"))
setenv("APPTAINER_TMPDIR", "/tmp/apptainer-" .. os.getenv("USER"))

-- Set Singularity compatibility variables (for backward compatibility)
setenv("SINGULARITY_TMPDIR", "/tmp/apptainer-" .. os.getenv("USER"))
setenv("SINGULARITY_CACHEDIR", "${MODULE_ROOT}/containers/.apptainer_cache")

-- Bind common paths by default (only /home and /tmp, as /scratch may not exist)
setenv("APPTAINER_BINDPATH", "/home,/tmp")
setenv("SINGULARITY_BINDPATH", "/home,/tmp")

-- Create tmpdir with secure permissions if it doesn't exist
local tmpdir = "/tmp/apptainer-" .. os.getenv("USER")
execute{cmd="mkdir -p " .. tmpdir .. " && chmod 700 " .. tmpdir, modeA={"load"}}

-- Display message on load
if (mode() == "load") then
   LmodMessage("Apptainer " .. version .. " container runtime loaded")
   LmodMessage("Cache directory: ${MODULE_ROOT}/containers/.apptainer_cache")
   LmodMessage("Pull containers: apptainer pull docker://ubuntu:22.04")
   LmodMessage("Run containers: apptainer shell ubuntu_22.04.sif")
end

if (mode() == "unload") then
   LmodMessage("Apptainer " .. version .. " unloaded")
end
EOF

    log_success "Module file created: $module_file"
}

# Setup cache directory
setup_cache() {
    log_info "Setting up cache directory..."

    local cache_dir="${MODULE_ROOT}/containers/.apptainer_cache"
    mkdir -p "$cache_dir"
    chmod 1777 "$cache_dir"  # Sticky bit for multi-user access

    log_success "Cache directory created: $cache_dir"
}

# Verify installation
verify_installation() {
    log_info "Verifying installation..."

    local apptainer_bin="$INSTALL_PREFIX/bin/apptainer"

    if [[ ! -x "$apptainer_bin" ]]; then
        log_error "Apptainer binary not found: $apptainer_bin"
        exit 1
    fi

    # Test apptainer
    local apptainer_version=$("$apptainer_bin" --version)
    log_info "Apptainer version: $apptainer_version"

    log_success "Installation verified"
}

# Cleanup
cleanup() {
    log_info "Cleaning up..."

    rm -rf "$GOPATH"
    log_info "Source preserved in: $SRC_DIR/apptainer-${APPTAINER_VERSION}"
}

# Main
main() {
    log_info "=========================================="
    log_info "Apptainer ${APPTAINER_VERSION} Build Script"
    log_info "=========================================="

    check_prerequisites
    download_apptainer
    extract_and_build
    install_apptainer
    create_module_file
    setup_cache
    verify_installation
    cleanup

    cat <<EOF

${GREEN}╔════════════════════════════════════════════════════════════════╗
║         APPTAINER ${APPTAINER_VERSION} BUILD COMPLETE                       ║
╚════════════════════════════════════════════════════════════════╝${NC}

Installation: ${INSTALL_PREFIX}
Module file:  ${MODULE_ROOT}/modulefiles/Core/containers/apptainer/${APPTAINER_VERSION}.lua

To use:
  ${BLUE}source /etc/profile.d/lmod.sh
  source /etc/profile.d/z10_site_modules.sh
  module load containers/apptainer/${APPTAINER_VERSION}
  apptainer --version${NC}

Test:
  ${BLUE}apptainer pull docker://hello-world
  apptainer run hello-world_latest.sif${NC}

EOF

    log_success "All done!"
}

main "$@"
