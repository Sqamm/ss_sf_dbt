"""
GA4 Funnel Dashboard - Streamlit in Snowflake.

Reads from the dbt project's mart layer:
  - MART_FUNNEL_SUMMARY         (one row per funnel stage)
  - MART_SESSION_FUNNEL         (one row per session, with reach flags)
  - MART_SESSIONS               (one row per session, with revenue + traffic)
  - MART_SESSION_ITEM_FUNNEL    (one row per session x item, reach flags)

Set the database/schema in the sidebar (defaults to MARKETING_DEMO.PROD).
"""

from __future__ import annotations

import pandas as pd
import plotly.graph_objects as go
import streamlit as st
from snowflake.snowpark.context import get_active_session

# ---------- Page setup ----------------------------------------------------- #

st.set_page_config(
    page_title="GA4 Funnel Dashboard",
    page_icon="funnel",
    layout="wide",
)

session = get_active_session()

STAGE_ORDER = [
    ("page_view", "Page View"),
    ("view_item", "View Item"),
    ("add_to_cart", "Add to Cart"),
    ("begin_checkout", "Begin Checkout"),
    ("purchase", "Purchase"),
]
STAGE_LABEL = {k: v for k, v in STAGE_ORDER}
STAGE_COLORS = ["#4C78A8", "#54A24B", "#F58518", "#E45756", "#72B7B2"]


# ---------- Sidebar: data source + filters --------------------------------- #

st.sidebar.title("Source")
db = st.sidebar.text_input("Database", value="MARKETING_DEMO")
schema = st.sidebar.text_input("Schema", value="PROD")
fq = lambda t: f'"{db}"."{schema}"."{t}"'  # noqa: E731

st.sidebar.title("Filters")


@st.cache_data(ttl=600, show_spinner=False)
def load_filter_options(db: str, schema: str) -> dict:
    df = session.sql(f"""
        select
            min(session_date)                as min_date,
            max(session_date)                as max_date,
            array_agg(distinct traffic_source) within group (order by traffic_source)
                as sources,
            array_agg(distinct traffic_medium) within group (order by traffic_medium)
                as mediums,
            array_agg(distinct device_category) within group (order by device_category)
                as devices
        from {fq('MART_SESSIONS')}
    """).to_pandas()
    row = df.iloc[0]
    import json
    return {
        "min_date": pd.to_datetime(row["MIN_DATE"]).date(),
        "max_date": pd.to_datetime(row["MAX_DATE"]).date(),
        "sources": [s for s in json.loads(row["SOURCES"]) if s is not None],
        "mediums": [m for m in json.loads(row["MEDIUMS"]) if m is not None],
        "devices": [d for d in json.loads(row["DEVICES"]) if d is not None],
    }


try:
    opts = load_filter_options(db, schema)
except Exception as e:  # noqa: BLE001
    st.error(f"Could not read from `{db}.{schema}`. Check the sidebar values.\n\n{e}")
    st.stop()

date_range = st.sidebar.date_input(
    "Session date range",
    value=(opts["min_date"], opts["max_date"]),
    min_value=opts["min_date"],
    max_value=opts["max_date"],
)
if isinstance(date_range, tuple) and len(date_range) == 2:
    start_date, end_date = date_range
else:
    start_date = end_date = date_range  # single-date selection in progress

selected_sources = st.sidebar.multiselect(
    "Traffic source", opts["sources"], default=opts["sources"]
)
selected_mediums = st.sidebar.multiselect(
    "Traffic medium", opts["mediums"], default=opts["mediums"]
)
selected_devices = st.sidebar.multiselect(
    "Device category", opts["devices"], default=opts["devices"]
)


def in_clause(values: list[str]) -> str:
    if not values:
        return "1=0"  # nothing selected -> match nothing
    quoted = ",".join("'" + v.replace("'", "''") + "'" for v in values)
    return f"in ({quoted})"


where_sql = f"""
    session_date between '{start_date}' and '{end_date}'
    and (traffic_source {in_clause(selected_sources)} or traffic_source is null)
    and (traffic_medium {in_clause(selected_mediums)} or traffic_medium is null)
    and (device_category {in_clause(selected_devices)} or device_category is null)
""".strip()


# ---------- Load filtered session-level data ------------------------------- #

@st.cache_data(ttl=300, show_spinner="Loading sessions...")
def load_sessions(db: str, schema: str, where: str) -> pd.DataFrame:
    return session.sql(f"""
        select
            f.session_pk,
            f.session_date,
            f.deepest_stage_reached,
            f.deepest_stage_name,
            f.did_reach_page_view,
            f.did_reach_view_item,
            f.did_reach_add_to_cart,
            f.did_reach_begin_checkout,
            f.did_reach_purchase,
            s.purchase_revenue,
            s.traffic_source,
            s.traffic_medium,
            s.traffic_campaign,
            s.device_category,
            s.session_duration_seconds,
            s.event_count
        from {fq('MART_SESSION_FUNNEL')} f
        join {fq('MART_SESSIONS')} s using (session_pk)
        where {where}
    """).to_pandas()


sessions_df = load_sessions(db, schema, where_sql)

if sessions_df.empty:
    st.warning("No sessions match the current filters.")
    st.stop()


# ---------- Compute funnel from filtered set ------------------------------- #

def compute_funnel(df: pd.DataFrame) -> pd.DataFrame:
    total = len(df)
    rows = []
    flags = [
        ("page_view", "DID_REACH_PAGE_VIEW"),
        ("view_item", "DID_REACH_VIEW_ITEM"),
        ("add_to_cart", "DID_REACH_ADD_TO_CART"),
        ("begin_checkout", "DID_REACH_BEGIN_CHECKOUT"),
        ("purchase", "DID_REACH_PURCHASE"),
    ]
    prev_reached = total
    for i, (stage, col) in enumerate(flags, start=1):
        reached = int(df[col].fillna(False).sum())
        next_reached = (
            int(df[flags[i][1]].fillna(False).sum()) if i < len(flags) else 0
        )
        dropped_here = reached - next_reached if i < len(flags) else reached
        rows.append({
            "stage_num": i,
            "stage_name": stage,
            "stage_label": STAGE_LABEL[stage],
            "sessions_reached": reached,
            "sessions_dropped_here": max(dropped_here, 0),
            "share_of_total": reached / total if total else 0,
            "conversion_from_prev": (
                reached / prev_reached if prev_reached else None
            ),
            "drop_off_rate_at_stage": (
                (reached - next_reached) / reached
                if reached and i < len(flags)
                else None
            ),
        })
        prev_reached = reached
    return pd.DataFrame(rows)


funnel_df = compute_funnel(sessions_df)
total_sessions = len(sessions_df)
purchase_sessions = int(sessions_df["DID_REACH_PURCHASE"].fillna(False).sum())
total_revenue = float(sessions_df["PURCHASE_REVENUE"].fillna(0).sum())


# ---------- Header KPIs ---------------------------------------------------- #

st.title("GA4 Funnel Dashboard")
st.caption(
    f"{total_sessions:,} sessions | "
    f"{start_date} - {end_date} | "
    f"source: `{db}.{schema}`"
)

k1, k2, k3, k4, k5 = st.columns(5)
k1.metric("Total sessions", f"{total_sessions:,}")
k2.metric(
    "Sessions w/ funnel activity",
    f"{int(funnel_df.iloc[0]['sessions_reached']):,}",
    f"{funnel_df.iloc[0]['share_of_total']:.1%}",
)
k3.metric(
    "Purchase sessions",
    f"{purchase_sessions:,}",
    (
        f"{purchase_sessions / total_sessions:.2%} CVR"
        if total_sessions else None
    ),
)
k4.metric("Total revenue", f"${total_revenue:,.0f}")
k5.metric(
    "Avg order value",
    f"${total_revenue / purchase_sessions:,.2f}" if purchase_sessions else "-",
)

st.divider()

# ---------- Row 1: Funnel chart + drop-off rates --------------------------- #

col_funnel, col_drop = st.columns([3, 2], gap="large")

with col_funnel:
    st.subheader("Conversion funnel")
    fig = go.Figure(go.Funnel(
        y=funnel_df["stage_label"],
        x=funnel_df["sessions_reached"],
        textposition="inside",
        textinfo="value+percent initial",
        marker={"color": STAGE_COLORS},
        connector={"line": {"color": "rgb(160,160,160)", "width": 1}},
        hovertemplate=(
            "<b>%{y}</b><br>"
            "Sessions reached: %{x:,}<br>"
            "% of total: %{customdata[0]:.1%}<br>"
            "Conversion from prev: %{customdata[1]}"
            "<extra></extra>"
        ),
        customdata=list(zip(
            funnel_df["share_of_total"],
            [
                f"{c:.1%}" if pd.notnull(c) else "-"
                for c in funnel_df["conversion_from_prev"]
            ],
        )),
    ))
    fig.update_layout(
        height=420,
        margin={"l": 0, "r": 0, "t": 10, "b": 10},
    )
    st.plotly_chart(fig, use_container_width=True)

with col_drop:
    st.subheader("Drop-off at each stage")
    drop_df = funnel_df[funnel_df["stage_num"] < 5].copy()
    bar = go.Figure(go.Bar(
        x=drop_df["stage_label"],
        y=drop_df["drop_off_rate_at_stage"],
        text=[f"{v:.1%}" for v in drop_df["drop_off_rate_at_stage"]],
        textposition="outside",
        marker_color="#E45756",
        hovertemplate=(
            "<b>%{x}</b><br>"
            "Drop-off rate: %{y:.1%}"
            "<extra></extra>"
        ),
    ))
    bar.update_layout(
        height=420,
        yaxis={"tickformat": ".0%", "title": "Drop-off rate"},
        xaxis={"title": ""},
        margin={"l": 0, "r": 0, "t": 10, "b": 10},
    )
    st.plotly_chart(bar, use_container_width=True)

# ---------- Row 2: Customer journey Sankey --------------------------------- #

st.subheader("Customer journey")
st.caption(
    "Each step shows how many sessions advanced to the next funnel stage "
    "vs. dropped off. The 'Bounced' branch leaving Page View represents "
    "sessions with no funnel activity at all."
)


def build_sankey(df: pd.DataFrame, total: int) -> go.Figure:
    no_funnel = total - int(df.iloc[0]["sessions_reached"])

    nodes = [
        "All sessions",
        "Bounced (no funnel activity)",
        "Reached Page View",
        "Reached View Item",
        "Dropped at Page View",
        "Reached Add to Cart",
        "Dropped at View Item",
        "Reached Begin Checkout",
        "Dropped at Add to Cart",
        "Purchased",
        "Dropped at Begin Checkout",
    ]
    idx = {label: i for i, label in enumerate(nodes)}

    page_view = int(df.iloc[0]["sessions_reached"])
    view_item = int(df.iloc[1]["sessions_reached"])
    add_to_cart = int(df.iloc[2]["sessions_reached"])
    begin_checkout = int(df.iloc[3]["sessions_reached"])
    purchase = int(df.iloc[4]["sessions_reached"])

    links = [
        # All sessions split
        ("All sessions", "Reached Page View", page_view, "#4C78A8"),
        ("All sessions", "Bounced (no funnel activity)", no_funnel, "#BAB0AC"),
        # Page View -> View Item or drop
        ("Reached Page View", "Reached View Item", view_item, "#54A24B"),
        ("Reached Page View", "Dropped at Page View",
         page_view - view_item, "#E45756"),
        # View Item -> Add to Cart or drop
        ("Reached View Item", "Reached Add to Cart", add_to_cart, "#F58518"),
        ("Reached View Item", "Dropped at View Item",
         view_item - add_to_cart, "#E45756"),
        # Add to Cart -> Begin Checkout or drop
        ("Reached Add to Cart", "Reached Begin Checkout",
         begin_checkout, "#72B7B2"),
        ("Reached Add to Cart", "Dropped at Add to Cart",
         add_to_cart - begin_checkout, "#E45756"),
        # Begin Checkout -> Purchase or drop
        ("Reached Begin Checkout", "Purchased", purchase, "#54A24B"),
        ("Reached Begin Checkout", "Dropped at Begin Checkout",
         begin_checkout - purchase, "#E45756"),
    ]

    def hex_to_rgba(hx: str, a: float = 0.45) -> str:
        hx = hx.lstrip("#")
        r, g, b = int(hx[0:2], 16), int(hx[2:4], 16), int(hx[4:6], 16)
        return f"rgba({r}, {g}, {b}, {a})"

    sources = [idx[s] for s, _, v, _ in links if v > 0]
    targets = [idx[t] for _, t, v, _ in links if v > 0]
    values = [v for _, _, v, _ in links if v > 0]
    colors = [hex_to_rgba(c) for _, _, v, c in links if v > 0]

    fig = go.Figure(go.Sankey(
        arrangement="snap",
        node={
            "label": nodes,
            "pad": 18,
            "thickness": 18,
            "line": {"color": "rgba(0,0,0,0.2)", "width": 0.5},
        },
        link={
            "source": sources,
            "target": targets,
            "value": values,
            "color": colors,
        },
    ))
    fig.update_layout(height=520, margin={"l": 0, "r": 0, "t": 10, "b": 10})
    return fig


st.plotly_chart(
    build_sankey(funnel_df, total_sessions),
    use_container_width=True,
)

# ---------- Row 3: stage-by-stage table + segment view --------------------- #

col_table, col_segment = st.columns(2, gap="large")

with col_table:
    st.subheader("Stage-by-stage detail")
    display = funnel_df[[
        "stage_num", "stage_label", "sessions_reached",
        "sessions_dropped_here", "share_of_total",
        "conversion_from_prev", "drop_off_rate_at_stage",
    ]].rename(columns={
        "stage_num": "Stage",
        "stage_label": "Name",
        "sessions_reached": "Reached",
        "sessions_dropped_here": "Dropped here",
        "share_of_total": "% of total",
        "conversion_from_prev": "From prev stage",
        "drop_off_rate_at_stage": "Drop-off rate",
    })
    st.dataframe(
        display,
        hide_index=True,
        use_container_width=True,
        column_config={
            "% of total": st.column_config.ProgressColumn(
                "% of total", format="%.1f%%", min_value=0, max_value=1,
            ),
            "From prev stage": st.column_config.NumberColumn(
                "From prev stage", format="%.1f%%",
            ),
            "Drop-off rate": st.column_config.NumberColumn(
                "Drop-off rate", format="%.1f%%",
            ),
            "Reached": st.column_config.NumberColumn(
                "Reached", format="%d",
            ),
            "Dropped here": st.column_config.NumberColumn(
                "Dropped here", format="%d",
            ),
        },
    )

with col_segment:
    st.subheader("Conversion by segment")
    segment_dim = st.selectbox(
        "Break down by",
        options=[
            ("traffic_source", "Traffic source"),
            ("traffic_medium", "Traffic medium"),
            ("device_category", "Device category"),
            ("traffic_campaign", "Traffic campaign"),
        ],
        format_func=lambda x: x[1],
        key="segment_dim",
    )[0].upper()

    seg_df = (
        sessions_df
        .assign(
            segment=lambda d: d[segment_dim].fillna("(unknown)"),
            is_purchase=lambda d: d["DID_REACH_PURCHASE"].fillna(False).astype(int),
        )
        .groupby("segment", as_index=False)
        .agg(
            sessions=("SESSION_PK", "count"),
            purchases=("is_purchase", "sum"),
            revenue=("PURCHASE_REVENUE", lambda s: float(s.fillna(0).sum())),
        )
        .assign(
            cvr=lambda d: d["purchases"] / d["sessions"].where(d["sessions"] > 0),
            aov=lambda d: d["revenue"] / d["purchases"].where(d["purchases"] > 0),
        )
        .sort_values("sessions", ascending=False)
        .head(20)
    )
    st.dataframe(
        seg_df.rename(columns={
            "segment": "Segment",
            "sessions": "Sessions",
            "purchases": "Purchases",
            "revenue": "Revenue",
            "cvr": "CVR",
            "aov": "AOV",
        }),
        hide_index=True,
        use_container_width=True,
        column_config={
            "Sessions": st.column_config.NumberColumn("Sessions", format="%d"),
            "Purchases": st.column_config.NumberColumn("Purchases", format="%d"),
            "Revenue": st.column_config.NumberColumn("Revenue", format="$%.0f"),
            "CVR": st.column_config.NumberColumn("CVR", format="%.2f%%"),
            "AOV": st.column_config.NumberColumn("AOV", format="$%.2f"),
        },
    )

# ---------- Row 4: Item-level funnel --------------------------------------- #

st.divider()
st.subheader("Item-level funnel")
st.caption(
    "How far down the funnel did the sessions that interacted with each item "
    "get? A session is counted once per item it touched, so a single session "
    "that viewed, carted, and purchased the same product adds 1 to every "
    "reached stage. The sidebar filters (date / traffic / device) apply here."
)

item_ctrl1, item_ctrl2, item_ctrl3 = st.columns([1, 1, 2])
top_n_items = item_ctrl1.number_input(
    "Show top N items",
    min_value=5, max_value=100, value=15, step=5,
    help="Items are ranked by the 'Sort by' metric.",
)
item_sort_metric = item_ctrl2.selectbox(
    "Sort by",
    options=[
        ("sessions_viewed",      "Sessions viewed"),
        ("sessions_carted",      "Sessions carted"),
        ("sessions_purchased",   "Sessions purchased"),
        ("revenue",              "Revenue"),
        ("cart_to_purchase",     "Cart -> Purchase rate"),
        ("view_to_purchase",     "View -> Purchase rate"),
    ],
    format_func=lambda x: x[1],
    key="item_sort_metric",
)[0]
min_item_sessions = item_ctrl3.slider(
    "Minimum sessions that reached any stage for the item",
    min_value=1, max_value=500, value=10,
    help="Filters out long-tail items with tiny sample sizes before ranking.",
)


@st.cache_data(ttl=300, show_spinner="Loading item funnel...")
def load_session_items(db: str, schema: str, where: str) -> pd.DataFrame:
    return session.sql(f"""
        select
            i.item_id,
            i.item_name,
            i.item_brand,
            i.item_category,
            i.did_view_item,
            i.did_add_to_cart,
            i.did_begin_checkout,
            i.did_purchase,
            i.units_purchased,
            i.item_revenue
        from {fq('MART_SESSION_ITEM_FUNNEL')} i
        join {fq('MART_SESSIONS')} s using (session_pk)
        where {where}
    """).to_pandas()


session_items_df = load_session_items(db, schema, where_sql)

if session_items_df.empty:
    st.info("No item-level data for the current filters.")
else:
    item_funnel = (
        session_items_df
        .assign(
            item_label=lambda d: (
                d["ITEM_NAME"].fillna("(unnamed)").astype(str)
                + "  |  "
                + d["ITEM_ID"].astype(str)
            ),
        )
        .groupby(["ITEM_ID", "item_label"], as_index=False, dropna=False)
        .agg(
            sessions_viewed=(
                "DID_VIEW_ITEM",
                lambda s: int(s.fillna(False).sum()),
            ),
            sessions_carted=(
                "DID_ADD_TO_CART",
                lambda s: int(s.fillna(False).sum()),
            ),
            sessions_checked_out=(
                "DID_BEGIN_CHECKOUT",
                lambda s: int(s.fillna(False).sum()),
            ),
            sessions_purchased=(
                "DID_PURCHASE",
                lambda s: int(s.fillna(False).sum()),
            ),
            units_purchased=(
                "UNITS_PURCHASED",
                lambda s: int(s.fillna(0).sum()),
            ),
            revenue=(
                "ITEM_REVENUE",
                lambda s: float(s.fillna(0).sum()),
            ),
        )
    )

    # Drop long-tail items before ranking: "any stage reach" is the max across
    # the four stage-reach counts for the item.
    item_funnel["any_stage"] = item_funnel[[
        "sessions_viewed", "sessions_carted",
        "sessions_checked_out", "sessions_purchased",
    ]].max(axis=1)
    item_funnel = item_funnel[item_funnel["any_stage"] >= min_item_sessions].copy()

    def _safe_ratio(num: pd.Series, den: pd.Series) -> pd.Series:
        return (num / den).where(den > 0)

    item_funnel["view_to_cart"] = _safe_ratio(
        item_funnel["sessions_carted"], item_funnel["sessions_viewed"]
    )
    item_funnel["cart_to_checkout"] = _safe_ratio(
        item_funnel["sessions_checked_out"], item_funnel["sessions_carted"]
    )
    item_funnel["checkout_to_purchase"] = _safe_ratio(
        item_funnel["sessions_purchased"], item_funnel["sessions_checked_out"]
    )
    item_funnel["cart_to_purchase"] = _safe_ratio(
        item_funnel["sessions_purchased"], item_funnel["sessions_carted"]
    )
    item_funnel["view_to_purchase"] = _safe_ratio(
        item_funnel["sessions_purchased"], item_funnel["sessions_viewed"]
    )

    if item_funnel.empty:
        st.info(
            f"No items meet the minimum of {min_item_sessions} sessions. "
            "Lower the threshold or broaden the filters."
        )
    else:
        item_funnel = (
            item_funnel
            .sort_values(item_sort_metric, ascending=False)
            .head(int(top_n_items))
        )

        display_items = item_funnel.rename(columns={
            "item_label": "Item",
            "sessions_viewed": "Viewed",
            "sessions_carted": "Carted",
            "sessions_checked_out": "Checked out",
            "sessions_purchased": "Purchased",
            "view_to_cart": "View -> Cart",
            "cart_to_purchase": "Cart -> Purchase",
            "view_to_purchase": "View -> Purchase",
            "units_purchased": "Units",
            "revenue": "Revenue",
        })[[
            "Item", "Viewed", "Carted", "Checked out", "Purchased",
            "View -> Cart", "Cart -> Purchase", "View -> Purchase",
            "Units", "Revenue",
        ]]

        st.dataframe(
            display_items,
            hide_index=True,
            use_container_width=True,
            column_config={
                "Viewed": st.column_config.NumberColumn("Viewed", format="%d"),
                "Carted": st.column_config.NumberColumn("Carted", format="%d"),
                "Checked out": st.column_config.NumberColumn(
                    "Checked out", format="%d"
                ),
                "Purchased": st.column_config.NumberColumn(
                    "Purchased", format="%d"
                ),
                "View -> Cart": st.column_config.ProgressColumn(
                    "View -> Cart", format="%.1f%%",
                    min_value=0, max_value=1,
                ),
                "Cart -> Purchase": st.column_config.ProgressColumn(
                    "Cart -> Purchase", format="%.1f%%",
                    min_value=0, max_value=1,
                ),
                "View -> Purchase": st.column_config.ProgressColumn(
                    "View -> Purchase", format="%.1f%%",
                    min_value=0, max_value=1,
                ),
                "Units": st.column_config.NumberColumn("Units", format="%d"),
                "Revenue": st.column_config.NumberColumn(
                    "Revenue", format="$%.0f",
                ),
            },
        )

        # Horizontal bar chart: cart -> purchase rate for the same top items,
        # ordered the same way as the table so visual + table line up.
        chart_df = item_funnel[item_funnel["sessions_carted"] > 0].copy()
        if not chart_df.empty:
            fig_item = go.Figure(go.Bar(
                y=chart_df["item_label"],
                x=chart_df["cart_to_purchase"].fillna(0),
                orientation="h",
                marker_color="#54A24B",
                text=[
                    f"{v:.1%}" if pd.notnull(v) else "-"
                    for v in chart_df["cart_to_purchase"]
                ],
                textposition="outside",
                hovertemplate=(
                    "<b>%{y}</b><br>"
                    "Cart -> Purchase: %{x:.1%}<br>"
                    "<extra></extra>"
                ),
            ))
            fig_item.update_layout(
                title=f"Cart -> Purchase rate, top {len(chart_df)} items",
                xaxis={"tickformat": ".0%", "title": "Conversion rate"},
                yaxis={"title": "", "autorange": "reversed"},
                height=max(320, 28 * len(chart_df) + 100),
                margin={"l": 0, "r": 0, "t": 40, "b": 10},
            )
            st.plotly_chart(fig_item, use_container_width=True)


# ---------- Footer: sample sessions explorer ------------------------------- #

with st.expander("Browse sample sessions"):
    st.dataframe(
        sessions_df.head(500),
        hide_index=True,
        use_container_width=True,
    )
