#!/bin/bash
#
# build_all_gcc_versions.sh - Build multiple GCC versions
#
# Builds GCC 12.2.0, 10.2.0, and 8.2.0 sequentially
#

set -euo pipefail

# GCC versions to build
GCC_VERSIONS=("12.2.0" "10.2.0" "8.2.0")

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_SCRIPT="${SCRIPT_DIR}/build_gcc.sh"

# Check if build script exists
if [[ ! -x "$BUILD_SCRIPT" ]]; then
    echo -e "${YELLOW}[WARNING]${NC} Build script not found or not executable: $BUILD_SCRIPT"
    exit 1
fi

echo -e "${BLUE}═══════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}  Building Multiple GCC Versions${NC}"
echo -e "${BLUE}═══════════════════════════════════════════════════════════${NC}"
echo ""
echo "Versions to build: ${GCC_VERSIONS[*]}"
echo "Estimated total time: 90-180 minutes (depending on CPU)"
echo ""
echo -e "${YELLOW}This will take a long time. Press Ctrl+C to cancel...${NC}"
sleep 5

# Track build times
declare -A BUILD_TIMES
TOTAL_START=$(date +%s)

# Build each version
for version in "${GCC_VERSIONS[@]}"; do
    echo ""
    echo -e "${GREEN}╔═══════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║  Building GCC ${version}                            ║${NC}"
    echo -e "${GREEN}╚═══════════════════════════════════════════════════╝${NC}"
    echo ""

    VERSION_START=$(date +%s)

    if "$BUILD_SCRIPT" "$version"; then
        VERSION_END=$(date +%s)
        BUILD_TIMES[$version]=$((VERSION_END - VERSION_START))
        echo -e "${GREEN}[SUCCESS]${NC} GCC $version built successfully"
    else
        echo -e "${YELLOW}[ERROR]${NC} Failed to build GCC $version"
        echo "Check logs for details"
        exit 1
    fi
done

TOTAL_END=$(date +%s)
TOTAL_DURATION=$((TOTAL_END - TOTAL_START))

# Display summary
echo ""
echo -e "${GREEN}╔═══════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║         all_nodes_group GCC VERSIONS BUILT SUCCESSFULLY           ║${NC}"
echo -e "${GREEN}╚═══════════════════════════════════════════════════════╝${NC}"
echo ""
echo "Build Times:"
for version in "${GCC_VERSIONS[@]}"; do
    minutes=$((BUILD_TIMES[$version] / 60))
    seconds=$((BUILD_TIMES[$version] % 60))
    printf "  GCC %-8s  %3dm %2ds\n" "$version" "$minutes" "$seconds"
done

echo ""
total_minutes=$((TOTAL_DURATION / 60))
total_seconds=$((TOTAL_DURATION % 60))
echo "Total time: ${total_minutes}m ${total_seconds}s"

echo ""
echo "Test the modules:"
echo "  source /etc/profile.d/lmod.sh"
echo "  source /etc/profile.d/z10_site_modules.sh"
echo "  module avail gcc"
echo "  module load compilers/gcc/12.2.0"
echo ""
