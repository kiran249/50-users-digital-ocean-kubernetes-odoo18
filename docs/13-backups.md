# Step 13: Backups

[⬅ Step 12](12-monitoring.md) · Next: [Step 14: Final check ➡](14-final-check.md)

**What you'll do:** set up `uat-backup-01` to copy everything important
to its 500 GB disk every night at 01:30.

**Why:** if something is deleted or breaks, you can bring it back. See
[Restore from backup](how-to/restore-from-backup.md).

What gets saved, and where (`/backup` on uat-backup-01):

| Part | What | Folder |
|------|------|--------|
| `postgres` | every database (Odoo and the extras) and the logins | `/backup/postgres/daily/<date>/` |
| `filestore` | Odoo's attachments | `/backup/filestore/daily/<date>/` |
| `pull` | Kubernetes snapshots, Jenkins (jobs and history), Rancher, Harbor settings | `/backup/hosts/.../<date>/` |
| `prune` | deletes daily copies older than 14 days, and Sunday copies older than 8 weeks | |
| `offsite` | optional extra copy in another region | |

> Days that didn't change much take almost no extra space: unchanged files
> are shared between days ("hard links").

---

## 13.1 Tools and the backup script (on uat-backup-01)

```bash
ssh uat-backup-01
```

```bash
apt-get install -y postgresql-client-16 rsync
```

```bash
curl -fsSLo /usr/local/bin/kubectl https://dl.k8s.io/release/v1.35.0/bin/linux/amd64/kubectl && chmod 755 /usr/local/bin/kubectl
```

```bash
install -m 755 /opt/odoo-uat/config/backup/uat-backup.sh /usr/local/sbin/uat-backup
```

```bash
install -m 600 /opt/odoo-uat/config/backup/uat-backup.env /etc/uat-backup.env
```

Only 1 Kubernetes manager? Delete the `cp02` and `cp03` lines in
`/etc/uat-backup.env` (`nano /etc/uat-backup.env`).

## 13.2 Database password (on uat-backup-01)

The `backup` login can read every database but change nothing. Save its
password where the PostgreSQL tools find it. In the first line, replace
`<PG_BACKUP_PASSWORD>`:

```bash
BACKUPPW='<PG_BACKUP_PASSWORD>'
echo "db.uat.internal:5432:*:backup:$BACKUPPW" > /root/.pgpass && chmod 600 /root/.pgpass
```

Test it. It prints a small table with `1`:

```bash
psql -h db.uat.internal -U backup -d postgres -c 'SELECT 1'
```

## 13.3 Access to Odoo's attachments (on uat-k8s-cp01)

The attachments live inside the cluster. Give the backup server a key that
can **only** list the Odoo pods and copy files out of them:

```bash
ssh uat-k8s-cp01
```

```bash
cd /opt/odoo-uat && kubectl apply -f k8s/backup-access.yaml
```

Build a small key file from it. Copy and paste this whole block:

```bash
TOKEN=$(kubectl -n odoo18 get secret filestore-backup-token -o jsonpath='{.data.token}' | base64 -d)
kubectl -n odoo18 get secret filestore-backup-token -o jsonpath='{.data.ca\.crt}' | base64 -d > /tmp/ca.crt
K=/root/filestore-backup.yaml
kubectl config --kubeconfig=$K set-cluster uat --server=https://k8s-api.uat.internal:6443 --certificate-authority=/tmp/ca.crt --embed-certs=true
kubectl config --kubeconfig=$K set-credentials filestore-backup --token="$TOKEN"
kubectl config --kubeconfig=$K set-context uat --cluster=uat --user=filestore-backup --namespace=odoo18
kubectl config --kubeconfig=$K use-context uat
rm /tmp/ca.crt
```

Move it to the backup server through your laptop (**laptop**):

```bash
scp uat-k8s-cp01:/root/filestore-backup.yaml . && ssh uat-k8s-cp01 rm /root/filestore-backup.yaml
```

```bash
ssh uat-backup-01 mkdir -p /root/.kube && scp filestore-backup.yaml uat-backup-01:/root/.kube/ && rm filestore-backup.yaml
```

Test it (**laptop**). It lists the two `odoo-...` pods:

```bash
ssh uat-backup-01 'chmod 600 /root/.kube/filestore-backup.yaml && KUBECONFIG=/root/.kube/filestore-backup.yaml kubectl get pods -l app=odoo'
```

## 13.4 Let the backup server copy files from the others (laptop)

The backup server gets its own SSH key:

```bash
ssh uat-backup-01 "ssh-keygen -t ed25519 -N '' -C uat-backup -f /root/.ssh/id_ed25519"
```

Now add that key to the servers it copies from. The key is only accepted
when it comes from the backup server's private IP. Copy and paste this
whole block:

```bash
PUB="$(ssh uat-backup-01 cat /root/.ssh/id_ed25519.pub)"
BIP="$(ssh uat-backup-01 "getent hosts uat-backup-01 | awk '{print \$1}'")"
echo "backup server IP: $BIP"
for h in uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-jenkins-01 uat-rancher-01 uat-harbor-01; do
  grep -qx "$h" config/common/server-list || continue
  ssh "$h" "echo 'from=\"$BIP\",no-port-forwarding,no-agent-forwarding,no-X11-forwarding,no-pty $PUB' >> /root/.ssh/authorized_keys"
done
```

It prints the backup server's `10.110.` address.

## 13.5 First run and the nightly schedule (on uat-backup-01)

```bash
ssh uat-backup-01
```

The first run takes a few minutes:

```bash
uat-backup all
```

```bash
ls /backup/postgres/daily/ /backup/filestore/daily/ /backup/hosts/
```

You see today's date in the first two, and one folder per server in the
third. Now switch on the nightly run (01:30):

```bash
cp /opt/odoo-uat/config/backup/uat-backup.cron /etc/cron.d/uat-backup
```

## 13.6 A copy in another region (optional, recommended)

The backup server sits in the same data centre as everything else. To
survive a data centre problem, also keep a copy elsewhere:

1. In DigitalOcean, create a **Spaces** bucket in **another region**, and
   a Spaces access key (*API → Spaces Keys*).
2. On uat-backup-01: `apt-get install -y rclone`, then `rclone config`.
   Choose *New remote*, name `spaces`, type *S3*, provider
   *DigitalOcean Spaces*, and enter the key.
3. In `/etc/uat-backup.env`, set `OFFSITE_REMOTE=spaces:<bucket name>`.

---

## ✅ Check

- The first run (13.5) printed its progress on screen, without any
  `ERROR` line.
- In Grafana, the **Oldest successful backup** panel shows less than 26
  hours.
- From tomorrow on, the nightly runs write to a log. Read its end with:

```bash
tail -20 /var/log/uat-backup.log
```

**If something goes wrong**

- *`postgres` part fails with `password authentication failed`*: redo 13.2.
- *`filestore` part fails with `Forbidden`*: redo 13.3.
- *`pull` part fails with `Permission denied (publickey)`*: redo 13.4. On
  one manager only? Make sure `/etc/uat-backup.env` doesn't list cp02 and
  cp03.

Run one part by itself to test it: `uat-backup postgres`,
`uat-backup filestore` or `uat-backup pull`.

> **What is not backed up:** Harbor's images (Jenkins can rebuild any of
> them from git) and Prometheus' history of measurements.
>
> **Test a restore now and then.** A backup you have never restored is
> only a hope. See [Restore from backup](how-to/restore-from-backup.md).

Next: [Step 14: Final check ➡](14-final-check.md)
