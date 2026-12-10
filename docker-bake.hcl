# Builds every image line. The lines and the upstream image of each are in docker-bake.json,
# which bake reads together with this file.
#
#   docker buildx bake --print             # show everything that would be built
#   docker buildx bake php84-base --load   # build one target locally
#   docker buildx bake node22-dev --load
#   docker buildx bake                     # build everything

variable "IMAGE" {
  default = "labordigital/docker-base-images-v3"
}

# Doppler CLI in every image (Renovate-tracked)
variable "DOPPLER_VERSION" {
  default = "3.77.1"
}

group "default" {
  targets = ["php", "node"]
}

# Shared by every stack: helpers (shared/rootfs), dev-only helpers (shared/rootfs-dev), build-time scripts (shared/build)
target "_common" {
  contexts = {
    shared       = "shared/rootfs"
    shared-dev   = "shared/rootfs-dev"
    shared-build = "shared/build"
  }
  args = { DOPPLER_VERSION = DOPPLER_VERSION }
}

target "php" {
  inherits = ["_common"]
  name     = "php${replace(v.line, ".", "")}-${stage}"
  matrix = {
    v     = PHP_VERSIONS
    stage = ["base", "dev"]
  }
  context = "images/php"
  target  = stage
  args    = { PHP_IMAGE = "${v.image}:${v.tag}@${v.digest}" }
  labels  = { "org.opencontainers.image.version" = trimsuffix(v.tag, "-apache") }
  # php8.4 / php84 move with every patch, php-8.4.28 never changes once published
  tags = [
    for t in ["php${v.line}", "php${replace(v.line, ".", "")}", "php-${trimsuffix(v.tag, "-apache")}"] :
    "${IMAGE}:${t}${stage == "dev" ? "-dev" : ""}"
  ]
}

target "node" {
  inherits = ["_common"]
  name     = "node${v.line}-${stage}"
  matrix = {
    v     = NODE_VERSIONS
    stage = ["base", "dev"]
  }
  context = "images/node"
  target  = stage
  args    = { NODE_IMAGE = "${v.image}:${v.tag}@${v.digest}" }
  labels  = { "org.opencontainers.image.version" = trimsuffix(v.tag, "-trixie-slim") }
  # node22 moves with every release of the line, node-22.23.5 never changes once published
  tags = [
    for t in ["node${v.line}", "node-${trimsuffix(v.tag, "-trixie-slim")}"] :
    "${IMAGE}:${t}${stage == "dev" ? "-dev" : ""}"
  ]
}
