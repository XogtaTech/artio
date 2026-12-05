# Artio

The Artio data platform from Xogta Technologies: regulated records from any
source to every cloud's lakehouse, protected before they touch a disk. This
repository is the platform's top level. Each part lives in its own repository,
linked here as a git submodule at the commit this level was last tested with.

`index.html` is the platform page: how the parts connect, the measured results
against DuckDB, Polars and Spark, the advantages and limits, and how a bank or
a healthcare organisation uses it across clouds.

## Get everything

    git clone --recurse-submodules git@github.com:XogtaTech/artio.git
    cd artio

The repositories land side by side under `artio/`, which is the layout the
builds and the platform demo expect: artio-ingest builds against artio-keyring
beside it, and artio-etl against artio-ingest. Already cloned without them:

    git submodule update --init

To move every part to its newest `main`:

    git submodule update --remote

## The parts

| Path | Repository | What it is |
|---|---|---|
| `artio-ingest/` | artio-ingest | Extract, protect, transfer and load; the onboarding UI and API; the platform demo |
| `artio-etl/` | artio-etl | The Go transform engine, and the PySpark engine that runs the same pipeline document |
| `artio-orchestra/` | artio-orchestra | Scheduling across on-premises and cloud agents, with AutoSys, Control-M and Tidal importers |
| `artio-custody/` | artio-custody | Card tokenisation vault: random tokens with no mathematical link to the card number |
| `artio-keyring/` | artio-keyring | A data key per person, and erasure by destroying it |
| `artio-dr/` | artio-dr | Iceberg replication between clouds, and disaster recovery for HDFS and Hive |
| `mainframego/` | gomainframe | COBOL copybooks, EBCDIC and packed decimals in pure Go; published module, Apache 2.0 |
| `mainframeconv/` | mainframeconv | Converter from mainframe files to Parquet, Avro, CSV and JSON; Apache 2.0 |
| `thriftsasl/` | thriftsasl | Thrift SASL transport with Kerberos, used by artio-dr; Apache 2.0 |

gomainframe sits at `mainframego/`, the folder name the platform's scripts use.

## Run the demo

    cd artio-ingest/deploy/platform-demo
    ./setup.sh

then `RUNBOOK.md` in that directory: the estate, three business days, and the
EHR and bank sets onboarded through the UI.
