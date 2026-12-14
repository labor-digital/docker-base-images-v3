# LABOR.digital Docker Base Images (v3)

Base images for LABOR projects: PHP + Apache, and Node.js (LTS lines).
Successor of [docker-base-images-v2](https://github.com/labor-digital/docker-base-images-v2).
Why v3 exists, and every design decision, are in [.design-log/001-v3-architecture.md](.design-log/001-v3-architecture.md).

Locale and timezone are preconfigured for Germany (`Europe/Berlin`, `en_US.UTF-8` + `de_DE.UTF-8`).

## Tags

Image: `labordigital/docker-base-images-v3`

| Tag | Meaning | Changes? |
|---|---|---|
| `php8.4`, `php84` | newest patch of PHP 8.4 | yes, with every upstream patch or security fix |
| `php-8.4.28` | exactly PHP 8.4.28 | never once published, use it to pin or roll back |
| `…-dev` (e.g. `php84-dev`) | same plus composer, git, mysql client, sudo, dev php.ini | as above |
| `node22` | newest release of the Node 22 LTS line | yes, with every upstream release or security fix |
| `node-22.23.5` | exactly Node 22.23.5 | never once published |
| `…-dev` (e.g. `node22-dev`) | same plus git, sudo, nodemon, npm-check-updates, `NODE_ENV=development` | as above |

Supported lines are whatever [docker-bake.json](docker-bake.json) lists. Lines past upstream end of life are no longer built.

Every tag is published for `linux/amd64` and `linux/arm64`, with an SBOM, build provenance and a keyless cosign signature:

```bash
cosign verify labordigital/docker-base-images-v3:php84 \
  --certificate-identity https://github.com/labor-digital/docker-base-images-v3/.github/workflows/release.yml@refs/heads/master \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
docker buildx imagetools inspect labordigital/docker-base-images-v3:php84 --format '{{json .SBOM}}'
```

## Using it in a project

Same contract as v2. Only `DOCKER_BASE_IMAGE` changes:

```
DOCKER_BASE_IMAGE=labordigital/docker-base-images-v3
DOCKER_BASE_TAG=php84
```

- `CMD` is `doppler run -- /opt/bootstrap.sh`. Override it with `/opt/bootstrap.sh` to run without Doppler.
- Project hooks (same as v2): `/opt/project/{bootstrap,build,development,directories,permissions}.sh`, `/opt/.env.app`.
- Environment: `PROJECT_ENV` (default `prod`), `DEFAULT_OWNER`, `DEFAULT_PERMISSIONS`; PHP: `APACHE_WEBROOT` (default `/var/www/html`).
- Node: the app lives in `/var/www/html`, bootstrap runs `npm run ${APP_RUN_SCRIPT:-start}` **as the `node` user** (hooks still run as root);
  the dev image switches to `start:development` when the project defines it. Port 8000 is exposed.

### What changed compared to v2

- **TLS:** no certificate or key is baked into any image. Mount your own at `/var/cert/merged.crt` (certificate + key in one file); otherwise the container generates a self-signed one at first start. Dev images trust a root CA mounted at `/var/cert/ca.crt` (e.g. your `mkcert -CAROOT`/rootCA.pem).
- **Production images** no longer contain `sudo`, `vim`, `nano`, `zip` or `graphviz`. They are still in `-dev` except `zip`/`graphviz`.
- **Dropped extensions:** `mcrypt` (abandoned upstream). Dropped from `php82-dev`: xdebug.
- `LogLevel` is `notice` for every line (v2 php84 had `info`).
- **Node** is built on Debian 13 (`-trixie-slim`, like the PHP images), v2 used bookworm. The app still runs as `node`, now
  through `runuser` instead of a `sudo` wrapper. Production images no longer contain `sudo`, `vim`, `nano`, `zip` or the
  curl/zip development headers. A project that calls `sudo` or `zip` at runtime (e.g. the Factory console) installs them itself.

## Boilerplates

`boilerplates/` holds one project template per stack for `lab init`: `PHP`, `PHP - no mysql` and `Node`.
The version is `DOCKER_BASE_TAG` in the template's `.env.template` and defaults to the newest line (`php85`, `node24`);
change it there (and `src/composer.json` for PHP) to start on an older line. lab-cli still defaults to v2, so choose v3:

```bash
lab init --base v3 --boilerplate "PHP"
```

The PHP boilerplates also have a `.dockerrc` (successor of `.phprc`): projects read the exact image from it. It must name
the same image as `DOCKER_BASE_IMAGE:DOCKER_BASE_TAG` in `.env.template`; `pr.yml` checks that, so change both together.

No certificate is needed: the container generates a self-signed one. To use your own (e.g. mkcert), uncomment the
`/var/cert` mounts in `docker-compose.yml`. `tests/boilerplate.sh <dev-image>` starts `boilerplates/php` with compose and
checks HTTP, HTTPS and the dev hooks; `pr.yml` runs it for the PHP line the boilerplate uses.

## Working on this repo

Requirements: Docker with buildx. Linters run from pinned images. The CI code in `ci/` is TypeScript and needs Node 24 or newer:
`npm ci`, `npm run lint`, `npm test`.

```bash
docker buildx bake --print                    # what would be built
docker buildx bake php84-base php84-dev --load
tests/smoke.sh labordigital/docker-base-images-v3:php-8.4.28 base 8.4.28
tests/smoke.sh labordigital/docker-base-images-v3:php-8.4.28-dev dev 8.4.28
docker buildx bake node22-base --load
tests/smoke.sh labordigital/docker-base-images-v3:node-22.23.5 base 22.23.5
```

Every change goes through a pull request: `feature/*`, `bugfix/*`, `renovate/*` → `master`, Conventional Commits, merge commits (no squash).
A code owner must approve (`.github/CODEOWNERS`). As a reviewer, also pull the PR, build it and run the smoke tests on your Mac (arm64), because CI only builds amd64 for pull requests.

### Auto lane: security updates without review

Upstream updates within a line (PHP patch, e.g. `8.4.28` → `8.4.29`; Node minor or patch, e.g. `22.23.5` → `22.24.0`; or a Debian rebuild
of the same tag) are merged by
Renovate itself once `pr` and `renovate-guard` are green, then released ([design log §4.1](.design-log/001-v3-architecture.md)).

- **`renovate-guard`** passes only for a PR that changes nothing but versions in `docker-bake.json`,
  within the same line, with digests that match Docker Hub right now (`ci/renovate-guard.ts`). Any other PR needs an
  approval from someone with write access on its current commit.
- **Trivy** in `pr.yml` fails only on a fixable CRITICAL that the published tag of that line does not already have.
- Every auto-merged release is logged on the open issue labelled `auto-lane`. Skim it weekly.

### New lines and end of life

`new-versions.yml` runs `ci/new-versions.ts` every Monday, once for PHP and once for Node. Data comes from endoflife.date.

- It **adds a line** that is released (Node: also LTS), not end of life, missing from `docker-bake.json`, and whose official image is on Docker Hub.
- It **removes a line past end of life** and adds it to `PHP_EOL_LINES` or `NODE_EOL_LINES`. The line is then no longer built; its published tags stay.
  To keep building a line past end of life, add it to `PHP_KEEP_LINES` or `NODE_KEEP_LINES` (e.g. `"8.2"`).
- Lines that reach end of life within 90 days are listed in the PR text.

Each stack gets its own PR (`feature/new-lines-php`, `feature/new-lines-node`), opened by the Renovate App. It always needs a review.
While the PR is open, new results are added as commits on top (the branch may be behind master: use "Update branch").
If anyone else has commits on that branch, a run with a different result fails instead of touching it, until the PR is merged or closed.
Run it by hand with "Run workflow" (tick `dryRun` to only see the result in the run summary), or locally with
`STACK=php node ci/new-versions.ts` (prints the result, changes nothing).

### Rollback

Point a moving tag back to an earlier immutable tag. The digest stays the same, so the signature stays valid:

```bash
R=labordigital/docker-base-images-v3
for s in "" -dev; do
  docker buildx imagetools create -t "$R:php84$s" -t "$R:php8.4$s" "$R:php-8.4.28$s"
done
```

Needs a Docker Hub login with push rights. The next release moves the tag forward again, so also revert or hold the change that caused it.

## One-time repository setup (GitHub admin)

Not automated on purpose; run once after creating the repository, then check the result in the GitHub UI.

```bash
REPO=labor-digital/docker-base-images-v3
gh repo create "$REPO" --public --description "LABOR.digital Docker base images (v3)"
gh api -X PATCH "repos/$REPO" -f allow_squash_merge=false -f allow_rebase_merge=false -f allow_merge_commit=true \
  -f delete_branch_on_merge=true \
  -F 'security_and_analysis[secret_scanning][status]=enabled' \
  -F 'security_and_analysis[secret_scanning_push_protection][status]=enabled'
# CODEOWNERS only counts teams with write access
gh api -X PUT "orgs/labor-digital/teams/developer/repos/$REPO" -f permission=push
gh api -X PUT "repos/$REPO/vulnerability-alerts"
gh api -X PUT "repos/$REPO/actions/permissions" -F enabled=true -f allowed_actions=selected -F sha_pinning_required=true
gh api -X PUT "repos/$REPO/actions/permissions/selected-actions" -F github_owned_allowed=true \
  -f 'patterns_allowed[]=docker/*' -f 'patterns_allowed[]=renovatebot/*' -f 'patterns_allowed[]=sigstore/*'
gh api -X PUT "repos/$REPO/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
# Workflows of fork PRs only run after a maintainer approves them (they could otherwise fake a check name)
gh api -X PUT "repos/$REPO/actions/permissions/fork-pr-contributor-approval" -f approval_policy=all_external_contributors
for f in .github/rulesets/*.json; do gh api -X POST "repos/$REPO/rulesets" --input "$f"; done
# Later changes to the JSON: update the existing ruleset by id instead of creating a second one
# id=$(gh api "repos/$REPO/rulesets" --jq '.[] | select(.name=="master-checks") | .id')
# gh api -X PUT "repos/$REPO/rulesets/$id" --input .github/rulesets/master-checks.json
```

Secrets and variables for Renovate: `vars.RENOVATE_APP_CLIENT_ID`, `secrets.RENOVATE_APP_PRIVATE_KEY`, and a read-only Docker Hub token as `secrets.DOCKERHUB_READ_USERNAME` / `secrets.DOCKERHUB_READ_TOKEN`.
### Publishing (`release.yml`)

On Docker Hub (org owner): create the public repository `labordigital/docker-base-images-v3` and an organization access token
with read/write on that repository only. Then store it in a `release` environment that only `master` can deploy from:

```bash
gh api -X PUT "repos/$REPO/environments/release" --input - <<'EOF'
{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
EOF
gh api -X POST "repos/$REPO/environments/release/deployment-branch-policies" -f name=master -f type=branch
gh secret set DOCKERHUB_USERNAME --env release --repo "$REPO"   # the user name that belongs to the token
gh secret set DOCKERHUB_TOKEN --env release --repo "$REPO"
```

## License

Apache-2.0, see [LICENSE.md](LICENSE.md).
