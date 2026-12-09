# Trimmed docker-bake.hcl: only what scripts/new-versions.sh reads and writes
variable "EOL_LINES" {
  default = [
    "php 7.4",
    "php 8.1",
  ]
}

variable "KEEP_LINES" {
  default = [
  ]
}

target "php" {
  matrix = {
    v = [
      { line = "8.1", image = "php", tag = "8.1.34-apache", digest = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" },
      { line = "8.2", image = "php", tag = "8.2.36-apache", digest = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" },
      { line = "8.3", image = "php", tag = "8.3.37-apache", digest = "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" },
      { line = "8.4", image = "php", tag = "8.4.28-apache", digest = "sha256:4444444444444444444444444444444444444444444444444444444444444444" },
      { line = "8.5", image = "php", tag = "8.5.13-apache", digest = "sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" },
      { line = "8.6", image = "php", tag = "8.6.0-apache", digest = "sha256:6666666666666666666666666666666666666666666666666666666666666666" },
    ]
    stage = ["base", "dev"]
  }
}

target "node" {
  matrix = {
    v = [
      { line = "22", image = "node", tag = "22.23.5-trixie-slim", digest = "sha256:ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff" },
      { line = "24", image = "node", tag = "24.22.3-trixie-slim", digest = "sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd" },
      { line = "26", image = "node", tag = "26.13.1-trixie-slim", digest = "sha256:2626262626262626262626262626262626262626262626262626262626262626" },
    ]
    stage = ["base", "dev"]
  }
}
