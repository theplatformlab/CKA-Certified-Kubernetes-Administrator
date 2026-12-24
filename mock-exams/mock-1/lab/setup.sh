#!/usr/bin/env bash
set -euo pipefail

LAB_ID="mock-exam-01"
LAB_LABEL="cka-lab=${LAB_ID}"
LAB_OWNER="${LAB_ID}"
STATE_CONFIGMAP="${LAB_ID}-lab-state"
NAMESPACES=(prod dev staging data db team-a restricted ops batch)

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
(( READY_NODES > 0 )) || die "No Ready kind nodes were found."

if kubectl get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null | grep -qx 'true'; then
  die "This lab expects vanilla kind with no default StorageClass; a default class could capture Question 9 claims."
fi

if kubectl get configmap "$STATE_CONFIGMAP" -n prod -l "$LAB_LABEL" -o name 2>/dev/null | grep -q .; then
  info "The lab is already initialized. Leaving learner changes untouched."
  printf 'Run: %s\n' "$(dirname "$0")/verify.sh"
  exit 0
fi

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

assert_owned_or_absent deployment payments-api prod
assert_owned_or_absent deployment web dev
assert_owned_or_absent service web dev
assert_owned_or_absent pod web-check dev
assert_owned_or_absent deployment db-app data
assert_owned_or_absent pod redis-dns-check db
assert_owned_or_absent pod storage-permissions db
assert_owned_or_absent storageclass fast-rwx
assert_owned_or_absent pv "${LAB_ID}-q5-rwx"
for ordinal in 0 1 2; do
  assert_owned_or_absent pv "${LAB_ID}-q9-${ordinal}"
done

NODE_NAME="$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')"
[[ -n "$NODE_NAME" ]] || die "Could not determine a kind node for local static volumes."

for namespace in "${NAMESPACES[@]}"; do
  if ! kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl create namespace "$namespace" >/dev/null
    kubectl annotate namespace "$namespace" \
      cka-lab.theplatformlab.io/owner="$LAB_OWNER" --overwrite >/dev/null
  fi
done

kubectl apply -f - <<YAML
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: fast-rwx
  labels:
    cka-lab: mock-exam-01
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
---
apiVersion: v1
kind: PersistentVolume
metadata:
  name: mock-exam-01-q5-rwx
  labels:
    cka-lab: mock-exam-01
spec:
  capacity:
    storage: 5Gi
  volumeMode: Filesystem
  accessModes:
    - ReadWriteMany
  persistentVolumeReclaimPolicy: Retain
  storageClassName: fast-rwx
  hostPath:
    path: /var/local/cka-mock-exam-01/q5-rwx
    type: DirectoryOrCreate
  nodeAffinity:
    required:
      nodeSelectorTerms:
        - matchExpressions:
            - key: kubernetes.io/hostname
              operator: In
              values:
                - ${NODE_NAME}
YAML

for ordinal in 0 1 2; do
  kubectl apply -f - <<YAML
apiVersion: v1
kind: PersistentVolume
metadata:
  name: ${LAB_ID}-q9-${ordinal}
  labels:
    cka-lab: mock-exam-01
spec:
  capacity:
    storage: 10Gi
  volumeMode: Filesystem
  accessModes:
    - ReadWriteOnce
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  hostPath:
    path: /var/local/cka-mock-exam-01/q9-${ordinal}
    type: DirectoryOrCreate
  nodeAffinity:
    required:
      nodeSelectorTerms:
        - matchExpressions:
            - key: kubernetes.io/hostname
              operator: In
              values:
                - ${NODE_NAME}
YAML
done

kubectl apply -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: storage-permissions
  namespace: db
  labels:
    cka-lab: mock-exam-01
spec:
  nodeName: ${NODE_NAME}
  restartPolicy: Never
  containers:
    - name: prepare
      image: busybox:1.36
      command:
        - sh
        - -c
        - set -e; mkdir -p /node-data/q5-rwx /node-data/q9-0 /node-data/q9-1 /node-data/q9-2; chmod 0777 /node-data/q5-rwx /node-data/q9-0 /node-data/q9-1 /node-data/q9-2
      volumeMounts:
        - name: node-data
          mountPath: /node-data
  volumes:
    - name: node-data
      hostPath:
        path: /var/local/cka-mock-exam-01
        type: DirectoryOrCreate
YAML
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/storage-permissions -n db --timeout=180s >/dev/null
kubectl delete pod storage-permissions -n db --wait=true >/dev/null

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: payments-api
  namespace: prod
  labels:
    app: payments-api
    cka-lab: mock-exam-01
spec:
  replicas: 1
  selector:
    matchLabels:
      app: payments-api
  template:
    metadata:
      labels:
        app: payments-api
        cka-lab: mock-exam-01
    spec:
      containers:
        - name: app
          image: busybox:1.36
          command:
            - sh
            - -c
            - test -f /etc/app/app.env && grep -qx 'DB_HOST=postgres.prod.svc.cluster.local' /etc/app/app.env && exec sleep 3600 || { echo 'required app config is missing or invalid' >&2; exit 1; }
YAML

kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  namespace: dev
  labels:
    app: web
    cka-lab: mock-exam-01
spec:
  replicas: 1
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
        cka-lab: mock-exam-01
    spec:
      containers:
        - name: nginx
          image: nginx:1.28
          ports:
            - name: http
              containerPort: 80
---
apiVersion: v1
kind: Service
metadata:
  name: web
  namespace: dev
  labels:
    cka-lab: mock-exam-01
spec:
  selector:
    app: web-service
  ports:
    - name: http
      port: 80
      targetPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: web-check
  namespace: dev
  labels:
    cka-lab: mock-exam-01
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
  name: db-app
  namespace: data
  labels:
    app: db-app
    cka-lab: mock-exam-01
spec:
  replicas: 2
  selector:
    matchLabels:
      app: db-app
  template:
    metadata:
      labels:
        app: db-app
        cka-lab: mock-exam-01
    spec:
      containers:
        - name: app
          image: busybox:1.36
          command: ["sh", "-c", "sleep 3600"]
YAML

kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: redis-dns-check
  namespace: db
  labels:
    cka-lab: mock-exam-01
spec:
  containers:
    - name: check
      image: busybox:1.36
      command: ["sh", "-c", "sleep 3600"]
YAML

kubectl rollout status deployment/web -n dev --timeout=180s >/dev/null
kubectl rollout status deployment/db-app -n data --timeout=180s >/dev/null
kubectl wait --for=condition=Ready pod/web-check -n dev --timeout=180s >/dev/null
kubectl wait --for=condition=Ready pod/redis-dns-check -n db --timeout=180s >/dev/null

kubectl create configmap "$STATE_CONFIGMAP" -n prod \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl label configmap "$STATE_CONFIGMAP" -n prod cka-lab=mock-exam-01 --overwrite >/dev/null

info "Mock Exam 01 kind lab initialized on node '${NODE_NAME}'."
printf '%s\n' \
  "Seeded: Q1 broken payments-api config; Q2 mismatched web Service selector; Q3 empty staging RBAC;" \
  "        Q5 fast-rwx static local backend; Q9 static local PVs; Q10 empty team-a; Q11 unlabeled restricted namespace;" \
  "        Q12 empty ops; Q15 empty batch." \
  "Not simulated: Q4, Q6, Q7, Q8, Q13, Q14 (see README for kind limitations)." \
  "Verify: bash $(dirname "$0")/verify.sh" \
  "Reset:  bash $(dirname "$0")/reset.sh"