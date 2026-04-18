with sessions as (

    select * from {{ ref('mart_sessions') }}

),

drop_off_timing as (

    -- The timestamp of the deepest funnel event in each session: when the
    -- session reached its furthest point before bailing.
    select
        session_pk,
        max(event_timestamp) as drop_off_at
    from {{ ref('int_funnel_events') }}
    where funnel_stage = session_max_funnel_stage
    group by 1

),

final as (

    select
        s.session_pk,
        s.user_pseudo_id,
        s.session_id,
        s.session_date,
        s.session_started_at,
        s.session_ended_at,
        s.session_duration_seconds,

        s.traffic_source,
        s.traffic_medium,
        s.traffic_campaign,
        s.device_category,

        -- Deepest funnel stage the session reached: 0..5
        case
            when s.did_purchase        then 5
            when s.did_begin_checkout  then 4
            when s.did_add_to_cart     then 3
            when s.did_view_item       then 2
            when s.page_view_count > 0 then 1
            else 0
        end                                      as deepest_stage_reached,

        case
            when s.did_purchase        then 'purchase'
            when s.did_begin_checkout  then 'begin_checkout'
            when s.did_add_to_cart     then 'add_to_cart'
            when s.did_view_item       then 'view_item'
            when s.page_view_count > 0 then 'page_view'
            else 'no_funnel_activity'
        end                                      as deepest_stage_name,

        d.drop_off_at,

        -- Reach flags. Equivalent to deepest_stage_reached >= N, but explicit
        -- as boolean columns makes Streamlit/BI filters and "% reached stage"
        -- calcs trivial.
        s.page_view_count > 0                    as did_reach_page_view,
        s.did_view_item                          as did_reach_view_item,
        s.did_add_to_cart                        as did_reach_add_to_cart,
        s.did_begin_checkout                     as did_reach_begin_checkout,
        s.did_purchase                           as did_reach_purchase,

        s.event_count,
        s.page_view_count,
        s.view_item_count,
        s.add_to_cart_count,
        s.begin_checkout_count,
        s.purchase_count,

        s.purchase_revenue
    from sessions s
    left join drop_off_timing d using (session_pk)

)

select * from final
