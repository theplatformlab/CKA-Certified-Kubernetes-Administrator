# Mock Exam 01 Kind Lab

This lab makes the kind-compatible subset of Mock Exam 01 practical. It seeds broken or incomplete state for Q1, Q2, Q3, Q5, Q9, Q10, Q11, Q12, and Q15. The other questions are not counted because a stock kind cluster cannot reproduce their required infrastructure faithfully.

## Run

Use a disposable, single-node kind cluster with no default StorageClass. From the repository root:

```bash
bash mock-exams/mock-1/lab/setup.sh
bash mock-exams/mock-1/lab/verify.sh
bash mock-exams/mock-1/lab/reset.sh
```

`setup.sh` prints the active context, refuses non-`kind-*` contexts, and refuses pre-existing namespaces or conflicting resources. It is safe to run again after successful setup; a rerun leaves your attempted fixes unchanged. `verify.sh` returns nonzero until all nine supported questions pass. `reset.sh` deletes only the namespaces created and annotated by this lab, plus the lab's labeled PVs and StorageClass. Do not put unrelated work in those dedicated namespaces.

Use the solutions in `../../MOCK-EXAM-01-SOLUTIONS.md` for the supported questions. For Q12, also create the manual run as shown in the solution before verifying:

```bash
kubectl create job db-cleanup-manual --from=cronjob/db-cleanup -n ops
```

The verification checks live API state, rollout/readiness, Service endpoints and HTTP response, RBAC authorization, PVC binding and cross-Pod file visibility, StatefulSet Pod DNS and unique PVs, and server-side admission decisions. Quota and Pod Security probes use server-side dry-run and do not leave test Pods behind.

## Prerequisites And Limits

- `kubectl` connected to a disposable kind context (`kind-*`); a default kind installation is recommended. The script refuses other context names and clusters with a default StorageClass.
- Network access from kind nodes to pull `busybox:1.36`, `nginx:1.28`, and `redis:7` if they are not already cached.
- Kubernetes API compatibility target: 1.35.1, the repository's `scripts/init-cluster.sh` default. The exam files identify Kubernetes 1.37. The scripts pass Git Bash syntax checks, but this workspace has not been integration-tested: kind and Docker are unavailable here, and the configured GKE credentials are expired.
- Q5 uses a manually provisioned `fast-rwx` StorageClass backed by a kind-node `hostPath`; it has no dynamic provisioner and is only an approximation for same-node lab practice, not production RWX storage.
- Q9 uses three manually provisioned 10Gi hostPath PVs and requires the cluster to have no default StorageClass. The capacity is Kubernetes metadata; it does not reserve 10Gi of physical disk per volume.
- Q6 requires a NetworkPolicy-enforcing CNI; stock kind networking does not enforce NetworkPolicies. Also, the current Q6 solution manifest does not match the question's requested frontend-to-backend rules, so it is intentionally not scored here.
- Q7 requires metrics-server and working metrics; Q8 requires an Ingress controller and TLS setup. They are intentionally not emulated by object-only checks.
- Q4 and Q13 require real worker maintenance/systemd/kubelet access; Q14 requires API-server audit policy and log configuration. kind containers do not provide a faithful exam setup for these tasks.

## Question Coverage

| Question | Lab treatment | Seeded starting state |
|---|---|---|
| Q1 | Tested | `payments-api` exits because its required config file is not mounted. |
| Q2 | Tested | `web` Service selector does not match the Deployment Pod labels. |
| Q3 | Tested | `staging` exists without the requested Role or RoleBinding. |
| Q4 | Not scored | Requires a worker with protected local database data and a real maintenance workflow. |
| Q5 | Tested with local-storage adaptation | `fast-rwx` and one static 5Gi RWX hostPath PV are provided; PVC and Deployment mount are missing. |
| Q6 | Not scored | Requires a NetworkPolicy-capable CNI; stock kindnet does not enforce policy. |
| Q7 | Not scored | Requires metrics-server and observable CPU metrics. |
| Q8 | Not scored | Requires an Ingress controller and usable TLS termination. |
| Q9 | Tested with local-storage adaptation | Three static 10Gi hostPath PVs are available; Service and StatefulSet are missing. |
| Q10 | Tested | `team-a` has no quota or LimitRange. |
| Q11 | Tested | `restricted` has no Pod Security labels. |
| Q12 | Tested | `ops` has no CronJob; the learner creates its manual Job. |
| Q13 | Not scored | Requires stopping/restarting kubelet on a real worker and access to systemd/journal. |
| Q14 | Not scored | Requires configured API-server audit policy and accessible audit logs. |
| Q15 | Tested | `batch` has no Job. |

## Reset Behavior

The reset deletes the dedicated namespaces only if they carry this lab's ownership annotation. It never deletes or modifies the global `default` namespace. PVs, the lab StorageClass, and namespace contents created while solving the lab are removed. HostPath directories remain inside kind node containers; delete the disposable kind cluster to remove that data as well.