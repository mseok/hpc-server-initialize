#!/bin/bash
#
# migrate_modules_to_production.sh
#
# Migrates module system from /staging/modules to /applications/modules
# when production storage (NFS or other) becomes available.
#
# Usage:
#   ./migrate_modules_to_production.sh [OPTIONS]
#
# Options:
#   --nfs-mount MOUNT_PATH    Use NFS mount instead of rsync
#   --nfs-export NFS_PATH     NFS export path (e.g., master:/staging/modules)
#   --dry-run                 Show what would be done without executing
#   --verify-only             Only verify the migration, don't migrate
#   --rollback                Rollback to staging configuration
#   --help                    Show this help message
#

set -euo pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
STAGING_PATH="/staging/modules"
PRODUCTION_PATH="/applications/modules"
BACKUP_PATH="/staging/modules.backup.$(date +%Y%m%d_%H%M%S)"
PROFILE_SCRIPT="/etc/profile.d/z10_site_modules.sh"
PROFILE_BACKUP="${PROFILE_SCRIPT}.backup.$(date +%Y%m%d_%H%M%S)"

# Flags
DRY_RUN=false
VERIFY_ONLY=false
ROLLBACK=false
USE_NFS=false
NFS_MOUNT=""
NFS_EXPORT=""

# Logging
LOGFILE="/var/log/modules_migration_$(date +%Y%m%d_%H%M%S).log"

log() {
    local level=$1
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo -e "${timestamp} [${level}] ${message}" | tee -a "$LOGFILE"
}

log_info() {
    echo -e "${BLUE}[INFO]${NC} $*" | tee -a "$LOGFILE"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $*" | tee -a "$LOGFILE"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $*" | tee -a "$LOGFILE"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*" | tee -a "$LOGFILE"
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --nfs-mount)
                USE_NFS=true
                NFS_MOUNT="$2"
                shift 2
                ;;
            --nfs-export)
                NFS_EXPORT="$2"
                shift 2
                ;;
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --verify-only)
                VERIFY_ONLY=true
                shift
                ;;
            --rollback)
                ROLLBACK=true
                shift
                ;;
            --help)
                grep '^#' "$0" | grep -v '#!/bin/bash' | sed 's/^# //'
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                exit 1
                ;;
        esac
    done
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."

    # Check if running as root
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi

    # Check if staging directory exists
    if [[ ! -d "$STAGING_PATH" ]]; then
        log_error "Staging directory $STAGING_PATH does not exist"
        exit 1
    fi

    # Check if staging has content
    if [[ ! -d "$STAGING_PATH/modulefiles" ]]; then
        log_error "Staging directory is missing modulefiles subdirectory"
        exit 1
    fi

    # Check required commands
    for cmd in rsync df du; do
        if ! command -v $cmd &> /dev/null; then
            log_error "Required command '$cmd' not found"
            exit 1
        fi
    done

    log_success "Prerequisites check passed"
}

# Calculate disk space requirements
check_disk_space() {
    log_info "Checking disk space..."

    local staging_size=$(du -sb "$STAGING_PATH" | awk '{print $1}')
    local staging_size_gb=$(echo "scale=2; $staging_size / 1024 / 1024 / 1024" | bc)

    local production_parent=$(dirname "$PRODUCTION_PATH")
    local available_space=$(df -B1 "$production_parent" | tail -1 | awk '{print $4}')
    local available_space_gb=$(echo "scale=2; $available_space / 1024 / 1024 / 1024" | bc)

    log_info "Staging directory size: ${staging_size_gb} GB"
    log_info "Available space on production: ${available_space_gb} GB"

    # Require 20% extra space for safety
    local required_space=$(echo "$staging_size * 1.2" | bc | cut -d. -f1)

    if [[ $available_space -lt $required_space ]]; then
        log_error "Insufficient disk space!"
        log_error "Required: $(echo "scale=2; $required_space / 1024 / 1024 / 1024" | bc) GB"
        log_error "Available: ${available_space_gb} GB"
        exit 1
    fi

    log_success "Disk space check passed"
}

# Setup NFS mount if requested
setup_nfs_mount() {
    if [[ "$USE_NFS" != "true" ]]; then
        return 0
    fi

    log_info "Setting up NFS mount..."

    if [[ -z "$NFS_EXPORT" ]]; then
        log_error "NFS export path not specified (use --nfs-export)"
        exit 1
    fi

    # Install NFS client if not present
    if ! dpkg -l | grep -q nfs-common; then
        log_info "Installing nfs-common..."
        if [[ "$DRY_RUN" == "false" ]]; then
            apt-get update -qq && apt-get install -y nfs-common
        fi
    fi

    # Create mount point
    if [[ ! -d "$PRODUCTION_PATH" ]]; then
        log_info "Creating production mount point: $PRODUCTION_PATH"
        if [[ "$DRY_RUN" == "false" ]]; then
            mkdir -p "$PRODUCTION_PATH"
        fi
    fi

    # Check if already mounted
    if mountpoint -q "$PRODUCTION_PATH"; then
        log_warning "Production path is already mounted"
        return 0
    fi

    # Mount NFS share
    log_info "Mounting NFS: $NFS_EXPORT -> $PRODUCTION_PATH"
    if [[ "$DRY_RUN" == "false" ]]; then
        mount -t nfs "$NFS_EXPORT" "$PRODUCTION_PATH"

        # Add to fstab if not present
        if ! grep -q "$PRODUCTION_PATH" /etc/fstab; then
            echo "$NFS_EXPORT $PRODUCTION_PATH nfs defaults,_netdev 0 0" >> /etc/fstab
            log_info "Added NFS mount to /etc/fstab"
        fi
    fi

    log_success "NFS mount setup complete"
}

# Perform the migration (rsync method)
migrate_rsync() {
    log_info "Starting rsync migration..."

    # Create production directory if it doesn't exist
    if [[ ! -d "$PRODUCTION_PATH" ]]; then
        log_info "Creating production directory: $PRODUCTION_PATH"
        if [[ "$DRY_RUN" == "false" ]]; then
            mkdir -p "$PRODUCTION_PATH"
        fi
    fi

    # Rsync options
    local rsync_opts=(
        -av                          # archive, verbose
        --progress                   # show progress
        --delete                     # delete files not in source
        --exclude='.singularity_cache/*'  # don't sync cache
        --log-file="$LOGFILE"
    )

    if [[ "$DRY_RUN" == "true" ]]; then
        rsync_opts+=(--dry-run)
    fi

    log_info "Syncing $STAGING_PATH/ to $PRODUCTION_PATH/"
    log_info "Rsync command: rsync ${rsync_opts[*]} $STAGING_PATH/ $PRODUCTION_PATH/"

    if rsync "${rsync_opts[@]}" "$STAGING_PATH/" "$PRODUCTION_PATH/"; then
        log_success "Rsync migration completed successfully"
    else
        log_error "Rsync migration failed"
        return 1
    fi
}

# Migrate using NFS (symlink method)
migrate_nfs() {
    log_info "Migration via NFS - no file copying needed"
    log_info "Staging directory ($STAGING_PATH) will be NFS-exported"
    log_info "Compute nodes will mount it as $PRODUCTION_PATH"
    log_success "NFS migration strategy confirmed"
}

# Update configuration files
update_configuration() {
    log_info "Updating configuration files..."

    # Backup current profile script
    if [[ -f "$PROFILE_SCRIPT" ]]; then
        log_info "Backing up $PROFILE_SCRIPT to $PROFILE_BACKUP"
        if [[ "$DRY_RUN" == "false" ]]; then
            cp "$PROFILE_SCRIPT" "$PROFILE_BACKUP"
        fi
    fi

    # Update profile script to point to production
    log_info "Updating $PROFILE_SCRIPT to use $PRODUCTION_PATH"

    if [[ "$DRY_RUN" == "false" ]]; then
        cat > "$PROFILE_SCRIPT" <<EOF
# All comments are in English
# Module system configuration - PRODUCTION
# Migrated on $(date)
export SITE_MODULES_ROOT="$PRODUCTION_PATH"
export SITE_STAGING_ROOT="$STAGING_PATH"

# Lmod base module path (Core tree only here; deeper trees are exposed by modulefiles)
module use \${SITE_MODULES_ROOT}/modulefiles/Core

# Convenience: 'ml' short alias exists when lmod package is installed
EOF
        chmod 644 "$PROFILE_SCRIPT"
        log_success "Profile script updated"
    else
        log_info "[DRY-RUN] Would update $PROFILE_SCRIPT"
    fi
}

# Verify migration
verify_migration() {
    log_info "Verifying migration..."

    local errors=0

    # Check production directory exists
    if [[ ! -d "$PRODUCTION_PATH" ]]; then
        log_error "Production directory does not exist: $PRODUCTION_PATH"
        ((errors++))
    fi

    # Check critical subdirectories
    for subdir in modulefiles software containers; do
        if [[ ! -d "$PRODUCTION_PATH/$subdir" ]]; then
            log_error "Missing subdirectory: $PRODUCTION_PATH/$subdir"
            ((errors++))
        fi
    done

    # Compare file counts
    local staging_count=$(find "$STAGING_PATH" -type f 2>/dev/null | wc -l)
    local production_count=$(find "$PRODUCTION_PATH" -type f 2>/dev/null | wc -l)

    log_info "File count - Staging: $staging_count, Production: $production_count"

    if [[ "$USE_NFS" == "false" ]]; then
        local diff=$((staging_count - production_count))
        if [[ ${diff#-} -gt 10 ]]; then  # Allow small differences
            log_warning "Significant file count difference: $diff files"
            ((errors++))
        fi
    fi

    # Test module system
    log_info "Testing module system..."
    if source /etc/profile.d/lmod.sh 2>/dev/null && \
       source /etc/profile.d/z10_site_modules.sh 2>/dev/null && \
       module avail &>/dev/null; then
        log_success "Module system is functional"
    else
        log_error "Module system test failed"
        ((errors++))
    fi

    # List available modules
    log_info "Available modules:"
    source /etc/profile.d/lmod.sh 2>/dev/null
    source /etc/profile.d/z10_site_modules.sh 2>/dev/null
    module avail 2>&1 | grep -v "^$" | head -20 | tee -a "$LOGFILE"

    if [[ $errors -eq 0 ]]; then
        log_success "Migration verification passed!"
        return 0
    else
        log_error "Migration verification failed with $errors errors"
        return 1
    fi
}

# Rollback migration
rollback_migration() {
    log_warning "Rolling back migration..."

    # Restore profile script
    if [[ -f "$PROFILE_BACKUP" ]]; then
        log_info "Restoring profile script from backup"
        cp "$PROFILE_BACKUP" "$PROFILE_SCRIPT"
        log_success "Profile script restored"
    else
        log_warning "No profile backup found, recreating staging configuration"
        cat > "$PROFILE_SCRIPT" <<EOF
# All comments are in English
# Module system configuration - STAGING (ROLLBACK)
export SITE_MODULES_ROOT="$STAGING_PATH"
export SITE_STAGING_ROOT="$STAGING_PATH"

# Lmod base module path (Core tree only here; deeper trees are exposed by modulefiles)
module use \${SITE_MODULES_ROOT}/modulefiles/Core

# Convenience: 'ml' short alias exists when lmod package is installed
EOF
        chmod 644 "$PROFILE_SCRIPT"
    fi

    # If NFS, unmount
    if mountpoint -q "$PRODUCTION_PATH" 2>/dev/null; then
        log_info "Unmounting NFS from $PRODUCTION_PATH"
        umount "$PRODUCTION_PATH" || log_warning "Failed to unmount $PRODUCTION_PATH"

        # Remove from fstab
        if grep -q "$PRODUCTION_PATH" /etc/fstab; then
            sed -i "\|$PRODUCTION_PATH|d" /etc/fstab
            log_info "Removed NFS mount from /etc/fstab"
        fi
    fi

    log_success "Rollback complete - module system reverted to staging configuration"
}

# Main migration workflow
main() {
    parse_args "$@"

    log_info "============================================="
    log_info "Module System Migration Script"
    log_info "From: $STAGING_PATH"
    log_info "To: $PRODUCTION_PATH"
    log_info "Mode: $([ "$DRY_RUN" == "true" ] && echo "DRY-RUN" || echo "LIVE")"
    log_info "NFS: $([ "$USE_NFS" == "true" ] && echo "YES" || echo "NO")"
    log_info "Log: $LOGFILE"
    log_info "============================================="

    # Handle rollback
    if [[ "$ROLLBACK" == "true" ]]; then
        rollback_migration
        exit 0
    fi

    # Run checks
    check_prerequisites

    if [[ "$VERIFY_ONLY" == "true" ]]; then
        verify_migration
        exit $?
    fi

    # Check disk space (skip for NFS)
    if [[ "$USE_NFS" == "false" ]]; then
        check_disk_space
    fi

    # Perform migration
    if [[ "$USE_NFS" == "true" ]]; then
        setup_nfs_mount
        migrate_nfs
    else
        migrate_rsync
    fi

    # Update configuration
    update_configuration

    # Verify
    if verify_migration; then
        log_success "============================================="
        log_success "Migration completed successfully!"
        log_success "============================================="
        log_info ""
        log_info "Next steps:"
        log_info "1. Test module system: source /etc/profile.d/lmod.sh && module avail"
        log_info "2. Deploy to compute nodes: ansible-playbook playbooks/30_migrate_compute_nodes.yml"
        log_info "3. Verify on all nodes: ansible-playbook playbooks/99_verify_modules.yml"
        log_info ""
        log_info "Rollback: $0 --rollback"
        log_info "Log file: $LOGFILE"
    else
        log_error "Migration verification failed!"
        log_error "Review the log: $LOGFILE"
        log_error "To rollback: $0 --rollback"
        exit 1
    fi
}

# Run main function
main "$@"
