#!/bin/bash
# verify_all_nodes.sh - Check status of all Slurm nodes

echo "================================================================"
echo "SLURM NODE STATUS VERIFICATION"
echo "================================================================"
echo ""

echo "=== Summary by State ==="
sinfo -o "%20P %5D %14F %10c %10m %25f %N"
echo ""

echo "=== Nodes with Issues ==="
PROBLEM_NODES=$(sinfo -Nel | grep -Ev "idle|alloc|mix" | tail -n +2)
if [ -z "$PROBLEM_NODES" ]; then
    echo "✓ No problem nodes found!"
else
    echo "$PROBLEM_NODES"
    echo ""
    echo "=== Detailed Info for Problem Nodes ==="
    NODES=$(echo "$PROBLEM_NODES" | awk '{print $1}' | tr '\n' ',' | sed 's/,$//')
    scontrol show nodes $NODES | grep -E "(NodeName=|State=|Reason=)"
fi

echo ""
echo "=== Node Count by State ==="
sinfo -Nel | tail -n +2 | awk '{print $4}' | sort | uniq -c

echo ""
echo "=== GPU Resources ==="
sinfo -o "%N %G" -Nel | grep gpu

echo ""
echo "=== Recent Slurm Errors (last 20 lines) ==="
journalctl -u slurmctld -n 20 --no-pager | grep -i error || echo "No recent errors"

echo ""
echo "================================================================"
echo "VERIFICATION COMPLETE"
echo "================================================================"
