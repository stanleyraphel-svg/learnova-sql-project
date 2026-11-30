# My solutions, added level by level
# Learnova SQL Challenge — Solutions (L1 → L8)

PostgreSQL solutions to the Learnova challenges worked through in this chat, with a short note on the key idea behind each one.

- **Query** tasks are submitted with `SELECT * FROM grader.check('<id>', $$ <query> $$);`
- **Build / behaviour** tasks are created first, then checked with `SELECT * FROM grader.verify('<id>');`
- Level 0 (ingestion) is not included; it was not part of this chat.

> **Column names.** Names confirmed against the schema during the chat include `crm.calls (call_id, lead_id, counsellor_id, call_start, duration_sec, outcome)`, `cx.tickets (ticket_id, enrolment_id, opened_at, category, priority, first_response_at, resolved_at, csat, tags)`, `lms.learner_events (event_id, enrolment_id, event_ts, event_type, payload)`, `mkt.ad_spend (spend_date, source, campaign, impressions, clicks, spend)`, `fin.emi_schedule (enrolment_id, installment_no, due_date, amount_due)`, `ref.holidays (holiday_date, holiday_name)` and `raw.lead_import (source_file, row_in_file, name, email, phone, city, signup_date, program, fee_quoted)`. A few others (for example `fin.payments.method`, `fin.refunds.reason`, `lms.cohorts.cohort_code`) follow the task wording; check them with `information_schema.columns` if a query errors.

## Contents

- [Level 1 · Foundations](#level-1--foundations)
- [Level 2 · Window functions](#level-2--window-functions)
- [Level 3 · Time and behaviour](#level-3--time-and-behaviour)
- [Level 4 · Semi-structured data](#level-4--semi-structured-data)
- [Level 5 · Advanced analytics](#level-5--advanced-analytics)
- [Level 6 · Data engineering](#level-6--data-engineering)
- [Level 7 · Engine room](#level-7--engine-room)
- [Level 8 · Boss fights](#level-8--boss-fights)

---

## Level 1 · Foundations

### L1.01 · Lead volume and paid share, 2025

**Key idea:** one total count and one filtered count (`COUNT(*) FILTER`) in the same query; `100.0 *` avoids integer division; `NULLIF` avoids divide-by-zero; half-open date range.

```sql
SELECT * FROM grader.check('L1.01', $$
SELECT
    date_trunc('month', created_at)::date AS month,
    COUNT(*) AS leads,
    COUNT(*) FILTER (WHERE source IN ('Google Ads', 'Meta Ads', 'Affiliate')) AS paid_leads,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE source IN ('Google Ads', 'Meta Ads', 'Affiliate'))
        / NULLIF(COUNT(*), 0)
    , 2) AS paid_pct
FROM crm.leads
WHERE is_test IS NOT TRUE
  AND created_at >= DATE '2025-01-01'
  AND created_at <  DATE '2026-01-01'
GROUP BY 1
ORDER BY 1
$$);
```

### L1.02 · The NOT IN trap

**Key idea:** `NOT IN (subquery)` returns nothing if the subquery contains a single NULL (`referred_by` is mostly NULL). Use `EXISTS` / `NOT EXISTS`. `EXISTS` also avoids double counting learners with several enrolments.

```sql
SELECT * FROM grader.check('L1.02', $$
WITH learners AS (
    SELECT l.lead_id
    FROM crm.leads l
    WHERE l.is_test IS NOT TRUE
      AND EXISTS (
          SELECT 1
          FROM sales.enrolments e
          WHERE e.lead_id = l.lead_id
            AND e.status IS DISTINCT FROM 'Refunded'
      )
),
flagged AS (
    SELECT
        lr.lead_id,
        EXISTS (
            SELECT 1
            FROM crm.leads r
            WHERE r.referred_by = lr.lead_id
              AND r.is_test IS NOT TRUE
        ) AS has_referred
    FROM learners lr
)
SELECT
    COUNT(*)                                 AS learners,
    COUNT(*) FILTER (WHERE has_referred)     AS referrers,
    COUNT(*) FILTER (WHERE NOT has_referred) AS never_referred
FROM flagged
$$);
```

### L1.03 · Program scorecard, 2025

**Key idea:** `FILTER` works with `SUM` too; `SUM` of nothing is NULL, so `COALESCE(..., 0)`; `::numeric` before `ROUND(x, 2)`.

```sql
SELECT * FROM grader.check('L1.03', $$
SELECT
    p.program_code,
    COUNT(*)                                        AS enrolments,
    COUNT(*) FILTER (WHERE e.status = 'Refunded')   AS refunded,
    COUNT(*) FILTER (WHERE e.status = 'Dropped')    AS dropped,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE e.status IN ('Refunded', 'Dropped'))
        / NULLIF(COUNT(*), 0)
    , 2)                                            AS loss_rate_pct,
    ROUND(AVG(e.discount_pct)::numeric, 2)          AS avg_discount_pct,
    COALESCE(
        SUM(e.net_fee) FILTER (WHERE e.status IS DISTINCT FROM 'Refunded')
    , 0)::numeric                                   AS bookings
FROM sales.enrolments e
JOIN crm.leads    l ON l.lead_id    = e.lead_id
JOIN ref.programs p ON p.program_id = e.program_id
WHERE l.is_test IS NOT TRUE
  AND e.enrolled_at >= DATE '2025-01-01'
  AND e.enrolled_at <  DATE '2026-01-01'
GROUP BY p.program_code
ORDER BY p.program_code
$$);
```

### L1.04 · Sales per price band

**Key idea:** "every row must appear, even with 0" → start `FROM` that table and `LEFT JOIN` the rest. Filter the right-hand side *before* joining (never in `WHERE`), count a right-side column (not `*`), and match dates to ranges with `@>`.

```sql
SELECT * FROM grader.check('L1.04', $$
WITH real_enrolments AS (
    SELECT e.program_id, e.enrolled_at, e.status, e.net_fee
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
)
SELECT
    p.program_code,
    lower(pp.valid_during)        AS price_from,
    pp.list_price,
    COUNT(re.program_id)          AS enrolments,
    COALESCE(
        SUM(re.net_fee) FILTER (WHERE re.status IS DISTINCT FROM 'Refunded')
    , 0)::numeric                 AS bookings
FROM ref.program_prices pp
JOIN ref.programs p
       ON p.program_id = pp.program_id
LEFT JOIN real_enrolments re
       ON re.program_id = pp.program_id
      AND pp.valid_during @> re.enrolled_at::date
GROUP BY p.program_code, pp.program_id, pp.valid_during, pp.list_price
ORDER BY p.program_code, price_from
$$);
```

### L1.05 · Funnel snapshot, Q1 2026

**Key idea:** cohort = leads *created* in Q1, events at any time; "ever reached" = `COUNT(DISTINCT lead_id)`; fixed stage list (`VALUES`) with a step number keeps all seven stages in funnel order.

```sql
SELECT * FROM grader.check('L1.05', $$
WITH cohort AS (
    SELECT lead_id
    FROM crm.leads
    WHERE is_test IS NOT TRUE
      AND created_at >= DATE '2026-01-01'
      AND created_at <  DATE '2026-04-01'
),
stages(step, stage) AS (
    VALUES (1, 'New'), (2, 'Contacted'), (3, 'Qualified'), (4, 'Demo Attended'),
           (5, 'Application'), (6, 'Payment Initiated'), (7, 'Enrolled')
),
reached AS (
    SELECT ev.stage, COUNT(DISTINCT ev.lead_id) AS leads_reached
    FROM crm.lead_stage_events ev
    JOIN cohort c ON c.lead_id = ev.lead_id
    GROUP BY ev.stage
)
SELECT
    s.stage,
    COALESCE(r.leads_reached, 0) AS leads_reached,
    ROUND(
        100.0 * COALESCE(r.leads_reached, 0)
        / NULLIF((SELECT COUNT(*) FROM cohort), 0)
    , 2) AS pct_of_new
FROM stages s
LEFT JOIN reached r ON r.stage = s.stage
ORDER BY s.step
$$);
```

### L1.06 · Chain of command

**Key idea:** a table that points to itself → self-join with aliases. `LEFT JOIN` so counsellors with a missing manager still appear.

```sql
SELECT * FROM grader.check('L1.06', $$
SELECT
    c.counsellor_id,
    c.full_name,
    c.team,
    tl.full_name AS team_lead_name,
    m.full_name  AS manager_name
FROM crm.counsellors c
LEFT JOIN crm.counsellors tl ON tl.counsellor_id = c.manager_id
LEFT JOIN crm.counsellors m  ON m.counsellor_id  = tl.manager_id
WHERE c.role_level IN ('Associate', 'Senior')
  AND c.exited_on IS NULL
ORDER BY c.counsellor_id
$$);
```

### L1.07 · Double-booked learners

**Key idea:** pairs within a group → self-join with `a.id < b.id`. Overlap test: `A.start <= B.end AND B.start <= A.end`. Inclusive ends → `+ 1` day.

```sql
SELECT * FROM grader.check('L1.07', $$
SELECT
    a.lead_id,
    a.enrolment_id AS enrolment_a,
    b.enrolment_id AS enrolment_b,
    LEAST(ca.end_date, cb.end_date)
      - GREATEST(ca.start_date, cb.start_date) + 1 AS overlap_days
FROM sales.enrolments a
JOIN sales.enrolments b
       ON b.lead_id = a.lead_id
      AND b.enrolment_id > a.enrolment_id
JOIN lms.cohorts ca ON ca.cohort_id = a.cohort_id
JOIN lms.cohorts cb ON cb.cohort_id = b.cohort_id
JOIN crm.leads   l  ON l.lead_id    = a.lead_id
WHERE l.is_test IS NOT TRUE
  AND a.status IS DISTINCT FROM 'Refunded'
  AND b.status IS DISTINCT FROM 'Refunded'
  AND ca.start_date <= cb.end_date
  AND cb.start_date <= ca.end_date
ORDER BY 1, 2, 3
$$);
```

---

## Level 2 · Window functions

### L2.01 · Top 3 closers per vertical, 2025

**Key idea:** top N per group = `ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ... DESC, tie-breaker)` in one step, filter `<= N` in the next. `NULLS LAST` because `DESC` puts NULLs first in Postgres.

```sql
SELECT * FROM grader.check('L2.01', $$
WITH bookings AS (
    SELECT
        p.vertical,
        e.counsellor_id,
        SUM(e.net_fee) AS bookings
    FROM sales.enrolments e
    JOIN crm.leads    l ON l.lead_id    = e.lead_id
    JOIN ref.programs p ON p.program_id = e.program_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
      AND e.counsellor_id IS NOT NULL
      AND e.enrolled_at >= DATE '2025-01-01'
      AND e.enrolled_at <  DATE '2026-01-01'
    GROUP BY p.vertical, e.counsellor_id
),
ranked AS (
    SELECT
        vertical,
        counsellor_id,
        bookings,
        ROW_NUMBER() OVER (
            PARTITION BY vertical
            ORDER BY bookings DESC NULLS LAST, counsellor_id ASC
        ) AS rnk
    FROM bookings
)
SELECT vertical, rnk, counsellor_id, bookings::numeric
FROM ranked
WHERE rnk <= 3
ORDER BY vertical, rnk
$$);
```

### L2.02 · Collections: running total and month-on-month

**Key idea:** fill every month first (`generate_series` + `LEFT JOIN`) because `LAG` means "previous row", not "previous month"; running total = `SUM() OVER (ORDER BY ...)`.

```sql
SELECT * FROM grader.check('L2.02', $$
WITH months AS (
    SELECT generate_series(DATE '2024-01-01', DATE '2026-06-01', INTERVAL '1 month')::date AS month
),
monthly AS (
    SELECT
        date_trunc('month', p.paid_at)::date AS month,
        SUM(p.amount) AS collections
    FROM fin.payments p
    JOIN sales.enrolments e ON e.enrolment_id = p.enrolment_id
    JOIN crm.leads        l ON l.lead_id      = e.lead_id
    WHERE p.status = 'Success'
      AND l.is_test IS NOT TRUE
      AND p.paid_at >= DATE '2024-01-01'
      AND p.paid_at <  DATE '2026-07-01'
    GROUP BY 1
),
filled AS (
    SELECT m.month, COALESCE(mo.collections, 0)::numeric AS collections
    FROM months m
    LEFT JOIN monthly mo USING (month)
)
SELECT
    month,
    collections,
    SUM(collections) OVER w AS running_total,
    ROUND(
        100.0 * (collections - LAG(collections) OVER w)
        / NULLIF(LAG(collections) OVER w, 0)
    , 2) AS mom_pct
FROM filled
WINDOW w AS (ORDER BY month ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
ORDER BY month
$$);
```

### L2.03 · Moving average across an outage

**Key idea:** fill missing days with 0, fetch 6 warm-up days from July, compute the window, and filter to August only in the *outer* query.

```sql
SELECT * FROM grader.check('L2.03', $$
WITH days AS (
    SELECT generate_series(DATE '2025-07-26', DATE '2025-08-31', INTERVAL '1 day')::date AS day
),
daily AS (
    SELECT created_at::date AS day, COUNT(*) AS leads
    FROM crm.leads
    WHERE is_test IS NOT TRUE
      AND created_at >= DATE '2025-07-26'
      AND created_at <  DATE '2025-09-01'
    GROUP BY 1
),
filled AS (
    SELECT d.day, COALESCE(dl.leads, 0) AS leads
    FROM days d
    LEFT JOIN daily dl USING (day)
),
with_ma AS (
    SELECT
        day,
        leads,
        ROUND(AVG(leads) OVER (
            ORDER BY day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ), 2) AS ma7
    FROM filled
)
SELECT day, leads, ma7
FROM with_ma
WHERE day >= DATE '2025-08-01'
ORDER BY day
$$);
```

### L2.04 · Runner-up discount

**Key idea:** "second-highest **distinct**" → `DISTINCT` + `DENSE_RANK`; pivot ranks into columns with `MAX(x) FILTER (WHERE rnk = n)`.

```sql
SELECT * FROM grader.check('L2.04', $$
WITH e26 AS (
    SELECT DISTINCT p.program_code, e.discount_pct
    FROM sales.enrolments e
    JOIN crm.leads    l ON l.lead_id    = e.lead_id
    JOIN ref.programs p ON p.program_id = e.program_id
    WHERE l.is_test IS NOT TRUE
      AND e.enrolled_at >= DATE '2026-01-01'
      AND e.enrolled_at <  DATE '2027-01-01'
),
ranked AS (
    SELECT
        program_code,
        discount_pct,
        DENSE_RANK() OVER (
            PARTITION BY program_code
            ORDER BY discount_pct DESC NULLS LAST
        ) AS rnk
    FROM e26
)
SELECT
    program_code,
    MAX(discount_pct) FILTER (WHERE rnk = 1)::numeric AS top_discount,
    MAX(discount_pct) FILTER (WHERE rnk = 2)::numeric AS second_discount
FROM ranked
GROUP BY program_code
ORDER BY program_code
$$);
```

### L2.05 · Fee quartiles

**Key idea:** `NTILE(4)` splits rows into equal-sized groups (by count, not by value); the tie-breaker makes the split repeatable.

```sql
SELECT * FROM grader.check('L2.05', $$
WITH e25 AS (
    SELECT
        p.program_code,
        e.enrolment_id,
        e.net_fee,
        NTILE(4) OVER (
            PARTITION BY p.program_code
            ORDER BY e.net_fee, e.enrolment_id
        ) AS quartile
    FROM sales.enrolments e
    JOIN crm.leads    l ON l.lead_id    = e.lead_id
    JOIN ref.programs p ON p.program_id = e.program_id
    WHERE l.is_test IS NOT TRUE
      AND e.enrolled_at >= DATE '2025-01-01'
      AND e.enrolled_at <  DATE '2026-01-01'
)
SELECT
    program_code,
    quartile,
    COUNT(*)              AS n,
    MIN(net_fee)::numeric AS min_fee,
    MAX(net_fee)::numeric AS max_fee
FROM e25
GROUP BY program_code, quartile
ORDER BY program_code, quartile
$$);
```

### L2.06 · Stage velocity

**Key idea:** find the *first* Enrolled over all history, then filter by year; `LAG` gives consecutive pairs; row comparison `(ts, id) <= (ts, id)` implements "up to and including".

```sql
SELECT * FROM grader.check('L2.06', $$
WITH first_enrolled AS (
    SELECT lead_id, changed_at, event_id
    FROM (
        SELECT
            ev.lead_id, ev.changed_at, ev.event_id,
            ROW_NUMBER() OVER (
                PARTITION BY ev.lead_id
                ORDER BY ev.changed_at, ev.event_id
            ) AS rn
        FROM crm.lead_stage_events ev
        WHERE ev.stage = 'Enrolled'
    ) x
    WHERE rn = 1
),
cohort AS (
    SELECT fe.lead_id, fe.changed_at, fe.event_id
    FROM first_enrolled fe
    JOIN crm.leads l ON l.lead_id = fe.lead_id
    WHERE l.is_test IS NOT TRUE
      AND fe.changed_at >= DATE '2026-01-01'
      AND fe.changed_at <  DATE '2027-01-01'
),
path AS (
    SELECT
        ev.stage                  AS to_stage,
        ev.changed_at,
        LAG(ev.stage)      OVER w AS from_stage,
        LAG(ev.changed_at) OVER w AS prev_changed_at
    FROM crm.lead_stage_events ev
    JOIN cohort c ON c.lead_id = ev.lead_id
    WHERE (ev.changed_at, ev.event_id) <= (c.changed_at, c.event_id)
    WINDOW w AS (PARTITION BY ev.lead_id ORDER BY ev.changed_at, ev.event_id)
)
SELECT
    from_stage,
    to_stage,
    COUNT(*) AS transitions,
    ROUND(AVG(EXTRACT(EPOCH FROM (changed_at - prev_changed_at)) / 3600)::numeric, 2) AS avg_hours
FROM path
WHERE from_stage IS NOT NULL
GROUP BY from_stage, to_stage
ORDER BY from_stage, to_stage
$$);
```

### L2.07 · Trailing talk time (RANGE frames)

**Key idea:** `RANGE BETWEEN INTERVAL '6 days' PRECEDING` looks at *dates*, not rows, so days without calls don't shift the window. `trailing` is a reserved word, so the CTE is named `rolling`.

```sql
SELECT * FROM grader.check('L2.07', $$
WITH daily AS (
    SELECT
        c.call_start::date AS day,
        COALESCE(SUM(c.duration_sec) FILTER (WHERE c.outcome = 'Connected'), 0) AS connected_sec
    FROM crm.calls c
    WHERE c.counsellor_id = 51
      AND c.call_start >= DATE '2026-04-25'
      AND c.call_start <  DATE '2026-06-01'
    GROUP BY 1
),
rolling AS (
    SELECT
        day,
        connected_sec,
        SUM(connected_sec) OVER (
            ORDER BY day
            RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW
        ) AS trailing_sec
    FROM daily
)
SELECT
    day,
    ROUND(connected_sec / 60.0, 2) AS connected_minutes,
    ROUND(trailing_sec  / 60.0, 2) AS trailing_7d_minutes
FROM rolling
WHERE day >= DATE '2026-05-01'
ORDER BY day
$$);
```

### L2.08 · Leaderboard movement

**Key idea:** `RANK()` lets ties share a place; compare with the *previous calendar month* via a self-join on `month - 1 month`, not `LAG` (which would compare with the previous row).

```sql
SELECT * FROM grader.check('L2.08', $$
WITH monthly AS (
    SELECT
        date_trunc('month', e.enrolled_at)::date AS month,
        p.program_code,
        COUNT(*) AS enrolments
    FROM sales.enrolments e
    JOIN crm.leads    l ON l.lead_id    = e.lead_id
    JOIN ref.programs p ON p.program_id = e.program_id
    WHERE l.is_test IS NOT TRUE
      AND e.enrolled_at >= DATE '2026-01-01'
      AND e.enrolled_at <  DATE '2026-07-01'
    GROUP BY 1, 2
),
ranked AS (
    SELECT
        month,
        program_code,
        enrolments,
        RANK() OVER (PARTITION BY month ORDER BY enrolments DESC) AS rnk
    FROM monthly
)
SELECT
    cur.month,
    cur.program_code,
    cur.enrolments,
    cur.rnk,
    prev.rnk - cur.rnk AS rank_change
FROM ranked cur
LEFT JOIN ranked prev
       ON prev.program_code = cur.program_code
      AND prev.month = (cur.month - INTERVAL '1 month')::date
ORDER BY cur.month, cur.rnk, cur.program_code
$$);
```

### L2.09 · Pareto of ad spend

**Key idea:** share of total = `x / SUM(x) OVER ()`; cumulative share = running `SUM`; "core" uses the cumulative share **before** the row (running total − this row), compared on unrounded values; `COLLATE "C"` for a machine-independent tie-break.

```sql
SELECT * FROM grader.check('L2.09', $$
WITH campaign_totals AS (
    SELECT campaign, SUM(spend) AS spend
    FROM mkt.ad_spend
    WHERE spend_date >= DATE '2025-01-01'
      AND spend_date <  DATE '2026-01-01'
    GROUP BY campaign
),
with_cum AS (
    SELECT
        campaign,
        spend,
        SUM(spend) OVER () AS total_spend,
        SUM(spend) OVER (
            ORDER BY spend DESC, campaign COLLATE "C"
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS cum_spend
    FROM campaign_totals
)
SELECT
    campaign,
    spend::numeric                                          AS spend,
    ROUND(100.0 * spend     / NULLIF(total_spend, 0), 2)    AS pct_of_total,
    ROUND(100.0 * cum_spend / NULLIF(total_spend, 0), 2)    AS cumulative_pct,
    (cum_spend - spend) < 0.8 * total_spend                 AS is_core
FROM with_cum
ORDER BY spend DESC, campaign COLLATE "C"
$$);
```

---

## Level 3 · Time and behaviour

### L3.01 · Longest learning streak

**Key idea:** gaps and islands: `date − ROW_NUMBER()` is constant within a run of consecutive days. Deduplicate to one row per day first.

```sql
SELECT * FROM grader.check('L3.01', $$
WITH active_days AS (
    SELECT DISTINCT enrolment_id, event_ts::date AS day
    FROM lms.learner_events
    WHERE enrolment_id IS NOT NULL
),
grouped AS (
    SELECT
        enrolment_id,
        day,
        day - (ROW_NUMBER() OVER (PARTITION BY enrolment_id ORDER BY day))::int AS grp
    FROM active_days
),
streaks AS (
    SELECT
        enrolment_id,
        MIN(day)       AS streak_start,
        MAX(day)       AS streak_end,
        COUNT(*)::int  AS streak_days
    FROM grouped
    GROUP BY enrolment_id, grp
),
best AS (
    SELECT
        enrolment_id, streak_days, streak_start, streak_end,
        ROW_NUMBER() OVER (
            PARTITION BY enrolment_id
            ORDER BY streak_days DESC, streak_start ASC
        ) AS rn
    FROM streaks
)
SELECT enrolment_id, streak_days, streak_start, streak_end
FROM best
WHERE rn = 1
ORDER BY streak_days DESC, enrolment_id ASC
LIMIT 10
$$);
```

### L3.02 · Sessionization

**Key idea:** `LAG` for the gap → 1/0 "new session" flag → running `SUM` of the flag = session number. `BOOL_OR` answers "did any event in the session…?".

```sql
SELECT * FROM grader.check('L3.02', $$
WITH june AS (
    SELECT
        enrolment_id,
        event_id,
        event_ts,
        event_type,
        LAG(event_ts) OVER (
            PARTITION BY enrolment_id
            ORDER BY event_ts, event_id
        ) AS prev_ts
    FROM lms.learner_events
    WHERE event_ts >= TIMESTAMP '2026-06-01'
      AND event_ts <  TIMESTAMP '2026-07-01'
      AND enrolment_id IS NOT NULL
),
flagged AS (
    SELECT
        *,
        CASE WHEN prev_ts IS NULL
               OR event_ts - prev_ts > INTERVAL '30 minutes'
             THEN 1 ELSE 0 END AS is_new
    FROM june
),
numbered AS (
    SELECT
        *,
        SUM(is_new) OVER (
            PARTITION BY enrolment_id
            ORDER BY event_ts, event_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS session_no
    FROM flagged
),
session_summary AS (
    SELECT
        enrolment_id,
        session_no,
        MIN(event_ts) AS first_ts,
        MAX(event_ts) AS last_ts,
        COUNT(*)      AS n_events,
        COALESCE(BOOL_OR(event_type = 'logout'), false) AS has_logout
    FROM numbered
    GROUP BY enrolment_id, session_no
)
SELECT
    COUNT(*) AS sessions,
    ROUND(AVG(EXTRACT(EPOCH FROM (last_ts - first_ts)) / 60)::numeric, 2) AS avg_session_minutes,
    ROUND(AVG(n_events)::numeric, 2)                                     AS avg_events_per_session,
    ROUND(100.0 * COUNT(*) FILTER (WHERE NOT has_logout)
          / NULLIF(COUNT(*), 0), 2)                                      AS pct_without_logout
FROM session_summary
$$);
```

### L3.03 · Weekly retention matrix

**Key idea:** population × activity × full grid (`CROSS JOIN generate_series`), then `LEFT JOIN`. Week number = `(date − start) / 7` with integer division; count people, not events.

```sql
SELECT * FROM grader.check('L3.03', $$
WITH population AS (
    SELECT
        e.enrolment_id,
        c.start_date,
        date_trunc('month', c.start_date)::date AS cohort_month
    FROM sales.enrolments e
    JOIN crm.leads   l ON l.lead_id   = e.lead_id
    JOIN lms.cohorts c ON c.cohort_id = e.cohort_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
      AND c.start_date >= DATE '2025-01-01'
      AND c.start_date <  DATE '2025-07-01'
),
sizes AS (
    SELECT cohort_month, COUNT(*) AS cohort_size
    FROM population
    GROUP BY cohort_month
),
grid AS (
    SELECT s.cohort_month, s.cohort_size, w.week_no
    FROM sizes s
    CROSS JOIN generate_series(0, 12) AS w(week_no)
),
activity AS (
    SELECT DISTINCT
        p.cohort_month,
        p.enrolment_id,
        (ev.event_ts::date - p.start_date) / 7 AS week_no
    FROM population p
    JOIN lms.learner_events ev ON ev.enrolment_id = p.enrolment_id
    WHERE ev.event_ts::date - p.start_date BETWEEN 0 AND 90
),
weekly AS (
    SELECT cohort_month, week_no, COUNT(*) AS active
    FROM activity
    GROUP BY cohort_month, week_no
)
SELECT
    g.cohort_month,
    g.week_no,
    COALESCE(w.active, 0) AS active,
    g.cohort_size,
    ROUND(100.0 * COALESCE(w.active, 0) / NULLIF(g.cohort_size, 0), 2) AS retention_pct
FROM grid g
LEFT JOIN weekly w
       ON w.cohort_month = g.cohort_month
      AND w.week_no      = g.week_no
ORDER BY g.cohort_month, g.week_no
$$);
```

### L3.04 · Ordered funnel with deadlines

**Key idea:** first time per stage = `MIN(time) FILTER (WHERE stage = ...)`; keep leads with no events (`LEFT JOIN`) in the denominator; build each flag from its own rule (don't chain them).

```sql
SELECT * FROM grader.check('L3.04', $$
WITH cohort AS (
    SELECT lead_id, source, created_at
    FROM crm.leads
    WHERE is_test IS NOT TRUE
      AND created_at >= DATE '2025-01-01'
      AND created_at <  DATE '2026-01-01'
),
firsts AS (
    SELECT
        ev.lead_id,
        MIN(ev.changed_at) FILTER (WHERE ev.stage = 'Qualified')   AS q_at,
        MIN(ev.changed_at) FILTER (WHERE ev.stage = 'Application') AS app_at,
        MIN(ev.changed_at) FILTER (WHERE ev.stage = 'Enrolled')    AS enr_at
    FROM crm.lead_stage_events ev
    JOIN cohort c ON c.lead_id = ev.lead_id
    GROUP BY ev.lead_id
),
flags AS (
    SELECT
        c.source,
        COALESCE(f.q_at - c.created_at <= INTERVAL '7 days', false) AS q7,
        COALESCE(f.app_at - c.created_at <= INTERVAL '30 days'
                 AND f.app_at > f.q_at, false)                       AS app30,
        COALESCE(f.enr_at - c.created_at <= INTERVAL '45 days'
                 AND f.enr_at > f.app_at
                 AND f.app_at > f.q_at, false)                       AS enr45
    FROM cohort c
    LEFT JOIN firsts f ON f.lead_id = c.lead_id
)
SELECT
    source,
    COUNT(*) AS leads,
    ROUND(100.0 * COUNT(*) FILTER (WHERE q7)    / COUNT(*), 2) AS q7_pct,
    ROUND(100.0 * COUNT(*) FILTER (WHERE app30) / COUNT(*), 2) AS app30_pct,
    ROUND(100.0 * COUNT(*) FILTER (WHERE enr45) / COUNT(*), 2) AS enr45_pct
FROM flags
GROUP BY source
ORDER BY source
$$);
```

### L3.05 · SLA in business hours

**Key idea:** split each ticket into days (`LATERAL generate_series`), keep Mon–Sat non-holidays, clip each day to 09:00–18:00 with the overlap formula, then sum. Calculate per-day minutes **before** the `LEFT JOIN`, because `LEAST`/`GREATEST` ignore NULLs.

```sql
SELECT * FROM grader.check('L3.05', $$
WITH t AS (
    SELECT ticket_id, priority, opened_at, first_response_at
    FROM cx.tickets
    WHERE opened_at >= TIMESTAMP '2026-01-01'
      AND opened_at <  TIMESTAMP '2026-04-01'
      AND first_response_at IS NOT NULL
),
day_minutes AS (
    SELECT
        t.ticket_id,
        GREATEST(0, EXTRACT(EPOCH FROM (
            LEAST(t.first_response_at, d::date + TIME '18:00')
          - GREATEST(t.opened_at,      d::date + TIME '09:00')
        )) / 60) AS mins
    FROM t
    CROSS JOIN LATERAL generate_series(
        date_trunc('day', t.opened_at), t.first_response_at, INTERVAL '1 day'
    ) AS d
    WHERE EXTRACT(ISODOW FROM d) BETWEEN 1 AND 6
      AND NOT EXISTS (
          SELECT 1 FROM ref.holidays h WHERE h.holiday_date = d::date
      )
),
ticket_minutes AS (
    SELECT ticket_id, SUM(mins) AS mins
    FROM day_minutes
    GROUP BY ticket_id
),
per_ticket AS (
    SELECT
        t.ticket_id,
        t.priority,
        COALESCE(tm.mins, 0) AS biz_minutes,
        CASE t.priority WHEN 'P1' THEN 60
                        WHEN 'P2' THEN 240
                        WHEN 'P3' THEN 480 END AS target_minutes
    FROM t
    LEFT JOIN ticket_minutes tm ON tm.ticket_id = t.ticket_id
)
SELECT
    priority,
    COUNT(*)                                              AS tickets,
    COUNT(*) FILTER (WHERE biz_minutes <= target_minutes) AS sla_met,
    ROUND(100.0 * COUNT(*) FILTER (WHERE biz_minutes <= target_minutes)
          / COUNT(*), 2)                                  AS sla_met_pct,
    ROUND((AVG(biz_minutes) / 60)::numeric, 2)            AS avg_business_hours
FROM per_ticket
GROUP BY priority
ORDER BY priority
$$);
```

### L3.06 · Peak concurrent calls

**Key idea:** sweep: each call becomes +1 at start and −1 at end; running `SUM` = calls in progress. At equal timestamps ends sort first (half-open intervals). `UNION ALL`, never `UNION`.

```sql
SELECT * FROM grader.check('L3.06', $$
WITH calls AS (
    SELECT
        call_start::date                                AS day,
        call_start                                      AS start_ts,
        call_start + duration_sec * INTERVAL '1 second' AS end_ts
    FROM crm.calls
    WHERE outcome = 'Connected'
      AND duration_sec IS NOT NULL
      AND call_start >= TIMESTAMP '2026-06-01'
      AND call_start <  TIMESTAMP '2026-07-01'
),
events AS (
    SELECT day, start_ts AS ts,  1 AS delta FROM calls
    UNION ALL
    SELECT day, end_ts   AS ts, -1 AS delta FROM calls
),
running AS (
    SELECT
        day,
        ts,
        SUM(delta) OVER (
            PARTITION BY day
            ORDER BY ts, delta
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS in_progress
    FROM events
),
ranked AS (
    SELECT
        day, ts, in_progress,
        ROW_NUMBER() OVER (PARTITION BY day ORDER BY in_progress DESC, ts ASC) AS rn
    FROM running
)
SELECT day, in_progress AS peak, ts AS peak_at
FROM ranked
WHERE rn = 1
ORDER BY day
$$);
```

### L3.07 · Speed to lead

**Key idea:** one `LEFT JOIN` serves two denominators: `COUNT(*)` = all leads, while `COUNT(mins)` and `percentile_cont` skip NULLs (= called leads only). Cast percentiles to `numeric` before `ROUND`.

```sql
SELECT * FROM grader.check('L3.07', $$
WITH cohort AS (
    SELECT lead_id, source, created_at
    FROM crm.leads
    WHERE is_test IS NOT TRUE
      AND created_at >= DATE '2026-01-01'
      AND created_at <  DATE '2027-01-01'
),
first_call AS (
    SELECT c.lead_id, MIN(cl.call_start) AS first_call_at
    FROM cohort c
    JOIN crm.calls cl ON cl.lead_id = c.lead_id
    GROUP BY c.lead_id
),
per_lead AS (
    SELECT
        c.source,
        EXTRACT(EPOCH FROM (fc.first_call_at - c.created_at)) / 60 AS mins
    FROM cohort c
    LEFT JOIN first_call fc ON fc.lead_id = c.lead_id
)
SELECT
    source,
    COUNT(*)    AS leads,
    COUNT(mins) AS leads_called,
    ROUND((percentile_cont(0.5) WITHIN GROUP (ORDER BY mins))::numeric, 2) AS p50_minutes,
    ROUND((percentile_cont(0.9) WITHIN GROUP (ORDER BY mins))::numeric, 2) AS p90_minutes,
    ROUND(100.0 * COUNT(*) FILTER (WHERE mins <= 60) / COUNT(*), 2)        AS pct_within_60
FROM per_lead
GROUP BY source
ORDER BY source
$$);
```

### L3.08 · Cold streaks

**Key idea:** a running count of the rows that *break* a run (Connected calls) labels the runs between them. Calculate it over **all** calls, then keep only the cold ones.

```sql
SELECT * FROM grader.check('L3.08', $$
WITH c26 AS (
    SELECT
        counsellor_id,
        call_id,
        call_start,
        outcome IS DISTINCT FROM 'Connected' AS is_cold,
        SUM(CASE WHEN outcome = 'Connected' THEN 1 ELSE 0 END) OVER (
            PARTITION BY counsellor_id
            ORDER BY call_start, call_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS grp
    FROM crm.calls
    WHERE call_start >= TIMESTAMP '2026-01-01'
      AND call_start <  TIMESTAMP '2027-01-01'
      AND counsellor_id IS NOT NULL
),
streaks AS (
    SELECT
        counsellor_id,
        grp,
        COUNT(*)        AS streak_len,
        MIN(call_start) AS streak_start,
        MAX(call_start) AS streak_end
    FROM c26
    WHERE is_cold
    GROUP BY counsellor_id, grp
),
best AS (
    SELECT
        counsellor_id, streak_len, streak_start, streak_end,
        ROW_NUMBER() OVER (
            PARTITION BY counsellor_id
            ORDER BY streak_len DESC, grp ASC
        ) AS rn
    FROM streaks
)
SELECT counsellor_id, streak_len, streak_start, streak_end
FROM best
WHERE rn = 1
ORDER BY streak_len DESC, counsellor_id ASC
LIMIT 5
$$);
```

---

## Level 4 · Semi-structured data

### L4.01 · Legacy app share

**Key idea:** the version lives in different JSON paths in 4.x and 5.x → read both and `COALESCE` them into one column. `->` walks into JSON, `->>` returns text.

```sql
SELECT * FROM grader.check('L4.01', $$
WITH ev AS (
    SELECT
        date_trunc('month', event_ts)::date AS month,
        COALESCE(
            payload -> 'device' ->> 'app_version',   -- app 5.x
            payload ->> 'app_ver'                    -- app 4.x (legacy)
        ) AS app_version
    FROM lms.learner_events
    WHERE event_ts >= TIMESTAMP '2025-01-01'
      AND event_ts <  TIMESTAMP '2026-01-01'
)
SELECT
    month,
    COUNT(*)                                         AS events,
    COUNT(*) FILTER (WHERE app_version LIKE '4.%')   AS legacy_events,
    ROUND(100.0 * COUNT(*) FILTER (WHERE app_version LIKE '4.%')
          / COUNT(*), 2)                             AS legacy_pct
FROM ev
GROUP BY month
ORDER BY month
$$);
```

### L4.02 · Latest version (semantic sort)

**Key idea:** never sort versions as text (`'5.4.4' > '5.10.0'` as text). `string_to_array(v, '.')::int[]` compares part by part numerically.

```sql
SELECT * FROM grader.check('L4.02', $$
WITH v AS (
    SELECT
        lower(trim(payload -> 'device' ->> 'os')) AS os,
        payload -> 'device' ->> 'app_version'     AS version,
        event_ts
    FROM lms.learner_events
    WHERE event_ts >= TIMESTAMP '2026-01-01'
      AND event_ts <  TIMESTAMP '2027-01-01'
      AND payload -> 'device' ->> 'app_version' LIKE '5.%'
),
per_version AS (
    SELECT
        os,
        version,
        MIN(event_ts)                         AS first_seen,
        string_to_array(version, '.')::int[]  AS version_parts
    FROM v
    GROUP BY os, version
),
ranked AS (
    SELECT
        os, version, first_seen,
        ROW_NUMBER() OVER (PARTITION BY os ORDER BY version_parts DESC) AS rn
    FROM per_version
)
SELECT os, version AS latest_version, first_seen
FROM ranked
WHERE rn = 1
ORDER BY os
$$);
```

### L4.03 · Hardest quiz per program

**Key idea:** `WHERE` filters rows, `HAVING` filters groups (≥ 30 submissions). Cast JSON text to `numeric` before maths; `NULLIF` on `max_score`.

```sql
SELECT * FROM grader.check('L4.03', $$
WITH q AS (
    SELECT
        p.program_code,
        ev.payload ->> 'quiz_id' AS quiz_id,
        (ev.payload ->> 'score')::numeric
          / NULLIF((ev.payload ->> 'max_score')::numeric, 0) * 100 AS score_pct
    FROM lms.learner_events ev
    JOIN sales.enrolments e ON e.enrolment_id = ev.enrolment_id
    JOIN ref.programs     p ON p.program_id   = e.program_id
    WHERE ev.event_type = 'quiz_submit'
      AND ev.event_ts >= TIMESTAMP '2026-01-01'
      AND ev.event_ts <  TIMESTAMP '2027-01-01'
      AND (ev.payload ->> 'attempt')::numeric = 1
),
per_quiz AS (
    SELECT
        program_code,
        quiz_id,
        COUNT(*)       AS submissions,
        AVG(score_pct) AS avg_pct
    FROM q
    GROUP BY program_code, quiz_id
    HAVING COUNT(*) >= 30
),
ranked AS (
    SELECT
        program_code, quiz_id, submissions, avg_pct,
        ROW_NUMBER() OVER (
            PARTITION BY program_code
            ORDER BY avg_pct ASC, quiz_id COLLATE "C" ASC
        ) AS rn
    FROM per_quiz
)
SELECT program_code, quiz_id, submissions, ROUND(avg_pct, 2) AS avg_score_pct
FROM ranked
WHERE rn = 1
ORDER BY program_code
$$);
```

### L4.04 · Build a JSON document

**Key idea:** build nested JSON from the inside out: `jsonb_build_object` per cohort → `jsonb_agg(... ORDER BY start_date)` per program → wrap in the outer object.

```sql
SELECT * FROM grader.check('L4.04', $$
WITH real_enrolments AS (
    SELECT e.cohort_id
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
),
cohort_stats AS (
    SELECT
        c.program_id,
        c.cohort_code,
        c.start_date,
        c.capacity,
        COUNT(re.cohort_id) AS enrolled
    FROM lms.cohorts c
    LEFT JOIN real_enrolments re ON re.cohort_id = c.cohort_id
    WHERE c.start_date BETWEEN DATE '2026-01-01' AND DATE '2026-06-30'
    GROUP BY c.cohort_id, c.program_id, c.cohort_code, c.start_date, c.capacity
)
SELECT
    p.program_code,
    jsonb_build_object(
        'program',        p.program_code,
        'total_enrolled', SUM(cs.enrolled),
        'cohorts', jsonb_agg(
            jsonb_build_object(
                'cohort',   cs.cohort_code,
                'start',    to_char(cs.start_date, 'YYYY-MM-DD'),
                'enrolled', cs.enrolled,
                'fill_pct', ROUND(100.0 * cs.enrolled / NULLIF(cs.capacity, 0), 1)
            )
            ORDER BY cs.start_date, cs.cohort_code
        )
    ) AS doc
FROM cohort_stats cs
JOIN ref.programs p ON p.program_id = cs.program_id
GROUP BY p.program_code
ORDER BY p.program_code
$$);
```

### L4.05 · Issue co-occurrence

**Key idea:** explode the array with `unnest` (one row per audit + issue, `DISTINCT`), self-join on the same audit for pairs, rank partners, and keep `rn = 1` in the `ON` clause so issues without partners stay.

```sql
SELECT * FROM grader.check('L4.05', $$
WITH total AS (
    SELECT COUNT(*) AS n FROM qa.call_audits
),
audit_issue AS (
    SELECT DISTINCT a.audit_id, i.issue
    FROM qa.call_audits a
    CROSS JOIN LATERAL unnest(a.issues) AS i(issue)
    WHERE i.issue IS NOT NULL
),
issue_counts AS (
    SELECT issue, COUNT(*) AS audits
    FROM audit_issue
    GROUP BY issue
),
pairs AS (
    SELECT x.issue, y.issue AS co_issue, COUNT(*) AS together
    FROM audit_issue x
    JOIN audit_issue y
      ON y.audit_id = x.audit_id
     AND y.issue   <> x.issue
    GROUP BY x.issue, y.issue
),
top_pair AS (
    SELECT
        issue, co_issue,
        ROW_NUMBER() OVER (
            PARTITION BY issue
            ORDER BY together DESC, co_issue COLLATE "C"
        ) AS rn
    FROM pairs
)
SELECT
    ic.issue,
    ic.audits,
    ROUND(100.0 * ic.audits / NULLIF(t.n, 0), 2) AS pct_of_audits,
    tp.co_issue AS top_co_issue
FROM issue_counts ic
CROSS JOIN total t
LEFT JOIN top_pair tp
       ON tp.issue = ic.issue
      AND tp.rn    = 1
ORDER BY ic.issue
$$);
```

### L4.06 · What detractors complain about

**Key idea:** whole-word, case-insensitive matching in Postgres is `~* '\m(word1|word2)\M'` (`\b` means *backspace* in Postgres). The themes table is data; join it to comments with a regex condition.

```sql
SELECT * FROM grader.check('L4.06', $$
WITH detractors AS (
    SELECT comment
    FROM cx.nps_responses
    WHERE score <= 6
      AND comment IS NOT NULL
),
themes(theme, pattern) AS (
    VALUES
        ('placement', '\m(placement|placed|job)\M'),
        ('fees',      '\m(fee|fees|expensive|price)\M'),
        ('refund',    '\mrefund\M'),
        ('mentor',    '\m(mentor|mentors)\M'),
        ('support',   '\m(support|respond)\M'),
        ('app',       '\m(app|crash|crashes)\M')
)
SELECT
    t.theme,
    COUNT(d.comment) AS comments,
    ROUND(100.0 * COUNT(d.comment)
          / NULLIF((SELECT COUNT(*) FROM detractors), 0), 2) AS pct
FROM themes t
LEFT JOIN detractors d
       ON d.comment ~* t.pattern
GROUP BY t.theme
ORDER BY t.theme
$$);
```

### L4.07 · Merging overlapping intervals

**Key idea:** a new merged period starts when a ticket opens after the **latest** close among all earlier tickets (running `MAX`, not `LAG`); running sum of the flags = period number.

```sql
SELECT * FROM grader.check('L4.07', $$
WITH t AS (
    SELECT enrolment_id, ticket_id, opened_at, resolved_at
    FROM cx.tickets
    WHERE opened_at >= TIMESTAMP '2025-01-01'
      AND opened_at <  TIMESTAMP '2026-01-01'
      AND resolved_at IS NOT NULL
      AND enrolment_id IS NOT NULL
),
flagged AS (
    SELECT
        *,
        CASE WHEN opened_at <= MAX(resolved_at) OVER (
                    PARTITION BY enrolment_id
                    ORDER BY opened_at, ticket_id
                    ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                  )
             THEN 0 ELSE 1 END AS is_new
    FROM t
),
grouped AS (
    SELECT
        *,
        SUM(is_new) OVER (
            PARTITION BY enrolment_id
            ORDER BY opened_at, ticket_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS grp
    FROM flagged
),
merged AS (
    SELECT enrolment_id, grp,
           MIN(opened_at)   AS period_start,
           MAX(resolved_at) AS period_end
    FROM grouped
    GROUP BY enrolment_id, grp
),
per_enrolment AS (
    SELECT enrolment_id,
           SUM(EXTRACT(EPOCH FROM (period_end - period_start))) / 3600 AS hours
    FROM merged
    GROUP BY enrolment_id
),
ticket_counts AS (
    SELECT enrolment_id, COUNT(*) AS tickets
    FROM t
    GROUP BY enrolment_id
)
SELECT
    tc.enrolment_id,
    tc.tickets,
    ROUND(pe.hours::numeric, 2) AS open_hours
FROM ticket_counts tc
JOIN per_enrolment pe ON pe.enrolment_id = tc.enrolment_id
ORDER BY pe.hours DESC, tc.enrolment_id ASC
LIMIT 10
$$);
```

---

## Level 5 · Advanced analytics

### L5.01 · Multi-touch attribution

**Key idea:** find each lead's first enrolment over all history, *then* apply the H1/not-Refunded conditions. Two `ROW_NUMBER`s (ascending and descending) give first and last touch; `COUNT(*) OVER` gives the linear share. Round only the final sums.

```sql
SELECT * FROM grader.check('L5.01', $$
WITH first_enrol AS (
    SELECT lead_id, enrolled_at, status, net_fee
    FROM (
        SELECT
            e.lead_id, e.enrolled_at, e.status, e.net_fee,
            ROW_NUMBER() OVER (
                PARTITION BY e.lead_id
                ORDER BY e.enrolled_at, e.enrolment_id
            ) AS rn
        FROM sales.enrolments e
    ) x
    WHERE rn = 1
),
revenue AS (
    SELECT fe.lead_id, fe.net_fee::numeric AS net_fee
    FROM first_enrol fe
    JOIN crm.leads l ON l.lead_id = fe.lead_id
    WHERE l.is_test IS NOT TRUE
      AND fe.status IS DISTINCT FROM 'Refunded'
      AND fe.enrolled_at >= DATE '2026-01-01'
      AND fe.enrolled_at <  DATE '2026-07-01'
),
touches AS (
    SELECT
        tp.channel,
        r.net_fee,
        ROW_NUMBER() OVER (PARTITION BY tp.lead_id
                           ORDER BY tp.touch_ts, tp.touch_id)            AS rn_first,
        ROW_NUMBER() OVER (PARTITION BY tp.lead_id
                           ORDER BY tp.touch_ts DESC, tp.touch_id DESC)  AS rn_last,
        COUNT(*)     OVER (PARTITION BY tp.lead_id)                      AS n_touches
    FROM mkt.touchpoints tp
    JOIN revenue r ON r.lead_id = tp.lead_id
)
SELECT
    channel,
    ROUND(COALESCE(SUM(net_fee) FILTER (WHERE rn_first = 1), 0), 2) AS first_touch,
    ROUND(COALESCE(SUM(net_fee) FILTER (WHERE rn_last  = 1), 0), 2) AS last_touch,
    ROUND(SUM(net_fee / n_touches), 2)                               AS linear
FROM touches
GROUP BY channel
ORDER BY channel
$$);
```

### L5.02 · CAC and ROAS by quarter

**Key idea:** avoid fan-out: aggregate spend and leads **separately** to quarter × source, then join both onto a full grid. Leads first (one row per lead), then roll up.

```sql
SELECT * FROM grader.check('L5.02', $$
WITH quarters AS (
    SELECT generate_series(DATE '2025-01-01', DATE '2025-10-01', INTERVAL '3 months')::date AS quarter
),
paid_sources(source) AS (
    VALUES ('Google Ads'), ('Meta Ads'), ('Affiliate')
),
grid AS (
    SELECT q.quarter, s.source
    FROM quarters q
    CROSS JOIN paid_sources s
),
spend_q AS (
    SELECT
        date_trunc('quarter', spend_date)::date AS quarter,
        source,
        SUM(spend) AS spend
    FROM mkt.ad_spend
    WHERE spend_date >= DATE '2025-01-01'
      AND spend_date <  DATE '2026-01-01'
    GROUP BY 1, 2
),
lead_value AS (
    SELECT
        l.lead_id,
        l.source,
        date_trunc('quarter', l.created_at)::date AS quarter,
        COUNT(e.enrolment_id)        AS enrolments,
        COALESCE(SUM(e.net_fee), 0)  AS bookings
    FROM crm.leads l
    LEFT JOIN sales.enrolments e
           ON e.lead_id = l.lead_id
          AND e.status IS DISTINCT FROM 'Refunded'
    WHERE l.is_test IS NOT TRUE
      AND l.source IN ('Google Ads', 'Meta Ads', 'Affiliate')
      AND l.created_at >= DATE '2025-01-01'
      AND l.created_at <  DATE '2026-01-01'
    GROUP BY l.lead_id, l.source, date_trunc('quarter', l.created_at)
),
lead_stats AS (
    SELECT
        quarter,
        source,
        COUNT(*)                                 AS leads,
        COUNT(*) FILTER (WHERE enrolments > 0)   AS enrolled_leads,
        SUM(bookings)                            AS bookings
    FROM lead_value
    GROUP BY quarter, source
)
SELECT
    g.quarter,
    g.source,
    COALESCE(sp.spend, 0)::numeric                                 AS spend,
    COALESCE(ls.leads, 0)                                          AS leads,
    COALESCE(ls.enrolled_leads, 0)                                 AS enrolled_leads,
    ROUND(COALESCE(sp.spend, 0) / NULLIF(ls.enrolled_leads, 0), 2) AS cac,
    ROUND(COALESCE(ls.bookings, 0) / NULLIF(sp.spend, 0), 2)       AS roas
FROM grid g
LEFT JOIN spend_q    sp ON sp.quarter = g.quarter AND sp.source = g.source
LEFT JOIN lead_stats ls ON ls.quarter = g.quarter AND ls.source = g.source
ORDER BY g.quarter, g.source
$$);
```

### L5.03 · Upsell paths

**Key idea:** consecutive pairs per person = `LAG` with `PARTITION BY` the person. Remove refunds *before* `LAG` so the steps on either side join up; `HAVING COUNT(*) >= 2`.

```sql
SELECT * FROM grader.check('L5.03', $$
WITH valid AS (
    SELECT e.lead_id, e.enrolment_id, e.enrolled_at, p.program_code
    FROM sales.enrolments e
    JOIN crm.leads    l ON l.lead_id    = e.lead_id
    JOIN ref.programs p ON p.program_id = e.program_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
),
paths AS (
    SELECT
        LAG(program_code) OVER w AS from_program,
        program_code             AS to_program,
        EXTRACT(EPOCH FROM (
            enrolled_at::timestamp - LAG(enrolled_at::timestamp) OVER w
        )) / 86400               AS days_between
    FROM valid
    WINDOW w AS (PARTITION BY lead_id ORDER BY enrolled_at, enrolment_id)
)
SELECT
    from_program,
    to_program,
    COUNT(*)                               AS occurrences,
    ROUND(AVG(days_between)::numeric, 1)   AS avg_days_between
FROM paths
WHERE from_program IS NOT NULL
GROUP BY from_program, to_program
HAVING COUNT(*) >= 2
ORDER BY occurrences DESC, from_program, to_program
$$);
```

### L5.04 · Does mis-selling hurt NPS?

**Key idea:** two metrics reach the counsellor through different paths (calls they made vs enrolments they sold); aggregate each to one row per counsellor with its own threshold, then join. `corr(y, x)` and `regr_slope(y, x)`: Y first.

```sql
SELECT * FROM grader.check('L5.04', $$
WITH audit_stats AS (
    SELECT
        c.counsellor_id,
        COUNT(*) AS audits,
        100.0 * COUNT(*) FILTER (WHERE a.mis_selling) / COUNT(*) AS mis_selling_pct
    FROM qa.call_audits a
    JOIN crm.calls c ON c.call_id = a.call_id
    WHERE c.counsellor_id IS NOT NULL
    GROUP BY c.counsellor_id
    HAVING COUNT(*) >= 40
),
nps_stats AS (
    SELECT
        e.counsellor_id,
        COUNT(*)     AS responses,
        AVG(n.score) AS avg_nps
    FROM cx.nps_responses n
    JOIN sales.enrolments e ON e.enrolment_id = n.enrolment_id
    JOIN crm.leads        l ON l.lead_id      = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.counsellor_id IS NOT NULL
    GROUP BY e.counsellor_id
    HAVING COUNT(*) >= 15
),
matched AS (
    SELECT a.counsellor_id, a.mis_selling_pct, n.avg_nps
    FROM audit_stats a
    JOIN nps_stats   n ON n.counsellor_id = a.counsellor_id
)
SELECT
    COUNT(*)                                                 AS counsellors,
    ROUND(corr(avg_nps, mis_selling_pct)::numeric, 4)        AS correlation,
    ROUND(regr_slope(avg_nps, mis_selling_pct)::numeric, 4)  AS slope
FROM matched
$$);
```

### L5.05 · Learner LTV curves

**Key idea:** payments as `+` rows and refunds as `−` rows (`UNION ALL`); calendar month offset = `(y*12+m) − (y0*12+m0)`; full cohort × offset grid so the running total carries forward; divide by the whole cohort.

```sql
SELECT * FROM grader.check('L5.05', $$
WITH firsts AS (
    SELECT e.lead_id, MIN(e.enrolled_at) AS first_at
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
    GROUP BY e.lead_id
),
learners AS (
    SELECT lead_id, date_trunc('month', first_at)::date AS cohort_month
    FROM firsts
    WHERE first_at >= DATE '2024-01-01'
      AND first_at <  DATE '2025-07-01'
),
cash_events AS (
    SELECT e.lead_id, p.paid_at AS ts, p.amount AS amt
    FROM fin.payments p
    JOIN sales.enrolments e ON e.enrolment_id = p.enrolment_id
    WHERE p.status = 'Success'
    UNION ALL
    SELECT e.lead_id, r.refunded_at AS ts, -r.amount AS amt
    FROM fin.refunds r
    JOIN sales.enrolments e ON e.enrolment_id = r.enrolment_id
),
monthly AS (
    SELECT
        lr.cohort_month,
        ( (EXTRACT(YEAR FROM ce.ts) * 12 + EXTRACT(MONTH FROM ce.ts))
        - (EXTRACT(YEAR FROM lr.cohort_month) * 12 + EXTRACT(MONTH FROM lr.cohort_month))
        )::int AS month_offset,
        SUM(ce.amt) AS net
    FROM learners lr
    JOIN cash_events ce ON ce.lead_id = lr.lead_id
    GROUP BY 1, 2
),
sizes AS (
    SELECT cohort_month, COUNT(*) AS learners
    FROM learners
    GROUP BY cohort_month
),
grid AS (
    SELECT s.cohort_month, s.learners, o.month_offset
    FROM sizes s
    CROSS JOIN generate_series(0, 12) AS o(month_offset)
)
SELECT
    g.cohort_month,
    g.month_offset,
    g.learners,
    ROUND(
        SUM(COALESCE(mo.net, 0)) OVER (
            PARTITION BY g.cohort_month
            ORDER BY g.month_offset
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) / g.learners
    , 2) AS cum_net_per_learner
FROM grid g
LEFT JOIN monthly mo
       ON mo.cohort_month = g.cohort_month
      AND mo.month_offset = g.month_offset
ORDER BY g.cohort_month, g.month_offset
$$);
```

### L5.06 · EMI ageing with FIFO allocation

**Key idea:** FIFO in one formula: `covered = LEAST(amount, GREATEST(0, total_paid − owed_before))`, where `owed_before` is a running sum over earlier installments (`... AND 1 PRECEDING`). Sum payments per enrolment before joining the schedule.

```sql
SELECT * FROM grader.check('L5.06', $$
WITH emi_enrolments AS (
    SELECT DISTINCT s.enrolment_id
    FROM fin.emi_schedule s
    JOIN sales.enrolments e ON e.enrolment_id = s.enrolment_id
    JOIN crm.leads        l ON l.lead_id      = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
),
paid AS (
    SELECT enrolment_id, SUM(amount) AS total_paid
    FROM fin.payments
    WHERE status = 'Success'
      AND is_down_payment = false
    GROUP BY enrolment_id
),
alloc AS (
    SELECT
        s.enrolment_id,
        s.installment_no,
        s.due_date,
        s.amount_due AS amount,
        COALESCE(SUM(s.amount_due) OVER (
            PARTITION BY s.enrolment_id
            ORDER BY s.installment_no
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ), 0)                      AS due_before,
        COALESCE(pd.total_paid, 0) AS total_paid
    FROM fin.emi_schedule s
    JOIN emi_enrolments ee ON ee.enrolment_id = s.enrolment_id
    LEFT JOIN paid      pd ON pd.enrolment_id = s.enrolment_id
),
remaining AS (
    SELECT
        amount - LEAST(amount, GREATEST(0, total_paid - due_before)) AS left_to_pay,
        DATE '2026-06-30' - due_date                                  AS days_past_due
    FROM alloc
    WHERE due_date <= DATE '2026-06-30'
),
bucketed AS (
    SELECT
        CASE WHEN days_past_due <= 30 THEN '0-30'
             WHEN days_past_due <= 60 THEN '31-60'
             WHEN days_past_due <= 90 THEN '61-90'
             ELSE '90+' END AS bucket,
        left_to_pay
    FROM remaining
    WHERE left_to_pay > 0
),
buckets(bucket, sort_order) AS (
    VALUES ('0-30', 1), ('31-60', 2), ('61-90', 3), ('90+', 4)
)
SELECT
    b.bucket,
    COUNT(x.left_to_pay)                       AS installments,
    ROUND(COALESCE(SUM(x.left_to_pay), 0), 2)  AS outstanding
FROM buckets b
LEFT JOIN bucketed x ON x.bucket = b.bucket
GROUP BY b.bucket, b.sort_order
ORDER BY b.sort_order
$$);
```

---

## Level 6 · Data engineering

### L6.01 · A date parser that never throws (build)

**Key idea:** anchored regex per format → extract parts → let `make_date` reject impossible dates → `EXCEPTION WHEN OTHERS THEN RETURN NULL` as a safety net.

```sql
CREATE SCHEMA IF NOT EXISTS util;

CREATE OR REPLACE FUNCTION util.try_date(p_input text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    s   text;
    m   text[];
    y   int;
    mo  int;
    d   int;
    months text[] := ARRAY['jan','feb','mar','apr','may','jun',
                           'jul','aug','sep','oct','nov','dec'];
BEGIN
    IF p_input IS NULL THEN
        RETURN NULL;
    END IF;

    s := btrim(p_input);

    -- 1. YYYY-MM-DD
    IF s ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
        m  := regexp_match(s, '^([0-9]{4})-([0-9]{2})-([0-9]{2})$');
        y  := m[1]::int;  mo := m[2]::int;  d := m[3]::int;

    -- 2. DD/MM/YYYY
    ELSIF s ~ '^[0-9]{2}/[0-9]{2}/[0-9]{4}$' THEN
        m  := regexp_match(s, '^([0-9]{2})/([0-9]{2})/([0-9]{4})$');
        d  := m[1]::int;  mo := m[2]::int;  y := m[3]::int;

    -- 3. DD-Mon-YYYY
    ELSIF s ~ '^[0-9]{2}-[A-Za-z]{3}-[0-9]{4}$' THEN
        m  := regexp_match(s, '^([0-9]{2})-([A-Za-z]{3})-([0-9]{4})$');
        d  := m[1]::int;
        mo := array_position(months, lower(m[2]));
        y  := m[3]::int;

    -- 4. YYYYMMDD
    ELSIF s ~ '^[0-9]{8}$' THEN
        y  := substr(s, 1, 4)::int;
        mo := substr(s, 5, 2)::int;
        d  := substr(s, 7, 2)::int;

    -- 5. YYYY-MM-DDTHH:MI:SSZ (date part as written)
    ELSIF s ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' THEN
        m  := regexp_match(s, '^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$');
        IF m[4]::int > 23 OR m[5]::int > 59 OR m[6]::int > 59 THEN
            RETURN NULL;
        END IF;
        y  := m[1]::int;  mo := m[2]::int;  d := m[3]::int;

    -- 6. Mon DD, YYYY
    ELSIF s ~ '^[A-Za-z]{3} [0-9]{2}, [0-9]{4}$' THEN
        m  := regexp_match(s, '^([A-Za-z]{3}) ([0-9]{2}), ([0-9]{4})$');
        mo := array_position(months, lower(m[1]));
        d  := m[2]::int;
        y  := m[3]::int;

    ELSE
        RETURN NULL;
    END IF;

    IF mo IS NULL THEN
        RETURN NULL;
    END IF;

    RETURN make_date(y, mo, d);

EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$fn$;

SELECT * FROM grader.verify('L6.01');
```

### L6.02 · A money parser for Indian formats (build)

**Key idea:** normalise → "no value" tokens → strip one currency marker and a trailing `/-` → strict regex that validates western **and** Indian comma grouping → multiply by the unit → round.

```sql
CREATE SCHEMA IF NOT EXISTS util;

CREATE OR REPLACE FUNCTION util.parse_inr(p_input text)
RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    s     text;
    m     text[];
    num   numeric;
    mult  numeric;
BEGIN
    IF p_input IS NULL THEN
        RETURN NULL;
    END IF;

    s := lower(btrim(p_input));

    IF s = '' OR s IN ('na', 'n/a', 'tbd', '-', 'null', 'nil') THEN
        RETURN NULL;
    END IF;

    s := regexp_replace(s, '^(₹|inr|rs\.?)\s*', '');
    s := btrim(regexp_replace(s, '/-$', ''));

    m := regexp_match(
        s,
        '^((?:[0-9]+'
        || '|[0-9]{1,3}(?:,[0-9]{3})+'
        || '|[0-9]{1,2}(?:,[0-9]{2})+,[0-9]{3}'
        || ')(?:\.[0-9]+)?) ?(lakhs|lakh|l|k)?$'
    );

    IF m IS NULL THEN
        RETURN NULL;
    END IF;

    num  := replace(m[1], ',', '')::numeric;
    mult := CASE m[2]
                WHEN 'k'     THEN 1000
                WHEN 'l'     THEN 100000
                WHEN 'lakh'  THEN 100000
                WHEN 'lakhs' THEN 100000
                ELSE 1
            END;

    RETURN round(num * mult, 2);

EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$fn$;

SELECT * FROM grader.verify('L6.02');
```

### L6.03 · Clean the partner lead files (build)

**Key idea:** one staged row per raw row; bad values become NULL. Lookups use scalar subqueries (`SELECT MIN(...)`) so they can never multiply rows; fuzzy matching cleans both sides the same way.

```sql
CREATE SCHEMA IF NOT EXISTS stg;
DROP TABLE IF EXISTS stg.lead_import;

CREATE TABLE stg.lead_import AS
WITH base AS (
    SELECT
        r.*,
        btrim(regexp_replace(r.name, '\s+', ' ', 'g'))                       AS name_clean,
        regexp_replace(COALESCE(r.phone, ''), '[^0-9]', '', 'g')              AS phone_digits,
        lower(regexp_replace(COALESCE(r.program, ''), '[^A-Za-z]', '', 'g'))  AS program_key
    FROM raw.lead_import r
)
SELECT
    b.source_file,
    b.row_in_file,

    NULLIF(initcap(btrim(
        regexp_replace(b.name_clean, '^(mrs|mr|ms|dr)(\.\s*|\s+)', '', 'i')
    )), '')                                                                   AS full_name,

    CASE WHEN lower(btrim(b.email)) ~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$'
         THEN lower(btrim(b.email)) END                                       AS email,

    CASE WHEN right(b.phone_digits, 10) ~ '^[6-9][0-9]{9}$'
         THEN right(b.phone_digits, 10) END                                   AS phone,

    (SELECT MIN(ca.city_id)
       FROM ref.city_aliases ca
      WHERE ca.alias = lower(btrim(b.city)))                                  AS city_id,

    util.try_date(b.signup_date)                                              AS signup_date,

    (SELECT MIN(p.program_id)
       FROM ref.programs p
      WHERE b.program_key <> ''
        AND b.program_key IN (
              lower(regexp_replace(p.program_code, '[^A-Za-z]', '', 'g')),
              lower(regexp_replace(p.program_name, '[^A-Za-z]', '', 'g'))
            ))                                                                AS program_id,

    util.parse_inr(b.fee_quoted)                                              AS fee_quoted
FROM base b;

SELECT * FROM grader.verify('L6.03');
```

### L6.04 · Deduplicate and match to the CRM (build)

**Key idea:** dedupe with `ROW_NUMBER() OVER (PARTITION BY business key ...) = 1` (`PARTITION BY` treats NULLs as equal). Pick one best match with `LEFT JOIN LATERAL (... ORDER BY ... LIMIT 1) ON true`, email first, phone as fallback.

```sql
DROP TABLE IF EXISTS stg.lead_import_matched;

CREATE TABLE stg.lead_import_matched AS
WITH ranked AS (
    SELECT
        s.source_file,
        s.row_in_file,
        s.email,
        s.phone,
        ROW_NUMBER() OVER (
            PARTITION BY s.email, s.phone, s.signup_date, s.program_id
            ORDER BY s.source_file COLLATE "C", s.row_in_file
        ) AS rn
    FROM stg.lead_import s
),
kept AS (
    SELECT * FROM ranked WHERE rn = 1
)
SELECT
    k.source_file,
    k.row_in_file,
    COALESCE(em.lead_id, ph.lead_id) AS lead_id,
    CASE WHEN em.lead_id IS NOT NULL THEN 'email'
         WHEN ph.lead_id IS NOT NULL THEN 'phone'
         ELSE 'none' END            AS match_type
FROM kept k
LEFT JOIN LATERAL (
    SELECT l.lead_id
    FROM crm.leads l
    WHERE k.email IS NOT NULL
      AND l.email = k.email
      AND l.is_test IS NOT TRUE
    ORDER BY l.created_at DESC NULLS LAST, l.lead_id DESC
    LIMIT 1
) em ON true
LEFT JOIN LATERAL (
    SELECT l.lead_id
    FROM crm.leads l
    WHERE em.lead_id IS NULL
      AND k.phone IS NOT NULL
      AND l.phone = k.phone
      AND l.is_test IS NOT TRUE
    ORDER BY l.created_at DESC NULLS LAST, l.lead_id DESC
    LIMIT 1
) ph ON true;

SELECT * FROM grader.verify('L6.04');
```

### L6.05 · Replay a CDC feed (build)

**Key idea:** current state = latest event per key by the true sequence (`lsn`, never arrival order); drop the key if that event is a delete. `jsonb_populate_record(NULL::table, json)` turns the after-image into a typed row.

```sql
CREATE SCHEMA IF NOT EXISTS core;
DROP TABLE IF EXISTS core.counsellor_current;

CREATE TABLE core.counsellor_current AS
WITH latest AS (
    SELECT DISTINCT ON (c.counsellor_id)
        c.counsellor_id,
        upper(btrim(c.op)) AS op,
        c.payload
    FROM raw.counsellor_cdc c
    ORDER BY c.counsellor_id, c.lsn DESC, c.load_seq DESC
)
SELECT r.*
FROM latest l
CROSS JOIN LATERAL jsonb_populate_record(NULL::crm.counsellors, l.payload) AS r
WHERE l.op <> 'D';

ALTER TABLE core.counsellor_current ADD PRIMARY KEY (counsellor_id);

-- Self-check: both should return 0 rows
SELECT * FROM crm.counsellors EXCEPT SELECT * FROM core.counsellor_current;
SELECT * FROM core.counsellor_current EXCEPT SELECT * FROM crm.counsellors;

SELECT * FROM grader.verify('L6.05');
```

### L6.06 · Slowly Changing Dimension, Type 2 (build)

**Key idea:** dedupe by `(key, lsn)`; a new version starts only when a tracked column changes (`ROW(...) IS DISTINCT FROM ROW(LAG(...))`, NULL-safe); `valid_to = LEAD(valid_from)`; Type 1 columns take the latest value.

```sql
CREATE SCHEMA IF NOT EXISTS core;
DROP TABLE IF EXISTS core.dim_counsellor;

CREATE TABLE core.dim_counsellor AS
WITH events AS (
    SELECT DISTINCT ON (c.counsellor_id, c.lsn)
        c.counsellor_id,
        c.lsn,
        c.commit_ts,
        upper(btrim(c.op)) AS op,
        c.payload
    FROM raw.counsellor_cdc c
    ORDER BY c.counsellor_id, c.lsn, c.load_seq
),
final_op AS (
    SELECT DISTINCT ON (counsellor_id) counsellor_id, op
    FROM events
    ORDER BY counsellor_id, lsn DESC
),
snapshots AS (
    SELECT
        e.counsellor_id, e.lsn, e.commit_ts,
        r.full_name, r.email,
        r.role_level, r.team, r.manager_id, r.city_id, r.exited_on
    FROM events e
    CROSS JOIN LATERAL jsonb_populate_record(NULL::crm.counsellors, e.payload) AS r
    WHERE e.op IN ('I', 'U')
),
flagged AS (
    SELECT
        s.*,
        (   LAG(lsn) OVER w IS NULL
         OR ROW(role_level, team, manager_id, city_id, exited_on)
            IS DISTINCT FROM
            ROW(LAG(role_level) OVER w, LAG(team) OVER w, LAG(manager_id) OVER w,
                LAG(city_id) OVER w,    LAG(exited_on) OVER w)
        ) AS starts_version
    FROM snapshots s
    WINDOW w AS (PARTITION BY counsellor_id ORDER BY lsn)
),
versions AS (
    SELECT
        counsellor_id,
        role_level, team, manager_id, city_id, exited_on,
        commit_ts AS valid_from,
        LEAD(commit_ts) OVER (PARTITION BY counsellor_id ORDER BY lsn) AS next_from
    FROM flagged
    WHERE starts_version
),
latest_type1 AS (
    SELECT DISTINCT ON (counsellor_id) counsellor_id, full_name, email
    FROM snapshots
    ORDER BY counsellor_id, lsn DESC
)
SELECT
    v.counsellor_id,
    t.full_name,
    t.email,
    v.role_level,
    v.team,
    v.manager_id,
    v.city_id,
    v.exited_on,
    v.valid_from,
    COALESCE(v.next_from, TIMESTAMP '9999-12-31') AS valid_to,
    (v.next_from IS NULL)                         AS is_current
FROM versions v
JOIN latest_type1 t ON t.counsellor_id = v.counsellor_id
JOIN final_op     f ON f.counsellor_id = v.counsellor_id
WHERE f.op <> 'D';

ALTER TABLE core.dim_counsellor
    ADD COLUMN counsellor_key bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY;

SELECT * FROM grader.verify('L6.06');
```

### L6.07 · Point-in-time attribution

**Key idea:** point-in-time join `valid_from <= enrolled_at < valid_to` gives exactly one version per sale. Combine the two sides with `UNION ALL` + `GROUP BY` (handles one-sided teams and NULL keys).

```sql
SELECT * FROM grader.check('L6.07', $$
WITH sales_2025 AS (
    SELECT e.counsellor_id, e.enrolled_at, e.net_fee
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
      AND e.enrolled_at >= DATE '2025-01-01'
      AND e.enrolled_at <  DATE '2026-01-01'
),
at_sale AS (
    SELECT d.team, SUM(s.net_fee) AS amt
    FROM sales_2025 s
    JOIN core.dim_counsellor d
      ON d.counsellor_id = s.counsellor_id
     AND s.enrolled_at >= d.valid_from
     AND s.enrolled_at <  d.valid_to
    GROUP BY d.team
),
current_team AS (
    SELECT c.team, SUM(s.net_fee) AS amt
    FROM sales_2025 s
    JOIN crm.counsellors c ON c.counsellor_id = s.counsellor_id
    GROUP BY c.team
),
stacked AS (
    SELECT team, amt AS at_sale_amt, 0::numeric AS current_amt FROM at_sale
    UNION ALL
    SELECT team, 0::numeric,          amt                  FROM current_team
)
SELECT
    team,
    SUM(at_sale_amt)::numeric AS bookings_at_sale,
    SUM(current_amt)::numeric AS bookings_current_team
FROM stacked
GROUP BY team
ORDER BY team
$$);
```

### L6.08 · Reconcile the payment gateway

**Key idea:** normalise both sides (paise → rupees; `text → timestamptz → AT TIME ZONE 'Asia/Kolkata'`), dedupe re-sent lines, sum per reference, `FULL OUTER JOIN`, classify with `CASE`.

```sql
SELECT * FROM grader.check('L6.08', $$
WITH gw AS (
    SELECT
        gateway_ref,
        SUM(amount_paise::numeric / 100)                            AS amt,
        MIN((txn_time::timestamptz) AT TIME ZONE 'Asia/Kolkata')    AS ts
    FROM (
        SELECT DISTINCT gateway_ref, status, txn_time, amount_paise
        FROM raw.gateway_settlements
    ) d
    WHERE status = 'captured'
    GROUP BY gateway_ref
),
crm AS (
    SELECT
        gateway_ref,
        SUM(amount)  AS amt,
        MIN(paid_at) AS ts
    FROM fin.payments
    WHERE status = 'Success'
      AND NULLIF(btrim(gateway_ref), '') IS NOT NULL
    GROUP BY gateway_ref
),
joined AS (
    SELECT
        CASE
            WHEN c.gateway_ref IS NOT NULL AND g.gateway_ref IS NOT NULL THEN
                CASE WHEN c.amt = g.amt THEN 'MATCHED' ELSE 'AMOUNT_MISMATCH' END
            WHEN c.gateway_ref IS NOT NULL THEN 'MISSING_IN_GATEWAY'
            ELSE 'MISSING_IN_CRM'
        END AS category,
        c.amt AS crm_amt,
        g.amt AS gw_amt,
        (c.gateway_ref IS NOT NULL AND g.gateway_ref IS NOT NULL
         AND c.ts IS DISTINCT FROM g.ts) AS time_diff
    FROM crm c
    FULL OUTER JOIN gw g ON g.gateway_ref = c.gateway_ref
)
SELECT
    category,
    COUNT(*)                            AS txns,
    COALESCE(SUM(crm_amt), 0)::numeric  AS crm_amount,
    COALESCE(SUM(gw_amt),  0)::numeric  AS gateway_amount,
    COUNT(*) FILTER (WHERE time_diff)   AS time_mismatches
FROM joined
GROUP BY category
ORDER BY category
$$);
```

### L6.09 · A proper date dimension (build)

**Key idea:** one row per day from `generate_series`; holidays grouped per date before joining; `'FMMonth'` (no padding); ISO week always paired with ISO year; Indian FY starts in April.

```sql
CREATE SCHEMA IF NOT EXISTS mart;
DROP TABLE IF EXISTS mart.dim_date;

CREATE TABLE mart.dim_date AS
WITH days AS (
    SELECT g.d::date AS the_date
    FROM generate_series(DATE '2024-01-01', DATE '2026-12-31', INTERVAL '1 day') AS g(d)
),
hol AS (
    SELECT holiday_date, MIN(holiday_name) AS holiday_name
    FROM ref.holidays
    GROUP BY holiday_date
),
base AS (
    SELECT
        dd.the_date,
        EXTRACT(YEAR   FROM dd.the_date)::int AS y,
        EXTRACT(MONTH  FROM dd.the_date)::int AS m,
        EXTRACT(ISODOW FROM dd.the_date)::int AS dow,
        (h.holiday_date IS NOT NULL)          AS is_hol,
        h.holiday_name,
        CASE WHEN EXTRACT(MONTH FROM dd.the_date) >= 4
             THEN EXTRACT(YEAR FROM dd.the_date)::int
             ELSE EXTRACT(YEAR FROM dd.the_date)::int - 1
        END                                   AS fy_start
    FROM days dd
    LEFT JOIN hol h ON h.holiday_date = dd.the_date
)
SELECT
    to_char(the_date, 'YYYYMMDD')::int        AS date_key,
    the_date,
    y                                         AS year,
    EXTRACT(QUARTER FROM the_date)::int       AS quarter,
    m                                         AS month,
    to_char(the_date, 'FMMonth')              AS month_name,
    EXTRACT(ISOYEAR FROM the_date)::int       AS iso_year,
    EXTRACT(WEEK    FROM the_date)::int       AS iso_week,
    dow                                       AS iso_dow,
    dow IN (6, 7)                             AS is_weekend,
    is_hol                                    AS is_holiday,
    holiday_name,
    (dow <= 6 AND NOT is_hol)                 AS is_support_day,
    'FY' || fy_start || '-' || lpad(((fy_start + 1) % 100)::text, 2, '0') AS fiscal_year,
    CASE WHEN m BETWEEN 4  AND 6  THEN 1
         WHEN m BETWEEN 7  AND 9  THEN 2
         WHEN m BETWEEN 10 AND 12 THEN 3
         ELSE 4 END                           AS fiscal_quarter
FROM base
ORDER BY the_date;

ALTER TABLE mart.dim_date ADD PRIMARY KEY (date_key);

SELECT * FROM grader.verify('L6.09');
```

### L6.10 · An idempotent incremental load (behaviour)

**Key idea:** recompute one day from source, delete that day's rows that no longer exist, upsert the rest (`ON CONFLICT ... DO UPDATE ... WHERE (...) IS DISTINCT FROM (...)`), all in one statement. No `COMMIT` inside the procedure.

```sql
CREATE SCHEMA IF NOT EXISTS mart;
CREATE SCHEMA IF NOT EXISTS etl;

DROP TABLE IF EXISTS mart.daily_program_kpis;

CREATE TABLE mart.daily_program_kpis (
    kpi_date     date          NOT NULL,
    program_id   smallint      NOT NULL,
    leads        int           NOT NULL DEFAULT 0,
    enrolments   int           NOT NULL DEFAULT 0,
    bookings     numeric(14,2) NOT NULL DEFAULT 0,
    collections  numeric(14,2) NOT NULL DEFAULT 0,
    loaded_at    timestamptz   NOT NULL DEFAULT now(),
    PRIMARY KEY (kpi_date, program_id)
);

CREATE OR REPLACE PROCEDURE etl.load_daily_kpis(p_day date)
LANGUAGE plpgsql
AS $proc$
BEGIN
    WITH src AS (
        SELECT l.program_id, 1 AS leads, 0 AS enrolments,
               0::numeric AS bookings, 0::numeric AS collections
        FROM crm.leads l
        WHERE l.is_test IS NOT TRUE
          AND l.program_id IS NOT NULL
          AND l.created_at >= p_day AND l.created_at < p_day + 1

        UNION ALL
        SELECT e.program_id, 0, 1,
               CASE WHEN e.status IS DISTINCT FROM 'Refunded'
                    THEN COALESCE(e.net_fee, 0) ELSE 0 END,
               0
        FROM sales.enrolments e
        JOIN crm.leads l ON l.lead_id = e.lead_id
        WHERE l.is_test IS NOT TRUE
          AND e.enrolled_at >= p_day AND e.enrolled_at < p_day + 1

        UNION ALL
        SELECT e.program_id, 0, 0, 0, p.amount
        FROM fin.payments p
        JOIN sales.enrolments e ON e.enrolment_id = p.enrolment_id
        JOIN crm.leads        l ON l.lead_id      = e.lead_id
        WHERE l.is_test IS NOT TRUE
          AND p.status = 'Success'
          AND p.paid_at >= p_day AND p.paid_at < p_day + 1
    ),
    fresh AS (
        SELECT
            program_id::smallint                    AS program_id,
            SUM(leads)::int                         AS leads,
            SUM(enrolments)::int                    AS enrolments,
            ROUND(COALESCE(SUM(bookings), 0), 2)    AS bookings,
            ROUND(COALESCE(SUM(collections), 0), 2) AS collections
        FROM src
        GROUP BY program_id
        HAVING SUM(leads) <> 0 OR SUM(enrolments) <> 0
            OR COALESCE(SUM(bookings), 0) <> 0 OR COALESCE(SUM(collections), 0) <> 0
    ),
    removed AS (
        DELETE FROM mart.daily_program_kpis k
        WHERE k.kpi_date = p_day
          AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.program_id = k.program_id)
    )
    INSERT INTO mart.daily_program_kpis
        (kpi_date, program_id, leads, enrolments, bookings, collections, loaded_at)
    SELECT p_day, program_id, leads, enrolments, bookings, collections, now()
    FROM fresh
    ON CONFLICT (kpi_date, program_id) DO UPDATE
    SET leads       = EXCLUDED.leads,
        enrolments  = EXCLUDED.enrolments,
        bookings    = EXCLUDED.bookings,
        collections = EXCLUDED.collections,
        loaded_at   = EXCLUDED.loaded_at
    WHERE (mart.daily_program_kpis.leads, mart.daily_program_kpis.enrolments,
           mart.daily_program_kpis.bookings, mart.daily_program_kpis.collections)
          IS DISTINCT FROM
          (EXCLUDED.leads, EXCLUDED.enrolments, EXCLUDED.bookings, EXCLUDED.collections);
END;
$proc$;

SELECT * FROM grader.verify('L6.10');
```

---

## Level 7 · Engine room

### L7.01 · Index design (behaviour)

**Key idea:** equality columns first, range column last; `INCLUDE` for an Index Only Scan (plus `VACUUM` for the visibility map); expression index for `lower(email)`; GIN `jsonb_path_ops` for `@>`.

```sql
-- Q1: a lead's call history
CREATE INDEX IF NOT EXISTS idx_calls_lead_start
    ON crm.calls (lead_id, call_start);

-- Q2: counsellor talk time (covering index → Index Only Scan)
CREATE INDEX IF NOT EXISTS idx_calls_counsellor_outcome_start
    ON crm.calls (counsellor_id, outcome, call_start)
    INCLUDE (duration_sec);

-- Q3: JSONB containment
CREATE INDEX IF NOT EXISTS idx_events_payload_gin
    ON lms.learner_events USING gin (payload jsonb_path_ops);

-- Q4: case-insensitive email lookup
CREATE INDEX IF NOT EXISTS idx_leads_lower_email
    ON crm.leads (lower(email));

-- Run each VACUUM on its own, with auto-commit on (VACUUM cannot run inside a transaction block)
VACUUM ANALYZE crm.calls;
VACUUM ANALYZE lms.learner_events;
VACUUM ANALYZE crm.leads;

SELECT * FROM grader.verify('L7.01');
```

### L7.02 · Partition the event stream (behaviour)

**Key idea:** range partitions created by a loop with `format('%I', '%L')` + `EXECUTE`; `FROM` included, `TO` excluded; the primary key must include the partition column; filter on the bare column for pruning.

```sql
DROP TABLE IF EXISTS lms.learner_events_p CASCADE;

CREATE TABLE lms.learner_events_p
    (LIKE lms.learner_events INCLUDING DEFAULTS)
    PARTITION BY RANGE (event_ts);

DO $$
DECLARE
    m date;
BEGIN
    FOR m IN
        SELECT generate_series(DATE '2024-02-01', DATE '2026-06-01', INTERVAL '1 month')::date
    LOOP
        EXECUTE format(
            'CREATE TABLE %I.%I PARTITION OF lms.learner_events_p
                 FOR VALUES FROM (%L) TO (%L)',
            'lms',
            'learner_events_p_' || to_char(m, 'YYYYMM'),
            m,
            (m + INTERVAL '1 month')::date
        );
    END LOOP;
END $$;

CREATE TABLE lms.learner_events_p_default
    PARTITION OF lms.learner_events_p DEFAULT;

INSERT INTO lms.learner_events_p
SELECT * FROM lms.learner_events;

ALTER TABLE lms.learner_events_p ADD PRIMARY KEY (event_id, event_ts);

ANALYZE lms.learner_events_p;

SELECT * FROM grader.verify('L7.02');
```

### L7.03 · A generic audit trigger (behaviour)

**Key idea:** `to_jsonb(OLD/NEW)` makes the function work for any table; diff the two rows with `jsonb_each` + `IS DISTINCT FROM`; write nothing when nothing changed. `AFTER` trigger, so the return value is ignored.

```sql
CREATE SCHEMA IF NOT EXISTS audit;

DROP TABLE IF EXISTS audit.row_changes;

CREATE TABLE audit.row_changes (
    change_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name  text        NOT NULL,
    op          text        NOT NULL,
    pk          jsonb,
    changes     jsonb,
    changed_by  text        DEFAULT current_user,
    changed_at  timestamptz DEFAULT now()
);

CREATE OR REPLACE FUNCTION audit.capture()
RETURNS trigger
LANGUAGE plpgsql
AS $fn$
DECLARE
    pk_col  text := TG_ARGV[0];
    tbl     text := TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME;
    old_j   jsonb := to_jsonb(OLD);
    new_j   jsonb;
    diff    jsonb;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        new_j := to_jsonb(NEW);

        SELECT jsonb_object_agg(o.key, jsonb_build_object('old', o.value, 'new', n.value))
        INTO diff
        FROM jsonb_each(old_j) AS o
        JOIN jsonb_each(new_j) AS n ON n.key = o.key
        WHERE o.value IS DISTINCT FROM n.value;

        IF diff IS NULL THEN
            RETURN NULL;
        END IF;

        INSERT INTO audit.row_changes (table_name, op, pk, changes)
        VALUES (tbl, TG_OP, jsonb_build_object(pk_col, old_j -> pk_col), diff);

    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO audit.row_changes (table_name, op, pk, changes)
        VALUES (tbl, TG_OP, jsonb_build_object(pk_col, old_j -> pk_col), old_j);
    END IF;

    RETURN NULL;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_audit_enrolments ON sales.enrolments;

CREATE TRIGGER trg_audit_enrolments
AFTER UPDATE OR DELETE ON sales.enrolments
FOR EACH ROW
EXECUTE FUNCTION audit.capture('enrolment_id');

SELECT * FROM grader.verify('L7.03');
```

### L7.04 · Double-booked counsellors (with a time limit)

**Key idea:** no n² self-join. Sweep: +1/−1 events, running `SUM` = calls open. New pairs at each start = `n_open − 1`; overlap time = `n(n−1)/2 × gap to next event`.

```sql
SELECT * FROM grader.check('L7.04', $$
WITH calls AS (
    SELECT
        counsellor_id,
        call_id,
        call_start                                      AS s,
        call_start + duration_sec * INTERVAL '1 second' AS e
    FROM crm.calls
    WHERE outcome = 'Connected'
      AND duration_sec > 0
      AND counsellor_id IS NOT NULL
),
events AS (
    SELECT counsellor_id, s AS ts,  1 AS delta, call_id FROM calls
    UNION ALL
    SELECT counsellor_id, e AS ts, -1 AS delta, call_id FROM calls
),
swept AS (
    SELECT
        counsellor_id,
        ts,
        delta,
        SUM(delta) OVER w AS n_open,
        LEAD(ts)   OVER w AS next_ts
    FROM events
    WINDOW w AS (
        PARTITION BY counsellor_id
        ORDER BY ts, delta, call_id
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    )
)
SELECT
    counsellor_id,
    SUM(n_open - 1) FILTER (WHERE delta = 1)                         AS overlapping_pairs,
    SUM( (n_open * (n_open - 1) / 2)
         * EXTRACT(EPOCH FROM (next_ts - ts)) )::numeric             AS overlap_seconds
FROM swept
GROUP BY counsellor_id
HAVING SUM(n_open - 1) FILTER (WHERE delta = 1) > 0
ORDER BY counsellor_id
$$);
```

### L7.05 · Row-level security for the sales app (behaviour)

**Key idea:** RLS = an automatic `WHERE` per role. Identity comes from `current_setting('app.counsellor_id', true)` and fails closed. The hierarchy is a recursive CTE with `UNION` (cycle-safe) inside a `STABLE` function.

```sql
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'counsellor_app') THEN
        CREATE ROLE counsellor_app NOLOGIN;
    END IF;
END $$;

GRANT USAGE  ON SCHEMA crm, sales TO counsellor_app;
GRANT SELECT ON crm.leads, crm.counsellors, sales.enrolments TO counsellor_app;

CREATE OR REPLACE FUNCTION crm.visible_counsellor_ids()
RETURNS SETOF int
LANGUAGE sql
STABLE
AS $fn$
    WITH RECURSIVE me AS (
        SELECT CASE
                   WHEN btrim(current_setting('app.counsellor_id', true)) ~ '^[0-9]+$'
                   THEN btrim(current_setting('app.counsellor_id', true))::int
               END AS id
    ),
    tree AS (
        SELECT id AS counsellor_id FROM me WHERE id IS NOT NULL
        UNION
        SELECT c.counsellor_id
        FROM crm.counsellors c
        JOIN tree t ON c.manager_id = t.counsellor_id
    )
    SELECT counsellor_id FROM tree;
$fn$;

GRANT EXECUTE ON FUNCTION crm.visible_counsellor_ids() TO counsellor_app;

ALTER TABLE crm.leads         ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.enrolments  ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS leads_by_hierarchy ON crm.leads;
CREATE POLICY leads_by_hierarchy ON crm.leads
    FOR SELECT
    TO counsellor_app
    USING (counsellor_id IN (SELECT crm.visible_counsellor_ids()));

DROP POLICY IF EXISTS enrolments_by_hierarchy ON sales.enrolments;
CREATE POLICY enrolments_by_hierarchy ON sales.enrolments
    FOR SELECT
    TO counsellor_app
    USING (counsellor_id IN (SELECT crm.visible_counsellor_ids()));

SELECT * FROM grader.verify('L7.05');
```

### L7.06 · A materialized view you can refresh without blocking readers (behaviour)

**Key idea:** `REFRESH ... CONCURRENTLY` needs a unique index on plain columns covering every row; build the view with `UNION ALL` + `GROUP BY` so `(counsellor_id, month)` is unique and never NULL.

```sql
CREATE SCHEMA IF NOT EXISTS mart;
DROP MATERIALIZED VIEW IF EXISTS mart.mv_counsellor_monthly;

CREATE MATERIALIZED VIEW mart.mv_counsellor_monthly AS
WITH src AS (
    SELECT
        l.counsellor_id,
        date_trunc('month', l.created_at)::date AS month,
        1 AS leads, 0 AS enrolments, 0::numeric AS bookings
    FROM crm.leads l
    WHERE l.is_test IS NOT TRUE
      AND l.counsellor_id IS NOT NULL

    UNION ALL

    SELECT
        e.counsellor_id,
        date_trunc('month', e.enrolled_at)::date,
        0, 1,
        CASE WHEN e.status IS DISTINCT FROM 'Refunded'
             THEN COALESCE(e.net_fee, 0) ELSE 0 END
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.counsellor_id IS NOT NULL
)
SELECT
    counsellor_id,
    month,
    SUM(leads)      AS leads,
    SUM(enrolments) AS enrolments,
    SUM(bookings)   AS bookings
FROM src
GROUP BY counsellor_id, month
WITH DATA;

CREATE UNIQUE INDEX mv_counsellor_monthly_uq
    ON mart.mv_counsellor_monthly (counsellor_id, month);

REFRESH MATERIALIZED VIEW CONCURRENTLY mart.mv_counsellor_monthly;

SELECT * FROM grader.verify('L7.06');
```

### L7.07 · A job queue with SKIP LOCKED (behaviour)

**Key idea:** claim jobs with `SELECT ... FOR UPDATE SKIP LOCKED` + `UPDATE ... RETURNING` in one statement; failures retry with exponential backoff (`2^attempts` minutes) until 5 attempts, then `failed`.

```sql
CREATE SCHEMA IF NOT EXISTS ops;
DROP TABLE IF EXISTS ops.jobs CASCADE;

CREATE TABLE ops.jobs (
    job_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payload    jsonb,
    status     text        DEFAULT 'queued'
               CHECK (status IN ('queued', 'running', 'done', 'failed')),
    priority   int         DEFAULT 0,
    run_after  timestamptz DEFAULT now(),
    attempts   int         DEFAULT 0,
    locked_by  text,
    locked_at  timestamptz
);

CREATE INDEX jobs_ready_idx ON ops.jobs (priority DESC, job_id)
    WHERE status = 'queued';

CREATE OR REPLACE FUNCTION ops.claim_jobs(p_worker text, p_limit int)
RETURNS SETOF ops.jobs
LANGUAGE sql
AS $fn$
    WITH picked AS (
        SELECT job_id
        FROM ops.jobs
        WHERE status = 'queued'
          AND run_after <= now()
        ORDER BY priority DESC, job_id
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    )
    UPDATE ops.jobs j
    SET status    = 'running',
        locked_by = p_worker,
        locked_at = now(),
        attempts  = j.attempts + 1
    FROM picked
    WHERE j.job_id = picked.job_id
    RETURNING j.*;
$fn$;

CREATE OR REPLACE FUNCTION ops.finish_job(p_job_id bigint, p_ok boolean)
RETURNS void
LANGUAGE sql
AS $fn$
    UPDATE ops.jobs
    SET status = CASE
                     WHEN COALESCE(p_ok, false) THEN 'done'
                     WHEN attempts >= 5          THEN 'failed'
                     ELSE 'queued'
                 END,
        run_after = CASE
                        WHEN NOT COALESCE(p_ok, false) AND attempts < 5
                        THEN now() + power(2, attempts) * INTERVAL '1 minute'
                        ELSE run_after
                    END,
        locked_by = NULL,
        locked_at = NULL
    WHERE job_id = p_job_id;
$fn$;

SELECT * FROM grader.verify('L7.07');
```

### L7.08 · Rewrite the slow report

**Key idea:** replace per-cell correlated subqueries with one `GROUP BY` per source joined onto the grid; "a connected call exists before X" ⇔ "the earliest connected call is before X" (`MIN`); plain date ranges instead of `to_char` on the column.

```sql
SELECT * FROM grader.check('L7.08', $$
WITH months AS (
    SELECT m::date AS month
    FROM generate_series(date '2026-01-01', date '2026-06-01', interval '1 month') AS m
),
grid AS (
    SELECT k.counsellor_id, mo.month
    FROM crm.counsellors k
    CROSS JOIN months mo
    WHERE k.role_level IN ('Associate', 'Senior')
),
first_connect AS (
    SELECT lead_id, MIN(call_start) AS first_connected_at
    FROM crm.calls
    WHERE outcome = 'Connected'
    GROUP BY lead_id
),
lead_stats AS (
    SELECT
        l.counsellor_id,
        date_trunc('month', l.created_at)::date AS month,
        COUNT(*) AS leads,
        COUNT(*) FILTER (
            WHERE fc.first_connected_at <= l.created_at + interval '24 hours'
        ) AS connected_within_24h
    FROM crm.leads l
    LEFT JOIN first_connect fc ON fc.lead_id = l.lead_id
    WHERE NOT l.is_test
      AND l.created_at >= date '2026-01-01'
      AND l.created_at <  date '2026-07-01'
    GROUP BY 1, 2
),
talk AS (
    SELECT
        counsellor_id,
        date_trunc('month', call_start)::date AS month,
        round(avg(duration_sec) / 60.0, 2)    AS avg_talk_minutes
    FROM crm.calls
    WHERE outcome = 'Connected'
      AND call_start >= date '2026-01-01'
      AND call_start <  date '2026-07-01'
    GROUP BY 1, 2
)
SELECT
    g.counsellor_id,
    g.month,
    COALESCE(ls.leads, 0)                AS leads,
    COALESCE(ls.connected_within_24h, 0) AS connected_within_24h,
    t.avg_talk_minutes
FROM grid g
LEFT JOIN lead_stats ls ON ls.counsellor_id = g.counsellor_id AND ls.month = g.month
LEFT JOIN talk       t  ON t.counsellor_id  = g.counsellor_id AND t.month  = g.month
ORDER BY g.counsellor_id, g.month
$$);
```

---

## Level 8 · Boss fights

### L8.01 · Who is who? (identity resolution)

**Key idea:** connected components. Typed keys (`e:` / `p:`) → links between leads sharing a key → recursive walk spreading lead ids (`UNION` stops loops) → person id = smallest id that reaches you.

```sql
SELECT * FROM grader.check('L8.01', $$
WITH RECURSIVE
nodes AS (
    SELECT
        lead_id,
        NULLIF(lower(btrim(email)), '') AS email_key,
        NULLIF(btrim(phone), '')        AS phone_key
    FROM crm.leads
    WHERE is_test IS NOT TRUE
),
keys AS (
    SELECT lead_id, 'e:' || email_key AS k FROM nodes WHERE email_key IS NOT NULL
    UNION
    SELECT lead_id, 'p:' || phone_key AS k FROM nodes WHERE phone_key IS NOT NULL
),
links AS (
    SELECT DISTINCT a.lead_id AS a, b.lead_id AS b
    FROM keys a
    JOIN keys b ON b.k = a.k AND b.lead_id <> a.lead_id
),
walk(lead_id, root) AS (
    SELECT lead_id, lead_id FROM nodes
    UNION
    SELECT l.b, w.root
    FROM walk w
    JOIN links l ON l.a = w.lead_id
),
person_of AS (
    SELECT lead_id, MIN(root) AS person_id
    FROM walk
    GROUP BY lead_id
),
sizes AS (
    SELECT person_id, COUNT(*) AS n
    FROM person_of
    GROUP BY person_id
)
SELECT
    COUNT(*)                      AS persons,
    COUNT(*) FILTER (WHERE n > 1) AS multi_lead_persons,
    MAX(n)                        AS max_leads_per_person
FROM sizes
$$);
```

### L8.02 · Referral empires

**Key idea:** recursive tree walk carrying `root`, `depth` and a `path` array; `<> ALL (path)` is the cycle protection; the test filter sits *inside* the recursion so a test lead ends its branch.

```sql
SELECT * FROM grader.check('L8.02', $$
WITH RECURSIVE
learners AS (
    SELECT l.lead_id
    FROM crm.leads l
    WHERE l.is_test IS NOT TRUE
      AND EXISTS (
          SELECT 1 FROM sales.enrolments e
          WHERE e.lead_id = l.lead_id
            AND e.status IS DISTINCT FROM 'Refunded'
      )
),
tree AS (
    SELECT
        lr.lead_id                    AS root_id,
        c.lead_id,
        1                             AS depth,
        ARRAY[lr.lead_id, c.lead_id]  AS path
    FROM learners lr
    JOIN crm.leads c ON c.referred_by = lr.lead_id
    WHERE c.is_test IS NOT TRUE
      AND c.lead_id <> lr.lead_id

    UNION ALL

    SELECT
        t.root_id,
        c.lead_id,
        t.depth + 1,
        t.path || c.lead_id
    FROM tree t
    JOIN crm.leads c ON c.referred_by = t.lead_id
    WHERE c.is_test IS NOT TRUE
      AND c.lead_id <> ALL (t.path)
),
descendants AS (
    SELECT root_id, lead_id, MAX(depth) AS depth
    FROM tree
    GROUP BY root_id, lead_id
),
lead_bookings AS (
    SELECT lead_id, SUM(net_fee) AS bookings
    FROM sales.enrolments
    WHERE status IS DISTINCT FROM 'Refunded'
    GROUP BY lead_id
),
per_root AS (
    SELECT
        d.root_id                     AS lead_id,
        COUNT(*)                      AS descendants,
        MAX(d.depth)                  AS max_depth,
        COALESCE(SUM(b.bookings), 0)  AS downstream_bookings
    FROM descendants d
    LEFT JOIN lead_bookings b ON b.lead_id = d.lead_id
    GROUP BY d.root_id
)
SELECT lead_id, descendants, max_depth, downstream_bookings::numeric AS downstream_bookings
FROM per_root
ORDER BY downstream_bookings DESC, lead_id ASC
LIMIT 10
$$);
```

### L8.03 · The data-quality gauntlet

**Key idea:** a fixed `VALUES` list of eight checks, each a counting subquery, so every check always appears (0 = healthy). `EXISTS` / `NOT EXISTS` for duplicates and missing reversals; money summed per enrolment before comparing.

```sql
SELECT * FROM grader.check('L8.03', $$
WITH dup AS (
    SELECT p.payment_id, p.enrolment_id, p.amount, p.paid_at
    FROM fin.payments p
    WHERE p.status = 'Success'
      AND p.method IN ('UPI', 'Card')
      AND EXISTS (
          SELECT 1
          FROM fin.payments q
          WHERE q.enrolment_id = p.enrolment_id
            AND q.amount       = p.amount
            AND q.status       = 'Success'
            AND q.paid_at <  p.paid_at
            AND q.paid_at >= p.paid_at - INTERVAL '5 minutes'
      )
),
paid_sum AS (
    SELECT enrolment_id, SUM(amount) AS paid
    FROM fin.payments
    WHERE status = 'Success'
    GROUP BY enrolment_id
),
refund_sum AS (
    SELECT enrolment_id, SUM(amount) AS refunded
    FROM fin.refunds
    GROUP BY enrolment_id
),
latest_stage AS (
    SELECT DISTINCT ON (ev.lead_id) ev.lead_id, ev.stage
    FROM crm.lead_stage_events ev
    ORDER BY ev.lead_id, ev.changed_at DESC, ev.event_id DESC
)
SELECT check_name, failing_rows
FROM (VALUES
    (1, 'calls_after_exit', (
        SELECT COUNT(*)
        FROM crm.calls c
        JOIN crm.counsellors k ON k.counsellor_id = c.counsellor_id
        WHERE c.call_start::date > k.exited_on
    )),
    (2, 'price_mismatch', (
        SELECT COUNT(*)
        FROM sales.enrolments e
        LEFT JOIN ref.program_prices pp
               ON pp.program_id = e.program_id
              AND pp.valid_during @> e.enrolled_at::date
        WHERE pp.program_id IS NULL
           OR e.list_price IS DISTINCT FROM pp.list_price
    )),
    (3, 'over_capacity_cohorts', (
        SELECT COUNT(*)
        FROM (
            SELECT c.cohort_id
            FROM lms.cohorts c
            JOIN sales.enrolments e ON e.cohort_id = c.cohort_id
            WHERE e.status IS DISTINCT FROM 'Refunded'
            GROUP BY c.cohort_id, c.capacity
            HAVING COUNT(*) > c.capacity
        ) x
    )),
    (4, 'duplicate_charges', (
        SELECT COUNT(*) FROM dup
    )),
    (5, 'unreversed_duplicates', (
        SELECT COUNT(*)
        FROM dup d
        WHERE NOT EXISTS (
            SELECT 1
            FROM fin.refunds r
            WHERE r.enrolment_id = d.enrolment_id
              AND r.amount       = d.amount
              AND r.reason       = 'Duplicate charge'
              AND r.refunded_at >= d.paid_at
              AND r.refunded_at <= d.paid_at + INTERVAL '8 days'
        )
    )),
    (6, 'overcollected_enrolments', (
        SELECT COUNT(*)
        FROM sales.enrolments e
        LEFT JOIN paid_sum   ps ON ps.enrolment_id = e.enrolment_id
        LEFT JOIN refund_sum rs ON rs.enrolment_id = e.enrolment_id
        WHERE e.status IS DISTINCT FROM 'Refunded'
          AND COALESCE(ps.paid, 0) - COALESCE(rs.refunded, 0) > e.net_fee + 1
    )),
    (7, 'unanswered_tickets', (
        SELECT COUNT(*)
        FROM cx.tickets
        WHERE opened_at < TIMESTAMP '2026-06-23'
          AND first_response_at IS NULL
    )),
    (8, 'stale_open_leads', (
        SELECT COUNT(*)
        FROM crm.leads l
        JOIN latest_stage s ON s.lead_id = l.lead_id
        WHERE l.is_test IS NOT TRUE
          AND l.created_at < DATE '2026-04-01'
          AND s.stage NOT IN ('Enrolled', 'Lost')
    ))
) AS v(ord, check_name, failing_rows)
ORDER BY ord
$$);
```

### L8.04 · Revenue recognition and deferred revenue

**Key idea:** spread each fee by overlap days per month (no row per day); drop remainder = fee − already recognised; running totals start from the first month of history; round only at the end.

```sql
SELECT * FROM grader.check('L8.04', $$
WITH pop AS (
    SELECT
        e.enrolment_id,
        COALESCE(e.net_fee, 0)::numeric                     AS fee,
        e.enrolled_at,
        c.start_date,
        c.end_date,
        NULLIF(c.end_date - c.start_date + 1, 0)            AS total_days,
        CASE WHEN e.status = 'Dropped'
             THEN e.status_changed_at::date END             AS drop_date
    FROM sales.enrolments e
    JOIN crm.leads   l ON l.lead_id   = e.lead_id
    JOIN lms.cohorts c ON c.cohort_id = e.cohort_id
    WHERE l.is_test IS NOT TRUE
      AND e.status IS DISTINCT FROM 'Refunded'
),
seg AS (
    SELECT
        p.*,
        CASE WHEN p.drop_date IS NULL THEN p.end_date
             ELSE LEAST(p.end_date, p.drop_date) END        AS seg_end
    FROM pop p
),
seg2 AS (
    SELECT s.*, GREATEST(0, s.seg_end - s.start_date + 1)   AS seg_days
    FROM seg s
),
daily_part AS (
    SELECT
        m.mon::date AS month,
        s.fee
          * ( LEAST(s.seg_end, (m.mon + INTERVAL '1 month - 1 day')::date)
              - GREATEST(s.start_date, m.mon::date) + 1 )
          / s.total_days                                    AS amt
    FROM seg2 s
    CROSS JOIN LATERAL generate_series(
        date_trunc('month', s.start_date::timestamp),
        date_trunc('month', s.seg_end::timestamp),
        INTERVAL '1 month'
    ) AS m(mon)
    WHERE s.seg_days > 0
),
lump_part AS (
    SELECT
        date_trunc('month', s.drop_date::timestamp)::date   AS month,
        s.fee - s.fee * s.seg_days / s.total_days           AS amt
    FROM seg2 s
    WHERE s.drop_date IS NOT NULL
),
recognised_m AS (
    SELECT month, SUM(amt) AS recognised
    FROM (SELECT month, amt FROM daily_part
          UNION ALL
          SELECT month, amt FROM lump_part) x
    GROUP BY month
),
bookings_m AS (
    SELECT date_trunc('month', enrolled_at)::date AS month, SUM(fee) AS booked
    FROM pop
    GROUP BY 1
),
months AS (
    SELECT g::date AS month
    FROM generate_series(
        LEAST((SELECT MIN(month) FROM recognised_m),
              (SELECT MIN(month) FROM bookings_m))::timestamp,
        TIMESTAMP '2026-06-01',
        INTERVAL '1 month'
    ) AS g
),
running AS (
    SELECT
        mo.month,
        COALESCE(r.recognised, 0) AS recognised,
        SUM(COALESCE(b.booked, 0))     OVER w
      - SUM(COALESCE(r.recognised, 0)) OVER w AS deferred
    FROM months mo
    LEFT JOIN recognised_m r ON r.month = mo.month
    LEFT JOIN bookings_m   b ON b.month = mo.month
    WINDOW w AS (ORDER BY mo.month ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
)
SELECT
    month,
    ROUND(recognised, 2) AS recognised,
    ROUND(deferred,   2) AS deferred_balance
FROM running
WHERE month >= DATE '2025-01-01'
ORDER BY month
$$);
```

### L8.05 · The counsellor scorecard

**Key idea:** one CTE per metric (own population, date and credit path), inner-joined so undefined metrics drop the counsellor; `percent_rank()` puts every metric on a 0–1 scale (`DESC` for lower-is-better); sort on the unrounded score via the table alias.

```sql
SELECT * FROM grader.check('L8.05', $$
WITH eligible AS (
    SELECT counsellor_id
    FROM crm.counsellors
    WHERE role_level IN ('Associate', 'Senior')
      AND exited_on IS NULL
      AND hired_on < DATE '2026-01-01'
),
enrolled_leads AS (
    SELECT DISTINCT lead_id
    FROM crm.lead_stage_events
    WHERE stage = 'Enrolled'
),
conv AS (
    SELECT
        l.counsellor_id,
        100.0 * COUNT(el.lead_id) / COUNT(*) AS conversion_pct
    FROM crm.leads l
    LEFT JOIN enrolled_leads el ON el.lead_id = l.lead_id
    WHERE l.is_test IS NOT TRUE
      AND l.created_at >= DATE '2026-01-01'
      AND l.created_at <  DATE '2026-07-01'
    GROUP BY l.counsellor_id
),
aud AS (
    SELECT
        c.counsellor_id,
        AVG(a.score)                                              AS avg_audit_score,
        100.0 * COUNT(*) FILTER (WHERE a.mis_selling) / COUNT(*)  AS mis_selling_pct
    FROM qa.call_audits a
    JOIN crm.calls c ON c.call_id = a.call_id
    WHERE c.call_start >= TIMESTAMP '2026-01-01'
      AND c.call_start <  TIMESTAMP '2026-07-01'
    GROUP BY c.counsellor_id
),
nps AS (
    SELECT
        e.counsellor_id,
        AVG(n.score) AS avg_nps
    FROM cx.nps_responses n
    JOIN sales.enrolments e ON e.enrolment_id = n.enrolment_id
    JOIN crm.leads        l ON l.lead_id      = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND n.responded_at >= DATE '2026-01-01'
      AND n.responded_at <  DATE '2026-07-01'
    GROUP BY e.counsellor_id
),
loss AS (
    SELECT
        e.counsellor_id,
        100.0 * COUNT(*) FILTER (WHERE e.status IN ('Refunded', 'Dropped')) / COUNT(*) AS loss_pct
    FROM sales.enrolments e
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test IS NOT TRUE
      AND e.enrolled_at >= DATE '2026-01-01'
      AND e.enrolled_at <  DATE '2026-07-01'
    GROUP BY e.counsellor_id
),
metrics AS (
    SELECT
        el.counsellor_id,
        cv.conversion_pct, au.avg_audit_score, au.mis_selling_pct,
        np.avg_nps, ls.loss_pct
    FROM eligible el
    JOIN conv cv ON cv.counsellor_id = el.counsellor_id
    JOIN aud  au ON au.counsellor_id = el.counsellor_id
    JOIN nps  np ON np.counsellor_id = el.counsellor_id
    JOIN loss ls ON ls.counsellor_id = el.counsellor_id
    WHERE au.avg_audit_score IS NOT NULL
      AND np.avg_nps         IS NOT NULL
),
ranked AS (
    SELECT
        m.*,
        percent_rank() OVER (ORDER BY conversion_pct  ASC)  AS pr_conv,
        percent_rank() OVER (ORDER BY avg_audit_score ASC)  AS pr_audit,
        percent_rank() OVER (ORDER BY mis_selling_pct DESC) AS pr_mis,
        percent_rank() OVER (ORDER BY avg_nps         ASC)  AS pr_nps,
        percent_rank() OVER (ORDER BY loss_pct        DESC) AS pr_loss
    FROM metrics m
),
scored AS (
    SELECT
        r.*,
        0.35 * pr_conv + 0.20 * pr_audit + 0.20 * pr_mis
      + 0.15 * pr_nps  + 0.10 * pr_loss AS raw_score
    FROM ranked r
)
SELECT
    s.counsellor_id,
    ROUND(s.conversion_pct::numeric,  2) AS conversion_pct,
    ROUND(s.avg_audit_score::numeric, 2) AS avg_audit_score,
    ROUND(s.mis_selling_pct::numeric, 2) AS mis_selling_pct,
    ROUND(s.avg_nps::numeric,         2) AS avg_nps,
    ROUND(s.loss_pct::numeric,        2) AS loss_pct,
    ROUND(s.raw_score::numeric,       4) AS score
FROM scored s
ORDER BY s.raw_score DESC, s.counsellor_id ASC
LIMIT 10
$$);
```
