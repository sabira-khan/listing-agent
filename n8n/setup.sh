#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[ -f .env ] || { echo "Copy .env.example to .env and fill it in first."; exit 1; }
set -a; . ./.env; set +a
: "${LISTING_AGENT_ADMIN_PASSWORD:?set LISTING_AGENT_ADMIN_PASSWORD in n8n/.env}"
: "${APPROVAL_WEBHOOK_SECRET:?set APPROVAL_WEBHOOK_SECRET in n8n/.env}"

docker compose up -d
until docker compose exec -T n8n wget -qO- http://localhost:5678/healthz >/dev/null 2>&1; do sleep 2; done

creds=$(node -e '
const e = process.env
const list = [
  { id: "LaHookSecret0001", name: "Listing agent webhook secret", type: "httpHeaderAuth", data: { name: "X-Listing-Agent-Secret", value: e.APPROVAL_WEBHOOK_SECRET } },
  { id: "LaAdminBasic0001", name: "Listing agent admin", type: "httpBasicAuth", data: { user: "n8n", password: e.LISTING_AGENT_ADMIN_PASSWORD } },
  { id: "LaSmtpAccount001", name: "SMTP", type: "smtp", data: { host: e.SMTP_HOST || "mailpit", port: Number(e.SMTP_PORT || 1025), user: e.SMTP_USER || "", password: e.SMTP_PASSWORD || "", secure: false, disableStartTls: !e.SMTP_USER } }
]
list.push({ id: "LaTwilioAcct0001", name: "Twilio", type: "twilioApi", data: { authType: "authToken", accountSid: e.TWILIO_ACCOUNT_SID || "", authToken: e.TWILIO_AUTH_TOKEN || "" } })
process.stdout.write(JSON.stringify(list))
')
printf '%s' "$creds" | docker compose exec -T n8n sh -c 'umask 077; cat > /tmp/creds.json && n8n import:credentials --input=/tmp/creds.json; rm -f /tmp/creds.json'
docker compose exec -T n8n n8n import:workflow --input=/workflows/listing-approval.json
docker compose exec -T n8n n8n publish:workflow --id=LstApprovalFlow1 | tee /dev/stderr | grep -qi "cannot publish\|failed" && { echo "Publishing the workflow failed."; exit 1; }

echo
echo "n8n:     http://localhost:5678"
echo "Mailbox: http://localhost:8025"
echo "In the listing agent's .env set:"
echo "  APPROVAL_WEBHOOK_URL=http://localhost:5678/webhook/listing-approval"
echo "  APPROVAL_WEBHOOK_SECRET=<the same secret>"
echo "  ADMIN_PASSWORD=<the same password>"
