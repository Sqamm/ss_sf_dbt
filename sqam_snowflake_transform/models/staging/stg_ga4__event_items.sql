with src as (

    select * from {{ source('ga4_raw', 'ga4_event_items_flat') }}

),

renamed as (

    select
        try_cast(nullif(event_date, '')        as date)             as event_date,
        try_to_timestamp_ntz(replace(nullif(event_timestamp, ''), ' UTC', '')) as event_timestamp,
        nullif(event_name, '')                                      as event_name,
        nullif(user_pseudo_id, '')                                  as user_pseudo_id,
        try_cast(nullif(ga_session_id, '')     as number(38, 0))    as session_id,
        nullif(source, '')                                          as traffic_source,
        nullif(medium, '')                                          as traffic_medium,
        nullif(campaign, '')                                        as traffic_campaign,
        nullif(device_category, '')                                 as device_category,

        nullif(transaction_id, '')                                  as transaction_id,

        nullif(item_id, '')                                         as item_id,
        nullif(item_name, '')                                       as item_name,
        nullif(item_brand, '')                                      as item_brand,
        nullif(item_category, '')                                   as item_category_1,
        nullif(item_category2, '')                                  as item_category_2,
        nullif(item_category3, '')                                  as item_category_3,
        nullif(item_category4, '')                                  as item_category_4,
        nullif(item_category5, '')                                  as item_category_5,

        try_cast(nullif(price, '')             as number(18, 2))    as unit_price,
        try_cast(nullif(quantity, '')          as number(38, 0))    as quantity,
        try_cast(nullif(item_revenue, '')      as number(18, 2))    as item_revenue
    from src

),

deduped as (

    -- Keep one row per natural key
    -- (user_pseudo_id, session_id, event_timestamp, event_name, item_id).
    -- session_id is included so event_id joins cleanly back to stg_ga4__events,
    -- which also keys on session to disambiguate returning users.
    select *
    from renamed
    where user_pseudo_id  is not null
      and session_id      is not null
      and event_timestamp is not null
      and event_name      is not null
      and item_id         is not null
    qualify row_number() over (
        partition by user_pseudo_id, session_id, event_timestamp, event_name, item_id
        order by
            coalesce(cast(event_date    as varchar), ''),
            coalesce(traffic_source, ''),
            coalesce(traffic_medium, ''),
            coalesce(traffic_campaign, ''),
            coalesce(device_category, ''),
            coalesce(transaction_id, ''),
            coalesce(item_name, ''),
            coalesce(item_brand, ''),
            coalesce(cast(unit_price    as varchar), ''),
            coalesce(cast(quantity      as varchar), ''),
            coalesce(cast(item_revenue  as varchar), '')
    ) = 1

),

keyed as (

    select
        -- Format the timestamp at full (nanosecond) precision before hashing.
        -- Snowflake's default cast(timestamp_ntz as varchar) truncates to
        -- millisecond precision (FF3), which collides GA4's microsecond
        -- timestamps. Must match the format used in stg_ga4__events so the
        -- event_id values join cleanly across the two models.
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id',
            "to_varchar(event_timestamp, 'YYYY-MM-DD HH24:MI:SS.FF9')",
            'event_name'
        ]) }} as event_id,
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id',
            "to_varchar(event_timestamp, 'YYYY-MM-DD HH24:MI:SS.FF9')",
            'event_name',
            'item_id'
        ]) }} as event_item_id,
        *
    from deduped

),

final as (

    -- Drop item rows whose parent event isn't present in stg_ga4__events.
    -- The two source CSVs are independent BigQuery extracts and don't always
    -- have full row coverage of each other, so some items reference events
    -- that simply weren't exported on the events side. Filtering here keeps
    -- the relationships test honest and means downstream models can rely on
    -- every event_id in this table joining cleanly back to the events model.
    select i.*
    from keyed i
    where exists (
        select 1
        from {{ ref('stg_ga4__events') }} e
        where e.event_id = i.event_id
    )

)

select * from final
