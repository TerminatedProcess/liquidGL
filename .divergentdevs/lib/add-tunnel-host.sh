#!/bin/bash
# add-tunnel-host.sh <hostname> [local-target]
# Add a Cloudflare Tunnel ingress hostname on the VPS (before the 404 catch-all),
# create its DNS route, and restart cloudflared. Idempotent. Default target is
# Coolify's Traefik on :80. Access wildcard *.divergentdevs.com already gates it.
set -euo pipefail
HOST="${1:?usage: add-tunnel-host.sh <hostname> [local-target]}"
TARGET="${2:-http://localhost:80}"
KEY="${DD_SSH_KEY:-$HOME/.ssh/divergentdevs_hetzner}"
VPS="${DD_VPS:-debian@15.204.218.117}"

read -r -d '' PY <<'PYEOF' || true
import sys
cfg, host, target = sys.argv[1], sys.argv[2], sys.argv[3]
data = open(cfg).read()
if f"hostname: {host}" in data:
    print("ingress already present"); sys.exit(0)
out, done = [], False
for l in data.splitlines():
    if not done and 'service: http_status:404' in l:
        ind = l[:len(l) - len(l.lstrip())]
        out += [f"{ind}- hostname: {host}", f"{ind}  service: {target}"]
        done = True
    out.append(l)
open(cfg, 'w').write("\n".join(out) + "\n")
print("added ingress" if done else "WARN: no http_status:404 catch-all found; config unchanged")
PYEOF

B64="$(printf '%s' "$PY" | base64 -w0)"
ssh -i "$KEY" "$VPS" "
  set -e
  echo '$B64' | base64 -d > /tmp/_ddingress.py
  sudo python3 /tmp/_ddingress.py /etc/cloudflared/config.yml '$HOST' '$TARGET'
  rm -f /tmp/_ddingress.py
  cloudflared tunnel route dns divergentdevs '$HOST' 2>&1 | tail -1 || true
  sudo systemctl restart cloudflared
  echo 'cloudflared restarted'
"
