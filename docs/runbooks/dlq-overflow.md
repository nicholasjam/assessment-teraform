# Runbook: Dead-Letter Queue Filling Rapidly

**Severity:** SEV-2 (degraded message delivery) → SEV-1 if DLQ growth rate exceeds ingest rate  
**Alert:** `[{env}] DLQ Messages Accumulating`  
**Last reviewed:** 2026-03-31

---

## What's happening

Messages published to the `{env}-messages` Pub/Sub topic are failing processing after the maximum delivery attempts (5). Pub/Sub is forwarding them to `{env}-messages-dlq`. The private worker is not successfully processing and acknowledging messages.

**Impact:** SMS/MMS campaigns are not delivering. Messages are not lost (they're in the DLQ and also archived to GCS), but they are delayed. Customer SLAs are at risk.

---

## Step 1: Confirm the alert (< 2 min)

```bash
# How many messages are in the DLQ right now?
gcloud pubsub subscriptions describe {env}-dlq-gcs-export \
  --format="value(numUndeliveredMessages)"

# How fast is the main subscription accumulating unacked messages?
gcloud pubsub subscriptions describe {env}-worker-pull \
  --format="value(numUndeliveredMessages)"
```

If DLQ count is 0 and the alert is stale, check if the monitoring alert auto-closed. If so, this is likely a transient spike — monitor for 10 minutes and close if stable.

---

## Step 2: Check worker health (< 5 min)

**Is the worker running?**

```bash
# Are there any instances running?
gcloud run services describe {env}-worker \
  --region=us-central1 \
  --format="value(status.observedGeneration,status.conditions)"

# Check recent logs for errors
gcloud logging read \
  'resource.type="cloud_run_revision" AND resource.labels.service_name="{env}-worker" AND severity>=ERROR' \
  --limit=50 \
  --format="table(timestamp,severity,textPayload,jsonPayload.message)"
```

**Common worker failure patterns and next steps:**

| Log pattern | Likely cause | Action |
|---|---|---|
| `connection refused 5432` | Cloud SQL is unreachable | Go to Step 4: Database |
| `ECONNREFUSED redis` | Redis is unreachable | Go to Step 5: Redis |
| `carrier API 429` | Carrier rate limit hit | Go to Step 6: Carrier |
| `carrier API 5xx` | Carrier outage | Go to Step 7: Carrier outage |
| `OOMKilled` | Worker running out of memory | Scale up worker memory in Cloud Run |
| `deadline exceeded` | Worker taking too long per message | Check message payload size, go to Step 8 |
| `permission denied secretmanager` | Secret IAM misconfiguration | Check worker SA bindings |

---

## Step 3: Check for recent deployments (< 2 min)

A bad deployment is the most common cause of sudden worker failures.

```bash
# When was the last deployment?
gcloud run revisions list --service={env}-worker --region=us-central1 \
  --format="table(metadata.name,metadata.creationTimestamp,status.conditions.status)"
```

If a deployment happened in the last 30 minutes and coincides with the alert:

```bash
# Roll back to the previous revision
gcloud run services update-traffic {env}-worker \
  --region=us-central1 \
  --to-revisions={PREVIOUS_REVISION}=100
```

Monitor DLQ for 5 minutes. If it stops growing, the deployment was the cause. File a bug and investigate the bad revision.

---

## Step 4: Database unreachable

```bash
# Check Cloud SQL instance status
gcloud sql instances describe {env}-messaging-db \
  --format="value(state,backendType)"

# Check if VPC connector is healthy
gcloud compute networks vpc-access connectors describe {env}-connector \
  --region=us-central1 \
  --format="value(state)"
```

If the VPC connector is `ERROR` or `CREATING`:

```bash
# Attempt to repair by updating (no-op update triggers reconcile)
gcloud compute networks vpc-access connectors update {env}-connector \
  --region=us-central1 \
  --min-instances=2
```

If Cloud SQL is in `FAILED` state, check the Cloud SQL operations log and escalate to the infrastructure team.

---

## Step 5: Redis unreachable

```bash
# Check Memorystore instance
gcloud redis instances describe {env}-rate-limiter \
  --region=us-central1 \
  --format="value(state,statusMessage)"
```

If Redis is unavailable and the worker is hard-failing on Redis errors:
- **Short-term mitigation:** Temporarily modify the worker to degrade gracefully when Redis is unavailable (disable rate limiting, process messages directly). This trades carrier rate limit risk for message delivery continuity.
- **Escalate** to the infrastructure team to restore the Redis instance.

---

## Step 6: Carrier rate limit (429s)

If workers are receiving `429 Too Many Requests` from carrier APIs:

```bash
# Check current rate limit counters (requires Redis access)
redis-cli -h {REDIS_HOST} -p 6379 --tls -a {REDIS_AUTH} \
  KEYS "rate_limit:carrier:*"
```

**Immediate actions:**
1. Reduce the worker `max_instances` to slow down the outbound call rate:
   ```bash
   gcloud run services update {env}-worker \
     --region=us-central1 \
     --max-instances=5
   ```
2. Check if a large campaign launched. If so, coordinate with the campaign team on pacing.
3. The messages are safe in Pub/Sub — they'll be retried with exponential backoff (10s–600s).

Do not restart workers repeatedly — exponential backoff is working as designed.

---

## Step 7: Carrier outage

If carrier APIs are returning 5xx errors:

1. Check the carrier's status page.
2. Messages will continue to dead-letter after 5 attempts. **Do not replay yet** — replaying during an outage will exceed max attempts faster and fill the DLQ further.
3. Increase `max_delivery_attempts` to buy time:
   ```bash
   # This is a Terraform change — apply via CI/CD or emergency apply
   # Temporarily increase to 20 to prevent messages from being permanently dead-lettered
   ```
4. Once carrier recovers, replay messages from the DLQ (see **Replaying DLQ Messages** below).

---

## Step 8: Messages processing too slowly (deadline exceeded)

If messages are being nacked due to the 300-second ack deadline:

```bash
# Check average processing time
gcloud logging read \
  'resource.labels.service_name="{env}-worker" AND jsonPayload.processing_time_ms > 60000' \
  --limit=20
```

If a specific message payload type is slow (e.g. large MMS attachments):
- Check if GCS reads for media are timing out.
- Check if carrier API latency has increased.

---

## Replaying DLQ Messages

Once the underlying issue is resolved and workers are healthy:

```bash
# 1. Verify worker is healthy and processing messages
gcloud run services describe {env}-worker \
  --format="value(status.conditions)"

# 2. Check how many messages are in the DLQ bucket
gsutil ls -l gs://{project}-{env}-dlq-archive/{env}/dlq/ | tail -1

# 3. Option A: Replay via Pub/Sub (if messages are still in DLQ topic)
# Seek the subscription to the oldest retained timestamp to re-deliver
gcloud pubsub subscriptions seek {env}-dlq-gcs-export \
  --time="$(date -u -d '24 hours ago' +%Y-%m-%dT%H:%M:%SZ)"

# 4. Option B: Replay from GCS bucket (if messages have expired from topic)
# Download the archived JSON files, re-publish to the main topic.
# Each file is newline-delimited JSON with message data and attributes.
gsutil cp "gs://{project}-{env}-dlq-archive/{env}/dlq/*.json" ./dlq-replay/
# ... parse and republish with your replay script
```

---

## Post-Incident Actions

- [ ] Write an incident report (even for SEV-2)
- [ ] Confirm all DLQ messages were replayed successfully (check message counters)
- [ ] If it was a deployment: add the failure mode to the deployment checklist
- [ ] If it was a carrier outage: document pacing strategy in the carrier integration docs
- [ ] Consider adjusting `max_delivery_attempts` or retry backoff based on what you learned
- [ ] Check if the DLQ alert threshold needs tuning (too noisy vs. too late)

---

## Escalation Path

| Severity | Who to page |
|---|---|
| DLQ growing but worker is running | On-call engineer — follow this runbook |
| Worker completely down, can't recover in 15 min | Engineering lead + infrastructure team |
| Carrier outage confirmed | Account manager + carrier partner contact |
| Data loss suspected | Engineering lead + CTO |
