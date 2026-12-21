# CLAUDE.md

Context for working in this repo.

## What this repo is

A demo showing a **Blacksmith** GitHub Actions runner reaching a service on a
**private-subnet AWS EC2 instance** (no public IP, no inbound security group
rules) through an ephemeral **Tailscale** node.

The pitch: self-hosted runners get private-network reachability from
*network position* (the runner lives inside the VPC). Tailscale replaces
network position with *identity* — the runner joins the customer's tailnet as
a tagged, ephemeral node at job start, gets a WireGuard tunnel to exactly the
hosts the ACL allows, and is garbage-collected when the job's microVM is
destroyed. This fits Blacksmith specifically because runners are full
microVMs with kernel TUN support (`tailscaled` runs natively, no container
workarounds) and are already ephemeral per-job, which matches Tailscale's
ephemeral node model.

The EC2 target is a stand-in for "any private service in your VPC" — a
database, an internal API, an admin panel. It runs a trivial JSON HTTP
endpoint on purpose: the point of the demo is the network path, not the
service behind it.

## Repo layout

```
.
├── README.md                          # Architecture, setup, security/overhead notes
├── .gitignore                         # Terraform state/local files
├── .github/workflows/
│   ├── private-infra-demo.yml         # Two-job demo workflow (see below)
│   └── oidc-dns-test.yml              # Manual checks: OIDC join, DNS right after connect
├── terraform/
│   ├── main.tf                        # VPC, public+private subnets, NAT, EC2 target (no public IP)
│   ├── variables.tf                   # region, tailscale_auth_key (sensitive), instance type, hostname
│   ├── outputs.tf                     # private IP, MagicDNS name, demo URL
│   └── user_data.sh.tftpl             # installs tailscaled + tiny JSON HTTP service on :8080
└── tailscale/
    ├── acl.jsonc                      # tagOwners (tag:ci, tag:demo-target) + single least-privilege ACL rule
    └── SETUP.md                       # OAuth client, OIDC credential, auth key, MagicDNS, IAM, and repo-variable walkthrough
```

## The workflow: two jobs, not one

`private-infra-demo.yml` is deliberately split into two sequential jobs so the
"before/after" is visible in the Actions UI rather than buried in one job's
logs:

1. **`confirm-private`** — runs on a Blacksmith runner *without* joining the
   tailnet. Confirms `demo-target` doesn't resolve (no MagicDNS outside the
   tailnet) and that the raw private IP (`vars.DEMO_TARGET_PRIVATE_IP`) times
   out. This job is expected to fail to reach the target — the step inverts
   that expectation so the job itself reports green ("confirmed unreachable"
   is success; the target *responding* would be the actual failure, since it
   would mean the security group is misconfigured).
2. **`reach-via-tailscale`** — `needs: confirm-private`. Joins the tailnet as
   an ephemeral `tag:ci` node, runs `tailscale ping` against `demo-target`
   (shows real RTT and direct-vs-DERP path), curls the same host by MagicDNS
   name, and prints `tailscale status`.

Both jobs write to `$GITHUB_STEP_SUMMARY` so the proof (unreachable → reachable,
with ping latency and the JSON response) shows up as a formatted page on the
run's summary tab instead of raw scrolling logs.

## Design decisions to preserve

- **Target**: `t3.micro` Ubuntu 24.04 in a private subnet,
  `associate_public_ip_address = false`, security group is **egress only**
  (Tailscale needs no inbound rules — the tunnel is outbound with DERP
  fallback over 443). A NAT gateway exists purely so the instance can reach
  the Tailscale control plane and package repos.
- **Target's auth key must be non-ephemeral.** `demo-target` is meant to be a
  stable, long-lived node. A reusable *ephemeral* key risks the node getting
  garbage-collected from the tailnet if `tailscaled` restarts or drops
  connectivity — use a standard (non-ephemeral) pre-authorized key instead.
  `tag:ci` nodes are the ones that should be ephemeral, not the target.
- **`vars.DEMO_TARGET_PRIVATE_IP`** is a plain (non-secret) GitHub Actions
  repository variable, set once after `terraform apply` from the
  `target_private_ip` output. It's not sensitive — a private RFC1918 address
  is meaningless outside the VPC/tailnet — but it does need to be kept in
  sync if the instance is ever recreated.
- **ACL is least-privilege**: `tag:ci` → `tag:demo-target:8080` and nothing
  else.
- **Terraform runs locally, not in CI.** Provisioning is a one-time (or rare)
  step run by whoever sets up the demo, using their own AWS credentials.
  No AWS credential is ever put in GitHub Secrets — the workflow only holds
  Tailscale OAuth credentials scoped to minting `tag:ci` keys. This keeps the
  demo's own security story consistent with what it's arguing for.
- The README calls out the subnet-router variant (advertise the private
  subnet from one router instead of installing Tailscale on every target) as
  what larger customers would actually run.

## Conventions

- Terraform must pass `terraform fmt -check` and `terraform validate`
  (validate with `terraform init -backend=false` — no remote backend is
  configured; state is local-only, intentionally, since `apply` is a rare,
  single-operator step).
- `tailscale_auth_key` is a sensitive Terraform variable, passed via `-var`
  at `apply` time — never hardcode it. Note that Terraform only redacts
  *output*, not state: `terraform.tfstate` will contain it in plaintext, so
  it must never be committed (already covered by `.gitignore`).
- Don't commit `.terraform/`, `*.tfstate`, `*.tfvars`, or
  `.terraform.lock.hcl`.
- Keep the ACL in `tailscale/acl.jsonc` minimal — one rule, one tag pair. If
  the demo grows, prefer adding a new narrowly-scoped rule over widening the
  existing one.
- The NAT gateway bills hourly plus data processing even when idle — destroy
  the stack (`terraform destroy`) between demos rather than leaving it up.
