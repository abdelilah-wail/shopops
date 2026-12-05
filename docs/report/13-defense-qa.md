# 13 — Defense Q&A (40 Professor Questions & Honest Weaknesses)

## Architecture (Questions 1–5)
1. **Why split Terraform into 4 root modules (`persistent`, `serverless`, `cluster`, `jenkins`)?**
   So `teardown.sh` can destroy hourly compute (`jenkins` first, then `cluster`) every session without deleting ECR images, DynamoDB tables, or the serverless pipeline.
2. **Why deploy into public subnets without a NAT Gateway?**
   Learner Lab forbids or bills NAT Gateways (`~$0.045/hr` + data fees) across session stops; public subnets with `map_public_ip_on_launch = true` give nodes internet/ECR access for free.
3. **Why choose `us-east-1a` and `us-east-1b` specifically?**
   EKS requires 2 AZs; `us-east-1e` is avoided because AWS frequently rejects EKS control-plane subnet placement there.
4. **Why use per-service Helm charts instead of `helmfile` or the raw unified manifest?**
   It removes the `helmfile` CLI dependency while allowing independent `helm upgrade`/`rollback` per microservice and DynamoDB mode on `cart`.
5. **What happens to data when the cluster is destroyed?**
   `cart` items (`shopops-carts`) and incident logs (`shopops-incidents`, S3) persist; in-cluster MySQL, PostgreSQL, RabbitMQ, and Redis use `emptyDir` and reset cleanly on rebuild.

## Terraform (Questions 6–10)
6. **How do you prevent `terraform destroy` from deleting remote state?**
   `scripts/bootstrap-state.sh` creates the state S3 bucket and DynamoDB lock table via AWS CLI outside any `.tf` file.
7. **Why are `aws_s3_bucket` resources absent from `terraform/shopops/serverless`?**
   Learner Lab SCP `p-nxilesyt` explicitly denies `s3:GetBucketObjectLockConfiguration`, which `hashicorp/aws v5.100.0` calls during `aws_s3_bucket` create/refresh (`docs/learner-lab-notes.md` §12).
8. **Why did `cluster` avoid `data.aws_iam_session_context`?**
   Policy `Pvoclabs2` denies `iam:GetRole` on `voclabs`; we parsed `data.aws_caller_identity.current.arn` in HCL instead.
9. **Why use `-plugin-dir="$HOME/.terraform.d/plugins"` instead of default `terraform init`?**
   Local TLS inspection (`antigravity CA`) caused Go's `x509` verifier to reject `registry.terraform.io`; SHA256-verified provider binaries in `~/.terraform.d/plugins/` solve this cleanly.
10. **Why must `jenkins` be destroyed before `cluster`?**
    `terraform/shopops/jenkins` owns `aws_vpc_security_group_ingress_rule.eks_from_jenkins_443` referencing both SGs; destroying `jenkins` first cleanly removes the cross-SG rule before deleting the cluster SG.

## Kubernetes (Questions 11–16)
11. **Why run Kubernetes `1.35` instead of `1.30` from the brief?**
    `1.30` is retired and `1.32–1.34` cost `$0.60/hr` (Extended Support); `1.35` is Standard Support (`$0.10/hr`) until `2027-03-27`. *(Note: AWS defaults new clusters to `upgrade_policy.support_type = EXTENDED`, which only bills the extended rate after `1.35` leaves standard support around March 2027; setting `support_type = "STANDARD"` explicitly is a clean future improvement.)*
12. **Why `emptyDir` instead of EBS PVCs for MySQL, PostgreSQL, RabbitMQ, and Redis?**
    Keeps per-session teardown fast and avoids orphaned EBS volumes (`4` extra volumes saved), since persistence is demonstrated via DynamoDB (`cart`) and Prometheus/Grafana (`gp3` PVCs).
13. **Why does `catalog` use `tcpSocket` on `8080` for `livenessProbe` instead of `/health`?**
    `src/catalog/api/catalog.go` pings MySQL in `/health`; using `/health` as liveness would cause restart loops whenever MySQL restarts.
14. **What is the difference between `startupProbe` and `livenessProbe` on `ui`/`cart`/`orders`?**
    `startupProbe` gives Spring Boot up to `195s` (`15s + 18×10s`) to start before `livenessProbe` begins killing stalled pods.
15. **How does `Service/ui` expose traffic without AWS Load Balancer Controller?**
    EKS's built-in cloud controller creates an AWS Classic Load Balancer (`~$0.0225/hr`) on `:80`.
16. **How did you fix the AWS VPC CNI 17-pod-per-node limit during Step 7?**
    Peak simultaneous monitoring + HPA + CPU stress would hit `36/34` pods (`2 Pending`), so `hpa-test.sh` and `node-cpu-alarm-test.sh` refuse concurrent runs and we omit `monitoring` during stress drills (`26/34` steady).

## CI/CD & Jenkins (Questions 17–21)
17. **How is Jenkins administered without opening SSH port 22 or storing SSH keys?**
    Via AWS SSM Session Manager (`LabInstanceProfile` + EC2 Console Connect or `aws ssm start-session`), with port `8080` allowlisted only to `<ADMIN_IP>/32` and GitHub `hooks` CIDRs.
18. **Why did Jenkins Built-In Node go offline and Trivy Build #1 fail on `t3.small`?**
    AL2023 mounts `/tmp` as a ~950 MiB `tmpfs`; Jenkins' >1 GiB Free Temp Space check tripped (fixed at `100MiB` in UI), and Trivy Java DB exceeded `/tmp` (moved `TMPDIR` & `TRIVY_CACHE_DIR` to `/var/lib/jenkins/`).
19. **Why did Build #4 fail with `dial tcp 10.0.1.10:443: i/o timeout`?**
    `endpointPrivateAccess=true` made in-VPC DNS resolve EKS API to private IP `10.0.1.10:443`; resolved by adding TCP `443` ingress from Jenkins SG to EKS cluster SG (`0946023`).
20. **Why not give `LabRole` an EKS `STANDARD` Access Entry for Jenkins?**
    `LabRole` is already the node role (`EC2_LINUX` access entry), and AWS blocks a second entry for the same ARN; Jenkins deploys via scoped `ServiceAccount/jenkins-deployer` in namespace `retail`.
21. **Why add a 2 GiB swapfile in Jenkins `user-data`?**
    Prevents OOM crashes during Maven + Docker builds of Spring Boot `src/ui` inside 2 GiB RAM (`t3.small`).

## Security (Questions 22–26)
22. **How does `cart` access DynamoDB without AWS keys in Kubernetes?**
    Node launch template enforces IMDSv2 (`http_tokens = "required"`) with `http_put_response_hop_limit = 2`, letting containers inherit `LabRole`.
23. **How is the Jenkins `kubectl` credential scoped and stored?**
    `Role/jenkins-deployer` grants permissions strictly inside namespace `retail`; `~/.kube/shopops-jenkins-kubeconfig` (`chmod 600`) lives outside Git and is bound via `withCredentials(file(...))`.
24. **Why ignore `CVE-2026-47890` and `CVE-2026-47892` in `.trivyignore`?**
    Both require a breaking Spring Framework `7.0.9` / Boot 4 major upgrade; `src/ui` has no `RouterFunction` endpoints and `/chat` SSE is disabled (`app.chat.enabled: false`).
25. **How did you ensure no secrets leaked into the public GitHub fork?**
    `.gitignore` blocks `*.tfstate*`, `*.tfvars`, `*kubeconfig*`, `.env*`, `lambda/**/*.zip`; history and tracked files scanned clean for `AKIA`/`ASIA`/`ghp_`/private keys (Yarn JS bundle base64 `AKIA` false positive checked).
26. **How is the SNS topic protected against unauthorized publishers?**
    `aws_sns_topic_policy` permits `SNS:Publish` only from `cloudwatch.amazonaws.com` with `Condition: aws:SourceAccount = <ACCOUNT_ID>`.

## Monitoring & Serverless (Questions 27–31)
27. **Why disable Alertmanager and expose Grafana via `port-forward`?**
    Saves 1 pod slot, ~`100m` CPU / `128Mi` RAM, and `$0.0225/hr` ELB cost while still evaluating rules in Prometheus UI & Grafana.
28. **Why did Grafana enter `CrashLoopBackOff` (`Exit Code 137`) and how was it fixed?**
    Grafana `13.3.2` + 35-dashboard sidecar Bleve search exceeded `256Mi` RAM (`GOMEMLIMIT: 230MiB`) and `200m` CPU; fixed by raising limits to `500m`/`512Mi` (`bcf1436`).
29. **How is Grafana's admin password managed securely?**
    `adminPassword` is omitted from `deploy/monitoring/values.yaml`, so the Helm chart auto-generates a random Secret (`monitoring-grafana`) read via `kubectl get secret`.
30. **Why did `eks_nodes_high_cpu` use `period = 300` instead of `60`?**
    Node Launch Template uses basic EC2 monitoring (5-minute metric intervals); `period = 60` would remain `INSUFFICIENT_DATA`.
31. **Why does one `resolved` item appear in `shopops-incidents` right after `cluster` creation?**
    Newly created alarms with `ok_actions` transition `INSUFFICIENT_DATA → OK` on first evaluation, firing an initial `OK` (`resolved`) notification, not a real incident.

## FinOps (Questions 32–35)
32. **What stops automatically at Learner Lab session end, and what keeps billing?**
    Only EC2 instances auto-stop; EKS control plane (`$0.10/hr`), Classic ELB (`$0.0225/hr`), and EBS volumes keep billing until `./scripts/teardown.sh` runs.
33. **How are orphaned monitoring EBS volumes prevented during teardown?**
    `teardown.sh` runs `helm uninstall monitoring`, `kubectl delete pvc --all`, and polls `aws ec2 describe-volumes` until `0` cluster CSI volumes remain before running `terraform destroy`.
34. **What is the hourly burn rate when running vs idle?**
    Cluster + ELB ≈ `$0.21/hr` (+ `$0.03/hr` if Jenkins is up); idle between sessions = **`$0.00/hr`**.
35. **How much does the 10-minute CPU stress test cost in T3 Unlimited credits?**
    Even with zero accrued credits, ~`0.37` surplus vCPU-hours × `$0.05` = **`< $0.02`**.

## Honest Weaknesses & Improvements (Questions 36–40)
36. **Weakness: Broad shared `LabRole`.** *Answer:* Learner Lab blocks `iam:CreateRole`; in production we would replace `LabRole` with dedicated IRSA / EKS Pod Identity roles per service (`cart`, `ebs-csi`, Lambda).
37. **Weakness: Plain HTTP on UI ELB (`:80`) and Jenkins (`:8080`), plus `0.0.0.0/0` EKS API CIDR.** *Answer:* Ephemeral Learner Lab IPs lack ACM DNS domains; in production we'd add Route 53 + ACM TLS on ALB/NLB and VPN/bastion private-only EKS access.
38. **Weakness: `spring-cloud-gateway-webflux` internals were not audited for the ignored CVEs.** *Answer:* Documented explicitly as a caveat in `.trivyignore` and `docs/learner-lab-notes.md` §9, with upgrade scheduled for next Boot major release.
39. **Weakness: Retail service `ServiceMonitor`s were not wired to Prometheus.** *Answer:* Verified all 5 services expose `/actuator/prometheus` or `/metrics`; adding 5 `ServiceMonitor` CRs is a clean future step.
40. **Weakness: Post-fix Grafana UI load and live Step 7 `hpa-test.sh` / `node-cpu-alarm-test.sh` runs lack captured screenshots in agent logs.** *Answer:* Marked explicitly as **`NOT VERIFIED`** in `docs/report/11-evidence-index.md` until saved into `docs/evidence/`.
