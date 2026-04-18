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

    -- Keep one row per natural key (user_pseudo_id, event_timestamp, event_name).
    -- The order_by makes the choice deterministic so re-runs are stable.
    select *
    from renamed
    qualify row_number() over (
        partition by user_pseudo_id, event_timestamp, event_name
        order by
            coalesce(cast(event_date        as varchar), ''),
            coalesce(cast(session_id        as varchar), ''),
            coalesce(traffic_source, ''),
            coalesce(traffic_medium, ''),
            coalesce(traffic_campaign, ''),
            coalesce(device_category, ''),
            coalesce(cast(purchase_revenue  as varchar), '')
    ) = 1

),

final as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'event_timestamp',
            'event_name'
        ]) }} as event_id,
        *
    from deduped

)

select * from final
