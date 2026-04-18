with events as (

    select *
    from {{ ref('stg_ga4__events') }}
    where session_id is not null
      and user_pseudo_id is not null

),

funnel_events as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'user_pseudo_id',
            'session_id'
        ]) }}                                                   as session_pk,

        user_pseudo_id,
        session_id,
        event_timestamp,
        event_name,

        case event_name
            when 'page_view'      then 1
            when 'view_item'      then 2
            when 'add_to_cart'    then 3
            when 'begin_checkout' then 4
            when 'purchase'       then 5
        end                                                     as funnel_stage

    from events
    where event_name in (
        'page_view',
        'view_item',
        'add_to_cart',
        'begin_checkout',
        'purchase'
    )

),

ranked as (

    select
        *,
        max(funnel_stage) over (
            partition by user_pseudo_id, session_id
        ) as session_max_funnel_stage,

        row_number() over (
            partition by user_pseudo_id, session_id
            order by event_timestamp, funnel_stage
        ) as event_seq_in_session
    from funnel_events

)

select * from ranked
