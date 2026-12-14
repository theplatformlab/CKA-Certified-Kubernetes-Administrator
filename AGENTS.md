# Repository instructions

CKA study guide: Markdown labs, YAML skeletons, mock exams, and Bash helpers. There is no application code or build step.

## Git remotes

- Fetch upstream changes from `origin` (`theplatformlab/CKA-Certified-Kubernetes-Administrator`). Push to `fork` (`https://github.com/chxgo/CKA-Certified-Kubernetes-Administrator.git`) with `git push fork HEAD`. Do not push to `origin`.
- If `fork` is missing, add it with `git remote add fork https://github.com/chxgo/CKA-Certified-Kubernetes-Administrator.git`. Set `git config --local remote.pushDefault fork` to make plain `git push` use the fork in this checkout.

## Verification

- `bash scripts/validate-local.sh` parses every `*.yaml` under `skeletons/` and `exercises/` with PyYAML. It does not check Markdown. Without PyYAML, every file reports FAIL, so install it first with `python3 -m pip install pyyaml`. yamllint is optional and advisory here.
- CI (`.github/workflows/validate.yml`) runs on pushes and PRs to `main` that touch YAML paths. It runs yamllint on `skeletons/` and a PyYAML parse step named "kubectl dry-run" that never calls kubectl.
- `scripts/validate-exercise-structure.sh` and `scripts/lint-quality.sh` are not run by CI. The structure script's YAML check uses a single-document loader and can reject valid multi-document skeletons, so check it against `validate-local.sh` before trusting it.
- `scripts/validate-troubleshooting.sh [NN]` checks troubleshooting labs 11 and 29 for a `## Conventions` block and other structure.
- Changing a lab or skeleton needs the clean-cluster checklist in `EXERCISE-TESTING.md`. YAML lint and a successful `kubectl apply` don't prove that setup, verification, and cleanup work.

## Editing labs

- New lab number: one more than the highest numbered directory. There are 34 directories as of this writing.
- When adding a lab, update:
  - `exercises/README.md` catalog row in this format: `| 35 | [Title](35-name/) | Domain | Difficulty | 15 min |`.
  - The root `README.md` exercise badge (line 7) and the `exercises/` line in the repo tree. Both currently say 32 while the directory count is 34, so correct them to the real count.
- `Test record:` in each lab's `## Lab Requirements` stays `Not tested` until someone runs the lab. Then record the date, Kubernetes version, cluster type, and result. The common lab contract is in `exercises/README.md`.
- Only some labs have a `- Cluster:` line in `## Lab Requirements`. Labs 02, 03, 04, 06 to 08, 10, 12 to 26, and 30 to 32 don't, so check a lab's README before assuming it declares its environment.
- Write original scenarios. Label supplemental practice (for example 18, 26, 30, 31) in the exercise index.
- Style and content rules are in `CONTRIBUTING.md`: first person, no emojis, no AI filler, use the `k`, `$do`, and `$now` shortcuts, and never include real exam questions. Do not add CKAD or CKS content. Commit prefixes are `fix:`, `feat:`, `docs:`, and `chore:`.
- Mock exams are `mock-exams/MOCK-EXAM-NN.md` with a matching `MOCK-EXAM-NN-SOLUTIONS.md`. `scripts/run-mock-exam.sh` reads them.

## Manual cluster practice

- Create a disposable kind cluster with `CLUSTER_NAME=cka-check-01 bash scripts/init-cluster.sh`. It defaults to Kubernetes `v1.35.1` (override with `KUBE_VERSION`) and switches kubectl to `kind-<name>`.
- `--recreate` deletes the named cluster first. Use it only on a cluster you created for testing.
- Confirm `kubectl config current-context` before applying anything. Both kind and Minikube switch the current context.
- Clean up with `kind delete cluster --name <name>` or `minikube delete -p <profile>`.
- Labs that involve node drains, kubeadm, kubelet or control-plane failures, CNI, or etcd (08, 09, 11, and 26 to 29, per the README) need a disposable multi-VM kubeadm lab. kind and Minikube don't reproduce those conditions.
- `scripts/exam-setup.sh` defines the aliases. It also appends to `~/.vimrc` every time it runs, so source it interactively, not from scripts or repeated tests.
