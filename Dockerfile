# Documenso for Railway.
#
# Upstream's published image is complete except for two things a Railway
# template cannot ask its user to supply by hand:
#
#   1. A PKCS#12 signing certificate. Documenso ships none and refuses to seal
#      a document without one, so the entrypoint generates a self-signed one on
#      first boot and keeps it on the volume.
#   2. A usable first account. Sign-in requires a verified email, which needs a
#      working SMTP transport, which a fresh deployment does not have — so the
#      entrypoint creates the operator's admin account through the app's own
#      signup API and marks it verified.
#
# Both steps stand aside the moment the operator supplies their own certificate
# or account, and nothing here changes the application itself.

FROM documenso/documenso:latest

# The upstream image drops to uid 1001. Railway mounts its volume as root, so
# the entrypoint starts as root (RAILWAY_RUN_UID=0), fixes the mount, and then
# hands the server back to the image's own user.
USER root

COPY entrypoint.sh /usr/local/bin/railway-entrypoint.sh
COPY bootstrap-admin.sh /usr/local/bin/railway-bootstrap-admin.sh

RUN chmod +x /usr/local/bin/railway-entrypoint.sh /usr/local/bin/railway-bootstrap-admin.sh \
    && mkdir -p /opt/documenso /home/nodejs \
    && chown -R 1001:1001 /opt/documenso /home/nodejs

WORKDIR /app/apps/remix

EXPOSE 3000

ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
