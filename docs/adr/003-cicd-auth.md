# ADR-003: CI/CD Authentication Strategy

**Status:** Accepted  
**Date:** 2026-03-31

---

## Context

GitHub Actions workflows need to authenticate to GCP to:
1. Push container images to Artifact Registry
2. Run `terraform plan` and `terraform apply`
3. Update Cloud Run service configurations

The naive approach — creating a service account, downloading a JSON key, and storing it as a GitHub Actions secret — is common but creates a persistent, long-lived credential that can be leaked through log output, compromised secret storage, or repository forks.

---

## Decision

**GitHub OIDC with GCP Workload Identity Federation (WIF). No service account keys anywhere.**

### How it works

1. GitHub Actions generates a short-lived OIDC JWT for each workflow run. The JWT contains claims about the repository, branch, and workflow.
2. GCP's Workload Identity Federation endpoint validates the JWT against GitHub's OIDC discovery URL.
3. GCP issues a short-lived access token (1-hour TTL) scoped to a specific service account.
4. The access token is used for the duration of the job and automatically expires.

### GCP setup (bootstrapped once, outside Terraform)

```bash
# Create the Workload Identity Pool
gcloud iam workload-identity-pools create "github-actions" \
  --location="global" \
  --display-name="GitHub Actions"

# Create the OIDC provider within the pool
gcloud iam workload-identity-pools providers create-oidc "github" \
  --location="global" \
  --workload-identity-pool="github-actions" \
  --issuer-uri="https://token.actions.githubusercontent.com" \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.ref=assertion.ref" \
  --attribute-condition="assertion.repository=='your-org/messaging-platform'"

# Allow only the main branch to impersonate the deployer SA
gcloud iam service-accounts add-iam-policy-binding \
  "{env}-cicd-deployer@{project}.iam.gserviceaccount.com" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/{project_number}/locations/global/workloadIdentityPools/github-actions/attribute.ref/refs/heads/main"
```

### GitHub secrets required (per environment)

| Secret | Value |
|---|---|
| `GCP_WIF_PROVIDER_{ENV}` | `projects/{number}/locations/global/workloadIdentityPools/github-actions/providers/github` |
| `GCP_DEPLOYER_SA_{ENV}` | `{env}-cicd-deployer@{project}.iam.gserviceaccount.com` |
| `GCP_PROJECT_{ENV}` | Project ID (used for image URIs) |

---

## Alternatives Considered

### Option A: Service account JSON keys in GitHub secrets

Create a service account, export a JSON key, store it as a GitHub Actions secret.

**Rejected because:**
- JSON keys are long-lived credentials (they don't expire). If the secret is leaked (via log output, a compromised GitHub account, or a repository fork), the attacker has persistent GCP access until the key is manually rotated.
- Key rotation requires coordination between GCP and GitHub — it's operationally burdensome enough that teams often defer it.
- Service account keys are flagged as a finding by most cloud security scanners (tfsec, Forseti, Security Command Center).
- GitHub's own security guidance recommends OIDC over static credentials.

### Option B: A single WIF configuration for all environments

Use one WIF pool and allow all branches to authenticate.

**Rejected because:** We want branch-level isolation. PRs from feature branches should be able to run `plan` but not `apply`. The `attribute.ref` condition in the WIF binding restricts `apply` to the main branch, preventing a PR from deploying to production even if a reviewer approves the workflow run.

### Option C: Impersonation chain (GitHub → hub SA → per-env SA)

Maintain one WIF-bound "hub" SA that can impersonate per-environment deployer SAs.

**Considered but deferred:** This is useful at scale (reduces the number of WIF bindings) but adds a hop to every deployment and complicates audit logs. The current approach (one WIF provider per environment) is simpler and auditable. Revisit when the number of environments exceeds five.

---

## Trade-offs

| Concern | WIF (chosen) | JSON keys |
|---|---|---|
| Credential lifetime | ~1 hour (auto-expiry) | Until manually rotated |
| Leak impact | Zero — token expired by the time attacker acts | Full access until rotated |
| Setup complexity | One-time, moderate | Low |
| Key rotation | Not applicable | Manual, operationally burdensome |
| Audit trail | Per-job entries in GCP Audit Logs | All actions under same key |
| Branch isolation | Yes (via attribute conditions) | No (unless separate keys per branch) |

---

## Consequences

- WIF infrastructure must be bootstrapped manually before the first pipeline run (it can't be managed by the same Terraform that it authenticates).
- The `attribute.repository` condition in the WIF provider must be updated if the repository is renamed or transferred.
- If a GitHub Actions runner is compromised, the blast radius is limited to the 1-hour token window, not indefinite.
- Per-environment WIF providers allow tighter audit trails: Cloud Audit Logs show exactly which GitHub Actions run (with run ID) triggered which GCP API call.
