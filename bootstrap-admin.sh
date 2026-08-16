#!/bin/sh
# Create the operator's account on first boot.
#
# Documenso only lets a verified email sign in, and verification arrives by
# email — so a one-click deployment would otherwise hand the deployer a login
# screen and a mailbox to go hunting through. This registers
# DOCUMENSO_ADMIN_EMAIL through the app's own signup API (which is what builds
# the personal organisation, team and groups behind an account) and then marks
# that one row verified and ADMIN.
#
# Idempotent: a second boot finds the account already registered and the SQL
# update matches nothing.
set -eu

log() { printf '[bootstrap-admin] %s\n' "$*"; }

DOCUMENSO_ADMIN_EMAIL="${DOCUMENSO_ADMIN_EMAIL:-}"
DOCUMENSO_ADMIN_PASSWORD="${DOCUMENSO_ADMIN_PASSWORD:-}"
DOCUMENSO_ADMIN_NAME="${DOCUMENSO_ADMIN_NAME:-Admin}"
PORT="${PORT:-3000}"
DATABASE_URL="${NEXT_PRIVATE_DIRECT_DATABASE_URL:-${NEXT_PRIVATE_DATABASE_URL:-}}"

if [ -z "$DOCUMENSO_ADMIN_EMAIL" ] || [ -z "$DOCUMENSO_ADMIN_PASSWORD" ]; then
  log "DOCUMENSO_ADMIN_EMAIL / DOCUMENSO_ADMIN_PASSWORD not set - skipping"
  exit 0
fi

if [ -z "$DATABASE_URL" ]; then
  log "no database URL in the environment - skipping"
  exit 0
fi

# The address is interpolated into SQL below; refuse anything that could end the
# string literal rather than trying to escape it.
case "$DOCUMENSO_ADMIN_EMAIL" in
  *"'"* | *'\'* | *' '* | *'"'*)
    log "DOCUMENSO_ADMIN_EMAIL contains characters that are not valid in an address - skipping"
    exit 0
    ;;
esac

export HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
export SIGNUP_URL="http://127.0.0.1:${PORT}/api/auth/email-password/signup"
export DOCUMENSO_ADMIN_NAME DOCUMENSO_ADMIN_EMAIL DOCUMENSO_ADMIN_PASSWORD

attempt=0
until node -e 'fetch(process.env.HEALTH_URL).then((r) => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))' 2>/dev/null; do
  attempt=$((attempt + 1))

  if [ "$attempt" -ge 150 ]; then
    log "the application did not become healthy in five minutes - giving up"
    exit 0
  fi

  sleep 2
done

log "application is healthy, registering ${DOCUMENSO_ADMIN_EMAIL}"

node -e '
const body = {
  name: process.env.DOCUMENSO_ADMIN_NAME,
  email: process.env.DOCUMENSO_ADMIN_EMAIL,
  password: process.env.DOCUMENSO_ADMIN_PASSWORD,
};

fetch(process.env.SIGNUP_URL, {
  method: "POST",
  headers: { "content-type": "application/json" },
  body: JSON.stringify(body),
})
  .then(async (res) => {
    const text = (await res.text()).slice(0, 300);
    console.log(`[bootstrap-admin] signup responded ${res.status}: ${text}`);
  })
  .catch((err) => {
    console.log(`[bootstrap-admin] signup request failed: ${err.message}`);
  });
' || log "signup request failed"

# Verified because a deployer should not have to fish a confirmation link out of
# an inbox to reach their own instance, ADMIN because somebody has to be able to
# open /admin on a fresh deployment.
printf '%s\n' "UPDATE \"User\" SET \"emailVerified\" = NOW(), roles = ARRAY['ADMIN','USER']::\"Role\"[] WHERE lower(email) = lower('${DOCUMENSO_ADMIN_EMAIL}') AND (\"emailVerified\" IS NULL OR NOT ('ADMIN' = ANY(roles)));" \
  | npx prisma db execute --url "$DATABASE_URL" --stdin \
  && log "admin account is verified and promoted" \
  || log "could not promote the admin account - see the error above"
