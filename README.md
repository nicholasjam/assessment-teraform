# Messaging Platform Infrastructure

GCP infrastructure for a high-throughput SMS/MMS messaging platform. Event-driven microservices architecture using Cloud Run, Pub/Sub, Cloud SQL, and Memorystore.

## Architecture Overview

```
Internet
   │
   ▼
[Cloud Armor]          ← rate limiting, geo-restriction, OWASP WAF
   │
[HTTPS Load Balancer]  ← SSL termination, HTTP→HTTPS redirect
   │
[Cloud Run: API]       ← public-facing, TypeScript, ingress=LOAD_BALANCER
   │  (publishes)
   ▼
[Pub/Sub Topic]
   │  (pull subscription)
   ▼
[Cloud Run: Worker]    ← private, ingress=INTERNAL_ONLY
   │  ├── Cloud SQL (PostgreSQL 15, private IP)
   │  ├── Memorystore Redis (carrier rate limiting)
   │  └── Outbound → Carrier APIs (via Cloud NAT)
   │
   └── DLQ Topic → GCS bucket (dead-letter archive)
```

**Network topology:** Shared VPC with host/service project split. Three subnets (containers, database, redis). All services reach VPC resources via a VPC Access Connector. No public IPs on databases or caches.

---

## Repository Structure

```
├── terraform/
│   ├── main.tf                    # Root module — orchestrates all modules
│   ├── variables.tf               # Full variable surface area
│   ├── outputs.tf
│   ├── environments/
│   │   ├── dev/                   # backend.tf + terraform.tfvars
│   │   ├── staging/
│   │   └── production/
│   └── modules/
│       ├── networking/            # Shared VPC, subnets, firewall, NAT, VPC connector
│       ├── iam/                   # Service accounts, custom roles, bindings
│       ├── security/              # Cloud Armor, Secret Manager, SSL cert, GCS buckets
│       ├── cloud-run/             # API + worker Cloud Run services
│       ├── pubsub/                # Topics, subscriptions, DLQ, GCS export
│       ├── sql/                   # Cloud SQL PostgreSQL
│       ├── memorystore/           # Redis for carrier rate limiting
│       ├── load-balancer/         # Global HTTPS LB, NEG, SSL policy
│       └── monitoring/            # Alert policies for key SLIs
├── .github/workflows/
│   ├── ci.yml                     # PR checks: fmt, lint, tfsec, Checkov, plan
│   └── deploy.yml                 # Build, scan, promote: dev → staging → prod
└── docs/
    ├── adr/
    │   ├── 001-terraform-module-structure.md
    │   ├── 002-iam-strategy.md
    │   └── 003-cicd-auth.md
    └── runbooks/
        └── dlq-overflow.md
```

---

## Prerequisites

- Terraform >= 1.5.0
- GCP project(s) with billing enabled
- `gcloud` CLI authenticated with org-level permissions (for Shared VPC setup)
- Workload Identity Federation pool bootstrapped (see [ADR-003](docs/adr/003-cicd-auth.md))

---

## First-Time Setup

### 1. Bootstrap Terraform state buckets

```bash
for env in dev staging production; do
  gsutil mb -l US gs://your-org-terraform-state-${env}
  gsutil versioning set on gs://your-org-terraform-state-${env}
done
```

### 2. Bootstrap Workload Identity Federation

Follow the commands in [ADR-003](docs/adr/003-cicd-auth.md) to create the WIF pool and provider. This must be done before the CI/CD pipeline can authenticate.

### 3. Configure GitHub secrets

For each environment (`DEV`, `STAGING`, `PROD`), set:

| Secret | Value |
|---|---|
| `GCP_WIF_PROVIDER_{ENV}` | WIF provider resource name |
| `GCP_DEPLOYER_SA_{ENV}` | Deployer service account email |
| `GCP_PROJECT_{ENV}` | GCP project ID |

### 4. Update tfvars

Edit `terraform/environments/{env}/terraform.tfvars` with your project IDs, domain names, and other environment-specific values.

---

## Local Development

```bash
# Plan for dev
terraform -chdir=terraform init \
  -backend-config=environments/dev/backend.tf

terraform -chdir=terraform plan \
  -var-file=environments/dev/terraform.tfvars

# Apply
terraform -chdir=terraform apply \
  -var-file=environments/dev/terraform.tfvars
```

### Linting

```bash
terraform fmt -recursive terraform/
tflint --chdir=terraform --recursive
tfsec terraform/
```

---

## CI/CD Pipeline

| Trigger | Workflow | Actions |
|---|---|---|
| Pull request → main | `ci.yml` | fmt check, tflint, tfsec, Checkov, terraform plan (dev + staging) |
| Merge to main | `deploy.yml` | Build images, Trivy scan, deploy dev → staging → prod (prod requires manual approval) |

**Auth:** GitHub OIDC + Workload Identity Federation. No service account keys stored anywhere. See [ADR-003](docs/adr/003-cicd-auth.md).

---

## Security Design Highlights

- **Least-privilege IAM:** One service account per service; bindings at the resource level, not project level. See [ADR-002](docs/adr/002-iam-strategy.md).
- **No public IPs** on Cloud SQL or Redis; accessible only within the VPC.
- **Cloud Armor** enforces rate limiting (100 req/min/IP), geo-restriction, and OWASP WAF rules at the edge.
- **Secrets** are stored in Secret Manager and referenced by Cloud Run at startup. Secret values are never in Terraform state or CI/CD logs.
- **LB-only ingress** on the API service: the Cloud Run URL itself returns 403; all traffic must pass through Cloud Armor.
- **TLS 1.2+ only** via a modern SSL policy on the load balancer.

---

## Operational Runbooks

- [DLQ overflow / worker processing failures](docs/runbooks/dlq-overflow.md)

---

## Design Decisions (ADRs)

- [ADR-001: Terraform module structure](docs/adr/001-terraform-module-structure.md)
- [ADR-002: IAM strategy and service account design](docs/adr/002-iam-strategy.md)
- [ADR-003: CI/CD authentication (Workload Identity Federation)](docs/adr/003-cicd-auth.md)

---

## Known Gaps / TODO

- The `load-balancer` module uses a regex to extract the Cloud Run region from the service URL. A dedicated `region` variable would be cleaner — flagged for a follow-up refactor.
- Monitoring thresholds (especially worker saturation) are hardcoded rather than computed from `worker_max_instances`. Terraform's monitoring filter syntax doesn't support arithmetic — consider a `templatefile()` workaround.
- Cross-region read replica for Cloud SQL is not provisioned. Recommended for production if RTO < 1 hour.
- Secret values must be set out-of-band after initial `terraform apply`. A bootstrap script (`scripts/set-secrets.sh`) would reduce operator toil — not implemented to keep scope focused.
