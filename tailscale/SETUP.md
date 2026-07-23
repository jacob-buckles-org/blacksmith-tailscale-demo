# Tailnet, AWS, and repo setup

One-time configuration for this demo.

## 1. Tags and ACL

Open **Access controls** in the Tailscale admin console and merge [`acl.jsonc`](acl.jsonc) into your policy file:

- `tag:ci` — applied to ephemeral CI nodes.
- `tag:demo-target` — applied to the private EC2 instance.
- One ACL rule allowing `tag:ci` → `tag:demo-target:8080` and nothing else.

## 2. OAuth client (for CI)

1. Go to **Settings → OAuth clients → Generate OAuth client**.
2. Scope: **Keys → Auth Keys** (write).
3. Tags: restrict to `tag:ci`.
4. Save the client ID and secret as GitHub Actions repo secrets:
   - `TS_OAUTH_CLIENT_ID`
   - `TS_OAUTH_SECRET`

The GitHub Action uses this client to mint a short-lived, single-use, ephemeral node key per job — no long-lived keys live in CI.

## 3. Auth key (for the EC2 target)

1. Go to **Settings → Keys → Generate auth key**.
2. Enable **Pre-approved** (if device approval is on) and tag `tag:demo-target`.
3. Leave **Ephemeral** off. The target is meant to be a stable, long-lived
   node — an ephemeral key risks the node being garbage-collected from the
   tailnet if `tailscaled` restarts or drops connectivity. Ephemeral is the
   right choice for the CI side (`tag:ci`, minted per job), not the target.
4. Pass it to Terraform: `terraform apply -var="tailscale_auth_key=tskey-auth-..."`.

## 4. MagicDNS

Make sure **DNS → MagicDNS** is enabled so the workflow can use
`http://demo-target:8080` instead of a raw 100.x.y.z address.

## 5. AWS permissions to run `terraform apply`

Terraform is run locally (not in CI — see the root `README.md` for why), so
whoever applies it needs AWS credentials with permission to create and
destroy: a VPC, subnets, an internet gateway, an Elastic IP, a NAT gateway,
route tables and associations, a security group, and an EC2 instance.
`AmazonEC2FullAccess` covers all of this if you don't want to hand-write a
scoped policy for a demo.

## 6. Repo variable for the "confirm unreachable" job

After `terraform apply`, copy the `target_private_ip` output and set it as a
**repository variable** (not a secret — it's a private RFC 1918 address,
meaningless outside the VPC/tailnet) at **Settings → Secrets and variables →
Actions → Variables**:

- `DEMO_TARGET_PRIVATE_IP` = the `target_private_ip` output

The `confirm-private` job uses this to prove the raw private IP times out
before the second job shows it succeeding over Tailscale.

## 7. Cost note

The NAT gateway bills hourly plus data processing, even when idle. Run
`terraform destroy` between demos rather than leaving the stack up.
