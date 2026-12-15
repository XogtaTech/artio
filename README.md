# Artio

The Artio data platform from Xogta Technologies: regulated records from any
source to every cloud's lakehouse, protected before they touch a disk. This
repository is the platform's front door. Each part lives in its own
repository, linked here as a git submodule at the commit this level was last
tested with.

<img src="assets/artio-mark-512.png" alt="The Artio mark: a bear protecting its cub even inside a fortress" width="96" align="right">

Artio is named for the Celtic bear goddess. The mark is a bear protecting
its cub even inside a fortress: data protected where it already sits behind
the walls, not only at the edge. Sensitive columns are tokenised or encrypted
inside the extract, on premises, before any file is written.

## Start here

| You want to | Go to |
|---|---|
| See what Artio is, how the parts connect, and how it compares with DuckDB, Polars and Spark | `index.html`, the platform page |
| Run the whole platform on one machine | [Run the demo](#run-the-demo) below, then `artio-ingest/deploy/platform-demo/RUNBOOK.md` |
| Read a source Artio does not have yet | [Add your own source](#add-your-own-source) below |
| Read or write mainframe files without the platform | `mainframeconv/` (a command-line converter) or `mainframego/` (the Go library) |
| Build or change one part | That part's own `README.md`; each repository has its own `ci/check.sh`, the gate its CI runs (in a clone; the full-source download leaves CI out) |

## Get everything

    git clone --recurse-submodules https://github.com/xogtatech/artio.git
    cd artio

GitHub's **Download ZIP** button does not work for this repository: it leaves
every part's folder empty, because GitHub's archives skip submodules. Clone as
above, or download `artio-<version>-full-source.zip` from the
[releases](https://github.com/xogtatech/artio/releases) page, which holds
every part at its pinned commit, without CI files (`.github/`, `ci/`).

The repositories land side by side under `artio/`, which is the layout the
platform demo expects: it runs every part together. Building does not need
it. Each repository builds on its own, and each command installs from its
module path, with its sibling modules required by version:

    go install github.com/xogtatech/artio-ingest/artio-extract/cmd/artio-extract@v1.4.0
    go install github.com/xogtatech/artio-etl/cmd/artio-etl@v1.4.0

(Go 1.26 or later; `go` fetches the toolchain a module asks for. Use `@main`
for the newest commit.)

Already cloned without them:

    git submodule update --init

To move every part to its newest `main`:

    git submodule update --remote

## Status

What is true today, in three words used the same way in every part:

- **Production-proven** (has run a customer's production workload):
  **none of Artio yet.**
- **Live-tested** (run end to end against real servers, files and clouds in
  a recorded run whose evidence is committed): ingestion from mainframe files
  and 16 source kinds, the five protection modes against a real Custody and
  Keyring, Iceberg commits through Glue, BigLake, Unity Catalog, Polaris and
  REST catalogs, the transform engines, scheduling through Artio Orchestra
  across a laptop, EKS, GKE and AKS, and Iceberg replication between clouds.
  The records are in each part's README and in
  `artio-ingest/deploy/platform-demo/`.
- **Early access** (code complete and tested, no recorded live run): the
  managed-cloud runners in artio-orchestra, Snowflake and on-premises
  replication pairs in artio-dr, the multi-host estate installer, the
  authoring UI and API (dev-phase), and the AIX builds.

Every part has a tagged release, and this repository pins each submodule to
it. Platform core (BSL 1.1): artio-ingest v1.4.0, artio-etl v1.4.0,
artio-orchestra v1.2.0, artio-custody v1.2.0, artio-keyring v1.3.0 and
artio-dr v1.2.0. Apache-2.0 libraries and connectors: artio-connect v1.2.0,
artio-hana v0.2.1, artio-connector-mongodb v0.4.0, gomainframe v1.4.0,
mainframeconv v1.2.0, thriftsasl v1.0.1 and avroguard v0.1.0.

## Limits

- **PII classification reduces the review; it does not replace it.** The
  onboarding classifier found 78.3% of the personal columns in schemas it was
  not tuned on and 88.2% in the one it was built against, on synthetic data
  (`artio-ingest/deploy/scale/artifacts/CLASSIFIER-RECALL-2026-12.md`; 45.7%
  in August, before its name check was fixed). A person confirms every column;
  protection follows the contract, not the proposal.
- **Minting is the slow path.** New cards are minted at about 100,000 to
  125,000 a second across a ten-server lab estate; repeat loads, which find
  every card and person already held, ran at 2.1M rows/s with five source
  kinds at once and 3.75M with one mainframe feed on each of six servers.
- **Installed connectors are sandboxed only on Linux, and signed only if you
  ask.** With trusted keys configured, an unsigned connector is refused. On
  Linux, Landlock and a seccomp deny-list confine its files and syscalls.
  Its network is limited by TCP port only, and only when a signed manifest
  says so. On macOS and Windows there is no sandbox. Either way a connector
  is handed the source's credential (see
  [Add your own source](#add-your-own-source)).
- **Secrets come from files by default.** Every part reads a secret `NAME`
  from the owner-only file that `NAME_FILE` names, and refuses it as a plain
  environment variable at startup, naming the variable to move. To accept
  the variable instead, with one warning each, pass `-allow-env-secrets`
  (`--allow-env-secrets` for Orchestra) or set `ARTIO_ALLOW_ENV_SECRETS=1`.
  Variables a library reads for itself, such as `PGPASSWORD` or a cloud
  SDK's own, are outside that rule.
- **Security testing so far is internal**, and nothing is certified. See
  [SECURITY.md](SECURITY.md).
- **One machine per transform**: the Go engine scales up, not out; a larger
  table goes to the PySpark engine, measured on one machine only.
- Delta Lake is append only. Hive ACID tables, Ranger policies and grants are
  not replicated.

## The parts

| Path | Repository | What it is | Licence |
|---|---|---|---|
| `artio-ingest/` | artio-ingest | Extract, protect, transfer and load; the onboarding UI and API; the platform demo | BSL 1.1 |
| `artio-etl/` | artio-etl | The Go transform engine, and the PySpark engine that runs the same pipeline document | BSL 1.1 |
| `artio-orchestra/` | artio-orchestra | Scheduling across on-premises and cloud agents, with AutoSys, Control-M and Tidal importers | BSL 1.1 |
| `artio-custody/` | artio-custody | Card tokenisation vault: random tokens with no mathematical link to the card number | BSL 1.1 |
| `artio-keyring/` | artio-keyring | A data key per person, and erasure by destroying it | BSL 1.1 |
| `artio-dr/` | artio-dr | Iceberg replication between clouds, and disaster recovery for HDFS and Hive | BSL 1.1 |
| `artio-connect/` | [artio-connect](https://github.com/xogtatech/artio-connect) | The connector SDK: the contract a source connector implements, its conformance suite, and the protocol that runs a connector as its own program. v1.2.0 | Apache 2.0 |
| `artio-hana/` | [artio-hana](https://github.com/xogtatech/artio-hana) | SAP HANA connector, compiled into the platform. v0.2.1 | Apache 2.0 |
| `artio-connector-mongodb/` | [artio-connector-mongodb](https://github.com/xogtatech/artio-connector-mongodb) | MongoDB connector run as its own program: the worked example of adding a source. v0.4.0 | Apache 2.0 |
| `mainframego/` | [gomainframe](https://github.com/xogtatech/gomainframe) | COBOL copybooks, EBCDIC and packed decimals in pure Go, read and written | Apache 2.0 |
| `mainframeconv/` | mainframeconv | Converter from mainframe files to Parquet, Avro, CSV and JSON, and back to mainframe files | Apache 2.0 |
| `thriftsasl/` | thriftsasl | Thrift SASL transport with Kerberos, used by artio-dr | Apache 2.0 |
| `avroguard/` | avroguard | Bounds-checks Avro files before decoding (GO-2026-5046/5047/5048), used by artio-dr, artio-custody and artio-ingest | Apache 2.0 |

gomainframe sits at `mainframego/`, the folder name the platform's scripts use.

## Run the demo

    cd artio-ingest/deploy/platform-demo
    ./setup.sh

then `RUNBOOK.md` in that directory. One sequence exercises every part above:
three business days through Artio Orchestra; the EHR set in 16 source kinds
(ten databases, among them SAP HANA through its connector and MongoDB
through one run as its own program, and six file formats, EBCDIC read a
second way by mainframeconv); the EHR and bank databases onboarded through
the UI; and Artio DR replicating the lake to a second catalog and a
Kerberized Hadoop and Hive.

It runs on Linux and on a Mac (Colima, with Rosetta for the amd64-only
engines). SAP HANA express needs an x86_64 Linux host; on a Mac every other
kind runs.

## Add your own source

A source Artio does not read yet is a connector: three methods against
[artio-connect](https://github.com/xogtatech/artio-connect), checked by its
conformance suite.

- **Run it as its own program**, and a released platform picks it up with
  nothing rebuilt: build it as `artio-connector-<name>` with `process.Serve()`
  in its `main`, and put the executable in `~/.artio/connectors` (or
  `$ARTIO_CONNECTORS_DIR`). It then appears on the onboarding page, in
  contracts and in Orchestra pipelines like any built-in source. The
  credential reaches it on standard input only, and it runs with an
  environment of its own. [artio-connector-mongodb](https://github.com/xogtatech/artio-connector-mongodb)
  is the example to copy.

  **Signatures.** Sign it with artio-connect's `artio-connect-sign` and
  set `ARTIO_CONNECTORS_TRUSTED_KEYS` on the platform. A connector that is
  unsigned, signed by another key, or changed since signing is then refused
  before it runs. Without trusted keys signatures are not checked, and the
  platform warns once unless `ARTIO_CONNECTORS_ALLOW`, a `sha256sum`-format
  list of vetted executables, pins them instead; that list still works
  alongside signatures.

  **Sandbox, Linux only.** By default, as far as the kernel allows:
  - Landlock limits the connector to reading its own directory and system
    files, and writing only a private temporary directory.
  - A signed manifest can limit TCP connections to listed ports, or forbid
    them (Linux 6.7 or later). Hosts and UDP are not limited.
  - A seccomp deny-list removes ptrace, mount, namespaces, bpf and similar
    calls.
  - `no_new_privs` is set and core dumps are off.

  Use `ARTIO_CONNECTORS_SANDBOX_READ` to grant a file such as a TLS CA, and
  `ARTIO_CONNECTORS_SANDBOX=strict|off`. **macOS and Windows get
  signatures only.** Keep the connectors directory writable only by the
  platform's account. What is and is not enforced is listed in artio-ingest's
  `artio-extract/README.md` and artio-connect's
  `docs/design/connector-trust.md`.
- **Or compile it in**, as [artio-hana](https://github.com/xogtatech/artio-hana)
  is: a blank import in artio-extract's `connectors.go`, for a source that
  ships with the platform.

The protocol between the platform and a connector's program is
`PROTOCOL.md` in artio-connect.

## Security and licence

Report vulnerabilities in any part to **security@xogtatech.com**
([SECURITY.md](SECURITY.md)); other questions to contact@xogtatech.com.

The platform core is under the Business Source License 1.1: anyone may read,
modify, build and run it for development, testing and evaluation; production
use is free for an organisation that, with its affiliates, has fewer than 50
employees and less than US$50 million annual gross revenue; other production
use needs a commercial licence, and no use under the grant may offer it to
third parties as a hosted or managed service. Each version becomes Apache-2.0
four years after its first public release. The libraries marked Apache 2.0
above are Apache-2.0 now.
