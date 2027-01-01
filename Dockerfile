# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# For test deploys. The published image is the flake's (`just container`).
FROM ghcr.io/gleam-lang/gleam:v1.19.2-scratch@sha256:e4c66c370646bb35b13e9c0612dbf89d2b4f4999151f34aeab55eb5dd439dada AS gleam

# Same Erlang to build and to run
FROM erlang:28-alpine@sha256:f740493cce6e76826d4a5023810bf4b08bfc8ba9bc40accd546d80c6e782a194 AS build
# esqlite compiles SQLite
RUN apk add --no-cache build-base
COPY --from=gleam /bin/gleam /bin/gleam
WORKDIR /src
COPY gleam.toml manifest.toml ./
# Everything the build downloads, again only when gleam.toml or manifest.toml change. Exporting an
# empty module also fetches the plugins packages compile with. The real export recompiles them all
RUN gleam deps download && mkdir src && echo 'pub fn main() { Nil }' > src/gazeta.gleam \
    && gleam export erlang-shipment \
    && rm -r src build/erlang-shipment build/prod/erlang/gazeta
COPY . .
RUN --network=none REBAR_OFFLINE=1 gleam export erlang-shipment

# Finds the article in a web page. Its own stage, so pip stays out of the image
FROM erlang:28-alpine@sha256:f740493cce6e76826d4a5023810bf4b08bfc8ba9bc40accd546d80c6e782a194 AS trafilatura
RUN apk add --no-cache python3 && python3 -m venv /opt/trafilatura
COPY requirements.txt /
RUN /opt/trafilatura/bin/pip install --no-cache-dir --only-binary :all: --require-hashes -r /requirements.txt \
    && /opt/trafilatura/bin/pip uninstall --yes pip

FROM erlang:28-alpine@sha256:f740493cce6e76826d4a5023810bf4b08bfc8ba9bc40accd546d80c6e782a194
# Needs a shell: erl and entrypoint.sh are scripts
RUN apk add --no-cache python3 \
    && ln -s /opt/trafilatura/bin/trafilatura /usr/local/bin/trafilatura \
    && install -d -o 1000 -g 1000 /data
COPY --from=trafilatura /opt/trafilatura /opt/trafilatura
WORKDIR /app
COPY --from=build /src/build/erlang-shipment ./
ENV GAZETA_DATA_DIR=/data HOME=/tmp LANG=C.UTF-8
USER 1000:1000
VOLUME /data
EXPOSE 8000
ENTRYPOINT ["/app/entrypoint.sh", "run"]
