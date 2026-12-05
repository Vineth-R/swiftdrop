#!/bin/sh
# Human-readable deployment status: cluster, release, workloads, events.
set -eu
. "$(dirname "$0")/lib.sh"
require_cluster

printf '\n== context / cluster ==\n'
kubectl config current-context
kubectl get nodes -o wide

printf '\n== helm release ==\n'
helm -n "$K8S_NAMESPACE" list
helm -n "$K8S_NAMESPACE" status "$K8S_RELEASE" 2>/dev/null | sed -n '1,12p' || true

printf '\n== workloads ==\n'
kubectl -n "$K8S_NAMESPACE" get deployments,statefulsets,jobs,pods -o wide

printf '\n== services / ingress / pvc ==\n'
kubectl -n "$K8S_NAMESPACE" get services,ingress,pvc

printf '\n== recent warning events ==\n'
kubectl -n "$K8S_NAMESPACE" get events --sort-by=.lastTimestamp 2>/dev/null | tail -n 20 || true
