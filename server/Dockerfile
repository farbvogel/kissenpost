FROM rust:1-bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends cmake && rm -rf /var/lib/apt/lists/*
WORKDIR /src
# Abhängigkeiten zuerst bauen, damit spätere Builds schnell sind
# Cargo.lock ist Pflicht (tool/pin.sh erzeugt sie): ohne festgeschriebene Versionen kein Build
COPY Cargo.toml Cargo.lock ./
RUN mkdir src && echo "fn main() {}" > src/main.rs && cargo build --release --locked && rm -rf src
COPY src ./src
COPY migrations ./migrations
RUN touch src/main.rs && cargo build --release --locked

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 10001 relay && mkdir -p /data/blobs && chown -R relay /data
COPY --from=build /src/target/release/kissenpost-relay /usr/local/bin/kissenpost-relay
USER relay
ENV RUST_LOG=info BLOB_DIR=/data/blobs
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s CMD curl -fsS http://127.0.0.1:8080/v1/health || exit 1
CMD ["kissenpost-relay"]
