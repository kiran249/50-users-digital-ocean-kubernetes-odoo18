# Step 14: Final check

[⬅ Step 13](13-backups.md) · [Back to the start](../README.md)

Go through this list once. Tick each line. When all are ticked, your UAT
is ready for its 50 users. 🎉

## Safety

- [ ] **Only the VPN and load balancer can be reached from the internet.**
      Without the VPN, `ssh root@<public IP of uat-pgsql-01>` must hang
      and never connect (press `Ctrl+C`).
- [ ] **SSH to the VPN server works only from your IP** (firewall
      `uat-vpn-public`, step 2.7).
- [ ] **No default passwords left:** Odoo `admin` changed (step 10.6),
      Rancher admin changed (step 11.2).
- [ ] **`my-passwords.txt` is in your password manager**, together with
      `uat-ca.key` and `harbor.key` from step 4.6.

## The cluster (on uat-k8s-cp01)

- [ ] 5 nodes `Ready`:

```bash
kubectl get nodes
```

- [ ] Odoo runs on **both** workers:

```bash
kubectl -n odoo18 get pods -o wide -l app=odoo
```

- [ ] The certificates are valid (`READY True`):

```bash
kubectl -n odoo18 get certificate
```

- [ ] The shared folder (Longhorn volume) is `healthy`:

```bash
kubectl -n longhorn-system get volumes.longhorn.io
```

## Odoo

- [ ] `https://odoo.uat.mycompany.com` opens with a padlock, and you can
      log in.
- [ ] **Live updates work:** open *Discuss* in two browsers (e.g. one
      private window) as two users. A message sent in one appears in the
      other without reloading.
- [ ] **Odoo sees real visitor addresses:**

```bash
kubectl -n odoo18 logs deploy/odoo --tail=20
```

The lines show your public IP, not a `10.x` address.

## Database (on uat-pgsql-01)

- [ ] Tuned for this server:

```bash
sudo -u postgres psql -c "SHOW shared_buffers"
```

It shows `4GB`.

## Monitoring and backups

- [ ] Prometheus targets are all **UP** (step 12).
- [ ] The Grafana dashboard is filled in, and no alarm is firing.
- [ ] Today's backup exists, on uat-backup-01:

```bash
ls /backup/postgres/daily/
```

## Pipeline

- [ ] A Jenkins run with `ACTION` = `UPGRADE`, `MODULES` = `just_todo`
      ends green.

## Does it survive a broken server? (optional, 5 minutes)

1. In DigitalOcean, **power off** `uat-k8s-wk01` (*Droplet → Power →
   Turn off*).
2. Keep using Odoo. It may pause for up to a minute while the copy on
   wk02 takes over, then it keeps working.
3. Power wk01 on again. After a few minutes, both Odoo copies run again.

---

**You're done!** For everyday work, see:

- [Deploy new or changed modules](how-to/deploy-modules.md)
- [Undo a deployment](how-to/rollback.md)
- [Restore from backup](how-to/restore-from-backup.md)
- [Troubleshooting](how-to/troubleshooting.md)
- Extras: [Metabase](optional/metabase.md) ·
  [Keycloak](optional/keycloak.md) · [WSO2](optional/wso2.md)
