with src as (

    select * from {{ source('ga4_raw', 'ga4_events_flat') }}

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
        try_cast(nullif(purchase_revenue, '')  as number(18, 2))    as purchase_revenue
    from src

),

deduped as (

    -- Keep one row per natural key
    -- (user_pseudo_id, session_id, event_timestamp, event_name).
    -- session_id is included because returning users can fire the same event
    -- at the same timestamp across different sessions.
    -- Drop rows missing any surrogate key component so the generated event_id
    -- is always unique and non-null.
    -- The order_by makes the choice deterministic so re-runs are stable.
    select *
    from renamed
    where user_pseudo_id  is not null
      and session_id      is not null
      and event_timestamp is not null
      and event_name      is not null
    qualify row_number() over (
        partition by user_pseudo_id, session_id, event_timestamp, event_name
        order by
            coalesce(cast(event_date        as varchar), ''),
            coalesce(traffic_source, ''),
            coalesce(traffic_medium, ''),
            coalesce(traffic_campaign, ''),
            coalesce(device_category, ''),
            coalesce(cast(purchase_revenue  as varchar), '')
    ) = 1

),

final as (

    select
        -- Format the timestamp at full (nanosecond) precision before hashing.
        -- Snowflake's default cast(timestamp_ntz as varchar) truncates to
        -- millisecond precision (FF3), which collides GA4's microsecond
        -- timestamps and produces duplicate event_ids.
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id',
            "to_varchar(event_timestamp, 'YYYY-MM-DD HH24:MI:SS.FF9')",
            'event_name'
        ]) }} as event_id,
        *
    from deduped

)

select * from final
