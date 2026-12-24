#!/usr/bin/env bash
set -euo pipefail

LAB_ID="mock-exam-02"
LAB_LABEL="cka-lab=${LAB_ID}"
LAB_OWNER="$LAB_ID"
NAMESPACES=(backend frontend prod apps monitoring legacy ops priority-lab batch-jobs restricted crd-lab)

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

die() {
  printf "${RED}[ERROR]${NC} %s\n" "$*" >&2
  exit 1
}

command -v kubectl >/dev/null 2>&1 || die "kubectl is required."
CONTEXT="$(kubectl config current-context 2>/dev/null)" || die "No current kubectl context is configured."
printf 'Current context: %s\n' "$CONTEXT"
[[ "$CONTEXT" == kind-* ]] || die "Refusing to reset a non-kind context. Select the lab's disposable kind context."
kubectl cluster-info >/dev/null 2>&1 || die "The current kind context is not reachable."
kubectl get configmap mock-exam-02-lab-state -n backend -l cka-lab=mock-exam-02 -o name >/dev/null 2>&1 || die "Lab ownership marker is missing; refusing cleanup."
WORKER="$(kubectl get configmap mock-exam-02-lab-state -n backend -o jsonpath='{.data.worker-node}' 2>/dev/null)" || die "Lab worker metadata is missing."

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    owner="$(kubectl get namespace "$namespace" -o jsonpath='{.metadata.annotations.cka-lab\.theplatformlab\.io/owner}' 2>/dev/null || true)"
    [[ "$owner" == "$LAB_OWNER" ]] || die "Namespace '$namespace' is not owned by this lab; refusing cleanup."
  fi
done

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl delete namespace "$namespace" --wait=true
  fi
done

if [[ "$(kubectl get node "$WORKER" -o jsonpath='{.spec.unschedulable}' 2>/dev/null || true)" == true ]]; then
  kubectl uncordon "$WORKER"
fi

kubectl delete priorityclass critical-workload standard-workload --ignore-not-found --wait=true
kubectl delete crd databases.example.com -l "$LAB_LABEL" --ignore-not-found --wait=true

printf "${GREEN}[PASS]${NC} Removed Mock Exam 02 lab namespaces, PriorityClasses, and CRD.\n"
printf '%s\n' "The global default namespace was not touched."