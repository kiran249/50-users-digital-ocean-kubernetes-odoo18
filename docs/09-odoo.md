# Step 9: Odoo on Kubernetes

[⬅ Step 8](08-kubernetes.md) · Next: [Step 10: Jenkins ➡](10-jenkins.md)

**What you'll do:** start Odoo in the cluster: 2 copies (one on each
worker), a shared folder for attachments, and a public HTTPS address.

**Why:** this is the actual app your 50 users will open.

> 💡 Every command in this step runs on **uat-k8s-cp01**, in the folder
> `/opt/odoo-uat`:
>
> ```bash
> ssh uat-k8s-cp01
> ```
>
> ```bash
> cd /opt/odoo-uat
> ```

---

## 9.1 Put your own names in the files

The Kubernetes files in `k8s/` use `uat.example.com` as a stand-in for
your domain. Replace it with yours. Write the part after `odoo.`, for
example `uat.mycompany.com`:

```bash
MYDOMAIN='uat.mycompany.com'
grep -rl 'uat.example.com' k8s config/monitoring | xargs sed -i "s/uat\.example\.com/$MYDOMAIN/g"
```

Your e-mail address. Let's Encrypt sends certificate warnings there:

```bash
sed -i 's/admin@example.com/you@mycompany.com/' k8s/cluster-issuers.yaml
```

The database server's private IP. This fills it in for you:

```bash
sed -i "s/\"10.110.0.9\"/\"$(getent hosts db.uat.internal | awk '{print $1}')\"/" k8s/postgres-external.yaml
```

Check that nothing is left over. It prints `all replaced`:

```bash
grep -rn 'example.com' k8s || echo "all replaced"
```

## 9.2 The basics: a namespace, the database link, certificates

- **namespace** `odoo18`: a folder in the cluster for all our apps.
- **postgres-external**: lets apps in the cluster reach the database
  server by the short name `postgres`.
- **sso-config**: public addresses, used by Odoo and the optional extras.
- **cluster-issuers**: tells cert-manager to get free HTTPS certificates
  from Let's Encrypt.

```bash
kubectl apply -f k8s/namespace.yaml
```

```bash
kubectl apply -f k8s/postgres-external.yaml -f k8s/sso-config.yaml -f k8s/cluster-issuers.yaml
```

Check that the cluster can reach the database. It prints
`postgres:5432 - accepting connections`:

```bash
kubectl -n odoo18 run pgcheck --rm -it --restart=Never --image=postgres:16 -- pg_isready -h postgres -p 5432
```

> **No public DNS for the UAT?** Let's Encrypt can only issue
> certificates for names it can reach from the internet. If yours can't
> be reached, use your own private CA from step 4.6 instead. Copy
> `uat-ca.crt` and `uat-ca.key` from `uat-vpn-01:/root/pki` to cp01, run
> `kubectl -n cert-manager create secret tls uat-ca --cert=uat-ca.crt --key=uat-ca.key`,
> delete the key file, and change `letsencrypt-prod` to `uat-ca` in the
> `k8s/*.yaml` files. Browsers then trust the site only after importing
> `uat-ca.crt`.

## 9.3 Odoo's secrets

Passwords are stored in the cluster as **Secrets**, never in git.

The database login. Replace `<PG_ODOO_PASSWORD>`:

```bash
kubectl -n odoo18 create secret generic odoo-db-secret --from-literal=POSTGRES_USER=odoo --from-literal=POSTGRES_PASSWORD='<PG_ODOO_PASSWORD>'
```

Odoo's settings file (`k8s/odoo.conf`: 5 workers per copy, memory
limits, one database called `odoo-uat`). It contains the *master
password*, which protects Odoo's database tools. Replace
`<ODOO_MASTER_PASSWORD>` in the first line:

```bash
MASTERPW='<ODOO_MASTER_PASSWORD>'
sed "s|<ODOO_MASTER_PASSWORD>|$MASTERPW|" k8s/odoo.conf > /root/odoo.conf
kubectl -n odoo18 create secret generic odoo-config --from-file=odoo.conf=/root/odoo.conf
rm /root/odoo.conf
```

## 9.4 Start Odoo

`k8s/odoo.yaml` describes everything Odoo needs:

- a **50 GB shared folder** (`odoo-pvc`) for attachments, used by both
  copies,
- the **Deployment**: 2 copies, one per worker, updated one at a time so
  there's no downtime,
- the **Service** and **Ingress**: send `https://odoo.uat...` to Odoo.

```bash
kubectl apply -f k8s/odoo.yaml
```

Wait until it's ready. The first time takes a few minutes, because the
image is downloaded:

```bash
kubectl -n odoo18 rollout status deployment/odoo --timeout=10m
```

It ends with `successfully rolled out`.

---

## ✅ Check

```bash
kubectl -n odoo18 get pods -o wide
```

Two `odoo-...` pods are `Running`, one on `uat-k8s-wk01` and one on
`uat-k8s-wk02`.

```bash
kubectl -n odoo18 get certificate
```

`odoo-tls` shows `READY True` (allow 1 to 2 minutes).

In your browser, open `https://odoo.uat.mycompany.com/web/health`. It
shows `{"status": "pass"}` with a valid padlock.

> Opening `https://odoo.uat.mycompany.com` itself shows a **database
> error** for now. That's expected: the database `odoo-uat` is created by
> Jenkins in the next step.

**If something goes wrong**

- *A pod is `Pending`*: run `kubectl -n odoo18 describe pod <pod name>`
  and read the *Events* at the bottom. Often Longhorn isn't ready yet;
  wait a few minutes.
- *A pod shows `CrashLoopBackOff`*: run
  `kubectl -n odoo18 logs deploy/odoo`. A `password authentication failed`
  line means the password in `odoo-db-secret` is wrong. Delete it
  (`kubectl -n odoo18 delete secret odoo-db-secret`), create it again
  (9.3), then run `kubectl -n odoo18 rollout restart deployment/odoo`.
- *The certificate stays `READY False`*: the DNS record for `odoo.uat...`
  must point at the load balancer's reserved IP (step 2.8). Details:
  `kubectl -n odoo18 describe certificate odoo-tls`.

> ⚠️ **Later on:** don't run `kubectl apply -f k8s/odoo.yaml` again
> without care. It switches Odoo back to the plain `odoo:18.0` image,
> without your custom modules. Use this instead, which keeps the current
> image:
>
> ```bash
> img=$(kubectl -n odoo18 get deploy odoo -o jsonpath='{.spec.template.spec.containers[0].image}')
> kubectl apply -f k8s/odoo.yaml && kubectl -n odoo18 set image deployment/odoo odoo="$img"
> ```

Next: [Step 10: Jenkins ➡](10-jenkins.md)
