# Tasky on Google Cloud: an end-to-end DevOps practice project

A small to-do app (Flask API + Redis + nginx frontend) that you take from your laptop to a
**GKE** cluster through a **security-gated CI/CD pipeline** and **GitOps**. Every stage below
says what to run and **what to verify** before you move on.

```
 git push ──> GitHub Actions  (or Cloud Build)
               │  Gate 1 Gitleaks        secrets in code / history
               │  Gate 2 Bandit+Semgrep  SAST
               │  Gate 3 pip-audit+Trivy vulnerable dependencies
               │  Gate 4 Trivy config, Hadolint, OPA/Conftest, Kyverno CLI   IaC + K8s policy
               │  Tests  flake8 + pytest (coverage >= 80%)
               │  Gate 5 SonarQube / SonarCloud quality gate
               │  Gate 6 Trivy image scan + SBOM
               ▼
   Artifact Registry ──> Binary Authorization attestation (KMS-signed, "this digest passed CI")
               ▼
   branch dev : CI commits new digests to values-dev.yaml       ──> DEV  (namespace tasky-dev)
               ▼  PR dev -> qa, merge: same digests copied        ──> QA   (namespace tasky-qa)
               ▼  PR qa -> prod, merge + your approval            ──> PROD (namespace tasky-prod)
               ▼
   ArgoCD (in GKE) syncs one Helm release per environment ──> admission checks:
               │  Kyverno (non-root, limits, no :latest, only our registry)
               │  Binary Authorization (no attestation = pod refused)
               ▼
   GKE (private nodes, Workload Identity, Dataplane V2 NetworkPolicy)
               ▼
   Managed Service for Prometheus ──> Cloud Monitoring dashboard + PromQL alerts
```

## What is in the repo

| Path | What it is |
|---|---|
| `app/backend`, `app/frontend` | The app, Dockerfiles (multi-stage, non-root), unit tests |
| `docker-compose.yml`, `monitoring/prometheus`, `monitoring/grafana` | Run everything locally, with Prometheus + Grafana |
| `terraform/` | VPC, Cloud NAT, private GKE, Artifact Registry, Workload Identity Federation for GitHub, KMS + Binary Authorization, Cloud Monitoring alerts + dashboard |
| `.github/workflows/ci.yml` | Main pipeline with all gates on every PR; on the `dev` branch also push, attestation, GitOps deploy to **dev** |
| `.github/workflows/promote.yml` | Runs when you merge into `qa` or `prod`: promotes the exact same images (prod waits for approval) |
| `.github/workflows/terraform.yml` | fmt, validate, tflint, Trivy on Terraform PRs |
| `cloudbuild/cloudbuild.yaml` | The same gates in Google Cloud Build |
| `helm/tasky` | Helm chart. `values-gcp.yaml` = GKE settings shared by all environments (registry, PodMonitoring, NetworkPolicy); `values-dev.yaml`, `values-qa.yaml`, `values-prod.yaml` = each environment's image digests and size |
| `argocd/` | ArgoCD install values, an ApplicationSet that creates `tasky-dev`, `tasky-qa`, `tasky-prod`, Kyverno and its policies as ArgoCD apps |
| `policies/opa`, `policies/kyverno` | Policy-as-code checked in CI and enforced in the cluster |
| `security/` | Shared Trivy settings and the accepted-risk file |
| `scripts/bootstrap.sh`, `scripts/cost-down.sh` | One-time setup, and end-of-day cost saver |

---

## Cost first (read this before you create anything)

Rough numbers for `us-central1`; check the [pricing calculator](https://cloud.google.com/products/calculator) because prices change.

| Item | Cost | How this project keeps it low |
|---|---|---|
| New account | $300 free trial credit for 90 days | Use a brand-new project just for this |
| GKE cluster fee ($0.10/h) | Covered by the GKE free tier credit for **one zonal or Autopilot cluster** per billing account | Zonal cluster (`us-central1-a`) |
| Nodes | 2 × e2-standard-2 **Spot** ≈ $1/day | Spot VMs, autoscaler capped at `max_nodes = 3`, 30 GB standard disks |
| Cloud NAT | A few cents/day | Only error logs |
| Load balancer | ≈ $18/month each if left on | Off by default, use `kubectl port-forward` |
| Three environments | No extra cluster fee | dev, qa and prod are namespaces on the **same** cluster; dev and qa run 1 pod each |
| Artifact Registry | 0.5 GB free | Cleanup policy keeps the 10 newest images |
| Cloud Build | 2,500 free build-minutes/month (e2-standard-2) | Default machine type |
| Managed Prometheus | Pay per sample, well under $1/month here | 30 s scrape interval |
| Cloud Logging | 50 GiB/month free | |
| KMS key, Binary Authorization, Workload Identity | Cents / free | |

**Must-do safety steps**

1. Create a budget alert (Billing > Budgets & alerts, or):
   ```bash
   gcloud billing budgets create --billing-account=<BILLING_ACCOUNT_ID> \
     --display-name="devops-practice" --budget-amount=20USD \
     --threshold-rule=percent=0.5 --threshold-rule=percent=0.9 --threshold-rule=percent=1.0
   ```
2. At the end of each session run `./scripts/cost-down.sh` (deletes cluster, nodes and NAT; keeps the cheap stuff).
3. When you are completely done, delete the whole project: `gcloud projects delete <PROJECT_ID>`.

---

## Stage 0: Tools

Install: `git`, `docker`, `python3.12`, `gcloud` (with `gke-gcloud-auth-plugin`), `kubectl`, `helm`, `terraform >= 1.6`,
and optionally `trivy`, `gitleaks`, `conftest`, `kyverno` CLI, `pre-commit`.

```bash
gcloud components install gke-gcloud-auth-plugin kubectl
gcloud auth login
```

**Verify:** `gcloud --version`, `terraform version`, `helm version`, `docker run hello-world` all work.

---

## Stage 1 (beginner): Run the app locally

```bash
cd app/backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
flake8 . && pytest --cov=. --cov-fail-under=80
cd ../..

docker compose up --build                         # app only
docker compose --profile monitoring up --build    # + Prometheus + Grafana
```

**Verify**
- http://localhost:8080 shows Tasky; add and complete a task.
- `curl localhost:5000/metrics | grep tasky_` shows counters.
- Prometheus http://localhost:9090 > Status > Targets: backend is UP.
- Grafana http://localhost:3000 (admin / admin): the Tasky dashboard has data.
- `docker image ls` and `docker run --rm <backend-image> id` shows uid 10001 (non-root).

---

## Stage 2 (beginner): Run the security gates on your laptop

```bash
pip install pre-commit && pre-commit install   # gates now run on every git commit
gitleaks detect --source . -v                  # Gate 1
bandit -r app/backend -c app/backend/bandit.yaml -ll   # Gate 2
pip-audit -r app/backend/requirements.txt      # Gate 3
trivy fs --config security/trivy.yaml .        # Gate 3
trivy config --severity CRITICAL .             # Gate 4
for env in dev qa prod; do
  helm template tasky helm/tasky -n tasky-$env -f helm/tasky/values-gcp.yaml -f helm/tasky/values-$env.yaml
done > rendered.yaml
conftest verify -p policies/opa && conftest test rendered.yaml -p policies/opa   # Gate 4
kyverno apply policies/kyverno/ --resource rendered.yaml                         # Gate 4
docker build -t tasky-backend:local app/backend && trivy image --config security/trivy.yaml tasky-backend:local  # Gate 6
```

**Break-the-gate exercises** (do each, watch it fail, then undo it):

| Change | Gate that must fail |
|---|---|
| Add `aws_secret_access_key = "AKIA..."`-style or `ghp_...` token to a file | Gitleaks |
| Add `subprocess.call(cmd, shell=True)` in `app.py` | Bandit |
| Pin `flask==2.0.0` in `requirements.txt` | pip-audit / Trivy |
| Set `redis.image: redis:latest` in values | Conftest + Kyverno |
| Delete `resources.limits` from `backend.yaml` | Conftest + Kyverno |
| Change base image to an old one, e.g. `python:3.8-slim` | Trivy image |
| Delete a test so coverage drops below 80% | pytest coverage gate |

---

## Stage 3 (beginner): GitHub repo + CI on pull requests

```bash
git init && git add . && git commit -m "tasky gcp practice"
git branch -M main
git remote add origin https://github.com/<you>/<repo>.git && git push -u origin main
# one long-lived branch per environment
for b in dev qa prod; do git push origin main:$b; done
```

**Branching model (one branch per environment):**

```
feature/x ──PR──> dev ──PR──> qa ──PR──> prod
                   │           │           │
              tasky-dev    tasky-qa    tasky-prod     (ArgoCD app = namespace, follows that branch)
```

- Do your work on a feature branch and open a PR into `dev`. Never commit straight to `qa` or `prod`.
- Make `dev` the default branch (Settings > General > Default branch) so new PRs target it.
- `main` is not used for deploys. Keep it as a copy of `prod`, or delete it once `dev` is the default.

Pull requests run all gates without touching Google Cloud (push, attest and deploy only run on `dev`).
Until Stage 5 is done, the push to `dev` will fail at the "Authenticate to Google Cloud" step. That is expected.

**Verify:** open a PR into `dev` with one of the break-the-gate changes. The PR check is red and names the gate.
Turn on branch protection for `dev`, `qa` and `prod` (Settings > Branches > require a pull request and status checks)
so red PRs cannot merge. Let `github-actions` bypass it, because the deploy commits are pushed by the workflow.

---

## Stage 4 (intermediate): Build the Google Cloud infrastructure with Terraform

```bash
gcloud projects create <PROJECT_ID>            # or use one from the console
gcloud billing projects link <PROJECT_ID> --billing-account=<BILLING_ACCOUNT_ID>
./scripts/bootstrap.sh <PROJECT_ID> us-central1  # state bucket + application-default login

cd terraform
cp terraform.tfvars.example terraform.tfvars   # set project_id, github_repo, authorized_cidr (curl -s ifconfig.me)
terraform init -backend-config="bucket=<PROJECT_ID>-tfstate"
terraform plan -out tf.plan                    # read it: ~40 resources
terraform apply tf.plan                        # ~10-15 min, mostly GKE
$(terraform output -raw get_credentials)
```

**Verify**
- `kubectl get nodes -o wide`: 2 nodes, no EXTERNAL-IP (private nodes), label `cloud.google.com/gke-spot=true`.
- `gcloud container clusters describe tasky-gke --zone us-central1-a --format='value(binaryAuthorization.evaluationMode)'` prints `PROJECT_SINGLETON_POLICY_ENFORCE`.
- `gcloud container binauthz policy export` shows `REQUIRE_ATTESTATION` and `DRYRUN_AUDIT_LOG_ONLY`.
- `gcloud artifacts repositories list` shows `tasky`.
- Console > Monitoring > Dashboards shows "Tasky (Managed Prometheus)" (empty for now).
- Change something small in `variables.tf` defaults (e.g. `max_nodes`), `terraform plan` shows only that change: this is drift detection.

Add the Sonar secret value now (any text if you skip Sonar), because Cloud Build reads it:
```bash
printf '%s' "disabled" | gcloud secrets versions add sonar-token --data-file=-
```

---

## Stage 5 (intermediate): Connect GitHub Actions to Google Cloud (keyless)

Terraform created a Workload Identity Federation pool that trusts **only your repo**, so no JSON key exists anywhere.

```bash
terraform output
```
In GitHub > Settings > Secrets and variables > Actions > **Variables**, add:

| Variable | Value |
|---|---|
| `GCP_PROJECT_ID` | your project id |
| `GCP_REGION` | `us-central1` |
| `GCP_WIF_PROVIDER` | output `workload_identity_provider` |
| `GCP_CI_SA` | output `ci_service_account` |
| `BINAUTHZ_ATTESTOR` | output `attestor` |
| `BINAUTHZ_KEY_VERSION` | output `attestor_key_version` |

Merge any PR into `dev` (or re-run the workflow on `dev`).

**Verify**
- All jobs green; `gitops-bump` made a commit "deploy(dev): tasky abc1234" that changed `helm/tasky/values-dev.yaml` (tag, two `sha256:` digests) and, the first time, the registry path in `values-gcp.yaml`.
- Settings > Environments now lists `dev` (GitHub creates it on first use).
- `gcloud artifacts docker images list us-central1-docker.pkg.dev/<PROJECT_ID>/tasky` lists backend and frontend.
- Attestation exists:
  ```bash
  gcloud container binauthz attestations list --attestor=tasky-ci-attestor --attestor-project=<PROJECT_ID>
  ```

---

## Stage 6 (intermediate, optional): The same pipeline in Cloud Build

1. Console > Cloud Build > Repositories > connect your GitHub repo (one-time OAuth).
2. Create a trigger: event "Push to a branch", branch `^dev$`, config file `cloudbuild/cloudbuild.yaml`,
   service account `tasky-ci@<PROJECT_ID>.iam.gserviceaccount.com`.
3. Or run it by hand from the repo root:
   ```bash
   gcloud builds submit --config cloudbuild/cloudbuild.yaml \
     --service-account="projects/<PROJECT_ID>/serviceAccounts/tasky-ci@<PROJECT_ID>.iam.gserviceaccount.com" \
     --substitutions=_TAG=$(git rev-parse --short HEAD)-cb .
   ```

**Verify:** Cloud Build > History shows every gate as its own step; a broken gate stops the build before `push`.
Cloud Build ends with an attested image; GitHub Actions is the path that also does the GitOps commit.
Pick one CI for daily use so you don't build every commit twice.

---

## Stage 7 (intermediate): GitOps with ArgoCD, plus Kyverno

```bash
helm repo add argo https://argoproj.github.io/argo-helm && helm repo update
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace -f argocd/argocd-values.yaml
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
kubectl -n argocd port-forward svc/argocd-server 8443:443     # https://localhost:8443, user admin
```

Edit `repoURL` in `argocd/kyverno.yaml` and `argocd/tasky-environments.yaml` to your repo (public repo is simplest), commit, then:

```bash
kubectl apply -f argocd/kyverno.yaml                # Kyverno + our policies
kubectl apply -f argocd/tasky-environments.yaml     # ApplicationSet: tasky-dev, tasky-qa, tasky-prod
kubectl -n tasky-dev port-forward svc/tasky-frontend 8080:80   # http://localhost:8080
```

The ApplicationSet makes one ArgoCD Application per environment from the same chart, each following its own branch.
The Kyverno policies follow the `prod` branch, since they apply to the whole cluster.

| Environment | Git branch | ArgoCD app / namespace | Values files | Size | Gets new images |
|---|---|---|---|---|---|
| dev | `dev` | `tasky-dev` | values + gcp + `values-dev.yaml` | 1 pod each, smaller requests | Every green build on `dev` |
| qa | `qa` | `tasky-qa` | values + gcp + `values-qa.yaml` | 1 pod each | Merge `dev` into `qa` |
| prod | `prod` | `tasky-prod` | values + gcp + `values-prod.yaml` | 2+ pods, PodDisruptionBudget | Merge `qa` into `prod`, then approve |

qa and prod start with `tag: bootstrap` and no digest, so their pods sit in `ImagePullBackOff` until you promote (Stage 7b).
That is expected.

**Verify**
- ArgoCD UI: `kyverno`, `kyverno-policies`, `tasky-dev` are Synced / Healthy; `tasky-qa`, `tasky-prod` are Synced.
- `kubectl get ns | grep tasky-` lists `tasky-dev`, `tasky-qa`, `tasky-prod`.
- `curl -s localhost:8080/api/version` returns `{"environment":"dev", ...}`; the page footer shows `(dev)`.
- `kubectl get clusterpolicy` lists 4 policies, READY true.
- Kyverno blocks a bad pod:
  `kubectl -n tasky-dev run bad --image=nginx:latest` → denied by `disallow-latest-tag` and `restrict-image-registries`.
- Self-heal: `kubectl -n tasky-dev scale deploy tasky-frontend --replicas=3`; ArgoCD puts it back to 1 within a few minutes.
- GitOps rollback: `git revert <deploy commit>` on `dev` and push; ArgoCD rolls dev back to the previous digest.

---

## Stage 7b (intermediate): Promote dev → QA → prod

**Build once, deploy many.** CI builds and attests each image one time, on `dev`. You promote by merging
`dev` into `qa`, then `qa` into `prod`. The merge brings the code plus the previous environment's values file;
the **Promote** workflow then copies its image tag and `sha256:` digests into this branch's own values file
and commits. ArgoCD does the rest.
Because the digest never changes, the image you tested in QA is byte-for-byte the one in prod, and its
Binary Authorization attestation is still valid.

One-time setup in GitHub > Settings > **Environments**:
1. Create `qa` (no rules needed) and `prod`.
2. On `prod`: tick **Required reviewers** and add yourself. Under **Deployment branches**, allow only `prod`.

Promote:
1. Open a PR from `dev` into `qa` (Pull requests > New > base `qa`, compare `dev`). All gates run on it. Merge it.
   Promote runs on `qa` and copies dev's images into `values-qa.yaml`.
2. Test QA: `kubectl -n tasky-qa port-forward svc/tasky-frontend 8081:80` and open http://localhost:8081.
3. Open a PR from `qa` into `prod` and merge it. The Promote run on `prod` pauses with "Waiting for review";
   click **Review deployments** > `prod` > **Approve and deploy**.

**Verify**
- `git log origin/qa` shows `deploy(qa): promote tasky abc1234 from dev`; `git log origin/prod` shows `deploy(prod): promote tasky abc1234 from qa`.
- Same digest in all three:
  ```bash
  for e in dev qa prod; do kubectl -n tasky-$e get deploy tasky-backend -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'; done
  ```
- `kubectl -n tasky-prod get pdb,hpa` shows PodDisruptionBudgets and an HPA with min 2.
- The repo's **Deployments** page shows which commit is live in dev, qa and prod.
- Merge into `prod` before qa has an image: Promote only prints the notice "qa has no CI-built, digest-pinned images yet" and changes nothing.
- Roll back prod only: on the `prod` branch, `git revert <the deploy(prod) commit>` and push (or open a revert PR).

---

## Stage 8 (advanced): Binary Authorization, from dry-run to enforce

The policy starts in **dry-run**: violations are only logged. Look at what would have been blocked:

```bash
gcloud logging read 'resource.type="k8s_cluster" AND labels."imagepolicywebhook.image-policy.k8s.io/dry-run"="true"' \
  --freshness=1d --format='value(protoPayload.resourceName,protoPayload.response.reason)'
```

Our CI-built images are attested, and the third-party images (ArgoCD, Kyverno, redis) are allow-listed in
`terraform/binauthz.tf`. If the log shows another third-party image, add its pattern there. When the log only shows
images you *want* blocked, enforce:

```bash
cd terraform
terraform apply -var binauthz_enforce=true      # or set it in terraform.tfvars
```

**Verify** with an image that skipped CI:
```bash
REG=us-central1-docker.pkg.dev/<PROJECT_ID>/tasky
docker build -t $REG/backend:unsigned app/backend && gcloud auth configure-docker us-central1-docker.pkg.dev
docker push $REG/backend:unsigned
DIGEST=$(gcloud artifacts docker images describe $REG/backend:unsigned --format='value(image_summary.digest)')
kubectl -n default run unsigned --image=$REG/backend@$DIGEST
```
Expected: `denied by Binary Authorization ... No attestations found`. A pod using a CI-attested digest (what ArgoCD deploys) is admitted.

Break-glass (emergency only, it is logged): add the annotation `alpha.image-policy.k8s.io/break-glass: "true"` to a pod.

---

## Stage 9 (intermediate): Monitoring and alerting

`values-gcp.yaml` turns on a `PodMonitoring` resource, so Google Cloud Managed Service for Prometheus scrapes `/metrics`.

```bash
kubectl -n tasky-prod get podmonitoring
kubectl -n tasky-prod port-forward svc/tasky-frontend 8080:80 &
for i in $(seq 1 500); do curl -s localhost:8080/api/tasks >/dev/null; done
for i in $(seq 1 50); do curl -s -XPOST localhost:8080/api/tasks -H 'Content-Type: application/json' -d '{"title":"load"}' >/dev/null; done
```

**Verify**
- Console > Monitoring > Metrics explorer > PromQL: `sum by (namespace, status) (rate(tasky_http_requests_total[5m]))` has data.
- Dashboards > "Tasky (Managed Prometheus)" shows traffic, latency, error ratio, tasks created, one line per environment (namespace).
- The two alert policies only watch `namespace="tasky-prod"`, so load tests in dev or qa never page you.
- Fire the 5xx alert (break Redis, then call the backend pod directly):
  ```bash
  # pause self-heal (the ApplicationSet owns the apps, so patch its template)
  kubectl -n argocd patch appset tasky --type merge -p '{"spec":{"template":{"spec":{"syncPolicy":{"automated":null}}}}}'
  kubectl -n tasky-prod scale deploy tasky-redis --replicas=0
  kubectl -n tasky-prod port-forward deploy/tasky-backend 5000:5000 &
  for i in $(seq 1 300); do curl -s localhost:5000/api/tasks >/dev/null; sleep 1; done
  ```
  After ~5 minutes Monitoring > Alerting shows "Tasky prod: 5xx error rate above 5%" firing (set `alert_email` in tfvars to get mail).
  Recover with `kubectl apply -f argocd/tasky-environments.yaml`: the ApplicationSet restores auto-sync and ArgoCD restores Redis.
- Logs: Logging > Logs Explorer, `resource.type="k8s_container" resource.labels.namespace_name="tasky-prod"` (or `tasky-dev`, `tasky-qa`).

---

## Stage 10 (advanced): Extra exercises

- **Public HTTPS**: set `ingress.enabled: true` in one environment's file (e.g. `values-prod.yaml`) to get a Google Cloud load balancer (about $18/month, remember to turn it off). Add a ManagedCertificate for HTTPS.
- **NetworkPolicy**: `kubectl -n tasky-dev exec deploy/tasky-frontend -- wget -T 3 -qO- http://tasky-redis:6379` times out, because only the backend may reach Redis, while the backend's `/readyz` (which pings Redis) stays green.
- **SonarCloud** (free for public repos): create a project, set repo variable `SONAR_ENABLED=true`, secrets `SONAR_TOKEN` and `SONAR_HOST_URL=https://sonarcloud.io`, add `sonar.organization=<org>` to `sonar-project.properties`. Or run SonarQube locally: `docker compose -f ci/jenkins-sonarqube-compose.yml up -d sonarqube`.
- **Google on-demand scanning** instead of Trivy in Cloud Build: `gcloud artifacts docker images scan <image> --remote` (small per-scan fee).
- **Canary releases** with Argo Rollouts; **Workload Identity for pods** (give the backend a Kubernetes service account bound to a Google service account).
- **Separate clusters or projects per environment**: for real isolation, give prod its own GKE cluster (or its own Google Cloud project) and point the `tasky-prod` ArgoCD app's `destination.server` at it. Costs a second cluster fee, so it is left as an exercise.
- **Terraform drift**: change the node count in the console, then `terraform plan` shows it.

---

## Teardown

```bash
./scripts/cost-down.sh                     # daily: cluster, nodes, NAT, all three environments (redo Stage 7 next time; Git keeps each env's version)
cd terraform && terraform destroy          # everything Terraform made
gcloud projects delete <PROJECT_ID>        # cleanest: removes every leftover and stops all billing
```

Notes on re-creating after a full destroy: KMS key rings can never be deleted, and Workload Identity pools stay
soft-deleted for 30 days, so `terraform apply` can fail with "already exists". Either keep them (that is what
`cost-down.sh` does), use a new `name` variable, or start over in a fresh project.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `kubectl` times out | Your IP changed; update `authorized_cidr` and `terraform apply` |
| Pods `ImagePullBackOff` right after installing ArgoCD | That environment has no image yet (its values file still says `bootstrap`): dev needs Stage 5, qa and prod need Stage 7b |
| Promote job "Waiting for review" forever | Approve it: open the run > **Review deployments**. Required reviewers are set on the `prod` environment |
| Promote or deploy commit rejected on push | Branch protection on `dev`, `qa` or `prod` blocks `github-actions`; allow it as a bypass actor |
| Merged into `qa` but QA did not change | Check Actions > Promote on `qa`. If dev had no built image yet, it only printed a notice; merge again after dev deploys |
| GitHub auth step: `Permission 'iam.serviceAccounts.getAccessToken' denied` | `github_repo` in tfvars must match `owner/repo` exactly (case-sensitive) |
| Pod refused by Binary Authorization | `kubectl get events -n <ns>`; check the image is a digest that CI attested, or allow-list a third-party image |
| `Error 403: ... API has not been used` | Wait 1-2 minutes after `terraform apply` enables APIs, then retry |
| Spot node disappeared | Normal for Spot; the autoscaler replaces it and pods reschedule |
