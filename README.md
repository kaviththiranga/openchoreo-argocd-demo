# OpenChoreo + Argo CD

This repository runs [OpenChoreo](https://openchoreo.dev) with
[Argo CD](https://argo-cd.readthedocs.io) as the GitOps engine instead of
Flux. Everything you see in the OpenChoreo portal comes from this Git
repository: namespaces, environments, pipelines, component types,
projects, components, releases and promotions.

The app is Google's [Online Boutique](https://github.com/GoogleCloudPlatform/microservices-demo)
(10 microservices and a Redis cache). It runs in three OpenChoreo
namespaces, and each one shows a different way to work:

| Namespace | Who | How they ship | Environments |
| --- | --- | --- | --- |
| `acme-sandbox` | Developers trying things | **Git holds only Components and Workloads.** OpenChoreo creates releases and deploys by itself (`autoDeploy`). | development |
| `acme-retail` | A product team running production | **Full GitOps.** Every release and every promotion is a file in Git and a pull request. Production needs a manual sync in Argo CD. | development, staging, production |
| `acme-outlet` | A new team | Not in `main` yet. One pull request (scene 6) onboards it. | development, production |

## What is where

```text
argocd/
  install/        Helm values + HTTPRoute for Argo CD itself (applied once by hand)
  bootstrap/      root-app.yaml: the only Argo CD object you apply by hand
  config/         synced by the root app
    projects/         Argo CD AppProjects: who may deploy what, and where
    applicationsets/  create one Argo CD Application per folder in namespaces/
namespaces/
  <namespace>/
    platform/     owned by the platform team: Namespace, Environments,
                  DeploymentPipeline, ComponentTypes
    projects/
      <project>/  owned by the app team: Project, Components, Workloads,
                  ComponentReleases, ReleaseBindings, Resources
platform-shared/  copy of the cluster-wide types (ClusterComponentType, ...).
                  Not synced here (the Helm install owns them); occ reads them.
scripts/          cut-release.sh, promote.sh, scene.sh, urls.sh, reset-demo.sh
demo-assets/      files that scene 6 copies in (the outlet team)
```

Inside a project, the layout is the one `occ` writes:

```text
projects/online-boutique/
  project.yaml
  release-bindings/online-boutique-<env>.yaml       # ProjectReleaseBinding per environment
  components/<component>/
    component.yaml
    workload.yaml
    releases/<component>-<date>-<n>.yaml            # ComponentRelease (immutable snapshot)
    release-bindings/<component>-<env>.yaml         # ReleaseBinding: which release runs where
  resources/redis/
    resource.yaml
    release-bindings/redis-<env>.yaml               # ResourceReleaseBinding
```

## How Argo CD is wired

```text
root (Application, you apply it once)
 ├─ AppProjects: openchoreo-platform, team-acme-retail, team-acme-sandbox
 └─ ApplicationSets (git directory generators)
     ├─ platform    namespaces/*/platform        -> <ns>-platform                 auto sync
     ├─ projects    namespaces/*/projects/*      -> <ns>-<project>                auto sync, all bindings
     │                                                                            except *-production.yaml
     └─ production  namespaces/*/projects/*      -> <ns>-<project>-production     MANUAL sync, only
                                                                                  *-production.yaml bindings
```

- **Two reconcile loops.** Argo CD keeps the OpenChoreo resources equal to
  Git. OpenChoreo turns those resources into Deployments, Services,
  HTTPRoutes and network policies on the data plane, and keeps them
  correct. Each loop fixes drift at its own level.
- **Team isolation.** A team's apps belong to the AppProject `team-<ns>`.
  It may only write to its own namespace and only application kinds. A
  team that adds an `Environment` to its folder gets a sync error.
- **Production gate.** Production bindings go through their own app with
  no automated sync. After the pull request is merged, the app shows
  `OutOfSync` until someone presses **Sync**.
- **Health.** `argocd/install/values.yaml` adds a Lua health check for every
  `openchoreo.dev` kind, based on the `Ready` condition. Without it, Argo CD
  would show every OpenChoreo resource as Healthy.
- **Sync waves.** The Project and its ProjectReleaseBindings have wave `-1`, so OpenChoreo has
  created the environment's namespace before the component bindings arrive.
- **Tracking.** Argo CD 3.x tracks resources with an annotation, so
  resources that OpenChoreo creates by itself (ComponentReleases from
  `autoDeploy`, rendered releases) are never pruned by Argo CD.

## Install

You need an OpenChoreo cluster (tested with **1.4.0-m.3** on k3d, all planes),
`kubectl`, `helm`, and the `occ` CLI for the release scripts.

1. Fork this repository and replace `kaviththiranga/openchoreo-argocd-demo`
   in `argocd/` with your fork.
2. Install Argo CD and open its UI through the OpenChoreo gateway:

   ```bash
   helm repo add argo https://argoproj.github.io/argo-helm
   helm upgrade --install argocd argo/argo-cd --version 10.20.2 \
     -n argocd --create-namespace -f argocd/install/values.yaml
   kubectl apply -f argocd/install/httproute.yaml
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
   ```

   UI: <http://argocd.openchoreo.localhost:8080> (user `admin`).
3. Bootstrap:

   ```bash
   kubectl apply -n argocd -f argocd/bootstrap/root-app.yaml
   ```

   In about 2 minutes you get five Applications. The Redis cache needs
   about 5 more minutes to report Ready (OpenChoreo polls data-plane status).
4. Find the shops: `scripts/urls.sh`.

## Everyday work

**Sandbox: change and push.** Edit a Workload (image tag, env var) and merge.
Argo CD applies it, and OpenChoreo creates a new release and deploys it to
development.

**Retail: release, then promote.**

```bash
# 1. change a Component or Workload, then cut immutable releases for what changed
scripts/cut-release.sh acme-retail online-boutique
# 2. deploy them to the first environment
scripts/promote.sh acme-retail online-boutique development
# 3. later: promote what runs in development to staging, then staging to production
scripts/promote.sh acme-retail online-boutique staging
scripts/promote.sh acme-retail online-boutique production
```

Each step is a commit and a pull request. The scripts wrap
`occ componentrelease generate` and `occ releasebinding generate` in
file-system mode (no cluster access needed).

**Per-environment settings** go on the ReleaseBinding
(`componentTypeEnvironmentConfigs`, `workloadOverrides`). For example,
staging shows a banner, and production gets more CPU, while all
environments run the same release.

**Roll back:** `git revert` the merge commit. Argo CD moves the binding back
to the old release.

**Onboard a team:** add `namespaces/<ns>/platform/` and an AppProject
`argocd/config/projects/team-<ns>.yaml`. The ApplicationSets do the rest.

## Live demo scenes

`scripts/scene.sh <n>` prepares one scene: it makes a fresh branch from
`main`, runs the real commands (`yq`, `cut-release.sh`, `promote.sh`),
pushes the branch and prints the link to open the pull request. Merge the
pull request and watch Argo CD, the portal and the shop.

| Scene | Command | Shows |
| --- | --- | --- |
| 1 | `scripts/scene.sh 1` | A Workload change goes live in the sandbox with no release step |
| 2 | `scripts/scene.sh 2` | A new immutable release, bound to development only (staging unchanged) |
| 3 | `scripts/scene.sh 3` | Promotion staging -> production; waits for a manual sync in Argo CD |
| 4 | `scripts/scene.sh 4` | Drift: a kubectl edit is undone by Argo CD, a scaled Deployment by OpenChoreo |
| 5 | `scripts/scene.sh 5` | Rollback: a pull request that reverts scene 2 (or use GitHub's Revert button) |
| 6 | `scripts/scene.sh 6` | Onboarding: a new namespace with its environments and AppProject |
| 7 | `scripts/scene.sh 7` | Guardrails: the retail team adds an Environment; Argo CD refuses to sync it |

After a run, `scripts/reset-demo.sh` adds one commit that makes `main`
equal to the branch `demo-baseline` again (no force push), deletes the
`scene-*` branches, syncs production, and waits until everything is green.

## Known limits (OpenChoreo 1.4.0-m.3)

- `occ` file-system mode mixes namespaces that use the same project name,
  and `occ releasebinding generate` reads the namespace from the occ
  context. `scripts/lib.sh` works around both by running occ on a
  temporary copy of one namespace.
- There is no `occ` command to generate a ResourceRelease. The Resource
  controller names it `<resource>-<hash>`, and the hash depends only on the
  ResourceType and parameters, so the name is stable. See
  `resources/redis/release-bindings/`.
- ComponentReleases are immutable. Never edit one; cut a new one.
- On a small node, the first request to a fresh shop can time out while the
  .NET cart service warms up. `scripts/urls.sh` wakes them up.
