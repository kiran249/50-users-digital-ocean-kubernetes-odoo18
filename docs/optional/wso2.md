# Optional: WSO2 API Manager

[Back to the start](../../README.md)

**What it is:** a gateway for publishing APIs to partners: it handles API
keys, limits and a developer portal. Skip it unless you need that.

It needs 2 to 3 GB of memory on a worker. It runs at
`https://apim.uat.mycompany.com` (portals) and `https://api.uat.mycompany.com`
(the gateway).

**Before you start:** steps 1 to 10 are done, and the DNS records
`apim.uat` and `api.uat` exist (step 2.8). Its database login and
databases were already created in step 6.

---

## 1. Secret and start (on uat-k8s-cp01)

```bash
ssh uat-k8s-cp01
```

```bash
cd /opt/odoo-uat
```

Replace the two `<...>` values with the ones from `my-passwords.txt`:

```bash
kubectl -n odoo18 create secret generic wso2-secret --from-literal=WSO2_DB_PASSWORD='<PG_WSO2_PASSWORD>' --from-literal=WSO2_ADMIN_PASSWORD='<WSO2_ADMIN_PASSWORD>'
```

```bash
kubectl apply -f k8s/wso2-apim.yaml
```

The first start prepares its database and takes up to 15 minutes:

```bash
kubectl -n odoo18 rollout status deployment/wso2-apim --timeout=30m
```

## 2. The web pages

Log in as `admin` with `<WSO2_ADMIN_PASSWORD>`:

| Address | For |
|---------|-----|
| `https://apim.uat.mycompany.com/publisher` | create and publish APIs |
| `https://apim.uat.mycompany.com/devportal` | developers subscribe and get keys |
| `https://apim.uat.mycompany.com/admin` | settings |
| `https://apim.uat.mycompany.com/carbon` | users and roles |
| `https://api.uat.mycompany.com` | the gateway that apps call |

The admin password from the secret is used only the first time. Change
it later in the Carbon page.

## 3. Use Keycloak for API keys (optional, needs Keycloak)

1. Open `https://apim.uat.mycompany.com/admin` → **Key Managers → Add New
   Key Manager**. Type **Keycloak**, name `Keycloak`.
2. **Well-known URL:**
   `https://sso.uat.mycompany.com/realms/odoo/.well-known/openid-configuration`,
   then **Import**.
3. **Connector configurations:** client ID `wso2-apim`, client secret
   `<WSO2_CLIENT_SECRET>`. **Add**.

In the developer portal, an application's *Production Keys* tab now
offers Keycloak.

> **Monitoring:** if you removed this extra's website check in step 12.1,
> put its two lines back in `/srv/monitoring/prometheus/prometheus.yml` on
> uat-monitor-01 (copy them from `/opt/odoo-uat/config/monitoring/prometheus/prometheus.yml`
> and put your domain in), then
> run `curl -X POST http://localhost:9090/-/reload` there.

## ✅ Check

```bash
kubectl -n odoo18 get pods -l app=wso2-apim
```

One pod `Running` and `1/1` ready. The publisher page opens with a padlock.

**If something goes wrong:** `kubectl -n odoo18 logs deploy/wso2-apim --tail=100`.
A pod that restarts with `OOMKilled` needs more memory than the worker has
free.
