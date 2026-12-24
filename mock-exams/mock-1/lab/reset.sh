#!/usr/bin/env bash
set -euo pipefail

LAB_ID="mock-exam-01"
LAB_LABEL="cka-lab=${LAB_ID}"
LAB_OWNER="${LAB_ID}"
NAMESPACES=(prod dev staging data db team-a restricted ops batch)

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

kubectl delete persistentvolume -l "$LAB_LABEL" --ignore-not-found --wait=true
kubectl delete storageclass fast-rwx -l "$LAB_LABEL" --ignore-not-found --wait=true

printf "${GREEN}[PASS]${NC} Removed Mock Exam 01 lab resources and its dedicated namespaces.\n"
printf '%s\n' "The hostPath data directories remain inside kind nodes; deleting the disposable kind cluster removes them."