#!/usr/bin/env bash
set -uo pipefail

LAB_ID="exercise-28"
OWNER_KEY="cka-lab.theplatformlab.io/owner"
FRONTEND_NS="ex28-frontend"
BACKEND_NS="ex28-backend"
DATABASE_NS="ex28-database"
TOTAL=6
PASSED=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

fail_setup() {
  printf "${RED}[ERROR]${NC} %s\n" "$*" >&2
  exit 2
}

command -v kubectl >/dev/null 2>&1 || fail_setup "kubectl is required."
CONTEXT="$(kubectl config current-context 2>/dev/null)" || fail_setup "No current kubectl context is configured."
printf 'Current context: %s\n' "$CONTEXT"
kubectl cluster-info >/dev/null 2>&1 || fail_setup "The current kubectl context is not reachable."

for namespace in "$FRONTEND_NS" "$BACKEND_NS" "$DATABASE_NS"; do
  owner="$(kubectl get namespace "$namespace" -o go-template="{{index .metadata.annotations \"${OWNER_KEY}\"}}" 2>/dev/null)" \
    || fail_setup "Lab namespace '$namespace' is missing; run setup.sh first."
  [[ "$owner" == "$LAB_ID" ]] || fail_setup "Namespace '$namespace' is not owned by this lab."
done

run_check() {
  local title="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    printf "${GREEN}[PASS]${NC} %s\n" "$title"
    PASSED=$((PASSED + 1))
  else
    printf "${RED}[FAIL]${NC} %s\n" "$title"
  fi
}

# Confirm the target listeners work locally before interpreting remote failures.
if ! kubectl exec deployment/frontend-web -n "$FRONTEND_NS" -- wget -qO- -T 3 http://127.0.0.1:8080/ >/dev/null 2>&1 || \
   ! kubectl exec deployment/backend-api -n "$BACKEND_NS" -- wget -qO- -T 3 http://127.0.0.1:8080/ >/dev/null 2>&1 || \
   ! kubectl exec deployment/backend-api -n "$BACKEND_NS" -- wget -qO- -T 3 http://127.0.0.1:8081/ >/dev/null 2>&1 || \
   [[ "$(kubectl exec deployment/database-redis -n "$DATABASE_NS" -- redis-cli ping 2>/dev/null)" != PONG ]]; then
  fail_setup "A local HTTP/Redis listener is not healthy. Fix the fixture before testing NetworkPolicy."
fi

run_check "frontend -> backend:8080 is allowed" \
  kubectl exec deployment/frontend-web -n "$FRONTEND_NS" -- sh -c \
  'wget -qO- -T 3 http://backend-api.ex28-backend.svc.cluster.local:8080/ | grep -qx backend-http-8080'

run_check "backend -> Redis:6379 is allowed" \
  kubectl exec deployment/backend-api -n "$BACKEND_NS" -- \
  nc -z -w 3 database-redis.ex28-database.svc.cluster.local 6379

run_check "frontend -> backend:8081 is blocked" \
  bash -c '! kubectl exec deployment/frontend-web -n "$1" -- wget -qO- -T 3 http://backend-api.ex28-backend.svc.cluster.local:8081/ >/dev/null 2>&1' _ "$FRONTEND_NS"

run_check "frontend -> Redis:6379 is blocked" \
  bash -c '! kubectl exec deployment/frontend-web -n "$1" -- nc -z -w 3 database-redis.ex28-database.svc.cluster.local 6379 >/dev/null 2>&1' _ "$FRONTEND_NS"

run_check "backend -> frontend:8080 is blocked" \
  bash -c '! kubectl exec deployment/backend-api -n "$1" -- wget -qO- -T 3 http://frontend-web.ex28-frontend.svc.cluster.local:8080/ >/dev/null 2>&1' _ "$BACKEND_NS"

run_check "DNS resolves from all three namespaces" bash -c '
  for namespace in "$@"; do
    case "$namespace" in
      ex28-frontend) deployment=frontend-web ;;
      ex28-backend) deployment=backend-api ;;
      ex28-database) deployment=database-redis ;;
    esac
    kubectl exec "deployment/$deployment" -n "$namespace" -- \
      nslookup kubernetes.default.svc.cluster.local >/dev/null 2>&1 || exit 1
  done
' _ "$FRONTEND_NS" "$BACKEND_NS" "$DATABASE_NS"

printf '\nScore: %s/%s\n' "$PASSED" "$TOTAL"
if (( PASSED != TOTAL )); then
  printf '%s\n' "If all blocked-flow checks fail because they CONNECT, the CNI may not enforce NetworkPolicy or egress/ingress rules are too broad."
  printf '%s\n' "If allowed-flow checks fail, inspect selectors, namespace labels, ports, DNS egress, and pod/service readiness."
fi
(( PASSED == TOTAL ))