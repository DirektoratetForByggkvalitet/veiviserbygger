#!/usr/bin/env bash
# factory/bin/job and factory/bin/route against a stub `gh` and a local bare repo as origin, so
# no test touches GitHub. Each case gets a fresh copy of factory/ in a throwaway repo, with the
# test's own config.json, checks.sh and project.md: the scripts are tested, not this project's
# settings, so the test passes the same in every project the factory is installed in.
#
# Run: bash factory/tests/job-test.sh
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FACTORY_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PY=$(command -v python3 || command -v python)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

ok() { echo "  ok    $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL  $1"; FAIL=$((FAIL + 1)); }
# expect NAME CONDITION...: passes when the command succeeds
expect() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name"; fi; }
refuse() { local name=$1; shift; if "$@" >/dev/null 2>&1; then fail "$name (was not refused)"; else ok "$name"; fi; }
# same NAME EXPECTED ACTUAL
same() { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 (expected: '$2', was: '$3')"; fi; }

# The stubs for `gh` and `claude` are Python scripts in $FACTORY_STUBS. factory/bin starts a stub
# from there by path (job's `stub`) and never looks the tool up on PATH, so a test can't reach the
# real gh or claude, also on Windows, where PATH lookup would find gh.exe and skip a stub.
STUBS="$TMP/stubs"
mkdir -p "$STUBS"
export FACTORY_STUBS="$STUBS"
# Should anything still start the real gh: it finds no sign-in, and on Linux and macOS PATH gives it
# a gh that fails, and leaves a trace for the test at the end.
export GH_CONFIG_DIR="$TMP/gh-config"
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<EOF
#!/bin/sh
echo "\$*" >> "$TMP/real-gh"
echo "the real gh was reached from a test" >&2
exit 1
EOF
chmod +x "$TMP/bin/gh"

# A stub `gh` with its state in $GH_STATE (JSON): the issues with their labels, assignees and
# comments, and the pull requests. Every call is logged, one JSON array per line, to $GH_LOG.
# The factory runs as the GitHub user `operator`. "rival" in the state is someone who assigns
# themselves to an issue at the same moment the operator does.
cat > "$STUBS/gh" <<'EOF'
import json, os, sys
a = sys.argv[1:]
open(os.environ["GH_LOG"], "a").write(json.dumps(a) + "\n")
path = os.environ["GH_STATE"]
state = json.load(open(path))
issues = state["issues"]
prs = state.setdefault("prs", {})
def save(): json.dump(state, open(path, "w"))
def arg(name): return a[a.index(name) + 1]
def args(name): return [a[k + 1] for k, v in enumerate(a) if v == name]
def people(i): return [{"login": l} for l in i.get("assignees", [])]
if a[:2] == ["api", "user"]:
    print("operator"); sys.exit()
if a[:2] == ["issue", "view"]:
    i = issues[a[2]]
    print(json.dumps({"number": int(a[2]), "title": i["title"], "body": "Body", "author": {"login": "author"},
                      "labels": [{"name": l} for l in i["labels"]], "assignees": people(i),
                      "state": i.get("state", "OPEN"), "updatedAt": i.get("updated", "2026-01-01T00:00:00Z"),
                      "url": f"https://github.com/o/r/issues/{a[2]}", "comments": i["comments"]}))
    sys.exit()
if a[:2] == ["issue", "list"]:
    label = arg("--label") if "--label" in a else None
    every = "--state" in a and arg("--state") == "all"
    print(json.dumps([{"number": int(n), "title": i["title"], "labels": [{"name": l} for l in i["labels"]],
                       "assignees": people(i), "state": i.get("state", "OPEN"),
                       "updatedAt": i.get("updated", "2026-01-01T00:00:00Z"), "url": f"https://github.com/o/r/issues/{n}"}
                      for n, i in issues.items()
                      if (label is None or label in i["labels"]) and (every or i.get("state", "OPEN") == "OPEN")]))
    sys.exit()
if a[:2] == ["issue", "create"]:
    if state.get("rival_issue"):  # someone else's factory opens the same issue a moment earlier
        n = str(max(int(k) for k in issues) + 1)
        issues[n] = {"title": arg("--title"), "labels": args("--label"), "assignees": [], "body": "Theirs.", "comments": []}
    n = str(max(int(k) for k in issues) + 1)
    issues[n] = {"title": arg("--title"), "labels": args("--label"), "assignees": args("--assignee"),
                 "body": arg("--body") if "--body" in a else "", "comments": []}
    save(); print(f"https://github.com/o/r/issues/{n}"); sys.exit()
if a[:2] == ["issue", "close"]:
    issues[a[2]]["state"] = "CLOSED"
    if "--comment" in a: issues[a[2]]["comments"].append({"author": {"login": "operator"}, "body": arg("--comment"), "createdAt": "2026-01-03T00:00:00Z"})
    save(); sys.exit()
if a[:2] == ["repo", "view"]:
    print("o/r"); sys.exit()
if a[0] == "api" and "/issues/" in a[-3]:
    print("1"); sys.exit()
if a[:2] == ["pr", "list"]:
    head = arg("--head") if "--head" in a else None
    print(json.dumps([{"number": int(n), "body": p.get("body", ""), "url": f"https://github.com/o/r/pull/{n}"}
                      for n, p in prs.items() if p["state"] == "OPEN" and (head is None or p.get("head") == head)]))
    sys.exit()
if a[:2] == ["pr", "view"]:
    p = prs[a[2]]
    print(json.dumps({"state": p["state"], "isDraft": p.get("isDraft", False), "mergeCommit": p.get("mergeCommit")})); sys.exit()
if a[:2] == ["pr", "ready"]:
    prs[a[2]]["isDraft"] = False
    save(); sys.exit()
if a[:2] == ["pr", "comment"]:
    prs[a[2]].setdefault("comments", []).append(arg("--body")); save(); sys.exit()
if a[:2] == ["issue", "comment"]:
    issues[a[2]]["comments"].append({"author": {"login": "operator"}, "body": arg("--body"),
                                     "createdAt": f"2026-01-01T00:00:{len(issues[a[2]]['comments']):02d}Z"})
    save(); sys.exit()
if a[:2] == ["issue", "edit"]:
    i = issues[a[2]]
    if "--add-label" in a: i["labels"] += arg("--add-label").split(",")
    if "--remove-label" in a: i["labels"] = [l for l in i["labels"] if l not in arg("--remove-label").split(",")]
    if "--add-assignee" in a:
        i["assignees"] = i.get("assignees", []) + [arg("--add-assignee")] + ([state["rival"]] if "rival" in state else [])
    if "--remove-assignee" in a: i["assignees"] = [l for l in i.get("assignees", []) if l != arg("--remove-assignee")]
    save(); sys.exit()
print(f"stub gh: no answer for {a}", file=sys.stderr); sys.exit(1)
EOF
# A stub `claude` for the dashboard's analysis: it logs its arguments and the prompt on stdin to
# $CLAUDE_LOG, and answers as `claude -p --output-format json` does, with $CLAUDE_REPLY as the reply.
cat > "$STUBS/claude" <<'EOF'
import json, os, sys
open(os.environ["CLAUDE_LOG"], "a").write(json.dumps({"args": sys.argv[1:], "prompt": sys.stdin.read()}) + "\n")
reply = os.environ.get("CLAUDE_REPLY", "Here it is.\n\nREADY: yes\nEXPECT: ACCEPT\n\n## Summary\n- clear\n")
print(json.dumps({"type": "result", "is_error": False, "result": reply, "total_cost_usd": 0.254}))
EOF
export CLAUDE_LOG="$TMP/claude.log"
export PATH="$TMP/bin:$PATH"

# setup NAME: a repo with a fresh factory/ and origin/main, and issues 1 (labeled factory)
# and 2 (not labeled). Leaves you in the repo.
setup() {
  local dir="$TMP/$1"
  git init -q --bare "$dir/origin.git"
  git init -q -b main "$dir/repo"
  cp -r "$FACTORY_DIR" "$dir/repo/factory"
  rm -rf "$dir/repo/factory/jobs" "$dir/repo/factory/tests"
  cd "$dir/repo" || exit 1
  cat > factory/config.json <<'CONFIG'
{
  "concurrency": 3, "max_rounds": 3, "base_branch": "main", "merge_method": "merge",
  "labels": {"queue": "factory", "needs_info": "factory:needs-info", "needs_human": "factory:needs-human",
             "needs_upstream": "factory:needs-upstream", "split": "factory:split", "improvement": "needs-improvement"},
  "complexity": {"threshold": {"cyclomatic": 10, "nesting": 3}, "increase": {"cyclomatic": 5}, "limit": {"cyclomatic": 20}},
  "upstream": {"lib": {"repo": "o/lib", "packages": ["Lib"], "label": "factory"}},
  "routing": {"low": {"code": "haiku"}, "medium": {"code": "sonnet"}, "high": {"code": "sonnet"}},
  "builder": {"low": {"model": "opus"}, "medium": {"model": "opus", "effort": "high"}, "high": {"model": "fable", "effort": "high"}},
  "surface_reviewers": {"ui": {"ux": "sonnet", "ui": "haiku"}, "security": {"security": "opus"}},
  "path_reviewers": {},
  "protected_paths": ["factory/checks.sh", "factory/config.json", "factory/project.md", "factory/installed.json"],
  "ports": {"base": 5100, "step": 10},
  "prices_usd_per_mtok": {}
}
CONFIG
  printf '#!/usr/bin/env bash\ntrue\n' > factory/checks.sh
  printf '# The factory in this project\n\n## Project\nA test.\n' > factory/project.md
  git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git remote add origin "$dir/origin.git"
  git -c push.negotiate=false push -q origin main 2>/dev/null
  export GH_STATE="$dir/gh.json" GH_LOG="$dir/gh.log"
  printf '%s' '{"issues": {"1": {"title": "Add a thing", "labels": ["factory"], "comments": []},
                           "2": {"title": "Unlabeled", "labels": [], "comments": []}}}' > "$GH_STATE"
  : > "$GH_LOG"
}
job() { "$PY" -X utf8 factory/bin/job "$@"; }
queue_has() { job queue | grep -q "$1"; }
queue_has_label() { job queue --label "$1" | grep -q "$2"; }
route() { "$PY" -X utf8 factory/bin/route "$@"; }
stage() { "$PY" -c 'import json,sys; print(json.load(open(sys.argv[1]))["stage"])' "factory/jobs/$1/job.json"; }
labels() { "$PY" -c 'import json,sys; print(",".join(json.load(open(sys.argv[1]))["issues"][sys.argv[2]]["labels"]))' "$GH_STATE" "$1"; }
assignees() { "$PY" -c 'import json,sys; print(",".join(json.load(open(sys.argv[1]))["issues"][sys.argv[2]].get("assignees", [])))' "$GH_STATE" "$1"; }
field() { "$PY" -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "factory/jobs/$1/job.json" "$2"; }
# gh_state CODE: change the stub's state `s` with a line of Python.
gh_state() { "$PY" -c 'import json,sys; s = json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(s, open(sys.argv[1], "w"))' "$GH_STATE" "$1"; }
# gh_read EXPRESSION: print a value from the stub's state `s`.
gh_read() { "$PY" -c 'import json,sys; s = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$GH_STATE" "$1"; }
# config CODE: the same for factory/config.json, as `c`.
config() { "$PY" -c 'import json,sys; c = json.load(open("factory/config.json")); exec(sys.argv[1]); json.dump(c, open("factory/config.json", "w"))' "$1"; }
# job_state JOB CODE: the same for a job's job.json, as `j`.
job_state() { "$PY" -c 'import json,sys; p = "factory/jobs/" + sys.argv[1] + "/job.json"; j = json.load(open(p)); exec(sys.argv[2]); json.dump(j, open(p, "w"))' "$1" "$2"; }
comments() { "$PY" -c 'import json,sys; print("\n".join(c["body"] for c in json.load(open(sys.argv[1]))["issues"][sys.argv[2]]["comments"]))' "$GH_STATE" "$1"; }
intake() { printf 'DECISION: %s\nRISK: low\nSURFACES: %s\nRESCOPED: no\n\n## Summary\n- why\n' "$2" "${3:-none}" > "factory/jobs/$1/intake.md"; }
author_replies() {
  "$PY" - "$GH_STATE" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
s["issues"]["1"]["comments"].append({"author": {"login": "author"}, "body": "Here you go", "createdAt": "2026-01-02T00:00:00Z"})
json.dump(s, open(sys.argv[1], "w"))
EOF
}

echo "A factory that isn't adapted to its project refuses to run"
setup unadapted
echo "# FACTORY-INSTALL-TODO: this repo's checks" >> factory/checks.sh
refuse "with the marker left in checks.sh" job queue
expect "and it names the file" grep -q 'factory/checks.sh is missing or still has FACTORY-INSTALL-TODO' <<<"$(job create 1 2>&1)"
expect "it still shows its help" job --help
setup no-project-file
rm factory/project.md
refuse "without project.md" job create 1

echo "Creating a job"
setup create
id=$(job create 1)
expect "the job is named after the issue" test "$id" = "1-add-a-thing"
same "the issue is assigned to the one running the factory" "operator" "$(assignees 1)"
same "the job has its first port" "5110" "$(field "$id" port)"
expect "issue.md quotes the issue" grep -q '> Body' "factory/jobs/$id/issue.md"
refuse "an issue that isn't labeled factory" job create 2
refuse "a second job for the same issue" job create 1
expect "queue shows it to resume" queue_has "^resume	1	$id	intake"
gh_state 's["issues"]["3"] = {"title": "Another thing", "labels": ["factory"], "comments": []}'
same "the next job gets the next port" "5120" "$(field "$(job create 3)" port)"

echo "Whose issue it is"
setup owned
gh_state 's["issues"]["1"]["assignees"] = ["someone"]'
refuse "an issue assigned to someone else" job create 1
expect "queue skips it and says whose it is" queue_has "^skip	1	-	-	assigned to @someone"
same "it is still theirs" "someone" "$(assignees 1)"
gh_state 's["issues"]["1"]["assignees"] = ["someone", "operator"]'
expect "an issue that is also yours is new" queue_has "^new	1"
gh_state 's["issues"]["1"]["assignees"] = []; s["issues"]["1"]["labels"] = ["factory", "factory:needs-human"]'
refuse "an issue parked by another checkout" job create 1
expect "queue skips it" queue_has "^skip	1	-	-	labeled factory:needs-human"
same "a refused issue isn't claimed" "" "$(assignees 1)"
gh_state 's["issues"]["1"]["labels"] = ["factory"]; s["prs"] = {"7": {"state": "OPEN", "body": "Closes #1"}}'
refuse "an issue with an open PR" job create 1
expect "queue skips it and names the PR" queue_has "^skip	1	-	-	PR #7 is already open"
gh_state 's["prs"]["7"]["state"] = "CLOSED"'
expect "a closed PR frees it" queue_has "^new	1"

echo "Two factories claim the same issue at once"
setup race-lost
gh_state 's["rival"] = "alice"'
refuse "the later login backs off" job create 1
same "and leaves the issue to the other" "alice" "$(assignees 1)"
expect "no job is left behind" test ! -e factory/jobs/1-add-a-thing
setup race-won
gh_state 's["rival"] = "zed"'
expect "the first login keeps it" job create 1

echo "A label narrows the new issues"
setup label
gh_state 's["issues"]["3"] = {"title": "A page", "labels": ["factory", "frontend"], "comments": []}'
id=$(job create 1)
filtered=$(job queue --label Frontend)
expect "an issue with the label is new" grep -q "^new	3" <<<"$filtered"
expect "a job already here is listed without it" grep -q "^resume	1	$id" <<<"$filtered"
gh_state 's["issues"]["4"] = {"title": "No label", "labels": ["factory"], "comments": []}'
refuse "an issue without the label isn't listed" queue_has_label frontend "	4	"
expect "without a label every issue is listed" queue_has "^new	4"
refuse "a label without --label" job queue frontend

echo "Intake: NEEDS-INFO, the author answers, intake again"
setup needs-info
id=$(job create 1)
intake "$id" NEEDS-INFO
refuse "a stage intake.md doesn't say" job advance "$id" rejected
expect "needs-info" job advance "$id" needs-info
same "the issue is labeled factory:needs-info" "factory,factory:needs-info" "$(labels 1)"
expect "the comment says whose factory asked" grep -q '_Factory run by @operator._' <<<"$(comments 1)"
same "the issue stays claimed while it waits" "operator" "$(assignees 1)"
expect "queue waits for the author" queue_has "waiting for the author"
author_replies
expect "queue resumes once the author replied" queue_has "author replied"
expect "back to intake" job advance "$id" intake
expect "the earlier intake is kept" test -f "factory/jobs/$id/intake-1.md"
expect "the answer reaches issue.md" grep -q 'Here you go' "factory/jobs/$id/issue.md"
same "the label is gone" "factory" "$(labels 1)"

echo "Intake: REJECT"
setup reject
id=$(job create 1)
intake "$id" REJECT
expect "rejected" job advance "$id" rejected
same "the factory label is gone" "" "$(labels 1)"
same "the job is done" "rejected" "$(stage "$id")"
same "the claim is given back" "" "$(assignees 1)"

echo "Rejecting an issue a person assigned"
setup reject-assigned
gh_state 's["issues"]["1"]["assignees"] = ["operator"]'
id=$(job create 1)
intake "$id" NEEDS-INFO
job advance "$id" needs-info >/dev/null
expect "reject a waiting job" job reject "$id" <<<"Not now"
same "the assignment a person made stays" "operator" "$(assignees 1)"

echo "Intake: UPSTREAM"
setup upstream
id=$(job create 1)
intake "$id" UPSTREAM
printf 'TITLE: Add a filter\n\n## Need\nA filter.\n' > "factory/jobs/$id/upstream-lib.md"
printf 'TITLE: Elsewhere\n\nBody.\n' > "factory/jobs/$id/upstream-other.md"
refuse "a repo that isn't under upstream in config.json" job advance "$id" needs-upstream
rm "factory/jobs/$id/upstream-other.md"
expect "needs-upstream" job advance "$id" needs-upstream
same "the upstream issue is opened for that repo's factory" "Add a filter factory" "$(gh_read "s['issues']['3']['title'] + ' ' + ','.join(s['issues']['3']['labels'])")"
same "and says which repo and issue need it" "True" "$(gh_read "'Opened by the factory in o/r: https://github.com/o/r/issues/1' in s['issues']['3']['body']")"
same "the issue is labeled factory:needs-upstream" "factory,factory:needs-upstream" "$(labels 1)"
expect "queue waits for the upstream issue" queue_has "^wait	1	$id	needs-upstream	waiting for o/lib#3"
gh_state 's["issues"]["3"]["state"] = "CLOSED"'
expect "and resumes when it is closed" queue_has "^resume	1	$id	needs-upstream	upstream issues closed"

echo "Intake: SPLIT"
setup split
gh_state 's["issues"]["1"]["labels"] = ["factory", "frontend", "needs-improvement"]'
id=$(job create 1)
intake "$id" SPLIT
printf 'TITLE: First part\n\nDo this.\n' > "factory/jobs/$id/split-1.md"
printf 'TITLE: Second part\nAFTER: 1\n\nThen this.\n' > "factory/jobs/$id/split-2.md"
expect "split" job advance "$id" split
same "a part has the issue's labels, not the waiting one or needs-improvement" "factory,frontend" "$(labels 3)"
same "a part belongs to the one who split it" "operator" "$(assignees 4)"
expect "the first part is new, also with the label" queue_has_label frontend "^new	3"
expect "the second waits for the first" queue_has "^wait	4	-	-	comes after #3"

echo "Intake: ACCEPT, route, spec"
setup accept
id=$(job create 1)
intake "$id" ACCEPT ui
refuse "spec before the job is routed" job advance "$id" spec
expect "route" route "$id"
expect "the ui surface adds ux and ui" grep -q '"ux"' "factory/jobs/$id/job.json"
expect "spec" job advance "$id" spec
same "the worktree is on the job branch" "factory/$id" "$(git -C ".worktrees/$id" branch --show-current)"
refuse "build without spec.md" job advance "$id" build
refuse "a stage that isn't next" job advance "$id" approve

echo "Escalating, and a PR merged by hand"
printf 'SPEC\n' > "factory/jobs/$id/spec.md"
expect "build" job advance "$id" build
printf 'STATUS: BLOCKED\n\n## Blocked\nNeeds a decision.\n' > "factory/jobs/$id/build.md"
expect "needs-human" job advance "$id" needs-human
expect "the escalation carries the cost" grep -q 'Cost: \$0.00 (API-equivalent, factory agents only), 1 build round' <<<"$(comments 1)"
gh_state 's["prs"] = {"7": {"state": "MERGED", "body": "Closes #1"}}'
job_state "$id" 'j["pr"] = 7'
job queue >/dev/null
same "the merged PR ends the job" "merged" "$(stage "$id")"
expect "and the cost is posted on the PR" grep -q 'Factory: merged' "$GH_STATE"

# ---- From here on: the gate's complexity verdict, and the issues a merged job owes ----

# ready ID: a new commit on the job branch, pushed, and build.md saying READY with a justification
ready() {
  echo "$RANDOM$RANDOM" >> ".worktrees/$1/file.txt"
  git -C ".worktrees/$1" add file.txt
  git -C ".worktrees/$1" -c user.name=t -c user.email=t@t commit -q -m work
  git -C ".worktrees/$1" -c push.negotiate=false push -q origin "factory/$1" 2>/dev/null
  printf 'STATUS: READY\n\n## Complexity\nThe loop is the import itself.\n\n## Log\nround\n' > "factory/jobs/$1/build.md"
}
# checks ID ROUND GATE [COMPLEXITY]: what the gate writes for the branch as it is now
checks() {
  local d="factory/jobs/$1/round-$2"
  { echo "GATE: $3"; echo "COMMIT: $(git -C ".worktrees/$1" rev-parse HEAD)"; [[ -z "${4:-}" ]] || echo "COMPLEXITY: $4"; echo; echo "## Summary"; } > "$d/checks.md"
  [[ -z "${4:-}" ]] || printf 'COMPLEXITY: %s\n\n1 method touched.\n\n## Flagged\n\n### `Service.Big`\n\n| Cyclomatic complexity | 4 | 12 |\n\n## Other touched methods\n\nNone.\n' "$4" > "$d/complexity.md"
}
# to_gate NAME: a job with a pushed branch and a draft PR, in the gate stage of round 1. Sets $id.
to_gate() {
  setup "$1"
  id=$(job create 1)
  intake "$id" ACCEPT
  route "$id" >/dev/null
  job advance "$id" spec >/dev/null
  echo "# Spec" > "factory/jobs/$id/spec.md"
  job advance "$id" build >/dev/null
  ready "$id"
  gh_state "s['prs'] = {'7': {'head': 'factory/$id', 'body': 'Closes #1', 'state': 'OPEN', 'isDraft': True, 'comments': []}}"
  job advance "$id" gate >/dev/null
}

echo "Gate: the checks decide, as before"
to_gate gate
same "the job reached the gate with its PR" "gate 7" "$(stage "$id") $(field "$id" pr)"
refuse "review before the gate has run" job advance "$id" review
checks "$id" 1 FAIL
refuse "review after a failed gate" job advance "$id" review
expect "a failed gate goes back to the builder" job advance "$id" build
same "which starts round 2 and uses no complexity round" "2 None" "$(field "$id" round) $(field "$id" complexity_attempt)"

echo "Gate: flagged goes back to the builder once"
to_gate flagged
checks "$id" 1 PASS flagged
refuse "review while the builder's round is unused" job advance "$id" review
refuse "needs-human for a flagged branch" job advance "$id" needs-human
expect "the builder gets its round" job advance "$id" build
same "round 2, and the round is recorded" "2 1" "$(field "$id" round) $(field "$id" complexity_attempt)"
ready "$id"
job advance "$id" gate >/dev/null
checks "$id" 2 PASS flagged
refuse "a second round for complexity" job advance "$id" build
expect "still flagged carries on to review" job advance "$id" review
same "the verdict is on the job" "flagged" "$(field "$id" complexity)"

echo "Gate: pass, and an old checks.md without the line"
to_gate pass
checks "$id" 1 PASS pass
refuse "build after a passing gate" job advance "$id" build
expect "review" job advance "$id" review
to_gate legacy
checks "$id" 1 PASS
expect "checks.md without a COMPLEXITY line reads as pass" job advance "$id" review

echo "Gate: over the limit after the builder's round goes to a human"
to_gate over-limit
checks "$id" 1 PASS over-limit
refuse "needs-human before the builder's round" job advance "$id" needs-human
expect "the builder gets its round" job advance "$id" build
ready "$id"
job advance "$id" gate >/dev/null
checks "$id" 2 PASS over-limit
refuse "review with a method over the limit" job advance "$id" review
refuse "another round" job advance "$id" build
expect "needs-human" job advance "$id" needs-human
expect "the decision says why" grep -q "over the complexity limit after the builder's round" "factory/jobs/$id/decision.md"
expect "and carries the builder's justification" grep -q "The loop is the import itself." "factory/jobs/$id/decision.md"
same "the PR comment has the table the gate flagged" "True" "$(gh_read "'Service.Big' in s['prs']['7']['comments'][0] and '| 4 | 12 |' in s['prs']['7']['comments'][0]")"
same "the PR is ready and the issue labeled" "False factory,factory:needs-human" "$(gh_read "s['prs']['7']['isDraft']") $(labels 1)"

echo "Gate: flagged in the last round gets no round"
to_gate last-round
job_state "$id" 'j["round_limit"] = j["round"]'
checks "$id" 1 PASS flagged
refuse "a round that isn't left" job advance "$id" build
expect "flagged carries on to review" job advance "$id" review
to_gate last-round-limit
job_state "$id" 'j["round_limit"] = j["round"]'
checks "$id" 1 PASS over-limit
expect "over the limit goes to a human" job advance "$id" needs-human
expect "and the decision says no round was left" grep -q "no round is left" "factory/jobs/$id/decision.md"

echo "Escalating for another reason takes the flagged table along"
to_gate along
job_state "$id" 'j["round_limit"] = j["round"]'
checks "$id" 1 PASS flagged
job advance "$id" review >/dev/null
printf 'VERDICT: PASS\n' > "factory/jobs/$id/round-1/review-code.md"
job advance "$id" approve >/dev/null
printf 'ESCALATE\n\n## Why\nA product decision.\n' > "factory/jobs/$id/decision.md"
expect "needs-human" job advance "$id" needs-human
same "the comment has the decision and the table" "True" "$(gh_read "'A product decision.' in s['prs']['7']['comments'][0] and 'Service.Big' in s['prs']['7']['comments'][0]")"

# stub_tool METHODS: replace the tool with one that reports these methods, each (name, status, complexity, owner or None).
stub_tool() {
  cat > factory/bin/complexity <<TOOL
import json, sys
a = sys.argv[1:]
methods = [{"name": n, "owner": o or n, "file": "src/Service.cs", "line": 10, "status": s, "before": None,
            "after": {"cyclomatic": c, "nesting": 1}} for n, s, c, o in $1]
json.dump({"threshold": {"cyclomatic": 10, "nesting": 3}, "methods": methods}, open(a[a.index("--json") + 1], "w"))
print("COMPLEXITY: flagged\n\n## Flagged\n\n" + "".join("### \`%s\`\n\n| Cyclomatic complexity | %d |\n\n" % (m["name"], m["after"]["cyclomatic"])
                                                    for m in methods if m["status"] != "ok"))
TOOL
}

echo "After the merge: one issue per method still over a threshold"
to_gate improvements
checks "$id" 1 PASS flagged
# Five methods over a threshold, one of them with a lambda, and one that only grew, one that is fine and one test.
stub_tool '[("Service.Big", "flagged", 12, None), ("Service.Big > Select", "flagged", 11, "Service.Big"),
            ("Service.Old", "existing", 14, None), ("Service.Worse", "flagged", 15, None), ("Service.Known", "existing", 13, None),
            ("Service.Target", "existing", 16, None), ("Service.Grew", "flagged", 8, None), ("Service.Fine", "ok", 2, None),
            ("Tests.Long", "ok", 30, None)]'
refuse "improvements before the merge" job improvements "$id"
# The PR is merged and has closed its issue, which was the issue for Service.Target.
gh_state "s['prs']['7'].update(state='MERGED', mergeCommit={'oid': 'HEAD'})
s['issues']['1'].update(title='Needs improvement: Service.Target', labels=['factory', 'needs-improvement'], state='CLOSED')
s['issues'].update({'20': {'title': 'Needs improvement: Service.Old', 'labels': ['needs-improvement'], 'state': 'CLOSED', 'comments': []},
                    '21': {'title': 'Needs improvement: Service.Worse', 'labels': ['needs-improvement'], 'state': 'CLOSED', 'comments': []},
                    '22': {'title': 'Needs improvement: Service.Known', 'labels': ['needs-improvement'], 'comments': []}})"
expect "queue sees the merge and says the job owes issues" queue_has "^improve	1	$id	merged"
same "the job is merged" "merged" "$(stage "$id")"
out=$(job improvements "$id")
expect "a method with no issue waits for its analysis" grep -q "^analyse	improve-1.md	Service.Big	src/Service.cs:10" <<<"$out"
expect "an open issue is left alone" grep -q "^exists	#22	Service.Known" <<<"$out"
expect "a closed issue is left alone when the method is no worse" grep -q "^exists	#20	Service.Old" <<<"$out"
expect "a closed issue whose method got worse waits for a new analysis" grep -q "^analyse	improve-5.md	Service.Worse" <<<"$out"
expect "the job's own issue, closed by its PR, is the issue for its method" grep -q "^exists	#1	Service.Target" <<<"$out"
same "five methods: not the one that only grew, the fine one or the test" "5" "$(wc -l <<<"$out" | tr -d ' ')"
same "and it is told the method is still over a threshold" "True" "$(gh_read "'still over a threshold' in s['issues']['1']['comments'][-1]['body'] and '| 16 |' in s['issues']['1']['comments'][-1]['body']")"
same "nothing is reopened" "CLOSED CLOSED CLOSED" "$(gh_read "s['issues']['1']['state']") $(gh_read "s['issues']['20']['state']") $(gh_read "s['issues']['21']['state']")"
same "nothing is opened without an analysis" "5" "$(gh_read "len(s['issues'])")"
expect "queue still shows the job" queue_has "^improve	1	$id	merged"
printf 'What drives the numbers: a loop.\n' > "factory/jobs/$id/improve-1.md"
printf 'It grew.\n' > "factory/jobs/$id/improve-5.md"
out=$(job improvements "$id")
expect "the analysis is opened as an issue" grep -q "^opened	#23	Service.Big" <<<"$out"
same "with the title that is its identity, and the label" "Needs improvement: Service.Big needs-improvement" "$(gh_read "s['issues']['23']['title'] + ' ' + ','.join(s['issues']['23']['labels'])")"
same "the body has the analysis, where it was measured, whose factory and the justification" "True" "$(gh_read "all(t in s['issues']['23']['body'] for t in ['a loop.', 'blob/HEAD/src/Service.cs#L10', 'PR #7', 'run by @operator', 'The loop is the import itself.'])")"
expect "the method that got worse gets a new issue" grep -q "^opened	#24	Service.Worse" <<<"$out"
same "which names the closed one, and the closed one stays closed" "True CLOSED" "$(gh_read "'#21, is closed' in s['issues']['24']['body']") $(gh_read "s['issues']['21']['state']")"
expect "the files are renamed with the issue numbers" test -f "factory/jobs/$id/improve-1-23.md" -a -f "factory/jobs/$id/improve-5-24.md"
job improvements "$id" >/dev/null
same "running it again opens nothing and says nothing twice" "7 1" "$(gh_read "len(s['issues'])") $(gh_read "sum('still over a threshold' in c['body'] for c in s['issues']['1']['comments'])")"
refuse "queue no longer shows the job" queue_has "^improve"

echo "Without a complexity block nothing is measured"
to_gate no-complexity
config 'c.pop("complexity")'
checks "$id" 1 PASS
expect "the gate's pass goes to review" job advance "$id" review
gh_state "s['prs']['7'].update(state='MERGED', mergeCommit={'oid': 'HEAD'})"
job queue >/dev/null
same "the job is merged" "merged" "$(stage "$id")"
refuse "and owes no issues" queue_has "^improve"
expect "improvements says nothing is measured" grep -q "no complexity block" <<<"$(job improvements "$id")"

echo "After the merge: another factory opens the same issue in the same moment"
to_gate twin
checks "$id" 1 PASS flagged
stub_tool '[("Service.Big", "flagged", 12, None)]'
gh_state "s['prs']['7'].update(state='MERGED', mergeCommit={'oid': 'HEAD'}); s['rival_issue'] = True"
job queue >/dev/null
job improvements "$id" >/dev/null
printf 'A loop.\n' > "factory/jobs/$id/improve-1.md"
out=$(job improvements "$id")
expect "the one opened first keeps the title" grep -q "^exists	#3	Service.Big" <<<"$out"
same "ours is closed and says which one stays, theirs is open" "CLOSED True OPEN" "$(gh_read "s['issues']['4']['state']") $(gh_read "'#3, which stays' in s['issues']['4']['comments'][-1]['body']") $(gh_read "s['issues']['3'].get('state', 'OPEN')")"
refuse "and the job owes nothing more" queue_has "^improve"

echo "The dashboard's backlog"
setup backlog
dash() { "$PY" -X utf8 factory/bin/dashboard "$@"; }
# bl EXPRESSION: print a value from `dash backlog`, with `i` the issues by number.
bl() { "$PY" -c 'import json,sys; b = json.loads(sys.argv[1]); i = {x["number"]: x for x in b["issues"]}; print(eval(sys.argv[2]))' "$(dash backlog)" "$1"; }
# asked EXPRESSION: print a value from the stub claude's first call, with `c` its arguments and prompt.
asked() { "$PY" -c 'import json,sys; c = json.loads(open(sys.argv[1]).readline()); a = c["args"]; print(eval(sys.argv[2]))' "$CLAUDE_LOG" "$1"; }
mkdir -p .claude/agents
cp "$FACTORY_DIR/../.claude/agents/readiness.md" .claude/agents/
gh_state 's["issues"]["3"] = {"title": "Waiting for a run", "labels": ["factory", "frontend"], "comments": []}
s["issues"]["4"] = {"title": "Done long ago", "labels": [], "state": "CLOSED", "comments": []}'
job create 1 >/dev/null
same "open issues with no job here: not the one with a job, not the closed one" "[2, 3]" "$(bl 'sorted(i)')"
same "one isn't labeled, one waits for a run" "[False, True]" "$(bl '[i[2]["queued"], i[3]["queued"]]')"
same "the other labels are shown, the queue label isn't" "['frontend']" "$(bl 'i[3]["labels"]')"
same "nothing is analysed before someone asks" "None" "$(bl 'i[2]["analysis"]')"
refuse "and nothing is written for it" test -e factory/jobs/.backlog
: > "$CLAUDE_LOG"
expect "analyse an issue" dash analyse 2
expect "the issue is written as quoted data" grep -q '> Body' factory/jobs/.backlog/2/issue.md
same "the reply is saved from its verdict line" "READY: yes" "$(head -1 factory/jobs/.backlog/2/readiness.md)"
same "the agent gets only tools that read, and no MCP servers" "['readiness', 'Read,Grep,Glob', True]" "$(asked '[a[a.index("--agent") + 1], a[a.index("--tools") + 1], "--strict-mcp-config" in a]')"
same "the prompt names the issue file, and has none of the issue's text" "[True, False, False]" "$(asked '["factory/jobs/.backlog/2/issue.md" in c["prompt"], "Unlabeled" in c["prompt"], "Body" in c["prompt"]]')"
same "the backlog has the verdict and the cost" "['yes', 'ACCEPT', 0.25, False]" "$(bl '[i[2]["analysis"][k] for k in ("ready", "expect", "cost_usd", "stale")]')"
expect "the job queue doesn't take the analysis for a job" queue_has "^resume	1	"
gh_state 's["issues"]["2"]["updated"] = "2026-02-01T00:00:00Z"'
same "an issue that changed since is marked" "True" "$(bl 'i[2]["analysis"]["stale"]')"
CLAUDE_REPLY="I think it is fine." refuse "a reply without a verdict" dash analyse 2
same "the failure is kept for the card, and the old verdict is gone" "[True, None]" "$(bl '["no `READY: yes`" in i[2]["analysis"]["error"], i[2]["analysis"]["ready"]]')"
refuse "and so is the old analysis" test -e factory/jobs/.backlog/2/readiness.md
refuse "a closed issue isn't analysed" dash analyse 4
same "nothing is labeled by an analysis" "" "$(labels 2)"
expect "label an issue for the factory" dash label 2
same "it has the queue label" "factory" "$(labels 2)"
same "and is queued in the backlog" "True" "$(bl 'i[2]["queued"]')"
expect "the job queue has it as new" queue_has "^new	2"
refuse "a closed issue isn't labeled" dash label 4
refuse "bad arguments" dash label two

echo "The dashboard's server"
setup server
gh_state 's["issues"]["3"] = {"title": "Another", "labels": [], "comments": []}'
dash --port 0 > "$TMP/dash.out" 2>&1 &
DASH_PID=$!
for _ in $(seq 150); do grep -q '^http://' "$TMP/dash.out" && break; sleep 0.2; done
expect "the server starts" grep -q '^http://' "$TMP/dash.out" || sed 's/^/        /' "$TMP/dash.out"
out=$("$PY" - "$(head -1 "$TMP/dash.out")" <<'EOF'
import json, sys, urllib.error, urllib.request
base = sys.argv[1].rsplit("/", 1)[0]
def call(path, method="GET", headers={}):
    req = urllib.request.Request(base + path, method=method, headers=headers, data=b"" if method == "POST" else None)
    try:
        with urllib.request.urlopen(req, timeout=20) as res:
            return res.status, res.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
ours = {"X-Factory": "dashboard"}
print("page", call("/dashboard.html")[0])
status, body = call("/api/backlog")
print("backlog", status, sorted(i["number"] for i in json.loads(body)["issues"]))
print("name", json.loads(body)["repo"])
print("other-host", call("/api/backlog", headers={"Host": "evil.example"})[0])
print("post-without-header", call("/api/backlog/2/label", "POST")[0])
print("post-other-host", call("/api/backlog/2/label", "POST", {**ours, "Host": "evil.example"})[0])
print("label", call("/api/backlog/2/label", "POST", ours)[0])
print("label-missing", call("/api/backlog/9/label", "POST", ours)[0])
print("unknown", call("/api/backlog/2/delete", "POST", ours)[0])
print("queued", [i["queued"] for i in json.loads(call("/api/backlog")[1])["issues"]])
EOF
)
kill "$DASH_PID" 2>/dev/null
wait "$DASH_PID" 2>/dev/null
expect "it serves the page" grep -q '^page 200$' <<<"$out"
expect "and the backlog" grep -q '^backlog 200 \[1, 2, 3\]$' <<<"$out"
expect "a request addressed to another host is refused" grep -q '^other-host 403$' <<<"$out"
expect "a POST that isn't from the page is refused" grep -q '^post-without-header 403$' <<<"$out"
expect "also with the header, when it is addressed to another host" grep -q '^post-other-host 403$' <<<"$out"
expect "the page's own POST labels the issue" grep -q '^label 200$' <<<"$out"
same "on GitHub" "factory" "$(labels 2)"
expect "the backlog names the repo, for the page's title" grep -q '^name repo$' <<<"$out"
expect "a refusal comes back as one" grep -q '^label-missing 409$' <<<"$out"
expect "nothing else can be asked of an issue" grep -q '^unknown 404$' <<<"$out"
expect "and the backlog shows the label at once" grep -q '^queued \[True, True, False\]$' <<<"$out"

echo "The dashboard's port"
setup dashboard-port
# A port that is free now, saved in config.json, so the dashboard needs no --port.
PORT=$("$PY" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
config "c['ports']['dashboard'] = $PORT"
dash > "$TMP/dash-port.out" 2>&1 &
DASH_PID=$!
for _ in $(seq 150); do grep -q '^http://' "$TMP/dash-port.out" && break; sleep 0.2; done
kill "$DASH_PID" 2>/dev/null
wait "$DASH_PID" 2>/dev/null
same "it serves on the port in config.json" "http://127.0.0.1:$PORT/dashboard.html" "$(head -1 "$TMP/dash-port.out")"
config "c['ports']['dashboard'] = 'eight thousand'"
expect "the doctor says when it isn't a port" grep -qF '`ports.dashboard` must be a port' <<<"$("$PY" -X utf8 factory/bin/doctor 2>&1)"

echo "No test reaches the real gh"
setup stubs
# Every gh in factory/bin starts in job's gh_run, which takes a stub when there is one. Apart from it,
# `gh` is named only where the doctor checks that it is installed.
same "factory/bin starts gh in one place only" "" "$(grep -nE "[\"']gh[\"']" "$FACTORY_DIR"/bin/* | grep -vE 'stub\("gh"\) or \["gh"\]|for tool in \(')"
out=$(FACTORY_STUBS="$TMP/no-stubs" job create 1 2>&1)
same "with the stub missing, the job is refused" "1" "$?"
expect "and says why, not what the real gh answered" grep -qF "FACTORY_STUBS has no gh" <<<"$out"
refuse "and starts no job" test -e factory/jobs/1-add-a-thing/job.json
refuse "the real gh was never reached, by any case" test -e "$TMP/real-gh"

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
