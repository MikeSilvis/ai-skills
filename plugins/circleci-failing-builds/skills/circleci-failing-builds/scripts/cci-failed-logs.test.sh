#!/usr/bin/env bash
# Exercises cci-failed-logs against a fake curl. No network and no token file.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$ROOT/cci-failed-logs"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/home" "$TMP/fixtures"

cat >"$TMP/fixtures/job-333.json" <<'EOF'
{
  "build_num": 333,
  "status": "failed",
  "branch": "feature-branch",
  "subject": "test-suite",
  "vcs_revision": "abc123",
  "workflows": {"job_name": "test-suite", "workflow_id": "wf-1"},
  "steps": [
    {
      "name": "Run tests",
      "actions": [
        {"status": "failed", "output_url": "https://logs.example/333"}
      ]
    },
    {
      "name": "Install",
      "actions": [
        {"status": "success", "output_url": "https://logs.example/install"}
      ]
    }
  ]
}
EOF

cat >"$TMP/fixtures/job-100.json" <<'EOF'
{
  "build_num": 100,
  "status": "failed",
  "branch": "feature-branch",
  "workflows": {"job_name": "older", "workflow_id": "wf-old"},
  "steps": [
    {"name": "Old step", "actions": [{"status": "failed", "output_url": "https://logs.example/old"}]}
  ]
}
EOF

cat >"$TMP/fixtures/failed-list.json" <<EOF
[
  $(cat "$TMP/fixtures/job-333.json"),
  $(cat "$TMP/fixtures/job-100.json")
]
EOF

python3 - "$TMP/fixtures/log-333.json.gz" <<'PY'
import gzip, json, sys
payload = json.dumps([
    {"message": "line one\n"},
    {"message": "assertion failed\n"},
]).encode()
with gzip.open(sys.argv[1], "wb") as fh:
    fh.write(payload)
PY

cat >"$TMP/bin/curl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
out=""
prev=""
url=""
for arg in "\$@"; do
  if [[ "\$prev" == "-o" ]]; then
    out="\$arg"
  fi
  prev="\$arg"
  url="\$arg"
done
[[ -n "\$out" ]] || { echo "fake curl: missing -o" >&2; exit 1; }
case "\$url" in
  *"/project/github/Acme/widgets/333")
    cp "$TMP/fixtures/job-333.json" "\$out"
    ;;
  *"/project/github/Acme/widgets/tree/"*)
    cp "$TMP/fixtures/failed-list.json" "\$out"
    ;;
  *"/tree/"*)
    printf '[]' >"\$out"
    ;;
  "https://logs.example/333")
    cp "$TMP/fixtures/log-333.json.gz" "\$out"
    ;;
  *)
    echo "fake curl: unexpected url \$url" >&2
    exit 1
    ;;
esac
printf '200'
EOF
chmod +x "$TMP/bin/curl" "$SCRIPT"

export PATH="$TMP/bin:$PATH"
export HOME="$TMP/home"
unset CIRCLE_TOKEN || true

"$SCRIPT" --help >/dev/null

set +e
missing=$("$SCRIPT" --project Acme/widgets --job 333 2>&1)
status=$?
set -e
[[ "$status" -ne 0 ]]
[[ "$missing" == *"no CircleCI token"* ]]
[[ "$missing" != *"CCIPAT"* ]]

export CIRCLE_TOKEN=test-token-not-printed

job_out=$("$SCRIPT" --project Acme/widgets --job 333 --max-lines 50)
[[ "$job_out" == *"project: Acme/widgets"* ]]
[[ "$job_out" == *"branch: feature-branch"* ]]
[[ "$job_out" == *"pipeline: wf-1"* ]]
[[ "$job_out" == *"failed_jobs: 1"* ]]
[[ "$job_out" == *"=== JOB: test-suite (#333) ==="* ]]
[[ "$job_out" == *"--- STEP: Run tests [failed] ---"* ]]
[[ "$job_out" == *"assertion failed"* ]]
[[ "$job_out" != *"Install"* ]]
[[ "$job_out" != *"test-token-not-printed"* ]]

summary=$("$SCRIPT" --summary --url 'https://app.circleci.com/pipelines/github/Acme/widgets/9/workflows/wf-1/jobs/333')
[[ "$summary" == *"project: Acme/widgets"* ]]
[[ "$summary" == *"--- STEP: Run tests [failed] ---"* ]]
[[ "$summary" != *"assertion failed"* ]]

list_out=$("$SCRIPT" --project Acme/widgets --branch 'feature/branch')
[[ "$list_out" == *"failed_jobs: 1"* ]]
[[ "$list_out" == *"test-suite"* ]]
[[ "$list_out" != *"older"* ]]

git init -q "$TMP/repo"
git -C "$TMP/repo" remote add origin 'git@github.com:Acme/my.repo.git'
remote_out=$(cd "$TMP/repo" && "$SCRIPT" --branch main --summary)
[[ "$remote_out" == *"project: Acme/my.repo"* ]]
[[ "$remote_out" == *"failed_jobs: 0"* ]]

echo "cci-failed-logs tests passed"
