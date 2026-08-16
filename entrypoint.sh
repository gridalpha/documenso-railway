#!/bin/sh
# Prepare the signing keystore, then hand the container back to Documenso.
#
# Runs as root only long enough to take ownership of the mounted volume and
# write the keystore; the application itself starts as the image's own
# unprivileged user (uid 1001).
set -eu

APP_UID=1001
APP_GID=1001
APP_USER=nodejs
APP_DIR=/app/apps/remix

log() { printf '[railway] %s\n' "$*"; }

CERT_PATH=${NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH:-/opt/documenso/cert.p12}
CERT_DIR=$(dirname "$CERT_PATH")
CERT_DAYS=${DOCUMENSO_CERT_DAYS:-3650}
CERT_CN=${DOCUMENSO_CERT_CN:-${RAILWAY_PUBLIC_DOMAIN:-documenso.local}}
CERT_ORG=${DOCUMENSO_CERT_ORG:-Documenso Self-Hosted}

log "boot: uid=$(id -u) cert=$CERT_PATH"

# Documenso opens the keystore with NEXT_PRIVATE_SIGNING_PASSPHRASE, and a
# keystore with an empty passphrase fails to load ("Failed to get private key
# bags"). If the deployer left it blank, derive a stable passphrase from the
# encryption key — deterministic, so every restart and every replica computes
# the same one — and export it so the application opens what we just wrote.
if [ -z "${NEXT_PRIVATE_SIGNING_PASSPHRASE:-}" ]; then
  if [ -n "${NEXT_PRIVATE_ENCRYPTION_KEY:-}" ]; then
    NEXT_PRIVATE_SIGNING_PASSPHRASE=$(printf 'documenso-signing:%s' "$NEXT_PRIVATE_ENCRYPTION_KEY" | sha256sum | cut -d' ' -f1)
    export NEXT_PRIVATE_SIGNING_PASSPHRASE
    log "NEXT_PRIVATE_SIGNING_PASSPHRASE was empty - derived one from NEXT_PRIVATE_ENCRYPTION_KEY"
  else
    log "WARNING: neither NEXT_PRIVATE_SIGNING_PASSPHRASE nor NEXT_PRIVATE_ENCRYPTION_KEY is set"
  fi
fi

# A signing instance on a public URL should not accept registrations from the
# whole internet. When the deployer has expressed no opinion, restrict signup to
# the domain their own account uses — which still lets the boot-time bootstrap
# register, and still lets colleagues at the same company join.
# `NEXT_PUBLIC_DISABLE_SIGNUP=true` closes it entirely once the admin exists.
if [ -z "${NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS:-}" ] && [ -n "${DOCUMENSO_ADMIN_EMAIL:-}" ]; then
  case "$DOCUMENSO_ADMIN_EMAIL" in
    *@*)
      NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS=${DOCUMENSO_ADMIN_EMAIL#*@}
      export NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS
      log "restricting signup to $NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS (set NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS to override)"
      ;;
  esac
fi

prepare_certificate() {
  if [ -n "${NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS:-}" ]; then
    log "keystore supplied via NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS - leaving it alone"
    return 0
  fi

  if [ "${NEXT_PRIVATE_SIGNING_TRANSPORT:-local}" != "local" ]; then
    log "signing transport is ${NEXT_PRIVATE_SIGNING_TRANSPORT} - no local keystore needed"
    return 0
  fi

  if [ -z "${NEXT_PRIVATE_SIGNING_PASSPHRASE:-}" ]; then
    log "WARNING: no passphrase available - skipping keystore generation, signing will be unavailable"
    return 0
  fi

  DOCUMENSO_P12_PASS=$NEXT_PRIVATE_SIGNING_PASSPHRASE
  export DOCUMENSO_P12_PASS

  if [ -s "$CERT_PATH" ]; then
    if openssl pkcs12 -in "$CERT_PATH" -noout -passin env:DOCUMENSO_P12_PASS >/dev/null 2>&1; then
      log "existing keystore opens with the configured passphrase - reusing it"
      unset DOCUMENSO_P12_PASS
      return 0
    fi
    # The passphrase changed under an existing keystore. Keep the old file:
    # documents already signed with it stay verifiable, and losing the key
    # silently would be worse than an extra file on the volume.
    backup="$CERT_PATH.unreadable.$(date +%s)"
    log "WARNING: existing keystore does not open with the configured passphrase - moving it to $backup"
    mv "$CERT_PATH" "$backup"
  fi

  log "generating a self-signed signing keystore (CN=$CERT_CN, ${CERT_DAYS}d)"

  work=$(mktemp -d)
  openssl req -x509 -newkey rsa:2048 -nodes -days "$CERT_DAYS" -sha256 \
    -keyout "$work/key.pem" -out "$work/cert.pem" \
    -subj "/CN=$CERT_CN/O=$CERT_ORG" >/dev/null 2>&1
  openssl pkcs12 -export -out "$CERT_PATH" \
    -inkey "$work/key.pem" -in "$work/cert.pem" \
    -name "Documenso Signing" -passout env:DOCUMENSO_P12_PASS >/dev/null 2>&1
  rm -rf "$work"

  unset DOCUMENSO_P12_PASS
  log "keystore written to $CERT_PATH"
}

if [ "$(id -u)" = "0" ]; then
  mkdir -p "$CERT_DIR" "/home/$APP_USER"
  chown "$APP_UID:$APP_GID" "$CERT_DIR" "/home/$APP_USER"
  export HOME="/home/$APP_USER"

  prepare_certificate

  if [ -s "$CERT_PATH" ]; then
    chown "$APP_UID:$APP_GID" "$CERT_PATH"
    chmod 0400 "$CERT_PATH"
  fi

  cd "$APP_DIR"
  log "dropping privileges to $APP_USER and starting Documenso"
  exec su -s /bin/sh -p -c 'id; sh /usr/local/bin/bootstrap-admin.sh & exec sh start.sh' "$APP_USER"
fi

# Already unprivileged (RAILWAY_RUN_UID pinned, or run outside Railway).
log "not running as root - starting Documenso without a privilege drop"
mkdir -p "$CERT_DIR" 2>/dev/null || true
prepare_certificate
cd "$APP_DIR"
sh /usr/local/bin/bootstrap-admin.sh &
exec sh start.sh
