# learn-dbt
Personal repo for me to learn dbt.

The same small shop project (seeds → staging → `customers` mart) built on two warehouses:

| Folder | Warehouse | Adapter |
|---|---|---|
| `01-duckdb/` | DuckDB (local file, no account) | `dbt-duckdb` |
| `02-bigquery/` | Google BigQuery (free tier / sandbox) | `dbt-bigquery` |

## Setup (once)
```bash
uv venv --python 3.12 .venv
uv pip install --python .venv dbt-core dbt-duckdb dbt-bigquery
source .venv/bin/activate
```

## Run
```bash
cd 01-duckdb && dbt build

# BigQuery: service-account key kept OUTSIDE the repo (see 02-bigquery/README.md)
export GCP_PROJECT_ID=<your-project-id>
export DBT_BQ_KEYFILE=~/Documents/key/learn-dbt-sa.json
cd 02-bigquery && dbt debug && dbt build
```
Each folder is its own dbt project with its own `dbt_project.yml` and `profiles.yml`, so always run dbt from inside the folder.

## Documentation
- [`01-duckdb/README.md`](01-duckdb/README.md): core dbt concepts (models, `ref()`, the DAG, materializations, tests, commands), learned on DuckDB. **Start here.**
- [`02-bigquery/README.md`](02-bigquery/README.md): what changes on BigQuery (service-account login, naming, region, sandbox limits, cost).
- `docs/lineage.html` in each folder: an interactive lineage graph to open in a browser.
