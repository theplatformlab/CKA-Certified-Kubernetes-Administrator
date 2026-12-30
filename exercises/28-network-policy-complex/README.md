# Exercise 28 — Complex NetworkPolicy (Multi-Namespace, Traffic Control)

> Related: [NetworkPolicy skeleton](../../skeletons/networkpolicy.yaml) | [README — Networking](../../README.md#domain-5--services--networking-13) | **Updated May 2026**

Create multi-namespace NetworkPolicies with ingress/egress rules with careful label matching and debugging. Understand that NetworkPolicy enforcement depends on the CNI (Container Network Interface) plugin your cluster uses — not all CNIs enforce all policy rules equally.

## Lab Requirements

- Cluster: disposable cluster with Calico or another NetworkPolicy-enforcing CNI
- Components: CoreDNS and a CNI that enforces Kubernetes NetworkPolicy
- Access: permission to create namespaces, Pods, Services, and NetworkPolicies
- Test record: Not tested

## Conventions

NetworkPolicy troubleshooting involves multiple trap levels:

- **Primary Trap:** Ingress rules on destination pod but egress missing on source pod — traffic blocked at source
- **Secondary Trap (Gotcha 1):** Label selector typo or case mismatch — policies silently don't apply
- **Secondary Trap (Gotcha 2):** CNI doesn't support NetworkPolicy enforcement (e.g., flannel) — policies exist but don't block
- **Validation Criteria:** Your implementation is correct if:
  - Allowed traffic flows with exact port match
  - Disallowed traffic times out (not rejected, but blocked passively)
  - DNS works (explicit egress UDP 53 rule required)
  - `kubectl describe networkpolicy` shows correct selector labels
  - `k get pods --show-labels` confirms pod labels match policy selectors
- **Scoring:** Full credit for end-to-end connectivity working + all 3 namespaces isolated correctly. Partial for policies created but not tested.

## Important: CNI-Aware Testing

NetworkPolicy resources exist across all Kubernetes clusters, but whether they're *enforced* depends on your CNI:

- **Enforcing CNIs**: Calico, Cilium, Weave, Kube-router
- **Non-enforcing CNIs**: flannel, kubenet (pass-through)

If your CNI doesn't enforce policies, the NetworkPolicy objects exist but traffic flows freely. Exam clusters use enforcing CNIs (usually Calico). For testing locally, verify your CNI supports NetworkPolicy before debugging.

## Setup

Run the fixture setup from the repository root. It creates three lab-owned namespaces and working endpoints: frontend HTTP on 8080, backend HTTP on 8080 and 8081, and Redis on 6379. It tests those connections before any NetworkPolicy is applied, so a later failure can be attributed to policy behavior rather than a missing listener.

```bash
bash exercises/28-network-policy-complex/setup.sh
```

The namespaces are `ex28-frontend`, `ex28-backend`, and `ex28-database` to avoid collisions with other exercises. Setup refuses to reuse unowned namespaces. Do not apply policies until its baseline checks pass. At this point the verifier should score `3/6`: the three intended paths work, and the three paths that your policies must block still work.

## Tasks

1. Inspect the seeded Pods, Services, and labels. Confirm the baseline HTTP and Redis endpoints work.
2. Isolate ingress and egress in all three namespaces with default-deny policies.
3. Allow DNS egress from all three namespaces to CoreDNS on UDP and TCP port 53.
4. Allow frontend egress to backend on TCP 8080, and matching backend ingress from frontend on TCP 8080.
5. Allow backend egress to database on TCP 6379, and matching database ingress from backend on TCP 6379.
6. Do not allow frontend to backend port 8081, frontend to database, or backend to frontend.
7. Run the verifier. All six checks must pass; a denied flow that still connects means the CNI may not enforce NetworkPolicy or a policy is too broad.

The expected traffic matrix is:

| Source | Destination | Expected |
|---|---|---|
| frontend | backend:8080 | Allowed |
| frontend | backend:8081 | Denied |
| frontend | database:6379 | Denied |
| backend | database:6379 | Allowed |
| backend | frontend:8080 | Denied |
| all three namespaces | Kubernetes DNS:53 UDP/TCP | Allowed |

For quick verification from learner shells, the frontend and backend Pods can act as HTTP/TCP clients:

```bash
kubectl exec deployment/frontend-web -n ex28-frontend -- \
  wget -qO- http://backend-api.ex28-backend.svc.cluster.local:8080/
kubectl exec deployment/backend-api -n ex28-backend -- \
  nc -z -w 3 database-redis.ex28-database.svc.cluster.local 6379
```

## Key Learning

- NetworkPolicies are pod label selectors, not namespace selectors alone
- Ingress rules applied to target pods
- Egress rules applied to source pods
- Must explicitly allow DNS egress or service discovery breaks
- Debugging: use `k describe pod` and check labels carefully
- Exam tests label matching precision

## Hints

<details>
<summary>Stuck? Click to reveal hints</summary>

- **Check CNI enforcement first:** `k get pods -n kube-system | grep -i cni` or `kubectl describe node` to see CNI plugin
- For cross-namespace policies: use `namespaceSelector` with namespace labels (label namespaces first!)
- DNS rule: combine the `kube-system` namespace selector and the `k8s-app=kube-dns` Pod selector in one peer, then allow UDP and TCP port 53
- Test connectivity with **explicit port**: `k exec deployment/frontend-web -n ex28-frontend -- wget -qO- http://backend-api.ex28-backend.svc.cluster.local:8080/`
- Debug: `k describe networkpolicy <name>` shows selectors AND rules clearly
- **Order matters:** ingress applied to destination pod, egress to source pod. Both must allow for traffic to flow.
- **Timeouts mean denial:** If `curl` hangs with no response, the policy is likely dropping packets (good sign policies work!)
- **CNI not enforcing?** Policies may exist but not be enforced. Verify with `k get networkpolicies` and check node's CNI plugin.

</details>

## What tripped me up

> **Bidirectional Rule Trap (Most Common Exam Failure):** Created perfect ingress rules on backend, but traffic was still blocked. Forgotten step: egress rules on the SOURCE pod (frontend). NetworkPolicy enforces BOTH ingress (destination) and egress (source). If frontend has default-deny egress without explicit allowlist, traffic never leaves. BOTH sides must say yes. Common test failure: "I wrote the policy correctly but traffic didn't flow."
>
> **DNS Discovery Broken by Network Policy:** All pods suddenly can't resolve service names (`nslookup kubernetes.default` times out). When egress is isolated, explicitly allow UDP and TCP port 53 to the CoreDNS Pods selected by the `k8s-app=kube-dns` label in `kube-system`. Select the Pods rather than hard-coding a ClusterIP, which can differ between clusters.
>
> **Label Matching Case Sensitivity (Silent Failure):** Policy says `tier: backend` but pod is labeled `tier: Backend` (capital B). Label matching is CASE-SENSITIVE and fails silently with no error message. Traffic just blocks with no indication why. Fix: `kubectl get pods --show-labels` to verify exact label values, then compare with policy `.spec.podSelector.matchLabels`.
>
> **CNI Enforcement Doesn't Apply Universally:** NetworkPolicy objects exist on flannel clusters but traffic flows freely (flannel doesn't enforce). CKA exam uses Calico (which enforces), but self-testing might use non-enforcing CNI. Check: `k get pods -n kube-system | grep -i cni` shows which plugin. Calico, Cilium, Weave ENFORCE. Flannel, kubenet DO NOT. If policies don't work, check CNI first.
>
> **May 2026 Gotcha (Empty Selectors):** In k8s 1.35, an empty `podSelector: {}` in ingress means "all pods in this namespace" — it's a blanket allow. An empty `namespaceSelector: {}` means "all namespaces." Empty selectors are powerful but often misunderstood. Verify you're using them intentionally, not by accident.
>
> **Port Range Behavior (endPort Quirks):** Policy allows `port: 8080, endPort: 8090` (range). But on some CNIs (Calico specifically), `endPort` behavior changed between k8s 1.33 and 1.35. Test the upper bound: traffic on 8090 might be allowed or blocked depending on CNI version. Always test specific ports, not assume range behavior.
>
> **Traffic TIMEOUT vs REFUSED:** If traffic timeouts (hangs), policy is blocking it (good, working). If you get connection refused (RST packet), the pod isn't listening or there's another issue. Don't mistake connection refused for policy not working. Use `k exec <pod> -- netstat -tulnp` to verify target pod is actually listening on the port.

## Verify

```bash
bash exercises/28-network-policy-complex/verify.sh
```

The verifier first confirms all fixture listeners are healthy. It then checks allowed frontend-to-backend HTTP, allowed backend-to-Redis TCP, three denied paths, and DNS from all namespaces. It prints a score and exits nonzero unless every check passes. If a denied path connects, confirm the CNI enforces NetworkPolicy before changing correct selectors.

## Cleanup

```bash
bash exercises/28-network-policy-complex/reset.sh
```

<details>
<summary>Solution</summary>

```bash
cat <<'YAML' | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: ex28-frontend
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: ex28-backend
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: ex28-database
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: ex28-frontend
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:
        matchLabels:
          k8s-app: kube-dns
    ports:
    - {protocol: UDP, port: 53}
    - {protocol: TCP, port: 53}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: ex28-backend
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:
        matchLabels:
          k8s-app: kube-dns
    ports:
    - {protocol: UDP, port: 53}
    - {protocol: TCP, port: 53}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: ex28-database
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:
        matchLabels:
          k8s-app: kube-dns
    ports:
    - {protocol: UDP, port: 53}
    - {protocol: TCP, port: 53}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-to-backend
  namespace: ex28-frontend
spec:
  podSelector:
    matchLabels: {tier: frontend}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ex28-backend
      podSelector:
        matchLabels: {tier: backend}
    ports:
    - {protocol: TCP, port: 8080}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-to-backend
  namespace: ex28-backend
spec:
  podSelector:
    matchLabels: {tier: backend}
  policyTypes: [Ingress]
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ex28-frontend
      podSelector:
        matchLabels: {tier: frontend}
    ports:
    - {protocol: TCP, port: 8080}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-backend-to-database
  namespace: ex28-backend
spec:
  podSelector:
    matchLabels: {tier: backend}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ex28-database
      podSelector:
        matchLabels: {tier: database}
    ports:
    - {protocol: TCP, port: 6379}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-backend-to-database
  namespace: ex28-database
spec:
  podSelector:
    matchLabels: {tier: database}
  policyTypes: [Ingress]
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ex28-backend
      podSelector:
        matchLabels: {tier: backend}
    ports:
    - {protocol: TCP, port: 6379}
YAML

bash exercises/28-network-policy-complex/verify.sh
```

</details>
