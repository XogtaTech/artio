# Security policy

## Reporting a vulnerability

Email **security@xogtatech.com**, for this repository and for every Artio part
it links as a submodule. Please do not open a public issue for a
vulnerability.

Say which part and commit, what you found, how to reproduce it, and what an
attacker gains. A proof of concept helps but is not required. We aim to
acknowledge a report within 3 business days, keep you told as we work on it,
and agree a disclosure date with you. We credit reporters who want to be
credited.

There is no bug bounty: we cannot pay for reports.

## What is in scope

The code of the Artio parts on their `main` branches, and the published
versions of the libraries:

| Part | Repository |
|---|---|
| Extract, protect, transfer and load; onboarding UI and API | artio-ingest |
| Transform engines | artio-etl |
| Scheduling | artio-orchestra |
| Card tokenisation vault | artio-custody |
| Per-person keys and erasure | artio-keyring |
| Replication and disaster recovery | artio-dr |
| Connector SDK and connectors | artio-connect, artio-hana, artio-connector-mongodb |
| Mainframe libraries and converter | gomainframe, mainframeconv |
| Thrift SASL transport | thriftsasl |
| Avro input guard | avroguard |

Each repository's own `SECURITY.md`, where it has one, says more precisely
what is in and out of it.

Not in scope: the demonstration estate (`artio-ingest/deploy/platform-demo`)
and the other test rigs, which use demonstration passwords and certificates on
purpose; this repository's `index.html` page; and findings that need an
attacker who already controls the host or the account that runs a part.

## Known faults of earlier releases

Use the latest platform release. The release page of each earlier one from
`v1.0.0` on begins with its known faults and what to do until you have
upgraded: <https://github.com/XogtaTech/artio/releases>. (`v1.0.0.101` is a
tag alone: it was never published as a release. Do not build from it.) Three
of them matter most: in every release before `v1.0.0.200`, a run could
replace an earlier run's file, and rows with it, in the cases that the page
of `v1.0.0.106` names; in every release before `v1.0.0.106`, remains of an
erased key can stay in the Keyring database's own files and log, and in
`v1.0.0.104` and `v1.0.0.105` a vault with its keys in a KMS can lose them
after a key set was damaged on the disk. From `v1.0.0.106` on the remains go
once you have set up the Keyring's nightly run, which is off until you do.

## Security scanning in CI

Every repository with a part of Artio runs the same security scan as a gate on each pull
request, on each push to `main` and weekly:
[`.github/workflows/security-scan.yml`](.github/workflows/security-scan.yml)
in this repository, which each one calls pinned by commit. It runs Semgrep,
gosec, govulncheck, Bandit, pip-audit, Trivy, OSV-Scanner, Checkov, hadolint,
ShellCheck, PSScriptAnalyzer, actionlint and gitleaks (the full git history on the weekly run),
each at a pinned version and checksum. The pull request fails on any code or
configuration finding at medium severity or above that is not suppressed with
a stated reason, any dependency advisory at medium or above that has a fixed
release, one at high or above without a fix unless the repository says in
writing why it waits for one, and any reachable Go vulnerability. Every tool's SARIF report is kept
with the run.

From Artio 1.0.0 SP1 (`v1.0.0.100`), the scan blocks the merge, not only the
check: `main` in each of these repositories is a protected branch whose required
checks are the six security-scan jobs and `ci-required` (the repository's whole
CI, which always reports, so a documentation-only change is not held up). In
this platform repository `demo-required` (the demo image built and its demo
run, on x86-64 and Arm) is required as well. Artio's Avro fork
(`github.com/xogtatech/avro/v2`) is held to its six security-scan jobs and its
whole build and test matrix. Administrators are held to the same checks, and
force-pushes and deletions of `main` are refused. Every SP1 component release,
every release in SP1's hotfixes (`v1.0.0.101` to `v1.0.0.106`) and every one in
SP2 (`v1.0.0.200`) and its hotfix (`v1.0.0.201`) was merged under these rules.
Earlier releases ran the same scans on every pull request but did not enforce
them on merge.

The rule is visible from outside: every pull request lists its required checks,
and one that fails a scan cannot be merged. thriftsasl
[#9](https://github.com/xogtatech/thriftsasl/pull/9) is the test of it: its
whole CI passed, two scans failed, GitHub held it as blocked, and it was closed
unmerged. [`required-checks.json`](required-checks.json) has each repository's
rule as GitHub's branch-protection settings gave it when the release was
prepared, the release notes show it, and `scripts/platform.py check` fails when
a repository lacks one of these checks.

## Audits so far

Security testing of Artio so far has been internal only: our own reviews and
assessments, dependency scanning in CI and fuzzing. No third party has audited
any part, and none holds a certification.
