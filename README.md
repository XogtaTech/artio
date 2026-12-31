# Artio

The Artio data platform from Xogta Technologies: regulated records from
mainframes, databases, files and streams to the lakehouse on AWS, Google
Cloud or Azure, protected before they touch a disk. This
repository is the platform's front door. Each part lives in its own
repository, linked here as a git submodule at the commit this level was last
tested with.

**Who it is for.** Banks, insurers, healthcare and any organisation that
has to prove what happened to regulated data on its way to a lakehouse, and
runs the platform itself, on premises or in its own cloud accounts.

**Try it, with one command.** On a Mac, on Linux and in a WSL 2 terminal:

    curl -fsSL https://downloads.xogtatech.com/demo.sh | sh

On Windows, in PowerShell:

    irm https://downloads.xogtatech.com/demo.ps1 | iex

It looks at what the demo needs and asks before it installs or starts anything; then it
finds free ports and starts the whole platform. It works with Docker's free engine, Podman,
Rancher Desktop, Colima or Docker Desktop, and never installs Docker Desktop itself. It takes 10 to
25 minutes, by the machine and its connection, 8 GB of memory (12 are better) and 20 GB of
free disk. At the end it shows one customer and one card as the bank has them and as
they are in the lake, and leaves five consoles open to look at. The two scripts are
[`demo.sh`](demo.sh) and [`demo.ps1`](demo.ps1); read them first, if you like. The demo's container runs with `--privileged` and is
started through Docker's socket, which is root on the machine that Docker runs on; the scripts
name its image by SHA-256 digest. The same with Docker alone:

    docker run --rm --privileged -v /var/run/docker.sock:/var/run/docker.sock ghcr.io/xogtatech/artio-demo

**Pilot it on your data.** One of your feeds, into your cloud, protected,
lineage-recorded and checked by the qualification exercise, with its evidence
report at the end. A paid pilot at a fixed fee, credited against the first
year's licence. Pilots, commercial licences and questions:
**contact@xogtatech.com**.

## Architecture

<img src="assets/architecture.svg" alt="Rows stream from sources on premises through artio-extract, which swaps card numbers for tokens through Artio Custody and encrypts identities through Artio Keyring, so only tokens and ciphertext cross to the Iceberg lakehouse. artio-etl transforms on one machine, or the same pipeline runs on Spark at scale. Artio Orchestra schedules every job, and each run records lineage, metrics and evidence." width="100%">

Only the bold blue arrow crosses the on-premises boundary, and it carries
tokens and ciphertext only. The numbers match the list:

1. **Nothing leaves on premises unprotected.** artio-extract streams rows from the source and protects them in flight: card numbers tokenised and identities encrypted, batch by batch, before anything is written. Nothing is staged in the clear, and if the vault cannot be reached the run stops rather than write a plain value. What reaches a cloud is tokens and ciphertext, and the run enforces it: each destination that is not a local path is held to the protected egress policy unless its own catalog entry, the contract or the run states otherwise, so a run that would send a classified column there in the clear is refused before it reads a row, naming the column.
2. **Most pipelines fit on one machine.** Every Artio engine is a single Go binary with no JVM and no cluster to keep warm. The whole platform demo, every part together, runs on one laptop.
3. **Spark when you need to scale.** A pipeline is a document, not code tied to one engine. artio-etl runs it on one machine; its PySpark engine runs the same document on Spark, and a differential harness keeps the two in agreement.
4. **Every pipeline run answers the auditor.** Each run records its lineage (OpenLineage, shown in Marquez), its metrics (Prometheus and Grafana) and its evidence: what it read, what it wrote with a digest of each file, how many rows, its quality verdicts, and which columns were protected.
5. **GDPR erasure by destroying a key.** Each person’s data is encrypted under their own key. `artio-keyring erase` destroys that key, so every copy in every dataset becomes unreadable without rewriting a file, and the erasure is written down as evidence. Backups of the key store itself made before that still hold the key until they are dropped: day 30, with one a day and 30 kept. What the key left in the database's own files goes when the vault's nightly run overwrites it. The run makes those backups too, and is off until you name a certificate and a place for them. The platform demo does this on every run: a value that opened a moment before is refused once its customer is erased.
6. **PCI: card numbers stay in one vault.** Artio Custody keeps card numbers encrypted in its vault and hands out tokens. Systems that hold only tokens, the lake and the ETL among them, stay out of PCI DSS scope.
7. **Joins work; the tokens cannot be broken.** The same card always gets the same token, so tables still join on it. The token itself is 64 random bits with no mathematical relation to the card number: there is no formula to reverse, only the vault.
8. **Key rotation, online.** Artio Keyring rotates its master keys online and resumably. Artio Custody re-encrypts its vault under a new card-number key, and rotates the key that finds a card’s token with a dual-write runbook. None of them stops the pipelines: the platform demo rotates both between business days, and the next day runs on the new keys.

## Why not the usual stack

Today the same outcome takes four products: an ingestion or replication tool
to move the data, a tokenization vault called row by row from every
pipeline, a CDC product for the changes, and home-built scripts to replicate
the lake between clouds. Each is good at its own job; the cost is in the
seams. Every seam is an integration project, a security review and a place
where the audit trail breaks, and the clear data usually lands somewhere
before it is protected. Artio is one platform: one contract per pipeline,
protection inside the extract so nothing is ever staged in the clear, and one
signed record of every run from source to replicated table.

<img src="assets/artio-mark-512.png" alt="The Artio mark: a bear protecting its cub even inside a fortress" width="96" align="right">

Artio is named for the Celtic bear goddess. The mark is a bear protecting
its cub even inside a fortress: data protected where it already sits behind
the walls, not only at the edge.

## Start here

| You want to | Go to |
|---|---|
| See what Artio is, how the parts connect, and how it compares with DuckDB, Polars and Spark | `index.html`, the platform page |
| Run the whole platform on one machine | [Run the demo](#run-the-demo) below: what a run involves, the quickest run (about 15 minutes), and how to choose what runs |
| Read a source Artio does not have yet | [Add your own source](#add-your-own-source) below |
| Read or write mainframe files without the platform | `mainframeconv/` (a command-line converter) or `mainframego/` (the Go library) |
| Build or change one part | That part's own `README.md`; each repository has its own `ci/check.sh`, the gate its CI runs (in a clone; the full-source download leaves CI out); its README or CONTRIBUTING says what it needs from the network (Go modules, and PyPI, npm or chart packages where it has them) and how to run it air-gapped |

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
it. Each repository builds on its own, with its sibling modules required by
version, and most commands install from their module path:

    go install github.com/xogtatech/artio-etl/cmd/artio-etl@v1.7.5
    go install github.com/xogtatech/artio-ingest/artio-run/cmd/artio-run@v1.9.0
    go install github.com/xogtatech/artio-ingest/artio-extract/cmd/artio-extract@v1.9.0
    go install github.com/xogtatech/artio-ingest/artio-decode/cmd/artio-decode@v1.3.4
    go install github.com/xogtatech/mainframeconv/cmd/mainframeconv@v1.5.1

(Go 1.26 or later; `go` fetches the toolchain a module asks for.) The
commands that read Avro (artio-extract and artio-decode, mainframeconv,
artio-dr's artio-drd and artio-custody's fileio) decode it with Artio's fork
of hamba/avro, which carries the fixes for GO-2026-5046/5047/5048 under its own
module path, `github.com/xogtatech/avro/v2` (v2.32.0), so every one of them
installs by version as above.

A command's module has a version of its own, which moves only when that
module changes: artio-ingest v1.13.0 ships artio-extract v1.9.0, artio-run
v1.9.0, artio-load v1.6.4, artio-ship v1.6.1 and artio-decode v1.3.4, and
its CHANGELOG lists the module versions in each release.

Already cloned without them:

    git submodule update --init

To move every part to its newest `main`:

    git submodule update --remote

## Releases

<!-- platform-release:begin (scripts/platform.py readme) -->
**Artio 1.0.0** service pack 200, build 12: tag `v1.0.0.200`, platform `1.0.0.200-12`.

| Part | Release | Version in this platform |
|---|---|---|
| `artio-connect/` | [v1.6.2](https://github.com/xogtatech/artio-connect/releases/tag/v1.6.2) | `1.6.2.1.0.0.200-12` |
| `artio-connector-mongodb/` | [v0.6.0](https://github.com/xogtatech/artio-connector-mongodb/releases/tag/v0.6.0) | `0.6.0.1.0.0.200-12` |
| `artio-custody/` | [v1.7.2](https://github.com/xogtatech/artio-custody/releases/tag/v1.7.2) | `1.7.2.1.0.0.200-12` |
| `artio-dr/` | [v1.6.1](https://github.com/xogtatech/artio-dr/releases/tag/v1.6.1) | `1.6.1.1.0.0.200-12` |
| `artio-etl/` | [v1.7.5](https://github.com/xogtatech/artio-etl/releases/tag/v1.7.5) | `1.7.5.1.0.0.200-12` |
| `artio-hana/` | [v0.3.0](https://github.com/xogtatech/artio-hana/releases/tag/v0.3.0) | `0.3.0.1.0.0.200-12` |
| `artio-ingest/` | [v1.13.0](https://github.com/xogtatech/artio-ingest/releases/tag/v1.13.0) | `1.13.0.1.0.0.200-12` |
| `artio-keyring/` | [v1.9.0](https://github.com/xogtatech/artio-keyring/releases/tag/v1.9.0) | `1.9.0.1.0.0.200-12` |
| `artio-orchestra/` | [v1.8.0](https://github.com/xogtatech/artio-orchestra/releases/tag/v1.8.0) | `1.8.0.1.0.0.200-12` |
| `avroguard/` | [v0.2.1](https://github.com/xogtatech/avroguard/releases/tag/v0.2.1) | `0.2.1.1.0.0.200-12` |
| `mainframeconv/` | [v1.5.1](https://github.com/xogtatech/mainframeconv/releases/tag/v1.5.1) | `1.5.1.1.0.0.200-12` |
| `mainframego/` | [v1.5.0](https://github.com/xogtatech/gomainframe/releases/tag/v1.5.0) | `1.5.0.1.0.0.200-12` |
| `thriftsasl/` | [v1.1.0](https://github.com/xogtatech/thriftsasl/releases/tag/v1.1.0) | `1.1.0.1.0.0.200-12` |
<!-- platform-release:end -->

Artio is released as one platform with one number, the way Cloudera Runtime
is: hadoop-common `3.1.1.7.3.1.700-158` is Hadoop 3.1.1 in Runtime 7.3.1,
service pack 700, build 158.

- The platform tag on this repository is `v1.0.0` for GA, `v1.0.0.100` for
  its first service pack, and `v1.0.0.101` and up for that service
  pack's cumulative hotfixes. `v1.0.0.200` is the second service pack. A
  release with new features is a service pack; a hotfix only corrects.
- Every artifact of one drop carries `<part's version>.<platform>.<service
  pack>-<build>`: its `-version` output, image tags and OCI annotations, Helm
  `appVersion`, the estate archives and the DR JAR. Go module tags and the
  Python and npm packages keep each part's own semver.
- The build number is one counter for the platform, committed in
  `platform.json` with every part's release. `scripts/platform.py prepare
  --platform 1.0.0 --sp 0` takes the next number and commits the manifest for
  a pull request; `scripts/platform.py check` proves each pin is its part's
  release tag. A tag then builds and publishes the drop
  (`.github/workflows/platform-release.yml`).

## Status

What is true today, in two words used the same way in every part:

- **Live-tested**: run end to end against real servers, files and clouds, in
  a recorded run whose evidence is committed.
  - Scheduling through Artio Orchestra across a laptop, AWS, Google Cloud
    and Azure.
  - Ingestion from mainframe files and 16 source kinds, with the five
    protection modes against a real Custody and Keyring.
  - Iceberg commits through Glue, BigLake, Unity Catalog, Polaris and REST
    catalogs; Delta appends into Unity Catalog; Snowflake reading the tables
    Artio wrote.
  - The transform engines on EKS, GKE and AKS.
  - Iceberg replication between clouds, continuous and in both directions,
    Unity Catalog and Polaris included.
  - The estate on leased servers: installed by the multi-host installer, and
    measured at up to 3.75 million protected rows a second.

  The records are in each part's README, in
  `artio-ingest/deploy/platform-demo/` and in
  `artio-ingest/docs/measurements/estate-2026/`.
- **Early access** (code complete and tested, no recorded live run): the
  managed-cloud runners in artio-orchestra, Snowflake and on-premises
  replication pairs in artio-dr, Snowflake and Databricks change capture in
  artio-etl, the authoring UI and API (dev-phase), and the AIX builds.

Every part has a tagged release, and this repository pins each submodule to
it. Platform core (BSL 1.1): artio-ingest v1.13.0, artio-etl v1.7.5,
artio-orchestra v1.8.0, artio-custody v1.7.2, artio-keyring v1.9.0 and
artio-dr v1.6.1. Apache-2.0 libraries and connectors: artio-connect v1.6.2,
artio-hana v0.3.0, artio-connector-mongodb v0.6.0, gomainframe v1.5.0,
mainframeconv v1.5.1, thriftsasl v1.1.0 and avroguard v0.2.1.

## Supported platforms

On premises, Artio supports **Cloudera Base on premises 7.3.1 SP3 (build 7.3.1.500) or later**, and is tested up to **7.3.5.0**, the newest release: Hadoop 3.1.1 to 3.4.2, Hive 3.1.3000, Spark 3.5.4 to 3.5.8, Impala 4.4 to 4.5, Iceberg 1.5.2 to 1.10.1, Kafka 3.4.1 to 3.9.2 and ZooKeeper 3.8. Kerberised clusters are supported: the Hive Metastore and HDFS up to privacy protection, HDFS HA nameservices and encryption zones, and Kafka over SASL GSSAPI. Cluster-side parts run on **JDK 17** and **Python 3.11** only. Each part's CI proves this against the Apache releases of those versions; each repository's README has the component table and the checks.

CDP 7.1.9 and 7.3.1 before SP3 are not supported: 7.1.9's Impala 4.0 refuses current Parquet files, and both ship Spark 3.4 or older. Upgrade the cluster to 7.3.1 SP3 or later. Nothing Cloudera has deprecated is supported either: not Spark 2, RHEL 7.9 or PostgreSQL below 14. Hive 3.1 reads Artio's timestamps through the Iceberg table, not through a plain Parquet table (HIVE-21215).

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

## Security boundary

<img src="assets/security-boundary.svg" alt="Artio's security boundary. Inside it, Artio enforces: connector trust, strict settings and the egress policy in artio-extract and artio-run, card numbers kept in Artio Custody, per-person keys in Artio Keyring, granted and audited reveal, and Orchestra's signed run evidence. Its links to Vault and KMS always verify TLS, a control file's data file must stay inside its feed,, and only tokens and ciphertext reach the lakehouse. Source systems, brokers, databases and access policy belong to the customer: Artio follows their setup, records the choice, such as a delivery's transport, in the run's evidence, and creates nothing in their systems." width="100%">

Artio enforces its rules inside its own product: its own settings are
checked strictly, and a malformed one is refused before a row is read. How a
customer's broker, database or file server is secured is the customer's
decision. Artio does not refuse that setup and creates no object in a
customer's system; it records the choice in the run's evidence instead. A
Kafka delivery records its transport (`tls` or `plaintext`) and warns when
revealed columns would travel unencrypted. A database or Kafka commit whose
answer was lost is recorded as `commit_unknown`, never as aborted, and is not
retried automatically. The decision is artio-etl's
[ADR 0004](https://github.com/xogtatech/artio-etl/blob/main/docs/adr/0004-deliveries-enforce-within-artios-boundary.md).

## The parts

| Path | Repository | What it is | Release | Licence |
|---|---|---|---|---|
| `artio-ingest/` | [artio-ingest](https://github.com/xogtatech/artio-ingest) | Extract, protect, transfer and load; the onboarding UI and API; the platform demo | [v1.13.0](https://github.com/xogtatech/artio-ingest/releases/tag/v1.13.0) | BSL 1.1 |
| `artio-etl/` | [artio-etl](https://github.com/xogtatech/artio-etl) | The Go transform engine, and the PySpark engine that runs the same pipeline document | [v1.7.5](https://github.com/xogtatech/artio-etl/releases/tag/v1.7.5) | BSL 1.1 |
| `artio-orchestra/` | [artio-orchestra](https://github.com/xogtatech/artio-orchestra) | Scheduling across on-premises and cloud agents, with AutoSys, Control-M and Tidal importers | [v1.8.0](https://github.com/xogtatech/artio-orchestra/releases/tag/v1.8.0) | BSL 1.1 |
| `artio-custody/` | [artio-custody](https://github.com/xogtatech/artio-custody) | Card tokenisation vault: random tokens with no mathematical link to the card number | [v1.7.2](https://github.com/xogtatech/artio-custody/releases/tag/v1.7.2) | BSL 1.1 |
| `artio-keyring/` | [artio-keyring](https://github.com/xogtatech/artio-keyring) | A data key per person, and erasure by destroying it | [v1.9.0](https://github.com/xogtatech/artio-keyring/releases/tag/v1.9.0) | BSL 1.1 |
| `artio-dr/` | [artio-dr](https://github.com/xogtatech/artio-dr) | Iceberg replication between clouds, and disaster recovery for HDFS and Hive | [v1.6.1](https://github.com/xogtatech/artio-dr/releases/tag/v1.6.1) | BSL 1.1 |
| `artio-connect/` | [artio-connect](https://github.com/xogtatech/artio-connect) | The connector SDK: the contract a source connector implements, its conformance suite, and the protocol that runs a connector as its own program | [v1.6.2](https://github.com/xogtatech/artio-connect/releases/tag/v1.6.2) | Apache 2.0 |
| `artio-hana/` | [artio-hana](https://github.com/xogtatech/artio-hana) | SAP HANA connector, compiled into the platform | [v0.3.0](https://github.com/xogtatech/artio-hana/releases/tag/v0.3.0) | Apache 2.0 |
| `artio-connector-mongodb/` | [artio-connector-mongodb](https://github.com/xogtatech/artio-connector-mongodb) | MongoDB connector run as its own program: the worked example of adding a source | [v0.6.0](https://github.com/xogtatech/artio-connector-mongodb/releases/tag/v0.6.0) | Apache 2.0 |
| `mainframego/` | [gomainframe](https://github.com/xogtatech/gomainframe) | COBOL copybooks, EBCDIC and packed decimals in pure Go, read and written | [v1.5.0](https://github.com/xogtatech/gomainframe/releases/tag/v1.5.0) | Apache 2.0 |
| `mainframeconv/` | [mainframeconv](https://github.com/xogtatech/mainframeconv) | Converter from mainframe files to Parquet, Avro, CSV and JSON, and back to mainframe files | [v1.5.1](https://github.com/xogtatech/mainframeconv/releases/tag/v1.5.1) | Apache 2.0 |
| `thriftsasl/` | [thriftsasl](https://github.com/xogtatech/thriftsasl) | Thrift SASL transport with Kerberos, used by artio-dr | [v1.1.0](https://github.com/xogtatech/thriftsasl/releases/tag/v1.1.0) | Apache 2.0 |
| `avroguard/` | [avroguard](https://github.com/xogtatech/avroguard) | Bounds-checks Avro files before decoding (GO-2026-5046/5047/5048), used by artio-dr, artio-custody and artio-ingest | [v0.2.1](https://github.com/xogtatech/avroguard/releases/tag/v0.2.1) | Apache 2.0 |

gomainframe sits at `mainframego/`, the folder name the platform's scripts use.

## Run the demo

The demo runs the whole platform on one machine: a retail bank's business
days, end to end, with every part above doing its real job. One command
runs it from nothing and asks no questions after it starts; every choice is
an option on that command.

### What a run involves

| Step | What happens |
|---|---|
| Setup | Picks the demo's host ports (one already in use is moved to a free one and recorded), builds the Artio tools, prepares the consoles |
| The estate | Artio Orchestra, the lake (Iceberg on S3-compatible storage), Artio Custody and Artio Keyring, Vault, Kafka, metrics, lineage, and the consoles |
| Business days | The bank's sources (the customer profile in its core database, card transactions as a mainframe file, the branch table, a Kafka stream of customer events) ingested through Artio Orchestra, with sensitive columns tokenised or enciphered inside the extract, before a file is written; then the ETL to silver and gold tables. Day 2 changes the core table and loads it incrementally |
| Key management | After day 1, on the data it loaded: the key that seals card numbers is rotated in Artio Custody, online, and the old one retired; one customer is erased under GDPR Article 17 by destroying their key in Artio Keyring (crypto-shredding: every copy of their data becomes unreadable, nothing is rewritten, and an attestation is written); and Keyring's KEK over every customer's key is rotated on an approved change and the old one retired. Day 2 then runs on the new keys |
| Onboarding sets | Two schemas, an EHR system's and a bank's, onboarded through the authoring console on each chosen database: the schema read and classified, the contract confirmed, registered in Orchestra, run in full and then incrementally |
| Artio DR | The lake replicated to a second catalog (and, if asked for, to a Kerberized Hadoop and Hive) |
| Evidence | Screenshots and records of what ran, kept under `evidence/` |

At the end it prints a summary of every step, then one customer and one card
payment as the bank has them and as they are in the lake, and what can still
be read of that customer once their key is destroyed. It leaves the consoles up:
authoring (5173), Orchestra (5174; enter `retail-banking` under Project and
press Apply), the ETL editor (5175), Grafana (3000) and lineage (3001), each on
`localhost` unless that port was taken.

### The quickest run

One database, one onboarding set, one business day, a smaller bank:

    ./run-all.sh --sources postgres --sets bank --days 1 --customers 10000

It still runs every part: the estate, a business day through Orchestra with
the data protected in the extract, one database onboarded through the
console, DR and the evidence. It takes about 15 minutes from an
empty Docker cache, most of it downloading the estate's images (about 8.5 GB
unpacked).

### Choosing what runs

| Option | What it changes |
|---|---|
| `--sources postgres,mysql,...` | The databases the sets onboard: `sqlite postgres mysql mariadb oracle sqlserver db2 sybase hana mongodb`, `all` (the default) or `none`. Each database's image is downloaded only if it is chosen. The bank's core profile lives in Oracle when Oracle is chosen, in Postgres otherwise |
| `--sets bank` | The onboarding sets: `ehr`, `bank` (the default is both) or `none`. The bank set is the quicker |
| `--days 1` | Business days (default 2). Day 1 is the first load; day 2 adds a day of changes, loaded incrementally |
| `--customers 10000` | The bank's size (default 100,000) |
| `--accept-db2-licence` | Adds Db2, with IBM's driver, whose licence this accepts. Without it Db2 is left out |
| `--with-hadoop-dr` | Adds DR's Kerberized Hadoop and Hive leg |
| `--stop-after` | Stops the estate at the end instead of leaving the consoles up |

How long it takes, measured from an empty Docker cache (most of a first run
is downloading images; a second run reuses them):

| Run | Mac (Apple silicon) | Linux or Windows (WSL 2), x86-64 |
|---|---|---|
| `--sources postgres --sets bank --days 1 --customers 10000` | about 15 minutes | about 15 minutes |
| `--sources postgres,mysql,mongodb` | about 36 minutes | not yet measured |
| Every source (Mac: 8 kinds; x86-64: all 10, with Db2) | about 2.5 hours | about 4 to 4.5 hours |

SAP HANA express runs only on an x86-64 Linux host (including WSL 2), so on
a Mac it is left out.

### Where to run it

**In a container (the easiest).** The one command at the top of this page. With
`| sh -s -- stop` it stops the demo, and what it downloaded stays for the next time; with
`| sh -s -- remove` all of it goes. In PowerShell set `$env:ARTIO_DEMO='stop'` or
`'remove'` first. Any option of `run-all.sh` can stand there too, and `all` runs every
database this machine can.

The image is [`ghcr.io/xogtatech/artio-demo`](https://github.com/xogtatech/artio/pkgs/container/artio-demo),
for x86-64 and Arm (Apple silicon) alike. Every tag is built and runs this
demo in CI before it is published. The options after the image name are
`run-all.sh`'s. `--privileged` is there only to orchestrate Docker in
Docker; Artio itself needs none of it, and with Colima or any other Docker
engine through `run-all.sh` (below), or on Kubernetes or your own cluster, no
container is privileged. The details, including how to
build the image yourself, are in
`artio-ingest/deploy/platform-demo/docker/README.md`.

**On the machine itself.** On a Mac (Colima or Docker Desktop), on Linux,
or on Windows inside WSL 2, with Go, Node, Python and Docker installed:

    cd artio-ingest/deploy/platform-demo
    ./run-all.sh --sources postgres --sets bank --days 1 --customers 10000

The prerequisites for each system are in
`artio-ingest/deploy/platform-demo/GUIDE.md`, section 1, and each step on
its own is in `RUNBOOK.md` beside it.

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
