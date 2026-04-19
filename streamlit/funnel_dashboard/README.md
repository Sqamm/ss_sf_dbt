# GA4 Funnel Dashboard (Streamlit in Snowflake)

A native Streamlit-in-Snowflake (SiS) app that visualizes the dbt funnel
models in `sqam_snowflake_transform`:

- KPI header: total sessions, funnel reach, conversion rate, revenue, AOV
- **Conversion funnel** (Plotly funnel chart) and **drop-off rate** per stage
- **Customer journey Sankey** showing how sessions flow through (or out of)
  each funnel stage
- Stage-by-stage table with conversion + drop-off math
- Conversion-by-segment breakdown (traffic source / medium / device / campaign)
- Sample-sessions explorer

## Data dependencies

Reads from your dbt mart layer. Defaults to `MARKETING_DEMO.PROD` but is
configurable in the sidebar:

- `MART_FUNNEL_SUMMARY`
- `MART_SESSION_FUNNEL`
- `MART_SESSIONS`
- `MART_SESSION_ITEM_FUNNEL`

Run `dbt build` first if you've made model changes.

## Deploy

You have three options. Pick the one that matches how you work.

### Option A: Snowflake CLI (recommended)

The included `snowflake.yml` declares the app. Install the
[Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/installation/installation):

```bash
pip install snowflake-cli-labs
# Or: brew install snowflake-cli
```

Configure your connection (one time):

```bash
snow connection add \
  --connection-name sqam \
  --account WRGRVHQ-TQC93575 \
  --user SQAM \
  --role ACCOUNTADMIN \
  --warehouse COMPUTE_WH \
  --database MARKETING_DEMO \
  --schema PROD
```

Then deploy from this folder:

```bash
cd streamlit/funnel_dashboard
snow streamlit deploy --connection sqam --replace
```

Open it:

```bash
snow streamlit get-url ga4_funnel_dashboard --connection sqam --open
```

Re-deploy after edits with the same `snow streamlit deploy --replace`.

### Option B: Snowsight UI (clickops)

1. In Snowsight, go to **Projects → Streamlit → + Streamlit App**.
2. Pick database `MARKETING_DEMO`, schema `PROD`, warehouse `COMPUTE_WH`,
   name `GA4_FUNNEL_DASHBOARD`.
3. In the file editor that opens, **paste the contents of
   `streamlit_app.py`** over the default template.
4. Click **Packages** in the top-right and add: `plotly`, `pandas`. (The
   `snowflake-snowpark-python` and `streamlit` packages are pre-installed.)
5. Click **Run** to launch the app.

### Option C: SQL DDL (one-shot)

If you want everything reproducible in SQL:

```sql
use role accountadmin;
use warehouse compute_wh;

create stage if not exists marketing_demo.prod.streamlit_stage;

put file:///absolute/path/to/streamlit_app.py
    @marketing_demo.prod.streamlit_stage/funnel_dashboard/
    auto_compress=false overwrite=true;

put file:///absolute/path/to/environment.yml
    @marketing_demo.prod.streamlit_stage/funnel_dashboard/
    auto_compress=false overwrite=true;

create or replace streamlit marketing_demo.prod.ga4_funnel_dashboard
    root_location = '@marketing_demo.prod.streamlit_stage/funnel_dashboard'
    main_file = '/streamlit_app.py'
    query_warehouse = compute_wh
    title = 'GA4 Funnel Dashboard';

grant usage on streamlit marketing_demo.prod.ga4_funnel_dashboard
    to role <viewer_role>;
```

## Local development (optional)

To iterate on the app locally before deploying:

```bash
uv add --dev streamlit plotly snowflake-snowpark-python
```

Streamlit-in-Snowflake's `get_active_session()` doesn't work locally; for
local runs swap in:

```python
from snowflake.snowpark import Session
session = Session.builder.configs({
    "account":   "WRGRVHQ-TQC93575",
    "user":      "SQAM",
    "password":  os.environ["SNOWFLAKE_PASSWORD"],
    "role":      "ACCOUNTADMIN",
    "warehouse": "COMPUTE_WH",
    "database":  "MARKETING_DEMO",
    "schema":    "PROD",
}).create()
```

Then `streamlit run streamlit_app.py`.

## Troubleshooting

- **"Could not read from MARKETING_DEMO.PROD"** - Either the role running
  the app lacks `USAGE` on the database/schema or `SELECT` on the mart
  tables, or the dbt build hasn't completed. Grant explicitly:

  ```sql
  grant usage on database marketing_demo to role <app_role>;
  grant usage on schema marketing_demo.prod to role <app_role>;
  grant select on all tables in schema marketing_demo.prod to role <app_role>;
  grant select on future tables in schema marketing_demo.prod to role <app_role>;
  ```

- **Empty filters / no data** - Check that `mart_session_funnel` has rows
  for the date range. The sidebar pre-loads min/max dates from the table.

- **Plotly module not found** - In the Snowsight UI, click the **Packages**
  picker and add `plotly`. With the CLI, ensure `environment.yml` is in the
  deploy artifact list (it is in this project).
