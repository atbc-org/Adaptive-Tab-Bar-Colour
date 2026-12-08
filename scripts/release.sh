#!/bin/bash

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cleanup_files=()

# Remove temporary files registered during script execution.
cleanup() {
	if [ ${#cleanup_files[@]} -gt 0 ]; then
		rm -f "${cleanup_files[@]}"
	fi
}
trap cleanup EXIT

# Create and push a release branch with the updated package version.
create_release_branch() {
	local version="$1"
	if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
		echo "Error: Expects version format (X.Y.Z)." >&2
		exit 1
	fi

	local branch="release/v${version}"
	if git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
		echo "Error: Branch $branch already exists on origin." >&2
		exit 1
	fi
	if git ls-remote --exit-code --tags origin "refs/tags/v${version}" >/dev/null 2>&1; then
		echo "Error: Tag v${version} already exists on origin." >&2
		exit 1
	fi

	git checkout -b "$branch"
	bun pm pkg set version="$version"
	bun run format
	git config user.name "github-actions[bot]"
	git config user.email "github-actions[bot]@users.noreply.github.com"
	git add package.json
	git commit -m "chore: add release branch v${version}"
	git push origin "$branch"
}

# Compute the next beta version and tag from existing git tags.
prepare_beta() {
	local base_version latest_beta iteration=1
	base_version=$(bun pm pkg get version | tr -d '"')
	git fetch --tags --force --quiet
	latest_beta=$(
		git tag -l --sort=-v:refname "v${base_version}-beta.*" | head -n 1 || true
	)
	if [[ "$latest_beta" =~ \.([0-9]+)$ ]]; then
		iteration=$((BASH_REMATCH[1] + 1))
	fi

	local beta_version="${base_version}.${iteration}"
	local beta_tag="v${base_version}-beta.${iteration}"
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		echo "beta_version=${beta_version}" >>"$GITHUB_OUTPUT"
		echo "beta_tag=${beta_tag}" >>"$GITHUB_OUTPUT"
	fi
	echo "Prepared Beta Version: ${beta_version} (${beta_tag})"
}

# Build the beta extension and submit it to AMO as an unlisted version.
sign_beta() {
	local beta_version="$1"
	export EXT_VERSION="$beta_version"
	mkdir -p .output
	rm -f .output/*.xpi
	bunx wxt build -b firefox --mode beta

	local log_file status=0
	log_file=$(mktemp)
	cleanup_files+=("$log_file")

	set +e
	bunx web-ext sign \
		--api-key "$FIREFOX_JWT_ISSUER" \
		--api-secret "$FIREFOX_JWT_SECRET" \
		--channel unlisted \
		--source-dir .output/atbc \
		--artifacts-dir .output \
		--approval-timeout 300000 2>&1 | tee "$log_file"
	status=${PIPESTATUS[0]}
	set -e

	if [ "$status" -ne 0 ]; then
		if grep -q "Approval: timeout exceeded" "$log_file"; then
			if [ -n "${GITHUB_OUTPUT:-}" ]; then
				echo "pending=true" >>"$GITHUB_OUTPUT"
			fi
			echo "::warning::AMO approval timed out; creating pending pre-release."
		else
			echo "Error: AMO beta submission failed (exit ${status})." >&2
			exit "$status"
		fi
	fi

	local xpi_asset renamed_asset=".output/atbc-${beta_version}.xpi"
	xpi_asset=$(find .output -name "*.xpi" 2>/dev/null | head -n 1 || true)
	if [ -n "$xpi_asset" ]; then
		if unzip -tq "$xpi_asset" >/dev/null 2>&1; then
			if [ "$xpi_asset" != "$renamed_asset" ]; then
				mv "$xpi_asset" "$renamed_asset"
			fi
		else
			rm -f "$xpi_asset"
		fi
	fi
}

# Verify source-zip reproducibility and submit the listed release to AMO.
sign_production() {
	local notes="${1:-}"
	local version
	version=$(bun pm pkg get version | tr -d '"')
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		echo "version=${version}" >>"$GITHUB_OUTPUT"
	fi

	if git ls-remote --exit-code --tags origin "refs/tags/v${version}" >/dev/null 2>&1; then
		echo "::warning::Tag v${version} already exists on origin; skipping AMO upload."
		return 0
	fi

	bash scripts/zip.sh

	local sign_args=(
		--api-key "$FIREFOX_JWT_ISSUER"
		--api-secret "$FIREFOX_JWT_SECRET"
		--channel listed
		--source-dir .output/atbc
		--upload-source-code .output/atbc-sources.zip
		--approval-timeout 0
	)
	local metadata_file=""
	if [ -n "${notes//[[:space:]]/}" ]; then
		metadata_file=$(mktemp)
		cleanup_files+=("$metadata_file")
		jq -n \
			--arg notes "$notes" \
			'{"version": {"release_notes": {"en-GB": $notes}}}' \
			>"$metadata_file"
		sign_args+=(--amo-metadata "$metadata_file")
	fi

	bunx web-ext sign "${sign_args[@]}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	"$@"
fi
