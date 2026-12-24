#!/usr/bin/env bash
set -uo pipefail

LAB_ID="mock-exam-02"
LAB_LABEL="cka-lab=${LAB_ID}"
STATE_CONFIGMAP="${LAB_ID}-lab-state"
TOTAL=10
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
[[ "$CONTEXT" == kind-* ]] || fail_setup "Refusing to inspect a non-kind context."
kubectl cluster-info >/dev/null 2>&1 || fail_setup "The current kind context is not reachable."
kubectl get configmap "$STATE_CONFIGMAP" -n backend -l "$LAB_LABEL" -o name >/dev/null 2>&1 || fail_setup "Lab state is missing; run setup.sh first."

WORKER="$(kubectl get configmap "$STATE_CONFIGMAP" -n backend -o jsonpath='{.data.worker-node}' 2>/dev/null)" || fail_setup "Lab worker metadata is missing."
CONTROL_PLANE="$(kubectl get configmap "$STATE_CONFIGMAP" -n backend -o jsonpath='{.data.control-plane-node}' 2>/dev/null)" || fail_setup "Lab control-plane metadata is missing."

check_q2() {
  local image revisions
  image="$(kubectl get deployment payment-service -n prod -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].image}' 2>/dev/null)" || return 1
  [[ "$image" == nginx:1.28 ]] || return 1
  kubectl rollout status deployment/payment-service -n prod --timeout=5s >/dev/null 2>&1 || return 1
  revisions="$(kubectl get replicasets -n prod -l app=payment-service -o name 2>/dev/null | wc -l | tr -d ' ')" || return 1
  [[ "$revisions" -ge 2 ]]
}

check_q3() {
  local username_ref password_ref database_ref secret_keys
  secret_keys="$(kubectl get secret db-creds -n apps -o go-template='{{if .data.username}}y{{end}}{{if .data.password}}y{{end}}{{if .data.database}}y{{end}}' 2>/dev/null)" || return 1
  [[ "$secret_keys" == yyy ]] || return 1
  username_ref="$(kubectl get deployment app-deploy -n apps -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].env[?(@.name=="DB_USERNAME")].valueFrom.secretKeyRef.name}' 2>/dev/null)" || return 1
  password_ref="$(kubectl get deployment app-deploy -n apps -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].env[?(@.name=="DB_PASSWORD")].valueFrom.secretKeyRef.name}' 2>/dev/null)" || return 1
  database_ref="$(kubectl get deployment app-deploy -n apps -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].env[?(@.name=="DB_DATABASE")].valueFrom.secretKeyRef.name}' 2>/dev/null)" || return 1
  [[ "$username_ref" == db-creds && "$password_ref" == db-creds && "$database_ref" == db-creds ]] || return 1
  kubectl exec deployment/app-deploy -n apps -- sh -c 'test "$DB_USERNAME" = dbuser && test "$DB_PASSWORD" = secret123 && test "$DB_DATABASE" = appdb' >/dev/null 2>&1
}

check_q4() {
  local desired ready toleration control_plane_pods
  desired="$(kubectl get daemonset monitoring-agent -n monitoring -o jsonpath='{.status.desiredNumberScheduled}' 2>/dev/null)" || return 1
  ready="$(kubectl get daemonset monitoring-agent -n monitoring -o jsonpath='{.status.numberReady}' 2>/dev/null)" || return 1
  toleration="$(kubectl get daemonset monitoring-agent -n monitoring -o jsonpath='{.spec.template.spec.tolerations[?(@.key=="node-role.kubernetes.io/control-plane")].effect}' 2>/dev/null)" || return 1
  [[ "$desired" == 2 && "$ready" == 2 && "$toleration" == NoSchedule ]] || return 1
  control_plane_pods="$(kubectl get pods -n monitoring -l app=monitoring-agent -o jsonpath='{range .items[?(@.spec.nodeName=="'"$CONTROL_PLANE"'")]}{.status.phase}{"\n"}{end}' 2>/dev/null)" || return 1
  [[ "$control_plane_pods" == Running ]]
}

check_q6() {
  local config_value restart_time available
  local -a pods=()
  config_value="$(kubectl get configmap catalog-config -n apps -o go-template='{{index .data "catalog.conf"}}' 2>/dev/null)" || return 1
  [[ "$config_value" == version=2 ]] || return 1
  restart_time="$(kubectl get deployment catalog -n apps -o jsonpath='{.spec.template.metadata.annotations.kubectl\.kubernetes\.io/restartedAt}' 2>/dev/null)" || return 1
  [[ -n "$restart_time" ]] || return 1
  available="$(kubectl get deployment catalog -n apps -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" || return 1
  [[ "$available" == 2 ]] || return 1
  mapfile -t pods < <(kubectl get pods -n apps -l app=catalog -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.metadata.name}{"\n"}{end}' 2>/dev/null | sort)
  (( ${#pods[@]} == 2 )) || return 1
  for pod in "${pods[@]}"; do
    kubectl exec "$pod" -n apps -- grep -qx version=2 /etc/catalog/catalog.conf >/dev/null 2>&1 || return 1
  done
}

check_q7() {
  local critical_value standard_value
  critical_value="$(kubectl get priorityclass critical-workload -o jsonpath='{.value}' 2>/dev/null)" || return 1
  standard_value="$(kubectl get priorityclass standard-workload -o jsonpath='{.value}' 2>/dev/null)" || return 1
  [[ "$critical_value" == 1000 && "$standard_value" == 100 ]] || return 1
  for pod in critical-1 critical-2; do
    [[ "$(kubectl get pod "$pod" -n priority-lab -o jsonpath='{.status.phase}' 2>/dev/null)" == Running ]] || return 1
    [[ "$(kubectl get pod "$pod" -n priority-lab -o jsonpath='{.spec.priorityClassName}' 2>/dev/null)" == critical-workload ]] || return 1
    [[ "$(kubectl get pod "$pod" -n priority-lab -o jsonpath='{.spec.priority}' 2>/dev/null)" == 1000 ]] || return 1
  done
  [[ "$(kubectl get pod standard-1 -n priority-lab -o jsonpath='{.status.phase}' 2>/dev/null)" == Running ]] || return 1
  [[ "$(kubectl get pod standard-1 -n priority-lab -o jsonpath='{.spec.priorityClassName}' 2>/dev/null)" == standard-workload ]] || return 1
  [[ "$(kubectl get pod standard-1 -n priority-lab -o jsonpath='{.spec.priority}' 2>/dev/null)" == 100 ]]
}

check_q8() {
  local type node_port endpoints body
  type="$(kubectl get service legacy-app -n legacy -o jsonpath='{.spec.type}' 2>/dev/null)" || return 1
  node_port="$(kubectl get service legacy-app -n legacy -o jsonpath='{.spec.ports[0].nodePort}' 2>/dev/null)" || return 1
  endpoints="$(kubectl get endpoints legacy-app -n legacy -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null)" || return 1
  [[ "$type" == NodePort && "$node_port" == 30080 && -n "$endpoints" ]] || return 1
  body="$(kubectl exec nodeport-check -n legacy -- wget -qO- --timeout=5 http://legacy-app:3000/ 2>/dev/null)" || return 1
  [[ "$body" == *"legacy service ok"* ]]
}

check_q9() {
  local schedule timezone history suspended
  schedule="$(kubectl get cronjob daily-backup -n ops -o jsonpath='{.spec.schedule}' 2>/dev/null)" || return 1
  timezone="$(kubectl get cronjob daily-backup -n ops -o jsonpath='{.spec.timeZone}' 2>/dev/null)" || return 1
  history="$(kubectl get cronjob daily-backup -n ops -o jsonpath='{.spec.successfulJobsHistoryLimit}' 2>/dev/null)" || return 1
  suspended="$(kubectl get cronjob daily-backup -n ops -o jsonpath='{.spec.suspend}' 2>/dev/null)" || return 1
  [[ "$schedule" == '0 2 * * *' && "$timezone" == Etc/UTC && "$history" == 3 && "$suspended" == false ]]
}

check_q11() {
  local minimum selector healthy expected allowed available worker_selector
  minimum="$(kubectl get pdb web-pdb -n apps -o jsonpath='{.spec.minAvailable}' 2>/dev/null)" || return 1
  selector="$(kubectl get pdb web-pdb -n apps -o jsonpath='{.spec.selector.matchLabels.app}' 2>/dev/null)" || return 1
  healthy="$(kubectl get pdb web-pdb -n apps -o jsonpath='{.status.currentHealthy}' 2>/dev/null)" || return 1
  expected="$(kubectl get pdb web-pdb -n apps -o jsonpath='{.status.expectedPods}' 2>/dev/null)" || return 1
  allowed="$(kubectl get pdb web-pdb -n apps -o jsonpath='{.status.disruptionsAllowed}' 2>/dev/null)" || return 1
  available="$(kubectl get deployment web -n apps -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" || return 1
  worker_selector="$(kubectl get deployment web -n apps -o jsonpath='{.spec.template.spec.nodeSelector.kubernetes\.io/hostname}' 2>/dev/null)" || return 1
  [[ "$minimum" == 8 && "$selector" == app=web && "$healthy" == 10 && "$expected" == 10 && "$allowed" == 2 && "$available" == 10 ]] || return 1
  [[ "$worker_selector" == "$WORKER" ]]
}

check_q13() {
  local enforce warn ready output
  enforce="$(kubectl get namespace restricted -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)" || return 1
  warn="$(kubectl get namespace restricted -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/warn}' 2>/dev/null)" || return 1
  [[ "$enforce" == restricted && "$warn" == restricted ]] || return 1
  ready="$(kubectl get pod restricted-pod -n restricted -o jsonpath='{.status.phase}' 2>/dev/null)" || return 1
  [[ "$ready" == Running ]] || return 1
  if kubectl get pod blocked-pod -n restricted >/dev/null 2>&1; then
    return 1
  fi
  if output="$(kubectl create --dry-run=server -f - 2>&1 <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: mock-exam-02-privileged-probe
  namespace: restricted
spec:
  containers:
    - name: probe
      image: busybox:1.36
      command: ["sh", "-c", "true"]
      securityContext:
        privileged: true
YAML
)"; then
    return 1
  fi
  grep -Eqi 'violates PodSecurity|privileged' <<<"$output"
}

check_q15() {
  local cpu memory minimum_cpu minimum_memory maximum_cpu maximum_memory output
  cpu="$(kubectl get resourcequota batch-jobs-quota -n batch-jobs -o jsonpath='{.spec.hard.requests\.cpu}' 2>/dev/null)" || return 1
  memory="$(kubectl get resourcequota batch-jobs-quota -n batch-jobs -o jsonpath='{.spec.hard.requests\.memory}' 2>/dev/null)" || return 1
  minimum_cpu="$(kubectl get limitrange batch-jobs-limits -n batch-jobs -o jsonpath='{.spec.limits[0].min.cpu}' 2>/dev/null)" || return 1
  minimum_memory="$(kubectl get limitrange batch-jobs-limits -n batch-jobs -o jsonpath='{.spec.limits[0].min.memory}' 2>/dev/null)" || return 1
  maximum_cpu="$(kubectl get limitrange batch-jobs-limits -n batch-jobs -o jsonpath='{.spec.limits[0].max.cpu}' 2>/dev/null)" || return 1
  maximum_memory="$(kubectl get limitrange batch-jobs-limits -n batch-jobs -o jsonpath='{.spec.limits[0].max.memory}' 2>/dev/null)" || return 1
  [[ "$cpu" == 10 && "$memory" == 20Gi && "$minimum_cpu" == 500m && "$minimum_memory" == 256Mi && "$maximum_cpu" == 4 && "$maximum_memory" == 8Gi ]] || return 1
  if output="$(kubectl create --dry-run=server -f - 2>&1 <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: mock-exam-02-limit-probe
  namespace: batch-jobs
spec:
  containers:
    - name: probe
      image: busybox:1.36
      command: ["sh", "-c", "true"]
      resources:
        requests:
          cpu: "5"
          memory: 9Gi
        limits:
          cpu: "5"
          memory: 9Gi
YAML
)"; then
    return 1
  fi
  grep -Eqi 'maximum.*(cpu|memory)|(cpu|memory).*maximum' <<<"$output"
}

run_check() {
  local number="$1" title="$2" function="$3"
  if "$function"; then
    printf "${GREEN}[PASS]${NC} Q%s %s\n" "$number" "$title"
    PASSED=$((PASSED + 1))
  else
    printf "${RED}[FAIL]${NC} Q%s %s — inspect the indicated resource and its observed state.\n" "$number" "$title"
  fi
}

run_check 2 "Deployment rollback to the healthy image" check_q2
run_check 3 "Secret keys consumed without printing values" check_q3
run_check 4 "DaemonSet scheduled on control-plane and worker" check_q4
run_check 6 "ConfigMap update loaded by restarted Pods" check_q6
run_check 7 "PriorityClasses and Pod priority values" check_q7
run_check 8 "NodePort configuration, endpoints, and HTTP" check_q8
run_check 9 "CronJob UTC schedule resumed" check_q9
run_check 11 "PDB availability budget for worker drain" check_q11
run_check 13 "Restricted PSA allows compliant and rejects privileged Pod" check_q13
run_check 15 "Quota and LimitRange reject oversized container" check_q15

printf '\nScore: %s/%s (%s%%)\n' "$PASSED" "$TOTAL" "$((PASSED * 100 / TOTAL))"
printf '%s\n' "Not scored: Q1, Q5, Q10, Q12, Q14; see README.md for manual checks and kind limits."
(( PASSED == TOTAL ))