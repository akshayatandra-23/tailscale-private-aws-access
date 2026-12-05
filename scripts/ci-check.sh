#!/usr/bin/env bash
# Runs inside GitHub Actions after the runner has joined the tailnet as an
# ephemeral tag:ci node. Proves two things:
#   - CI can reach the private API (what it needs for smoke tests / deploy checks)
#   - CI can NOT reach anything else, e.g. SSH on the subnet router
set -uo pipefail

APP_IP="${APP_IP:?set APP_IP (repo variable APP_PRIVATE_IP)}"
APP_PORT="${APP_PORT:-8080}"
ADMIN_PORT="${ADMIN_PORT:-9100}"
ROUTER="${ROUTER:-aws-subnet-router}"

echo "== tailnet view from the runner =="
tailscale status

# The subnet route can take a few seconds to show up on a brand new node.
echo
echo "== waiting for ${APP_IP}:${APP_PORT} =="
for i in $(seq 1 12); do
  if [[ "$(curl -s --max-time 5 "http://${APP_IP}:${APP_PORT}/health")" == "ok" ]]; then
    echo "PASS  internal-api reachable from CI (attempt $i)"
    reached=1
    break
  fi
  sleep 5
done
if [[ "${reached:-0}" != "1" ]]; then
  echo "FAIL  internal-api not reachable from CI after 60s"
  exit 1
fi

echo
echo "== CI should not be able to SSH to the router =="
router_ip="$(tailscale ip -4 "$ROUTER")"
if nc -z -w 5 "$router_ip" 22; then
  echo "FAIL  tag:ci reached ${ROUTER}:22, policy is too open"
  exit 1
fi
echo "PASS  tag:ci blocked from ${ROUTER}:22"

echo
echo "== CI should not reach the admin port (AWS allows it, tailnet policy doesn't) =="
if nc -z -w 5 "$APP_IP" "$ADMIN_PORT"; then
  echo "FAIL  tag:ci reached ${APP_IP}:${ADMIN_PORT}"
  exit 1
fi
echo "PASS  tag:ci blocked from ${APP_IP}:${ADMIN_PORT}"
