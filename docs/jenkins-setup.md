# ShopOps — Jenkins Setup Guide (Learner Lab)

Step-by-step instructions to configure the Jenkins controller created by `terraform/shopops/jenkins` and connect it to GitHub and EKS.

---

## 1. Prepare `terraform.tfvars` and Apply Jenkins
1. From the repo root, generate the gitignored `terraform.tfvars` (adds your current `/32` IP and GitHub webhook CIDRs):
   ```bash
   ./scripts/prepare-jenkins-tfvars.sh
   ```
2. Apply `terraform/shopops/jenkins` (takes ~1 min EC2 create + ~3–5 min `user-data` bootstrap):
   ```bash
   terraform -chdir="terraform/shopops/jenkins" apply
   ```
3. Note the outputs:
   - `jenkins_url` (`http://<public-ip>:8080`)
   - `github_webhook_url` (`http://<public-ip>:8080/github-webhook/`)
   - `ssm_connect_command`

---

## 2. Get the Initial Admin Password (via SSM Session Manager, No SSH Needed)
Wait ~3–5 minutes after `apply` so `user-data` finishes installing Docker, Java 21, Jenkins, `kubectl`, Helm, and Trivy.

### Option (a) — Browser Console (Simplest, No Extra Tools Needed)
1. Open the **AWS EC2 Console** (`us-east-1`) → **Instances** → select **`shopops-jenkins`**.
2. Click **Connect** (top right) → open the **Session Manager** tab → click **Connect**.
3. In the browser terminal that opens, verify bootstrap finished and print the password:
   ```bash
   tail -n 20 /var/log/shopops-jenkins-init.log
   sudo cat /var/lib/jenkins/secrets/initialAdminPassword
   ```

### Option (b) — Local Mac Terminal CLI
*(Requires the AWS Session Manager plugin installed on your Mac.)*
1. Open an SSM shell:
   ```bash
   aws ssm start-session --target "$(terraform -chdir="terraform/shopops/jenkins" output -raw jenkins_instance_id)" --region us-east-1
   ```
2. Inside the shell, run:
   ```bash
   tail -n 20 /var/log/shopops-jenkins-init.log
   sudo cat /var/lib/jenkins/secrets/initialAdminPassword
   ```

Open `jenkins_url` (`http://<public-ip>:8080`) in your browser and paste the password.

---

## 3. Install Suggested Plugins & Verify Required Plugins
1. On the **Customize Jenkins** screen, click **Install suggested plugins** (this installs **Pipeline**, **Git**, **GitHub**, and **Credentials Binding**).
2. Create your first admin user (or continue as admin) and save the Jenkins URL.
3. Optional check: **Manage Jenkins → Plugins → Installed plugins** — confirm `Pipeline`, `Git`, `GitHub`, and `Credentials Binding` are enabled.

---

## 4. Create the Scoped EKS Kubeconfig Credential
1. In your **local Mac terminal**, create the `jenkins-deployer` ServiceAccount and kubeconfig outside the repo:
   ```bash
   ./scripts/setup-jenkins-access.sh
   ```
   This writes `~/.kube/shopops-jenkins-kubeconfig` with `600` permissions (never inside the repo).
2. In Jenkins UI: **Manage Jenkins → Credentials → System → Global credentials (unrestricted) → Add Credentials**:
   - **Kind:** `Secret file`
   - **File:** upload `~/.kube/shopops-jenkins-kubeconfig`
   - **ID:** `shopops-jenkins-kubeconfig`
   - Click **Create**.

---

## 5. Create the Pipeline Job from GitHub SCM
1. Jenkins Dashboard → **New Item** → name it `shopops-ui` → select **Pipeline** → **OK**.
2. Under **Triggers**, check **GitHub hook trigger for GITScm polling**.
3. Under **Pipeline**:
   - **Definition:** `Pipeline script from SCM`
   - **SCM:** `Git`
   - **Repository URL:** `https://github.com/abdelilah-wail/shopops.git` (public repo — no credentials needed)
   - **Branch Specifier:** `*/main`
   - **Script Path:** `Jenkinsfile`
4. Click **Save**, then click **Build Now** once to verify the full pipeline (`Checkout → Build Image → Trivy Scan → Push to ECR → Deploy to EKS → Rollout Status`).

---

## 6. Configure the GitHub Webhook (Update Each Session If IP Changes)
1. In GitHub: open `https://github.com/abdelilah-wail/shopops` → **Settings → Webhooks → Add webhook**.
2. **Payload URL:** paste `terraform -chdir="terraform/shopops/jenkins" output -raw github_webhook_url` (`http://<public-ip>:8080/github-webhook/`).
3. **Content type:** `application/json`.
4. **Which events:** `Just the push event`.
5. Ensure **Active** is checked and click **Add webhook** (GitHub sends a ping and should show a green checkmark).

---

## 7. Every Session (Checklist in Order)
Because Learner Lab stops EC2 instances and rotates cluster/public IPs between sessions, run these steps in order at the start of each new session:
1. Refresh your local `terraform.tfvars` (updates your current `/32` IP and GitHub webhook CIDRs) and apply `cluster` + `jenkins`:
   ```bash
   ./scripts/prepare-jenkins-tfvars.sh
   terraform -chdir="terraform/shopops/cluster" apply
   terraform -chdir="terraform/shopops/jenkins" apply
   ```
2. Refresh your local kubeconfig (`aws eks update-kubeconfig --region us-east-1 --name shopops-eks`) and regenerate the Jenkins kubeconfig for the new cluster endpoint and token:
   ```bash
   ./scripts/setup-jenkins-access.sh
   ```
3. Update the `shopops-jenkins-kubeconfig` **Secret file** credential in Jenkins (**Manage Jenkins → Credentials**) with the newly generated `~/.kube/shopops-jenkins-kubeconfig`.
4. Update the GitHub webhook **Payload URL** (`Settings → Webhooks`) to the new `terraform -chdir="terraform/shopops/jenkins" output -raw github_webhook_url`.

