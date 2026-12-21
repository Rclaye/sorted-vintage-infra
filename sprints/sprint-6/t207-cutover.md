# Change plan: monitoring data onto static volumes (T207)

**What:** move Prometheus, Alertmanager, Grafana, Loki and Tempo off Kind's `local-path` volumes (inside the node, lost on every rebuild) onto five static `Retain` PersistentVolumes at `/var/lab-data/monitoring/<component>` (`~/sv-data/monitoring/<component>` on the lab host), so monitoring history survives a rebuild (Project 2, US4, SC-006).

**Decision:** start fresh. History since the 2026-12-19 19:10 UTC rebuild is dropped, not copied. It is about a day of lab telemetry; copying it adds file-ownership risk for no real value.

**Why it needs a hand step:** Kubernetes does not let a StatefulSet's `volumeClaimTemplates` change in place, and the existing claims have the same names as the new ones, so they would keep their old volumes. This is a one-time exception to ADR-0002 (Git is the only way in): the cutover only **deletes** StatefulSets and claims; everything that comes back is created by Argo CD and the Prometheus operator from Git. Every later rebuild creates the new claims directly, with no hand step.

**Pull requests (gitops):**

| Part | Branch | What | Safe to merge alone? |
| --- | --- | --- | --- |
| Policy | `feat/t205-monitoring-host-path-policy` (#159, merged) | Kyverno allows exactly the five `monitoring-*` names at their paths | Yes |
| A | `feat/t207a-monitoring-volumes` | `monitoring-volumes` Argo CD app (wave 0, no prune): five PVs, each reserved by `claimRef` for its chart's claim, plus Grafana's claim `monitoring-grafana-data` | Yes: the PVs wait unused; Grafana's new claim binds but nothing mounts it |
| B | `feat/t207b-monitoring-use-static-pvs` | Charts use the volumes: Prometheus and Alertmanager `storageClassName: ""` + `volumeName`, Grafana `existingClaim`, Loki `storageClass: "-"`, Tempo `storageClassName: '""'` | **No:** merge only inside the window below |

**Window:** about 30 minutes, lab only. Expect a gap of a few minutes in metrics, logs and traces per component while its pod restarts, and Grafana's own settings (not its dashboards, which come from Git) to reset.

## Before the window

1. Lab host reachable; all Argo CD apps `Synced`/`Healthy`.
2. `kyverno-policies` has synced #159:
   ```bash
   kubectl get validatingpolicies.policies.kyverno.io restrict-host-path-volumes -o jsonpath='{.metadata.annotations.policies\.kyverno\.io/title}'
   ```
   expect `Only Garage and monitoring PersistentVolumes use hostPath`.
3. **The claim names match.** The `claimRef` names come from `helm template`; check them against the live claims:
   ```bash
   kubectl -n monitoring get pvc
   ```
   expect `prometheus-kube-prometheus-stack-prometheus-db-prometheus-kube-prometheus-stack-prometheus-0`, `alertmanager-kube-prometheus-stack-alertmanager-db-alertmanager-kube-prometheus-stack-alertmanager-0`, `storage-loki-0`, `storage-tempo-0`. If any differ, fix PR A before merging it.
4. Merge PR A. Then:
   ```bash
   kubectl get pv | grep monitoring-
   kubectl -n monitoring get pvc monitoring-grafana-data
   ```
   expect four PVs `Available` (claim reserved), `monitoring-grafana` `Bound`, and `monitoring-volumes` `Synced`/`Healthy`. Nothing else changes.
5. Lab host has room: `df -h ~/sv-data` (≥ 25 GiB free; the volumes ask for 21 GiB).

## In the window

6. Note the start time. Merge PR B. Within ~3 minutes Argo CD syncs it:
   - Grafana rolls onto `monitoring-grafana-data`; Argo CD prunes its old claim.
   - The Prometheus operator recreates the Prometheus and Alertmanager StatefulSets, still on their old claims.
   - `loki` and `tempo` show a **sync error** (`spec: Forbidden: updates to statefulset spec ...`). Expected until step 8.
7. **Alertmanager first** (its silences live on its volume, so a silence added before this step would be lost):
   ```bash
   kubectl -n monitoring delete pvc alertmanager-kube-prometheus-stack-alertmanager-db-alertmanager-kube-prometheus-stack-alertmanager-0 --wait=false
   kubectl -n monitoring delete statefulset alertmanager-kube-prometheus-stack-alertmanager
   kubectl -n monitoring get pvc -w
   ```
   wait for the claim to come back `Bound` to `monitoring-alertmanager` and the pod to be ready. Then silence the monitoring namespace for an hour so the restarts below do not page:
   ```bash
   kubectl -n monitoring exec alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager -- amtool silence add namespace=monitoring --duration=1h --comment="T207 cutover" --alertmanager.url=http://localhost:9093
   ```
8. The other three, one at a time, the same way: delete the claim (`--wait=false`), delete the StatefulSet, wait until the new claim is `Bound` to its `monitoring-*` volume and the pod is ready.
   - Prometheus: claim `prometheus-kube-prometheus-stack-prometheus-db-prometheus-kube-prometheus-stack-prometheus-0`, StatefulSet `prometheus-kube-prometheus-stack-prometheus` (the operator recreates it).
   - Loki: claim `storage-loki-0`, StatefulSet `loki` (Argo CD recreates it; the sync error clears).
   - Tempo: claim `storage-tempo-0`, StatefulSet `tempo` (same).

   The old `local-path` volumes are deleted with their claims (their reclaim policy is `Delete`): that is the fresh start.

## Check it worked

9. Every claim on a static volume, nothing left on `local-path` in `monitoring`:
   ```bash
   kubectl -n monitoring get pvc -o custom-columns=NAME:.metadata.name,VOLUME:.spec.volumeName,CLASS:.spec.storageClassName
   ```
   expect five rows, volumes `monitoring-*`, class empty.
10. Data lands on the lab host: `du -sh ~/sv-data/monitoring/*` grows over a few minutes (Prometheus `wal/`, Loki `tsdb-shipper-active/` and `chunks/`, Tempo `wal/`, Grafana `grafana.db`, Alertmanager `nflog` and `silences`).
11. All Argo CD apps `Synced`/`Healthy` (46 with `monitoring-volumes`), and no pod in `monitoring` restarting.
12. **Survives a restart** (also the real-binary WAL replay T201 left for here): after at least 15 minutes of data, delete each pod once and check, after it is back:
    - Prometheus logs `WAL replay completed`, and `count_over_time(up{job="apiserver"}[30m])` still covers the time before the restart;
    - Loki still returns `{namespace="sv-dev"}` lines from before the restart;
    - Tempo still finds a trace from before the restart (Grafana → Explore → Tempo);
    - Alertmanager still shows the T207 silence;
    - Grafana starts with `grafana.db` intact (log line `migrations completed`, no new admin set-up).
13. Expire the silence, or let its hour run out.

Record the times and results in `docs/verification-log.md` and tick T207 in `specs/002-change-correlation/tasks.md`. The full proof across a rebuild is T226 (the next rebuild drill).

## Roll back

Revert PR B's merge commit in gitops, merge the revert, then repeat steps 7–8 (delete each claim and StatefulSet) so they come back on `local-path`. The data already written under `~/sv-data/monitoring/` stays on disk (Retain) and is simply unused. PR A can stay merged.

If one component fails (for example a pod in `CrashLoopBackOff` with `permission denied` on its data folder), roll back all of B rather than leaving a mix; note the error for T201's record.
