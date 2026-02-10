#!/bin/bash
# Quick Slurm node health check for selected nodes.
# Default targets: gpu01,gpu02,gpu03,gpu04

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: check_slurm_nodes_health.sh [options]

Options:
  --nodes <csv>         Comma-separated node list
                        (default: gpu01,gpu02,gpu03,gpu04)
  --ssh-user <user>     SSH user (default: current ssh config/user)
  --controller-ip <ip>  Slurm controller IP (default: {{ cluster_controller_private_ip }})
  --controller-port <p> Slurmctld port (default: 6817)
  -h, --help            Show this help
EOF
}

NODES=(gpu01 gpu02 gpu03 gpu04)
SSH_USER="${SSH_USER:-}"
CONTROLLER_IP="${CONTROLLER_IP:-{{ cluster_controller_private_ip }}}"
CONTROLLER_PORT="${CONTROLLER_PORT:-6817}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --nodes)
            IFS=',' read -r -a NODES <<< "${2:-}"
            shift 2
            ;;
        --ssh-user)
            SSH_USER="${2:-}"
            shift 2
            ;;
        --controller-ip)
            CONTROLLER_IP="${2:-}"
            shift 2
            ;;
        --controller-port)
            CONTROLLER_PORT="${2:-}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ ${#NODES[@]} -eq 0 ]]; then
    echo "No nodes provided." >&2
    exit 2
fi

if ! command -v scontrol >/dev/null 2>&1; then
    echo "scontrol not found on this host." >&2
    exit 2
fi

if ! command -v munge >/dev/null 2>&1 || ! command -v unmunge >/dev/null 2>&1; then
    echo "munge/unmunge command not found on this host." >&2
    exit 2
fi

echo "=============================================================="
echo "Slurm Node Health Check"
echo "=============================================================="
echo "Nodes: ${NODES[*]}"
echo "Controller: ${CONTROLLER_IP}:${CONTROLLER_PORT}"
echo "Timestamp: $(date '+%F %T %Z')"
echo ""

master_token_b64="$(munge -n | base64 -w0)"
total=0
failed=0

for node in "${NODES[@]}"; do
    total=$((total + 1))
    target="$node"
    if [[ -n "$SSH_USER" ]]; then
        target="${SSH_USER}@${node}"
    fi

    node_fail=0

    state="$(scontrol show node "$node" 2>/dev/null | sed -n \
        's/.*State=\([^ ]*\).*/\1/p' | head -n1)"
    reason="$(scontrol show node "$node" 2>/dev/null | sed -n \
        's/.*Reason=\(.*\)\[/\1/p' | head -n1 | sed 's/[[:space:]]*$//')"
    slurmd_start="$(scontrol show node "$node" 2>/dev/null | sed -n \
        's/.*SlurmdStartTime=\([^ ]*\).*/\1/p' | head -n1)"

    slurmd_active="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$target" \
        "systemctl is-active slurmd 2>/dev/null || true" | tr -d '\r')"
    munge_active="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$target" \
        "systemctl is-active munge 2>/dev/null || true" | tr -d '\r')"
    slurmctld_host_line="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$target" \
        "grep -E '^SlurmctldHost=' /etc/slurm/slurm.conf 2>/dev/null | head -n1 || true" \
        | tr -d '\r')"

    if ssh -o BatchMode=yes -o ConnectTimeout=5 "$target" \
        "timeout 3 bash -lc 'cat < /dev/null > /dev/tcp/${CONTROLLER_IP}/${CONTROLLER_PORT}'" \
        >/dev/null 2>&1; then
        controller_conn="ok"
    else
        controller_conn="fail"
        node_fail=1
    fi

    if node_token_b64="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$target" \
        "munge -n | base64 -w0" 2>/dev/null)"; then
        if echo "$node_token_b64" | base64 -d | unmunge -n >/dev/null 2>&1; then
            munge_node_to_master="ok"
        else
            munge_node_to_master="fail"
            node_fail=1
        fi
    else
        munge_node_to_master="fail"
        node_fail=1
    fi

    if echo "$master_token_b64" | base64 -d | ssh -o BatchMode=yes \
        -o ConnectTimeout=5 "$target" "unmunge -n >/dev/null 2>&1"; then
        munge_master_to_node="ok"
    else
        munge_master_to_node="fail"
        node_fail=1
    fi

    if [[ -z "$state" ]]; then
        node_fail=1
    fi

    if [[ "$state" == *NOT_RESPONDING* ]] || [[ "$state" == *DOWN* ]] || \
       [[ "$state" == *DRAIN* ]] || [[ "$state" == *FAIL* ]]; then
        node_fail=1
    fi

    if [[ "$slurmd_active" != "active" ]] || [[ "$munge_active" != "active" ]]; then
        node_fail=1
    fi

    if [[ -z "$slurmctld_host_line" ]] || [[ "$slurmctld_host_line" == *localhost* ]]; then
        node_fail=1
    fi

    echo "[$node]"
    echo "  slurm_state          : ${state:-unknown}"
    echo "  reason               : ${reason:-none}"
    echo "  slurmd_start_time    : ${slurmd_start:-unknown}"
    echo "  slurmd_service       : ${slurmd_active:-unknown}"
    echo "  munge_service        : ${munge_active:-unknown}"
    echo "  slurmctld_in_conf    : ${slurmctld_host_line:-missing}"
    echo "  controller_connect   : ${controller_conn}"
    echo "  munge node->master   : ${munge_node_to_master}"
    echo "  munge master->node   : ${munge_master_to_node}"

    if [[ "$node_fail" -eq 0 ]]; then
        echo "  overall              : PASS"
    else
        echo "  overall              : FAIL"
        failed=$((failed + 1))
    fi
    echo ""
done

echo "=============================================================="
echo "Summary: total=${total}, fail=${failed}, pass=$((total - failed))"
echo "=============================================================="

if [[ "$failed" -gt 0 ]]; then
    exit 1
fi

exit 0
