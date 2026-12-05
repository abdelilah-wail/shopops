# 12 — Demo Video Script (6 to 8 Minutes)

**Target duration:** ~7 minutes. Show only components actually built and verified in ShopOps.

---

### Scene 1 — Introduction & FinOps Baseline (`0:00 – 0:50`, ~50s)
- **Show:** `docs/README-shopops.md` architecture overview + `./scripts/session-start.sh` output + Learner Lab budget bar (`$50` cap / `$35` personal ceiling).
- **Say:** "Hi, this is ShopOps—our automated deployment of AWS's 5-microservice Retail Store app on Amazon EKS inside AWS Academy Learner Lab. Because Learner Lab has a $50 cap and 4-hour sessions, we start every session with `session-start.sh` to verify credentials and confirm zero leftover billable resources."

### Scene 2 — Terraform Multi-Module Architecture & EKS Cluster (`0:50 – 2:00`, ~70s)
- **Show:** `terraform/shopops/` directory (`persistent`, `serverless`, `cluster`, `jenkins`), `scripts/bootstrap-state.sh`, AWS Console/CLI showing ECR (5 repos), DynamoDB (`shopops-carts`, `shopops-incidents`, `shopops-tfstate-lock`), and EKS `shopops-eks` (`v1.35`, `2× t3.medium`, `aws-ebs-csi-driver`, `metrics-server`).
- **Say:** "We split Terraform into persistent and ephemeral layers. `bootstrap-state.sh` manages our remote state and incidents S3 buckets via AWS CLI to bypass Learner Lab's SCP deny on `s3:GetBucketObjectLockConfiguration`. Notice we pinned Kubernetes 1.35 in Standard Support ($0.10/hr) rather than 1.30/1.33 to avoid the $0.60/hr Extended Support fee, and used IMDSv2 hop-limit 2 on nodes so pods inherit `LabRole` cleanly."

### Scene 3 — Live Microservices, DynamoDB & Zero-Downtime Rollout (`2:00 – 3:15`, ~75s)
- **Show:** `kubectl get pods -n retail -o wide` (10 pods Running), Classic ELB URL in browser with an item added to cart, `aws dynamodb scan --table-name shopops-carts`, and `helm history ui -n retail` + rolling update/rollback clip.
- **Say:** "All 5 services run in namespace `retail` with startup, readiness, and liveness probes (`tcpSocket` on `catalog` so MySQL restarts don't loop it). Adding a product to the cart writes directly to AWS DynamoDB `shopops-carts` without static keys. With 2 `ui` replicas and readiness probes, `helm upgrade` and `helm rollback` keep HTTP 200 availability."

### Scene 4 — Jenkins CI/CD, Trivy DevSecOps & Private EKS RBAC (`3:15 – 4:30`, ~75s)
- **Show:** `Jenkinsfile`, `.trivyignore`, `deploy/jenkins/jenkins-rbac.yaml`, Jenkins Build #5 pipeline stages, and GitHub webhook delivery.
- **Say:** "Our ephemeral `t3.small` Jenkins controller connects via SSM Session Manager—no SSH keys—and pushes `retail-ui` to ECR. Along the way we solved `/tmp` `tmpfs` exhaustion during Trivy Java DB extraction, documented two `spring-webflux` CVEs in `.trivyignore` after confirming `/chat` SSE is disabled, opened TCP 443 to EKS's private endpoint, and deployed via a namespace-scoped `jenkins-deployer` kubeconfig."

### Scene 5 — Observability & `CrashLoopBackOff` Alert (`4:30 – 5:35`, ~65s)
- **Show:** `deploy/monitoring/values.yaml`, `kubectl get pods,pvc -n monitoring`, Grafana **Namespace (Pods)** dashboard via `kubectl port-forward`, and Prometheus `/alerts` showing `ChaosTestPodCrashLoopBackOff`.
- **Say:** "Prometheus and Grafana run on `gp3` EBS PVCs (`5Gi` + `2Gi`) sized for `2× t3.medium`, accessed securely via `port-forward` with an auto-generated Secret password. After resolving a `256Mi` Grafana `OOMKilled` issue by bumping to `512Mi`, our `PrometheusRule` reliably catches `CrashLoopBackOff` in `chaos-test`."

### Scene 6 — HPA Scaling, CPU Alarm & Serverless Incident Chain (`5:35 – 6:45`, ~70s)
- **Show:** `scripts/hpa-test.sh` (`ui` scaling `2 → 5`), `scripts/node-cpu-alarm-test.sh` / `test-incident-chain.sh`, DynamoDB `shopops-incidents` (`ALARM` & `resolved` entries), S3 `incidents/YYYY/MM/DD/<id>.json`, and CloudWatch Lambda logs.
- **Say:** "With `metrics-server` and ApacheBench in `load-test`, `ui` scales from 2 to 5 pods at 50% CPU. Separately, stressing all 4 vCPUs crosses 75% for 5 minutes on CloudWatch, firing SNS `shopops-alerts` into our Python 3.13 Lambda, which archives both `ALARM` and `resolved` events to DynamoDB and S3."

### Scene 7 — Clean Teardown & Wrap-up (`6:45 – 7:15`, ~30s)
- **Show:** `./scripts/teardown.sh` completing + `./scripts/session-end.sh` (`CLEAN: 0 billable non-persistent resources found`) + Learner Lab budget bar.
- **Say:** "Finally, `teardown.sh` cleans up Load Balancers, PVCs, Jenkins, and the EKS cluster in order, leaving zero hourly charges and only our `$0/hr` persistent state, ECR, DynamoDB, and serverless pipeline. Total project spend stayed around `$1` of our `$50` limit."
