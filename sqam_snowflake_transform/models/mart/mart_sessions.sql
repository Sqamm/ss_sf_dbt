with events as (

    select *
    from {{ ref('stg_ga4__events') }}
    where session_id is not null
      and user_pseudo_id is not null

),

aggregated as (

    select
        user_pseudo_id,
        session_id,

        -- Timing
        min(event_date)                                              as session_date,
        min(event_timestamp)                                         as session_started_at,
        max(event_timestamp)                                         as session_ended_at,
        datediff('second', min(event_timestamp), max(event_timestamp)) as session_duration_seconds,

        -- Volume
        count(*)                                                     as event_count,
        count_if(event_name = 'page_view')                           as page_view_count,
        count_if(event_name = 'view_item')                           as view_item_count,
        count_if(event_name = 'add_to_cart')                         as add_to_cart_count,
        count_if(event_name = 'begin_checkout')                      as begin_checkout_count,
        count_if(event_name = 'purchase')                            as purchase_count,

        -- Funnel reach flags
        boolor_agg(event_name = 'view_item')                         as did_view_item,
        boolor_agg(event_name = 'add_to_cart')                       as did_add_to_cart,
        boolor_agg(event_name = 'begin_checkout')                    as did_begin_checkout,
        boolor_agg(event_name = 'purchase')                          as did_purchase,

        -- Revenue (only populated on purchase events)
        sum(purchase_revenue)                                        as purchase_revenue,

        -- Attribution: take the values from the chronologically first event in the session
        min_by(traffic_source,   event_timestamp)                    as traffic_source,
        min_by(traffic_medium,   event_timestamp)                    as traffic_medium,
        min_by(traffic_campaign, event_timestamp)                    as traffic_campaign,
        min_by(device_category,  event_timestamp)                    as device_category

    from events
    group by 1, 2

),

final as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id'
        ]) }} as session_pk,

        user_pseudo_id,
        session_id,
        session_date,
        session_started_at,
        session_ended_at,
        session_duration_seconds,

        traffic_source,
        traffic_medium,
        traffic_campaign,
        device_category,

        event_count,
        page_view_count,
        view_item_count,
        add_to_cart_count,
        begin_checkout_count,
        purchase_count,

        did_view_item,
        did_add_to_cart,
        did_begin_checkout,
        did_purchase,

        purchase_revenue
    from aggregated

)

select * from final
