Q1 is a diagnostic without a requested mutation: DNS resolves, but the Service has no endpoints because its selector does not match the Pod labels. From `network-check`, resolve `web-ui.frontend.svc.cluster.local` and `web-ui.frontend`, confirm the HTTP request fails, then identify the selector mismatch. It is kind-compatible but not auto-scored because the verifier cannot reliably grade a text diagnosis without inventing a repair task:

```bash
kubectl exec network-check -n backend -- nslookup web-ui.frontend.svc.cluster.local
kubectl exec network-check -n backend -- nslookup web-ui.frontend
kubectl exec network-check -n backend -- wget -qO- http://web-ui.frontend:3000/
kubectl get endpoints web-ui -n frontend
kubectl get service web-ui -n frontend -o yaml
kubectl get pods -n frontend --show-labels
```
# Lab Kind — Mock Exam 02

Ce lab rend 10 questions du Mock Exam 02 automatiquement vérifiables sur un cluster kind à deux nœuds. Il prépare les états de départ, puis vérifie l’état Kubernetes réel. Les solutions sources restent dans `../../MOCK-EXAM-02-SOLUTIONS.md`.

## Démarrage

Le lab a besoin d’un control-plane et d’un worker : Q4 cible la taint control-plane, et Q11 demande un drain de worker. Depuis la racine du dépôt, crée un cluster kind jetable avec la configuration fournie :

```bash
kind create cluster \
  --name cka-mock-02 \
  --config mock-exams/mock-2/lab/kind-config.yaml \
  --image kindest/node:v1.35.1 \
  --wait 5m
kubectl config use-context kind-cka-mock-02
bash mock-exams/mock-2/lab/setup.sh
bash mock-exams/mock-2/lab/verify.sh
```

Après avoir résolu les questions notées, relance `verify.sh`, puis nettoie :

```bash
bash mock-exams/mock-2/lab/reset.sh
```

`setup.sh` affiche le contexte avant d’agir, refuse les contextes non-`kind-*`, et exige un control-plane ainsi qu’un worker Ready. Il refuse aussi les namespaces ou ressources réservés déjà présents. Après une initialisation complète, le relancer ne réinitialise pas les solutions en cours.

Les namespaces dédiés sont créés par le setup. Pour Q13, `restricted` existe déjà : applique les labels PSA sans refaire `kubectl create namespace restricted`. Q7 place ses trois Pods dans `priority-lab`, et non dans `default`. Q15 utilise le namespace précréé `batch-jobs`. Le lab ne modifie jamais le namespace global `default`.

Pour Q7, ajoute `metadata.namespace: priority-lab` aux trois Pods du manifeste de solution. Pour Q13, configure le namespace déjà préparé ainsi :

```bash
kubectl label namespace restricted \
  pod-security.kubernetes.io/enforce=restricted \
  pod-security.kubernetes.io/warn=restricted --overwrite
```

Pour Q12, le CRD est installé et le manifeste fourni peut être appliqué puis vérifié manuellement :

```bash
kubectl get crd databases.example.com
kubectl get crd databases.example.com -o jsonpath='{range .spec.versions[?(@.served==true)]}{.name}{"\n"}{end}'
kubectl apply -f mock-exams/mock-2/lab/database-sample.yaml
kubectl get database sample-db -n crd-lab
kubectl delete -f mock-exams/mock-2/lab/database-sample.yaml
```

Q1 est un diagnostic sans action mutante demandée : utilise le Pod `network-check` pour résoudre `web-ui.frontend.svc.cluster.local` et `web-ui.frontend`, appeler le Service sur le port 3000, puis compare endpoints, sélecteur et Pods. Il est compatible kind mais non noté automatiquement, car le vérificateur ne peut pas mesurer une réponse textuelle fiable sans inventer une tâche de réparation.

Q11 : après avoir créé le PDB, essaie de drainer le worker. Le drain doit finir par être bloqué par le budget après les évictions permises. Le worker est dédié aux Pods de test `web`; les autres workloads du lab peuvent aussi être évacués pendant l’essai. Rétablis le worker et attends les 10 Pods Ready avant le score final :

```bash
kubectl drain cka-mock-02-worker --ignore-daemonsets --timeout=30s
kubectl uncordon cka-mock-02-worker
kubectl rollout status deployment/web -n apps --timeout=180s
for namespace in backend frontend prod apps monitoring legacy priority-lab restricted; do
  kubectl wait --for=condition=Ready pods --all -n "$namespace" --timeout=180s
done
```

Le code de sortie non nul du drain est attendu si le PDB bloque l’opération. Le script de vérification ne lance pas lui-même un drain, car cela cordonnerait un nœud et évacuerait des Pods.

## Couverture

Le score porte sur Q2, Q3, Q4, Q6, Q7, Q8, Q9, Q11, Q13 et Q15. Il affiche `0/10` sur l’état initial attendu et renvoie un code non nul tant qu’une question notée échoue. Q1 et Q12 se valident manuellement : Q1 demande seulement un diagnostic; Q12 demande de créer puis supprimer le CR, opération transitoire dont l’état final ne prouve pas l’exécution.

| Question | État préparé | Contrôle du vérificateur |
|---|---|---|
| Q1 | Compatible, validation manuelle | Résoudre les deux noms DNS, vérifier les endpoints et tester le trafic HTTP depuis backend |
| Q2 | Deployment sain, puis nouvelle révision avec image absente | Image revenue à nginx:1.28, rollout Ready et révisions conservées |
| Q3 | Deployment app-deploy sans Secret | Clés présentes, références Secret dans le template et variables correctes testées sans les afficher |
| Q4 | DaemonSet Linux sans tolération control-plane | Deux Pods Ready, dont un sur le control-plane, et tolération configurée |
| Q5 | Non notée | La lenteur intermittente et les éventuels audits ne sont pas reproductibles sans changer la configuration du cluster |
| Q6 | ConfigMap projeté mis à jour vers version=2 après le démarrage des Pods | Annotation de rollout, Pods Ready et fichier projeté vérifié dans chaque Pod |
| Q7 | PriorityClasses et Pods absents | Valeurs des classes, classe assignée et priorité effective des trois Pods |
| Q8 | Backend web disponible, Service absent | NodePort 30080, endpoints et requête HTTP interne ; accès externe dépend du réseau hôte kind |
| Q9 | CronJob absent | Schedule, fuseau Etc/UTC, historique et état repris (`suspend=false`) |
| Q10 | Non notée | Le renouvellement des certificats exige un control-plane kubeadm et son accès système |
| Q11 | Dix Pods web Ready sur le worker, sans PDB | Sélecteur, minimum 8, 10 Ready et budget de deux disruptions |
| Q12 | CRD établi, sample fourni | Étape manuelle : découvrir l’API, appliquer, lire puis supprimer le sample |
| Q13 | Namespace restreint sans labels ni Pods | Pod conforme Ready, labels enforce/warn, et refus serveur d’un Pod privilégié |
| Q14 | Non notée | kind ne fournit pas le provisioner SSD dynamique demandé ; un PV hostPath ne serait pas une preuve équivalente |
| Q15 | Namespace batch-jobs sans politiques | Quota, bornes du LimitRange et rejet serveur d’une demande au-dessus des maxima par conteneur |

Q5 n’injecte volontairement aucune panne artificielle : la question demande un diagnostic en lecture seule et les journaux d’audit ne sont présents que s’ils ont déjà été configurés. Q14 ne crée ni ne remplace le StorageClass demandé.

## Limites Et Nettoyage

- Version API cible : Kubernetes 1.35.1, cohérente avec `scripts/init-cluster.sh`. Les fichiers d’examen annoncent Kubernetes 1.37. Les scripts emploient des API stables.
- Ce workspace n’a pas kind ni Docker disponibles ; l’intégration n’a donc pas été exécutée ici. Bash syntaxique a été vérifié avec Git for Windows. Le contexte kubectl présent est un GKE dont l’authentification est expirée.
- Les images `busybox:1.36` et `nginx:1.28` doivent être disponibles dans les nœuds kind ou téléchargeables.
- Les tests d’admission utilisent `--dry-run=server` et ne laissent pas de Pods de probe.
- `reset.sh` supprime seulement les namespaces annotés comme appartenant à ce lab, les deux PriorityClasses dont l’absence est vérifiée au setup, et le CRD marqué par le lab. Il supprime donc aussi les ressources de solution créées dans ces namespaces, mais jamais les ressources de `default`; il rétablit aussi le worker s’il a été laissé cordonné par Q11.
- Mock Exam 1 et Mock Exam 2 partagent des noms de namespaces comme `prod`, `apps`, `ops` et `restricted`. Exécute-les séparément, sur des clusters kind distincts ou après le reset du premier lab.

Les seuls fichiers ajoutés pour ce lab sont `setup.sh`, `verify.sh`, `reset.sh`, `kind-config.yaml`, `database-crd.yaml` et `database-sample.yaml`. Aucun fichier source d’examen ni fichier du Mock 1 n’a été supprimé : ils sont toujours nécessaires.