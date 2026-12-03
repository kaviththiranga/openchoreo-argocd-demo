# OpenChoreo GitOps sample with Argo CD

[OpenChoreo](https://openchoreo.dev) is not tied to a GitOps tool. Everything
you see in the portal (namespaces, environments, pipelines, component types,
projects, components, releases, promotions) is a Kubernetes resource, so any
GitOps agent that applies YAML from Git can drive it. The OpenChoreo docs use
[Flux CD](https://openchoreo.dev/docs/platform-engineer-guide/gitops/using-flux-cd)
as their example ([`openchoreo/sample-gitops`](https://github.com/openchoreo/sample-gitops)).
This repository shows the same model with [Argo CD](https://argo-cd.readthedocs.io).

The app is Google's [Online Boutique](https://github.com/GoogleCloudPlatform/microservices-demo)
(10 microservices and a Redis cache). It runs in several OpenChoreo
namespaces, and each one takes a different path:

| Namespace | Who | How they ship | Environments |
| --- | --- | --- | --- |
| `acme-sandbox` | Developers trying things | **Git holds only Components and Workloads.** OpenChoreo creates releases and deploys by itself (`autoDeploy`). | development |
| `acme-retail` | A product team running production | **Full GitOps.** Every release and every promotion is a file in Git and a pull request. Production needs a manual sync in Argo CD. | development, staging, production |
| `acme-outlet` | A new team | Not in `main`. The onboarding walkthrough adds it with one pull request. | development, production |

## What is where

```text
argocd/
  install/        Helm values + HTTPRoute for Argo CD itself (applied once by hand)
  bootstrap/      root-app.yaml: the only Argo CD object you apply by hand
  config/         synced by the root app
    projects/         Argo CD AppProjects: who may deploy what, and where
    applicationsets/  create one Argo CD Application per folder in namespaces/
namespaces/       the OpenChoreo resources (the same for any GitOps tool)
  <namespace>/
    platform/     owned by the platform team: Namespace, Environments,
                  DeploymentPipeline, ComponentTypes
    projects/
      <project>/  owned by the app team: Project, Components, Workloads,
                  ComponentReleases, ReleaseBindings, Resources
platform-shared/  copy of the cluster-wide types (ClusterComponentType, ...).
                  Not synced here (the Helm install owns them); occ reads them.
scripts/          cut-release.sh, promote.sh, scene.sh, urls.sh, reset-demo.sh
demo-assets/      files the onboarding walkthrough copies in (the outlet team)
```

Only `argocd/` is specific to Argo CD. `namespaces/` would look the same with
Flux or any other tool.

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

## Paths you can take

The sample makes one choice in each area below. Each row also names the
other common choice, so you can pick what fits your teams.

| Area | In this sample | Other choices |
| --- | --- | --- |
| **How a team ships** | Both: `acme-sandbox` uses `autoDeploy` (Git holds only Components and Workloads); `acme-retail` keeps every release and binding in Git | Pick per namespace. Start with `autoDeploy` in development namespaces |
| **Releases and promotions** | `occ` writes the files (`scripts/cut-release.sh`, `scripts/promote.sh`); people open the pull requests | A CI job or an OpenChoreo workflow opens the pull request ([build and release workflows](https://openchoreo.dev/docs/platform-engineer-guide/gitops/automations/build-and-release-workflows)) |
| **Production gate** | Production bindings sync through their own Argo CD app with manual sync | Pull request approval only (auto sync everywhere), or production in a separate branch or repo |
| **Team guardrails** | One AppProject per team: own namespace only, app kinds only | Add CODEOWNERS and branch protection so the pull request is stopped before merge |
| **Repository split** | One repository (mono repo) | A platform repo (`argocd/`, `namespaces/*/platform`) and one app repo per team (`namespaces/<ns>/projects`). Point the ApplicationSets at each repo |
| **GitOps tool** | Argo CD | Flux CD: see [`openchoreo/sample-gitops`](https://github.com/openchoreo/sample-gitops) and the mapping below |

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
- **New folder, new app.** Add `namespaces/<ns>/platform` or a project
  folder, and the ApplicationSets create the Argo CD Application.
- **Team isolation.** A team's apps belong to the AppProject `team-<ns>`.
  It may only write to its own namespace and only application kinds. A
  team that adds an `Environment` to its folder gets a sync error.
- **Production gate.** Production bindings go through their own app with
  no automated sync. After the pull request is merged, the app shows
  `OutOfSync` until someone presses **Sync**.
- **Health.** `argocd/install/values.yaml` adds a Lua health check for every
  `openchoreo.dev` kind, based on the `Ready` condition. Without it, Argo CD
  would show every OpenChoreo resource as Healthy.
- **Sync waves.** The Project and its ProjectReleaseBindings have wave `-1`,
  so OpenChoreo has created the environment's namespace before the component
  bindings arrive.
- **Tracking.** Argo CD 3.x tracks resources with an annotation, so
  resources that OpenChoreo creates by itself (ComponentReleases from
  `autoDeploy`, rendered releases) are never pruned by Argo CD.

## Using Flux CD instead

`namespaces/` stays as it is. Only the agent's own objects change:

| Need | Flux CD | Argo CD (this repo) |
| --- | --- | --- |
| Watch the repository | `GitRepository` | `repoURL` in each Application |
| Apply a folder | `Kustomization` | `Application` |
| One per folder, automatically | One `Kustomization` per folder, written by hand | `ApplicationSet` with a Git generator |
| Order | `dependsOn` | Sync waves + retry |
| Delete removed files | `prune: true` | `syncPolicy.automated.prune` |
| Undo hand edits | Always on | `syncPolicy.automated.selfHeal` |
| Production gate | Separate branch or `suspend` | Manual sync (no `automated` block) |
| Team guardrails | Kubernetes RBAC through `serviceAccountName` | AppProject: repos, namespaces, kinds |
| Health of OpenChoreo resources | `healthCheckExprs` (CEL) | Lua health check |
| UI | CLI (UIs are add-ons) | Built-in UI |

## Install

You need an OpenChoreo cluster (tested with **1.4.0-m.3** on k3d, all planes),
`kubectl`, `helm`, and the `occ` CLI for the release scripts.

1. Fork this repository and replace `kaviththiranga/openchoreo-argocd-sample`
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

## Walkthroughs

`scripts/scene.sh <n>` prepares one walkthrough on a fresh branch from
`main`: it runs the real commands (`yq`, `cut-release.sh`, `promote.sh`),
pushes the branch and prints the link to open the pull request. Merge it
and watch Argo CD, the portal and the shop.

| # | Command | Shows |
| --- | --- | --- |
| 1 | `scripts/scene.sh 1` | A Workload change goes live in the sandbox with no release step |
| 2 | `scripts/scene.sh 2` | A new immutable release, bound to development only (staging unchanged) |
| 3 | `scripts/scene.sh 3` | Promotion staging -> production; waits for a manual sync in Argo CD |
| 4 | `scripts/scene.sh 4` | Drift: a kubectl edit is undone by Argo CD, a scaled Deployment by OpenChoreo |
| 5 | `scripts/scene.sh 5` | Rollback: a pull request that reverts walkthrough 2 (or use GitHub's Revert button) |
| 6 | `scripts/scene.sh 6` | Onboarding: a new namespace with its environments and AppProject |
| 7 | `scripts/scene.sh 7` | Guardrails: the retail team adds an Environment; Argo CD refuses to sync it |

Afterwards, `scripts/reset-demo.sh` adds one commit that makes `main` equal
to the branch `demo-baseline` again (no force push), deletes the `scene-*`
branches, syncs production, and waits until everything is green.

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

## Related

- OpenChoreo GitOps docs: <https://openchoreo.dev/docs/platform-engineer-guide/gitops/overview>
- Docs issue for an official Argo CD guide: [openchoreo/openchoreo#5750](https://github.com/openchoreo/openchoreo/issues/5750)
- Installing OpenChoreo itself with Flux or Argo CD (reference repo, v1.4): [openchoreo/openchoreo#4858](https://github.com/openchoreo/openchoreo/issues/4858)
