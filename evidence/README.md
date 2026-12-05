# Evidence

Proof that the setup works, from real runs.

| What | Where |
|---|---|
| `make validate` output (full log) | `<timestamp>/validate.log` |
| `tailscale status` from my laptop | `<timestamp>/tailscale-status.txt` |
| `tailscale ping` to the router (direct vs DERP) | `<timestamp>/tailscale-ping.txt` |
| `tailscale netcheck` | `<timestamp>/netcheck.txt` |
| HTTP response from the private API | `<timestamp>/app-response.txt` |
| Tailscale SSH session on the router | `<timestamp>/ssh-session.txt` |
| Admin console, Machines page (tags, route approved) | `screenshots/machines.png` |
| Admin console, policy saved with tests passing | `screenshots/policy.png` |
| GitHub Actions run | `screenshots/actions-run.png` and the Actions tab |

Each `make validate` run creates a new timestamped folder, so earlier runs stay as they were.

Nothing in here contains auth keys or API tokens. Tailscale 100.x addresses and the demo router's public IP are fine to share, the instances get destroyed after the review.
