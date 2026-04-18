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
    -- (user_pseudo_id, event_timestamp, event_name, item_id).
    select *
    from renamed
    qualify row_number() over (
        partition by user_pseudo_id, event_timestamp, event_name, item_id
        order by
            coalesce(cast(event_date    as varchar), ''),
            coalesce(cast(session_id    as varchar), ''),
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

final as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'event_timestamp',
            'event_name'
        ]) }} as event_id,
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'event_timestamp',
            'event_name',
            'item_id'
        ]) }} as event_item_id,
        *
    from deduped

)

select * from final
