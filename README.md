# Documenso on Railway

[Documenso](https://github.com/documenso/documenso) is an open-source document
signing platform — a self-hosted alternative to DocuSign. This repository wraps
the official `documenso/documenso` image with the two pieces of first-boot work
a Railway deployment cannot ask its operator to do by hand.

## What this image adds

**A signing certificate.** Documenso seals every completed document with a
PKCS#12 certificate and ships none in its image, so a stock deployment starts
happily and then fails at the moment a document is signed. `entrypoint.sh`
generates a self-signed certificate on first boot, stores it on the service's
volume at `/opt/documenso/cert.p12`, and proves it opens before starting the
server. The passphrase is derived from `NEXT_PRIVATE_ENCRYPTION_KEY` — already
required, already stable — so the deployment needs no extra variable.

Bring your own certificate instead by setting
`NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS` (base64 of a `.p12`) together with
`NEXT_PRIVATE_SIGNING_PASSPHRASE`; generation is then skipped entirely. A
self-signed certificate is cryptographically sound but unknown to Adobe's trust
list, so readers show *signature validity unknown* — fine for internal use, and
the reason a production instance should supply a real one.

**An admin account.** Documenso only allows a verified email to sign in, and
verification arrives by email, so a fresh instance with no SMTP transport is
unreachable. When `DOCUMENSO_ADMIN_EMAIL` and `DOCUMENSO_ADMIN_PASSWORD` are
set, `bootstrap-admin.sh` waits for `/api/health`, registers that account
through the app's own signup API, and marks the row verified and `ADMIN`. It is
idempotent, and does nothing at all when the variables are absent.

## Variables this image adds

| Variable | Default | Purpose |
|---|---|---|
| `DOCUMENSO_ADMIN_EMAIL` | — | Bootstrap admin address. Bootstrap is skipped when unset. |
| `DOCUMENSO_ADMIN_PASSWORD` | — | Bootstrap admin password. |
| `DOCUMENSO_ADMIN_NAME` | `Admin` | Display name for that account. |
| `DOCUMENSO_CERT_DIR` | `/opt/documenso` | Where the generated certificate is kept. Mount the volume here. |
| `DOCUMENSO_SIGNING_CERT_NAME` | `Documenso` | Common name on the generated certificate. |
| `DOCUMENSO_SIGNING_CERT_ORG` | `Documenso Self-Hosted` | Organisation on the generated certificate. |

Everything else is upstream's; see
[the environment reference](https://docs.documenso.com/docs/self-hosting/configuration/environment).

## Railway notes

- Set `RAILWAY_RUN_UID=0`. The entrypoint needs root only to chown the volume
  mount, then hands the server to the image's own uid 1001.
- Health check `/api/health`; the app listens on `PORT` (3000).
- `NEXT_PRIVATE_SIGNING_PASSPHRASE` must not change after the certificate is
  generated, or the certificate can no longer be opened. The entrypoint warns
  when that has happened.
