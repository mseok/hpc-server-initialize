#!/bin/bash
#
# build_gcc.sh - Build GCC compiler from source
#
# Usage: ./build_gcc.sh VERSION
# Example: ./build_gcc.sh 12.2.0
#

set -euo pipefail

# Configuration
GCC_VERSION="${1:-}"
MODULE_ROOT="/staging/modules"
SOFTWARE_DIR="${MODULE_ROOT}/software/Core/gcc"
SRC_DIR="${MODULE_ROOT}/src"
BUILD_DIR="/tmp/gcc-build-${GCC_VERSION}"
INSTALL_PREFIX="${SOFTWARE_DIR}/${GCC_VERSION}"

# Number of parallel jobs (use all available cores)
JOBS=20

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $*"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $*"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $*"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*"
}

# Usage
usage() {
    cat <<EOF
Usage: $0 VERSION

Build GCC compiler from source and install to module system.

Arguments:
  VERSION    GCC version to build (e.g., 12.2.0, 10.2.0, 8.2.0)

Environment Variables:
  JOBS       Number of parallel build jobs (default: all cores)

Example:
  $0 12.2.0

Installed to: ${SOFTWARE_DIR}/VERSION/
Module file: ${MODULE_ROOT}/modulefiles/Core/compilers/gcc/VERSION.lua

EOF
    exit 1
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."

    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi

    if [[ -z "$GCC_VERSION" ]]; then
        log_error "GCC version not specified"
        usage
    fi

    # Check required commands
    for cmd in wget tar make gcc g++; do
        if ! command -v $cmd &> /dev/null; then
            log_error "Required command '$cmd' not found"
            exit 1
        fi
    done

    log_success "Prerequisites check passed"
}

# Download GCC source
download_gcc() {
    log_info "Downloading GCC ${GCC_VERSION}..."

    mkdir -p "$SRC_DIR"
    cd "$SRC_DIR"

    local tarball="gcc-${GCC_VERSION}.tar.gz"
    local url="https://ftp.gnu.org/gnu/gcc/gcc-${GCC_VERSION}/${tarball}"

    if [[ -f "$tarball" ]]; then
        log_warning "Tarball already exists: $tarball"
    else
        log_info "Downloading from $url"
        wget -c "$url" || {
            log_error "Failed to download GCC ${GCC_VERSION}"
            log_error "Check if version exists at https://ftp.gnu.org/gnu/gcc/"
            exit 1
        }
    fi

    log_success "GCC source downloaded"
}

# Extract source
extract_gcc() {
    log_info "Extracting GCC ${GCC_VERSION}..."

    cd "$SRC_DIR"
    local tarball="gcc-${GCC_VERSION}.tar.gz"

    if [[ -d "gcc-${GCC_VERSION}" ]]; then
        log_warning "Source directory already exists, removing..."
        rm -rf "gcc-${GCC_VERSION}"
    fi

    tar xzf "$tarball"
    log_success "Source extracted"
}

# Download prerequisites
download_prerequisites() {
    log_info "Downloading GCC prerequisites (GMP, MPFR, MPC, ISL)..."

    cd "$SRC_DIR/gcc-${GCC_VERSION}"

    # GCC provides a script to download prerequisites
    ./contrib/download_prerequisites

    log_success "Prerequisites downloaded"
}

# Configure GCC
configure_gcc() {
    log_info "Configuring GCC ${GCC_VERSION}..."

    # Clean build directory
    rm -rf "$BUILD_DIR"
    mkdir -p "$BUILD_DIR"
    cd "$BUILD_DIR"

    log_info "Build directory: $BUILD_DIR"
    log_info "Install prefix: $INSTALL_PREFIX"
    log_info "Parallel jobs: $JOBS"

    # Configure options
    local configure_opts=(
        --prefix="$INSTALL_PREFIX"
        --enable-languages=c,c++,fortran
        --disable-multilib
        --enable-threads=posix
        --enable-checking=release
        --with-system-zlib
        --enable-__cxa_atexit
        --disable-libunwind-exceptions
        --enable-gnu-unique-object
        --enable-linker-build-id
        --with-linker-hash-style=gnu
        --enable-plugin
        --enable-initfini-array
        --disable-libgcj
        --enable-gnu-indirect-function
        --program-suffix=-${GCC_VERSION}
    )

    log_info "Running configure with options:"
    for opt in "${configure_opts[@]}"; do
        echo "  $opt"
    done

    "$SRC_DIR/gcc-${GCC_VERSION}/configure" "${configure_opts[@]}"

    log_success "Configuration complete"
}

# Build GCC
build_gcc() {
    log_info "Building GCC ${GCC_VERSION} with $JOBS parallel jobs..."
    log_warning "This may take 30-60 minutes depending on your system..."

    cd "$BUILD_DIR"

    local start_time=$(date +%s)

    make -j"$JOBS"

    local end_time=$(date +%s)
    local duration=$((end_time - start_time))
    local minutes=$((duration / 60))
    local seconds=$((duration % 60))

    log_success "Build complete in ${minutes}m ${seconds}s"
}

# Install GCC
install_gcc() {
    log_info "Installing GCC ${GCC_VERSION} to $INSTALL_PREFIX..."

    cd "$BUILD_DIR"

    mkdir -p "$INSTALL_PREFIX"
    make install

    log_success "Installation complete"
}

# Create symlinks without version suffix
create_symlinks() {
    log_info "Creating version-less symlinks..."

    cd "$INSTALL_PREFIX/bin"

    # Create symlinks: gcc -> gcc-12.2.0, etc.
    for prog in gcc g++ gfortran cpp gcov gcov-tool; do
        if [[ -f "${prog}-${GCC_VERSION}" ]]; then
            ln -sf "${prog}-${GCC_VERSION}" "${prog}"
            log_info "  ${prog} -> ${prog}-${GCC_VERSION}"
        fi
    done

    log_success "Symlinks created"
}

# Verify installation
verify_installation() {
    log_info "Verifying installation..."

    local gcc_bin="$INSTALL_PREFIX/bin/gcc"

    if [[ ! -x "$gcc_bin" ]]; then
        log_error "GCC binary not found or not executable: $gcc_bin"
        exit 1
    fi

    # Test gcc
    local gcc_version=$("$gcc_bin" --version | head -1)
    log_info "GCC version: $gcc_version"

    # Test basic compilation
    local test_file="/tmp/test_gcc_${GCC_VERSION}.c"
    cat > "$test_file" <<'EOF'
#include <stdio.h>
int main() {
    printf("GCC test successful\n");
    return 0;
}
EOF

    if "$gcc_bin" "$test_file" -o "/tmp/test_gcc_${GCC_VERSION}" && \
       /tmp/test_gcc_${GCC_VERSION} &>/dev/null; then
        log_success "GCC compilation test passed"
        rm -f "$test_file" "/tmp/test_gcc_${GCC_VERSION}"
    else
        log_error "GCC compilation test failed"
        exit 1
    fi

    log_success "Installation verified"
}

# Create module file
create_module_file() {
    log_info "Creating module file..."

    local module_dir="${MODULE_ROOT}/modulefiles/Core/compilers/gcc"
    local module_file="${module_dir}/${GCC_VERSION}.lua"

    mkdir -p "$module_dir"

    # Determine CUDA compatibility
    local cuda_compat="Unknown"
    local major_version=$(echo "$GCC_VERSION" | cut -d. -f1)
    case $major_version in
        8)  cuda_compat="CUDA 10.x, 11.0-11.1" ;;
        9)  cuda_compat="CUDA 11.0-11.4" ;;
        10) cuda_compat="CUDA 11.0-11.5" ;;
        11) cuda_compat="CUDA 11.0-11.7" ;;
        12) cuda_compat="CUDA 11.6-12.2" ;;
        13) cuda_compat="CUDA 12.0-12.6" ;;
    esac

    cat > "$module_file" <<EOF
-- -*- lua -*-
-- GCC ${GCC_VERSION} module file
-- Generated on $(date)

help([[
This module loads the GCC ${GCC_VERSION} compiler suite.

GCC (GNU Compiler Collection) includes compilers for C, C++, and Fortran.
Built from source specifically for HPC workloads.

Version: ${GCC_VERSION}
Compatibility: ${cuda_compat}

Usage:
  module load compilers/gcc/${GCC_VERSION}
  gcc --version
  g++ --version
  gfortran --version

After loading this module, compiler-dependent software will become available.
]])

whatis("Name: GCC")
whatis("Version: ${GCC_VERSION}")
whatis("Category: compiler")
whatis("Description: GNU Compiler Collection")
whatis("URL: https://gcc.gnu.org/")
whatis("CUDA Compatibility: ${cuda_compat}")

local version = "${GCC_VERSION}"
local base = "${INSTALL_PREFIX}"

-- Set compiler family (only one compiler can be loaded at a time)
family("compiler")

-- Update PATH and library paths
prepend_path("PATH", pathJoin(base, "bin"))
prepend_path("MANPATH", pathJoin(base, "share/man"))
prepend_path("INFOPATH", pathJoin(base, "share/info"))
prepend_path("LD_LIBRARY_PATH", pathJoin(base, "lib64"))
prepend_path("LD_LIBRARY_PATH", pathJoin(base, "lib"))
prepend_path("LIBRARY_PATH", pathJoin(base, "lib64"))
prepend_path("LIBRARY_PATH", pathJoin(base, "lib"))
prepend_path("CPATH", pathJoin(base, "include"))

-- Set standard compiler environment variables
setenv("CC", pathJoin(base, "bin/gcc"))
setenv("CXX", pathJoin(base, "bin/g++"))
setenv("FC", pathJoin(base, "bin/gfortran"))
setenv("F77", pathJoin(base, "bin/gfortran"))
setenv("F90", pathJoin(base, "bin/gfortran"))

-- Set GCC-specific variables
setenv("GCC_VERSION", version)
setenv("GCCROOT", base)

-- Extend MODULEPATH to include compiler-dependent modules
local site_root = os.getenv("SITE_MODULES_ROOT") or "${MODULE_ROOT}"
local mdir = pathJoin(site_root, "modulefiles/Compiler/gcc", version)
prepend_path("MODULEPATH", mdir)

-- Display message on load
if (mode() == "load") then
   LmodMessage("GCC " .. version .. " compiler suite loaded")
   LmodMessage("Compilers: gcc, g++, gfortran")
   LmodMessage("Compiler-dependent modules (MPI, HDF5, etc.) are now available")
   LmodMessage("Compatible with: ${cuda_compat}")
end

if (mode() == "unload") then
   LmodMessage("GCC " .. version .. " compiler unloaded")
end
EOF

    log_success "Module file created: $module_file"
}

# Create compiler-dependent module directory
create_compiler_module_dir() {
    log_info "Creating compiler-dependent module directory..."

    local compiler_dir="${MODULE_ROOT}/modulefiles/Compiler/gcc/${GCC_VERSION}"
    mkdir -p "$compiler_dir"

    # Create README
    cat > "$compiler_dir/README.md" <<EOF
# GCC ${GCC_VERSION} Compiler-Dependent Modules

This directory contains modules for software built with GCC ${GCC_VERSION}.

Examples:
- OpenMPI compiled with GCC ${GCC_VERSION}
- MPICH compiled with GCC ${GCC_VERSION}
- HDF5 (serial) compiled with GCC ${GCC_VERSION}
- Other libraries requiring specific compiler versions

These modules will only be visible when \`compilers/gcc/${GCC_VERSION}\` is loaded.
EOF

    log_success "Compiler-dependent module directory created"
}

# Cleanup
cleanup() {
    log_info "Cleaning up build directory..."

    if [[ -d "$BUILD_DIR" ]]; then
        rm -rf "$BUILD_DIR"
        log_success "Build directory removed"
    fi

    log_info "Source files preserved in: $SRC_DIR/gcc-${GCC_VERSION}"
}

# Display summary
display_summary() {
    cat <<EOF

${GREEN}╔════════════════════════════════════════════════════════════════╗
║                   GCC ${GCC_VERSION} BUILD COMPLETE                    ║
╚════════════════════════════════════════════════════════════════╝${NC}

Installation Details:
  Installation path:  ${INSTALL_PREFIX}
  Module file:        ${MODULE_ROOT}/modulefiles/Core/compilers/gcc/${GCC_VERSION}.lua
  Compiler-deps dir:  ${MODULE_ROOT}/modulefiles/Compiler/gcc/${GCC_VERSION}/

To use this GCC version:
  ${BLUE}source /etc/profile.d/lmod.sh
  source /etc/profile.d/z10_site_modules.sh
  module load compilers/gcc/${GCC_VERSION}
  gcc --version${NC}

To build software with this compiler:
  ${BLUE}module load compilers/gcc/${GCC_VERSION}
  ./configure --prefix=/path/to/install
  make -j${JOBS}
  make install${NC}

Next steps:
  1. Test the module: module load compilers/gcc/${GCC_VERSION}
  2. Build MPI libraries (OpenMPI, MPICH) with this compiler
  3. Install compiler-dependent scientific libraries

EOF
}

# Main execution
main() {
    log_info "=========================================="
    log_info "GCC ${GCC_VERSION} Build Script"
    log_info "=========================================="

    check_prerequisites
    download_gcc
    extract_gcc
    download_prerequisites
    configure_gcc
    build_gcc
    install_gcc
    create_symlinks
    verify_installation
    create_module_file
    create_compiler_module_dir
    cleanup
    display_summary

    log_success "All done!"
}

# Run main
main "$@"
