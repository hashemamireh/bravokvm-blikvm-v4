# Securing a bravoKVM

bravoKVM ships with PiKVM's defaults so that PiKVM's documentation applies.
Those defaults are for getting started on a trusted network. Do the first
step on every device; the rest depends on how exposed it is.

Every change below writes to the system, so run `rw` first and `ro` after,
as root over SSH or in the web terminal (`su -`). The root filesystem is
read-only the rest of the time.

## 1. Change the default passwords

| Account | Default | Change with |
|---|---|---|
| Linux `root` (SSH, serial console) | `root` | `passwd root` |
| Web UI `admin` (also VNC and the API) | `admin` | `kvmd-htpasswd set admin` |
| IPMI `admin` (only if you enable `kvmd-ipmi`) | `admin` | edit `/etc/kvmd/ipmipasswd`, then `systemctl restart kvmd-ipmi` |

```bash
rw
```

```bash
passwd root
```

```bash
kvmd-htpasswd set admin
```

```bash
ro
```

The front display shows a red bar until both the `root` and the web UI
password are changed. It does not check IPMI's.

## 2. Two-factor login for the web UI

kvmd supports time-based one-time codes (TOTP), as in any authenticator app.
With it on, the web UI asks for your password followed directly by the
6-digit code.

```bash
rw
```

```bash
kvmd-totp init
```

```bash
ro
```

`kvmd-totp init` prints a QR code: scan it with your authenticator app, then
log in again to check it works. `kvmd-totp show` shows the code's secret
again; `kvmd-totp del` turns two-factor login off. The secret is in
`/etc/kvmd/totp.secret`. See PiKVM's [authentication
docs](https://docs.pikvm.org/auth/) for details.

The board's clock must be right for codes to match. It sets itself from the
network shortly after boot; there is no battery in the clock holder by
default, so check `timedatectl` if codes are rejected right after power-on.

## 3. SSH: keys instead of passwords

Put your public key on the device, check you can log in with it, then turn
password login off:

```bash
rw
```

```bash
mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys
```

Paste the key, press Enter, then Ctrl-D. From your own computer, check that
`ssh root@<address>` now logs in without a password. Then:

```bash
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' > /etc/ssh/sshd_config.d/20-keys-only.conf
```

```bash
systemctl restart sshd
```

```bash
ro
```

The serial console still accepts the root password, as a way back in.

## 4. Your own TLS certificate

On first boot each device makes its own self-signed certificate, so browsers
warn about it. To use a certificate your browsers trust (from your own
certificate authority, or a public one), replace the web server's pair and
restart it:

```bash
rw
```

```bash
cp your.crt /etc/kvmd/nginx/ssl/server.crt && cp your.key /etc/kvmd/nginx/ssl/server.key
```

```bash
chown root:kvmd-nginx /etc/kvmd/nginx/ssl/server.* && chmod 444 /etc/kvmd/nginx/ssl/server.crt && chmod 440 /etc/kvmd/nginx/ssl/server.key
```

```bash
systemctl restart kvmd-nginx
```

```bash
ro
```

The certificate must name the address you use: the device's DNS name or IP
address. VNC has its own pair in `/etc/kvmd/vnc/ssl/`. For Let's Encrypt
certificates, PiKVM's `kvmd-certbot` works as described in PiKVM's
[Let's Encrypt docs](https://docs.pikvm.org/letsencrypt/).

## 5. Reduce what is reachable

- **Web terminal.** The web UI includes a shell (`kvmd-webterm`), on by
  default as on PiKVM. It needs the web login, and gives an unprivileged
  shell (`su -` for root). To turn it off: `rw`, `systemctl disable --now kvmd-webterm`, `ro`.
- **Firewall.** Only kvmd's ports are open: SSH, HTTP/HTTPS, VNC (5900), IPMI
  (623/udp), WebRTC media (UDP 20000–40000), mDNS and DHCPv6. A service only
  answers if it is enabled (VNC and IPMI are off by default). To add rules,
  put a file in `/etc/nftables.d/` (see the README there).
- **WebRTC and STUN.** For WebRTC video, `kvmd-janus` asks a public STUN
  server (`stun.l.google.com`, PiKVM's default) for the device's public
  address when it starts. On a local network or a VPN that is not needed. To
  stop it, run Janus with its static config instead: `rw`,
  `systemctl disable --now kvmd-janus`, `systemctl enable --now kvmd-janus-static`,
  `ro`. To use another STUN server, set `janus: stun: host:` in
  `/etc/kvmd/override.yaml`.
- **Never expose the web UI or SSH directly to the internet.** A KVM is full
  control of the computer it is plugged into. For remote access, use a VPN
  (Tailscale, WireGuard): the firewall already accepts traffic on the
  `tailscale0` interface.

## What is already done for you

- Release images boot the kernel with `lockdown=integrity` (no unsigned
  modules, no writes to kernel memory) and without debugfs.
- No two devices share keys: SSH host keys, TLS certificates and the machine
  ID are created on each device's first boot, and `pacman`'s own private key
  when an update first needs it.
- The root filesystem is read-only in normal use.
- Bluetooth is off, and so are LLMNR and multicast DNS in the resolver;
  `ENABLE_AVAHI=1` in `pikvm.txt` turns on mDNS announcements if you want
  them.
- Updates are signed. `pacman` installs only packages and databases signed by
  bravoKVM's key (fingerprint `294B 2228 3CAC 56F1 666F 809B 8719 2822 4C84
  85AA`) or, for PiKVM's packages, by PiKVM's. The key comes as the package
  `bravokvm-keyring`, so changes to it (a new expiry date, a new signing
  subkey) arrive with ordinary updates.

## If updates fail with a key error

A device that was not updated for a long time can miss a change to the
signing key: `pacman -Syu` then reports an expired or unknown key for
`bravokvm`. Replace the key by hand from the project's repository, checking
the fingerprint above:

```sh
rw
curl -fsSLO https://raw.githubusercontent.com/hashemamireh/bravokvm-blikvm-v4/main/keys/bravokvm-packages.asc
gpg --show-keys bravokvm-packages.asc   # must show the fingerprint above
pacman-key --init   # creates this device's own key, if it has none yet
pacman-key --add bravokvm-packages.asc
pacman-key --lsign-key 294B22283CAC56F1666F809B871928224C8485AA
pacman -Syu
reboot
```

The update installs the current `bravokvm-keyring`, which keeps the key
current from then on.

To report a security problem, see `SECURITY.md`.
