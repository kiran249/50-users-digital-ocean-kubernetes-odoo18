# Step 10: Jenkins, the delivery robot

[⬅ Step 9](09-odoo.md) · Next: [Step 11: Rancher ➡](11-rancher.md)

**What you'll do:** install **Jenkins** on `uat-jenkins-01`, give it the
keys it needs, create the pipeline job, and run it once. That first run
creates Odoo's database `odoo-uat`.

**Why:** from now on you never install modules by hand. You press one
button in Jenkins, and it does all of this:

1. builds an image: Odoo plus the modules in `custom-addons/`,
2. uploads it to Harbor,
3. backs up the database and the attachments,
4. installs or upgrades the modules you chose,
5. switches both Odoo copies to the new image, one at a time.

Daily use is explained in [Deploy modules](how-to/deploy-modules.md).

---

## 10.1 Install (on uat-jenkins-01)

Docker is already installed there (step 7, *Check*).

```bash
ssh uat-jenkins-01
```

Java, git and the PostgreSQL tools (for backups):

```bash
apt-get install -y fontconfig openjdk-21-jre-headless git python3 postgresql-client-16
```

Jenkins' download key. ⚠️ Use the **2026** key; the older 2023 key
stopped working in March 2026:

```bash
curl -fsSL https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key -o /etc/apt/keyrings/jenkins-keyring.asc
```

```bash
echo "deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/" > /etc/apt/sources.list.d/jenkins.list
```

```bash
apt-get update && apt-get install -y jenkins
```

Let Jenkins use Docker, and start it:

```bash
usermod -aG docker jenkins && systemctl enable jenkins && systemctl restart jenkins
```

`kubectl`, to talk to the cluster (same version as the cluster):

```bash
curl -fsSLo /usr/local/bin/kubectl https://dl.k8s.io/release/v1.35.0/bin/linux/amd64/kubectl && chmod 755 /usr/local/bin/kubectl
```

Make Docker trust Harbor's certificate:

```bash
mkdir -p /etc/docker/certs.d/harbor.uat.internal && cp /usr/local/share/ca-certificates/uat-ca.crt /etc/docker/certs.d/harbor.uat.internal/ca.crt && systemctl restart docker
```

## 10.2 A cluster key file for Jenkins (laptop)

Jenkins needs a "kubeconfig": the file that lets `kubectl` control the
cluster. Copy it from cp01 and point it at the load balancer:

```bash
scp uat-k8s-cp01:/etc/rancher/rke2/rke2.yaml kubeconfig-uat.yaml
```

```bash
sed -i 's#https://127.0.0.1:6443#https://k8s-api.uat.internal:6443#' kubeconfig-uat.yaml
```

You upload it in 10.4, then delete it from your laptop.

## 10.3 First login (browser)

Get the one-time unlock password (laptop):

```bash
ssh uat-jenkins-01 cat /var/lib/jenkins/secrets/initialAdminPassword
```

With the VPN on, open `http://jenkins.uat.internal:8080` and paste it.

1. Choose **Install suggested plugins**. Check that these are in the list:
   *Pipeline*, *Git*, *Credentials Binding*, *Timestamper*.
2. Create your admin user. Save its password in your password manager.
3. Jenkins URL: `http://jenkins.uat.internal:8080/`

## 10.4 Credentials (browser)

Go to **Manage Jenkins → Credentials → System → Global credentials →
Add Credentials**, and add these three. The **ID** must be exactly as
shown:

| ID | Kind | What to fill in |
|----|------|-----------------|
| `github-credentials` | Username with password | your GitHub user name, and a GitHub *personal access token* that can read this repository |
| `harbor-credentials` | Username with password | `ci` and `<HARBOR_CI_PASSWORD>` |
| `kubeconfig-odoo` | Secret file | upload `kubeconfig-uat.yaml` from 10.2 |

Then delete the file from your laptop:

```bash
rm kubeconfig-uat.yaml
```

> A GitHub token: GitHub → *Settings → Developer settings → Personal
> access tokens → Fine-grained tokens*. Give it **Contents: Read-only** on
> this repository.

## 10.5 The pipeline job (browser)

1. **New Item** → name `odoo-uat` → **Pipeline** → OK.
2. Optional, *Discard old builds*: keep 30 builds. (You can only undo
   builds that still exist; see [Rollback](how-to/rollback.md).)
3. Under **Pipeline**, choose **Pipeline script from SCM**:
   - SCM: **Git**
   - Repository URL: your copy of this repository, e.g.
     `https://github.com/kiran249/50-users-digital-ocean-kubernetes-odoo18.git`
   - Credentials: `github-credentials`
   - Branch: `*/main`
   - Script Path: `Jenkinsfile`
4. **Save**.

Click **Build Now** once. This first build **fails in a few seconds,
which is expected**: it only teaches Jenkins the job's options. After
that, the button is called **Build with Parameters**.

> Using your own fork? Change `GITHUB_REPO` near the top of `Jenkinsfile`
> to your fork's address, too.

## 10.6 First real run: create the database (browser)

**Build with Parameters**:

- `MODULES`: `just_todo` (a small example module from `custom-addons/`)
- `ACTION`: `INSTALL`

Click **Build**. It takes 5 to 15 minutes. Because `odoo-uat` doesn't
exist yet, Odoo creates it, installs the module, and Jenkins switches the
Odoo copies to the new image.

---

## ✅ Check

- The build ends **green** (*SUCCESS*). Click it, then **Console Output**
  to see every step.
- In Harbor (`https://harbor.uat.internal` → *Projects → odoo*), the
  repository `odoo18-custom-addons` now holds an image.
- Open `https://odoo.uat.mycompany.com` and log in with user **admin** and
  password **admin**.

> ⚠️ **Change that password right now:** top-right menu → *My Profile →
> Account Security → Change Password*.

**If something goes wrong**

Open the failed build → **Console Output** and scroll to the first red
`ERROR` line.

- *`... is not installed on this agent`*: a tool from 10.1 is missing on
  `uat-jenkins-01`.
- *`permission denied ... docker.sock`*: run `systemctl restart jenkins`
  on `uat-jenkins-01` (the `docker` group from 10.1 is only picked up
  after a restart).
- *`unauthorized` when pushing*: check the `harbor-credentials` password,
  and that `ci` is a *Maintainer* of the `odoo` project (step 7.5).
- *`Unable to connect to the server`*: the `kubeconfig-odoo` file must
  contain `k8s-api.uat.internal`, not `127.0.0.1` (10.2).

More in [Troubleshooting](how-to/troubleshooting.md).

Next: [Step 11: Rancher ➡](11-rancher.md)
