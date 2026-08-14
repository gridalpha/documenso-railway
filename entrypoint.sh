#!/bin/sh
# Prepare the signing certificate, kick off the admin bootstrap, then hand the
# container back to Documenso's own start script as uid 1001.
set -eu

log() { printf '[railway-entrypoint] %s\n' "$*"; }

APP_USER=nodejs
APP_UID=1001
APP_GID=1001

CERT_DIR="${DOCUMENSO_CERT_DIR:-/opt/documenso}"

: "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH:=${CERT_DIR}/cert.p12}"
export NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH

# The passphrase has to survive restarts or the stored certificate can never be
# opened again, and `${{secret()}}` is re-evaluated per read on a live service.
# Deriving it from the encryption key — which is already required and already
# stable — keeps it fixed without adding a variable the deployer has to invent.
if [ -z "${NEXT_PRIVATE_SIGNING_PASSPHRASE:-}" ]; then
  if [ -z "${NEXT_PRIVATE_ENCRYPTION_KEY:-}" ]; then
    log "NEXT_PRIVATE_ENCRYPTION_KEY is required"
    exit 1
  fi

  NEXT_PRIVATE_SIGNING_PASSPHRASE="$(printf '%s' "${NEXT_PRIVATE_ENCRYPTION_KEY}" | openssl dgst -sha256 | awk '{ print $NF }')"
  export NEXT_PRIVATE_SIGNING_PASSPHRASE
  log "signing passphrase derived from NEXT_PRIVATE_ENCRYPTION_KEY"
fi

if [ -n "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS:-}" ]; then
  log "using the certificate supplied in NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS"
else
  mkdir -p "$(dirname "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}")"

  if [ -s "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}" ]; then
    log "signing certificate found at ${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}"
  else
    log "generating a self-signed signing certificate at ${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}"

    tmp="$(mktemp -d)"

    openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
      -keyout "${tmp}/key.pem" -out "${tmp}/cert.pem" \
      -subj "/CN=${DOCUMENSO_SIGNING_CERT_NAME:-Documenso}/O=${DOCUMENSO_SIGNING_CERT_ORG:-Documenso Self-Hosted}" \
      >/dev/null 2>&1

    openssl pkcs12 -export \
      -inkey "${tmp}/key.pem" -in "${tmp}/cert.pem" \
      -name "${DOCUMENSO_SIGNING_CERT_NAME:-Documenso}" \
      -passout env:NEXT_PRIVATE_SIGNING_PASSPHRASE \
      -out "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}"

    rm -rf "${tmp}"
  fi

  # A certificate the app cannot open is worse than none at all: signing fails
  # per document, long after the deployment went green. Prove it opens here.
  if openssl pkcs12 -in "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}" \
      -passin env:NEXT_PRIVATE_SIGNING_PASSPHRASE -nokeys -noout >/dev/null 2>&1; then
    log "signing certificate opens with the configured passphrase"
  else
    log "WARNING: ${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH} does not open with the configured passphrase."
    log "WARNING: the passphrase changed after the certificate was created - restore the old"
    log "WARNING: NEXT_PRIVATE_SIGNING_PASSPHRASE, or delete the file to generate a new certificate."
  fi

  chmod 600 "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH}"
fi

if [ "$(id -u)" = "0" ]; then
  chown -R "${APP_UID}:${APP_GID}" "${CERT_DIR}" 2>/dev/null || true
fi

if [ -n "${DOCUMENSO_ADMIN_EMAIL:-}" ] && [ -n "${DOCUMENSO_ADMIN_PASSWORD:-}" ]; then
  # Waits for the server this entrypoint is about to exec, so it has to run
  # alongside it rather than before it.
  /usr/local/bin/railway-bootstrap-admin.sh &
fi

if [ "$(id -u)" = "0" ]; then
  # `su` on BusyBox refuses an account whose shell is nologin, and npm needs a
  # writable HOME, so both are set explicitly.
  export HOME="/home/${APP_USER}"
  log "starting Documenso as ${APP_USER} (uid ${APP_UID})"
  exec su -s /bin/sh -p "${APP_USER}" -c 'id; exec sh start.sh'
fi

log "starting Documenso as uid $(id -u)"
exec sh start.sh
