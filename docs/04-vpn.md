# Step 4: VPN, your private tunnel

[⬅ Step 3](03-prepare-servers.md) · Next: [Step 5: Load balancer ➡](05-load-balancer.md)

**What you'll do:**
1. Install **WireGuard** on `uat-vpn-01` and connect your laptop to it.
2. Create a small private **certificate authority (CA)**, used for HTTPS
   on the private tools.

**Why:** the admin tools (Rancher, Jenkins, Harbor, Grafana) are not on
the internet. With the VPN switched on, your browser can open them, e.g.
`http://jenkins.uat.internal:8080`.

---

## 4.1 Install WireGuard (on uat-vpn-01)

```bash
ssh uat-vpn-01
```

```bash
apt-get install -y wireguard wireguard-tools iptables
```

Let the server pass traffic between the VPN and the private network:

```bash
echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/90-wireguard.conf && sysctl --system >/dev/null
```

## 4.2 Create the keys (on uat-vpn-01)

Every WireGuard device has a key pair. Create one for the server and one
for you (`admin1`):

```bash
cd /etc/wireguard && umask 077
```

```bash
wg genkey | tee server.key | wg pubkey > server.pub
```

```bash
wg genkey | tee admin1.key | wg pubkey > admin1.pub
```

## 4.3 Server settings (on uat-vpn-01)

Find the name of the private network card. It's usually `eth1`:

```bash
ip -o -4 addr show | grep 10.110. | awk '{print $2}'
```

Put that name here (normally you don't need to change anything):

```bash
NIC=eth1
```

This copies the template and fills in the keys and the network card for
you:

```bash
sed -e "s|<SERVER_PRIVATE_KEY>|$(cat server.key)|" \
    -e "s|<ADMIN1_PUBLIC_KEY>|$(cat admin1.pub)|" \
    -e "s|-o eth1|-o $NIC|g" \
    /opt/odoo-uat/config/vpn/wg0.conf > /etc/wireguard/wg0.conf
```

Start it, and make it start after every reboot:

```bash
systemctl enable --now wg-quick@wg0
```

```bash
wg show
```

`wg show` lists `interface: wg0` and one `peer`.

## 4.4 Your laptop's VPN file (on uat-vpn-01)

Replace `<VPN_RESERVED_IP>` in this command, then run it:

```bash
sed -e "s|<ADMIN1_PRIVATE_KEY>|$(cat admin1.key)|" \
    -e "s|<SERVER_PUBLIC_KEY>|$(cat server.pub)|" \
    -e "s|<VPN_RESERVED_IP>|<VPN_RESERVED_IP>|" \
    /opt/odoo-uat/config/vpn/client.conf > /root/admin1.conf
```

Leave the server (`exit`) and copy the file to your laptop:

```bash
scp uat-vpn-01:/root/admin1.conf .
```

Open the **WireGuard app** → **Import tunnel(s) from file** → choose
`admin1.conf` → **Activate**.

Then remove the copy from the server. The private key belongs only to
you:

```bash
ssh uat-vpn-01 'rm /root/admin1.conf /etc/wireguard/admin1.key'
```

> **More administrators?** Repeat 4.2 (with `admin2`), add a second
> `[Peer]` block to `/etc/wireguard/wg0.conf` with `AllowedIPs = 10.8.0.11/32`,
> run `systemctl restart wg-quick@wg0`, and make their file with
> `Address = 10.8.0.11/32`.

## 4.5 Private names for your laptop (on uat-vpn-01)

**dnsmasq** answers your laptop's questions like "what is
`jenkins.uat.internal`?" while the VPN is on.

```bash
mkdir -p /etc/dnsmasq.d && cp /opt/odoo-uat/config/vpn/dnsmasq-wireguard.conf /etc/dnsmasq.d/wireguard.conf
```

```bash
apt-get install -y dnsmasq
```

```bash
systemctl enable dnsmasq && systemctl restart dnsmasq
```

## 4.6 Your private certificate authority (on uat-vpn-01)

A certificate authority (CA) is what makes the browser show a padlock. The
private tools (Harbor) use certificates from our own small CA. This
creates the CA and a certificate for Harbor:

```bash
mkdir -p /root/pki && cd /root/pki && umask 077
```

```bash
openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
  -keyout uat-ca.key -out uat-ca.crt -subj "/CN=UAT Internal CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
```

```bash
openssl req -newkey rsa:2048 -nodes -keyout harbor.key -out harbor.csr -subj "/CN=harbor.uat.internal"
printf 'subjectAltName=DNS:harbor.uat.internal\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > harbor.ext
openssl x509 -req -in harbor.csr -CA uat-ca.crt -CAkey uat-ca.key -CAcreateserial -days 825 -sha256 -extfile harbor.ext -out harbor.crt
```

```bash
openssl verify -CAfile uat-ca.crt harbor.crt
```

It prints `harbor.crt: OK`. Type `exit` to go back to your laptop.

Now make **every server trust the CA** (laptop):

```bash
scp uat-vpn-01:/root/pki/uat-ca.crt .
```

```bash
for h in $(cat config/common/server-list); do
  scp uat-ca.crt "$h":/usr/local/share/ca-certificates/uat-ca.crt && ssh "$h" update-ca-certificates
done
```

Also trust it on **your laptop**, so the browser shows a padlock for
Harbor: double-click `uat-ca.crt` and add it to *Trusted Root
Certification Authorities* (Windows) or *System keychain → Always trust*
(macOS).

> 🔐 Save `uat-ca.key` and `harbor.key` from `/root/pki` in your password
> manager (e.g. `ssh uat-vpn-01 cat /root/pki/uat-ca.key`). Whoever has
> `uat-ca.key` can create certificates your servers trust.

---

## ✅ Check

With the VPN **on** in the WireGuard app:

```bash
ping -c 2 10.110.0.9
```

```bash
ping -c 2 db.uat.internal
```

Both get replies. If the second says "unknown host" but the first works,
dnsmasq isn't answering. Run `ssh uat-vpn-01 systemctl status dnsmasq`.

**If something goes wrong**

- *The WireGuard app shows "handshake" never happening*: firewall 2 must
  allow UDP 51820. Check that `Endpoint` in `admin1.conf` is the VPN
  reserved IP.
- *Handshake OK but no ping*: check the network card name (4.3). Fix it in
  `/etc/wireguard/wg0.conf`, then run `systemctl restart wg-quick@wg0`.

Next: [Step 5: Load balancer ➡](05-load-balancer.md)
