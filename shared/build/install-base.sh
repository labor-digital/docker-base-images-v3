#!/usr/bin/env bash
# Build-time OS setup shared by every stack (Debian based official images):
# locales (en_US, de_DE, C.UTF-8), timezone Europe/Berlin and the Doppler CLI from its signed apt repository.
#
#   install-base.sh [extra apt packages...]     # DOPPLER_VERSION must be set (comes from docker-bake.hcl)
#
# Run from a bind mount (RUN --mount=type=bind,from=shared-build,...), so the script never ends up in the image.
set -euo pipefail

: "${DOPPLER_VERSION:?DOPPLER_VERSION is not set, build through docker buildx bake}"

apt-get update
apt-get install -y --no-install-recommends ca-certificates curl gnupg locales "$@"

sed -i -E 's/^# *(en_US.UTF-8|de_DE.UTF-8) UTF-8/\1 UTF-8/' /etc/locale.gen
locale-gen
ln -sf /usr/share/zoneinfo/Europe/Berlin /etc/localtime
echo "Europe/Berlin" > /etc/timezone

curl -fsSL --retry 3 --proto "=https" 'https://packages.doppler.com/public/cli/gpg.DE2A7741A397C129.key' \
  | gpg --dearmor -o /usr/share/keyrings/doppler-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/doppler-archive-keyring.gpg] https://packages.doppler.com/public/cli/deb/debian any-version main" \
  > /etc/apt/sources.list.d/doppler-cli.list
apt-get update
apt-get install -y --no-install-recommends "doppler=${DOPPLER_VERSION}"

apt-get purge -y --auto-remove gnupg
rm -rf /var/lib/apt/lists/*
