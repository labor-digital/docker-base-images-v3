# The single source of truth for which image lines exist and what they are built from.
#
# One row per line: { line, image, tag, digest } on ONE line. Renovate (auto lane) rewrites tag + digest,
# renovate-guard and scripts/new-versions.sh parse the same rows. Keep that format.
# A PHP line is a minor ("8.4"), a Node line is an LTS major ("22").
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

# Lines past upstream end of life whose rows new-versions.yml removed: their tags stay published but are no
# longer built. Written by scripts/new-versions.sh, one "<stack> <line>" entry per line.
variable "EOL_LINES" {
  default = [
  ]
}

# Lines to keep building past end of life (e.g. a project still needs fixes): new-versions.yml never removes
# their rows. Edited by humans only (review), one "<stack> <line>" entry per line, e.g. "php 8.2".
variable "KEEP_LINES" {
  default = [
  ]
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
    v = [
      { line = "8.2", image = "php", tag = "8.2.36-apache", digest = "sha256:b984866993ba8189f1df9f4fc4a09be9ad7603fd27b20e42a693c830f751f98d" },
      { line = "8.3", image = "php", tag = "8.3.37-apache", digest = "sha256:28e8ffe3a7265b554113c252d42f1367edcc7f2d4d925f87c31b8529e1e58fcd" },
      { line = "8.4", image = "php", tag = "8.4.28-apache", digest = "sha256:95c1a1dfaaffef4bcfee563838c50620457a3c00196c4bf5ddb66934d707fea2" },
      { line = "8.5", image = "php", tag = "8.5.13-apache", digest = "sha256:256c25149bca6639f538ece3c5dda90684409227dec546b87ca174950569b8f1" },
    ]
    stage = ["base", "dev"]
  }
  context = "images/php"
  target  = stage
  args    = { PHP_IMAGE = "${v.image}:${v.tag}@${v.digest}" }
  labels  = { "org.opencontainers.image.version" = trimsuffix(v.tag, "-apache") }
  # php8.4 / php84 move with every patch, php-8.4.28 never changes once published (see .design-log/001 §3)
  tags = [
    for t in ["php${v.line}", "php${replace(v.line, ".", "")}", "php-${trimsuffix(v.tag, "-apache")}"] :
    "${IMAGE}:${t}${stage == "dev" ? "-dev" : ""}"
  ]
}

# New lines (PHP and Node) are added, and lines past EOL removed, by .github/workflows/new-versions.yml (.design-log/001 §4.2).
target "node" {
  inherits = ["_common"]
  name     = "node${v.line}-${stage}"
  matrix = {
    v = [
      { line = "22", image = "node", tag = "22.23.5-trixie-slim", digest = "sha256:f0960f8dc047f358e3fb428f36ccba21732194fa5f0cac849f401e63e62fb9e6" },
      { line = "24", image = "node", tag = "24.22.3-trixie-slim", digest = "sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4" },
    ]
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
