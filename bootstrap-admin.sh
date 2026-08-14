#!/bin/sh
# Create the operator's admin account on first boot.
#
# Documenso only lets a verified email sign in, and verification arrives by
# email — so a fresh deployment with no SMTP transport has no way into its own
# admin. This registers DOCUMENSO_ADMIN_EMAIL through the app's own signup API
# (which is what builds the personal organisation, groups and team behind an
# account) and then marks that one row verified and ADMIN.
#
# Idempotent: a second boot finds the account already registered and the SQL
# update matches nothing.
set -eu

log() { printf '[bootstrap-admin] %s\n' "$*"; }

PORT="${PORT:-3000}"
DOCUMENSO_ADMIN_NAME="${DOCUMENSO_ADMIN_NAME:-Admin}"
DATABASE_URL="${NEXT_PRIVATE_DIRECT_DATABASE_URL:-${NEXT_PRIVATE_DATABASE_URL:-}}"

export HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
export SIGNUP_URL="http://127.0.0.1:${PORT}/api/auth/email-password/signup"
export DOCUMENSO_ADMIN_NAME

if [ -z "${DATABASE_URL}" ]; then
  log "no database URL in the environment - skipping"
  exit 0
fi

# The address is interpolated into SQL below; refuse anything that could end the
# string literal rather than trying to escape it.
case "${DOCUMENSO_ADMIN_EMAIL}" in
  *"'"* | *'\'* | *' '* | *'"'*)
    log "DOCUMENSO_ADMIN_EMAIL contains characters that are not valid in an address - skipping"
    exit 0
    ;;
esac

attempt=0
until node -e 'fetch(process.env.HEALTH_URL).then((r) => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))' 2>/dev/null; do
  attempt=$((attempt + 1))

  if [ "${attempt}" -ge 150 ]; then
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

# Verified because there is no mail transport to verify through, ADMIN because
# somebody has to be able to reach /admin on a fresh instance.
printf '%s\n' "UPDATE \"User\" SET \"emailVerified\" = NOW(), roles = ARRAY['ADMIN','USER']::\"Role\"[] WHERE lower(email) = lower('${DOCUMENSO_ADMIN_EMAIL}') AND (\"emailVerified\" IS NULL OR NOT ('ADMIN' = ANY(roles)));" \
  | npx prisma db execute --url "${DATABASE_URL}" --stdin \
  && log "admin account is verified and promoted" \
  || log "could not promote the admin account - see the error above"
