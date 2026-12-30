#!/usr/bin/env bash
set -euo pipefail

LAB_ID="exercise-28"
OWNER_KEY="cka-lab.theplatformlab.io/owner"
NAMESPACES=(ex28-frontend ex28-backend ex28-database)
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
kubectl cluster-info >/dev/null 2>&1 || die "The current kubectl context is not reachable."

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    owner="$(kubectl get namespace "$namespace" -o go-template="{{index .metadata.annotations \"${OWNER_KEY}\"}}" 2>/dev/null || true)"
    [[ "$owner" == "$LAB_ID" ]] || die "Namespace '$namespace' is not owned by this lab; refusing cleanup."
  fi
done

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl delete namespace "$namespace" --wait=true
  fi
done

printf "${GREEN}[PASS]${NC} Removed Exercise 28 lab namespaces and their resources.\n"