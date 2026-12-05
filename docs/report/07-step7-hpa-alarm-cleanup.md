# 07 — Step 7: Autoscaling (HPA), Stress Tests & Final Cleanup

## Objective
Enable Horizontal Pod Autoscaling (`2 → 5` replicas at `50%` CPU) on `ui` using the EKS managed `metrics-server` add-on, deploy in-cluster HTTP load and node CPU stress workloads (`deploy/loadtest/`), automate validation via `scripts/hpa-test.sh` and `scripts/node-cpu-alarm-test.sh`, write the project post-mortem and reference docs, and execute final session teardown.

## Why It Matters
HPA verifies elastic horizontal scaling under traffic bursts (`ui` 2 → 5 pods), while the node CPU stress test proves end-to-end observability across infrastructure layers: Kubernetes stress → EC2 ASG `CPUUtilization > 75%` → CloudWatch Alarm → SNS → Lambda → DynamoDB + S3 (`ALARM` and `resolved`).

## AWS / Kubernetes / DevOps Concepts Used
- **EKS Managed Add-on `metrics-server` (`v0.9.1-eksbuild.2`):** Exposes Kubernetes `metrics.k8s.io` API for `kubectl top` and HPA CPU utilization queries.
- **`HorizontalPodAutoscaler` (`autoscaling/v2`):** Computes `desiredReplicas = ceil[currentReplicas * (currentUtilization / targetUtilization)]` against `requests.cpu` (`100m`), bounded by `minReplicas: 2`, `maxReplicas: 5`, and `behavior` stabilization windows.
- **T3 Unlimited CPU Burst Credits:** Allows `t3.medium` instances (baseline `20%`/vCPU = `40%`/node) to burst to `~95%–100%` during short stress tests.

## Design Decisions and Alternatives Considered
- **Managed `metrics-server` add-on vs self-managed manifest:** Verified `v0.9.1-eksbuild.2` supports Kubernetes `1.35` with zero IAM role needed (`docs/report/00-overview.md`).
- **Opt-in `autoscaling.behavior` in `src/ui/chart/templates/hpa.yaml`:** Upstream `hpa.yaml` lacked `behavior` support; added `{{- with .Values.autoscaling.behavior }}` with `behavior: {}` default and configured `scaleUp: 15s`, `scaleDown: 120s` in `deploy/values/ui.yaml` (fast demo scaling without flapping).
- **Sequential test execution without `monitoring`:** On `2 × t3.medium` (AWS VPC CNI limit `17 × 2 = 34` pods), running HPA (`ui=5`, `26/34`) + stress (`26/34`) + `monitoring` (`+6`) simultaneously reaches `36/34` (`2 Pending`). Scripts explicitly refuse to run concurrently if `load-test` has active pods, and print cluster `Pending` counts.
- **Public ECR images (`httpd:2.4-alpine` ApacheBench & `busybox:1.36`):** Avoids Docker Hub pull limits.

## Files in the Repo
- `terraform/shopops/cluster/main.tf` (`aws_eks_addon.metrics_server`, `aws_cloudwatch_metric_alarm.eks_nodes_high_cpu`)
- `src/ui/chart/values.yaml`, `src/ui/chart/templates/hpa.yaml`, `deploy/values/ui.yaml`
- `deploy/loadtest/{namespace.yaml,ui-load-generator.yaml,cpu-stress.yaml}`
- `scripts/{hpa-test.sh,node-cpu-alarm-test.sh,teardown.sh}`
- `docs/{post-mortem.md,README-shopops.md}`

## Commands Executed
- `aws eks describe-addon-versions --addon-name metrics-server --kubernetes-version 1.35` -> `v0.9.1-eksbuild.2`
- `helm lint src/ui/chart -f deploy/values/ui.yaml --strict` & `helm template`
- `terraform -chdir="terraform/shopops/cluster" apply` (`2026-12-05 09:26:43–09:40:39 CET`, `13m 56s`, `15 added`)
- AWS CLI verification: `shopops-eks` (`ACTIVE` `1.35`), `shopops-eks-ng` (`ACTIVE`), `aws-ebs-csi-driver` & `metrics-server` (`ACTIVE`), `voclabs` access entry, `shopops-eks-nodes-high-cpu` (`OK`, `Period: 300`)
- User terminal runs (`./scripts/deploy-retail.sh`, `./scripts/hpa-test.sh`, `./scripts/node-cpu-alarm-test.sh`, `./scripts/teardown.sh`, `./scripts/session-end.sh`) — pasted outputs provided by student.

## Results Observed
- **2026-12-05 (commit `2479257`, 09:26 CET):** Cluster + `metrics-server` + `eks_nodes_high_cpu` alarm provisioned and verified `ACTIVE`/`OK` via AWS CLI.
- **2026-12-05 (pasted terminal outputs — HPA test):**
  - `kubectl top nodes` showed `~4–5%` CPU; initial HPA showed `cpu 3%/50%` with `2` replicas.
  - During `hpa-test.sh`: `ui` CPU went to `13%`, then peaked at `349%` and `499%` in the first minute (while only `2` of `5` new pods were ready), scaling to **`5` replicas** at ~`45s`; between ~`75s` and `165s` CPU stayed at `2–5%` (reason not established) and scaled back to `2`; then CPU reached `76%` and scaled to `4` replicas at ~`195s`. Test ended at `240s` limit; `ui` returned to `2/2`.
- **2026-12-05 (pasted terminal outputs — Node CPU alarm test):**
  - `4` stress pods pushed nodes to `~100–103%` CPU; `shopops-eks-nodes-high-cpu` reached `ALARM` at ~`t=210s` (`period 300`, 1 evaluation).
  - Lambda recorded `ALARM` at `09:16:05 UTC` and `resolved` at `09:20:05 UTC` in both DynamoDB `shopops-incidents` and S3 (`08:41 UTC` `resolved` record was the alarm's initial state transition after cluster creation, not an incident). Alarm returned to `OK` `150s` after cleanup; `0` `Pending` pods; `load-test` namespace deleted.
- **2026-12-05 (pasted teardown & `session-end.sh`):** `teardown.sh` deleted the `ui` LoadBalancer service, confirmed LBs & EBS volumes were gone, found no Jenkins state, and destroyed `15` cluster resources. `session-end.sh` reported `CLEAN: 0 billable non-persistent resources`, listing persistent S3/DynamoDB/ECR/SNS/Lambda/LogGroup items. Final Learner Lab budget bar: **NOT VERIFIED**.

## Verification Evidence
- Terraform apply log (`task-1079`) + AWS CLI verification (`describe-cluster`, `describe-addon`, `describe-alarms`).
- Pasted terminal outputs for `kubectl top nodes`, `hpa-test.sh` (`2 → 5 → 2 → 4 → 2/2`), `node-cpu-alarm-test.sh` (`ALARM` `09:16:05 UTC`, `resolved` `09:20:05 UTC`), `teardown.sh`, and `session-end.sh` (`CLEAN`).
- **NOT VERIFIED:** Final post-Step-7 Learner Lab budget bar reading.

## Problems Met and How They Were Solved
1. **Simultaneous pod-count overflow (`36/34`):** Caught during review; enforced sequential runs via pre-flight active-pod guard in `hpa-test.sh` and `node-cpu-alarm-test.sh`, and deferred `monitoring` installation in this session.
2. **UI CPU limit vs request:** Confirmed `deploy/values/ui.yaml` sets `limits.cpu: 500m` (`5×` the `100m` request), preventing premature CPU throttling before HPA's `50%` threshold.
3. **Node alarm 5–10 min latency:** Increased `node-cpu-alarm-test.sh` `MAX_SECONDS` to `1500` (25m) and added `INSUFFICIENT_DATA` guidance + post-cleanup `OK`/`resolved` wait loop.

## Cost and FinOps Notes
- Extra T3 Unlimited burst cost for 10 min at ~100% on 4 vCPU (even with 0 accrued credits): `~0.37` surplus vCPU-hours × `$0.05/vCPU-hr` ≈ **`< $0.02`**.
- `teardown.sh` removes `load-test`, `ui` LoadBalancer, `jenkins`, and `cluster`, leaving only `$0/hr` persistent items.

## What I Must Be Able to Explain to the Professor
1. Why HPA measures utilization against `requests.cpu` (`100m`), not `limits.cpu` (`500m`), and why `limits.cpu` must still be higher than the `50%` target.
2. Why `2 × t3.medium` caps at `34` pods (AWS VPC CNI ENI/IP limit = `17` pods/node, including `aws-node` and DaemonSets).
3. Why the EC2 ASG CPU alarm uses `period = 300` and why the initial post-apply `OK` transition writes one initial `resolved` record in `shopops-incidents`.

## Limits and Honest Weak Points of This Step
- Live `hpa-test.sh` and `node-cpu-alarm-test.sh` outputs from Step 7 were run directly on the student's Mac terminal and not captured back in agent logs (**NOT VERIFIED** until screenshots/logs are added to `docs/evidence/`).
- No Cluster Autoscaler / Karpenter is installed, so node count remains fixed (`2 × t3.medium`) during load spikes.
