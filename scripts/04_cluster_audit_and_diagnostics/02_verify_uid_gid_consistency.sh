#!/bin/bash
# Verify UID/GID consistency across all nodes in the cluster
# This script checks that all users and groups have consistent UID/GID values

set -e

echo "=========================================="
echo "UID/GID Consistency Verification"
echo "=========================================="
echo ""

# Get master node data
echo "Collecting data from master node..."
MASTER_USERS=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 65534 {print $1":"$3":"$4}' | sort -t: -k2 -n)
MASTER_GROUPS=$(getent group | awk -F: '$3 >= 1000 && $3 < 65534 {print $1":"$3}' | sort -t: -k2 -n)

echo "Master users (UID >= 1000):"
echo "$MASTER_USERS" | column -t -s:
echo ""
echo "Master groups (GID >= 1000):"
echo "$MASTER_GROUPS" | column -t -s:
echo ""
echo "=========================================="

# Check all GPU nodes
INCONSISTENT_NODES=()
TOTAL_NODES=0

for node in gpu{05..32}; do
    TOTAL_NODES=$((TOTAL_NODES + 1))
    echo -n "Checking $node... "

    # Get node data
    NODE_USERS=$(ssh -o StrictHostKeyChecking=no $node "getent passwd | awk -F: '\$3 >= 1000 && \$3 < 65534 {print \$1\":\"\$3\":\"\$4}' | sort -t: -k2 -n" 2>/dev/null) || {
        echo "FAILED (SSH error)"
        INCONSISTENT_NODES+=("$node")
        continue
    }

    NODE_GROUPS=$(ssh -o StrictHostKeyChecking=no $node "getent group | awk -F: '\$3 >= 1000 && \$3 < 65534 {print \$1\":\"\$3}' | sort -t: -k2 -n" 2>/dev/null) || {
        echo "FAILED (SSH error)"
        INCONSISTENT_NODES+=("$node")
        continue
    }

    # Compare
    USER_DIFF=$(comm -13 <(echo "$MASTER_USERS" | sort) <(echo "$NODE_USERS" | sort))
    USER_MISSING=$(comm -23 <(echo "$MASTER_USERS" | sort) <(echo "$NODE_USERS" | sort))
    GROUP_DIFF=$(comm -13 <(echo "$MASTER_GROUPS" | sort) <(echo "$NODE_GROUPS" | sort))
    GROUP_MISSING=$(comm -23 <(echo "$MASTER_GROUPS" | sort) <(echo "$NODE_GROUPS" | sort))

    if [ -n "$USER_DIFF" ] || [ -n "$USER_MISSING" ] || [ -n "$GROUP_DIFF" ] || [ -n "$GROUP_MISSING" ]; then
        echo "INCONSISTENT"
        INCONSISTENT_NODES+=("$node")

        if [ -n "$USER_DIFF" ]; then
            echo "  Extra users on $node:"
            echo "$USER_DIFF" | sed 's/^/    /'
        fi
        if [ -n "$USER_MISSING" ]; then
            echo "  Missing users on $node:"
            echo "$USER_MISSING" | sed 's/^/    /'
        fi
        if [ -n "$GROUP_DIFF" ]; then
            echo "  Extra groups on $node:"
            echo "$GROUP_DIFF" | sed 's/^/    /'
        fi
        if [ -n "$GROUP_MISSING" ]; then
            echo "  Missing groups on $node:"
            echo "$GROUP_MISSING" | sed 's/^/    /'
        fi
    else
        echo "OK"
    fi
done

echo ""
echo "=========================================="
echo "Summary"
echo "=========================================="
echo "Total nodes checked: $TOTAL_NODES"
echo "Inconsistent nodes: ${#INCONSISTENT_NODES[@]}"

if [ ${#INCONSISTENT_NODES[@]} -eq 0 ]; then
    echo ""
    echo "✓ all_nodes_group NODES ARE CONSISTENT WITH MASTER!"
    exit 0
else
    echo ""
    echo "✗ INCONSISTENCIES DETECTED ON: ${INCONSISTENT_NODES[*]}"
    exit 1
fi
