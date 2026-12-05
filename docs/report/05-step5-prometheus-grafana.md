# 05 — Step 5: Observability with Prometheus & Grafana

## Objective
Deploy `prometheus-community/kube-prometheus-stack` (pinned chart `94.5.0`, appVersion `v0.95.2`, Kubernetes `>=1.25.0-0`) into namespace `monitoring` on a custom `gp3` EBS `StorageClass`, sized to run alongside `retail` (`875m` / `2176Mi`) on `2 × t3.medium` nodes, with a `PrometheusRule` alert tested via a deliberately crashing pod in namespace `chaos-test`.

## Why It Matters
Cluster monitoring exposes pod CPU/memory saturation, PVC disk usage, and restart loops (`CrashLoopBackOff`) before outages impact users, using persistent `gp3` storage and `ClusterIP` + `kubectl port-forward` rather than costly public LoadBalancers.

## AWS / Kubernetes / DevOps Concepts Used
- **Prometheus Operator (`kube-prometheus-stack`):** Manages `Prometheus` and `PrometheusRule` CRDs (`monitoring.coreos.com/v1`).
- **`StorageClass` (`gp3`, `ebs.csi.aws.com`, `WaitForFirstConsumer`, `Delete`):** Provisions encrypted `gp3` EBS volumes bound only after pods schedule into an AZ, and deletes volumes when PVCs are deleted.
- **`kube-state-metrics` + `node-exporter`:** Expose Kubernetes object states (`kube_pod_container_status_waiting_reason`) and Linux host metrics.

## Design Decisions and Alternatives Considered
- **Alertmanager disabled (`alertmanager.enabled: false`):** Saves 1 pod slot, ~`100m` CPU / `128Mi` RAM, and extra PVC overhead; alerts still evaluate in Prometheus (`/alerts`) and Grafana (**Alerting → Alert rules**).
- **`ClusterIP` + `kubectl port-forward` vs LoadBalancer:** Zero extra ELB cost (`~$0.0225/hr` saved) and avoids public exposure of dashboards.
- **Auto-generated Grafana admin password:** Leaving `adminPassword` unset generates a random Secret `monitoring-grafana` (`admin-password` key), keeping passwords out of Git.
- **`ruleSelectorNilUsesHelmValues: false` + `release: monitoring` label:** Guarantees Prometheus Operator picks up `deploy/monitoring/rules/crashloop-alert.yaml`.
- **Public ECR image in `chaos-test`:** Uses `public.ecr.aws/docker/library/busybox:1.36` (verified `HTTP 200`), avoiding Docker Hub rate limits.

## Files in the Repo
- `deploy/monitoring/storageclass-gp3.yaml`
- `deploy/monitoring/values.yaml`
- `deploy/monitoring/rules/crashloop-alert.yaml` (`ChaosTestPodCrashLoopBackOff`, `for: 1m`)
- `deploy/monitoring/chaos-test-pod.yaml` (`Namespace/chaos-test`, `Pod/crash-test`)
- `scripts/install-monitoring.sh`, `scripts/teardown.sh` (verified uninstall + PVC delete + `aws ec2 describe-volumes` wait)

## Commands Executed
- Offline verification: `helm lint ... --strict`, `helm template ... --kube-version 1.35.0`
- Cluster apply (`2026-12-04 21:54–22:10 CET`, `16m 07s`): `terraform -chdir="terraform/shopops/cluster" apply`
- User terminal: `./scripts/install-monitoring.sh`, `kubectl get pods -n monitoring`, `kubectl describe pod -n monitoring -l app.kubernetes.io/name=grafana`, `kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80`

## Results Observed
- **2026-12-04 (commit `807c0c8`, 21:53 CET):** Created monitoring manifests, rules, values, and `install-monitoring.sh`; `helm lint --strict` and `helm template` passed with 0 Helm v4 warnings.
- **Live pod inspection (pasted by user at 23:34 CET):** 5 monitoring pods (`prometheus-operator`, `kube-state-metrics`, 2× `node-exporter`, `prometheus-0`) were `Running` `1/1` / `2/2`, while `monitoring-grafana` was `2/3 CrashLoopBackOff` (`OOMKilled` Exit Code `137` at `256Mi`).
- **2026-12-04 (commit `bcf1436`, 23:47 CET):** Raised Grafana resources to `100m`/`256Mi` requests and `500m`/`512Mi` limits; student ran the upgrade and **reported by the student** that it worked (output not pasted — **NOT VERIFIED**).
- **Pasted outputs / screenshots:** Two `gp3` EBS volumes (`5 GiB` and `2 GiB`) shown as `in-use`, and the `chaos-test` pod reached `CrashLoopBackOff` (pasted output). Whether `ChaosTestPodCrashLoopBackOff` reached `Firing` is **NOT VERIFIED**.

## Verification Evidence
- `helm lint --strict` and `helm template` (`2Gi` + `5Gi` `gp3` PVCs, `alertmanager` disabled, `ruleSelector: {}`).
- `kubectl describe pod` output proving root cause (`OOMKilled` Exit 137) before fix `bcf1436`, pasted `2 × gp3` `in-use` volumes screenshot, and `chaos-test` `CrashLoopBackOff` output.
- **NOT VERIFIED:** Post-fix `3/3 Running` Grafana output (reported by the student), exported Grafana dashboard JSON in `docs/evidence/`, and `ChaosTestPodCrashLoopBackOff` `Firing` state.

## Problems Met and How They Were Solved
1. **Throttled hotspot timeouts (`iam`/`sts`):** Switched to 5G.
2. **Helm repo stale `--ca-file`:** Re-added `prometheus-community` with active `$SSL_CERT_FILE`.
3. **Grafana `OOMKilled` (`Exit Code 137`) & CPU liveness timeouts:** Grafana 13.3.2 + 35-dashboard sidecar Bleve search indexing exceeded `256Mi`/`200m`; raised to `512Mi`/`500m` (`bcf1436`).

## Cost and FinOps Notes
- Monitoring pod requests (post-fix): **`365m` CPU / `960Mi` RAM** (`6` pods). Combined `retail + monitoring` = `1240m / 3136Mi` (`16` steady-state monitoring+retail pods, `26` total with `kube-system` out of `34` max).
- Extra EBS cost: `7 GiB gp3` (`5Gi` Prometheus + `2Gi` Grafana) × `$0.08/GB-month` ≈ **`$0.56/month`** (`~$0.0008/hr`). Volumes deleted on teardown.

## What I Must Be Able to Explain to the Professor
1. Why `gp3` uses `WaitForFirstConsumer` (avoids AZ mismatch between EBS volume and pod node).
2. Why `kubectl` proxy TLS forced offline `helm` chart inspection locally while `helm` works directly in the student's terminal, and how the CRD size fallback (`helm show crds ... | kubectl apply --server-side --force-conflicts -f -`) works.
3. Why all 5 retail services already expose Prometheus endpoints (`/actuator/prometheus` and `/metrics`), even though custom `ServiceMonitor`s were not added.

## Limits and Honest Weak Points of This Step
- Alertmanager is disabled, so notifications do not route externally (visible in Prometheus/Grafana UI only).
- `ServiceMonitor` CRs for retail application business metrics were not created (checked readiness only).
- Post-`bcf1436` live Grafana/Prometheus/`chaos-test` outputs are **NOT VERIFIED** in agent logs.
