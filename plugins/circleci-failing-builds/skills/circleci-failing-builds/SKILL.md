---
name: circleci-failing-builds
description: Diagnose and fix failing CircleCI builds. Use when the user asks to investigate CI failures, fix a broken build, or debug CircleCI pipeline issues.
---

# CircleCI Failing Build Resolution

## Quick Start — Use the Bundled Script

**Run the bundled `scripts/cci-failed-logs` first.** Resolve that path from this skill directory (in this repo: `plugins/circleci-failing-builds/skills/circleci-failing-builds/scripts/cci-failed-logs`; after install, the copy next to this `SKILL.md`). It reads a personal token, detects the GitHub project, and prints failed-step logs in one non-interactive call.

```bash
CCI="<absolute path to scripts/cci-failed-logs>"

# Latest failures on the current branch (most common)
$CCI

# Specific branch
$CCI --branch main

# Specific job number (from a CircleCI URL — fastest, skips discovery)
$CCI --job 333

# Or pass the URL; org, repo, and job number are parsed from it
$CCI --url 'https://app.circleci.com/pipelines/github/ORG/REPO/PIPELINE_NUM/workflows/WORKFLOW_ID/jobs/JOB_NUMBER'

# Just list which jobs failed, no logs
$CCI --summary

# Keep the last N log lines per failed step (default: 200)
$CCI --max-lines 50
```

Do not call `~/Development/dotfiles/bin/cci-failed-logs`. That helper is not in the dotfiles repo.

**Auth and project.** The script uses `$CIRCLE_TOKEN` when set, otherwise the `token:` line in `~/.circleci/cli.yml` (or `$CIRCLECI_CLI_CONFIG`). It never prints the token. The project comes from `--project ORG/REPO`, the CircleCI URL, or `origin` when that remote is `github.com`. It calls the CircleCI v1.1 API (`/project/github/...`). Personal tokens often 404 on the v2 API, so stay on v1.1.

Requires `curl` and `jq`.

### Output Format

```
project: Org/Repo
branch: feature-branch
pipeline: uuid
failed_jobs: 2

=== JOB: test-suite (#333) ===
--- STEP: Run tests [failed] ---
<last N log lines>
--- END STEP ---
=== END JOB ===
```

`failed_jobs: 0` means the branch has no failed builds in the recent window. A green `idle` job is not a failure: some configs only run the real suite when a pipeline parameter such as `full_suite` or `overflow` is set, and otherwise run an idle echo job. Investigate a failed `validate` or `overflow-*` job. A red GitHub check is not automatically this lane — read the job name before fetching CircleCI logs.

When several jobs in the newest failed workflow failed, the script prints each of them and skips older workflows.

## Workflow

1. **Run the script** — start with `$CCI`, `$CCI --job NUMBER`, or `$CCI --url URL`
2. **Read the failed step logs** — they're already filtered to failed, timed-out, infrastructure-failed, or canceled steps
3. **Classify the failure** (see below)
4. **Fix locally** — apply the minimal fix
5. **Validate locally** — run the same command that failed in CI
6. **Only push once local validation passes**

## Failure Classification

- **Test failure**: Read the test, understand what it expects, fix the code or update the test if the behavior change is intentional.
- **Lint / format**: Run the linter locally, apply auto-fixes where available, manually fix what remains.
- **Dependency**: Check lockfiles, ensure versions are pinned correctly, run `bundle install` / `npm install` / equivalent.
- **Config error**: Validate `.circleci/config.yml` syntax with `circleci config validate` if the CLI is installed.
- **Timeout / flaky**: Identify if the failure is non-deterministic. If flaky, note it to the user rather than making speculative fixes.
- **Idle lane**: The pipeline was not asked to run the suite. Say so. Don't change config to make the idle job do the primary lane's work.

## Fallback — Manual API Calls

Only use raw API calls if the script fails or you need data it doesn't provide. Take `ORG`/`REPO` from the git remote or the CircleCI URL, and the token from the environment. Do not hardcode a home-directory checkout.

```bash
TOKEN="${CIRCLE_TOKEN:-$(awk '$1 == "token:" { gsub(/"/, "", $2); print $2; exit }' ~/.circleci/cli.yml)}"

# v1.1 API (personal tokens; v2 often 404s)
curl -sf -H "Circle-Token: $TOKEN" \
  "https://circleci.com/api/v1.1/project/github/ORG/REPO/JOB_NUMBER" \
  | jq '[.steps[] | select(.actions[0].status == "failed") | {name: .name, status: .actions[0].status, output_url: .actions[0].output_url}]'

# Fetch log output from a failed step's output_url (body may be gzipped JSON)
curl -s -H "Circle-Token: $TOKEN" "OUTPUT_URL" | gzip -dc 2>/dev/null | jq -r '.[].message'

# List recent failed builds for a branch
curl -sf -H "Circle-Token: $TOKEN" \
  "https://circleci.com/api/v1.1/project/github/ORG/REPO/tree/BRANCH?limit=10&filter=failed"
```

v1.1 uses `github` (not `gh`) as the VCS prefix. Don't echo `$TOKEN`.

## Safety

- Never modify `.circleci/config.yml` in ways that skip tests, disable checks, or weaken the pipeline.
- If a fix involves changing CI configuration, explain what changed and why.
- If the failure looks like a flaky test or infrastructure issue (not a code problem), tell the user rather than making unnecessary code changes.
