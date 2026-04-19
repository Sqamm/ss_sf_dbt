with unpivoted as (

    {{ dbt_utils.unpivot(
        relation=ref('int_funnel_stage_counts'),
        cast_to='integer',
        exclude=['total_sessions'],
        field_name='stage_name',
        value_name='sessions_reached'
    ) }}

),

with_stage_num as (

    select
        -- dbt_utils.unpivot emits stage_name using Snowflake's stored
        -- (uppercase) column identifiers, so normalize before matching.
        case lower(stage_name)
            when 'page_view'      then 1
            when 'view_item'      then 2
            when 'add_to_cart'    then 3
            when 'begin_checkout' then 4
            when 'purchase'       then 5
        end                                      as stage_num,
        lower(stage_name)                        as stage_name,
        sessions_reached,
        total_sessions
    from unpivoted

),

with_drops as (

    -- sessions_dropped_here = sessions that reached this stage but no further.
    -- For stages 1-4 that's `reached(N) - reached(N+1)`. For stage 5 (the
    -- last stage) every reached session counts as a "drop-off" (a successful
    -- conversion, but conceptually the session ended here too).
    select
        stage_num,
        stage_name,
        sessions_reached,
        coalesce(
            sessions_reached - lead(sessions_reached) over (order by stage_num),
            sessions_reached
        )                                        as sessions_dropped_here,
        total_sessions
    from with_stage_num

),

with_rates as (

    select
        stage_num,
        stage_name,
        sessions_reached,
        sessions_dropped_here,
        total_sessions,

        sessions_reached::float / nullif(total_sessions, 0)
            as share_of_total_sessions,

        sessions_reached::float
            / nullif(lag(sessions_reached) over (order by stage_num), 0)
            as conversion_from_prev_stage,

        sessions_dropped_here::float / nullif(sessions_reached, 0)
            as drop_off_rate_at_stage
    from with_drops

)

select * from with_rates
order by stage_num
