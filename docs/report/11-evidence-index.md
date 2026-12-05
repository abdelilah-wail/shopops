# 11 — Evidence Index

Status of evidence artifacts across Steps 1–7. Per `docs/evidence/README.md`, screenshots containing `<ACCOUNT_ID>` or email are kept outside the public Git repo; only redacted text outputs and Grafana dashboard JSON belong in `docs/evidence/`.

| # | Step | Artifact / Screenshot | Source / Command | Verification Status | Saved in `docs/evidence/`? |
|---|---|---|---|---|---|
| 1 | Step 1 | Session-start & CLEAN check | `./scripts/session-start.sh` | VERIFIED in agent logs | Pending text export |
| 2 | Step 1 | Remote state S3 + DynamoDB lock | `./scripts/bootstrap-state.sh` + AWS Console | VERIFIED in agent logs | Pending text export |
| 3 | Step 2 | Persistent ECR (5) + DynamoDB (2) | `terraform output` + `aws ecr describe-repositories` | VERIFIED in agent logs | Pending text export |
| 4 | Step 2 | EKS `1.35` Cluster & `voclabs` Access | `aws eks describe-cluster` + `list-access-entries` | VERIFIED in agent logs | Pending text export |
| 5 | Step 2 | Nodes Ready & `auth can-i` | `kubectl get nodes -o wide` + `kubectl auth can-i '*' '*'` | VERIFIED (3 Dec pasted: 2 nodes Ready, `yes`) | Kept outside repo / text pending |
| 6 | Step 3 | All 10 `retail` pods & `ui` LB URL | `./scripts/deploy-retail.sh` + `./scripts/retail-status.sh` | VERIFIED (3 Dec pasted: 10 Running; `catalog` 1 restart) | Kept outside repo / text pending |
| 7 | Step 3 | Live storefront browser + cart item | `http://<ui-lb-hostname>` screenshot | VERIFIED (item added & found in DynamoDB) | Screenshot outside repo |
| 8 | Step 3 | `shopops-carts` DynamoDB items | `aws dynamodb scan --table-name shopops-carts` | VERIFIED in agent logs (2 items) | Pending text export |
| 9 | Step 3 | Rolling update + rollback | `helm upgrade` (`1.6.2` rev 2) + `helm rollback` (`1.6.3` rev 3) | VERIFIED (3 Dec pasted `helm get manifest` & rollback) | Pending text export |
| 10 | Step 4 | Jenkins Builds #3, #4, #5 | Jenkins Console Outputs (`#5`: `SUCCESS`, tag `5`, rev `4`, ~7s) | VERIFIED (pasted consoles #3–#5); Build #2 **NOT VERIFIED** | Screenshots outside repo |
| 11 | Step 4 | Trivy scan & `.trivyignore` | `.trivyignore` + `Jenkinsfile` + Build #3/#5 | VERIFIED | In repo |
| 12 | Step 4 | GitHub Webhook & Build #6 | GitHub Webhooks green tick; Build #6 auto-started | Green tick VERIFIED; Build #6 reported by student (console **NOT VERIFIED**) | Screenshot outside repo |
| 13 | Step 5 | Monitoring pods, 2× `gp3` volumes, Grafana fix | `kubectl get pods` + `2× gp3` (`5Gi`, `2Gi` `in-use`) | Volumes VERIFIED; post-`bcf1436` upgrade **reported by student** (**NOT VERIFIED** in output) | Screenshot outside repo |
| 14 | Step 5 | Grafana dashboard + JSON export | Grafana UI → Share → Export JSON (`Namespace (Pods)`) | **NOT VERIFIED** | Pending JSON export |
| 15 | Step 5 | `chaos-test` `CrashLoopBackOff` & Alert | `kubectl get pods -n chaos-test` + Prometheus `/alerts` | `CrashLoopBackOff` VERIFIED (pasted); `Firing` **NOT VERIFIED** | Pending |
| 16 | Step 6 | Serverless resources & `test-incident-chain.sh` | `./scripts/test-incident-chain.sh` (`ALARM` & `resolved`) | VERIFIED in agent logs | Pending text export |
| 17 | Step 7 | `metrics-server` & `kubectl top nodes` | `aws eks describe-addon` + `kubectl top nodes` (`4–5%`) | VERIFIED (5 Dec pasted) | Pending text export |
| 18 | Step 7 | `ui` HPA scale (`2 → 5 → 2 → 4 → 2/2`) | `./scripts/hpa-test.sh` (`349%/499%` -> `5` at 45s) | VERIFIED (5 Dec pasted) | Pending text export |
| 19 | Step 7 | Node CPU alarm `ALARM → OK` & Lambda | `./scripts/node-cpu-alarm-test.sh` (`09:16:05Z` / `09:20:05Z`) | VERIFIED (5 Dec pasted) | Pending text export |
| 20 | All | Final teardown CLEAN + Learner Lab budget bar | `./scripts/teardown.sh` (15 destroyed) + `./scripts/session-end.sh` (`CLEAN`) | Teardown & `session-end.sh` VERIFIED (pasted); final budget **NOT VERIFIED** | Screenshot outside repo |
