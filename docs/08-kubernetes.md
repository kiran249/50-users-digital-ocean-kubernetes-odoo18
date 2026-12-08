# Step 8: Kubernetes, the cluster

[⬅ Step 7](07-harbor.md) · Next: [Step 9: Odoo ➡](09-odoo.md)

**What you'll do:**
1. Install **RKE2** (Kubernetes) on the 3 managers, then on the 2 workers.
2. Let them download images from Harbor.
3. Add three helpers to the cluster: **Traefik** (web traffic), **cert-manager**
   (HTTPS certificates) and **Longhorn** (disk storage).

**Why:** Kubernetes runs Odoo on the workers, keeps 2 copies running, and
restarts a copy if it crashes or its server dies.

> 💡 Most commands run on a specific server. The heading always says
> which one. You'll need `<RKE2_TOKEN>` from `my-passwords.txt`. It's the
> shared secret that lets servers join the cluster.

---

## 8.1 Prepare the workers (on uat-k8s-wk01, then uat-k8s-wk02)

Longhorn (the storage helper) needs a few system tools on the workers:

```bash
ssh uat-k8s-wk01
```

```bash
apt-get install -y open-iscsi nfs-common && systemctl enable --now iscsid
```

```bash
cp /opt/odoo-uat/config/rke2/multipath.conf /etc/multipath.conf && systemctl restart multipathd
```

```bash
printf 'iscsi_tcp\n' > /etc/modules-load.d/longhorn.conf && modprobe iscsi_tcp
```

Type `exit`, then do the same on `uat-k8s-wk02`.

## 8.2 First manager (on uat-k8s-cp01)

```bash
ssh uat-k8s-cp01
```

Copy the settings file and fill in the token and this server's IP.
In the first line, replace `<RKE2_TOKEN>` with the value from
`my-passwords.txt` (keep the quotes). Do the same in 8.3 and 8.4:

```bash
TOKEN='<RKE2_TOKEN>'
MYIP=$(getent hosts $(hostname) | awk '{print $1}')
mkdir -p /etc/rancher/rke2
sed -e "s|<RKE2_TOKEN>|$TOKEN|" -e "s|<PRIVATE_IP>|$MYIP|g" \
    /opt/odoo-uat/config/rke2/config-cp01.yaml > /etc/rancher/rke2/config.yaml
cat /etc/rancher/rke2/config.yaml | head -5
```

The output shows your token and a `10.110.` address. Now install and
start RKE2. The first start takes **2 to 5 minutes**:

```bash
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 sh -
```

```bash
systemctl enable --now rke2-server
```

Make the `kubectl` command (Kubernetes' remote control) available every
time you log in:

```bash
printf 'export KUBECONFIG=/etc/rancher/rke2/rke2.yaml\nexport PATH=$PATH:/var/lib/rancher/rke2/bin\n' >> /root/.bashrc && source /root/.bashrc
```

```bash
kubectl get nodes
```

`uat-k8s-cp01` shows `Ready`. If it says `NotReady`, wait one more minute
and try again.

## 8.3 Second and third managers (on uat-k8s-cp02, then uat-k8s-cp03)

Do **one at a time**. Wait until the first shows `Ready` before starting
the next. Skip this if you use only 1 manager.

```bash
ssh uat-k8s-cp02
```

```bash
TOKEN='<RKE2_TOKEN>'
MYIP=$(getent hosts $(hostname) | awk '{print $1}')
mkdir -p /etc/rancher/rke2
sed -e "s|<RKE2_TOKEN>|$TOKEN|" -e "s|<PRIVATE_IP>|$MYIP|g" \
    /opt/odoo-uat/config/rke2/config-cp-join.yaml > /etc/rancher/rke2/config.yaml
```

```bash
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 sh -
```

```bash
systemctl enable --now rke2-server
```

On **cp01**, `kubectl get nodes` now lists it as `Ready` (allow a few
minutes).

## 8.4 Workers (on uat-k8s-wk01, then uat-k8s-wk02)

```bash
ssh uat-k8s-wk01
```

```bash
TOKEN='<RKE2_TOKEN>'
MYIP=$(getent hosts $(hostname) | awk '{print $1}')
mkdir -p /etc/rancher/rke2
sed -e "s|<RKE2_TOKEN>|$TOKEN|" -e "s|<PRIVATE_IP>|$MYIP|g" \
    /opt/odoo-uat/config/rke2/config-worker.yaml > /etc/rancher/rke2/config.yaml
```

Note `INSTALL_RKE2_TYPE=agent` in the next command: a worker is an
"agent":

```bash
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 INSTALL_RKE2_TYPE=agent sh -
```

```bash
systemctl enable --now rke2-agent
```

## 8.5 Let the cluster download images from Harbor (all 5 Kubernetes servers)

Do this on **each** of cp01, cp02, cp03, wk01 and wk02. In the first
line, replace `<HARBOR_PULL_PASSWORD>` with the value from
`my-passwords.txt`:

```bash
PULLPW='<HARBOR_PULL_PASSWORD>'
sed "s|<HARBOR_PULL_PASSWORD>|$PULLPW|" /opt/odoo-uat/config/rke2/registries.yaml > /etc/rancher/rke2/registries.yaml && chmod 600 /etc/rancher/rke2/registries.yaml
```

Then restart RKE2 so it reads the file:

- on a **manager**: `systemctl restart rke2-server`
- on a **worker**: `systemctl restart rke2-agent`

Restart the managers one at a time.

## 8.6 Add the helpers: Traefik, cert-manager, Longhorn (on every manager)

RKE2 installs anything you put in a special folder. On **cp01, cp02 and
cp03**:

```bash
cp /opt/odoo-uat/config/rke2/manifests/*.yaml /var/lib/rancher/rke2/server/manifests/
```

Then, on cp01, watch them start. Press `Ctrl+C` to stop watching:

```bash
kubectl get pods -A -w
```

After about 5 minutes, everything in the namespaces `traefik`,
`cert-manager` and `longhorn-system` shows `Running` (or `Completed`).

---

## ✅ Check

On `uat-k8s-cp01`:

```bash
kubectl get nodes
```

```
NAME           STATUS   ROLES                       AGE
uat-k8s-cp01   Ready    control-plane,etcd,master   ...
uat-k8s-cp02   Ready    control-plane,etcd,master   ...
uat-k8s-cp03   Ready    control-plane,etcd,master   ...
uat-k8s-wk01   Ready    worker                      ...
uat-k8s-wk02   Ready    worker                      ...
```

```bash
kubectl get storageclass
```

It shows `longhorn (default)`.

On the HAProxy status page
(`http://uat-lb-01.uat.internal:8404/stats`), every backend is now
**green**.

From your laptop (VPN on or off), this answers `301` with
`Location: https://...`:

```bash
curl -sI http://odoo.uat.mycompany.com | head -3
```

**If something goes wrong**

- *A server stays `NotReady` or never appears*: look at its log, on that
  server: `journalctl -u rke2-server -n 100` (managers) or
  `journalctl -u rke2-agent -n 100` (workers). Usually it's a wrong token
  or a typo in `/etc/rancher/rke2/config.yaml`.
- *Longhorn pods crash*: step 8.1 was skipped on a worker.

> **Optional: kubectl on your laptop.** With the VPN on:
> ```bash
> scp uat-k8s-cp01:/etc/rancher/rke2/rke2.yaml ~/.kube/uat.yaml
> sed -i 's#https://127.0.0.1:6443#https://k8s-api.uat.internal:6443#' ~/.kube/uat.yaml
> KUBECONFIG=~/.kube/uat.yaml kubectl get nodes
> ```
> This file is a master key to the cluster. Keep it private.

Next: [Step 9: Odoo ➡](09-odoo.md)
