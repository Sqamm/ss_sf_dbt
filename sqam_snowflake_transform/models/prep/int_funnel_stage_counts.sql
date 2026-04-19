-- materialized as view as values are unpivoted
{{ config(materialized='view') }}
with sessions as (

    select * from {{ ref('mart_session_funnel') }}

)

select
    count(*)                                   as total_sessions,
    count_if(deepest_stage_reached >= 1)       as page_view,
    count_if(deepest_stage_reached >= 2)       as view_item,
    count_if(deepest_stage_reached >= 3)       as add_to_cart,
    count_if(deepest_stage_reached >= 4)       as begin_checkout,
    count_if(deepest_stage_reached >= 5)       as purchase
from sessions
