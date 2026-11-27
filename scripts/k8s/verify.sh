#!/bin/sh
# Automated acceptance checks for the local Kubernetes deployment.
# Prints PASS/FAIL per gate category and exits non-zero when anything mandatory
# fails. This is the command CI or a reviewer runs after `make k8s-deploy`.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd kubectl curl python3
require_cluster

failures=0
checks=0
pass() { checks=$((checks + 1)); printf 'PASS  %s\n' "$*"; }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); printf 'FAIL  %s\n' "$*" >&2; }
warn() { printf 'WARN  %s\n' "$*" >&2; }
section() { printf '\n== %s ==\n' "$*"; }

section "cluster"
[ "$(kubectl config current-context)" = "$K8S_CONTEXT" ] && pass "context is $K8S_CONTEXT" || fail "unexpected context"
if kubectl get node -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' | grep -qx True; then
    pass "node Ready"
else
    fail "node not Ready"
fi

section "system components"
for component in coredns traefik metrics-server local-path-provisioner; do
    if kubectl -n kube-system get deployment "$component" >/dev/null 2>&1; then
        name=$component
    elif kubectl -n kube-system get deployment "${component}-${K3D_CLUSTER_NAME}" >/dev/null 2>&1; then
        name="${component}-${K3D_CLUSTER_NAME}"
    else
        fail "kube-system deployment $component not found"
        continue
    fi
    if kubectl -n kube-system rollout status "deployment/$name" --timeout=5s >/dev/null 2>&1; then
        pass "kube-system/$name available"
    else
        fail "kube-system/$name not available"
    fi
done
if kubectl get storageclass local-path >/dev/null 2>&1; then pass "local-path StorageClass present"; else fail "local-path StorageClass missing"; fi
if kubectl get ingressclass traefik >/dev/null 2>&1; then pass "traefik IngressClass present"; else fail "traefik IngressClass missing"; fi

section "workloads"
for deployment in identity parcel pricing merchant realtime notification-worker ai-assistant webhook-worker web gateway; do
    name="${K8S_RELEASE}-${deployment}"
    if kubectl -n "$K8S_NAMESPACE" rollout status "deployment/$name" --timeout=5s >/dev/null 2>&1; then
        pass "deployment/$name ready"
    else
        fail "deployment/$name not ready"
    fi
done
for statefulset in postgres rabbitmq; do
    name="${K8S_RELEASE}-${statefulset}"
    if kubectl -n "$K8S_NAMESPACE" rollout status "statefulset/$name" --timeout=5s >/dev/null 2>&1; then
        pass "statefulset/$name ready"
    else
        fail "statefulset/$name not ready"
    fi
done
if kubectl -n "$K8S_NAMESPACE" wait --for=condition=Complete "job/${K8S_RELEASE}-migrate" --timeout=10s >/dev/null 2>&1; then
    pass "migration job complete"
else
    fail "migration job not complete"
fi

section "pod health"
pods_json=$(kubectl -n "$K8S_NAMESPACE" get pods -o json)
printf '%s' "$pods_json" | python3 -c '
import json, sys
data = json.load(sys.stdin)
bad = []
for pod in data["items"]:
    name = pod["metadata"]["name"]
    phase = pod.get("status", {}).get("phase")
    if phase not in ("Running", "Succeeded"):
        bad.append(name + ": phase " + str(phase))
        continue
    if phase == "Succeeded":
        continue
    for cs in pod["status"].get("containerStatuses", []):
        cname = cs.get("name", "?")
        if not cs.get("ready"):
            bad.append(name + "/" + cname + ": not ready")
        waiting = cs.get("state", {}).get("waiting", {}).get("reason")
        if waiting in ("CrashLoopBackOff", "ImagePullBackOff", "ErrImagePull", "CreateContainerConfigError"):
            bad.append(name + "/" + cname + ": " + waiting)
    for cs in pod["status"].get("initContainerStatuses", []) or []:
        waiting = cs.get("state", {}).get("waiting", {}).get("reason")
        if waiting in ("CrashLoopBackOff", "ImagePullBackOff", "ErrImagePull", "CreateContainerConfigError"):
            bad.append(name + "/init-" + cs.get("name", "?") + ": " + waiting)
if bad:
    print("\n".join(bad))
' >"${TMPDIR:-/tmp}/swiftdrop-pod-problems" || true
if [ -s "${TMPDIR:-/tmp}/swiftdrop-pod-problems" ]; then
    while IFS= read -r problem; do fail "pod $problem"; done <"${TMPDIR:-/tmp}/swiftdrop-pod-problems"
else
    pass "all pods Running/Succeeded and containers Ready"
fi

section "storage"
pcv_bad=$(kubectl -n "$K8S_NAMESPACE" get pvc -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{"\n"}{end}' | awk '$2 != "Bound"')
if [ -z "$pcv_bad" ]; then pass "all PVCs Bound"; else fail "unbound PVCs: $pcv_bad"; fi

section "networking"
for service in identity parcel pricing merchant realtime notification-worker ai-assistant webhook-worker web gateway postgres rabbitmq mailpit; do
    name="${K8S_RELEASE}-${service}"
    endpoints=$(kubectl -n "$K8S_NAMESPACE" get endpointslices -l "kubernetes.io/service-name=${name}" -o jsonpath='{range .items[*]}{.endpoints[*].addresses[*]}{"\n"}{end}' 2>/dev/null | tr -d '\n')
    if [ -n "$endpoints" ]; then pass "endpoints exist for $name"; else fail "no EndpointSlice addresses for $name"; fi
done
if kubectl -n "$K8S_NAMESPACE" get ingress "$K8S_RELEASE" >/dev/null 2>&1; then pass "Ingress $K8S_RELEASE exists"; else fail "Ingress $K8S_RELEASE missing"; fi

gateway_http=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://localhost:8080/healthz || true)
[ "$gateway_http" = "200" ] && pass "gateway /healthz returns 200" || fail "gateway /healthz returned $gateway_http"

web_http=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 http://localhost:8080/ || true)
[ "$web_http" = "200" ] && pass "web UI returns 200 through the gateway" || fail "web UI returned $web_http"

headers=$(curl -sI --max-time 5 http://localhost:8080/ || true)
header_ok=1
for header in content-security-policy x-content-type-options x-frame-options referrer-policy permissions-policy; do
    printf '%s\n' "$headers" | grep -qi "^${header}:" || header_ok=0
done
[ "$header_ok" = "1" ] && pass "gateway sends CSP and security headers" || fail "one or more gateway security headers are missing"

zones_http=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://localhost:8080/api/v1/zones || true)
[ "$zones_http" = "200" ] && pass "pricing zones through the gateway" || fail "pricing zones returned $zones_http"

internal_http=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://localhost:8080/internal/health || true)
[ "$internal_http" = "404" ] && pass "/internal is blocked at the gateway" || fail "/internal returned $internal_http"
internal_api=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://localhost:8080/api/v1/internal/health || true)
[ "$internal_api" = "404" ] && pass "/api/v1/internal is blocked at the gateway" || fail "/api/v1/internal returned $internal_api"

gateway_pod=$(kubectl -n "$K8S_NAMESPACE" get pods -l "app.kubernetes.io/component=gateway" -o jsonpath='{.items[0].metadata.name}')
if kubectl -n "$K8S_NAMESPACE" exec "$gateway_pod" -- wget -q -O- --timeout=3 "http://${K8S_RELEASE}-identity:8081/health" 2>/dev/null | grep -q '"status":"ok"'; then
    pass "in-cluster DNS + gateway -> identity service call"
else
    fail "in-cluster DNS or gateway -> identity call failed"
fi

# Negative network policy test from an unrelated namespace.
kubectl -n default delete pod swiftdrop-netpol-probe --ignore-not-found >/dev/null 2>&1
if kubectl -n default run swiftdrop-netpol-probe --image=curlimages/curl:8.10.1 --restart=Never \
    --command -- curl -s --max-time 4 -o /dev/null "http://${K8S_RELEASE}-identity.${K8S_NAMESPACE}.svc.cluster.local:8081/health" >/dev/null 2>&1; then
    phase=""
    i=0
    while [ "$i" -lt 40 ]; do
        phase=$(kubectl -n default get pod swiftdrop-netpol-probe -o jsonpath='{.status.phase}' 2>/dev/null || true)
        case "$phase" in
            Succeeded | Failed) break ;;
        esac
        sleep 2
        i=$((i + 1))
    done
    code=$(kubectl -n default get pod swiftdrop-netpol-probe -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}' 2>/dev/null || true)
    if [ "$phase" = "Succeeded" ] || [ "$phase" = "Failed" ]; then
        if [ "$code" = "0" ]; then
            fail "NetworkPolicy did not block an unrelated namespace"
        else
            pass "NetworkPolicy blocks unrelated namespace to identity (exit $code)"
        fi
    else
        fail "network policy probe pod did not finish (phase: ${phase:-unknown})"
    fi
else
    fail "could not create network policy probe pod"
fi
kubectl -n default delete pod swiftdrop-netpol-probe --ignore-not-found >/dev/null 2>&1 || true

section "security"
if kubectl get namespace "$K8S_NAMESPACE" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' | grep -qx restricted; then
    pass "namespace enforces restricted Pod Security"
else
    fail "namespace does not enforce restricted Pod Security"
fi
privileged=$(kubectl -n "$K8S_NAMESPACE" get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.containers[*].securityContext.privileged}{" "}{.spec.containers[*].securityContext.allowPrivilegeEscalation}{"\n"}{end}' | grep -E 'true' || true)
if [ -z "$privileged" ]; then pass "no privileged containers or privilege escalation"; else fail "privileged settings: $privileged"; fi
hostpath=$(kubectl -n "$K8S_NAMESPACE" get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.volumes[*].hostPath.path}{"\n"}{end}' | grep -v '^[^ ]* $' || true)
if [ -z "$hostpath" ]; then pass "no hostPath volumes"; else fail "hostPath volumes: $hostpath"; fi
if kubectl -n "$K8S_NAMESPACE" get secret "${K8S_RELEASE}-secrets" >/dev/null 2>&1; then
    pass "application Secret present (created by Helm from gitignored values)"
else
    fail "application Secret missing"
fi

section "resources"
if kubectl top node >/dev/null 2>&1; then
    pass "metrics API available (kubectl top)"
    kubectl top node
    kubectl -n "$K8S_NAMESPACE" top pod --containers=false | sort -k3 -h | tail -n 15
else
    warn "metrics API not available yet; skipping kubectl top"
fi

printf '\n%d checks, %d failure(s)\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
