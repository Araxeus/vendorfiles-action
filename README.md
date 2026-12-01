# vendorfiles-action

Keeps [vendorfiles](https://github.com/Araxeus/vendorfiles-rs) dependencies up to date with pull requests.

```yaml
- uses: actions/checkout@v7
- uses: Araxeus/vendorfiles-action@v2
```

The action downloads the `vendor` binary for the runner, so the project needs no package manager or install step.

## Modes

| `mode` | What it does | Commits |
| --- | --- | --- |
| `update` (default) | Moves every dependency to its latest version and downloads it | Config, lockfiles and vendored files |
| `bump` | Writes the latest versions to the config and downloads nothing | Config only |
| `check` | Lists outdated dependencies in the job summary and outputs | Nothing |
| `verify` | Checks that every file the config lists can be downloaded | Nothing |

Use `bump` for a config whose files don't live in the repository, like global programs, installers, or a `vendorFolder` outside the project. After merging, `vendor sync` on your machine installs the new versions.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `token` | `github.token` | Token for the API, pushing and pull requests |
| `mode` | `update` | `update`, `bump`, `check` or `verify` |
| `config` | | Config file, or the folder that holds it |
| `version` | `latest` | vendorfiles version to run, like `2.5.0` |
| `names` | | Only update these dependencies |
| `ignore` | | Never update these dependencies |
| `grouping` | `grouped` | `grouped` for one pull request, `per-dependency` for one each |
| `pull-request` | `true` | With `false`, changes stay in the working tree for later steps |
| `base` | checked out branch | Branch the pull requests target |
| `branch` | `bump-vendors` | Pull request branch. Per-dependency branches go under it, like `bump-vendors/ripgrep` |
| `title` | | Pull request title. Defaults to one naming the dependency and versions |
| `commit-message` | | Commit message. Defaults to the title |
| `labels` | `dependencies` | Labels to add |
| `reviewers` | repository owner | Users to request reviews from |
| `assignees` | | Users to assign |
| `draft` | `false` | Open pull requests as drafts |
| `auto-merge` | | `merge`, `squash` or `rebase` to enable auto-merge |
| `before-pr-command` | | Command to run before each commit |
| `fail-on-outdated` | `false` | In `check` mode, fail when a dependency is outdated |

List inputs take names separated by spaces or commas.

## Outputs

| Output | Description |
| --- | --- |
| `updated` | `true` when any dependency has a newer version |
| `updates` | JSON list of the changes, from the vendor JSON report |
| `pr-url` | Pull request URL. Space-separated in `per-dependency` mode |
| `pr-number` | Pull request number. Space-separated in `per-dependency` mode |

## Pull requests

- Each pull request lists the version changes with release links, diff links, and the release notes folded.
- A later run updates the open pull request on the same branch. When nothing changed, it pushes nothing.
- Labels, reviewers, assignees and auto-merge each warn instead of failing. For example, GitHub refuses a review request to the pull request's author.
- Pull requests opened with `github.token` don't trigger other workflows. To run CI on them, pass a personal access token or a GitHub App token.

## Installers

The action never runs installers. The action supplies a project config and does not pass `--trust`. Project configs also need trust for writes outside the project. A config with installers needs `mode: bump`.

## Examples

### Daily update

```yaml
name: Update vendors

on:
  schedule:
    - cron: 33 7 * * *
  workflow_dispatch:

permissions:
  contents: write
  pull-requests: write

jobs:
  update:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: Araxeus/vendorfiles-action@v2
```

### Programs on your machine

```yaml
- uses: Araxeus/vendorfiles-action@v2
  with:
    mode: bump
    config: windows/vendor.yml
```

A runner on any OS can bump a Windows config, since looking up versions doesn't depend on the platform.

### One pull request per dependency

```yaml
- uses: Araxeus/vendorfiles-action@v2
  with:
    grouping: per-dependency
    ignore: some-tool
    auto-merge: squash
```

### Fail CI when something is outdated

```yaml
- uses: Araxeus/vendorfiles-action@v2
  with:
    mode: check
    fail-on-outdated: true
```

## Upgrading from v1

- `package-manager` is gone. The action brings its own binary, so drop the install step too.
- `token` defaults to `github.token`.
- Configs and lockfiles from the TypeScript vendorfiles work as they are.

## Runners

`ubuntu-latest`, `windows-latest` and `macos-latest` (Apple silicon). vendorfiles has no release for other platforms.

The v2 action requires a vendorfiles release with `outdated --json` and `update --json`. The published v2.4.0 CLI predates these commands.
