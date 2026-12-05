# Private AWS access without a bastion host

A small Tailscale setup that gives engineers and CI access to a service in a private AWS subnet. No bastion, no VPN concentrator, no inbound ports open on anything.

**Tailnet:** `tail0ad173.ts.net`

---

## What I built

- An AWS VPC with a **private subnet** that has no internet route at all. One EC2 instance in there runs `internal-api`, a stand-in for an internal admin panel or staging API. It has no public IP and doesn't run Tailscale.
- A **subnet router** (one small EC2 in a public subnet) that joins the tailnet and advertises the private subnet. Its security group has **zero inbound rules**.
- A **tailnet policy** (default deny) that lets `group:engineering` reach the API on one port and SSH into the router, and lets CI reach the API port and nothing else. The policy has built-in tests so a bad edit gets rejected.
- A **GitHub Actions workflow** that joins the tailnet as a short-lived `tag:ci` node, hits the private API, and checks that it *can't* reach anything else.
- A **validation script** that runs the allowed and blocked checks from a laptop and saves the output to `evidence/`.

Everything (AWS resources, the tailnet policy, the router's auth key) is built by one `terraform apply`.

## Why this use case

Almost every team I've supported reaches private cloud resources in one of three ways:

1. A bastion host with port 22 open to a list of office IPs, plus SSH keys that nobody rotates.
2. A VPN (client VPN or site-to-site IPsec) that someone has to keep healthy.
3. A port someone opened "just for now" and forgot about.

I know the cost of option 2 from my own work. At Rackspace a chunk of my time went into IPsec tunnels dropping because of IKE negotiation mismatches and Dead Peer Detection timers. We got drops from 8+ a month to under 3, but it took config fixes plus Python health checks wired into PagerDuty. That's ongoing work just to keep the pipe up, before anyone even talks about who should have access to what.

So I picked the problem I've actually felt: **"our engineers and our CI need to reach one private service, and we don't want to run or expose anything to make that happen."** It's also a very common first Tailscale project for a commercial customer. It's small enough to POC in an afternoon and it replaces something they already find annoying.

**Example customer framing (hypothetical):** a 40-person SaaS company. Engineers use a bastion to reach a staging API and internal tools. CI uses a long-lived SSH key stored in GitHub secrets to run smoke tests. Their security review flagged the open port 22 and the shared key. They want to fix that without a VPN project.

## Architecture

```mermaid
flowchart LR
    subgraph Tailnet["Tailnet (WireGuard, identity-based policy)"]
        LAPTOP["Engineer laptop<br/>user in group:engineering"]
        CI["GitHub Actions runner<br/>tag:ci, ephemeral"]
    end

    CTRL["Tailscale coordination server<br/>keys + policy only, no traffic"]
    DERP["DERP relay<br/>fallback if no direct path"]

    subgraph AWS["AWS VPC 10.20.0.0/16"]
        subgraph PUB["Public subnet 10.20.1.0/24"]
            ROUTER["aws-subnet-router<br/>tag:subnet-router<br/>SG: no inbound rules"]
        end
        subgraph PRIV["Private subnet 10.20.2.0/24 (no internet route)"]
            APP["internal-api 10.20.2.10<br/>:8080 app, :9100 admin<br/>no public IP, no Tailscale"]
        end
    end

    LAPTOP -- "WireGuard (direct or via DERP)" --> ROUTER
    CI -- "WireGuard (direct or via DERP)" --> ROUTER
    ROUTER -- "plain TCP inside the VPC<br/>(SNAT to router IP)" --> APP

    LAPTOP -.-> CTRL
    CI -.-> CTRL
    ROUTER -.-> CTRL
    LAPTOP -.-> DERP
    ROUTER -.-> DERP
```

Dotted lines are control traffic. Solid lines are the actual data path.

### How a request flows

Engineer runs `curl http://10.20.2.10:8080/health` from their laptop:

1. The laptop's Tailscale client already knows (from the coordination server) that `10.20.2.0/24` is reachable through `aws-subnet-router`. So the packet goes into the WireGuard tunnel to the router instead of out to the internet.
2. The tunnel is **direct peer to peer** if the two sides can punch through NAT. Both only make *outbound* connections, so the router's security group doesn't need any inbound rule. If a direct path isn't possible (say the laptop is on a network that blocks UDP), the traffic goes through a **DERP relay**. It's still end-to-end encrypted, the relay can't read it.
3. The router decrypts the packet and checks the tailnet policy: is this user allowed to reach `10.20.2.10:8080`? If not, it's dropped right there.
4. If allowed, the router forwards it into the VPC, source-NATed to its own private IP. That's why the app's security group only needs to allow the router's security group.
5. The reply goes back the same way.

The coordination server never sees the traffic. It hands out keys, peer info and the policy. If it went down, existing connections would keep working.

### Who can reach what

| Who | Can reach | Can't reach |
|---|---|---|
| `group:engineering` | `10.20.2.10:8080` (the API), Tailscale SSH to the router as `ec2-user` | the admin port `:9100`, port 22 on the app, anything else in the subnet, SSH as `root` |
| `tag:ci` (GitHub Actions) | `10.20.2.10:8080` | the admin port, SSH anywhere, anything else |
| anyone on the internet | nothing. No inbound ports on either instance. | |

The admin port `:9100` is there on purpose. The AWS security group **allows** it from the router, but nobody has a grant for it. So when the test shows it's blocked, that's the tailnet policy doing the blocking, not AWS. Without that I couldn't really tell which layer stopped the traffic.

Policy file: [`policy/tailnet-policy.hujson.tftpl`](policy/tailnet-policy.hujson.tftpl). Each grant has a one-line comment saying what it means in plain words.

## Setup

### Prerequisites

- AWS account and credentials in your shell (`aws sts get-caller-identity` works)
- Terraform 1.6 or newer
- A Tailscale account. **Use a fresh tailnet**, because Terraform replaces the whole tailnet policy.
- A Tailscale API access token (admin console > Settings > Keys)
- Tailscale installed on your laptop and logged in with the same email you put in `engineering_users`
- `make`, `curl`, `nc`
- For the CI part only: a Tailscale OAuth client with the `auth_keys` write scope and tag `tag:ci`

I built and tested this from Windows 11 using WSL Ubuntu, with Tailscale installed inside WSL (`sudo tailscale up --accept-routes`) and the Windows Tailscale app disconnected.

### Deploy

```bash
git clone <this repo>
cd tailscale-private-aws-access

export TAILSCALE_API_KEY=tskey-api-...
export TAILSCALE_TAILNET=-          # "-" = the tailnet the key belongs to

cp terraform/terraform.tfvars.example terraform/terraform.tfvars
# edit: owner, engineering_users = ["your-login@email.com"]

make init
make plan
make apply
```

`make apply` does this, in order:

1. Pushes the tailnet policy (groups, tags, auto-approver, grants, SSH rule, tests).
2. Creates a single-use, pre-approved auth key tagged `tag:subnet-router`, valid for one hour.
3. Builds the VPC, subnets, route tables and security groups.
4. Starts the app server (python web server on 8080 and 9100).
5. Starts the subnet router. Cloud-init turns on IP forwarding, installs Tailscale, and runs `tailscale up` with the key, the route and `--ssh`.

Give the router a minute or two to boot. It should show up under Machines in the admin console with the `tag:subnet-router` tag and the `10.20.2.0/24` route already approved.

On a **Linux** laptop, routes aren't accepted by default:

```bash
sudo tailscale up --accept-routes
```

macOS and Windows accept them by default.

### CI (optional)

1. In the Tailscale admin console, create an OAuth client with `auth_keys` write scope and tag `tag:ci`.
2. In the GitHub repo, add secrets `TS_OAUTH_CLIENT_ID` and `TS_OAUTH_SECRET`, and a repo variable `APP_PRIVATE_IP` = `10.20.2.10`.
3. Actions > `tailnet-ci-check` > Run workflow.

### Tear down

```bash
make destroy
```

Then delete `aws-subnet-router` from Machines in the admin console. Terraform doesn't remove the device from the tailnet, and if the old one is still there the next build shows up as `aws-subnet-router-1`.

Running cost while it's up is two `t3.micro` instances plus one public IPv4, so a few cents an hour. No NAT gateway on purpose.

## How to validate it

### Quick manual check

From your laptop, on the tailnet:

```bash
tailscale status                        # aws-subnet-router is listed
tailscale ping aws-subnet-router        # shows direct path or "via DERP"
curl http://10.20.2.10:8080/health      # -> ok
curl --max-time 5 http://10.20.2.10:9100/   # times out, policy blocks it
tailscale ssh ec2-user@aws-subnet-router    # works (browser check first time)
tailscale ssh root@aws-subnet-router        # refused
```

And from anywhere, against the router's public IP (`terraform -chdir=terraform output router_public_ip`):

```bash
nc -zv -w 5 <public-ip> 22     # times out, nothing open
```

### Scripted check

```bash
make validate
```

This runs [`scripts/validate.sh`](scripts/validate.sh), which checks:

| # | Check | Expected |
|---|---|---|
| 1 | router in `tailscale status` | listed |
| 2 | `tailscale ping` the router | pong, and records direct vs DERP |
| 3 | `GET /health` on the private API | `ok` |
| 4 | admin port 9100 | blocked by the tailnet policy (AWS would allow it) |
| 4 | port 22 on the app server | blocked |
| 4 | another IP in the same subnet | blocked (grant is one /32, not the /24) |
| 5 | ports 22, 80, 443, 8080 on the router's public IP | all closed |
| 6 | Tailscale SSH as `ec2-user` | works |
| 6 | Tailscale SSH as `root` | refused |

Output goes to `evidence/<timestamp>/`.

### Policy tests

The policy has a `tests` and `sshTests` block. Tailscale runs them every time the policy is saved, so if someone loosens a grant in a way that breaks an expectation (for example CI suddenly able to reach port 22), the change is rejected and `terraform apply` fails. That's validation that keeps running after the demo is over.

### CI check

The GitHub Actions run joins as `tag:ci`, gets `ok` from the API, then confirms it can't reach SSH on the router or the admin port. Run log is under the Actions tab.

### Evidence

See [`evidence/`](evidence/) for the saved output of three validation runs (including the two that failed and why) and screenshots: the machines page, the auto-approved route, the policy, the router's empty inbound rules, the clean 17/17 run and the passing Actions run.

## Assumptions

- One AZ, one subnet router. Fine for a demo. Not fine for production (see below).
- Users log in to Tailscale with their own identity (Google/GitHub/Microsoft etc). I didn't wire up a separate IdP like Okta for this.
- The app server stays untouched. It doesn't run Tailscale, which is the realistic case when a customer has existing servers, databases or managed services (RDS, etc.) they can't or don't want to install an agent on.
- IPv4 only.
- The tailnet is dedicated to this project, since Terraform owns the whole policy.

## What worked well

- **No inbound rules anywhere.** The router's security group is empty on the inbound side and it still gets direct WireGuard connections most of the time. Coming from IPsec, where you're opening UDP 500/4500 and coordinating with the other side's firewall team, this was the part that impressed me most.
- **The policy reads like a sentence.** "group:engineering can reach 10.20.2.10 on tcp:8080." I could hand that to a security reviewer as is. Compare that with a bastion setup, where the real access rule is spread across a security group, an SSH key list and whatever is in `authorized_keys`.
- **Auto-approved routes + tagged keys.** Rebuilding the router is fully hands-off. The route doesn't wait for someone to click approve, and the router belongs to a tag instead of to my user.
- **Policy tests.** Having deny cases written into the policy itself is the closest thing to unit tests for network access I've seen. I'd use this with every customer.
- **Terraform for both sides.** AWS and Tailscale in one plan, so the policy and the infra it refers to change together.

## What was difficult or surprising

- **AWS held my first EC2 launch.** On a new AWS account, `make apply` created 16 of 17 resources, then failed on the router with `PendingVerification`: AWS was still validating the account for EC2 in us-east-1. Nothing was wrong with the code. I waited for the "request validated" email, ran `make plan` again (1 to add) and `make apply` finished cleanly. Terraform only built what was missing.
- **The SSH check failed even though SSH worked.** My first `make validate` marked Tailscale SSH as failed. The login worked, but the script then ran `ip` and `sysctl`, which are in `/usr/sbin` and not on the PATH in a Tailscale SSH session on Amazon Linux 2023. Fixed with full paths (commit `ea04dea`). The failed run is kept in `evidence/`.
- **One empty health check.** The next run got an empty reply from `/health` once, right after `tailscale netcheck`. The next request in the same step returned 200, five manual requests in a row returned `ok`, and the following full run passed 17/17. The CI check already retries; the laptop script should too.
- **WSL needs its own Tailscale.** I started with the Windows Tailscale app called from WSL as `tailscale.exe`. The scripts call `tailscale`, so I installed Tailscale inside WSL as its own device (`akshaya-wsl`, with `--accept-routes`) and disconnected the Windows app.
- **DERP first, then direct.** The first `tailscale ping` went through the New York DERP relay (1.3s), then switched to a direct path to the router's public IP on UDP 41641 (65ms). That's NAT traversal working with zero inbound rules on the router.
- **Auth key in user data.** The router's one-time key ends up in the instance user data and in Terraform state. I limited it (single use, one-hour expiry, already spent once the router joins), but it's still not how I'd do it for real.

## What I'd do differently with more time

- **High availability.** Two subnet routers in two AZs advertising the same route. Tailscale fails over between them. Right now one instance is a single point of failure.
- **No auth key in user data.** Have the instance fetch a key at boot from AWS Secrets Manager using its IAM role, or use an OAuth client to mint one, so nothing sensitive is in user data or state.
- **Policy as GitOps.** Move the policy into its own repo with Tailscale's GitOps action, so every change is a PR, tests run on the PR, and there's a review trail.
- **Real IdP groups.** Sync groups from Okta or Entra ID so "engineering" means whatever HR/IT says it means, and offboarding removes access automatically.
- **Show a managed service.** Point the grant at an RDS endpoint instead of an EC2, since "reach our private database" is probably the most common ask.
- **App connector / MagicDNS for the app.** Give the API a proper name instead of an IP, either with split DNS to Route 53 private zones or an app connector.
- **Logs.** Turn on network flow logs and SSH session recording to show the audit side, which matters a lot for security reviewers.
- **Retry in the laptop health check.** Same as the CI check, so one transient empty reply doesn't fail the whole run.

## How this compares to the usual options

| | Bastion host | Client / site-to-site VPN | Open the port | This setup |
|---|---|---|---|---|
| Inbound ports on the internet | 22 | 500/4500 UDP or 443 | whatever you opened | none |
| What decides access | SG + SSH keys on the box | network you land on | IP allowlist, if any | user/group identity, per host and port |
| Offboarding | remove keys from every box | remove VPN account | n/a | remove the user from the IdP/tailnet |
| Traffic path | everything through one box | everything through the concentrator | direct | direct peer to peer, relay as fallback |
| CI access | long-lived SSH key in secrets | usually awkward | open to the world | ephemeral node, short-lived OAuth token |
| Audit | SSH logs on the bastion | VPN logs | not really | policy file + tests, flow logs, SSH recording |

To be fair to the alternatives: a subnet router is still a box you run, and if a customer needs per-command session controls or very strict protocol-aware access, a PAM tool may still be part of the picture. For "let the right people and jobs reach private stuff without exposing anything," this is much less to build and maintain.

## Repo layout

```
.
├── Makefile                        # init / plan / apply / validate / destroy
├── terraform/
│   ├── versions.tf  providers.tf  variables.tf
│   ├── network.tf                  # VPC, subnets, routes, security groups
│   ├── compute.tf                  # subnet router + internal-api EC2
│   ├── tailscale.tf                # tailnet policy + router auth key
│   ├── outputs.tf
│   ├── terraform.tfvars.example
│   └── templates/
│       ├── subnet-router.sh.tftpl  # IP forwarding, install, tailscale up
│       └── app-server.sh.tftpl     # python web server on 8080 + 9100
├── policy/
│   └── tailnet-policy.hujson.tftpl # grants, SSH rule, tests
├── scripts/
│   ├── validate.sh                 # laptop checks, saves evidence
│   └── ci-check.sh                 # runs in GitHub Actions as tag:ci
├── .github/workflows/
│   └── tailnet-ci-check.yml
├── docs/
│   └── traffic-flow.md
└── evidence/                       # validation runs + screenshots
```

