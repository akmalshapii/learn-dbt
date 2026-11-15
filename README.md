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

# BigQuery: log in once, then point dbt at your GCP project
gcloud auth application-default login
export GCP_PROJECT_ID=<your-project-id>
cd 02-bigquery && dbt debug && dbt build
```
Each folder is its own dbt project with its own `dbt_project.yml` and `profiles.yml`, so always run dbt from inside the folder.
