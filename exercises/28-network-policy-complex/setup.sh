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

info() { printf "${GREEN}[INFO]${NC} %s\n" "$*"; }

command -v kubectl >/dev/null 2>&1 || die "kubectl is required."
CONTEXT="$(kubectl config current-context 2>/dev/null)" || die "No current kubectl context is configured."
printf 'Current context: %s\n' "$CONTEXT"
kubectl cluster-info >/dev/null 2>&1 || die "The current kubectl context is not reachable."

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    owner="$(kubectl get namespace "$namespace" -o go-template="{{index .metadata.annotations \"${OWNER_KEY}\"}}" 2>/dev/null || true)"
    [[ "$owner" == "$LAB_ID" ]] || die "Namespace '$namespace' already exists and is not owned by this lab. Choose a clean cluster."
  fi
done

for namespace in "${NAMESPACES[@]}"; do
  if ! kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl create namespace "$namespace" >/dev/null
    kubectl label namespace "$namespace" cka-lab="$LAB_ID" --overwrite >/dev/null
    kubectl annotate namespace "$namespace" "$OWNER_KEY=$LAB_ID" --overwrite >/dev/null
  fi
done

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: frontend-web
  namespace: ex28-frontend
  labels:
    cka-lab: exercise-28
spec:
  replicas: 1
  selector:
    matchLabels:
      app: frontend-web
  template:
    metadata:
      labels:
        app: frontend-web
        tier: frontend
        cka-lab: exercise-28
    spec:
      containers:
        - name: client-and-http
          image: busybox:1.36
          command:
            - sh
            - -c
            - mkdir -p /www; printf 'frontend-http-8080\n' > /www/index.html; exec httpd -f -p 8080 -h /www
          ports:
            - name: http
              containerPort: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: frontend-web
  namespace: ex28-frontend
  labels:
    cka-lab: exercise-28
spec:
  selector:
    app: frontend-web
  ports:
    - name: http
      port: 8080
      targetPort: 8080
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: backend-api
  namespace: ex28-backend
  labels:
    cka-lab: exercise-28
spec:
  replicas: 1
  selector:
    matchLabels:
      app: backend-api
  template:
    metadata:
      labels:
        app: backend-api
        tier: backend
        cka-lab: exercise-28
    spec:
      containers:
        - name: http
          image: busybox:1.36
          command:
            - sh
            - -c
            - mkdir -p /www-8080 /www-8081; printf 'backend-http-8080\n' > /www-8080/index.html; printf 'backend-http-8081\n' > /www-8081/index.html; httpd -f -p 8080 -h /www-8080 & httpd -f -p 8081 -h /www-8081 & wait
          ports:
            - name: http-allowed
              containerPort: 8080
            - name: http-denied
              containerPort: 8081
---
apiVersion: v1
kind: Service
metadata:
  name: backend-api
  namespace: ex28-backend
  labels:
    cka-lab: exercise-28
spec:
  selector:
    app: backend-api
  ports:
    - name: http-allowed
      port: 8080
      targetPort: 8080
    - name: http-denied
      port: 8081
      targetPort: 8081
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: database-redis
  namespace: ex28-database
  labels:
    cka-lab: exercise-28
spec:
  replicas: 1
  selector:
    matchLabels:
      app: database-redis
  template:
    metadata:
      labels:
        app: database-redis
        tier: database
        cka-lab: exercise-28
    spec:
      containers:
        - name: redis
          image: redis:7.4-alpine
          args: ["--save", "", "--appendonly", "no"]
          ports:
            - name: redis
              containerPort: 6379
---
apiVersion: v1
kind: Service
metadata:
  name: database-redis
  namespace: ex28-database
  labels:
    cka-lab: exercise-28
spec:
  selector:
    app: database-redis
  ports:
    - name: redis
      port: 6379
      targetPort: 6379
YAML

for workload in frontend-web:ex28-frontend backend-api:ex28-backend database-redis:ex28-database; do
  deployment="${workload%%:*}"
  namespace="${workload##*:}"
  kubectl rollout status "deployment/$deployment" -n "$namespace" --timeout=180s >/dev/null
done

kubectl exec deployment/frontend-web -n ex28-frontend -- \
  wget -qO- -T 5 http://backend-api.ex28-backend.svc.cluster.local:8080/ | grep -qx backend-http-8080 \
  || die "Baseline frontend -> backend:8080 failed; check CNI, Services, and workload readiness."
kubectl exec deployment/frontend-web -n ex28-frontend -- \
  wget -qO- -T 5 http://backend-api.ex28-backend.svc.cluster.local:8081/ | grep -qx backend-http-8081 \
  || die "Baseline frontend -> backend:8081 failed; check CNI, Services, and workload readiness."
kubectl exec deployment/backend-api -n ex28-backend -- \
  nc -z -w 5 database-redis.ex28-database.svc.cluster.local 6379 \
  || die "Baseline backend -> Redis:6379 failed; check CNI, Services, and workload readiness."
kubectl exec deployment/database-redis -n ex28-database -- redis-cli ping 2>/dev/null | grep -qx PONG \
  || die "Redis does not answer PING on port 6379."

info "Baseline is ready: backend HTTP answers on 8080 and 8081; Redis answers on 6379."
printf '%s\n' \
  "Namespaces: ${NAMESPACES[*]}" \
  "Next: apply the NetworkPolicies in Exercise 28, then run bash exercises/28-network-policy-complex/verify.sh" \
  "Cleanup: bash exercises/28-network-policy-complex/reset.sh"