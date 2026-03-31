# ADR-002: IAM Strategy and Service Account Design

**Status:** Accepted  
**Date:** 2026-03-31

---

## Context

The platform runs multiple services (public API, private worker) in a multi-tenant environment. A security breach or misconfiguration in one service should not grant lateral access to other services or infrastructure components. We also need a CI/CD identity for deployments that has enough access to update services but cannot read production secrets or bypass runtime access controls.

GCP IAM offers several granularity levels: project-level roles, resource-level bindings, and custom roles. The temptation is to use broad project-level roles (e.g. `roles/editor`) for simplicity. We explicitly rejected this approach.

---

## Decision

**One service account per service, with minimum required permissions, bound at the resource level where possible.**

### Service Accounts

| Account | Purpose | Key permissions |
|---|---|---|
| `{env}-api-sa` | Public API Cloud Run runtime | Pub/Sub publish (topic-level), Cloud SQL client, Secret Accessor (db-password only), logging, tracing |
| `{env}-worker-sa` | Message worker runtime | Pub/Sub subscriber (subscription-level), Cloud SQL client, Secret Accessor (db-password + carrier-key), GCS objectCreator (DLQ), logging, tracing |
| `{env}-cicd-deployer` | GitHub Actions deployments | Cloud Run developer, Artifact Registry writer, serviceAccountUser on runtime SAs |

### Custom Role: `{env}_message_publisher`

The built-in `roles/pubsub.publisher` grants publish access to **all** topics in the project. We define a custom role with only `pubsub.topics.publish` and bind it at the topic resource level. This means a compromised API service account can publish to the messages topic but cannot publish to the DLQ topic, subscribe to any subscription, or interact with any other Pub/Sub resource.

### Secret Manager bindings

Secrets are bound at the individual secret resource level, not at the project level:
- API service: `db-password` only
- Worker service: `db-password` + `carrier-api-key` + `redis-auth`
- CI/CD deployer: no secret access (deliberately)

This prevents the CI/CD pipeline from exfiltrating production credentials even if the deployer SA is compromised.

---

## Alternatives Considered

### Option A: Shared runtime service account

Use one `{env}-runtime-sa` for both the API and worker.

**Rejected because:** A compromised API service (which has a public attack surface) would immediately grant full worker permissions, including the carrier API key. The principle of least privilege requires isolation at the workload boundary.

### Option B: Project-level role bindings

Bind `roles/pubsub.editor` at the project level instead of resource-level bindings.

**Rejected because:** Project-level bindings grant access to all resources of that type. If a new Pub/Sub topic is created (e.g. for a different service or tenant), the existing service accounts would automatically have access to it. Resource-level bindings are explicit opt-in; project-level bindings are implicit opt-in.

### Option C: Workload Identity with KSA (GKE pattern)

Not applicable — we're using Cloud Run, not GKE. Cloud Run natively uses service accounts as the workload identity.

---

## Trade-offs

| Concern | This approach |
|---|---|
| Security posture | Strong — blast radius of any single compromise is limited |
| Terraform verbosity | Higher — more `google_*_iam_member` resources |
| Operational simplicity | Medium — more SAs to rotate if keys were used (but we use WIF, not keys) |
| Auditability | High — Cloud Audit Logs show exactly which SA accessed which resource |

---

## Consequences

- Adding a new service requires: new SA in `iam/main.tf`, resource-level bindings in the relevant module (not in the IAM module), update to the CI/CD deployer's `serviceAccountUser` list.
- The CI/CD deployer cannot read secrets, preventing `terraform output -raw db_password` from leaking credentials in pipeline logs.
- The `{env}_message_publisher` custom role ID must be updated if the environment name contains hyphens (replaced with underscores for valid role ID syntax).
