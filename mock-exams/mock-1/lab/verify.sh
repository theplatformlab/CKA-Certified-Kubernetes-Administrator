#!/usr/bin/env bash
set -uo pipefail

LAB_ID="mock-exam-01"
LAB_LABEL="cka-lab=${LAB_ID}"
STATE_CONFIGMAP="${LAB_ID}-lab-state"
TOTAL=9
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
kubectl get configmap "$STATE_CONFIGMAP" -n prod -l "$LAB_LABEL" -o name >/dev/null 2>&1 || fail_setup "Lab state is missing; run setup.sh first."

check_q1() {
  local value config_name mount_path pod_value
  value="$(kubectl get configmap payments-api-config -n prod -o go-template='{{index .data "app.env"}}' 2>/dev/null)" || return 1
  [[ "$value" == *"DB_HOST=postgres.prod.svc.cluster.local"* ]] || return 1
  config_name="$(kubectl get deployment payments-api -n prod -o jsonpath='{.spec.template.spec.volumes[?(@.name=="app-config")].configMap.name}' 2>/dev/null)" || return 1
  mount_path="$(kubectl get deployment payments-api -n prod -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].volumeMounts[?(@.name=="app-config")].mountPath}' 2>/dev/null)" || return 1
  [[ "$config_name" == payments-api-config && "$mount_path" == /etc/app ]] || return 1
  kubectl rollout status deployment/payments-api -n prod --timeout=5s >/dev/null 2>&1 || return 1
  pod_value="$(kubectl exec -n prod deployment/payments-api -- cat /etc/app/app.env 2>/dev/null)" || return 1
  [[ "$pod_value" == *"DB_HOST=postgres.prod.svc.cluster.local"* ]]
}

check_q2() {
  local selector endpoints
  selector="$(kubectl get service web -n dev -o jsonpath='{.spec.selector.app}' 2>/dev/null)" || return 1
  [[ "$selector" == web ]] || return 1
  endpoints="$(kubectl get endpoints web -n dev -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null)" || return 1
  [[ -n "$endpoints" ]] || return 1
  kubectl exec web-check -n dev -- wget -qO- --timeout=5 http://web/ >/dev/null 2>&1
}

check_q3() {
  local staging_pods staging_deployments default_pods cluster_pods
  staging_pods="$(kubectl auth can-i list pods -n staging --as=dev-user 2>/dev/null)" || return 1
  staging_deployments="$(kubectl auth can-i list deployments.apps -n staging --as=dev-user 2>/dev/null)" || return 1
  default_pods="$(kubectl auth can-i list pods -n default --as=dev-user 2>/dev/null)" || return 1
  cluster_pods="$(kubectl auth can-i list pods --all-namespaces --as=dev-user 2>/dev/null)" || return 1
  [[ "$staging_pods" == yes && "$staging_deployments" == yes && "$default_pods" == no && "$cluster_pods" == no ]]
}

check_q5() {
  local provisioner pvc_phase access_mode capacity mount_path ready
  local -a app_pods=()
  provisioner="$(kubectl get storageclass fast-rwx -o jsonpath='{.provisioner}' 2>/dev/null)" || return 1
  [[ "$provisioner" == kubernetes.io/no-provisioner ]] || return 1
  pvc_phase="$(kubectl get pvc db-storage -n data -o jsonpath='{.status.phase}' 2>/dev/null)" || return 1
  access_mode="$(kubectl get pvc db-storage -n data -o jsonpath='{.spec.accessModes[0]}' 2>/dev/null)" || return 1
  capacity="$(kubectl get pvc db-storage -n data -o jsonpath='{.spec.resources.requests.storage}' 2>/dev/null)" || return 1
  mount_path="$(kubectl get deployment db-app -n data -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].volumeMounts[?(@.name=="data")].mountPath}' 2>/dev/null)" || return 1
  ready="$(kubectl get deployment db-app -n data -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" || return 1
  [[ "$pvc_phase" == Bound && "$access_mode" == ReadWriteMany && "$capacity" == 5Gi && "$mount_path" == /data && "$ready" == 2 ]] || return 1
  mapfile -t app_pods < <(kubectl get pods -n data -l app=db-app -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | sort)
  (( ${#app_pods[@]} >= 2 )) || return 1
  kubectl exec -n data "${app_pods[0]}" -- sh -c 'printf "shared-volume-ok\n" > /data/.cka-mock-exam-01-verify' >/dev/null 2>&1 || return 1
  kubectl exec -n data "${app_pods[1]}" -- grep -qx shared-volume-ok /data/.cka-mock-exam-01-verify >/dev/null 2>&1
}

check_q9() {
  local replicas service_name cluster_ip ready claim phase volume pod_phase mount_path dns_output
  local -a volumes=()
  replicas="$(kubectl get statefulset redis-cluster -n db -o jsonpath='{.spec.replicas}' 2>/dev/null)" || return 1
  service_name="$(kubectl get statefulset redis-cluster -n db -o jsonpath='{.spec.serviceName}' 2>/dev/null)" || return 1
  cluster_ip="$(kubectl get service redis-cluster -n db -o jsonpath='{.spec.clusterIP}' 2>/dev/null)" || return 1
  ready="$(kubectl get statefulset redis-cluster -n db -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" || return 1
  [[ "$replicas" == 3 && "$service_name" == redis-cluster && "$cluster_ip" == None && "$ready" == 3 ]] || return 1
  mount_path="$(kubectl get statefulset redis-cluster -n db -o jsonpath='{.spec.template.spec.containers[?(@.name=="redis")].volumeMounts[?(@.name=="data")].mountPath}' 2>/dev/null)" || return 1
  [[ "$mount_path" == /data ]] || return 1
  for ordinal in 0 1 2; do
    claim="data-redis-cluster-${ordinal}"
    phase="$(kubectl get pvc "$claim" -n db -o jsonpath='{.status.phase}' 2>/dev/null)" || return 1
    volume="$(kubectl get pvc "$claim" -n db -o jsonpath='{.spec.volumeName}' 2>/dev/null)" || return 1
    [[ "$phase" == Bound && "$volume" == "${LAB_ID}-q9-"* ]] || return 1
    volumes+=("$volume")
    pod_phase="$(kubectl get pod "redis-cluster-${ordinal}" -n db -o jsonpath='{.status.phase}' 2>/dev/null)" || return 1
    [[ "$pod_phase" == Running ]] || return 1
    dns_output="$(kubectl exec redis-dns-check -n db -- nslookup "redis-cluster-${ordinal}.redis-cluster.db.svc.cluster.local" 2>&1)" || return 1
    [[ "$dns_output" == *"Address"* ]] || return 1
  done
  [[ "$(printf '%s\n' "${volumes[@]}" | sort -u | wc -l | tr -d ' ')" == 3 ]]
}

check_q10() {
  local cpu memory minimum_cpu minimum_memory output
  cpu="$(kubectl get resourcequota team-a-quota -n team-a -o jsonpath='{.spec.hard.requests\.cpu}' 2>/dev/null)" || return 1
  memory="$(kubectl get resourcequota team-a-quota -n team-a -o jsonpath='{.spec.hard.requests\.memory}' 2>/dev/null)" || return 1
  minimum_cpu="$(kubectl get limitrange team-a-minimums -n team-a -o jsonpath='{.spec.limits[0].min.cpu}' 2>/dev/null)" || return 1
  minimum_memory="$(kubectl get limitrange team-a-minimums -n team-a -o jsonpath='{.spec.limits[0].min.memory}' 2>/dev/null)" || return 1
  [[ "$cpu" == 4 && "$memory" == 8Gi && "$minimum_cpu" == 100m && "$minimum_memory" == 128Mi ]] || return 1
  if output="$(kubectl create --dry-run=server -f - 2>&1 <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: mock-exam-01-quota-probe
  namespace: team-a
spec:
  containers:
    - name: probe
      image: busybox:1.36
      command: ["sh", "-c", "true"]
      resources:
        requests:
          cpu: "5"
          memory: 9Gi
YAML
)"; then
    return 1
  fi
  grep -qi 'exceeded quota' <<<"$output"
}

check_q11() {
  local enforce audit output
  enforce="$(kubectl get namespace restricted -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)" || return 1
  audit="$(kubectl get namespace restricted -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/audit}' 2>/dev/null)" || return 1
  [[ "$enforce" == restricted && "$audit" == baseline ]] || return 1
  if output="$(kubectl create --dry-run=server -f - 2>&1 <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: mock-exam-01-privileged-probe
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

check_q12() {
  local schedule policy backoff image commandline completed
  schedule="$(kubectl get cronjob db-cleanup -n ops -o jsonpath='{.spec.schedule}' 2>/dev/null)" || return 1
  policy="$(kubectl get cronjob db-cleanup -n ops -o jsonpath='{.spec.concurrencyPolicy}' 2>/dev/null)" || return 1
  backoff="$(kubectl get cronjob db-cleanup -n ops -o jsonpath='{.spec.jobTemplate.spec.backoffLimit}' 2>/dev/null)" || return 1
  image="$(kubectl get cronjob db-cleanup -n ops -o jsonpath='{.spec.jobTemplate.spec.template.spec.containers[0].image}' 2>/dev/null)" || return 1
  commandline="$(kubectl get cronjob db-cleanup -n ops -o jsonpath='{.spec.jobTemplate.spec.template.spec.containers[0].command[*]}' 2>/dev/null)" || return 1
  [[ "$schedule" == '*/5 * * * *' && "$policy" == Forbid && "$backoff" == 2 && "$image" == busybox* ]] || return 1
  [[ "$commandline" == *'echo cleanup'* && "$commandline" == *date* ]] || return 1
  kubectl wait --for=condition=complete job/db-cleanup-manual -n ops --timeout=5s >/dev/null 2>&1 || return 1
  completed="$(kubectl get job db-cleanup-manual -n ops -o jsonpath='{.status.succeeded}' 2>/dev/null)" || return 1
  [[ "$completed" == 1 ]]
}

check_q15() {
  local completions parallelism succeeded restart_policy image commandline pods
  completions="$(kubectl get job date-report -n batch -o jsonpath='{.spec.completions}' 2>/dev/null)" || return 1
  parallelism="$(kubectl get job date-report -n batch -o jsonpath='{.spec.parallelism}' 2>/dev/null)" || return 1
  succeeded="$(kubectl get job date-report -n batch -o jsonpath='{.status.succeeded}' 2>/dev/null)" || return 1
  restart_policy="$(kubectl get job date-report -n batch -o jsonpath='{.spec.template.spec.restartPolicy}' 2>/dev/null)" || return 1
  image="$(kubectl get job date-report -n batch -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null)" || return 1
  commandline="$(kubectl get job date-report -n batch -o jsonpath='{.spec.template.spec.containers[0].command[*]}' 2>/dev/null)" || return 1
  [[ "$completions" == 3 && "$parallelism" == 1 && "$succeeded" == 3 && "$restart_policy" == Never && "$image" == busybox* ]] || return 1
  [[ "$commandline" == *'sleep 5'* && "$commandline" == *date* ]] || return 1
  pods="$(kubectl get pods -n batch -l job-name=date-report -o jsonpath='{range .items[*]}{.status.phase}{"\n"}{end}' 2>/dev/null | grep -c '^Succeeded$' || true)"
  [[ "$pods" -eq 3 ]]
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

run_check 1 "CrashLoopBackOff config repair" check_q1
run_check 2 "Service selector and HTTP endpoint" check_q2
run_check 3 "Namespace-scoped RBAC" check_q3
run_check 5 "RWX claim and cross-pod shared storage" check_q5
run_check 9 "StatefulSet identity and per-pod storage" check_q9
run_check 10 "Quota, LimitRange, and admission rejection" check_q10
run_check 11 "Pod Security Admission rejection" check_q11
run_check 12 "CronJob configuration and manual completion" check_q12
run_check 15 "Job completions and successful Pods" check_q15

printf '\nScore: %s/%s (%s%%)\n' "$PASSED" "$TOTAL" "$((PASSED * 100 / TOTAL))"
printf '%s\n' "Not scored: Q4, Q6, Q7, Q8, Q13, Q14; see README.md for environment prerequisites."
(( PASSED == TOTAL ))