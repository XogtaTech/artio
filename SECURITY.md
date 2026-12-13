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

## Audits so far

Security testing of Artio so far has been internal only: our own reviews and
assessments, dependency scanning in CI and fuzzing. No third party has audited
any part, and none holds a certification.
