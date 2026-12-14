# Example: a self-hosted bot on EKS

This example runs a Botyard bot's runtime on an existing EKS cluster, enrolled with workload identity. It creates:

- `botyard_bot`: a self-hosted, Botyard-native bot that requests a host policy;
- the module: the runtime's workload identity on that bot (`botyard_bot_workload_identity`, with `create_before_destroy`), the namespace (Pod Security `restricted`) and the chart release, which runs locked, with host-tool audit on and an egress-only NetworkPolicy.

## Requirements

- An EKS cluster with:
  - the EBS CSI driver;
  - an encrypted default StorageClass (or set `storage_class`);
  - network policy enabled in the VPC CNI.
- The AWS CLI, for the providers' `aws eks get-token`. AWS credentials need access to the cluster.
- `BOTYARD_API_KEY` and `BOTYARD_ORG_ID` in the environment. The key must be:
  - a **user's Owner** key, because Botyard refuses bot keys for workload identities;
  - from an organization on Botyard's self-hosted allowlist.
- A Botyard provider release with `botyard_bot_workload_identity` and `native_config.host_policy`. **Not released yet:** the Registry's latest is 0.9.0, which has neither, so `terraform init` resolves a provider this example cannot use. Until the release, build the provider from source and point Terraform at it with a `filesystem_mirror` (CI does this; see `.github/workflows/ci.yml`).
- A chart newer than 2.0.335. **Not released yet:** 2.0.335 is the latest published chart and has no workload identity.

## Usage

```sh
cp terraform.tfvars.example terraform.tfvars   # then edit
terraform init
terraform plan
terraform apply
terraform output status_commands
```

The bot is up when its pod log shows `connected to the Botyard runtime gateway`.

`botyard_bot` has `deletion_protection` on by default. Destroying the example therefore stops at the bot until you set it to `false` and apply that change on its own first. The state volume's PVC survives `terraform destroy`. Delete it yourself when you're done with the bot.
