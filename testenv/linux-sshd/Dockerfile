# Throwaway test server. Never use this image for anything real.
FROM alpine:3.22
RUN apk add --no-cache openssh sudo docker-cli python3
COPY server-setup/ /opt/setup/
COPY testenv/linux-sshd/entrypoint.sh /entrypoint.sh
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]
