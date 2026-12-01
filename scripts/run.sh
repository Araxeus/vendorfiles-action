#!/usr/bin/env bash
# Runs the action's mode. Inputs arrive as INPUT_* environment variables.
set -euo pipefail

mode=${INPUT_MODE:-update}

# Start project discovery at the requested file or directory. VENDOR_CONFIG,
# DEFAULT_VENDOR_CONFIG and -c all select a trusted personal config.
export INIT_CWD=${INPUT_CONFIG:-${VENDOR_CONFIG:-${DEFAULT_VENDOR_CONFIG:-$PWD}}}
unset VENDOR_CONFIG DEFAULT_VENDOR_CONFIG
# A self-hosted runner may already have a saved trust grant for this checkout.
state=$(mktemp -d "$RUNNER_TEMP/vendorfiles-state.XXXXXXXX")
if [[ ${RUNNER_OS:-} == Windows ]]; then state=$(cygpath -aw "$state"); fi
export VENDOR_STATE_DIR=$state
export GITHUB_TOKEN=$INPUT_TOKEN GH_TOKEN=$INPUT_TOKEN

export GIT_AUTHOR_NAME='vendorfiles[bot]' GIT_COMMITTER_NAME='vendorfiles[bot]'
export GIT_AUTHOR_EMAIL='vendorfiles[bot]@users.noreply.github.com'
export GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL

footer='> This PR was generated using [vendorfiles](https://github.com/Araxeus/vendorfiles-rs)'
zero_width=$'\xe2\x80\x8b'

output() {
    echo "$1=$2" >>"$GITHUB_OUTPUT"
}

# Keep the action output an array. A failed CLI command can include partial changes.
changes() {
    local report status
    if report=$(vendor --plain "$@"); then
        jq -ces 'if length == 1 and (.[0].changes | type) == "array" and .[0].error == null
                 then .[0].changes else error("invalid vendor JSON report") end' <<<"$report"
    else
        status=$?
        jq -r '.error // empty' <<<"$report" >&2 || true
        return "$status"
    fi
}

# Applies the `names` and `ignore` inputs to a changes list on stdin.
filter() {
    jq -c --arg only "${INPUT_NAMES:-}" --arg skip "${INPUT_IGNORE:-}" '
        def words($s): [$s | splits("[\\s,]+") | select(length > 0)];
        words($only) as $only | words($skip) as $skip
        | map(select(($only | length) == 0 or (.name | IN($only[]))))
        | map(select(.name | IN($skip[]) | not))'
}

# Fills the caller's `names` array with the names in the changes list $1.
names_of() {
    local name
    while IFS= read -r name; do
        names+=("$name")
    done < <(jq -r '.[].name' <<<"$1")
}

count() {
    jq length <<<"$1"
}

# A Markdown table of the changes in $1.
table() {
    jq -r '
        "| Dependency | From | To | Released |",
        "| --- | --- | --- | --- |",
        (.[] | [
            "[\(.name)](\(.source))",
            "`\(.from // "-")`",
            (if .releaseUrl then "[`\(.to)`](\(.releaseUrl))" else "`\(.to)`" end)
                + (if .releaseUrl and .from and (.source | startswith("https://github.com/"))
                   then " ([diff](\(.source)/compare/\(.from)...\(.to)))" else "" end),
            (.publishedAt // "-" | .[0:10])
        ] | "| " + join(" | ") + " |")' <<<"$1"
}

# Release notes for each change in $1 that comes from a GitHub release, folded.
release_notes() {
    local change name repo tag notes
    # fd 3 keeps gh from reading the list as its own input.
    while IFS= read -r change <&3; do
        name=$(jq -r .name <<<"$change")
        repo=$(jq -r '.source | sub("^https://github.com/"; "")' <<<"$change")
        tag=$(jq -r .to <<<"$change")
        notes=$(gh release view "$tag" -R "$repo" --json body -q .body 2>/dev/null | head -c 4000) || continue
        if [[ -z $notes ]]; then
            continue
        fi
        # Keeps mentions, issue numbers and issue links from notifying anyone upstream.
        notes=$(sed -E \
            -e "s/@([A-Za-z0-9])/@${zero_width}\\1/g" \
            -e "s/#([0-9])/#${zero_width}\\1/g" \
            -e 's#https://github[.]com/#https://redirect.github.com/#g' <<<"$notes")
        printf '<details>\n<summary>%s %s release notes</summary>\n\n%s\n\n</details>\n\n' \
            "$name" "$tag" "$notes"
    done 3< <(jq -c '.[] | select(.releaseUrl and (.source | startswith("https://github.com/")))' <<<"$1")
}

# The PR body for the changes in $1.
pr_body() {
    local body
    body="$(table "$1")"$'\n\n'"$(release_notes "$1")"
    printf '%s\n\n%s\n' "${body:0:60000}" "$footer"
}

# Sets the outputs every mode shares, and writes the job summary.
finish() {
    if [[ $(count "$1") == 0 ]]; then
        output updated false
        echo "Every dependency is up to date." >>"$GITHUB_STEP_SUMMARY"
    else
        output updated true
        table "$1" >>"$GITHUB_STEP_SUMMARY"
    fi
    output updates "$(jq -c . <<<"$1")"
}

# Warns when an update changed only config and lockfiles, which means its files went outside the
# repository.
warn_outside() {
    local other
    other=$(git status --porcelain --untracked-files=all | cut -c4- |
        grep -v -E '(^|/)(vendor-lock[.]json|vendor[.](json|ya?ml|toml)|package[.]json)$' || true)
    if [[ -z $other ]]; then
        echo "::warning::The update changed only config and lockfiles, so its files went outside the repository. mode: bump updates the config without downloading."
    fi
}

# Runs vendor update with $@ as extra arguments, and prints the JSON changes.
update() {
    local flags=(--json)
    if [[ $mode == bump ]]; then
        flags+=(--no-install)
    fi
    changes update "${flags[@]}" "$@"
}

git_auth() {
    local header
    header="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$INPUT_TOKEN" | base64 | tr -d '\n')"
    # The empty value clears the header actions/checkout saved, so git uses this token.
    git -c "http.$GITHUB_SERVER_URL/.extraheader=" -c "http.$GITHUB_SERVER_URL/.extraheader=$header" "$@"
}

# Pushes HEAD to branch $1, unless the branch already holds the same files on the same base.
push() {
    if git_auth fetch -q origin "refs/heads/$1" 2>/dev/null &&
        [[ $(git rev-parse 'FETCH_HEAD^{tree}') == $(git rev-parse 'HEAD^{tree}') &&
            $(git rev-parse 'FETCH_HEAD^') == $(git rev-parse 'HEAD^') ]]; then
        return 0
    fi
    git_auth push -q --force origin "HEAD:refs/heads/$1"
}

# Commits the working tree to branch $1 and opens or updates its PR, then prints "number url".
# Prints nothing when nothing changed.
open_pr() {
    local branch=$1 title=$2 body=$3 number url item
    if [[ -n ${INPUT_BEFORE_PR_COMMAND:-} ]]; then
        bash -c "$INPUT_BEFORE_PR_COMMAND" >&2
    fi
    if [[ $mode == update ]]; then
        warn_outside >&2
    fi
    git add -A
    if git diff --cached --quiet; then
        echo "::notice::Nothing to commit for $branch" >&2
        return 0
    fi
    git checkout -q -B "$branch"
    git commit -q -m "${INPUT_COMMIT_MESSAGE:-$title}"
    push "$branch"

    local body_file="$RUNNER_TEMP/vendorfiles-pr-body.md"
    printf '%s' "$body" >"$body_file"
    number=$(gh pr list --head "$branch" --base "$base" --state open --json number -q '.[0].number')
    if [[ -n $number ]]; then
        gh pr edit "$number" --title "$title" --body-file "$body_file" >&2
    else
        local create=(--head "$branch" --base "$base" --title "$title" --body-file "$body_file")
        if [[ ${INPUT_DRAFT:-false} == true ]]; then
            create+=(--draft)
        fi
        gh pr create "${create[@]}" >&2
        number=$(gh pr list --head "$branch" --base "$base" --state open --json number -q '.[0].number')
    fi
    url=$(gh pr view "$number" --json url -q .url)

    # Each of these can fail on its own, like a review request to the PR's author, and none should
    # stop the run.
    for item in $(tr ',' ' ' <<<"${INPUT_LABELS:-}"); do
        gh pr edit "$number" --add-label "$item" >/dev/null 2>&1 ||
            echo "::warning::Could not add the label $item" >&2
    done
    for item in $(tr ',' ' ' <<<"${INPUT_REVIEWERS:-}"); do
        gh pr edit "$number" --add-reviewer "$item" >/dev/null 2>&1 ||
            echo "::warning::Could not request a review from $item" >&2
    done
    for item in $(tr ',' ' ' <<<"${INPUT_ASSIGNEES:-}"); do
        gh pr edit "$number" --add-assignee "$item" >/dev/null 2>&1 ||
            echo "::warning::Could not assign $item" >&2
    done
    if [[ -n ${INPUT_AUTO_MERGE:-} ]]; then
        gh pr merge "$number" --auto "--$INPUT_AUTO_MERGE" >&2 ||
            echo "::warning::Could not enable auto-merge. The repository has to allow it." >&2
    fi
    echo "$number $url"
}

# The title for one dependency's PR.
title_for() {
    jq -r '"[vendorfiles] Bump \(.name) from \(.from // "-") to \(.to)"' <<<"$1"
}

run_grouped() {
    local changes outdated names=()
    if [[ -z ${INPUT_NAMES:-}${INPUT_IGNORE:-} ]]; then
        changes=$(update)
    else
        outdated=$(changes outdated --json | filter)
        names_of "$outdated"
        if ((${#names[@]} == 0)); then
            changes='[]'
        else
            changes=$(update "${names[@]}")
        fi
    fi
    changes=$(jq -c . <<<"$changes")
    finish "$changes"
    if [[ $(count "$changes") == 0 || ${INPUT_PULL_REQUEST:-true} != true ]]; then
        return 0
    fi

    local title=${INPUT_TITLE:-} pr
    if [[ -z $title && $(count "$changes") == 1 ]]; then
        title=$(title_for "$(jq -c '.[0]' <<<"$changes")")
    fi
    pr=$(open_pr "${INPUT_BRANCH:-bump-vendors}" "${title:-[vendorfiles] Bump vendors}" "$(pr_body "$changes")")
    if [[ -n $pr ]]; then
        output pr-number "${pr%% *}"
        output pr-url "${pr#* }"
    fi
}

run_each() {
    local outdated names=()
    outdated=$(changes outdated --json | filter)
    finish "$outdated"
    names_of "$outdated"
    if ((${#names[@]} == 0)); then
        return 0
    fi
    if [[ ${INPUT_PULL_REQUEST:-true} != true ]]; then
        # Without PRs the changes stay in the working tree for the workflow to commit.
        update "${names[@]}" >/dev/null
        return 0
    fi

    local start home change name changes branch pr numbers=() urls=()
    start=$(git rev-parse HEAD)
    home=$(git symbolic-ref -q --short HEAD || echo "$start")
    # fd 3 keeps vendor and gh from reading the list as their own input.
    while IFS= read -r change <&3; do
        name=$(jq -r .name <<<"$change")
        git checkout -q --detach "$start"
        changes=$(update "$name")
        if [[ $(count "$changes") == 0 ]]; then
            continue
        fi
        branch="${INPUT_BRANCH:-bump-vendors}/$(tr -c 'A-Za-z0-9._-' '-' <<<"$name" | sed 's/-*$//')"
        pr=$(open_pr "$branch" "${INPUT_TITLE:-$(title_for "$change")}" "$(pr_body "$changes")")
        if [[ -n $pr ]]; then
            numbers+=("${pr%% *}")
            urls+=("${pr#* }")
        fi
    done 3< <(jq -c '.[]' <<<"$outdated")
    git checkout -q "$home"
    output pr-number "${numbers[*]:-}"
    output pr-url "${urls[*]:-}"
}

base=${INPUT_BASE:-$(git rev-parse --abbrev-ref HEAD)}
if [[ $base == HEAD ]]; then
    base=${GITHUB_HEAD_REF:-$GITHUB_REF_NAME}
fi

case $mode in
    check)
        outdated=$(changes outdated --json | filter)
        finish "$outdated"
        if [[ ${INPUT_FAIL_ON_OUTDATED:-false} == true && $(count "$outdated") != 0 ]]; then
            echo "::error::$(count "$outdated") dependencies are outdated"
            exit 1
        fi
        ;;
    verify)
        vendor --plain sync --dry-run
        ;;
    update | bump)
        if [[ ${INPUT_GROUPING:-grouped} == per-dependency ]]; then
            run_each
        else
            run_grouped
        fi
        ;;
    *)
        echo "::error::Unknown mode $mode. Use update, bump, check or verify."
        exit 1
        ;;
esac
