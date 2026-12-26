# gazeta task runner — `just` lists recipes.
# Inside `nix develop` (or direnv) every tool used here is on PATH.

default:
    @just --list

# Download Gleam dependencies
deps:
    gleam deps download

# Run with your own gazeta.toml
serve:
    gleam run

# Run the demo on http://localhost:8000, needing nothing outside, and restart on change
dev:
    watchexec --restart --exts gleam,sql,css,toml -- gleam dev

# Create a panel type: its module, its test and its line in the registry
new-panel name:
    scripts/new-panel.sh {{name}}
    gleam format src test dev

# Create a theme of your own, in data/themes unless told otherwise
new-theme name folder="data/themes":
    scripts/new-theme.sh {{name}} {{folder}}

# Push the example panel to `just dev`
push-example id="example":
    curl --fail-with-body --silent --show-error --request PUT \
      --header "Authorization: Bearer demo-key-for-local-use-only" \
      --data @examples/panel.json \
      http://localhost:8000/api/panels/{{id}}

# Format all Gleam code
fmt:
    gleam format src test dev

# Check formatting without changing files
fmt-check:
    gleam format --check src test dev

# Run the test suite
test:
    gleam test

# Formatting + tests, before a commit
check: fmt-check test

# Check dependencies against the OSV vulnerability database
audit:
    nix run .#audit

# Everything CI checks: the flake checks and the audit
ci:
    nix flake check --print-build-logs
    nix run .#audit

# Nix build; result in ./result
nix-build:
    nix build

# Build the container image and load it into Docker (on Linux)
container:
    nix build .#container --out-link result-container
    ./result-container | docker load

# Remove build artifacts
clean:
    rm -rf build result

# Bump the version, run CI checks, commit and tag. Add `## [X.Y.Z]` to CHANGELOG.md first.
release version:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -n "$(git status --porcelain -- . ':!CHANGELOG.md')" ]; then
        echo "error: commit or stash changes other than CHANGELOG.md first" >&2; exit 1
    fi
    if ! grep -q '^## \[{{version}}\]' CHANGELOG.md; then
        echo "error: CHANGELOG.md has no '## [{{version}}]' section" >&2; exit 1
    fi
    sed -i.bak 's/^version = ".*"/version = "{{version}}"/' gleam.toml && rm gleam.toml.bak
    git add --all
    just ci
    # Nothing to commit when the version was already set (a first release).
    if ! git diff --cached --quiet; then
        git commit --message "release: v{{version}}"
    fi
    git tag --annotate "v{{version}}" --message "v{{version}}"
    echo "Tagged v{{version}}. Publish with: just push"

# Push main and tags to every remote
push:
    #!/usr/bin/env bash
    set -euo pipefail
    for remote in $(git remote); do
        git push "$remote" main --follow-tags
    done
    # A release tag on HEAD also goes out as a release on public mirrors.
    tag=$(git tag --points-at HEAD --list 'v*' | sort -V | tail -1)
    if [ -n "$tag" ]; then
        scripts/release-public.sh "${tag#v}"
    fi

# Publish vX.Y.Z's CHANGELOG section as a release on GitHub/Codeberg mirrors
release-public version:
    scripts/release-public.sh {{version}}
