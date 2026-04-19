# Project overview

A small end-to-end demo of an ecommerce funnel built on the GA4 obfuscated
sample dataset, transformed in Snowflake with dbt and visualized in
Streamlit-in-Snowflake.

## Data journey

```
BigQuery public dataset
   │  (manual export, two SELECTs in README)
   ▼
ga4_events_flat.csv          ga4_event_items_flat.csv
   │                              │
   │  setup/setup.sql (snow CLI: PUT + COPY INTO)
   ▼                              ▼
MARKETING_DEMO.RAW.GA4_EVENTS_FLAT   .GA4_EVENT_ITEMS_FLAT   (all columns STRING)
   │
   ▼  dbt
staging/   stg_ga4__events            stg_ga4__event_items
           (cast, NULLIF, dedupe,     (same; currently unused
            surrogate event_id)        downstream)
   │
   ▼
prep/      int_funnel_events          int_funnel_stage_counts
           (per-event funnel stage     (one row, wide: count of
            + session_max_stage)        sessions reaching each stage)
   │
   ▼
mart/      mart_sessions              one row per session
           mart_session_funnel        + deepest_stage_reached, drop_off_at
           mart_funnel_summary        one row per stage, conversion rates
   │
   ▼
Streamlit-in-Snowflake (streamlit/funnel_dashboard/streamlit_app.py)
   KPIs · funnel chart · drop-off bars · Sankey · segment breakdown
```

## Suggestions

### Funnel / analysis

- **Reconcile `did_reach_*` semantics.** `mart_session_funnel`'s cascade
  treats stages as cumulative ("reached add_to_cart ⇒ also reached
  view_item"), but the `did_reach_view_item` flag is literal. The dbt mart
  and the Streamlit funnel can disagree under filters. Pick one.
- **Replace stage 1.** Every session has a `page_view`, so stage 1 is ~100%
  and the chart's first step is noise. Use `session_start` or an
  engaged-session definition instead.
- **Use the items table.** It's modeled but unused. Highest-value adds:
  - `mart_item_funnel`: view → cart → checkout → purchase per item /
    category. Pinpoints which products leak where.
  - **Cart-abandonment $** = `sum(unit_price * quantity)` for added items
    in non-purchasing sessions. Better headline than session counts.
  - Reconcile `sum(item_revenue)` vs. `purchase_revenue` per transaction
    as a tag-implementation health check.
- **Daily / segmented summary marts.** `mart_funnel_summary` is global.
  A `mart_funnel_summary_daily` (and one by source/medium/device) lets
  Streamlit query instead of recomputing the funnel in pandas.
- **Time-to-convert.** `seconds_to_purchase` and per-stage dwell time fall
  out of `int_funnel_events` with one `lag()`.

### Data quality

- **Test the items model.** No `unique`/`not_null` on `event_item_id`, no
  `relationships` test linking it back to `stg_ga4__events.event_id`.
- **Add invariant tests** with `dbt_utils.expression_is_true`:
  - `sessions_reached` monotonically non-increasing across stages
  - all rate columns ∈ [0, 1]
  - `purchase_revenue >= 0`
- **Source freshness.** `sources.yml` has no `freshness:` block.
- **Surface dropped rows.** Staging silently filters nulls; capture the
  reject count somewhere instead of losing the signal.
- **Normalize string dimensions.** `lower(trim(...))` on `traffic_source`
  / `traffic_medium` to avoid `Google` vs `google` splits.
- **Dedupe purchases by `transaction_id`.** Microsecond dedupe won't catch
  duplicate purchase fires seconds apart; assert
  `count(distinct transaction_id) >= count_if(event_name = 'purchase')`
  per session.
