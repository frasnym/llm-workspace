#!/usr/bin/env bash

set -euo pipefail

usage() {
	printf 'Usage: %s <workspace> <repository> <pull-request-number> <output-directory>\n' "$0" >&2
}

if [[ $# -ne 4 ]]; then
	usage
	exit 2
fi

workspace=$1
repository=$2
pull_request=$3
output_directory=$4

if [[ ! $workspace =~ ^[A-Za-z0-9._-]+$ ]] ||
	[[ ! $repository =~ ^[A-Za-z0-9._-]+$ ]] ||
	[[ ! $pull_request =~ ^[0-9]+$ ]]; then
	printf 'Workspace, repository, or pull-request number has an invalid format.\n' >&2
	exit 2
fi

: "${ATLASSIAN_USER_EMAIL:?ATLASSIAN_USER_EMAIL must be set}"
: "${ATLASSIAN_API_TOKEN:?ATLASSIAN_API_TOKEN must be set}"

for command_name in curl jq; do
	if ! command -v "$command_name" >/dev/null 2>&1; then
		printf 'Required command not found: %s\n' "$command_name" >&2
		exit 127
	fi
done

umask 077
mkdir -p "$output_directory"

for output_file in pr.json pr.diff diffstat.json; do
	if [[ -e $output_directory/$output_file ]]; then
		printf 'Refusing to overwrite existing output: %s\n' "$output_directory/$output_file" >&2
		exit 1
	fi
done

temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/bitbucket-pr.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT

api_base="https://api.bitbucket.org/2.0/repositories/${workspace}/${repository}/pullrequests/${pull_request}"
curl_options=(
	--location
	--silent
	--show-error
	--fail
	--proto '=https'
	--max-redirs 5
	--connect-timeout 15
	--max-time 120
	--retry 2
	--retry-all-errors
	--user "${ATLASSIAN_USER_EMAIL}:${ATLASSIAN_API_TOKEN}"
)

curl "${curl_options[@]}" "$api_base" -o "$temporary_directory/pr.json"
curl "${curl_options[@]}" "$api_base/diff" -o "$temporary_directory/pr.diff"

page_url="${api_base}/diffstat?pagelen=100"
page_number=0
page_files=()

while [[ -n $page_url ]]; do
	page_file="$temporary_directory/diffstat-${page_number}.json"
	curl "${curl_options[@]}" "$page_url" -o "$page_file"
	page_files+=("$page_file")
	page_url=$(jq -r '.next // empty' "$page_file")
	page_number=$((page_number + 1))
done

jq -s \
	'([.[].values | length] | add) as $count |
	{
		size: $count,
		page: 1,
		pagelen: $count,
		values: [.[].values[]]
	}' \
	"${page_files[@]}" > "$temporary_directory/diffstat.json"

jq -e \
	--argjson expected_pull_request "$pull_request" \
	'.id == $expected_pull_request and .source.commit.hash and .destination.commit.hash' \
	"$temporary_directory/pr.json" >/dev/null

if [[ ! -s $temporary_directory/pr.diff ]]; then
	printf 'Bitbucket returned an empty diff for pull request %s.\n' "$pull_request" >&2
	exit 1
fi

mv "$temporary_directory/pr.json" "$output_directory/pr.json"
mv "$temporary_directory/pr.diff" "$output_directory/pr.diff"
mv "$temporary_directory/diffstat.json" "$output_directory/diffstat.json"

jq '{
	id,
	title,
	state,
	source: .source.branch.name,
	source_hash: .source.commit.hash,
	destination: .destination.branch.name,
	destination_hash: .destination.commit.hash
}' "$output_directory/pr.json"
