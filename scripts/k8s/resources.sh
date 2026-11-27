#!/bin/sh
# Measured resource consumption for the local Kubernetes stack.
set -eu
. "$(dirname "$0")/lib.sh"
require_cluster

printf '\n== nodes (allocatable vs requests) ==\n'
kubectl describe nodes | awk '/^Name:/{name=$2} /Allocatable:/{a=1} a&&/memory:/{mem=$2;a=0} /Allocated resources:/{r=1} r&&/cpu|memory/{print name": "$0} /^Events:/{r=0}'

printf '\n== kubectl top nodes ==\n'
kubectl top node 2>&1 || true

printf '\n== kubectl top pods (sorted by memory) ==\n'
kubectl -n "$K8S_NAMESPACE" top pod --containers=false 2>&1 | (head -n 1; tail -n +2 | sort -k3 -h -r) || true

printf '\n== pods per node ==\n'
kubectl get pods -A -o wide --no-headers | awk '{print $8}' | sort | uniq -c

printf '\n== docker containers (k3d) ==\n'
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}' \
    $(docker ps --filter "name=k3d-${K3D_CLUSTER_NAME}" -q) 2>/dev/null || true

printf '\n== storage ==\n'
kubectl -n "$K8S_NAMESPACE" get pvc 2>/dev/null || true

printf '\n== host memory ==\n'
if command -v vm_stat >/dev/null 2>&1; then
    pagesize=$(sysctl -n hw.pagesize)
    vm_stat | awk -v ps="$pagesize" '
        /Pages active/ {active=$3}
        /Pages wired down/ {wired=$4}
        /Pages occupied by compressor/ {comp=$5}
        /Pages free/ {free=$3}
        END {
            printf "active %.2f GiB, wired %.2f GiB, compressor %.2f GiB, free %.2f GiB\n",
                active*ps/1073741824, wired*ps/1073741824, comp*ps/1073741824, free*ps/1073741824
        }'
fi
if command -v memory_pressure >/dev/null 2>&1; then
    memory_pressure 2>/dev/null | tail -1 || true
fi
