# aks-sandbox (EP-5 story 4 — AKS stretch goal)

A throwaway, cost-controlled Kubernetes sandbox: deploy the
[Security Reporting Dashboard](../04-security-dashboard) image to a 1-node
AKS cluster via Helm, capture evidence it works, tear the cluster down the
same day. This repo exists purely to demonstrate basic AKS + kubectl + Helm
competence for [engineering-portfolio](../../README.md) project 5
("Containerize the Platform") — it is **not** a production Kubernetes
deployment, and the dashboard's real, always-on home is Azure Container
Apps (see the security-dashboard repo's README "Containers" section for
the ACA-vs-AKS decision).

## Purpose

The main containerization work — Docker image, Trivy-scanned CI, ACR,
Container Apps deploy — all lives in the `endpoint-security-dashboard`
repo (`../04-security-dashboard`), since that's where the app itself
lives. This repo is scoped to exactly the Kubernetes-specific pieces the
plan calls a "stretch goal": a Helm chart, a minimal AKS cluster
definition, and the deploy/teardown scripts that make "spin it up, prove
it works, spin it down" a repeatable five-minute operation rather than
something that leaves a bill running.

## Contents

```
helm/dashboard/     Helm chart deploying the same image the security-dashboard
                     repo's image.yml pipeline builds and pushes to ACR
infra/aks.bicep      1-node AKS cluster (system pool, Azure CNI overlay) +
                     ACR attach (cross-resource-group role assignment)
infra/modules/       acrRoleAssignment.bicep — the AcrPull grant, as its own
                     module so it can target the ACR's resource group
scripts/             deploy-demo.ps1, teardown.ps1 — typed-confirmation,
                     human-run demo runbook
evidence/            Created by deploy-demo.ps1 at demo time (kubectl output,
                     screenshots) — not committed until a real demo is run
```

## Helm chart (`helm/dashboard/`)

Standard chart layout: `Chart.yaml`, `values.yaml`, and templates for a
`Deployment`, `Service`, optional `Ingress` (off by default — the runbook
below uses `kubectl port-forward` instead), and a `ServiceAccount`.

- **Image**: `values.yaml`'s `image.repository` points at a placeholder
  (`CHANGEME.azurecr.io/secdash-web`); `image.tag` defaults to `""` and
  the template falls back to `.Chart.AppVersion` so a bare `helm install`
  never silently pulls `:latest`. `deploy-demo.ps1` overrides both with
  `--set` at deploy time, resolved from the real ACR via `az acr show`.
- **Resource limits**: requests `100m`/`128Mi`, limits `250m`/`256Mi` — the
  same FastAPI app the security-dashboard repo runs on App Service/ACA, so
  its resource footprint is already known from that build.
- **`securityContext`**: `runAsNonRoot: true`, `runAsUser`/`runAsGroup:
  1000` (matches `app/Dockerfile`'s non-root `appuser` in the
  security-dashboard repo exactly), `allowPrivilegeEscalation: false`,
  `readOnlyRootFilesystem: true` (safe here because `app/Dockerfile` sets
  `PYTHONDONTWRITEBYTECODE` and the app has no other on-disk write path —
  an `emptyDir` is still mounted at `/tmp` as a defensive fallback), all
  Linux capabilities dropped, pod-level `seccompProfile: RuntimeDefault`,
  and `automountServiceAccountToken: false` (the app never calls the
  Kubernetes API).
- **Probes**: liveness + readiness both hit `/healthz` (the same
  dependency-free route added to the app for the container HEALTHCHECK).
- **Demo mode is hard-coded on** (`values.yaml`'s `demoMode: "1"`) — this
  sandbox is never wired to a real Log Analytics workspace or Graph
  tenant, so there's no live-data path to accidentally expose.

**Not linted — you must run this yourself before your first demo**:
`helm` was not available in this build environment (`helm version` →
command not found), so `helm lint helm/dashboard` and `helm template
helm/dashboard` could not be run here. The chart was written and reviewed
by hand against the standard `helm create` scaffold shape (this is
deliberately the same `_helpers.tpl` structure Helm's own chart generator
produces) and its Go template syntax cross-checked line by line, but that
is not a substitute for actually running the linter. **Do not run
`deploy-demo.ps1` for the first time without first running `helm lint
helm/dashboard` and `helm template helm/dashboard` locally and reviewing
the rendered output.**

## Infra (`infra/aks.bicep`)

Deliberately minimal, matching the plan's explicit "not a K8s deep-dive"
scope:

- **1 node**, system pool only, `Standard_B2s` (2 vCPU / 4GB — the
  cheapest VM size that comfortably runs the AKS system pods plus one
  dashboard pod).
- **Azure CNI overlay** (`networkPlugin: azure`, `networkPluginMode:
  overlay`) — pod IPs come from an overlay address space rather than
  consuming VNet IPs 1:1, which avoids having to pre-plan a large pod
  subnet for a cluster that exists for a few hours.
- **ACR attach**: `infra/modules/acrRoleAssignment.bicep` grants the
  AKS *kubelet* identity (the one nodes use to pull images — distinct
  from the cluster's control-plane identity) `AcrPull`, scoped to just
  that registry. Deployed as a module with `scope:
  resourceGroup(acrResourceGroupName)` from `aks.bicep`, since the ACR
  (in the security-dashboard repo's resource group) and this sandbox
  cluster's resource group are expected to differ — the standard Bicep
  pattern for a role assignment that crosses resource groups within the
  same subscription.

Validated with `az bicep build` (both `infra/aks.bicep` and
`infra/modules/acrRoleAssignment.bicep` compile clean, zero warnings) —
**not deployed**; no cloud calls were made as part of this build.

## Demo runbook

Prerequisites: `az` (logged in), `kubectl`, `helm` on `PATH`. The
security-dashboard repo's `infra/main.bicep` must already be deployed
(gives you the ACR this repo attaches to).

```powershell
# 1. Deploy: creates a resource group, a 1-node AKS cluster, attaches the
#    ACR, deploys the dashboard via Helm, and writes evidence to evidence/.
./scripts/deploy-demo.ps1 `
    -ResourceGroupName rg-aks-sandbox `
    -AcrName secdashdevacr `
    -AcrResourceGroupName rg-secdash-dev

# 2. Browse the dashboard (separate terminal):
kubectl port-forward svc/dashboard 8000:80
curl http://127.0.0.1:8000/healthz
# open http://127.0.0.1:8000/ and screenshot it into evidence/<date>/

# 3. Tear down THE SAME DAY:
./scripts/teardown.ps1 -ResourceGroupName rg-aks-sandbox
```

Both scripts require **typed confirmation** before doing anything
billable or destructive:

- `deploy-demo.ps1` asks you to type the target resource group name
  before creating anything.
- `teardown.ps1` asks you to type `delete <resource-group-name>` (exact
  match) before running `az group delete`.

Neither script was executed as part of this build — no cloud calls were
made, per the constraint this project was built under. Both were
syntax-checked (`[System.Management.Automation.Language.Parser]::ParseFile`)
and reviewed line-by-line against the `az`/`kubectl`/`helm` command syntax
they call.

## Cost warnings

- **This is not free.** A 1-node AKS cluster's control plane is free-tier
  eligible, but the node VM (`Standard_B2s`), its OS disk, and the
  standard-SKU load balancer it provisions all bill by the hour from the
  moment `deploy-demo.ps1` finishes.
- **Deploy, demo, evidence, teardown — same day.** That's not a
  suggestion, it's the plan's explicit risk mitigation (see
  `../../docs/plans/05-containerization.md`, "Risks"). Don't leave this
  cluster running overnight "to demo again tomorrow" — redeploying from
  scratch takes ~10 minutes and costs nothing while it doesn't exist.
- `teardown.ps1` only deletes the sandbox's own resource group — it never
  touches the ACR or the security-dashboard repo's resources, so tearing
  this down doesn't affect the ACA deployment or the image registry.
- If a deploy is interrupted or you lose track of whether the cluster is
  still running, `az group exists --name <rg>` is the fastest way to
  check. `teardown.ps1` polls this itself (default timeout 20 minutes,
  `-TimeoutMinutes` to change it) and exits non-zero if the group still
  exists when the timeout is reached, so a clean exit means the delete
  actually finished. Use `-NoWait` only if you want to fire the delete
  and verify completion yourself.

## TODOs for the user

- Run `helm lint helm/dashboard` and `helm template helm/dashboard` once
  Helm is available locally — this build could not (see "Helm chart"
  above).
- Run the actual demo: `deploy-demo.ps1`, capture screenshots +
  `kubectl`/`helm` evidence under `evidence/<date>/`, then
  `teardown.ps1` — none of this was exercised against a real
  subscription in this build.
- Once you have a real demo run, commit the `evidence/` output (or at
  least the screenshot) so the AKS stretch goal has visible proof, per
  the plan's definition of done ("AKS demo documented with evidence and
  torn down").
- Consider whether you want `ingress.enabled: true` with a real ingress
  controller for a nicer demo URL instead of `kubectl port-forward` — left
  off by default to keep the demo to exactly the resources in
  `infra/aks.bicep` (no extra ingress-controller install step).
- This repo currently has no CI (`.github/workflows/`) — reasonable for a
  same-day-teardown sandbox with no long-lived infra to protect, but add
  a Helm lint/template GitHub Action if this repo grows beyond
  occasional manual demos.
