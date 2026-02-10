#!/bin/bash
# Analyze UID/GID differences between master(local) and gpu01-04.
#
# Default targets: gpu01,gpu02,gpu03,gpu04
# Output: text report under /tmp (or custom --output-dir)
#
# Example:
#   ./scripts/analyze_master_gpu01_04_id_diff.sh --ssh-user {{ cluster_primary_user }}

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: analyze_master_gpu01_04_id_diff.sh [options]

Options:
  --nodes <csv>        Comma-separated node list (default: gpu01,gpu02,gpu03,gpu04)
  --ssh-user <user>    SSH username (default: current user/ssh config)
  --uid-min <num>      Minimum UID to include in user comparison (default: 0)
  --gid-min <num>      Minimum GID to include in group comparison (default: 0)
  --output-dir <path>  Directory to store report (default: /tmp/id_diff_report_<ts>)
  -h, --help           Show this help
EOF
}

NODES=(gpu01 gpu02 gpu03 gpu04)
SSH_USER="${SSH_USER:-}"
UID_MIN="${UID_MIN:-0}"
GID_MIN="${GID_MIN:-0}"
OUTPUT_DIR=""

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
        --uid-min)
            UID_MIN="${2:-}"
            shift 2
            ;;
        --gid-min)
            GID_MIN="${2:-}"
            shift 2
            ;;
        --output-dir)
            OUTPUT_DIR="${2:-}"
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
    echo "No target nodes provided." >&2
    exit 2
fi

if ! [[ "$UID_MIN" =~ ^[0-9]+$ ]] || ! [[ "$GID_MIN" =~ ^[0-9]+$ ]]; then
    echo "--uid-min and --gid-min must be integers." >&2
    exit 2
fi

if [[ -z "$OUTPUT_DIR" ]]; then
    OUTPUT_DIR="/tmp/id_diff_report_$(date +%F_%H%M%S)"
fi

mkdir -p "$OUTPUT_DIR"
TMP_DIR="$(mktemp -d /tmp/id_diff_tmp.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

REPORT_FILE="${OUTPUT_DIR}/report.txt"
exec > >(tee "$REPORT_FILE")
exec 2>&1

echo "=============================================================="
echo "Master vs gpu01-04 ID Difference Analysis"
echo "=============================================================="
echo "Timestamp   : $(date '+%F %T %Z')"
echo "Nodes       : ${NODES[*]}"
echo "UID filter  : >= ${UID_MIN}"
echo "GID filter  : >= ${GID_MIN}"
echo "Report file : ${REPORT_FILE}"
echo ""

MASTER_USERS="${TMP_DIR}/master_users.tsv"
MASTER_GROUPS="${TMP_DIR}/master_groups.tsv"

getent passwd \
    | awk -F: -v min="${UID_MIN}" '$3 >= min {print $1 "\t" $3 "\t" $4}' \
    | sort -k1,1 > "${MASTER_USERS}"

getent group \
    | awk -F: -v min="${GID_MIN}" '$3 >= min {print $1 "\t" $3}' \
    | sort -k1,1 > "${MASTER_GROUPS}"

echo "[master] users:  $(wc -l < "${MASTER_USERS}")"
echo "[master] groups: $(wc -l < "${MASTER_GROUPS}")"
echo ""

total_nodes=0
failed_nodes=0
nodes_with_diff=0

for node in "${NODES[@]}"; do
    total_nodes=$((total_nodes + 1))
    target="${node}"
    if [[ -n "${SSH_USER}" ]]; then
        target="${SSH_USER}@${node}"
    fi

    echo "--------------------------------------------------------------"
    echo "Node: ${node}"
    echo "SSH target: ${target}"

    node_users="${TMP_DIR}/${node}_users.tsv"
    node_groups="${TMP_DIR}/${node}_groups.tsv"

    if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
        "${target}" \
        "getent passwd | awk -F: -v min='${UID_MIN}' \
        '\$3 >= min {print \$1\"\\t\"\$3\"\\t\"\$4}' | sort -k1,1" \
        > "${node_users}"; then
        echo "Status: FAILED (SSH or remote command error)"
        failed_nodes=$((failed_nodes + 1))
        continue
    fi

    if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
        "${target}" \
        "getent group | awk -F: -v min='${GID_MIN}' \
        '\$3 >= min {print \$1\"\\t\"\$3}' | sort -k1,1" \
        > "${node_groups}"; then
        echo "Status: FAILED (SSH or remote command error)"
        failed_nodes=$((failed_nodes + 1))
        continue
    fi

    cut -f1 "${MASTER_USERS}" > "${TMP_DIR}/master_user_names.txt"
    cut -f1 "${node_users}" > "${TMP_DIR}/node_user_names.txt"
    cut -f1 "${MASTER_GROUPS}" > "${TMP_DIR}/master_group_names.txt"
    cut -f1 "${node_groups}" > "${TMP_DIR}/node_group_names.txt"

    comm -23 "${TMP_DIR}/master_user_names.txt" \
        "${TMP_DIR}/node_user_names.txt" > "${TMP_DIR}/users_missing_${node}.txt"
    comm -13 "${TMP_DIR}/master_user_names.txt" \
        "${TMP_DIR}/node_user_names.txt" > "${TMP_DIR}/users_extra_${node}.txt"
    comm -23 "${TMP_DIR}/master_group_names.txt" \
        "${TMP_DIR}/node_group_names.txt" > "${TMP_DIR}/groups_missing_${node}.txt"
    comm -13 "${TMP_DIR}/master_group_names.txt" \
        "${TMP_DIR}/node_group_names.txt" > "${TMP_DIR}/groups_extra_${node}.txt"

    awk -F'\t' '
        NR == FNR {m_uid[$1] = $2; m_gid[$1] = $3; next}
        ($1 in m_uid) && ($2 != m_uid[$1] || $3 != m_gid[$1]) {
            print $1 "\t" m_uid[$1] ":" m_gid[$1] "\t" $2 ":" $3
        }
    ' "${MASTER_USERS}" "${node_users}" \
        | sort -k1,1 > "${TMP_DIR}/users_mismatch_${node}.txt"

    awk -F'\t' '
        NR == FNR {m_gid[$1] = $2; next}
        ($1 in m_gid) && ($2 != m_gid[$1]) {
            print $1 "\t" m_gid[$1] "\t" $2
        }
    ' "${MASTER_GROUPS}" "${node_groups}" \
        | sort -k1,1 > "${TMP_DIR}/groups_mismatch_${node}.txt"

    users_missing_count="$(wc -l < "${TMP_DIR}/users_missing_${node}.txt")"
    users_extra_count="$(wc -l < "${TMP_DIR}/users_extra_${node}.txt")"
    users_mismatch_count="$(wc -l < "${TMP_DIR}/users_mismatch_${node}.txt")"
    groups_missing_count="$(wc -l < "${TMP_DIR}/groups_missing_${node}.txt")"
    groups_extra_count="$(wc -l < "${TMP_DIR}/groups_extra_${node}.txt")"
    groups_mismatch_count="$(wc -l < "${TMP_DIR}/groups_mismatch_${node}.txt")"

    total_diff=$((users_missing_count + users_extra_count + users_mismatch_count \
        + groups_missing_count + groups_extra_count + groups_mismatch_count))

    if [[ "${total_diff}" -gt 0 ]]; then
        nodes_with_diff=$((nodes_with_diff + 1))
        status="DIFF"
    else
        status="OK"
    fi

    echo "Status: ${status}"
    echo "  users missing from node : ${users_missing_count}"
    echo "  users extra on node     : ${users_extra_count}"
    echo "  users UID/GID mismatch  : ${users_mismatch_count}"
    echo "  groups missing on node  : ${groups_missing_count}"
    echo "  groups extra on node    : ${groups_extra_count}"
    echo "  groups GID mismatch     : ${groups_mismatch_count}"

    master_slurm="$(awk -F'\t' '$1=="slurm"{print $2 ":" $3}' "${MASTER_USERS}")"
    node_slurm="$(awk -F'\t' '$1=="slurm"{print $2 ":" $3}' "${node_users}")"
    master_munge="$(awk -F'\t' '$1=="munge"{print $2 ":" $3}' "${MASTER_USERS}")"
    node_munge="$(awk -F'\t' '$1=="munge"{print $2 ":" $3}' "${node_users}")"

    echo "  slurm uid:gid (master/node): ${master_slurm:-N/A} / ${node_slurm:-N/A}"
    echo "  munge uid:gid (master/node): ${master_munge:-N/A} / ${node_munge:-N/A}"

    if [[ "${status}" == "DIFF" ]]; then
        echo ""
        echo "  [DETAIL] User UID/GID mismatches:"
        if [[ "${users_mismatch_count}" -gt 0 ]]; then
            awk -F'\t' \
                '{printf "    %s master=%s node=%s\n", $1, $2, $3}' \
                "${TMP_DIR}/users_mismatch_${node}.txt"
        else
            echo "    (none)"
        fi

        echo "  [DETAIL] Group GID mismatches:"
        if [[ "${groups_mismatch_count}" -gt 0 ]]; then
            awk -F'\t' \
                '{printf "    %s master=%s node=%s\n", $1, $2, $3}' \
                "${TMP_DIR}/groups_mismatch_${node}.txt"
        else
            echo "    (none)"
        fi
    fi
done

echo ""
echo "=============================================================="
echo "Summary"
echo "=============================================================="
echo "Total nodes checked : ${total_nodes}"
echo "Failed nodes        : ${failed_nodes}"
echo "Nodes with diff     : ${nodes_with_diff}"
echo "Report path         : ${REPORT_FILE}"

if [[ "${failed_nodes}" -gt 0 ]]; then
    exit 2
fi

if [[ "${nodes_with_diff}" -gt 0 ]]; then
    exit 1
fi

exit 0
