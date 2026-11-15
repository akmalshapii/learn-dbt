# 02-bigquery: the same dbt project on Google BigQuery

This folder has the **same seeds, models and tests** as [`../01-duckdb`](../01-duckdb/README.md), built in
Google BigQuery instead of a local file. Not a single `.sql` file changed. Only the **adapter** and the
**connection** (`profiles.yml`) did.

Read the DuckDB README first for the core concepts (models, `ref()`, the DAG, materializations, tests,
selectors). This document covers what's specific to BigQuery: login, naming, region, cost and sandbox limits.

**Interactive page:** open [`docs/lineage.html`](docs/lineage.html) in a browser to see the graph, each
model's SQL compiled for BigQuery, and a DuckDB vs BigQuery comparison.

---

## Contents

1. [Quick start](#1-quick-start)
2. [What's different from DuckDB](#2-whats-different-from-duckdb)
3. [What's in this folder](#3-whats-in-this-folder)
4. [`profiles.yml` explained](#4-profilesyml-explained)
5. [Logging in: service account vs your own login](#5-logging-in-service-account-vs-your-own-login)
6. [Setting up the service account from scratch](#6-setting-up-the-service-account-from-scratch)
7. [Keeping the key safe](#7-keeping-the-key-safe)
8. [What `dbt build` does on BigQuery](#8-what-dbt-build-does-on-bigquery)
9. [Region, sandbox and cost](#9-region-sandbox-and-cost)
10. [Looking at the data in the BigQuery console](#10-looking-at-the-data-in-the-bigquery-console)
11. [Troubleshooting](#11-troubleshooting)
12. [Exercises](#12-exercises)

---

## 1. Quick start

```bash
# once, from the repo root
uv pip install --python .venv dbt-core dbt-bigquery

# add to ~/.zshrc so every terminal has them
export GCP_PROJECT_ID=<your-project-id>
export DBT_BQ_KEYFILE=~/Documents/key/learn-dbt-sa.json     # key file, OUTSIDE the repo

# every new terminal
source .venv/bin/activate
cd 02-bigquery
dbt debug          # should end with "All checks passed!"
dbt build          # about 17 s; PASS=18
```

---

## 2. What's different from DuckDB

| | `01-duckdb` | `02-bigquery` |
|---|---|---|
| Model `.sql` and test `.yml` files | ← identical → | ← identical → |
| Adapter | `dbt-duckdb` | `dbt-bigquery` |
| Where data lives | `learn_dbt.duckdb` on your laptop | Google's servers in `asia-southeast1` (Singapore) |
| Name levels | `database.schema.table` → `learn_dbt.main.customers` | `project.dataset.table` → `<project>.learn_dbt.customers` |
| `ref('stg_orders')` compiles to | `"learn_dbt"."main"."stg_orders"` | `` `<project>`.`learn_dbt`.`stg_orders` `` |
| Login | None | Service-account key (`sa`) or your Google login (`dev`) |
| Seeds are loaded by | `INSERT` | A BigQuery **load job** (uploads the CSV) |
| Full build | About 0.5 s | About 17 s (each step is a job sent over the network) |
| Cost | Free | Free tier. dbt prints **bytes processed** for each model. |
| Limits | Your laptop | Sandbox: no DML, and tables expire after 60 days (see §9) |
| `dbt_project.yml` `name` | `learn_dbt` | `learn_dbt_bq` (different, so the two never get mixed up) |

**BigQuery terms:** a **project** is roughly a database, and a **dataset** is roughly a schema. dbt uses
the word "schema" everywhere, and on BigQuery that means the dataset.

---

## 3. What's in this folder

```
02-bigquery/
├── dbt_project.yml        # same as DuckDB's except name/profile = learn_dbt_bq
├── profiles.yml           # BigQuery connection: targets `sa` (default) and `dev`; no secrets
├── seeds/                 # identical CSVs
├── models/                # identical staging + marts models and tests
├── docs/lineage.html      # interactive study page (BigQuery version)
├── target/  logs/         # created by dbt, gitignored
└── (no database file: the data lives in BigQuery)
```

---

## 4. `profiles.yml` explained

```yaml
learn_dbt_bq:
  target: sa                     # default target; override with --target dev
  outputs:
    dev:
      type: bigquery
      method: oauth              # log in as YOU (gcloud application-default login)
      project: "{{ env_var('GCP_PROJECT_ID') }}"
      dataset: learn_dbt
      location: "{{ env_var('BQ_LOCATION', 'asia-southeast1') }}"
      threads: 4
      job_execution_timeout_seconds: 300
      priority: interactive

    sa:
      type: bigquery
      method: service-account    # log in as the dbt-learn service account
      keyfile: "{{ env_var('DBT_BQ_KEYFILE') }}"
      project: "{{ env_var('GCP_PROJECT_ID') }}"
      dataset: learn_dbt
      location: "{{ env_var('BQ_LOCATION', 'asia-southeast1') }}"
      # ... same settings as dev
```

| Key | Meaning |
|---|---|
| `type: bigquery` | Use the `dbt-bigquery` adapter |
| `method` | How to log in: `oauth` (a person) or `service-account` (key file) |
| `keyfile` | Path to the service-account JSON key. Read from an env var, so the path isn't in git |
| `project` | The GCP project that holds the data and runs the queries |
| `dataset` | The dataset dbt builds into. **dbt creates it** if it doesn't exist |
| `location` | Region for the dataset and its jobs. Must match the dataset's region (see §9) |
| `threads` | How many BigQuery jobs dbt runs at once |
| `job_execution_timeout_seconds` | Fail a query that runs longer than this |
| `priority: interactive` | Run queries immediately (vs `batch`, which waits for idle capacity) |

**`{{ env_var('NAME', 'default') }}`** reads an environment variable when dbt runs, with an optional
default. This is how the file stays free of secrets and personal IDs while still being committed.
If a required variable isn't set, dbt stops with `Env var required but not provided`.

---

## 5. Logging in: service account vs your own login

| | `sa` target (default) | `dev` target |
|---|---|---|
| Who BigQuery thinks you are | `dbt-learn@<project>.iam.gserviceaccount.com` | Your Google account |
| Credential | JSON key file | Token from `gcloud auth application-default login` |
| Permissions | Only what the service account was given (BigQuery data editor and job user) | Everything your account can do (you own the project) |
| Typical use | Pipelines, CI, scheduled jobs, anything that isn't a person | Quick personal work |
| Run with | `dbt build` | `dbt build --target dev` |

A **service account** is a Google identity for software rather than a person. Giving it only the
permissions dbt needs (**least privilege**) means that if its key leaks, the damage is limited to
BigQuery in this one project.

---

## 6. Setting up the service account from scratch

This is what was done for this repo. Use it if you rebuild the setup or use another project.

```bash
PROJECT=<your-project-id>
SA=dbt-learn@$PROJECT.iam.gserviceaccount.com

# 1. BigQuery API on
gcloud services enable bigquery.googleapis.com --project $PROJECT

# 2. Create the service account
gcloud iam service-accounts create dbt-learn --display-name="dbt learning" --project $PROJECT

# 3. Give it only what dbt needs
gcloud projects add-iam-policy-binding $PROJECT \
  --member="serviceAccount:$SA" --role=roles/bigquery.dataEditor   # create/replace tables & views
gcloud projects add-iam-policy-binding $PROJECT \
  --member="serviceAccount:$SA" --role=roles/bigquery.jobUser      # run queries / load jobs

# 4. Create a key OUTSIDE the repo, readable only by you
mkdir -p ~/Documents/key && chmod 700 ~/Documents/key
gcloud iam service-accounts keys create ~/Documents/key/learn-dbt-sa.json --iam-account=$SA
chmod 600 ~/Documents/key/learn-dbt-sa.json

# 5. Tell dbt where things are (put these in ~/.zshrc)
export GCP_PROJECT_ID=$PROJECT
export DBT_BQ_KEYFILE=~/Documents/key/learn-dbt-sa.json

# 6. Check
cd 02-bigquery && dbt debug
```

For the `dev` target you only need `gcloud auth application-default login` (it opens a browser).

---

## 7. Keeping the key safe

The JSON key works like a **password that never expires**. Anyone who has the file can use the
service account's permissions until the key is deleted.

- **Keep it outside the repo.** Here that's `~/Documents/key/`. Being gitignored isn't enough: `git add -f`,
  zipping or copying the folder, or a tool that reads the project can all leak a file that sits inside it.
- **Lock its permissions** with `chmod 600` (only your user can read it).
- **Reference it only through `$DBT_BQ_KEYFILE`**, never by pasting the key or its path into committed files.
- **Backup rule:** the root `.gitignore` also blocks `*-sa.json`, `*keyfile*.json`,
  `credentials*.json`, `service-account*.json` and `.env`.
- **Don't sync it.** If iCloud "Desktop & Documents" is ever turned on, move the key somewhere else, e.g. `~/.config/gcloud-keys/`.
- **If it leaks:** Cloud console → IAM & Admin → Service Accounts → `dbt-learn` → **Keys** → delete
  the key, then create a new one (step 4 above).

An even safer setup is **impersonation**: `method: oauth` plus
`impersonate_service_account: dbt-learn@...`. There's no key file at all, because dbt borrows the service
account's identity using your own login. It's worth switching to once you're comfortable.

---

## 8. What `dbt build` does on BigQuery

The steps are the same as on DuckDB (parse → compile → execute in DAG order → test). Here is what
reaches BigQuery:

| Node | What dbt sends |
|---|---|
| Dataset | `create schema if not exists` → dataset `learn_dbt` in `asia-southeast1` (first run only) |
| Seeds | A **load job** for each CSV (no SQL; the file is uploaded and BigQuery infers the column types) |
| Staging (`view`) | ``create or replace view `<project>`.`learn_dbt`.`stg_orders` as select …`` |
| Mart (`table`) | ``create or replace table `<project>`.`learn_dbt`.`customers` as select …`` |
| Each test | A `select` that returns the bad rows; zero rows means PASS |

Reading the output:

```
OK created sql view model learn_dbt.stg_orders ...... [CREATE VIEW (0 processed) in 0.83s]
OK created sql table model learn_dbt.customers ...... [CREATE TABLE (6.0 rows, 508.0 Bytes processed) in 3.10s]
```

- **`(0 processed)`**: creating a view scans no data.
- **`508.0 Bytes processed`**: building the table read 508 bytes. On a pay-as-you-go project, BigQuery
  charges by bytes scanned, so watch this number on real data.

Each step takes about 1–4 s because BigQuery has job-startup overhead. That's why the total is about
17 s versus DuckDB's 0.5 s, even though the data is tiny.

---

## 9. Region, sandbox and cost

### Region: `asia-southeast1` (Singapore)

- A dataset's region is **fixed when it's created**. Every query that touches it must run in that region.
- dbt creates `learn_dbt` in whatever `location` says on the **first** run. To change regions later, delete
  the dataset in the console, then `export BQ_LOCATION=<new-region>` (or edit the default) and rebuild.
- If `location` and the dataset's real region don't match, you get
  `Not found: Dataset … was not found in location …`.

### Sandbox (this project has no billing account)

| Limit | Effect on this project |
|---|---|
| Tables, views and partitions **expire after 60 days** | Things disappear. Run `dbt build` to recreate everything. |
| **No DML** (`INSERT`, `UPDATE`, `DELETE`, `MERGE`) | `incremental` models and `snapshots` won't work here. Practise them in `01-duckdb`. |
| No streaming inserts | Not used here |
| Free quota: **10 GB storage, 1 TB queries per month** | This project uses kilobytes |

Seeds still work because they use load jobs rather than DML. `view` and `table` models work because
`create or replace` counts as DDL, not DML.

### Cost habits worth learning now

- Check **bytes processed** in the dbt output and in the console before running a query.
- Avoid `select *` on large tables in marts. Select only the columns you need.
- Use `view` for light staging models (no storage, no scan when they're created).

---

## 10. Looking at the data in the BigQuery console

1. Open <https://console.cloud.google.com/bigquery> and pick your project.
2. In the Explorer, expand **your project → `learn_dbt`**. You'll see:
   - `raw_customers`, `raw_orders`, `raw_payments` (tables, from seeds)
   - `stg_customers`, `stg_orders`, `stg_payments` (views; open one to see the SQL dbt wrote)
   - `customers` (table)
3. Query it:
   ```sql
   select * from `learn_dbt.customers` order by lifetime_value desc;
   ```
4. **Job history** (the bottom panel, under *Personal history* or *Project history*) lists every job dbt
   ran, with its exact SQL, bytes processed and which identity ran it (`dbt-learn@…` for the `sa` target).

From the terminal you can use `dbt show --select customers`, or
`bq query --use_legacy_sql=false 'select * from learn_dbt.customers'`.

---

## 11. Troubleshooting

| Error / symptom | Cause and fix |
|---|---|
| `Env var required but not provided: 'GCP_PROJECT_ID'` (or `DBT_BQ_KEYFILE`) | Export it in this terminal, or add it to `~/.zshrc` and open a new terminal. |
| `FileNotFoundError` / `No such file` for the key | `DBT_BQ_KEYFILE` points to the wrong place. Check with `ls -l "$DBT_BQ_KEYFILE"`. Export it **without quotes** (`export DBT_BQ_KEYFILE=~/...`). With quotes, `~` isn't expanded to your home folder. |
| `Access Denied … bigquery.jobs.create` | The service account is missing `roles/bigquery.jobUser`. |
| `Access Denied … bigquery.tables.create` / `datasets.create` | The service account is missing `roles/bigquery.dataEditor`. |
| `Not found: Dataset … was not found in location …` | `location` doesn't match the dataset's region (see §9). |
| `Billing has not been enabled for this project` / DML not allowed | You used something that needs DML (incremental, snapshot) in the sandbox. Use DuckDB for those. |
| `Reauthentication is needed` (the `dev` target) | Run `gcloud auth application-default login` again. |
| Tables vanished | The sandbox expires them after 60 days. Run `dbt build`. |
| Everything is slow | That's normal on BigQuery for tiny data. Each node is a separate job. |

`dbt debug` is the first thing to run for any connection problem. It prints the method, project,
dataset and location it's actually using.

---

## 12. Exercises

1. **Compare compiled SQL across warehouses.** Run `dbt compile` in both folders and diff the outputs:
   ```bash
   diff ../01-duckdb/target/compiled/learn_dbt/models/marts/customers.sql \
        target/compiled/learn_dbt_bq/models/marts/customers.sql
   ```
   Only the table names differ.
2. **Find your jobs.** In the console's Job history, find the `create or replace table … customers` job
   and check that it ran as `dbt-learn@…`. Then run `dbt build --target dev` and see your own account instead.
3. **Watch the cost.** Run `dbt build --select customers` and note the bytes processed. Then change
   `customers.sql` to select fewer columns and compare.
4. **Break a test** exactly as in the DuckDB exercises, and confirm that the failure and the skip look the
   same on BigQuery.
5. **Try impersonation** (§7): add a target with `method: oauth` and
   `impersonate_service_account`. You'll need `roles/iam.serviceAccountTokenCreator` for your user and the
   IAM Credentials API enabled.
