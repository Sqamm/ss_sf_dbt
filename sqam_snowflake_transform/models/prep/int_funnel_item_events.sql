with items as (

    select *
    from {{ ref('stg_ga4__event_items') }}
    where session_id is not null
      and user_pseudo_id is not null

),

funnel_item_events as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id'
        ]) }}                                                   as session_pk,

        event_id,
        event_item_id,

        user_pseudo_id,
        session_id,
        event_timestamp,
        event_name,

        case event_name
            when 'view_item'      then 2
            when 'add_to_cart'    then 3
            when 'begin_checkout' then 4
            when 'purchase'       then 5
        end                                                     as funnel_stage,

        item_id,
        item_name,
        item_brand,
        item_category_1                                         as item_category,
        quantity,
        unit_price,
        item_revenue

    from items
    where event_name in (
        'view_item',
        'add_to_cart',
        'begin_checkout',
        'purchase'
    )

)

select * from funnel_item_events
