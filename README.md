# ss_sf_dbt

Playing around with dbt in Snowflake using the GA4 obfuscated ecommerce sample
dataset as the source.

---

## Source data

The raw data comes from the public BigQuery dataset documented here:

- [BigQuery sample dataset for Google Analytics ecommerce web implementation](https://developers.google.com/analytics/bigquery/web-ecommerce-demo-dataset)

Specifically the `bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`
tables for the month of January 2021.

### BigQuery queries used to export the CSVs

Run each of the following in the BigQuery console and download the results as
CSV. Save them both into one local folder (see `LOCAL_DATA_DIR` below).

#### 1. `ga4_events_flat.csv` — session/event grain

```sql
SELECT
  PARSE_DATE('%Y%m%d', event_date) AS event_date,
  TIMESTAMP_MICROS(event_timestamp) AS event_timestamp,
  event_name,
  user_pseudo_id,
  (
    SELECT ep.value.int_value
    FROM UNNEST(event_params) ep
    WHERE ep.key = 'ga_session_id'
    LIMIT 1
  ) AS ga_session_id,
  traffic_source.source AS source,
  traffic_source.medium AS medium,
  traffic_source.name AS campaign,
  device.category AS device_category,
  ecommerce.purchase_revenue AS purchase_revenue
FROM `bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`
WHERE _TABLE_SUFFIX BETWEEN '20210101' AND '20210131'
  AND event_name IN (
    'session_start',
    'page_view',
    'view_item',
    'add_to_cart',
    'begin_checkout',
    'purchase'
  );
```

#### 2. `ga4_event_items_flat.csv` — event × item grain

```sql
SELECT
  PARSE_DATE('%Y%m%d', event_date) AS event_date,
  TIMESTAMP_MICROS(event_timestamp) AS event_timestamp,
  event_name,
  user_pseudo_id,
  (
    SELECT ep.value.int_value
    FROM UNNEST(event_params) ep
    WHERE ep.key = 'ga_session_id'
    LIMIT 1
  ) AS ga_session_id,
  traffic_source.source AS source,
  traffic_source.medium AS medium,
  traffic_source.name AS campaign,
  device.category AS device_category,
  ecommerce.transaction_id AS transaction_id,
  item.item_id,
  item.item_name,
  item.item_brand,
  item.item_category,
  item.item_category2,
  item.item_category3,
  item.item_category4,
  item.item_category5,
  item.price,
  item.quantity,
  item.item_revenue
FROM `bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`,
UNNEST(items) AS item
WHERE _TABLE_SUFFIX BETWEEN '20210101' AND '20210131'
  AND event_name IN (
    'view_item',
    'add_to_cart',
    'begin_checkout',
    'purchase'
  );
```

After downloading, rename the two files exactly to:

- `ga4_events_flat.csv`
- `ga4_event_items_flat.csv`

and drop them into a single folder on your machine.

---

## Loading the raw data into Snowflake

`setup/setup.sql` creates the `MARKETING_DEMO.RAW` schema, landing tables,
file format, and internal stage, then `PUT`s + `COPY INTO`s the two CSVs.
It is written to run idempotently — re-running it will clear the stage,
truncate the landing tables, and reload from the files.

### 1. Create your `.env`

Copy the template and edit `LOCAL_DATA_DIR` to point at the folder containing
your two CSVs:

```bash
cp .env.example .env
# then edit .env
```

`.env` is git-ignored. The repo only tracks `.env.example`.

### 2. Run the setup script with the Snowflake CLI

This project uses the newer [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index)
(`snow`), not the legacy `snowsql`. Your connections live in
`~/.snowflake/config.toml`. If you haven't set one up yet:

```bash
snow connection add
```

Then load the env vars from `.env` into your shell and pass `LOCAL_DATA_DIR`
through to `snow sql` (the SQL references it via legacy variable substitution
`&{LOCAL_DATA_DIR}`, which `snow sql` supports by default):

```bash
set -a && source .env && set +a

snow sql -c <your_connection_name> \
         -D LOCAL_DATA_DIR=$LOCAL_DATA_DIR \
         -f setup/setup.sql
```

If the connection is set as your default (`default_connection_name` in
`config.toml`), you can omit `-c`.

The final statement in the script prints row counts for both tables so you can
confirm the load.

---

## dbt project

The dbt project lives in [`sqam_snowflake_transform/`](./sqam_snowflake_transform/).
Once the raw data is loaded, you can run:

```bash
cd sqam_snowflake_transform
dbt run
dbt test
```
