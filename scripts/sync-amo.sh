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

# Print an error message to stderr and exit with status 1.
fail() {
	echo -e "\033[31m$1\033[0m" >&2
	exit 1
}

# Encode stdin as URL-safe base64 without padding.
encode_base64url() {
	openssl base64 -e -A | tr "+/" "-_" | tr -d "=\n"
}

# Generate a short-lived HS256 JWT for AMO API authentication.
create_amo_jwt() {
	local issuer="${FIREFOX_JWT_ISSUER:-}"
	local secret="${FIREFOX_JWT_SECRET:-}"
	[ -z "$issuer" ] && fail "Error: FIREFOX_JWT_ISSUER is required."
	[ -z "$secret" ] && fail "Error: FIREFOX_JWT_SECRET is required."

	local header issued_at expires_at nonce payload signature
	header=$(echo -n '{"alg":"HS256","typ":"JWT"}' | encode_base64url)
	issued_at=$(date +%s)
	expires_at=$((issued_at + 300))
	nonce=$(openssl rand -hex 16)

	payload=$(
		printf '{"iss":"%s","jti":"%s","iat":%d,"exp":%d}' \
			"$issuer" "$nonce" "$issued_at" "$expires_at" | encode_base64url
	)
	signature=$(
		echo -n "${header}.${payload}" |
			openssl dgst -sha256 -hmac "$secret" -binary |
			encode_base64url
	)
	echo "${header}.${payload}.${signature}"
}

# Map a README file path to its corresponding AMO locale code.
parse_locale() {
	local file="$1"
	if [ "$file" = ".github/README.md" ] || [ "$file" = "README.md" ]; then
		echo "en-GB"
	else
		local filename="${file##*/}"
		local locale="${filename#README.}"
		echo "${locale%.md}"
	fi
}

# Convert a Markdown README file into AMO-compatible description markup.
format_amo_markdown() {
	awk '
	function flush_group(depth, lines, count,    p, i) {
		p = ">"
		for (i = 0; i < depth; i++) p = p " >"
		p = p " "
		print p "```"
		for (i = 1; i <= count; i++) print p lines[i]
		print p "```\n"
	}

	function process_code_line(line,    d, text) {
		if (line ~ /^[ \t]*$/) return
		match(line, /^\t*/)
		d = RLENGTH
		text = substr(line, d + 1)

		if (d != cur_depth && num_lines > 0) {
			flush_group(cur_depth, group_lines, num_lines)
			num_lines = 0
		}
		cur_depth = d
		group_lines[++num_lines] = text
	}

	/<!-- amo-ignore-start -->/ { in_ignore = 1; next }
	/<!-- amo-ignore-end -->/   { in_ignore = 0; next }
	in_ignore || /<!-- prettier-ignore/ { next }

	sub(/^##+ /, "") {
		print "**" $0 "**"
		next
	}

	/^```/ {
		if (!in_code) {
			in_code = 1
			cur_depth = -1
			num_lines = 0
		} else {
			in_code = 0
			if (num_lines > 0) {
				flush_group(cur_depth, group_lines, num_lines)
				num_lines = 0
			}
		}
		next
	}

	in_code {
		process_code_line($0)
		next
	}

	{ print $0 }
	' "$1" | cat -s
}

# Build a JSON map of locale codes to formatted AMO descriptions.
build_descriptions() {
	for file in "$@"; do
		local locale content
		locale=$(parse_locale "$file")
		content=$(format_amo_markdown "$file")
		jq -n --arg loc "$locale" --arg content "$content" '{($loc): $content}'
	done | jq -s 'add'
}

# Append a Markdown status table of synced locales to GITHUB_STEP_SUMMARY.
write_summary() {
	local skipped_str=" ${1:-} "
	shift || true

	{
		echo "### AMO Descriptions Synchronisation"
		echo ""
		echo "| Locale | Status | AMO Page |"
		echo "| :--- | :--- | :--- |"
		for file in "$@"; do
			local loc status="Synchronised" page
			loc=$(parse_locale "$file")
			page="[View](https://addons.mozilla.org/${loc}/firefox/addon/adaptive-tab-bar-colour/)"
			if [[ "$skipped_str" =~ [[:space:]]"${loc}"[[:space:]] ]]; then
				status="Skipped (unsupported)"
				page=""
			fi
			echo "| \`${loc}\` | ${status} | ${page} |"
		done
	} >>"$GITHUB_STEP_SUMMARY"
}

# Upload localised descriptions to the AMO v5 API, skipping unsupported locales.
sync_descriptions() {
	shopt -s nullglob
	local files=(.github/README.md .github/README.*.md)
	[ ${#files[@]} -eq 0 ] && fail "Error: No .github/README*.md files found."

	local token description skipped_locales=() response_file
	token=$(create_amo_jwt)
	description=$(build_descriptions "${files[@]}")
	response_file=$(mktemp)
	cleanup_files+=("$response_file")

	local attempt=0 max_attempts=$((${#files[@]} + 1)) synced=0
	while [ "$attempt" -lt "$max_attempts" ]; do
		attempt=$((attempt + 1))
		local body http_code
		body=$(jq -n --argjson desc "$description" '{"description": $desc}')
		http_code=$(
			curl -s -o "$response_file" -w "%{http_code}" -X PATCH \
				--connect-timeout 10 --max-time 60 \
				--retry 3 --retry-connrefused --retry-delay 2 \
				"https://addons.mozilla.org/api/v5/addons/addon/adaptive-tab-bar-colour/" \
				-H "Authorization: JWT ${token}" \
				-H "Content-Type: application/json" \
				-d "$body"
		)

		if [ "$http_code" -ge 200 ] && [ "$http_code" -lt 300 ]; then
			synced=1
			break
		fi

		local invalid_locales
		invalid_locales=$(
			jq -r '.. | strings' "$response_file" 2>/dev/null |
				sed -n -E 's/.*The language code "([^"]+)".*/\1/p' || true
		)

		if [ -z "$invalid_locales" ]; then
			cat "$response_file" >&2
			fail "Error: Failed to synchronise AMO descriptions (HTTP ${http_code})."
		fi

		for loc in $invalid_locales; do
			skipped_locales+=("$loc")
			description=$(jq --arg loc "$loc" 'del(.[$loc])' <<<"$description")
		done

		[ "$(jq 'keys | length' <<<"$description")" -eq 0 ] &&
			fail "Error: No valid locales remaining to synchronise."
	done

	if [ "$synced" -eq 0 ]; then
		cat "$response_file" >&2
		fail "Error: Exceeded maximum AMO description sync attempts (${max_attempts})."
	fi

	if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
		write_summary "${skipped_locales[*]:-}" "${files[@]}"
	fi

	echo -e "\033[32mSuccess: AMO descriptions synchronised.\033[0m"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	sync_descriptions
fi
