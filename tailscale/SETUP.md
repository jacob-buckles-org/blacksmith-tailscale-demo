# Tailnet, AWS, and repo setup

One-time configuration for this demo.

## 1. Tags and ACL

Open **Access controls** in the Tailscale admin console. It now lands on the
**Visual Policy Editor** by default — toggle to the JSON/file editor (control
near the top of the page) to get the raw policy file `acl.jsonc` is written
for.

Merge [`acl.jsonc`](acl.jsonc) into your policy file — don't replace it
wholesale, since a fresh tailnet's default policy already has content:

- `tag:ci` — applied to ephemeral CI nodes.
- `tag:demo-target` — applied to the private EC2 instance.
- One `grants` rule allowing `tag:ci` → `tag:demo-target:8080` and nothing
  else.
- If the default policy has an "allow all" grant (`{"src": ["*"], "dst":
  ["*"], "ip": ["*"]}`), comment it out — leaving it active lets every device
  reach everything, which defeats the least-privilege point of this demo.

## 2. OAuth client (for CI)

Tailscale renamed the old "OAuth clients" settings page to **Trust
credentials** — same feature, new location.

1. Go to the **Trust credentials** page in the admin console.
2. Click **Credential → OAuth**.
3. Under scopes, set `auth_keys` to **Write**.
4. You'll be required to restrict it to one or more tags — select `tag:ci`.
5. Click **Generate credential**, then copy the client ID and secret from the
   "Credential created" page before closing it (the secret is shown once).
6. Save both as GitHub Actions repo secrets:
   - `TS_OAUTH_CLIENT_ID`
   - `TS_OAUTH_SECRET`

Creating an `auth_keys`-scoped credential requires an Owner, Admin, Network
admin, or IT admin role on the tailnet.

The GitHub Action uses this client to mint a short-lived, single-use, ephemeral node key per job — no long-lived keys live in CI.

## 3. Auth key (for the EC2 target)

1. Go to **Settings → Keys** (under Personal Settings) in the admin console
   → **Generate auth key**.
2. Enable **Pre-approved** (if device approval is on) and tag `tag:demo-target`.
3. Enable **Reusable**. The demo's own convention is to `terraform destroy`
   the stack between runs (see the cost note below), which recreates the EC2
   instance each time — a single-use key would be consumed on first boot and
   fail on every apply after the first. Set an expiry if you want to bound
   how long it stays valid, and revoke/regenerate it from the Keys page
   whenever you want.
4. Leave **Ephemeral** off. The target is meant to be a stable, long-lived
   node — an ephemeral key risks the node being garbage-collected from the
   tailnet if `tailscaled` restarts or drops connectivity. Ephemeral is the
   right choice for the CI side (`tag:ci`, minted per job), not the target.
5. Pass it to Terraform: `terraform apply -var="tailscale_auth_key=tskey-auth-..."`.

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

## 8. OIDC workload identity (for `oidc-dns-test.yml`)

`oidc-dns-test.yml` checks that a Blacksmith runner can join the tailnet with
GitHub OIDC instead of a stored OAuth secret. It needs a second credential:

1. On the **Trust credentials** page, create an OpenID Connect (workload
   identity) credential with:
   - Issuer: `https://token.actions.githubusercontent.com`
   - Subject: `repo:jacob-buckles-org/blacksmith-tailscale-demo:*`
   - Scope: `auth_keys` (Write), restricted to `tag:ci`
2. Save the client ID and audience it shows as **repository variables** (not
   secrets, since neither is sensitive):
   - `TS_OIDC_CLIENT_ID`
   - `TS_OIDC_AUDIENCE`
3. Run **Actions → oidc-dns-test → Run workflow**.

The workflow's DNS job uses the existing OAuth secrets and needs no extra
setup. Neither job needs the AWS stack to be running.
