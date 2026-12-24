#!/usr/bin/env bash
set -euo pipefail

LAB_ID="mock-exam-02"
LAB_LABEL="cka-lab=${LAB_ID}"
LAB_OWNER="$LAB_ID"
STATE_CONFIGMAP="${LAB_ID}-lab-state"
NAMESPACES=(backend frontend prod apps monitoring legacy ops priority-lab batch-jobs restricted crd-lab)
LAB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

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
[[ "$CONTEXT" == kind-* ]] || die "Refusing to modify a non-kind context. Select a disposable kind context first."
kubectl cluster-info >/dev/null 2>&1 || die "The current kind context is not reachable."

READY_NODES="$(kubectl get nodes --no-headers 2>/dev/null | awk '$2 == "Ready" { count++ } END { print count+0 }')"
(( READY_NODES >= 2 )) || die "This lab requires a Ready control-plane node and at least one Ready worker. See kind-config.yaml."
CONTROL_PLANE="$(kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath='{.items[0].metadata.name}')"
WORKER="$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].metadata.name}')"
[[ -n "$CONTROL_PLANE" && -n "$WORKER" ]] || die "Could not identify both the control-plane node and a worker."

if kubectl get configmap "$STATE_CONFIGMAP" -n backend -l "$LAB_LABEL" -o name 2>/dev/null | grep -q .; then
  info "The lab is already initialized. Leaving learner changes untouched."
  printf 'Run: %s\n' "$LAB_DIR/verify.sh"
  exit 0
fi

WORKER_UNSCHEDULABLE="$(kubectl get node "$WORKER" -o jsonpath='{.spec.unschedulable}')"
[[ "$WORKER_UNSCHEDULABLE" != true ]] || die "Worker '$WORKER' is already cordoned; use a clean kind cluster."

for namespace in "${NAMESPACES[@]}"; do
  if kubectl get namespace "$namespace" >/dev/null 2>&1; then
    owner="$(kubectl get namespace "$namespace" -o jsonpath='{.metadata.annotations.cka-lab\.theplatformlab\.io/owner}' 2>/dev/null || true)"
    [[ "$owner" == "$LAB_OWNER" ]] || die "Namespace '$namespace' already exists and is not owned by this lab. Use a fresh disposable kind cluster."
  fi
done

assert_owned_or_absent() {
  local kind="$1" name="$2" namespace="${3:-}" current
  local -a scope=()
  [[ -z "$namespace" ]] || scope=(-n "$namespace")
  if kubectl get "$kind" "$name" "${scope[@]}" >/dev/null 2>&1; then
    current="$(kubectl get "$kind" "$name" "${scope[@]}" -l "$LAB_LABEL" -o name 2>/dev/null || true)"
    [[ -n "$current" ]] || die "${kind}/${name} already exists outside this lab. Refusing to overwrite it."
  fi
}

assert_owned_or_absent deployment web-ui frontend
assert_owned_or_absent service web-ui frontend
assert_owned_or_absent pod network-check backend
assert_owned_or_absent deployment payment-service prod
assert_owned_or_absent deployment app-deploy apps
assert_owned_or_absent configmap catalog-config apps
assert_owned_or_absent deployment catalog apps
assert_owned_or_absent daemonset monitoring-agent monitoring
assert_owned_or_absent deployment legacy-app legacy
assert_owned_or_absent service legacy-app legacy
assert_owned_or_absent pod nodeport-check legacy
assert_owned_or_absent deployment web apps
assert_owned_or_absent priorityclass critical-workload
assert_owned_or_absent priorityclass standard-workload
assert_owned_or_absent crd databases.example.com

for namespace in "${NAMESPACES[@]}"; do
  if ! kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl create namespace "$namespace" >/dev/null
    kubectl annotate namespace "$namespace" \
      cka-lab.theplatformlab.io/owner="$LAB_OWNER" --overwrite >/dev/null
  fi
done

kubectl apply -f "$LAB_DIR/database-crd.yaml"
kubectl wait --for=condition=Established crd/databases.example.com --timeout=60s >/dev/null

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web-ui
  namespace: frontend
  labels:
    app: web-ui
    cka-lab: mock-exam-02
spec:
  replicas: 1
  selector:
    matchLabels:
      app: web-ui
  template:
    metadata:
      labels:
        app: web-ui
        cka-lab: mock-exam-02
    spec:
      containers:
        - name: web
          image: busybox:1.36
          command:
            - sh
            - -c
            - mkdir -p /www; printf 'mock exam 2 web ui\n' > /www/index.html; exec httpd -f -p 3000 -h /www
          ports:
            - name: http
              containerPort: 3000
---
apiVersion: v1
kind: Service
metadata:
  name: web-ui
  namespace: frontend
  labels:
    cka-lab: mock-exam-02
spec:
  selector:
    app: web-ui-service
  ports:
    - name: http
      port: 3000
      targetPort: 3000
---
apiVersion: v1
kind: Pod
metadata:
  name: network-check
  namespace: backend
  labels:
    cka-lab: mock-exam-02
spec:
  containers:
    - name: check
      image: busybox:1.36
      command: ["sh", "-c", "sleep 3600"]
YAML

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: payment-service
  namespace: prod
  labels:
    app: payment-service
    cka-lab: mock-exam-02
spec:
  replicas: 1
  revisionHistoryLimit: 5
  selector:
    matchLabels:
      app: payment-service
  template:
    metadata:
      labels:
        app: payment-service
        cka-lab: mock-exam-02
    spec:
      containers:
        - name: app
          image: nginx:1.28
YAML
kubectl rollout status deployment/payment-service -n prod --timeout=180s >/dev/null
kubectl set image deployment/payment-service app=nginx:mock-exam-02-bad-image -n prod >/dev/null

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: app-deploy
  namespace: apps
  labels:
    app: app-deploy
    cka-lab: mock-exam-02
spec:
  replicas: 1
  selector:
    matchLabels:
      app: app-deploy
  template:
    metadata:
      labels:
        app: app-deploy
        cka-lab: mock-exam-02
    spec:
      containers:
        - name: app
          image: busybox:1.36
          command: ["sh", "-c", "sleep 3600"]
YAML

kubectl apply -f - <<'YAML'
apiVersion: v1
kind: ConfigMap
metadata:
  name: catalog-config
  namespace: apps
  labels:
    cka-lab: mock-exam-02
data:
  catalog.conf: "version=1"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: catalog
  namespace: apps
  labels:
    app: catalog
    cka-lab: mock-exam-02
spec:
  replicas: 2
  selector:
    matchLabels:
      app: catalog
  template:
    metadata:
      labels:
        app: catalog
        cka-lab: mock-exam-02
    spec:
      containers:
        - name: app
          image: busybox:1.36
          command: ["sh", "-c", "sleep 3600"]
          volumeMounts:
            - name: catalog-config
              mountPath: /etc/catalog
              readOnly: true
      volumes:
        - name: catalog-config
          configMap:
            name: catalog-config
YAML
kubectl rollout status deployment/catalog -n apps --timeout=180s >/dev/null
kubectl patch configmap catalog-config -n apps --type=merge \
  -p '{"data":{"catalog.conf":"version=2"}}' >/dev/null

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: monitoring-agent
  namespace: monitoring
  labels:
    app: monitoring-agent
    cka-lab: mock-exam-02
spec:
  selector:
    matchLabels:
      app: monitoring-agent
  template:
    metadata:
      labels:
        app: monitoring-agent
        cka-lab: mock-exam-02
    spec:
      nodeSelector:
        kubernetes.io/os: linux
      containers:
        - name: agent
          image: busybox:1.36
          command: ["sh", "-c", "sleep 3600"]
YAML

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: legacy-app
  namespace: legacy
  labels:
    app: legacy
    cka-lab: mock-exam-02
spec:
  replicas: 2
  selector:
    matchLabels:
      app: legacy
  template:
    metadata:
      labels:
        app: legacy
        cka-lab: mock-exam-02
    spec:
      containers:
        - name: web
          image: busybox:1.36
          command:
            - sh
            - -c
            - mkdir -p /www; printf 'legacy service ok\n' > /www/index.html; exec httpd -f -p 3000 -h /www
          ports:
            - name: http
              containerPort: 3000
---
apiVersion: v1
kind: Pod
metadata:
  name: nodeport-check
  namespace: legacy
  labels:
    cka-lab: mock-exam-02
spec:
  containers:
    - name: check
      image: busybox:1.36
      command: ["sh", "-c", "sleep 3600"]
YAML

kubectl apply -f - <<YAML
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  namespace: apps
  labels:
    app: web
    cka-lab: mock-exam-02
spec:
  replicas: 10
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
        cka-lab: mock-exam-02
    spec:
      nodeSelector:
        kubernetes.io/hostname: ${WORKER}
      containers:
        - name: web
          image: nginx:1.28
          ports:
            - name: http
              containerPort: 80
YAML

kubectl rollout status deployment/web-ui -n frontend --timeout=180s >/dev/null
kubectl rollout status deployment/app-deploy -n apps --timeout=180s >/dev/null
kubectl rollout status deployment/legacy-app -n legacy --timeout=180s >/dev/null
kubectl rollout status deployment/web -n apps --timeout=240s >/dev/null
kubectl rollout status daemonset/monitoring-agent -n monitoring --timeout=180s >/dev/null
kubectl wait --for=condition=Ready pod/network-check -n backend --timeout=180s >/dev/null
kubectl wait --for=condition=Ready pod/nodeport-check -n legacy --timeout=180s >/dev/null

kubectl create configmap "$STATE_CONFIGMAP" -n backend \
  --from-literal=worker-node="$WORKER" \
  --from-literal=control-plane-node="$CONTROL_PLANE" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl label configmap "$STATE_CONFIGMAP" -n backend cka-lab=mock-exam-02 --overwrite >/dev/null

info "Mock Exam 02 kind lab initialized with control-plane '${CONTROL_PLANE}' and worker '${WORKER}'."
printf '%s\n' \
  "Seeded: Q1 cross-namespace Service selector mismatch for manual DNS diagnosis; Q2 faulty image revision; Q3 Deployment without Secret env; Q4 DaemonSet missing control-plane toleration;" \
  "        Q6 updated ConfigMap awaiting rollout; Q7 empty PriorityClass/Pod state; Q8 NodePort Service missing; Q9 CronJob missing;" \
  "        Q11 ten web replicas without PDB; Q13 unlabeled restricted namespace; Q15 namespace without quota/LimitRange." \
  "Not scored: Q1, Q5, Q10, Q12, Q14 (see README for limits)." \
  "Verify: bash ${LAB_DIR}/verify.sh" \
  "Reset:  bash ${LAB_DIR}/reset.sh"