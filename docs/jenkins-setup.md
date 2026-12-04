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

## 7. Every Session (Full Rebuild Checklist After Teardown, in Order)
Because Learner Lab stops EC2 instances and rotates cluster/public IPs between sessions (and `scripts/teardown.sh` destroys both `jenkins` and `cluster`), follow these steps in exact order at the start of each new session:

1. **Refresh `terraform.tfvars` (your `/32` IP + GitHub webhook CIDRs) and apply `cluster` + `jenkins`:**
   ```bash
   ./scripts/prepare-jenkins-tfvars.sh
   terraform -chdir="terraform/shopops/cluster" apply
   terraform -chdir="terraform/shopops/jenkins" apply
   ```
2. **Generate the scoped Jenkins kubeconfig (and refresh your local `~/.kube/config`):**
   ```bash
   aws eks update-kubeconfig --region us-east-1 --name shopops-eks --cli-connect-timeout 10 --cli-read-timeout 15
   ./scripts/setup-jenkins-access.sh
   ```
   This applies `deploy/jenkins/jenkins-rbac.yaml` and writes `~/.kube/shopops-jenkins-kubeconfig` (`chmod 600`).
3. **Wait ~3–5 minutes for `user-data` bootstrap, then get the initial admin password via browser Session Manager:**
   - Open **AWS EC2 Console (`us-east-1`) → Instances → `shopops-jenkins` → Connect → Session Manager tab → Connect**.
   - Run:
     ```bash
     tail -n 20 /var/log/shopops-jenkins-init.log
     sudo cat /var/lib/jenkins/secrets/initialAdminPassword
     ```
   - Open `jenkins_url` (`terraform -chdir="terraform/shopops/jenkins" output -raw jenkins_url`) and unlock Jenkins.
4. **Install plugins:**
   - Click **Install suggested plugins** (installs **Pipeline**, **Git**, **GitHub**, and **Credentials Binding**), then create your admin user.
5. **Apply the `/tmp` Free Temp Space monitor fix (required on `t3.small` ~950 MiB `/tmp` `tmpfs`):**
   - Go to **Manage Jenkins → Nodes → Built-In Node → Configure Monitors** (or **Nodes → Configure Monitors**).
   - Under **Free Temp Space**, set the threshold to **`100MiB`** (or lower, e.g. `100MB`) and save — otherwise Jenkins marks the Built-In Node offline because `/tmp` is < 1 GiB.
   - If the node is already offline, click **Bring this node back online**.
6. **Add the `shopops-jenkins-kubeconfig` credential:**
   - **Manage Jenkins → Credentials → System → Global credentials (unrestricted) → Add Credentials**
   - **Kind:** `Secret file` | **File:** `~/.kube/shopops-jenkins-kubeconfig` | **ID:** `shopops-jenkins-kubeconfig` → **Create**.
7. **Create the `shopops-ui` Pipeline job:**
   - **New Item** → name: `shopops-ui` → **Pipeline** → **OK**.
   - Under **Triggers**, check **GitHub hook trigger for GITScm polling**.
   - Under **Pipeline**:
     - **Definition:** `Pipeline script from SCM`
     - **SCM:** `Git`
     - **Repository URL:** `https://github.com/abdelilah-wail/shopops.git`
     - **Branch Specifier:** `*/main`
     - **Script Path:** `Jenkinsfile`
   - Click **Save**.
8. **Update the GitHub webhook URL:**
   - Get the new URL: `terraform -chdir="terraform/shopops/jenkins" output -raw github_webhook_url` (`http://<new-public-ip>:8080/github-webhook/`).
   - Open `https://github.com/abdelilah-wail/shopops/settings/hooks` → edit the webhook **Payload URL** → **Update webhook**.

