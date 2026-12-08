# Troubleshooting

[Back to the start](../../README.md)

Start at the top of the path a visitor takes, and work inwards:

```
browser → DNS → load balancer (HAProxy) → Traefik → Odoo pod → PostgreSQL
```

Commands with `kubectl` run on **uat-k8s-cp01**.

## The website doesn't open

1. **DNS:** on your laptop, `nslookup odoo.uat.mycompany.com` must show
   the load balancer's reserved IP.
2. **Load balancer:** open `http://uat-lb-01.uat.internal:8404/stats`
   (VPN on). The `traefik_https` lines must be green. If they're red, check
   the next point.
3. **Traefik:** `kubectl -n traefik get pods` shows one `Running` pod per
   worker.
4. **Odoo:** `kubectl -n odoo18 get pods`. See below.

## A certificate isn't issued (no padlock)

```bash
kubectl -n odoo18 describe certificate odoo-tls
```

```bash
kubectl -n odoo18 get challenges
```

The DNS record must point at the load balancer, and port 80 must be open
in the `uat-lb-public` firewall. Let's Encrypt checks over port 80.

## An Odoo pod doesn't start

```bash
kubectl -n odoo18 describe pod -l app=odoo
```

Read the *Events* at the bottom. Then:

```bash
kubectl -n odoo18 logs deploy/odoo --tail=100
```

| You see | Meaning |
|---------|---------|
| `ImagePullBackOff` | the node can't download from Harbor. Check `/etc/rancher/rke2/registries.yaml` on that node (step 8.5). |
| `Pending`, mentions a volume | Longhorn isn't ready: `kubectl -n longhorn-system get pods`. On workers, step 8.1. |
| `password authentication failed` | wrong password in `odoo-db-secret` (step 9.3) |
| `could not connect to server` | `kubectl -n odoo18 get endpointslice` must show the database's private IP; is PostgreSQL running (`systemctl status postgresql` on uat-pgsql-01)? |

## A server shows `NotReady`

On that server:

```bash
journalctl -u rke2-server -n 100
```

(`rke2-agent` instead of `rke2-server` on a worker.)

## Jenkins errors

| Error | Fix |
|-------|-----|
| `docker login` fails, `x509` | the CA in `/etc/docker/certs.d/harbor.uat.internal/ca.crt` on uat-jenkins-01 (step 10.1) |
| `unauthorized` on push | `harbor-credentials` password; `ci` is a Maintainer of the `odoo` project |
| `pg_dump` fails | on uat-jenkins-01: `psql -h db.uat.internal -U odoo -d postgres` must work |
| `Unable to connect to the server` | the `kubeconfig-odoo` credential must contain `k8s-api.uat.internal` |

## Users are logged out after a deployment

Their sessions are stored in the shared attachments folder. Check that
both Odoo pods have `odoo-pvc` attached:

```bash
kubectl -n odoo18 describe pod -l app=odoo | grep -A2 Volumes
```

---

## Good to know

- **Updates:** Ubuntu installs security updates by itself. Restart one
  server at a time. For a Kubernetes server, first move its work away with
  `kubectl drain <node> --ignore-daemonsets --delete-emptydir-data`, and
  afterwards `kubectl uncordon <node>`.
- **Upgrading Kubernetes:** run the install command from step 8 with a
  newer `INSTALL_RKE2_VERSION`, one manager at a time, then the workers.
  Check the Rancher support matrix first.
- **More users:** raise `workers` in `k8s/odoo.conf` (about 1 per 6
  users at the same time) and/or add worker servers. Keep PostgreSQL's
  `max_connections` above `pods × (workers + 2) × db_maxconn`.
- **The database server is a single point of failure.** If it is lost,
  Odoo is down until you rebuild it from the backups. For production, add
  a second, standby database server.
- **Where the passwords are:** never in git. Only in your password
  manager, the Kubernetes Secrets, files under `/etc` on the servers, and
  Jenkins' credentials.
