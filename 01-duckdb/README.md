# 01-duckdb: dbt on a local DuckDB file

This is the first of two copies of the same small dbt project. It runs entirely on your laptop against
[DuckDB](https://duckdb.org/), a database that lives in a single file. There's no account, server or cost,
so it's the place to learn how dbt works. The BigQuery version in [`../02-bigquery`](../02-bigquery/README.md)
uses the same models and explains only what's different.

**Interactive page:** open [`docs/lineage.html`](docs/lineage.html) in a browser to click through the graph,
see each model's SQL before and after compiling, and replay the build order.

---

## Contents

1. [Quick start](#1-quick-start)
2. [What dbt is](#2-what-dbt-is)
3. [What's in this folder](#3-whats-in-this-folder)
4. [What happens when you run `dbt build`](#4-what-happens-when-you-run-dbt-build)
5. [The two config files](#5-the-two-config-files)
6. [Seeds](#6-seeds)
7. [Models and the staging and marts layers](#7-models-and-the-staging-and-marts-layers)
8. [`ref()` and the DAG](#8-ref-and-the-dag)
9. [Materializations](#9-materializations)
10. [Tests](#10-tests)
11. [Command cheat sheet](#11-command-cheat-sheet)
12. [Looking at the data](#12-looking-at-the-data)
13. [Troubleshooting](#13-troubleshooting)
14. [Exercises](#14-exercises)

---

## 1. Quick start

```bash
# once, from the repo root
uv venv --python 3.12 .venv
uv pip install --python .venv dbt-core dbt-duckdb

# every new terminal
source .venv/bin/activate
cd 01-duckdb
dbt build                       # load seeds, build models, run tests
dbt show --select customers     # preview the final table
```

Expected end of the output:

```
Done. PASS=18 WARN=0 ERROR=0 SKIP=0 NO-OP=0 REUSED=0 TOTAL=18
```

> dbt needs Python ≤ 3.13 for now. The venv uses 3.12 even though the system Python is 3.14.

---

## 2. What dbt is

dbt handles the **T** in **ELT**: transforming data that's already loaded into a database.

- You write **`SELECT` statements**, one per `.sql` file.
- dbt turns each one into a **table or view** in your database.
- dbt works out **what order** to build them in, from how they reference each other.
- dbt runs **tests** on the results.

dbt doesn't store data or run queries itself. It writes SQL and sends it to a database through an
**adapter**: `dbt-duckdb` here, `dbt-bigquery` in the other folder. `dbt-core` is the same everywhere.

---

## 3. What's in this folder

```
01-duckdb/
├── dbt_project.yml          # makes this folder a dbt project; per-folder defaults
├── profiles.yml             # how to connect to the database (DuckDB file)
├── seeds/                   # CSVs that dbt loads as raw tables
│   ├── raw_customers.csv
│   ├── raw_orders.csv
│   └── raw_payments.csv
├── models/
│   ├── staging/             # one cleaned view per raw table
│   │   ├── stg_customers.sql
│   │   ├── stg_orders.sql
│   │   ├── stg_payments.sql
│   │   └── _sources_and_staging.yml   # descriptions and tests for staging
│   └── marts/               # business-facing tables
│       ├── customers.sql
│       └── _marts.yml
├── analyses/ macros/ snapshots/ tests/   # empty for now; covered later
├── docs/lineage.html        # interactive study page
│
├── learn_dbt.duckdb         # (created by dbt, gitignored) the database itself
├── target/                  # (created by dbt, gitignored) compiled SQL, run results
└── logs/                    # (created by dbt, gitignored) dbt.log
```

The data is a made-up online shop: 6 customers, 9 orders and 10 payments.

---

## 4. What happens when you run `dbt build`

```
 profiles.yml ──► connect to learn_dbt.duckdb
       │
 dbt_project.yml + every .sql / .yml / .csv
       │
       ▼
 1. PARSE      read all files, find every {{ ref() }}  ──►  build the DAG
 2. COMPILE    replace Jinja with real SQL             ──►  target/compiled/
 3. EXECUTE    walk the DAG; wrap each SELECT in
               create view / create table; send it      ──►  target/run/
 4. TEST       run a "find bad rows" query per test
 5. REPORT     PASS / WARN / ERROR / SKIP per node     ──►  target/run_results.json
```

dbt runs nodes in **waves**. A node starts as soon as everything it depends on has finished, and
independent nodes run in parallel (`threads: 4`):

| Wave | Runs | Why now |
|---|---|---|
| 1 | `raw_customers`, `raw_orders`, `raw_payments` (seeds) | They depend on nothing |
| 2 | `stg_customers`, `stg_orders`, `stg_payments` | Their seeds exist |
| 3 | 9 tests on staging | The views exist |
| 4 | `customers` | All three staging models passed |
| 5 | 2 tests on `customers` | The table exists |

If a test fails, dbt **skips** everything downstream of it, so bad data doesn't flow into marts.

---

## 5. The two config files

### `dbt_project.yml`: what the project is

```yaml
name: learn_dbt            # project name, used in paths like target/compiled/learn_dbt/
version: "1.0.0"
profile: learn_dbt         # which entry in profiles.yml to connect with

model-paths: ["models"]    # where things live
seed-paths: ["seeds"]
# ... other *-paths

clean-targets: ["target", "dbt_packages"]   # what `dbt clean` deletes

models:
  learn_dbt:               # must match `name:` above
    staging:
      +materialized: view  # every model in models/staging/ becomes a VIEW
    marts:
      +materialized: table # every model in models/marts/ becomes a TABLE
```

The `+` means "apply this config to everything in this folder". A single model can override it with
`{{ config(materialized='table') }}` at the top of its `.sql` file.

### `profiles.yml`: where it runs

```yaml
learn_dbt:                 # matches `profile:` above
  target: dev              # which output to use by default
  outputs:
    dev:
      type: duckdb         # requires the dbt-duckdb adapter
      path: learn_dbt.duckdb
      threads: 4           # how many nodes can run at once
```

- A **profile** is a set of connection details.
- A **target** (`dev`) is one environment inside it. Real projects usually have `dev` and `prod`, and you
  pick one with `dbt build --target prod`.
- dbt looks for `profiles.yml` in the **current folder** first, then in `~/.dbt/`. Putting it here keeps the
  project self-contained. That's fine because a DuckDB profile has no secrets.

---

## 6. Seeds

`dbt seed` (part of `dbt build`) loads each CSV in `seeds/` into a table with the **same name as the file**.

```csv
id,customer_id,order_date,status
1,1,2026-01-03,completed
...
```

dbt infers each column's type. In other models you refer to a seed exactly like a model:
`{{ ref('raw_orders') }}`.

**When to use seeds:** small, fixed reference data that changes rarely, like country codes or a status
mapping. Real raw data (millions of rows that change every day) is loaded by an ingestion tool and
declared as a **source** instead. That's the next concept to learn. Here, seeds stand in for raw data so
the project needs nothing outside the repo.

---

## 7. Models and the staging and marts layers

A **model** is one `.sql` file containing one `SELECT`. The file name becomes the table or view name.

### Staging: `models/staging/stg_*.sql`

One model per raw table. Keep it light: rename, cast and convert units, with **no joins or business logic**.

```sql
-- stg_payments.sql
select
    id as payment_id,                 -- generic "id" → clear name
    order_id,
    payment_method,
    amount_cents / 100.0 as amount    -- convert once, here
from {{ ref('raw_payments') }}
```

Then every downstream model uses clean names and units, and if the raw data changes, only one file needs fixing.

### Marts: `models/marts/customers.sql`

Business-facing tables built by joining and aggregating staging models. `customers` has **one row per
customer** with their first and last order dates, number of orders and lifetime value:

```sql
with customers as (select * from {{ ref('stg_customers') }}),
     orders    as (select * from {{ ref('stg_orders') }}),
     payments  as (select * from {{ ref('stg_payments') }}),

order_totals as (           -- order 4 has 2 payments, so sum per order first
    select order_id, sum(amount) as order_amount
    from payments group by order_id
),

customer_orders as (
    select orders.customer_id,
           min(order_date) as first_order_date,
           max(order_date) as most_recent_order_date,
           count(*) as number_of_orders,
           sum(order_amount) as lifetime_value
    from orders left join order_totals using (order_id)
    group by orders.customer_id
)

select customers.*, ...,
       coalesce(number_of_orders, 0) as number_of_orders   -- customer 5 has no orders
from customers left join customer_orders using (customer_id)
```

The CTE style (`with x as (...)`, starting with one `select *` per `ref`) is a common dbt convention.
It lists every dependency at the top and reads from top to bottom.

---

## 8. `ref()` and the DAG

This is the most important idea in dbt. Models never name tables directly. They write:

```sql
select * from {{ ref('stg_orders') }}
```

`{{ ... }}` is **Jinja**, a templating language. dbt fills it in before sending the SQL to the database.
`ref()` does two things:

1. **It resolves to the right table name for the current target.** Run `dbt compile` and look in
   `target/compiled/learn_dbt/models/marts/customers.sql`:
   ```sql
   select * from "learn_dbt"."main"."stg_orders"
   ```
   (`learn_dbt` is the DuckDB file name and `main` is DuckDB's default schema.) On BigQuery, the same line compiles to
   `` `project`.`learn_dbt`.`stg_orders` ``. That's why the model files work unchanged on both databases.

2. **It records a dependency.** From all the `ref()`s, dbt builds a **DAG** (directed acyclic graph):

   ```
   raw_customers ──► stg_customers ─┐
   raw_orders    ──► stg_orders    ─┼──► customers
   raw_payments  ──► stg_payments  ─┘
   ```

   dbt uses it to decide the build order, to run independent nodes in parallel, to skip downstream
   nodes when something fails, and to let you select parts of the graph (`--select +customers`).

If you hard-code `from main.stg_orders` instead, the SQL still runs, but dbt doesn't know about the
dependency and may build things in the wrong order.

---

## 9. Materializations

A model is always just a `SELECT`. Its **materialization** decides what dbt wraps around it:

| Materialization | dbt sends | Good for | Used here |
|---|---|---|---|
| `view` | `create view x as select …` | Light transforms. No data is stored, so it's always up to date, but the query re-runs on every read. | staging |
| `table` | `create table x as select …` | Things people query a lot. Fast to read, but only as fresh as the last run. | marts |
| `incremental` | `insert`/`merge` of new rows only | Big tables that grow over time | not yet |
| `ephemeral` | Nothing. It's inlined as a CTE into the models that use it | Reusable logic you never query directly | not yet |

---

## 10. Tests

Tests are declared in YAML next to the models (`_sources_and_staging.yml`, `_marts.yml`):

```yaml
models:
  - name: stg_orders
    description: One row per order.
    columns:
      - name: order_id
        data_tests: [unique, not_null]
      - name: customer_id
        data_tests:
          - not_null
          - relationships:                 # every order's customer must exist
              arguments:
                to: ref('stg_customers')
                field: customer_id
      - name: status
        data_tests:
          - accepted_values:               # only these statuses are allowed
              arguments:
                values: ['placed', 'shipped', 'completed', 'returned']
```

These are dbt's four built-in **generic tests**. Each one becomes a query that **selects the rows that
break the rule**. Zero rows means PASS; any rows means FAIL. For example, `unique(order_id)` becomes
roughly:

```sql
select order_id, count(*) from stg_orders group by order_id having count(*) > 1
```

| Model | Tests |
|---|---|
| `stg_customers` | unique and not_null on `customer_id` |
| `stg_orders` | unique and not_null on `order_id`; not_null and relationships on `customer_id`; accepted_values on `status` |
| `stg_payments` | unique and not_null on `payment_id` |
| `customers` | unique and not_null on `customer_id` |

That's 11 tests. With 3 seeds and 4 models, there are 18 nodes in total.

The `description:` fields aren't decoration. They appear in the docs site (`dbt docs`).

---

## 11. Command cheat sheet

Run from `01-duckdb/` with the venv active.

| Command | What it does |
|---|---|
| `dbt debug` | Checks the installation, `profiles.yml` and the connection |
| `dbt parse` | Reads the project and reports errors without touching the database |
| `dbt build` | Seeds, then models, then tests, all in DAG order (**use this most**) |
| `dbt seed` | Loads the CSVs only |
| `dbt run` | Builds the models only |
| `dbt test` | Runs the tests only |
| `dbt compile` | Writes the final SQL to `target/compiled/` without running it |
| `dbt show --select customers` | Previews a model's rows (`--limit 20` for more) |
| `dbt show --inline "select count(*) from {{ ref('customers') }}"` | Runs ad-hoc SQL with `ref()` |
| `dbt ls` | Lists every node in the project |
| `dbt docs generate && dbt docs serve` | Builds and opens a docs website with the lineage graph |
| `dbt clean` | Deletes `target/` |

**Selecting parts of the graph** (works with `build`, `run`, `test`, `ls` and others):

| Selector | Means |
|---|---|
| `--select customers` | Only that model |
| `--select +customers` | It **and everything upstream** |
| `--select stg_orders+` | It **and everything downstream** |
| `--select staging` | Everything in `models/staging/` |
| `--select resource_type:seed` | Only seeds |

---

## 12. Looking at the data

- **Through dbt:** `dbt show --select stg_orders`
- **Through the DuckDB CLI** (`brew install duckdb`):
  ```bash
  duckdb learn_dbt.duckdb
  D show tables;
  D select * from customers order by lifetime_value desc;
  ```
- **Through Python:**
  ```bash
  ../.venv/bin/python -c "import duckdb; print(duckdb.connect('learn_dbt.duckdb').sql('select * from customers'))"
  ```

Only one process can open the `.duckdb` file for writing at a time. Close any DuckDB CLI session
before running `dbt build`.

---

## 13. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `dbt: command not found` | The venv isn't active. Run `source ../.venv/bin/activate` or call `../.venv/bin/dbt`. |
| `Could not find profile named 'learn_dbt'` | You're not in `01-duckdb/`. `cd` into it, since dbt reads `profiles.yml` from the current folder. |
| `Could not set lock on file` | Another program (the DuckDB CLI, a notebook) has the database open. Close it. |
| A test fails | Read the test name. Then `dbt show --inline "<the test's SQL>"`, or open `target/compiled/.../<test>.sql` to see the bad rows. |
| A model shows **SKIP** | Something upstream failed. Fix the first error in the log. |
| Notice about "dbt v2 is available" | Informational only. This repo stays on dbt Core v1. |

---

## 14. Exercises

1. **See `ref()` resolve.** Run `dbt compile`, then compare `models/marts/customers.sql` with
   `target/compiled/learn_dbt/models/marts/customers.sql`.
2. **Break a test on purpose.** Change one status in `seeds/raw_orders.csv` to `lost` and run `dbt build`.
   `accepted_values` fails and `customers` is skipped. Change it back.
3. **Add a mart.** Create `models/marts/orders.sql` (one row per order with its total paid and payment
   count), add `unique`/`not_null` tests for `order_id` in `_marts.yml`, and run `dbt build --select +orders`.
4. **Change a materialization.** Add `{{ config(materialized='table') }}` to the top of `stg_orders.sql`,
   run `dbt run --select stg_orders`, and compare `target/run/.../stg_orders.sql` before and after.
5. **Explore the docs site.** Run `dbt docs generate && dbt docs serve` and open the lineage graph from the
   bottom-right button.

**Next topics:** sources (`sources:` + `{{ source() }}`), incremental models, Jinja macros, packages
(`dbt_utils`) and snapshots.
