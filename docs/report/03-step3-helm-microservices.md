# 03 — Step 3: Microservices Deployment, Probes & Zero-Downtime Rollout

## Objective
Deploy all 5 `retail-store-sample-app` services (`ui`, `catalog`, `cart`, `orders`, `checkout`) and their backing datastores into Kubernetes namespace `retail` using per-service Helm charts, `emptyDir` for in-cluster DBs, AWS DynamoDB `shopops-carts` for `cart`, real `livenessProbe`/`startupProbe` definitions, bounded DB resources, and execute a zero-downtime rolling update + rollback drill on `ui`.

## Why It Matters
Production Kubernetes workloads need readiness/liveness/startup probes to route traffic safely and recover crashed containers without restart loops during slow JVM startups. Meanwhile, DynamoDB integration proves stateless cloud persistence without static AWS credentials inside pods.

## AWS / Kubernetes / DevOps Concepts Used
- **Helm `upgrade --install` & `rollback`:** Declarative release management tracking revision history (`REVISION 1 -> 2 -> 1`).
- **Kubernetes Probes:**
  - `startupProbe`: Protects slow Spring Boot Java initialization before `livenessProbe` takes over.
  - `livenessProbe`: Restarts deadlocked containers.
  - `readinessProbe`: Controls Service endpoint membership for zero-downtime `RollingUpdate`.
- **Classic LoadBalancer (`Service/ui`):** Automatically provisioned by EKS cloud controller when `type: LoadBalancer` is used without AWS Load Balancer Controller.

## Design Decisions and Alternatives Considered
- **Opt-in chart template edits (`livenessProbe`, `startupProbe`, DB `resources` with `{}` defaults):** Upstream `src/*/chart` templates omitted liveness/startup probes and DB container `resources`. Adding `{}` defaults preserves upstream behavior while enabling safe values in `deploy/values/*.yaml`.
- **TCP socket liveness for `catalog` (`8080`) vs `/health`:** Inspecting `src/catalog/api/catalog.go` showed `/health` pings MySQL; using `/health` for liveness would trigger restart loops if MySQL restarted. Kept `/health` for `readinessProbe` and used `tcpSocket: 8080` for `livenessProbe`. (`checkout` `/health` returns static `OK`; Java services use `/actuator/health/liveness`.)
- **`emptyDir` (`persistence.enabled: false`) for MySQL/PostgreSQL/RabbitMQ/Redis:** Avoids orphaned EBS volumes on `2 × t3.medium` during per-session teardown, while `cart` uses persistent AWS DynamoDB (`shopops-carts`).

## Files in the Repo
- `deploy/values/{ui,catalog,cart,orders,checkout}.yaml`
- `src/{ui,catalog,cart,orders,checkout}/chart/values.yaml` & `templates/deployment.yaml`
- `src/catalog/chart/templates/mysql-statefulset.yaml`, `src/orders/chart/templates/{postgresql,rabbitmq}-statefulset.yaml`, `src/checkout/chart/templates/redis-deployment.yaml`
- `scripts/deploy-retail.sh`, `scripts/retail-status.sh`, `docs/evidence-checklist.md`

## Commands Executed
- Offline validation: `helm lint --strict src/<svc>/chart -f deploy/values/<svc>.yaml` and `helm template ...`
- User terminal execution (`[REPORTED]`): `./scripts/deploy-retail.sh`, `./scripts/retail-status.sh`
- Agent read-only DynamoDB check: `aws dynamodb scan --table-name shopops-carts --limit 10`
- User rolling update & rollback drill (`[REPORTED]`): `helm upgrade ui src/ui/chart -n retail -f deploy/values/ui.yaml --set image.tag=1.6.2 --wait`, `kubectl rollout status`, `curl` loop, `helm rollback ui 1`

## Results Observed
- **2026-12-02 (commit `fbabe39`, 18:29 CET):** Initial `deploy/values/*.yaml` and scripts committed.
- **2026-12-03 (commit `3f74f0b`, 09:07 CET):** Added opt-in probes & DB resources (20 files); `helm lint --strict` passed for all 5 charts.
- **2026-12-03 (pasted terminal outputs):**
  - `retail-status.sh` showed all 10 pods `Running` (`catalog` restarted once on first start).
  - `ui` image was `1.6.3` at Helm revision `1`; `helm upgrade` to `1.6.2` created revision `2` (confirmed with `helm get manifest --revision 2`); `helm rollback` created revision `3` back on `1.6.3`.
- **2026-12-03 (`[VERIFIED]` via `aws dynamodb scan` + pasted output):** A shop item was added to the cart in the browser and found in DynamoDB `shopops-carts` (2 items, `id` format `<customerId>:<itemId>`, confirming `cart` → DynamoDB + `idx_global_customerId` GSI via node `LabRole`).

## Verification Evidence
- `aws dynamodb scan --table-name shopops-carts` output (2 live cart items).
- Offline `helm lint --strict` & `helm template` pass across all 5 charts.
- Pasted terminal outputs for `retail-status.sh` (10 pods `Running`), `helm get manifest --revision 2` (`1.6.2`), and `helm rollback` to revision `3` (`1.6.3`). (Screenshots kept outside repo per `docs/evidence/README.md`.)

## Problems Met and How They Were Solved
- **Missing probes & unbounded DBs in upstream charts:** Audited real Go/Java/Node handlers and added opt-in `{}` template blocks (`3f74f0b`).
- **Service naming mismatch awareness:** Verified rendered Service names (`catalog`, `carts`, `orders`, `checkout`, `ui`) and DNS (`http://<svc>.retail.svc:80`).

## Cost and FinOps Notes
- `retail` namespace requests: **`875m` CPU / `2176Mi` RAM** total across 10 pods on `2 × t3.medium`.
- Classic Load Balancer (`Service/ui`): adds **`~$0.0225/hr`** while EKS cluster is up (`0` PVC/EBS costs because DBs use `emptyDir`).

## What I Must Be Able to Explain to the Professor
1. Difference between `startupProbe`, `readinessProbe`, and `livenessProbe`, and why `catalog` must NOT use `/health` (which queries MySQL) for liveness.
2. How `cart` writes to DynamoDB `shopops-carts` with zero AWS keys stored in Kubernetes Secrets or Helm values.
3. How `helm upgrade` + `RollingUpdate` + `helm rollback` achieves zero downtime across 2 `ui` replicas.

## Limits and Honest Weak Points of This Step
- Classic ELB exposes plain HTTP `:80` (no TLS/ACM domain or ALB Ingress Controller).
- In-cluster MySQL, PostgreSQL, RabbitMQ, and Redis use `emptyDir` and lose state when pods restart or the cluster is destroyed.
