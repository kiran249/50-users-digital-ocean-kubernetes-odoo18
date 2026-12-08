# Step 11: Rancher, the cluster dashboard

[⬅ Step 10](10-jenkins.md) · Next: [Step 12: Monitoring ➡](12-monitoring.md)

**What you'll do:** start **Rancher** on `uat-rancher-01` and connect
the cluster to it.

**Why:** Rancher is a web page where you can see the cluster: which apps
run where, their logs, and a shell into them, all without typing
`kubectl`. It is only a viewer and remote control. **If Rancher is down,
Odoo keeps working.**

---

## 11.1 Start Rancher (on uat-rancher-01)

```bash
ssh uat-rancher-01
```

```bash
/opt/odoo-uat/config/common/install-docker.sh
```

Replace `<RANCHER_BOOTSTRAP_PASSWORD>` with the value from
`my-passwords.txt`, then run:

```bash
docker run -d --name rancher --restart=unless-stopped --privileged \
  -p 80:80 -p 443:443 -v /opt/rancher:/var/lib/rancher \
  -e CATTLE_BOOTSTRAP_PASSWORD='<RANCHER_BOOTSTRAP_PASSWORD>' \
  rancher/rancher:v2.16.0
```

Rancher needs 2 to 3 minutes to start. Write down this server's private
IP; you need it in a moment:

```bash
getent hosts uat-rancher-01
```

## 11.2 First login (browser)

1. With the VPN on, open `https://rancher.uat.internal`. The browser warns
   about the certificate (Rancher makes its own). Accept it and continue.
2. Log in with `<RANCHER_BOOTSTRAP_PASSWORD>`, then choose a new admin
   password. Save it in your password manager.
3. **Server URL:** type `https://` followed by the **private IP** from 11.1,
   e.g. `https://10.110.0.10`. Use the IP, not the name: the cluster
   can't look up `*.uat.internal` names.

## 11.3 Connect the cluster

1. In Rancher: **☰ → Cluster Management → Import Existing → Generic**.
2. Cluster name: `uat`. Click **Create**.
3. Rancher shows a few commands. Copy the one that starts with
   **`curl --insecure`** (the one for a self-signed certificate).
4. Run it on cp01:

```bash
ssh uat-k8s-cp01
```

Paste the command you copied and press Enter.

---

## ✅ Check

After 2 to 5 minutes, the `uat` cluster shows **Active** in
*Cluster Management*. Click it: you see 5 nodes, and under
*Workloads → Deployments* (namespace `odoo18`) the `odoo` deployment.

**If something goes wrong**

- *The cluster stays `Pending`*: on cp01, run
  `kubectl -n cattle-system logs deploy/cattle-cluster-agent`. If it can't
  reach Rancher, check the *Server URL* (☰ → Global Settings →
  `server-url`): it must be `https://<private IP>`.
- *Rancher's page doesn't load*: on uat-rancher-01, run
  `docker logs rancher | tail -50`.

> Upgrading later? Rancher and RKE2 versions must fit together. Check the
> [SUSE Rancher support matrix](https://www.suse.com/suse-rancher/support-matrix/)
> before upgrading either.

Next: [Step 12: Monitoring ➡](12-monitoring.md)
