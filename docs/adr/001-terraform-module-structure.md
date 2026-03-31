# ADR-001: Terraform Module Structure

**Status:** Accepted  
**Date:** 2026-03-31

---

## Context

We needed a Terraform layout that supports three environments (dev, staging, production) with meaningfully different configurations (instance sizes, autoscaling limits, CIDR ranges, geo-restriction rules) while keeping the infrastructure definition DRY and auditable.

The platform has six distinct infrastructure domains — networking, IAM, compute (Cloud Run), messaging (Pub/Sub), data (SQL + Redis), and security — each with different change cadences and ownership concerns.

---

## Decision

**Single root module with per-environment configuration files.**

```
terraform/
  main.tf             ← orchestrates all child modules
  variables.tf        ← full variable surface area
  outputs.tf
  modules/            ← one directory per infrastructure domain
    networking/
    iam/
    cloud-run/
    pubsub/
    security/
    sql/
    memorystore/
    load-balancer/
    monitoring/
  environments/
    dev/
      backend.tf      ← GCS backend config (bucket, prefix)
      terraform.tfvars ← environment-specific variable values
    staging/
    production/
```

Deployments are run from the `terraform/` directory with `-backend-config` and `-var-file` flags pointing at the relevant environment directory.

---

## Alternatives Considered

### Option A: Separate Terraform root per environment

Each `environments/{env}/` would be a full Terraform root with its own `main.tf` that calls all modules directly.

**Rejected because:** The module call graph would be duplicated across three roots, meaning infrastructure changes require coordinated edits in three places. This is manageable with two environments but becomes error-prone as the number of environments grows. It also makes it harder to reason about drift — if staging's `main.tf` diverges from production's, you lose the confidence that they're running the same infrastructure definition.

### Option B: Terragrunt

Use Terragrunt with DRY configurations and `dependency` blocks.

**Rejected for now because:** Terragrunt is a non-standard tool that requires all operators to understand both Terraform and Terragrunt. The added complexity is not justified at this scale. The current structure already achieves DRY without it. This is worth revisiting if the number of modules or environments grows significantly.

### Option C: Terraform Workspaces

Use `terraform workspace select dev/staging/production` with conditional expressions.

**Rejected because:** Workspace-based environment isolation is fragile — a `terraform apply` in the wrong workspace can affect the wrong environment with no confirmation step. The per-environment backend config pattern provides a hard separation: you must explicitly point at the right backend to touch the right environment.

---

## Trade-offs

| Concern | This approach |
|---|---|
| DRY | High — one module definition, N environment configs |
| Blast radius isolation | Good — separate backends; state files can't mix |
| Onboarding | Low overhead — standard Terraform, no extra tools |
| Plan/apply latency | All modules plan together; use `-target` for fast iteration |
| Drift detection | One module definition makes cross-env drift obvious in diffs |

---

## Consequences

- All developers run `terraform` from the `terraform/` directory; the `environments/{env}/` directories are config only.
- Adding a new environment requires creating a new directory with two files (`backend.tf` + `terraform.tfvars`).
- The root `variables.tf` must expose every parameter that any environment might want to configure; unexported tunables require module changes.
