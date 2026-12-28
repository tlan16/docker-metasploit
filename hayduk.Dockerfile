# syntax=docker/dockerfile:1

# ---- stage 1: fetch + verify the published arm64 release ------------
FROM debian:bookworm-slim AS fetch
ARG HAYDUK_VERSION=1.5.0
ARG TARGETARCH=arm64
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /dl
RUN set -eu; \
    base="https://github.com/jolovicdev/hayduk/releases/download/v${HAYDUK_VERSION}"; \
    f="hayduk_${HAYDUK_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    curl -fsSLO "$base/$f" && curl -fsSLO "$base/SHA256SUMS"; \
    grep " $f\$" SHA256SUMS | sha256sum -c -; \
    tar -xzf "$f"; \
    b=$(find . -maxdepth 3 -type f -name hayduk | head -n1); \
    install -Dm0755 "$b" /out/hayduk; \
    install -d -o 65534 -g 65534 /out/data

# ---- stage 2: runtime - scratch, single COPY layer ------------------
FROM scratch AS runtime
COPY --from=fetch /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=fetch /out/hayduk /usr/local/bin/hayduk
COPY --from=fetch --chown=65534:65534 /out/data /data

ENV HOME=/data
USER 65534:65534
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/hayduk"]

