# Blacksmith → Private AWS Infra via Tailscale

Demo showing a GitHub Actions job on a [Blacksmith](https://blacksmith.sh) runner reaching a service on a **private-subnet EC2 instance** (no public IP, no inbound rules) through an ephemeral [Tailscale](https://tailscale.com) node — and proving, in the same run, that the same target is unreachable without it.

The common objection: *"we can't migrate some jobs off self-hosted runners because they depend on something only reachable inside our VPC."* With self-hosted runners, reachability comes from **network position** — the runner sits inside the VPC. Tailscale replaces network position with **identity**: the Blacksmith runner joins the tailnet as a tagged, ephemeral node at the start of the job, gets an encrypted WireGuard tunnel to exactly the hosts the ACL allows, and is garbage-collected when the job ends.

```
┌────── Blacksmith ───────┐                   ┌──────── Your AWS VPC ───────┐
│  ┌─────────────────┐    │  WireGuard tunnel │  ┌─────────────────┐        │
│  │ Runner microVM  │    │  (e2e encrypted)  │  │ demo-target     │        │
│  │ tailscaled ─────┼────┼═══════════════════┼─►│ (private subnet,│        │
│  │ (ephemeral,     │    │                   │  │  no public IP)  │        │
│  │  tag:ci)        │    │                   │  └───────┬─────────┘        │
│  └─────────────────┘    │                   │          │ :8080            │
│  VM destroyed at job    │                   │          ▼                  │
│  end, node GC'd         │                   │  demo HTTP service          │
└─────────────────────────┘                   └─────────────────────────────┘
```

This works well on Blacksmith specifically: runners are full microVMs with kernel TUN support, so `tailscaled` runs natively with no container workarounds, and ephemeral per-job VMs match Tailscale's ephemeral node model exactly.

The EC2 target stands in for "any private service in your VPC" — a database, an internal API, an admin panel. It serves a trivial JSON payload on purpose: the point being demonstrated is the network path, not the service behind it.

## What the demo does

[`private-infra-demo.yml`](.github/workflows/private-infra-demo.yml) runs two jobs on `blacksmith-4vcpu-ubuntu-2404`, in order, so the before/after is visible directly in the Actions UI:

1. **`confirm-private`** — *without* joining the tailnet, confirms `demo-target` doesn't resolve (MagicDNS only exists inside the tailnet) and that its raw private IP times out. This job is *supposed* to fail to reach the target — if the target ever responded here, that step itself fails loudly, because it would mean the security group is misconfigured.
2. **`reach-via-tailscale`** — joins the tailnet as an ephemeral `tag:ci` node via [`tailscale/github-action`](https://github.com/tailscale/github-action), runs `tailscale ping` against `demo-target` (real RTT, direct-vs-DERP path), curls it by MagicDNS name, and prints `tailscale status`.

Both jobs write a formatted summary to the run's **Summary** tab — the unreachable→reachable contrast, ping latency, and the JSON response are all readable there without scrolling raw logs.

When the job ends, the runner microVM is destroyed and Tailscale garbage-collects the ephemeral node.

## One-time setup

### 1. Tailnet config

Follow [`tailscale/SETUP.md`](tailscale/SETUP.md) to:

- Add `tag:ci` and `tag:demo-target` plus a least-privilege ACL rule (see [`tailscale/acl.jsonc`](tailscale/acl.jsonc)) — CI can reach exactly one host on one port.
- Create an OAuth client scoped to `auth_keys`, restricted to `tag:ci`.
- Generate a **non-ephemeral**, pre-authorized auth key tagged `tag:demo-target` for the EC2 instance (the target should be stable — ephemeral nodes can be garbage-collected if `tailscaled` restarts).

### 2. AWS infra

```bash
cd terraform
terraform init
terraform apply -var="tailscale_auth_key=tskey-auth-..."
```

This creates a VPC with a private subnet, a NAT gateway (egress only, so the instance can reach the Tailscale control plane), and a `t3.micro` instance with **no public IP** that installs Tailscale and serves a small JSON payload on `:8080`. See [`terraform/`](terraform/).

Prefer not to install Tailscale on every target? Run a [subnet router](https://tailscale.com/kb/1019/subnets) in the VPC instead and advertise the private subnet — the workflow is unchanged.

**Note the NAT gateway bills hourly (plus data processing) even when idle.** `terraform destroy` the stack between demos rather than leaving it running.

### 3. Repo secrets and variables

| Name | Type | Value |
|---|---|---|
| `TS_OAUTH_CLIENT_ID` | Secret | OAuth client ID from step 1 |
| `TS_OAUTH_SECRET` | Secret | OAuth client secret from step 1 |
| `DEMO_TARGET_PRIVATE_IP` | Variable | The `target_private_ip` Terraform output |

`DEMO_TARGET_PRIVATE_IP` isn't sensitive (a private RFC1918 address is meaningless outside the VPC/tailnet), so it's a plain repo variable rather than a secret — set it under **Settings → Secrets and variables → Actions → Variables**.

### 4. Run it

Push a commit or trigger the workflow via **Actions → private-infra-demo → Run workflow**.

## The auth boundary

- **The target never gets a public IP.** Reachability exists only inside the tunnel, only for `tag:ci` nodes, only to the allowed host and port.
- **Two layers must both pass.** The ACL gates the network path; the service's own credential gates access.
- **Bounded blast radius.** A leaked OAuth secret yields a node that can reach one host on one port. Fork PRs do not receive repo secrets by default.
- **Blacksmith holds nothing.** No tailnet credentials, no ACL role, no ability to decrypt tunnel traffic. Terraform is applied locally with your own AWS credentials — no AWS credential is ever stored in GitHub.

## Overhead

| Dimension | Cost |
|---|---|
| Job startup | ~3–10 s per job for the tailnet join; only paid by jobs that need private access |
| Latency | Negligible for API calls; DERP relay fallback adds latency but stays encrypted |
| Ops | Near zero — ephemeral CI nodes auto-remove; the target uses a stable key and doesn't |
| Blacksmith side | None — no flags, no tickets, no shared infra |
| AWS cost | A `t3.micro` plus one NAT gateway; destroy the stack between demos to avoid idle NAT gateway charges |

## Caveats

This greenfields an isolated demo VPC on purpose, to keep the story clean. Real customer environments usually have existing route tables, NACLs, and DNS setups (sometimes their own Split DNS or MagicDNS use) that this demo doesn't model — expect some integration work in practice, even though the core pattern (tag the target, scope an ACL rule, join as ephemeral `tag:ci`) doesn't change.
