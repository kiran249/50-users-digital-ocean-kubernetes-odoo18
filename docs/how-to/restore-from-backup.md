# How to: restore from the nightly backup

[Back to the start](../../README.md)

Use this when a [Jenkins rollback](rollback.md) isn't possible: for
example, data was deleted by mistake, or the database server was lost.

> ⚠️ Restoring replaces **all** of Odoo's data with the backup's. Work done
> after that night is lost. Odoo is down while you restore. Warn your
> users first.

Restore the **database and the attachments from the same date**, so they
match.

---

## 1. Pick a date (on uat-backup-01)

```bash
ssh uat-backup-01
```

```bash
ls /backup/postgres/daily/ /backup/postgres/weekly/
```

Pick a date, then set it (replace the example date):

```bash
D=2026-12-01
```

Check that the backup file is readable. It prints `dump OK`:

```bash
pg_restore --list /backup/postgres/daily/$D/odoo-uat.dump > /dev/null && echo "dump OK"
```

## 2. Stop Odoo (on uat-k8s-cp01)

In a **second** terminal window:

```bash
ssh uat-k8s-cp01
```

```bash
kubectl -n odoo18 scale deployment/odoo --replicas=0
```

## 3. Put the database back (on uat-backup-01)

Back in the first window. Replace `<PG_ODOO_PASSWORD>`:

```bash
export PGHOST=db.uat.internal PGUSER=odoo PGPASSWORD='<PG_ODOO_PASSWORD>'
```

Delete the current database and create an empty one:

```bash
dropdb --if-exists --force odoo-uat && createdb -O odoo odoo-uat
```

Load the backup into it. This takes a few minutes:

```bash
pg_restore -d odoo-uat --no-owner --no-privileges --single-transaction --exit-on-error /backup/postgres/daily/$D/odoo-uat.dump
```

## 4. Put the attachments back

On **uat-k8s-cp01**, start a temporary helper pod that has the shared
folder attached:

```bash
kubectl -n odoo18 run fs-restore --restart=Never --image=odoo:18.0 --overrides='{"spec":{"securityContext":{"runAsUser":0},"containers":[{"name":"fs-restore","image":"odoo:18.0","command":["sleep","3600"],"securityContext":{"runAsUser":0},"volumeMounts":[{"name":"d","mountPath":"/var/lib/odoo"}]}],"volumes":[{"name":"d","persistentVolumeClaim":{"claimName":"odoo-pvc"}}]}}'
```

```bash
kubectl -n odoo18 wait --for=condition=Ready pod/fs-restore --timeout=5m
```

On your **laptop**, send the backup into the helper pod. Replace
`2026-12-01` with your date:

```bash
ssh uat-backup-01 cat /backup/filestore/daily/2026-12-01/filestore.tar.gz | ssh uat-k8s-cp01 'KUBECONFIG=/etc/rancher/rke2/rke2.yaml /var/lib/rancher/rke2/bin/kubectl -n odoo18 exec -i fs-restore -- sh -c "cat > /tmp/fs.tgz"'
```

Back on **uat-k8s-cp01**, unpack it over the old attachments:

```bash
kubectl -n odoo18 exec fs-restore -- sh -c 'rm -rf /var/lib/odoo/filestore && tar -xzf /tmp/fs.tgz -C /var/lib/odoo && chown -R odoo:odoo /var/lib/odoo'
```

```bash
kubectl -n odoo18 delete pod fs-restore
```

## 5. Start Odoo (on uat-k8s-cp01)

```bash
kubectl -n odoo18 scale deployment/odoo --replicas=2
```

```bash
kubectl -n odoo18 rollout status deployment/odoo --timeout=10m
```

## ✅ Check

Log in to Odoo. The data is as it was on that night, and attachments
(e.g. images on products) open.

---

## Other things you can restore

- **The other databases** (`metabase`, `keycloak`, `wso2am_db`,
  `wso2shared_db`): the same as step 3, with that app's login and password
  instead of `odoo`, and that app scaled to 0 instead of Odoo.
- **A whole new database server:** do [step 6](../06-database.md) again on
  a new droplet, then step 3 above for each database.
- **Jenkins or Rancher:** stop the service, then copy the folder back from
  `/backup/hosts/`. Example for Jenkins, on uat-jenkins-01:
  `systemctl stop jenkins`, then
  `rsync -a root@uat-backup-01.uat.internal:/backup/hosts/uat-jenkins-01_var_lib_jenkins/<date>/ /var/lib/jenkins/`
  (this needs SSH access from that server to the backup server), then
  `systemctl start jenkins`.
- **The Kubernetes cluster itself** (only if **all** managers are broken):
  snapshots are in `/var/lib/rancher/rke2/server/db/snapshots/` on each
  manager and in `/backup/hosts/`.
  1. On every manager: `systemctl stop rke2-server`.
  2. On cp01: `rke2 server --cluster-reset --cluster-reset-restore-path=<snapshot file>`,
     then `systemctl start rke2-server`.
  3. On cp02 and cp03: `rm -rf /var/lib/rancher/rke2/server/db`, then
     `systemctl start rke2-server`.

  Odoo's data isn't in these snapshots. It's in PostgreSQL and the
  attachments folder.
