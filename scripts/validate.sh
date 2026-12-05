#!/usr/bin/env bash
# Run this from an engineer's laptop (macOS or Linux) that is logged in to the
# tailnet as a member of group:engineering.
#
# It checks the things I'd want a customer to see in a POC:
#   1. the router is on the tailnet and how we're reaching it (direct or DERP)
#   2. the private service answers over the tailnet
#   3. the things that should be blocked are blocked
#   4. nothing is listening on the router's public IP
#
# Everything is written to evidence/<timestamp>/validate.log so it can be
# committed as proof.
#
# Usage:  make validate        (reads values from terraform output)
#    or:  ROUTER_PUBLIC_IP=x.x.x.x APP_IP=10.20.2.10 ./scripts/validate.sh

set -uo pipefail

ROUTER="${ROUTER:-aws-subnet-router}"
APP_IP="${APP_IP:-10.20.2.10}"
APP_PORT="${APP_PORT:-8080}"
ADMIN_PORT="${ADMIN_PORT:-9100}"
ROUTER_PUBLIC_IP="${ROUTER_PUBLIC_IP:-}"
SKIP_SSH="${SKIP_SSH:-0}"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_DIR="$(cd "$(dirname "$0")/.." && pwd)/evidence/${STAMP}"
mkdir -p "$OUT_DIR"
LOG="$OUT_DIR/validate.log"
exec > >(tee "$LOG") 2>&1

pass=0
fail=0
ok()   { echo "  PASS  $*"; pass=$((pass + 1)); }
bad()  { echo "  FAIL  $*"; fail=$((fail + 1)); }
step() { echo; echo "== $* =="; }

# nc flags differ between macOS and Linux
tcp_open() {
  local host="$1" port="$2"
  if [[ "$(uname)" == "Darwin" ]]; then
    nc -z -G 5 -w 5 "$host" "$port" >/dev/null 2>&1
  else
    nc -z -w 5 "$host" "$port" >/dev/null 2>&1
  fi
}

echo "validation run $STAMP"
echo "from: $(hostname) ($(uname -s))"

step "0. preflight"
for bin in tailscale curl nc; do
  if command -v "$bin" >/dev/null 2>&1; then ok "$bin is installed"; else bad "$bin is missing"; fi
done
if tailscale status >/dev/null 2>&1; then
  ok "this machine is connected to the tailnet"
else
  bad "tailscale isn't up on this machine. Run 'tailscale up' (add --accept-routes on Linux) and try again."
  exit 1
fi

step "1. router is on the tailnet"
tailscale status | tee "$OUT_DIR/tailscale-status.txt"
if grep -q "$ROUTER" "$OUT_DIR/tailscale-status.txt"; then
  ok "$ROUTER shows up in tailscale status"
else
  bad "$ROUTER not found in tailscale status"
fi

step "2. how are we reaching it? (direct vs DERP relay)"
tailscale ping -c 5 "$ROUTER" | tee "$OUT_DIR/tailscale-ping.txt"
if grep -q "via DERP" "$OUT_DIR/tailscale-ping.txt" && ! grep -q "via [0-9]" "$OUT_DIR/tailscale-ping.txt"; then
  echo "  NOTE  relayed through DERP only. Still encrypted end to end, just not peer to peer."
  echo "        Usually means the network this laptop is on blocks outbound UDP."
fi
if grep -q "pong" "$OUT_DIR/tailscale-ping.txt"; then ok "router answers tailscale ping"; else bad "no pong from router"; fi

tailscale netcheck > "$OUT_DIR/netcheck.txt" 2>&1 && ok "netcheck saved (netcheck.txt)"

step "3. private service answers over the tailnet"
health="$(curl -s --max-time 10 "http://${APP_IP}:${APP_PORT}/health" || true)"
echo "  GET http://${APP_IP}:${APP_PORT}/health -> '${health}'"
if [[ "$health" == "ok" ]]; then
  ok "internal-api health check over the subnet route"
else
  bad "internal-api not reachable. On Linux, did you run 'tailscale up --accept-routes'?"
fi
curl -s -i --max-time 10 "http://${APP_IP}:${APP_PORT}/" > "$OUT_DIR/app-response.txt" 2>&1 || true
head -n 1 "$OUT_DIR/app-response.txt"

step "4. things that should be blocked"
# Admin port: the AWS security group ALLOWS this from the router. Nobody has a
# grant for it. So if this is blocked, the tailnet policy is what blocked it.
if tcp_open "$APP_IP" "$ADMIN_PORT"; then
  bad "admin port $APP_IP:$ADMIN_PORT is reachable, policy should block it"
else
  ok "admin port $APP_IP:$ADMIN_PORT blocked by tailnet policy (AWS SG would allow it)"
fi
# Port 22 on the app server: the policy only grants tcp:${APP_PORT} to that host.
if tcp_open "$APP_IP" 22; then
  bad "port 22 on $APP_IP is reachable, the policy should block it"
else
  ok "port 22 on $APP_IP is blocked (policy only allows tcp:$APP_PORT)"
fi
# Another address in the same subnet: grant is for one /32, not the /24.
other_ip="${APP_IP%.*}.11"
if tcp_open "$other_ip" "$APP_PORT"; then
  bad "$other_ip:$APP_PORT is reachable, grant should be scoped to $APP_IP only"
else
  ok "$other_ip:$APP_PORT is blocked (grant is scoped to one host)"
fi

step "5. nothing exposed on the public internet"
if [[ -z "$ROUTER_PUBLIC_IP" ]]; then
  echo "  SKIP  ROUTER_PUBLIC_IP not set"
else
  for port in 22 80 443 "$APP_PORT"; do
    if tcp_open "$ROUTER_PUBLIC_IP" "$port"; then
      bad "tcp/$port open on public IP $ROUTER_PUBLIC_IP"
    else
      ok "tcp/$port closed on public IP $ROUTER_PUBLIC_IP"
    fi
  done
fi

step "6. Tailscale SSH to the router (no key pair, no public port 22)"
if [[ "$SKIP_SSH" == "1" ]]; then
  echo "  SKIP  SKIP_SSH=1"
else
  echo "  First run in a 12h window opens a browser to re-confirm identity (policy uses 'check' mode)."
  if tailscale ssh "ec2-user@${ROUTER}" \
      'echo "logged in as $(whoami) on $(hostname)"; /usr/sbin/ip -4 addr show tailscale0 | grep inet; /usr/sbin/sysctl net.ipv4.ip_forward' \
      | tee "$OUT_DIR/ssh-session.txt"; then
    ok "Tailscale SSH as ec2-user works"
  else
    bad "Tailscale SSH as ec2-user failed"
  fi
  # root is not in the ssh rule's users list, so this should be refused
  if tailscale ssh "root@${ROUTER}" true >/dev/null 2>&1; then
    bad "SSH as root was allowed, policy should deny it"
  else
    ok "SSH as root refused"
  fi
fi

echo
echo "== result: $pass passed, $fail failed =="
echo "log saved to evidence/${STAMP}/"
[[ "$fail" -eq 0 ]]
