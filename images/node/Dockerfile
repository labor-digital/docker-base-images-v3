# syntax=docker/dockerfile:1
# One Dockerfile for every Node LTS line. The line (upstream tag + digest) comes from docker-bake.json.
# Always build through bake (docker buildx bake node22-base): it passes NODE_IMAGE, DOPPLER_VERSION and the shared contexts.
ARG NODE_IMAGE

# ===================================================
# base: what runs in production
# ===================================================
FROM ${NODE_IMAGE} AS base

# Pinned in docker-bake.hcl, like every other version
ARG DOPPLER_VERSION

LABEL org.opencontainers.image.vendor="LABOR.digital" \
      org.opencontainers.image.source="https://github.com/labor-digital/docker-base-images-v3" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.description="LABOR.digital Node.js base image"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV TERM=xterm \
    LANG=en_US.UTF-8 \
    LANGUAGE=en_US.UTF-8 \
    TZ=Europe/Berlin \
    NODE_ENV=production \
    DEFAULT_OWNER=node:node

EXPOSE 8000

# Locales, timezone and Doppler (shared with every stack)
RUN --mount=type=bind,from=shared-build,target=/tmp/shared-build /tmp/shared-build/install-base.sh

# "shared" is a bake named context (shared/rootfs), not a stage: it is meant to be copied whole
# hadolint ignore=DL3022,DL3067
COPY --from=shared / /
COPY rootfs/ /

RUN chmod +x /opt/*.sh /root/bashrc-stack.sh \
    && . /root/.bashrc \
    && ensure_dir /var/www/html_data \
    && ensure_dir /var/www/html \
    && ensure_dir /var/www/logs

WORKDIR /var/www/html

CMD ["doppler", "run", "--", "/opt/bootstrap.sh"]

# ===================================================
# dev: local development and CI (npm ci / build steps)
# ===================================================
FROM base AS dev

ENV NODE_ENV=development

# sudo is required by the npm wrapper in /root/bashrc-dev.sh (runs npm as the node user)
RUN apt-get update \
    && apt-get install -y --no-install-recommends sudo vim nano git \
    && rm -rf /var/lib/apt/lists/* \
    && npm install -g nodemon@3.1.14 npm-check-updates@23.1.1 \
    && npm cache clean --force

# "shared-dev" is a bake named context (shared/rootfs-dev), copied whole like "shared"
# hadolint ignore=DL3022,DL3067
COPY --from=shared-dev / /
COPY rootfs-dev/ /

RUN chmod +x /root/bashrc-dev.sh /opt/dev/*.sh

ENV WRITE_PERMISSION_MARKERS=1
