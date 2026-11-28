# LEARNOVA — The God-Level SQL Project

**63 challenges · 9 levels (0–8) · 1,520 points · PostgreSQL 15+ · self-grading**

You have just joined the data team at **Learnova**, a (fictional) Indian edtech company. Marketing buys leads, counsellors call them,
some enrol into cohort-based programs and pay in full, in EMIs or with a loan, then learn on the LMS, raise support tickets and answer
NPS surveys. Next to the clean operational tables sits a `raw` landing zone with files exactly as they arrived from partners,
the payment gateway and an HR change feed: wrong formats, duplicates, time zones and all.

The dataset is about 1.5 million rows and is generated deterministically, so every install is identical and every answer can be graded by hash.
The same landing-zone data also ships as real files in `data/` (CSV, a manifest with control totals, JSON Lines), so Level 0 starts where a
real pipeline starts: with files on disk.

---

## How to play

```bash
createdb learnova
psql -d learnova -f 00_install.sql        # 1–3 minutes; run it from the project folder
```

Upgrading from v1? Run `psql -d learnova -f 00_upgrade.sql` from the project folder instead: it updates the grader and **keeps your progress**.

Then, in any SQL client connected to `learnova` (psql, DBeaver, pgAdmin, DataGrip...):

```sql
SELECT * FROM grader.board;                                  -- all challenges and your status
SELECT * FROM grader.check('L1.01', $$ SELECT ... $$);       -- submit a QUERY challenge
SELECT * FROM grader.verify('L6.01');                        -- check a BUILD / BEHAVIOUR challenge
SELECT * FROM grader.why;                                    -- exactly what was wrong with your last attempt
SELECT grader.hint('L1.01', 1);                              -- a hint, if you are stuck
SELECT * FROM grader.scoreboard;                             -- points per level and your rank
```

* **query** challenges: write one SELECT and submit it with `grader.check`. Wrap it in `$$ ... $$` (use `$q$ ... $q$` if your query contains `$$`).
* **build** challenges: create the tables / functions described, then `grader.verify` runs a verification query against them
  (if it fails, the feedback shows you exactly what it ran).
* **behaviour** challenges: build the objects; `grader.verify` exercises them (updates, deletes, role switches...) inside a transaction it
  rolls back, and reports each check by name.

### How answers are compared
* Row **order** does not matter. Column **names** do not matter. Column **order** and **values** do.
* Numbers compare by value: `61.9`, `61.90` and `61.900` are the same. But `61.93` and `61.926` are not, so round exactly as asked.
* Percentages are 0–100, rounded with `round(x, 2)` unless the challenge says otherwise. Integer division is the most common reason for a FAIL: cast first.
* The grader runs your SQL with `TimeZone = 'UTC'`. Never rely on the session time zone.
* Every attempt is logged in `grader.attempts`, so you can see your history. Re-installing or upgrading keeps it; `SELECT grader.reset_progress();` wipes it.

### When you FAIL: `grader.why`
`grader.check` gives a one-line summary. `SELECT * FROM grader.why;` then explains your last attempt line by line, without ever revealing an expected value:
* **Rows are matched on their leading key columns** (e.g. `month`, or `program_code`), so it can tell you which of *your* keys shouldn't be there,
  how many expected rows are missing, which keys appear twice (a join multiplying rows), and, for rows with the right key, **which columns are wrong**:
  `month=2025-03-01 → paid_pct`.
* When the rows have no natural key (or there is a single row), each column is compared as a whole: `Column 3 (referrers): 1 of your values are not expected`.
* For build challenges it also shows the verification query the grader ran; for behaviour challenges, every check with PASS/FAIL.

### Timed challenges
L7.04 and L7.08 are timed **relative to your own machine**: your query must be a set number of times faster than the naive version.
The first time you submit a correct answer, the grader runs the naive version once and remembers how long it took (about a minute for L7.04, a few seconds for L7.08).
`SELECT * FROM grader.calibrate();` re-measures both and shows your limits. If you are too slow, the grader runs your query a second time
(in case the first run had a cold cache) and keeps the faster time.

### Ranks
| Share of points | Rank |
|---|---|
| < 20% | Apprentice |
| 20% | Analyst |
| 40% | Senior Analyst |
| 60% | Data Engineer |
| 80% | Query Architect |
| 95% | SQL Deity |

---

## House rules (apply everywhere unless a challenge says otherwise)

1. **"Today" is 2026-06-30 23:59:59.** The data stops there. Never use `now()` or `current_date` in an answer.
2. **Exclude test leads.** `crm.leads.is_test = true` are internal QA sign-ups. Exclude them, and everything hanging off them
   (their enrolments, payments, NPS...), from every business metric.
3. **Bookings** = sum of `sales.enrolments.net_fee`, excluding `Refunded` enrolments unless told otherwise.
   **Collections** = sum of `fin.payments.amount` where `status = 'Success'`. **Net collections** = collections − `fin.refunds.amount`.
4. **Months** are reported as a `date` for the first day of the month: `date_trunc('month', ts)::date`. Quarters likewise.
5. **Front-line counsellors** are `role_level` `Associate` or `Senior`.
6. All timestamps are India local time (`timestamp without time zone`), except the raw gateway file, which carries explicit offsets.
7. When a challenge asks for "top N", it always specifies a tie-breaker. When it says `COLLATE "C"`, use it: it makes text ordering identical on every machine.
8. Don't modify the provided tables' data. Adding indexes, constraints, triggers and policies is fine (some challenges require it).
   If you break something, `00_install.sql` rebuilds everything. Your progress is kept.

---

## The data

| Schema.table | Grain | Things worth knowing |
|---|---|---|
| `ref.programs` | program (13) | `vertical` DA / TE / BU. DevOps (DVO) was retired mid-2025; Generative AI (GAI) launched in 2025. |
| `ref.program_prices` | program × price period | `valid_during` is a half-open `daterange`, protected by an `EXCLUDE` constraint. Prices rose on 1 Jan 2025 and 1 Jan 2026. |
| `ref.cities`, `ref.city_aliases` | city / spelling | Aliases are lower-case. Not every spelling in the raw files is known. |
| `ref.holidays` | date | Company holidays. Support works Mon–Sat 09:00–18:00 except these. |
| `crm.counsellors` | counsellor, **current state** | Self-referencing `manager_id`: Head → Managers → Team Leads → Seniors/Associates. History is only in `raw.counsellor_cdc`. |
| `crm.leads` | sign-up | The same person may sign up more than once. `referred_by` builds multi-level referral trees. `is_test` (see house rules). |
| `crm.lead_stage_events` | funnel event | Stages can be skipped (Demo Attended) and repeated (Lost leads get re-contacted). |
| `crm.calls` | call | ~350k rows. `duration_sec` is talk time; only `Connected` calls have meaningful durations. |
| `qa.call_audits` | audit of one call | `issues text[]`; `mis_selling` flag. |
| `lms.cohorts` | cohort | `start_date`–`end_date` inclusive; `capacity`. |
| `sales.enrolments` | enrolment | `net_fee` is a **generated column**. A learner can enrol more than once (upsell). `status_changed_at` = when it became Completed / Dropped / Refunded. |
| `fin.payments` | payment attempt | Failed attempts, down payments, partial EMI payments, loan disbursals (no `gateway_ref`), and a few duplicate gateway captures. |
| `fin.emi_schedule` | installment | EMI plans only; the down payment is not an installment. |
| `fin.refunds` | refund | Cooling-off refunds and duplicate-charge reversals. |
| `lms.learner_events` | app event | ~640k rows, `payload jsonb`. **The payload shape changed** between app 4.x and 5.x (read the column comment). |
| `cx.nps_responses` | survey answer | 0–10 score plus free-text comment. |
| `cx.tickets` | support ticket | SLA in business hours (see table comment). `csat <= 2` is a DSAT. |
| `mkt.ad_spend` | day × campaign | Paid sources only. |
| `mkt.touchpoints` | marketing touch before sign-up | The last touch always equals the lead's `source`. |
| `raw.lead_import` | row in a partner CSV | Everything is text: six date formats, five money formats, seven phone formats, null tokens, duplicates. |
| `raw.gateway_settlements` | line in a settlement file | Amounts in paise, ISO timestamps with `Z` or `+05:30`, lines re-sent in later files, refunds as separate lines. |
| `raw.counsellor_cdc` | change event | `I` / `U` / `D` with full after-image `payload`; duplicated and out of order (true order = `lsn`). |

Every table and many columns have comments: in psql try `\d+ crm.leads`, or `SELECT obj_description('crm.leads'::regclass);`.

### The files in `data/` (Level 0)

| Folder | Becomes | What you'll meet |
|---|---|---|
| `data/partner_leads/` | `raw.lead_import` | 3 CSV files in 3 dialects: commas, semicolons with Windows line endings, an Excel export with a byte-order mark and a different column order. Empty fields are unquoted. |
| `data/gateway/` | `raw.gateway_settlements` | 897 daily `settle_YYYYMMDD.csv` files and a `_manifest.csv` with each file's line count and amount total. One file did not arrive intact. |
| `data/hr/` | `raw.counsellor_cdc` | `counsellor_cdc.jsonl`: one JSON document per line, `"payload": null` for deletes. |

### Other platforms
`crossplatform/` has **T-SQL** (SQL Server / Azure SQL / Fabric Warehouse) and **Spark SQL** (Databricks / Fabric Lakehouse) versions of the
Level 0 and Level 6 solutions, plus `PORTING.md`, a cheat sheet of what changes between the three dialects. Those files were written for
reference and **have not been run** on those platforms; the PostgreSQL solutions are the tested ones.

## The levels

| Level | Theme | Challenges | Points each | Total |
|---|---|---|---|---|
| 0 | Landing the files | 3 | 25 | 75 |
| 1 | Foundations, with traps | 7 | 10 | 70 |
| 2 | Window functions | 9 | 15 | 135 |
| 3 | Time, sequences and behaviour | 8 | 20 | 160 |
| 4 | Semi-structured data and text | 7 | 20 | 140 |
| 5 | Advanced analytics | 6 | 25 | 150 |
| 6 | Data engineering: cleaning and modelling | 10 | 30 | 300 |
| 7 | The engine room | 8 | 30 | 240 |
| 8 | Boss fights | 5 | 50 | 250 |
| | **Total** | **63** | | **1520** |

---

## Level 0 — Landing the files

*Ingestion with \copy: CSV dialects, file order, control totals, generating load scripts, JSON Lines. Needs psql. Nothing later depends on it: the raw tables come pre-loaded.*

**How to work on Level 0.** `\copy` is a psql command, so pgAdmin's Query Tool can't run it. Open a terminal **in the project folder** and start psql there:

```bat
cd C:\path\to\learnova
psql -U postgres -d learnova
```

Then, inside psql, run `\encoding UTF8` once, and either type your commands or save them in a file and run it with `\i my_level0.sql`.
You can check your result with `grader.verify` from psql or from pgAdmin.


### L0.01 · Land the partner lead files
`25 pts` · `build`

Three partner files are in `data/partner_leads/`. Load them into a new table **`landing.lead_import`** with the same columns as `raw.lead_import`:
`source_file text, row_in_file int, name text, email text, phone text, city text, signup_date text, program text, fee_quoted text`.

* `source_file` = the file name, e.g. `partner_expo_2025_09.csv`
* `row_in_file` = position of the data row inside its file, 1-based (the header line is not counted)
* Land every value **exactly as it is in the file**: no trimming, no fixing. An empty field is an empty string `''`, never NULL.
* Open the files in a text editor before you start: they don't all use the same CSV dialect.

When you are done, `landing.lead_import` is identical to `raw.lead_import` (you can check yourself with `EXCEPT`).

**Check:** `SELECT * FROM grader.verify('L0.01');`

### L0.02 · 897 settlement files and a manifest
`25 pts` · `build`

The payment gateway sends one file per day: `data/gateway/settle_YYYYMMDD.csv` (897 of them), plus **`_manifest.csv`**, which lists every file
it sent with its number of lines and the total of its `amount_paise` column. That manifest is your control total.

Build two tables:
* **`landing.gateway_settlements`**`(file_name text, line_no int, gateway_ref text, txn_time text, amount_paise text, status text, fee_paise text)`:
  every line of every file listed in the manifest, as text. `file_name` = the file name, `line_no` = data line number inside that file (1-based).
* **`landing.file_audit`**`(file_name text, expected_lines int, loaded_lines int, expected_amount_paise numeric, loaded_amount_paise numeric, status text)`:
  one row per manifest entry. `status` = `'OK'` when both the line count and the amount total match the manifest, otherwise `'MISMATCH'`.

Don't write 897 `\copy` commands by hand. (One of the files was damaged in transit. Your audit should find it.)

**Check:** `SELECT * FROM grader.verify('L0.02');`

### L0.03 · A change feed in JSON Lines
`25 pts` · `build`

The HR system exports its change feed as **JSON Lines**: `data/hr/counsellor_cdc.jsonl`, one JSON document per line.
Load it into **`landing.counsellor_cdc`** with the same columns and types as `raw.counsellor_cdc`:
`load_seq bigint, lsn bigint, op char(1), commit_ts timestamp, counsellor_id int, payload jsonb`.

A delete event carries `"payload": null`. In your table that must be a SQL `NULL`, not the JSON value `null`.
When you are done, `landing.counsellor_cdc` is identical to `raw.counsellor_cdc`.

**Check:** `SELECT * FROM grader.verify('L0.03');`

---

## Level 1 — Foundations, with traps

*Joins, aggregates, FILTER, ranges, NULL semantics. Easy to write, easy to get subtly wrong.*

### L1.01 · Lead volume and paid share, 2025
`10 pts` · `query`

For every month of 2025, count non-test leads and how many came from **paid** sources (`Google Ads`, `Meta Ads`, `Affiliate`).

**Return, in this order:** `month date` · `leads bigint` · `paid_leads bigint` · `paid_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L1.01', $$ your query $$);`

### L1.02 · The NOT IN trap
`10 pts` · `query`

A **learner** is a non-test lead with at least one enrolment that is not `Refunded`.
How many learners are there, how many have referred at least one non-test lead (`crm.leads.referred_by` points at them), and how many have never referred anyone?

(Try it with `NOT IN (SELECT referred_by FROM crm.leads)` first and look at what you get. Then work out why.)

**Return, in this order:** `learners bigint` · `referrers bigint` · `never_referred bigint`

**Submit:** `SELECT * FROM grader.check('L1.02', $$ your query $$);`

### L1.03 · Program scorecard, 2025
`10 pts` · `query`

For every program with at least one non-test enrolment in 2025 (by `enrolled_at`):
number of enrolments, how many are `Refunded`, how many `Dropped`, the loss rate `(refunded + dropped) / enrolments` as a percentage,
the average `discount_pct`, and bookings (sum of `net_fee` **excluding** Refunded enrolments).

**Return, in this order:** `program_code text` · `enrolments bigint` · `refunded bigint` · `dropped bigint` · `loss_rate_pct numeric (2 dp)` · `avg_discount_pct numeric (2 dp)` · `bookings numeric`

**Submit:** `SELECT * FROM grader.check('L1.03', $$ your query $$);`

### L1.04 · Deep discounts per price band
`10 pts` · `query`

The quality team audits **deep discounts**: enrolments sold with `discount_pct` of **35 or more**.
`ref.program_prices` stores price history as half-open `daterange`s. For **every** row of that table, report how many non-test deep-discount
enrolments of that program were made while that price was in force (by `enrolled_at` date), and their bookings (sum of `net_fee`, excluding Refunded).
Price bands with no deep-discount sales must still appear, with `0` enrolments and `0` bookings.

**Return, in this order:** `program_code text` · `price_from date (lower bound of the range)` · `list_price numeric` · `deep_discount_enrolments bigint` · `bookings numeric`

**Submit:** `SELECT * FROM grader.check('L1.04', $$ your query $$);`

### L1.05 · Funnel snapshot, Q1 2026
`10 pts` · `query`

For non-test leads created in Q1 2026, how many leads **ever** reached each stage (have at least one event for it, at any time up to the as-of date),
and what percentage of all those leads that is. Report the seven forward stages: New, Contacted, Qualified, Demo Attended, Application, Payment Initiated, Enrolled.

**Return, in this order:** `stage text` · `leads_reached bigint` · `pct_of_new numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L1.05', $$ your query $$);`

### L1.06 · Chain of command
`10 pts` · `query`

For every **currently active** front-line counsellor (`role_level` Associate or Senior, `exited_on IS NULL`), show their team lead's name (their manager)
and that person's manager's name. Use `crm.counsellors` (current state).

**Return, in this order:** `counsellor_id int` · `full_name text` · `team text` · `team_lead_name text` · `manager_name text`

**Submit:** `SELECT * FROM grader.check('L1.06', $$ your query $$);`

### L1.07 · Double-booked learners
`10 pts` · `query`

Some learners bought a second program while the first one was still running. Find every pair of enrolments of the same non-test lead,
neither of them `Refunded`, whose cohorts overlap in time. A cohort runs from `start_date` to `end_date`, **both inclusive**.
Report each pair once (smaller enrolment_id first) with the number of calendar days that belong to both cohorts.

**Return, in this order:** `lead_id bigint` · `enrolment_a int` · `enrolment_b int` · `overlap_days int`

**Submit:** `SELECT * FROM grader.check('L1.07', $$ your query $$);`

---

## Level 2 — Window functions

*Ranking, running totals, LAG/LEAD, frames (ROWS vs RANGE), NTILE, gap-filling.*

### L2.01 · Top 3 closers per vertical, 2025
`15 pts` · `query`

Bookings = sum of `net_fee` of non-test, non-Refunded enrolments made in 2025, credited to `sales.enrolments.counsellor_id`.
The vertical is the vertical of the **program sold** (`ref.programs.vertical`), so one counsellor can appear in two verticals.
Return the top 3 counsellors in each vertical. Rank by bookings descending, then counsellor_id ascending (no ties).

**Return, in this order:** `vertical text` · `rnk bigint` · `counsellor_id int` · `bookings numeric`

**Submit:** `SELECT * FROM grader.check('L2.01', $$ your query $$);`

### L2.02 · Collections: running total and month-on-month
`15 pts` · `query`

Collections = sum of `amount` of `Success` payments (non-test learners only), by month of `paid_at`, from January 2024 to June 2026.
Add the running total since January 2024 and the month-on-month change in percent (NULL for January 2024).

**Return, in this order:** `month date` · `collections numeric` · `running_total numeric` · `mom_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L2.02', $$ your query $$);`

### L2.03 · Moving average across an outage
`15 pts` · `query`

The CRM was down for a few days in August 2025 and captured no leads. For every calendar day of August 2025, show the number of non-test leads
and a 7-day moving average (that day plus the 6 previous **calendar** days). Days with no leads count as 0, and the window for 1 August
must reach back into July.

**Return, in this order:** `day date` · `leads bigint` · `ma7 numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L2.03', $$ your query $$);`

### L2.04 · Runner-up discount
`15 pts` · `query`

For each program, among non-test enrolments made in 2026, report the highest `discount_pct` and the **second-highest distinct** `discount_pct`
(NULL if the program has only one distinct value).

**Return, in this order:** `program_code text` · `top_discount numeric` · `second_discount numeric`

**Submit:** `SELECT * FROM grader.check('L2.04', $$ your query $$);`

### L2.05 · Fee quartiles
`15 pts` · `query`

Split each program's 2025 non-test enrolments (all statuses) into four quartiles with `ntile(4)`, ordered by `net_fee` then `enrolment_id`.
For every program and quartile, report the count and the min and max `net_fee`.

**Return, in this order:** `program_code text` · `quartile int` · `n bigint` · `min_fee numeric` · `max_fee numeric`

**Submit:** `SELECT * FROM grader.check('L2.05', $$ your query $$);`

### L2.06 · Stage velocity
`15 pts` · `query`

Take every non-test lead whose **first** `Enrolled` event happened in 2026. Look at that lead's stage events in time order
(`changed_at`, then `event_id`) **up to and including** that first `Enrolled` event. For each consecutive pair of events,
the transition is `from_stage → to_stage`. Report, per transition, how many times it happened and the average time it took in hours.

**Return, in this order:** `from_stage text` · `to_stage text` · `transitions bigint` · `avg_hours numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L2.06', $$ your query $$);`

### L2.07 · Trailing talk time (RANGE frames)
`15 pts` · `query`

For counsellor **51**, for every day in May 2026 on which they made at least one call (any outcome), report:
connected talk minutes that day (sum of `duration_sec` of `Connected` calls / 60), and the trailing 7-day talk minutes —
the sum over **calendar** days `[day − 6, day]`. The trailing window for early May must include late-April days.
Days without calls produce no row, but they must not shift the window.

**Return, in this order:** `day date` · `connected_minutes numeric (2 dp)` · `trailing_7d_minutes numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L2.07', $$ your query $$);`

### L2.08 · Loan leaderboard movement
`15 pts` · `query`

Finance tracks loan-financed sales by program. For each month from January to June 2026, rank programs by the number of non-test enrolments
(all statuses) with `payment_plan = 'Loan'` that month, using `rank()` (highest first; equal counts share a rank).
Programs with no loan enrolments in a month do not appear that month.
`rank_change` = previous month's rank − this month's rank (positive = climbed). It is NULL for January, and NULL when the program
had no loan enrolments in the **immediately preceding calendar month**.

**Return, in this order:** `month date` · `program_code text` · `enrolments bigint` · `rnk bigint` · `rank_change bigint`

**Submit:** `SELECT * FROM grader.check('L2.08', $$ your query $$);`

### L2.09 · Pareto of ad spend
`15 pts` · `query`

Rank 2025 campaigns by total `mkt.ad_spend.spend` (descending; break ties with `campaign COLLATE "C"`).
Report each campaign's share of total 2025 spend, the cumulative share, and `is_core` = true for the smallest set of top
campaigns that together reach 80% of spend (i.e. the cumulative share **before** this campaign is below 80).

**Return, in this order:** `campaign text` · `spend numeric` · `pct_of_total numeric (2 dp)` · `cumulative_pct numeric (2 dp)` · `is_core boolean`

**Submit:** `SELECT * FROM grader.check('L2.09', $$ your query $$);`

---

## Level 3 — Time, sequences and behaviour

*Gaps and islands, sessionization, retention, ordered funnels, business-hours maths, concurrency.*

### L3.01 · Longest learning streak
`20 pts` · `query`

A learning streak is a run of consecutive **calendar days** on which an enrolment has at least one event in `lms.learner_events`.
Find each enrolment's longest streak (if it has two equally long ones, take the earliest) and return the 10 enrolments with the
longest streaks, ordered by streak length descending then `enrolment_id` ascending.

**Return, in this order:** `enrolment_id int` · `streak_days int` · `streak_start date` · `streak_end date`

**Submit:** `SELECT * FROM grader.check('L3.01', $$ your query $$);`

### L3.02 · Sessionization
`20 pts` · `query`

Using only events with `event_ts` in June 2026, split each enrolment's events (ordered by `event_ts`, `event_id`) into sessions:
a new session starts at the enrolment's first June event and whenever the gap since the previous event is **more than 30 minutes**.
Report the number of sessions, average session length in minutes (last event − first event), average events per session,
and the percentage of sessions that contain no `logout` event.

**Return, in this order:** `sessions bigint` · `avg_session_minutes numeric (2 dp)` · `avg_events_per_session numeric (2 dp)` · `pct_without_logout numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L3.02', $$ your query $$);`

### L3.03 · Weekly retention matrix
`20 pts` · `query`

Cohort population: non-test enrolments that are not `Refunded`, in cohorts whose `start_date` falls in January–June 2025.
Group them by the month of the cohort's `start_date`. For week numbers 0 to 12, where `week_no = (event date − start_date) / 7`
(integer division, events before `start_date` ignored), report how many enrolments had at least one event in that week,
the cohort size and the retention percentage. Every cohort month must show all 13 weeks, including weeks with 0 active learners.

**Return, in this order:** `cohort_month date` · `week_no int` · `active bigint` · `cohort_size bigint` · `retention_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L3.03', $$ your query $$);`

### L3.04 · Ordered funnel with deadlines
`20 pts` · `query`

For non-test leads created in 2025, using the **first** occurrence of each stage:
* `q7`   — reached Qualified within 7 days of `created_at` (≤ 7 × 24 h).
* `app30` — reached Application within 30 days of `created_at`, **after** its first Qualified.
* `enr45` — reached Enrolled within 45 days of `created_at`, after its first Application, which was after its first Qualified.
Report, per lead source, the number of leads and each percentage (of all leads from that source).

**Return, in this order:** `source text` · `leads bigint` · `q7_pct numeric (2 dp)` · `app30_pct numeric (2 dp)` · `enr45_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L3.04', $$ your query $$);`

### L3.05 · SLA in business hours
`20 pts` · `query`

Support works **Monday–Saturday, 09:00–18:00**, except dates in `ref.holidays` (all timestamps are already local time).
For tickets opened in Q1 2026 that have a `first_response_at`, compute the business minutes elapsed between `opened_at` and
`first_response_at` (time outside business hours does not count; a ticket opened at night starts its clock at the next opening).
SLA targets (see the comment on `cx.tickets`): P1 ≤ 60, P2 ≤ 240, P3 ≤ 480 business minutes. Report per priority: tickets, tickets within SLA, SLA %,
and the average business hours to first response.

**Return, in this order:** `priority text` · `tickets bigint` · `sla_met bigint` · `sla_met_pct numeric (2 dp)` · `avg_business_hours numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L3.05', $$ your query $$);`

### L3.06 · Peak concurrent calls
`20 pts` · `query`

Treat every `Connected` call as the half-open interval `[call_start, call_start + duration_sec seconds)`.
For each day of June 2026 (by `call_start` date, counting only calls that start that day), find the maximum number of calls in progress
at the same moment, and the earliest timestamp at which that peak is reached. A call that ends exactly when another starts does not overlap it.

**Return, in this order:** `day date` · `peak bigint` · `peak_at timestamp`

**Submit:** `SELECT * FROM grader.check('L3.06', $$ your query $$);`

### L3.07 · Speed to lead
`20 pts` · `query`

For non-test leads created in 2026, measure minutes from `created_at` to the lead's first call (any outcome).
Per source report: leads, leads that got at least one call, the median and 90th-percentile minutes (continuous percentiles, over called leads only),
and the percentage of **all** leads from that source that were called within 60 minutes.

**Return, in this order:** `source text` · `leads bigint` · `leads_called bigint` · `p50_minutes numeric (2 dp)` · `p90_minutes numeric (2 dp)` · `pct_within_60 numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L3.07', $$ your query $$);`

### L3.08 · Cold streaks
`20 pts` · `query`

Order each counsellor's 2026 calls by `call_start`, `call_id`. A cold streak is a run of consecutive calls that are **not** `Connected`.
Take each counsellor's longest cold streak (earliest one if tied) and return the 5 counsellors with the longest,
ordered by streak length descending then `counsellor_id` ascending.

**Return, in this order:** `counsellor_id int` · `streak_len bigint` · `streak_start timestamp` · `streak_end timestamp`

**Submit:** `SELECT * FROM grader.check('L3.08', $$ your query $$);`

---

## Level 4 — Semi-structured data and text

*JSONB paths and schema drift, building JSON, arrays, regex, ranges and multiranges.*

### L4.01 · Legacy app share
`20 pts` · `query`

The LMS payload changed shape when the app went from 4.x to 5.x (see the column comment on `lms.learner_events.payload`).
For each month of 2025, report total events, events sent by the legacy 4.x app, and the legacy share.

**Return, in this order:** `month date` · `events bigint` · `legacy_events bigint` · `legacy_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L4.01', $$ your query $$);`

### L4.02 · Latest version (semantic sort)
`20 pts` · `query`

For events in 2026 sent by the 5.x app, find the **latest** app version seen per OS, comparing versions numerically part by part
(5.10.0 is newer than 5.4.4), and the first timestamp that version was seen on that OS.

**Return, in this order:** `os text` · `latest_version text` · `first_seen timestamp`

**Submit:** `SELECT * FROM grader.check('L4.02', $$ your query $$);`

### L4.03 · Hardest quiz per program
`20 pts` · `query`

From `quiz_submit` events in 2026 with `attempt = 1`, compute for each program (via the enrolment) and `quiz_id` the number of
submissions and the average score percentage `score / max_score × 100`. Only quizzes with at least 30 first-attempt submissions qualify.
Return, per program, the qualifying quiz with the **lowest** average (ties: `quiz_id COLLATE "C"` ascending).

**Return, in this order:** `program_code text` · `quiz_id text` · `submissions bigint` · `avg_score_pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L4.03', $$ your query $$);`

### L4.04 · Build a JSON document
`20 pts` · `query`

For every program with at least one cohort starting in H1 2026 (`start_date` between 2026-01-01 and 2026-06-30), build one `jsonb` document:

```
{"program": "<program_code>",
 "total_enrolled": <sum of enrolled over its cohorts>,
 "cohorts": [ {"cohort": "<cohort_code>", "start": "<YYYY-MM-DD>", "enrolled": <n>, "fill_pct": <numeric, 1 dp>}, ... ] }
```
`enrolled` = non-test, non-Refunded enrolments in that cohort (0 allowed). `fill_pct = round(100 × enrolled / capacity, 1)`.
The `cohorts` array is ordered by `start_date`. The result column must be `jsonb`.

**Return, in this order:** `program_code text` · `doc jsonb`

**Submit:** `SELECT * FROM grader.check('L4.04', $$ your query $$);`

### L4.05 · Issue co-occurrence
`20 pts` · `query`

`qa.call_audits.issues` is a `text[]`. For each issue that appears at least once, report how many audits contain it,
that number as a percentage of **all** audits, and the other issue it most often appears together with in the same audit
(ties: alphabetical with `COLLATE "C"`; NULL if it never co-occurs).

**Return, in this order:** `issue text` · `audits bigint` · `pct_of_audits numeric (2 dp)` · `top_co_issue text`

**Submit:** `SELECT * FROM grader.check('L4.05', $$ your query $$);`

### L4.06 · What detractors complain about
`20 pts` · `query`

Detractor comments = NPS responses with `score ≤ 6` and a non-NULL `comment`. Tag each comment with every theme it mentions,
matching **whole words, case-insensitively**:

| theme | words |
|---|---|
| placement | placement, placed, job |
| fees | fee, fees, expensive, price |
| refund | refund |
| mentor | mentor, mentors |
| support | support, respond |
| app | app, crash, crashes |

("disappointed" must **not** count as *app*.) Report every theme (even with 0), the number of detractor comments mentioning it,
and the percentage of all detractor comments.

**Return, in this order:** `theme text` · `comments bigint` · `pct numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L4.06', $$ your query $$);`

### L4.07 · Merging overlapping intervals
`20 pts` · `query`

A learner can have several support tickets open at once. For tickets opened in 2025 that have a `resolved_at`, compute for each
enrolment the total time during which **at least one** of those tickets was open — overlapping periods count once.
Return the 10 enrolments with the most open time, ordered by open hours descending then `enrolment_id` ascending.

**Return, in this order:** `enrolment_id int` · `tickets bigint` · `open_hours numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L4.07', $$ your query $$);`

---

## Level 5 — Advanced analytics

*Attribution, CAC/ROAS, statistics, LTV curves, FIFO allocation.*

### L5.01 · Multi-touch attribution
`25 pts` · `query`

Consider non-test leads whose **first** enrolment (earliest `enrolled_at`) is in H1 2026 and is not `Refunded`. The revenue to attribute is that
enrolment's `net_fee`. Using the lead's rows in `mkt.touchpoints` (order: `touch_ts`, then `touch_id`), credit revenue to channels with three models:
* **first touch** — 100% to the first touch's channel
* **last touch** — 100% to the last touch's channel
* **linear** — split equally across all of the lead's touches (a channel touched twice gets two shares)

Report every channel that receives credit in any model, with 0 where a model gives it nothing. Round only the final sums.

**Return, in this order:** `channel text` · `first_touch numeric (2 dp)` · `last_touch numeric (2 dp)` · `linear numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L5.01', $$ your query $$);`

### L5.02 · CAC and ROAS by quarter
`25 pts` · `query`

For each quarter of 2025 and each paid source (`Google Ads`, `Meta Ads`, `Affiliate`):
* `spend` — sum of `mkt.ad_spend.spend` for that source with `spend_date` in the quarter
* `leads` — non-test leads from that source created in the quarter
* `enrolled_leads` — how many of those leads have at least one non-Refunded enrolment (at any time up to the as-of date)
* `bookings` — sum of `net_fee` of all non-Refunded enrolments of those leads (upsells included)
* `cac = spend / enrolled_leads`, `roas = bookings / spend`

**Return, in this order:** `quarter date` · `source text` · `spend numeric` · `leads bigint` · `enrolled_leads bigint` · `cac numeric (2 dp)` · `roas numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L5.02', $$ your query $$);`

### L5.03 · Upsell paths
`25 pts` · `query`

For non-test leads with two or more non-Refunded enrolments, look at each pair of **consecutive** enrolments (by `enrolled_at`):
first program → next program. Report each path that occurs at least twice, with the number of occurrences and the average days between
the two `enrolled_at` timestamps.

**Return, in this order:** `from_program text` · `to_program text` · `occurrences bigint` · `avg_days_between numeric (1 dp)`

**Submit:** `SELECT * FROM grader.check('L5.03', $$ your query $$);`

### L5.04 · Does mis-selling hurt NPS?
`25 pts` · `query`

Per counsellor:
* `mis_selling_pct` — share of the audits of calls **they made** that are flagged `mis_selling` (all time); only counsellors with at least 40 audits
* `avg_nps` — average NPS `score` of responses for non-test enrolments **they sold** (all time); only counsellors with at least 15 responses

Over the counsellors that meet both thresholds, return their number, the Pearson correlation between `mis_selling_pct` and `avg_nps`,
and the regression slope of `avg_nps` on `mis_selling_pct` (NPS points per percentage point).

**Return, in this order:** `counsellors bigint` · `correlation numeric (4 dp)` · `slope numeric (4 dp)`

**Submit:** `SELECT * FROM grader.check('L5.04', $$ your query $$);`

### L5.05 · Learner LTV curves
`25 pts` · `query`

Group non-test learners by the month of their **first** enrolment, for first-enrolment months January 2024 to June 2025.
A learner's net collections = `Success` payments minus refunds across **all** their enrolments. For month offsets 0 to 12
(months between the first-enrolment month and the payment / refund month), report the cumulative net collections per learner.
Every cohort month must show all 13 offsets.

**Return, in this order:** `cohort_month date` · `month_offset int` · `learners bigint` · `cum_net_per_learner numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L5.05', $$ your query $$);`

### L5.06 · EMI ageing with FIFO allocation
`25 pts` · `query`

For EMI enrolments (non-test, not `Refunded`), pool all of the enrolment's `Success` payments that are **not** down payments
(`is_down_payment = false`) and allocate the money to installments in `installment_no` order (first in, first out: fill installment 1,
then 2, ...; any excess beyond the schedule is ignored). Payment timing does not matter — only the total.
For installments **due on or before 2026-06-30** that are not fully covered, `days_past_due = 2026-06-30 − due_date`.
Report per ageing bucket (`0-30`, `31-60`, `61-90`, `90+`): number of installments and the outstanding amount.

**Return, in this order:** `bucket text` · `installments bigint` · `outstanding numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L5.06', $$ your query $$);`

---

## Level 6 — Data engineering: cleaning and modelling

*Safe parsing, standardisation, dedup and matching, CDC replay, SCD Type 2, point-in-time joins, reconciliation, MERGE. T-SQL and Spark SQL versions are in crossplatform/.*

### L6.01 · A date parser that never throws
`30 pts` · `build`

Create `util.try_date(text) RETURNS date`. It must accept exactly these formats (leading/trailing spaces allowed, month names case-insensitive):

| format | example |
|---|---|
| `YYYY-MM-DD` | 2025-11-04 |
| `DD/MM/YYYY` | 16/11/2025 |
| `DD-Mon-YYYY` | 11-Nov-2025 |
| `YYYYMMDD` | 20251101 |
| `YYYY-MM-DDTHH:MI:SSZ` (return the date part as written) | 2025-11-05T00:13:00Z |
| `Mon DD, YYYY` | Nov 03, 2025 |

Day and month are always two digits. Anything else — NULL, empty, garbage, another format, or an impossible date such as `31/02/2025` — returns NULL.
The function must **never raise an error**.

The grader runs it over every `raw.lead_import.signup_date` plus a set of edge cases (the feedback lists them if you fail).

**Check:** `SELECT * FROM grader.verify('L6.01');`

### L6.02 · A money parser for Indian formats
`30 pts` · `build`

Create `util.parse_inr(text) RETURNS numeric` (rounded to 2 dp). Rules, applied to the trimmed, case-insensitive input:
1. NULL, empty, or one of `NA`, `N/A`, `TBD`, `-`, `NULL`, `nil` → NULL.
2. Remove one leading currency marker — `₹`, `INR` or `Rs` / `Rs.` — and any spaces after it; remove a trailing `/-`.
3. What is left must be a number with optional thousands commas (Indian or western grouping) and optional decimals,
   optionally followed (with or without a space) by a unit: `L`, `lakh` or `lakhs` (× 100 000) or `k` (× 1 000).
4. Anything else → NULL. Never raise an error.

Examples: `₹1,25,000` → 125000 · `Rs. 99,999.50/-` → 99999.50 · `1.25 L` → 125000 · `125k` → 125000 · `$1200` → NULL.

**Check:** `SELECT * FROM grader.verify('L6.02');`

### L6.03 · Clean the partner lead files
`30 pts` · `build`

Create table `stg.lead_import` with exactly these columns, one row per row of `raw.lead_import`:

| column | rule |
|---|---|
| `source_file`, `row_in_file` | copied |
| `full_name` | trim; drop one leading honorific `Mr`, `Mrs`, `Ms` or `Dr` (any case) when it is followed by a dot and/or whitespace; collapse runs of whitespace to one space; `initcap`; NULL if nothing is left |
| `email` | `lower(trim(email))`; NULL unless it matches `^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$` |
| `phone` | keep digits only; if at least 10 digits take the **last** 10; NULL unless the result matches `^[6-9][0-9]{9}$` |
| `city_id` | `ref.city_aliases.city_id` where `alias = lower(trim(city))`; NULL if unknown |
| `signup_date` | `util.try_date(signup_date)` (L6.01) |
| `program_id` | compare the input with letters only, lower-cased, against the same transformation of `program_code` **or** `program_name`; NULL if nothing matches |
| `fee_quoted` | `util.parse_inr(fee_quoted)` (L6.02) |

**Check:** `SELECT * FROM grader.verify('L6.03');`

### L6.04 · Deduplicate and match to the CRM
`30 pts` · `build`

Create table `stg.lead_import_matched (source_file, row_in_file, lead_id, match_type)`:
1. **Deduplicate** `stg.lead_import`: rows with the same `(email, phone, signup_date, program_id)` — NULLs count as equal — are one
   business record; keep only the first by `source_file COLLATE "C"`, then `row_in_file`.
2. **Match** each kept row to a non-test `crm.leads` row: first by `email` (exact, only when the staged email is not NULL); if there is
   no email match, by `phone`. When several CRM leads match, take the one with the latest `created_at` (then the highest `lead_id`).
   `match_type` is `'email'`, `'phone'` or `'none'` (with `lead_id` NULL).

**Check:** `SELECT * FROM grader.verify('L6.04');`

### L6.05 · Replay a CDC feed
`30 pts` · `build`

`raw.counsellor_cdc` is a change feed: `I`/`U` carry the full row **after** the change, `D` deletes. Events may be delivered twice
and out of order — the true order is `lsn`; `load_seq` is only arrival order.
Build table `core.counsellor_current` with the same columns as `crm.counsellors`
(`counsellor_id, full_name, email, role_level, team, manager_id, city_id, hired_on, exited_on`, proper types) holding the state after
replaying the whole feed. If you get it right, it is identical to `crm.counsellors`. (Yes, you can check yourself. The grader does too.)

**Check:** `SELECT * FROM grader.verify('L6.05');`

### L6.06 · Slowly Changing Dimension, Type 2
`30 pts` · `build`

Build `core.dim_counsellor` from the CDC feed (you may add a surrogate key, but the grader reads only the columns below):

* **Tracked (Type 2):** `role_level, team, manager_id, city_id, exited_on`. A new version starts only when at least one of them changes.
* **Overwritten (Type 1):** `full_name, email` — every version carries the counsellor's **latest** value.
* `valid_from` = `commit_ts` of the event that started the version; `valid_to` = next version's `valid_from`, or `timestamp '9999-12-31'` for the
  current version; `is_current` = true for the current version.
* Ignore duplicate deliveries; apply in `lsn` order; events that change nothing tracked (email migration, re-saves) create no version.
* Counsellors whose final event is a `D` are left out entirely.

**Check:** `SELECT * FROM grader.verify('L6.06');`

### L6.07 · Point-in-time attribution
`30 pts` · `query`

Counsellors move between teams. For 2025 non-test, non-Refunded enrolments, total the bookings (`net_fee`) by the selling counsellor's team
**at the moment of sale** (the `core.dim_counsellor` version with `valid_from ≤ enrolled_at < valid_to`) and, side by side, by the counsellor's
**current** team (`crm.counsellors.team`). Show every team that appears on either side, with 0 on the side where it has nothing.
(Requires L6.06.)

**Return, in this order:** `team text` · `bookings_at_sale numeric` · `bookings_current_team numeric`

**Submit:** `SELECT * FROM grader.check('L6.07', $$ your query $$);`

### L6.08 · Reconcile the payment gateway
`30 pts` · `query`

Reconcile `raw.gateway_settlements` against `fin.payments` (all payments, test or not — money is money).
* Gateway side: the same line can be re-sent in a later file (identical `gateway_ref, status, txn_time, amount_paise`): count it once.
  Use only `status = 'captured'`. `txn_time` is ISO-8601 with an offset; convert it to **India time** (`Asia/Kolkata`) as a `timestamp`.
  `amount_paise` / 100 = rupees.
* CRM side: `status = 'Success'` payments with a `gateway_ref` (loan disbursals have none).
* Per `gateway_ref`: `MATCHED` (both sides, same amount), `AMOUNT_MISMATCH` (both sides, different amount),
  `MISSING_IN_GATEWAY` (CRM only), `MISSING_IN_CRM` (gateway only).

Report per category: count, CRM amount, gateway amount (0 when a side is absent), and `time_mismatches` = rows present on both sides whose
converted gateway time differs from `paid_at`. (Hint: if that last number is not 0, your time-zone handling is wrong.)

**Return, in this order:** `category text` · `txns bigint` · `crm_amount numeric` · `gateway_amount numeric` · `time_mismatches bigint`

**Submit:** `SELECT * FROM grader.check('L6.08', $$ your query $$);`

### L6.09 · A proper date dimension
`30 pts` · `build`

Create `mart.dim_date` with one row per day from 2024-01-01 to 2026-12-31 and these columns, in this order:

`date_key` int (YYYYMMDD) · `the_date` date · `year` int · `quarter` int · `month` int · `month_name` text ('January'…) ·
`iso_year` int · `iso_week` int · `iso_dow` int (1 = Monday) · `is_weekend` boolean (Sat/Sun) · `is_holiday` boolean ·
`holiday_name` text (NULL if none) · `is_support_day` boolean (Mon–Sat and not a holiday) ·
`fiscal_year` text (Indian FY, April–March, e.g. 'FY2025-26') · `fiscal_quarter` int (Apr–Jun = 1 … Jan–Mar = 4)

**Check:** `SELECT * FROM grader.verify('L6.09');`

### L6.10 · An idempotent incremental load
`30 pts` · `behaviour`

Create table `mart.daily_program_kpis` with primary key `(kpi_date, program_id)` and columns
`kpi_date date, program_id smallint, leads int, enrolments int, bookings numeric(14,2), collections numeric(14,2), loaded_at timestamptz`,
and a **procedure** `etl.load_daily_kpis(p_day date)` that (re)computes one day:
* `leads` — non-test leads created that day, by the lead's `program_id`
* `enrolments` — non-test enrolments made that day (any status), by program
* `bookings` — `net_fee` of those enrolments, excluding Refunded
* `collections` — `Success` payments made that day on non-test enrolments, by the enrolment's program
* a `(day, program)` row exists only if at least one of the four numbers is non-zero.

Running it again must converge to the source: insert new rows, update changed ones, **delete** rows of that day that should no longer exist,
and never touch other days. It must not `COMMIT` (the grader calls it inside its own transaction and rolls everything back).

**Check:** `SELECT * FROM grader.verify('L6.10');`

---

## Level 7 — The engine room

*Indexes and EXPLAIN, partitioning, triggers, row-level security, materialized views, SKIP LOCKED queues, query tuning.*

### L7.01 · Index design
`30 pts` · `behaviour`

Create indexes so that **none** of these four queries reads `crm.calls`, `lms.learner_events` or `crm.leads` with a sequential scan,
and query 2 is answered with an **Index Only Scan** (no heap visits):
```sql
-- Q1: a lead's call history
SELECT * FROM crm.calls WHERE lead_id = 4242 ORDER BY call_start;
-- Q2: a counsellor's talk time for a week
SELECT count(*), sum(duration_sec) FROM crm.calls
WHERE counsellor_id = 51 AND call_start >= '2026-06-01' AND call_start < '2026-06-08' AND outcome = 'Connected';
-- Q3: who watched a given video (JSONB containment)
SELECT count(*) FROM lms.learner_events WHERE payload @> '{"video_id": "DS-M03-V07"}';
-- Q4: case-insensitive email lookup
SELECT lead_id FROM crm.leads WHERE lower(email) = 'priya.desai54@gmail.com';
```
Run `VACUUM ANALYZE` on the tables after creating the indexes. The grader inspects `EXPLAIN (FORMAT JSON)` of each query.

**Check:** `SELECT * FROM grader.verify('L7.01');`

### L7.02 · Partition the event stream
`30 pts` · `behaviour`

Create `lms.learner_events_p`: same columns as `lms.learner_events`, **range-partitioned by `event_ts` with one partition per month**
covering 2024-02-01 to 2026-07-01, plus a DEFAULT partition, and a primary key on `(event_id, event_ts)`. Create the monthly partitions with
a loop and dynamic SQL, not 29 hand-written statements. Load every row of `lms.learner_events` into it.
The grader checks the structure, the row count, that the default partition is empty, and that a one-month query touches exactly one partition.

**Check:** `SELECT * FROM grader.verify('L7.02');`

### L7.03 · A generic audit trigger
`30 pts` · `behaviour`

Build an audit trail:
* table `audit.row_changes (change_id bigint identity PK, table_name text, op text, pk jsonb, changes jsonb, changed_by text DEFAULT current_user, changed_at timestamptz DEFAULT now())`
* trigger function `audit.capture()` that works for **any** table; the primary-key column name is passed as the trigger argument (`TG_ARGV[0]`)
  * `table_name` = `schema.table`; `pk` = `{"<pk column>": <value>}`
  * **UPDATE**: `changes` = `{"<column>": {"old": <old value>, "new": <new value>}, ...}` for the columns whose value actually changed only;
    an UPDATE that changes nothing writes **no** row
  * **DELETE**: `changes` = the whole old row as jsonb
* an `AFTER UPDATE OR DELETE ... FOR EACH ROW` trigger on `sales.enrolments` passing `'enrolment_id'`.

The grader updates and deletes rows inside a transaction it rolls back, including on a temporary table of its own.

**Check:** `SELECT * FROM grader.verify('L7.03');`

### L7.04 · Double-booked counsellors (with a time limit)
`30 pts` · `query` · `timed`

A counsellor cannot physically be on two calls at once, yet the data says otherwise. Treat each `Connected` call with `duration_sec > 0` as
`[call_start, call_start + duration_sec seconds)`. Find every pair of calls by the **same counsellor** whose intervals overlap (each pair once).
Per counsellor with at least one pair: number of overlapping pairs and the total overlapping time in seconds.
**Timed:** your query must be at least **10× faster** than the naive version (a self-join of the calls on `counsellor_id`, written the obvious way) **on your machine**. The first time you submit a correct answer, the grader runs that naive version once to measure your machine; that takes about a minute on a typical laptop, longer on a slow one. `SELECT * FROM grader.calibrate('L7.04');` shows your limit.

**Return, in this order:** `counsellor_id int` · `overlapping_pairs bigint` · `overlap_seconds numeric`

**Submit:** `SELECT * FROM grader.check('L7.04', $$ your query $$);`

### L7.05 · Row-level security for the sales app
`30 pts` · `behaviour`

The sales app connects as role **`counsellor_app`** (create it: `NOLOGIN`) and sets `app.counsellor_id` for each session
(`SET app.counsellor_id = '20'`). Give `counsellor_app` `SELECT` on `crm.leads`, `crm.counsellors` and `sales.enrolments`, then enable
row-level security so that, for that role:
* a counsellor sees the `crm.leads` assigned to them **or to anyone who reports to them, directly or indirectly** (current `crm.counsellors.manager_id`); the Head therefore sees everything;
* `sales.enrolments` follows the same rule using the enrolment's `counsellor_id`;
* if `app.counsellor_id` is unset or empty, they see **nothing**;
* table owners (you) are unaffected.

The grader switches to `counsellor_app` inside a rolled-back transaction, so run it as a superuser or as a member of `counsellor_app`.

**Check:** `SELECT * FROM grader.verify('L7.05');`

### L7.06 · A materialized view you can refresh without blocking readers
`30 pts` · `behaviour`

Create materialized view `mart.mv_counsellor_monthly (counsellor_id, month, leads, enrolments, bookings)`:
* `leads` — non-test leads assigned to the counsellor, by month of `created_at`
* `enrolments` — non-test enrolments sold by the counsellor (any status), by month of `enrolled_at`
* `bookings` — `net_fee` of those enrolments excluding Refunded (0 if none)
* `month` is a `date` (first of month); a row exists when the counsellor has at least one lead or one enrolment that month.

It must support `REFRESH MATERIALIZED VIEW CONCURRENTLY` (the grader runs one).

**Check:** `SELECT * FROM grader.verify('L7.06');`

### L7.07 · A job queue with SKIP LOCKED
`30 pts` · `behaviour`

Build a Postgres-native job queue:
* table `ops.jobs (job_id bigint identity PK, payload jsonb, status text DEFAULT 'queued' — one of queued/running/done/failed, priority int DEFAULT 0,
  run_after timestamptz DEFAULT now(), attempts int DEFAULT 0, locked_by text, locked_at timestamptz)`
* `ops.claim_jobs(p_worker text, p_limit int) RETURNS SETOF ops.jobs` — atomically claims up to `p_limit` jobs that are `queued` with
  `run_after <= now()`, highest `priority` first then lowest `job_id`; sets `status = 'running'`, `locked_by`, `locked_at = now()`, `attempts + 1`;
  returns the claimed rows. Two workers calling it at the same time must never get the same job and must not block each other: use `FOR UPDATE SKIP LOCKED`.
* `ops.finish_job(p_job_id bigint, p_ok boolean)` — success → `done`. Failure → back to `queued` with
  `run_after = now() + 2^attempts minutes` (exponential backoff), or `failed` once `attempts` has reached 5. Either way clear `locked_by`/`locked_at`.

**Check:** `SELECT * FROM grader.verify('L7.07');`

### L7.08 · Rewrite the slow report
`30 pts` · `query` · `timed`

This report is correct but slow. Write a query that returns **exactly the same rows** and is much faster.
```sql
SELECT k.counsellor_id, m.month::date AS month,
  (SELECT count(*) FROM crm.leads l
    WHERE l.counsellor_id = k.counsellor_id AND NOT l.is_test
      AND to_char(l.created_at, 'YYYY-MM') = to_char(m.month, 'YYYY-MM')) AS leads,
  (SELECT count(*) FROM crm.leads l
    WHERE l.counsellor_id = k.counsellor_id AND NOT l.is_test
      AND to_char(l.created_at, 'YYYY-MM') = to_char(m.month, 'YYYY-MM')
      AND EXISTS (SELECT 1 FROM crm.calls c
                  WHERE c.lead_id = l.lead_id AND c.outcome = 'Connected'
                    AND c.call_start <= l.created_at + interval '24 hours')) AS connected_within_24h,
  (SELECT round(avg(c.duration_sec) / 60.0, 2) FROM crm.calls c
    WHERE c.counsellor_id = k.counsellor_id AND c.outcome = 'Connected'
      AND date_trunc('month', c.call_start) = m.month) AS avg_talk_minutes
FROM crm.counsellors k
CROSS JOIN generate_series(date '2026-01-01', date '2026-06-01', interval '1 month') AS m(month)
WHERE k.role_level IN ('Associate','Senior');
```
**Timed:** your query must be at least **8× faster than this report on your machine**. The first time you submit a correct answer, the grader runs the report once to measure it. Indexes alone won't get you there; you need a different shape of query.

**Return, in this order:** `counsellor_id int` · `month date` · `leads bigint` · `connected_within_24h bigint` · `avg_talk_minutes numeric`

**Submit:** `SELECT * FROM grader.check('L7.08', $$ your query $$);`

---

## Level 8 — Boss fights

*Graph problems, recursive trees, a data-quality audit, revenue recognition and a full scorecard.*

### L8.01 · Who is who? (identity resolution)
`50 pts` · `query`

The same person can sign up several times. Treat two non-test leads as **the same person** if they share an `email` or a `phone` — and
make it transitive: if A shares a phone with B and B shares an email with C, then A, B and C are one person.
Return one row: the number of distinct persons among non-test leads, the number of persons with more than one lead,
and the largest number of leads belonging to one person.

**Return, in this order:** `persons bigint` · `multi_lead_persons bigint` · `max_leads_per_person bigint`

**Submit:** `SELECT * FROM grader.check('L8.01', $$ your query $$);`

### L8.02 · Referral empires
`50 pts` · `query`

For every learner (non-test lead with at least one non-Refunded enrolment), walk the referral tree downwards (`crm.leads.referred_by`):
children, grandchildren and so on, **non-test leads only** (a test lead ends the branch). Report the 10 learners whose descendants generated
the most bookings (`net_fee` of the descendants' non-Refunded enrolments), ordered by those bookings descending, then lead_id ascending.
Use cycle protection even though the data has no cycles — the next data load might.

**Return, in this order:** `lead_id bigint` · `descendants bigint` · `max_depth int` · `downstream_bookings numeric`

**Submit:** `SELECT * FROM grader.check('L8.02', $$ your query $$);`

### L8.03 · The data-quality gauntlet
`50 pts` · `query`

Return exactly eight rows `(check_name, failing_rows)`, one per check below. A check that finds nothing returns 0.

| check_name | counts |
|---|---|
| `calls_after_exit` | calls whose `call_start` date is after the calling counsellor's `exited_on` |
| `price_mismatch` | enrolments whose `list_price` differs from the program price valid on the `enrolled_at` date (or no price is valid) |
| `over_capacity_cohorts` | cohorts with more non-Refunded enrolments (test or not) than `capacity` |
| `duplicate_charges` | `Success` UPI/Card payments preceded, within the previous 5 minutes, by another `Success` payment of the same enrolment and amount |
| `unreversed_duplicates` | duplicate charges (as above) with no `Duplicate charge` refund of the same enrolment and amount within 8 days after the duplicate's `paid_at` |
| `overcollected_enrolments` | non-Refunded enrolments where Success payments − refunds > `net_fee` + 1 |
| `unanswered_tickets` | tickets opened before 2026-06-23 with no `first_response_at` |
| `stale_open_leads` | non-test leads created before 2026-04-01 whose latest stage event (by `changed_at`, then `event_id`) is neither Enrolled nor Lost |

**Return, in this order:** `check_name text` · `failing_rows bigint`

**Submit:** `SELECT * FROM grader.check('L8.03', $$ your query $$);`

### L8.04 · Revenue recognition and deferred revenue
`50 pts` · `query`

Finance recognises course revenue **ratably by day** over the cohort, not when the money arrives. For every non-test enrolment that is not Refunded:
* daily revenue = `net_fee / (end_date − start_date + 1)` for each day from the cohort's `start_date` to `end_date` (inclusive);
* if the enrolment is `Dropped`, daily recognition stops after the drop date (`status_changed_at::date`, inclusive) and **everything not yet
  recognised is recognised on the drop date** (fees are non-refundable after the cooling-off window). A drop before `start_date` recognises the whole fee on the drop date.

For each month from January 2025 to June 2026, report the revenue recognised in that month, and the **deferred revenue balance** at month end:
cumulative bookings (`net_fee` of these enrolments with `enrolled_at` up to the end of that month) minus cumulative revenue recognised up to the end of that month.
Do not round anything before the final output.

**Return, in this order:** `month date` · `recognised numeric (2 dp)` · `deferred_balance numeric (2 dp)`

**Submit:** `SELECT * FROM grader.check('L8.04', $$ your query $$);`

### L8.05 · The counsellor scorecard
`50 pts` · `query`

Eligible counsellors: current `role_level` Associate or Senior, `exited_on IS NULL`, `hired_on` before 2026-01-01. Window = H1 2026.
1. `conversion_pct` — of non-test leads assigned to them and created in H1, the % that have an `Enrolled` stage event (at any time)
2. `avg_audit_score` — average `score` of audits of calls they made with `call_start` in H1
3. `mis_selling_pct` — % of those same audits flagged `mis_selling`
4. `avg_nps` — average NPS `score` of responses with `responded_at` in H1 for non-test enrolments they sold (at any time)
5. `loss_pct` — of non-test enrolments they sold in H1, the % that are Refunded or Dropped

Drop counsellors for whom any metric is undefined (empty denominator). For each metric compute `percent_rank()` across the remaining
counsellors so that **better is higher** (high conversion, high audit score, low mis-selling, high NPS, low loss). Then
`score = 0.35·conv + 0.20·audit + 0.20·mis_selling + 0.15·nps + 0.10·loss` (using the percent ranks, computed on unrounded metrics).
Return the top 10 by score descending, then counsellor_id ascending.

**Return, in this order:** `counsellor_id int` · `conversion_pct numeric (2 dp)` · `avg_audit_score numeric (2 dp)` · `mis_selling_pct numeric (2 dp)` · `avg_nps numeric (2 dp)` · `loss_pct numeric (2 dp)` · `score numeric (4 dp)`

**Submit:** `SELECT * FROM grader.check('L8.05', $$ your query $$);`

