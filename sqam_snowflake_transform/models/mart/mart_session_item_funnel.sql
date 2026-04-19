with item_events as (

    select * from {{ ref('int_funnel_item_events') }}

),

aggregated as (

    select
        session_pk,
        item_id,

        -- Item attributes. They shouldn't vary within a single item_id, but
        -- any_value keeps the aggregate legal and stable if the source data
        -- ever disagrees.
        any_value(item_name)                                    as item_name,
        any_value(item_brand)                                   as item_brand,
        any_value(item_category)                                as item_category,

        count_if(event_name = 'view_item')                      as view_item_count,
        count_if(event_name = 'add_to_cart')                    as add_to_cart_count,
        count_if(event_name = 'begin_checkout')                 as begin_checkout_count,
        count_if(event_name = 'purchase')                       as purchase_count,

        boolor_agg(event_name = 'view_item')                    as did_view_item,
        boolor_agg(event_name = 'add_to_cart')                  as did_add_to_cart,
        boolor_agg(event_name = 'begin_checkout')               as did_begin_checkout,
        boolor_agg(event_name = 'purchase')                     as did_purchase,

        max(funnel_stage)                                       as deepest_stage_reached,

        sum(case when event_name = 'purchase' then quantity     end) as units_purchased,
        sum(case when event_name = 'purchase' then item_revenue end) as item_revenue

    from item_events
    group by 1, 2

),

final as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'session_pk',
            'item_id'
        ]) }} as session_item_pk,

        session_pk,
        item_id,
        item_name,
        item_brand,
        item_category,

        view_item_count,
        add_to_cart_count,
        begin_checkout_count,
        purchase_count,

        did_view_item,
        did_add_to_cart,
        did_begin_checkout,
        did_purchase,

        deepest_stage_reached,

        case
            when did_purchase        then 'purchase'
            when did_begin_checkout  then 'begin_checkout'
            when did_add_to_cart     then 'add_to_cart'
            when did_view_item       then 'view_item'
        end                                                     as deepest_stage_name,

        units_purchased,
        item_revenue

    from aggregated

)

select * from final
