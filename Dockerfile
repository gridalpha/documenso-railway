# Thin wrapper around the official Documenso image.
#
# The published image is complete except for one thing a Railway template cannot
# hand it: the X.509 signing certificate. Documenso signs every completed
# document with a .p12 keystore and ships without one, so an unmodified image
# starts cleanly and then fails every signature with "No certificate found for
# local signing". A keystore is generated, not typed, so it cannot be a template
# variable — the entrypoint below creates one on the mounted volume at boot.
#
# Nothing else about the upstream image is changed: the original start script
# still runs, as the original unprivileged user.

FROM documenso/documenso:latest

USER root

COPY entrypoint.sh /usr/local/bin/railway-entrypoint.sh
COPY bootstrap-admin.sh /usr/local/bin/bootstrap-admin.sh
RUN chmod 0755 /usr/local/bin/railway-entrypoint.sh /usr/local/bin/bootstrap-admin.sh

ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
