# 10 — Commands Reference (Grouped by Tool)

Commands actually used across ShopOps, grouped by CLI tool with one-line purpose (`<ACCOUNT_ID>` masked).

---

## AWS CLI (`--region us-east-1 --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager`)
- `aws sts get-caller-identity --output json` — Verify active Learner Lab account, `voclabs` role ARN, and credential validity.
- `aws iam get-role --role-name LabRole --query 'Role.Arn' --output text` — Confirm `LabRole` exists and retrieve its ARN.
- `aws iam simulate-principal-policy --policy-source-arn ... --action-names ...` — Read-only permission verification for `voclabs` and `LabRole`.
- `aws eks describe-cluster-versions --output table` — List available EKS versions and Standard vs Extended Support end dates.
- `aws eks describe-addon-versions --addon-name metrics-server --kubernetes-version 1.35` — Find managed `metrics-server` add-on version compatible with K8s `1.35`.
- `aws eks describe-cluster --name shopops-eks` / `describe-nodegroup` / `describe-addon` / `list-access-entries` — Verify live EKS cluster, nodes, add-ons, and IAM access entries.
- `aws eks update-kubeconfig --region us-east-1 --name shopops-eks` — Configure local `~/.kube/config` for `kubectl` and `helm`.
- `aws ecr describe-repositories` — Verify the 5 `retail-*` ECR repositories and `scanOnPush`.
- `aws dynamodb describe-table --table-name shopops-carts` / `aws dynamodb scan --table-name shopops-carts --limit 10` — Inspect DynamoDB schema/GSI and live cart items.
- `aws dynamodb scan --table-name shopops-incidents --limit 10` — Verify stored `ALARM` and `resolved` incident items.
- `aws s3api head-bucket` / `create-bucket` / `put-bucket-encryption` / `put-public-access-block` / `put-bucket-lifecycle-configuration` — Idempotently create and harden S3 buckets outside Terraform.
- `aws s3 ls s3://shopops-incidents-<ACCOUNT_ID>-us-east-1/incidents/ --recursive` — List JSON incident files written by Lambda.
- `aws ec2 describe-instances` / `describe-instance-status` / `get-console-output` — Check Jenkins EC2 health and cloud-init bootstrap progress.
- `aws ec2 describe-security-groups --group-ids ...` — Verify Jenkins SG `8080` rules and EKS cluster SG TCP `443` rule.
- `aws ec2 describe-volumes --filters "Name=tag-key,Values=ebs.csi.aws.com/cluster"` — Confirm CSI EBS volumes exist / are deleted on teardown.
- `aws ssm describe-instance-information` / `aws ssm start-session --target <id>` — Verify SSM registration and open shell without SSH.
- `aws sns list-subscriptions-by-topic --topic-arn ...` — Confirm Lambda subscription to `shopops-alerts`.
- `aws lambda get-function-configuration --function-name shopops-incident-handler` — Verify Lambda `Active` state, `python3.13`, `128MB`, `15s`, `LabRole`.
- `aws logs describe-log-groups` / `describe-log-streams` / `get-log-events` — Inspect 7-day retention and Lambda execution logs.
- `aws cloudwatch describe-alarms` / `set-alarm-state` / `describe-alarm-history` — Trigger `shopops-test-alarm` and inspect state transitions.

## Terraform
- `terraform -chdir="terraform/shopops/<mod>" init -plugin-dir="$HOME/.terraform.d/plugins"` — Initialize remote S3 backend using local AWS provider mirror.
- `terraform fmt "terraform/shopops/<mod>"` & `terraform -chdir="..." validate -no-color` — Format HCL files and validate configuration syntax.
- `terraform -chdir="..." plan -input=false -no-color` — Preview additions/changes/destructions safely before applying.
- `terraform -chdir="..." apply -auto-approve -input=false -no-color` — Provision resources in `persistent`, `serverless`, `cluster`, or `jenkins`.
- `terraform -chdir="terraform/shopops/serverless" state rm aws_s3_bucket.incidents` — Detach incidents bucket from TF state without deleting the live bucket.
- `terraform -chdir="..." destroy -auto-approve -input=false` — Destroy ephemeral `jenkins` first, then `cluster` (via `scripts/teardown.sh`).
- `terraform -chdir="..." output` — Print endpoints, instance IDs, Jenkins/webhook URLs, and resource names.

## `kubectl`
- `kubectl get nodes -o wide` / `kubectl get pods -A` — Verify node readiness and system/workload pods.
- `kubectl auth can-i '*' '*'` / `kubectl auth can-i update deployments -n retail --as=system:serviceaccount:retail:jenkins-deployer` — Verify admin and scoped RBAC rights.
- `kubectl apply -f deploy/jenkins/jenkins-rbac.yaml` / `deploy/monitoring/storageclass-gp3.yaml` / `deploy/monitoring/rules/` — Apply RBAC, StorageClass, and Alert rules.
- `kubectl apply -f deploy/monitoring/chaos-test-pod.yaml` / `kubectl delete -f ...` — Trigger and clean up `CrashLoopBackOff` test pod.
- `kubectl apply -f deploy/loadtest/...` / `kubectl delete namespace load-test` — Run and clean up HPA load and node CPU stress workloads.
- `kubectl get hpa -n retail` / `kubectl top nodes` — Observe Metrics Server API and HPA scaling (`2 → 5`).
- `kubectl rollout status deployment/ui -n retail --timeout=180s` — Block until zero-downtime rollout completes.
- `kubectl describe pod -n monitoring -l app.kubernetes.io/name=grafana` — Diagnose `OOMKilled` (`Exit Code 137`) and probe failures.
- `kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80` / `svc/monitoring-kube-prometheus-prometheus 9090:9090` — Access Grafana and Prometheus UIs locally without LoadBalancers.
- `kubectl get secret monitoring-grafana -n monitoring -o jsonpath='{.data.admin-password}' | base64 --decode; echo` — Read Grafana's auto-generated admin password.

## Helm (`v4.3.2`)
- `helm lint --strict "src/<svc>/chart" -f "deploy/values/<svc>.yaml"` — Offline strict lint of charts and values.
- `helm template <rel> <chart> -n <ns> -f <values> --kube-version 1.35.0` — Render Kubernetes YAML offline for RBAC/probe/PVC inspection.
- `helm repo add prometheus-community https://prometheus-community.github.io/helm-charts` / `helm repo update` / `helm search repo` / `helm pull` — Inspect pinned `kube-prometheus-stack` `94.5.0`.
- `helm upgrade --install <svc> <chart> -n <ns> -f <values> --wait --timeout 5m` — Idempotently install/upgrade retail and monitoring releases.
- `helm history ui -n retail` / `helm rollback ui 1 -n retail --wait` — Inspect release revisions and execute rollback drill.

## Docker & Trivy (local + `Jenkinsfile`)
- `docker build -t "${ECR_REPO}:${IMAGE_TAG}" -t "${ECR_REPO}:latest" --label "git.commit=${GIT_SHORT}" src/ui` — Build `retail-ui` image tagged with Jenkins build number.
- `docker push "${ECR_REPO}:${IMAGE_TAG}"` — Push verified image to ECR after login via `aws ecr get-login-password`.
- `docker rmi ... || true` — Clean up local build tags on Jenkins `t3.small` root disk.
- `trivy image --severity HIGH --no-progress --exit-code 0 <image>` — Non-blocking `HIGH` vulnerability report.
- `trivy image --severity CRITICAL --ignore-unfixed --ignorefile .trivyignore --no-progress --exit-code 1 <image>` — Blocking `CRITICAL` gate honoring documented `.trivyignore`.

## Git
- `git clone https://github.com/abdelilah-wail/shopops.git .` — Clone student's fork.
- `git status -uall --short` / `git diff` / `git ls-files` — Audit modified/tracked files before committing.
- `git add -- ... && git commit -m "..." && git push origin main` — Atomic commits for each verified step (`c9ff369` through `2479257`).
- `git log --format="%h | %ad | %s" --date=iso-strict` — Trace commit timeline and hashes.
