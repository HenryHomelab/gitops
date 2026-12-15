# Homelab GitOps

One k3s cluster running a public observability and lakehouse **Platform** next to private **Workloads**, all reconciled by one Argo CD instance from this repo.

## Language

**Platform**:
The observability and lakehouse stack, declared in full in this public repo under `platform/`.
_Avoid_: platform domain, infra

**Component**:
One deployable piece of the **Platform**, such as ClickStack or SeaweedFS.
_Avoid_: service, module

**Workload**:
A private app whose name is declared in this repo and whose contents live in its **Workload Repo**.
_Avoid_: private app, private domain, tenant

**Workload Repo**:
The private repo under the `HenryHomelab` org that holds one **Workload**'s manifests, config and encrypted secrets.
_Avoid_: private GitOps repo, app repo

**Bootstrap Secret Floor**:
The out-of-band secrets a fresh cluster needs before Git can supply everything else: the age key and the GitHub App credential.
_Avoid_: seed secrets

**Adoption Guardrail**:
Bringing an already-running **Workload** under Argo CD without deleting anything: no pruning until the diff is clean, and PVCs and PersistentVolumes protected from pruning.
_Avoid_: migration, import

## Nodes

**acer-homelab**:
The amd64 control-plane node that runs Argo CD and the heavy **Platform** **Components**.

**pi**:
The arm64 node that runs demo load generators, node-level telemetry agents and existing **Workloads**.
