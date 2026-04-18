-- =============================================================================
-- setup.sql
--
-- Creates the MARKETING_DEMO database, RAW schema, landing tables, a CSV
-- file format, and an internal stage. Then uploads the two CSVs exported
-- from BigQuery (GA4 obfuscated ecommerce sample) and loads them as strings.
--
-- Runs idempotently: re-running this file produces the same end state.
--
-- Usage (Snowflake CLI):
--   set -a && source .env && set +a
--   snow sql -c <your_connection> -D LOCAL_DATA_DIR=$LOCAL_DATA_DIR -f setup/setup.sql
--
-- Expected files in $LOCAL_DATA_DIR:
--   - ga4_events_flat.csv        (from the "events" BigQuery query)
--   - ga4_event_items_flat.csv   (from the "event items" BigQuery query)
-- =============================================================================

create database if not exists MARKETING_DEMO;
create schema   if not exists MARKETING_DEMO.RAW;

use schema MARKETING_DEMO.RAW;

-- -----------------------------------------------------------------------------
-- Landing tables (all columns typed as STRING so loads never fail on cast)
-- -----------------------------------------------------------------------------

create table if not exists MARKETING_DEMO.RAW.GA4_EVENTS_FLAT (
    event_date       string,
    event_timestamp  string,
    event_name       string,
    user_pseudo_id   string,
    ga_session_id    string,
    source           string,
    medium           string,
    campaign         string,
    device_category  string,
    purchase_revenue string
);

create table if not exists MARKETING_DEMO.RAW.GA4_EVENT_ITEMS_FLAT (
    event_date       string,
    event_timestamp  string,
    event_name       string,
    user_pseudo_id   string,
    ga_session_id    string,
    source           string,
    medium           string,
    campaign         string,
    device_category  string,
    transaction_id   string,
    item_id          string,
    item_name        string,
    item_brand       string,
    item_category    string,
    item_category2   string,
    item_category3   string,
    item_category4   string,
    item_category5   string,
    price            string,
    quantity         string,
    item_revenue     string
);

-- -----------------------------------------------------------------------------
-- File format + internal stage
-- -----------------------------------------------------------------------------

create file format if not exists MARKETING_DEMO.RAW.CSV_STRINGS_FF
    type = csv
    skip_header = 1
    field_optionally_enclosed_by = '"'
    empty_field_as_null = false
    null_if = ();

create stage if not exists MARKETING_DEMO.RAW.GA4_STAGE
    file_format = MARKETING_DEMO.RAW.CSV_STRINGS_FF;

-- -----------------------------------------------------------------------------
-- Idempotent load: clear stage + truncate tables, then PUT + COPY INTO
-- -----------------------------------------------------------------------------

remove @MARKETING_DEMO.RAW.GA4_STAGE;

truncate table if exists MARKETING_DEMO.RAW.GA4_EVENTS_FLAT;
truncate table if exists MARKETING_DEMO.RAW.GA4_EVENT_ITEMS_FLAT;

put file://&{LOCAL_DATA_DIR}/ga4_events_flat.csv      @MARKETING_DEMO.RAW.GA4_STAGE auto_compress=true overwrite=true;
put file://&{LOCAL_DATA_DIR}/ga4_event_items_flat.csv @MARKETING_DEMO.RAW.GA4_STAGE auto_compress=true overwrite=true;

copy into MARKETING_DEMO.RAW.GA4_EVENTS_FLAT
    from @MARKETING_DEMO.RAW.GA4_STAGE/ga4_events_flat.csv.gz
    file_format = (format_name = MARKETING_DEMO.RAW.CSV_STRINGS_FF)
    on_error = 'ABORT_STATEMENT';

copy into MARKETING_DEMO.RAW.GA4_EVENT_ITEMS_FLAT
    from @MARKETING_DEMO.RAW.GA4_STAGE/ga4_event_items_flat.csv.gz
    file_format = (format_name = MARKETING_DEMO.RAW.CSV_STRINGS_FF)
    on_error = 'ABORT_STATEMENT';

select 'GA4_EVENTS_FLAT'      as table_name, count(*) as row_count from MARKETING_DEMO.RAW.GA4_EVENTS_FLAT
union all
select 'GA4_EVENT_ITEMS_FLAT' as table_name, count(*) as row_count from MARKETING_DEMO.RAW.GA4_EVENT_ITEMS_FLAT;
