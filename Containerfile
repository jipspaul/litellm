# Containerfile — LiteLLM Proxy with GitHub Copilot support
# Compatible with both Podman and Docker.
# Build: podman build -t litellm-proxy .
# Run standalone: podman run -p 4000:4000 --env-file .env litellm-proxy

FROM docker.io/python:3.11-slim

# Metadata
LABEL org.opencontainers.image.title="LiteLLM Proxy"
LABEL org.opencontainers.image.description="LiteLLM AI Gateway with GitHub Copilot support"
LABEL org.opencontainers.image.source="https://github.com/BerriAI/litellm"

# Create a non-root user for security
RUN groupadd --gid 1001 litellm && \
    useradd --uid 1001 --gid litellm --shell /bin/bash --create-home litellm

WORKDIR /app

# Install system dependencies (curl for healthcheck, nodejs+npm for Prisma CLI)
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    nodejs \
    npm \
    && rm -rf /var/lib/apt/lists/*

# Install LiteLLM with proxy support and PostgreSQL driver
RUN pip install --no-cache-dir \
    'litellm[proxy]>=1.55.0' \
    'psycopg2-binary>=2.9' \
    'prisma>=0.13'

# Generate Prisma client (runs as root, writes to site-packages) then patch the
# hardcoded /root/.cache paths in the generated client.py to use /home/litellm/.cache
# so the binary is found when the container runs as the litellm user (uid 1001).
RUN prisma generate --schema /usr/local/lib/python3.11/site-packages/litellm/proxy/schema.prisma && \
    sed -i 's|/root/\.cache/prisma-python|/home/litellm/.cache/prisma-python|g' \
        /usr/local/lib/python3.11/site-packages/prisma/client.py

# Copy config into the image (can be overridden via volume mount at runtime)
COPY --chown=litellm:litellm litellm_config.yaml /app/config.yaml

# GitHub Copilot stores OAuth tokens locally; mount a volume here to persist them
# across container restarts: -v copilot-tokens:/home/litellm/.config
RUN mkdir -p /home/litellm/.config && chown litellm:litellm /home/litellm/.config

# Switch to the runtime user and pre-download the Prisma query engine binary.
# Because BINARY_PATHS now references /home/litellm/.cache, the fetch lands in
# the right place and is available when the proxy starts.
#
# prisma py fetch only installs the Prisma CLI npm package (ships the library
# engine .so.node). We also need the standalone query-engine binary, which
# prisma-client-py looks for at:
#   binary_cache_dir/prisma-query-engine-<platform>          (global path)
# OR as resolved from BINARY_PATHS (which lists query-engine-<target> paths).
#
# We use @prisma/fetch-engine (bundled in the npm cache) to download the
# standalone binary for debian-openssl-3.0.x, which is compatible with this
# OS (debian trixie ships OpenSSL 3.5.x but 3.0.x binaries run fine).
# PRISMA_BINARY_PLATFORM tells prisma-client-py to resolve BINARY_PATHS using
# this target, pointing at the downloaded binary.
USER litellm
RUN prisma py fetch && \
    BINARY_DIR="$(python3 -c 'from prisma._config import config; print(config.binary_cache_dir)')" && \
    cd "$BINARY_DIR" && \
    node -e "const {download}=require('@prisma/fetch-engine'); download({binaries:{'query-engine':process.cwd()},binaryTargets:['debian-openssl-3.0.x'],version:'$(python3 -c "from prisma._config import config; print(config.expected_engine_version)")'}).then(()=>console.log('Done')).catch(e=>{console.error(e);process.exit(1)});" && \
    mkdir -p "$BINARY_DIR/node_modules/prisma" && \
    cp "$BINARY_DIR/query-engine-debian-openssl-3.0.x" \
       "$BINARY_DIR/node_modules/prisma/query-engine-debian-openssl-3.0.x" && \
    chmod +x "$BINARY_DIR/node_modules/prisma/query-engine-debian-openssl-3.0.x"

# Tell prisma-client-py to use the debian-openssl-3.0.x binary at runtime
ENV PRISMA_BINARY_PLATFORM=debian-openssl-3.0.x

# LiteLLM admin UI credentials.
# UI_PASSWORD falls back to LITELLM_MASTER_KEY if unset, but setting it
# explicitly avoids having to remember the master key to log in.
# Override at runtime with: -e UI_USERNAME=... -e UI_PASSWORD=...
ENV UI_USERNAME=admin
ENV UI_PASSWORD=admin

EXPOSE 4000

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD curl -f http://localhost:4000/health/liveliness || exit 1

ENTRYPOINT ["litellm"]
CMD ["--config", "/app/config.yaml", "--port", "4000", "--host", "0.0.0.0"]
