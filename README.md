# documenso-railway

A wrapper image around [Documenso](https://github.com/documenso/documenso) for
Railway. It is `documenso/documenso:latest` plus one boot step.

## Why it exists

Documenso digitally signs every completed document with an X.509 keystore
(`.p12`) and does not ship one. Without it the app starts normally, serves the
whole UI, and fails at the last step of every envelope. The upstream answer is
"run these four `openssl` commands and mount the result", which a one-click
deployment has no way to do — and a keystore is generated, not typed, so it
cannot be a deploy-time variable either.

`entrypoint.sh` creates one on first boot and reuses it afterwards:

- writes a self-signed keystore to `NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH`
  (default `/opt/documenso/cert.p12`), which should be on a Railway volume so it
  survives redeploys;
- opens the existing keystore with the configured passphrase on every later boot
  and reuses it — regenerating only when the passphrase no longer matches, in
  which case the old file is kept alongside rather than deleted;
- derives a stable passphrase from `NEXT_PRIVATE_ENCRYPTION_KEY` when
  `NEXT_PRIVATE_SIGNING_PASSPHRASE` is empty, so the deployment is never left
  with an unopenable keystore;
- takes ownership of the mounted volume as root, then drops back to the image's
  own `nodejs` user (uid 1001) before Documenso starts.

Set `NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS` to a base64-encoded `.p12` to use
a certificate from a real CA instead; the entrypoint then generates nothing.

## The first account

Documenso will not sign a user in until their email is verified, and the
verification link arrives by email — so a fresh deployment would otherwise hand
its owner a login screen and an inbox to go hunting through.
`bootstrap-admin.sh` runs once the app answers its own health check: it
registers `DOCUMENSO_ADMIN_EMAIL` through Documenso's own signup API — which is
what builds the personal organisation, team and groups behind an account — and
then marks that single row verified and `ADMIN`. A later boot finds the account
already registered and changes nothing.

The entrypoint also defaults `NEXT_PRIVATE_ALLOWED_SIGNUP_DOMAINS` to the domain
of that address, so an instance on a public URL does not accept registrations
from the whole internet. Override it to widen the list, or set
`NEXT_PUBLIC_DISABLE_SIGNUP=true` to close registration entirely once the owner
has their account. Neither affects document recipients: they sign through a
tokenised link and never create an account.

## Variables it reads

| Variable | Default | Purpose |
| --- | --- | --- |
| `NEXT_PRIVATE_SIGNING_LOCAL_FILE_PATH` | `/opt/documenso/cert.p12` | Where the keystore lives |
| `NEXT_PRIVATE_SIGNING_PASSPHRASE` | derived from `NEXT_PRIVATE_ENCRYPTION_KEY` | Keystore passphrase |
| `NEXT_PRIVATE_SIGNING_LOCAL_FILE_CONTENTS` | — | Base64 `.p12`; disables generation |
| `NEXT_PRIVATE_SIGNING_TRANSPORT` | `local` | Anything else disables generation |
| `DOCUMENSO_CERT_CN` | `$RAILWAY_PUBLIC_DOMAIN` | Certificate common name |
| `DOCUMENSO_CERT_ORG` | `Documenso Self-Hosted` | Certificate organisation |
| `DOCUMENSO_CERT_DAYS` | `3650` | Certificate validity |
| `DOCUMENSO_ADMIN_EMAIL` | — | Owner account created on first boot |
| `DOCUMENSO_ADMIN_PASSWORD` | — | Password for that account |
| `DOCUMENSO_ADMIN_NAME` | `Admin` | Display name for that account |

Every other variable belongs to Documenso itself and is documented in the
[self-hosting reference](https://docs.documenso.com/docs/self-hosting/configuration/environment).

## Upgrading

The base image is tracked at `latest`. Redeploying the service rebuilds against
whatever Documenso has published; nothing in this repo pins a version.
