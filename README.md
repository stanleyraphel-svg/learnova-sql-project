# Learnova — End-to-End SQL for Analytics and Data Engineering

![PostgreSQL 15+](https://img.shields.io/badge/PostgreSQL-15%2B-336791?logo=postgresql&logoColor=white)
![Rows](https://img.shields.io/badge/data-1.58M%20rows-informational)
![Challenges](https://img.shields.io/badge/challenges-63-blue)
<!-- TODO: update the number as you solve challenges -->
![Solved](https://img.shields.io/badge/solved-60%2F63-lightgrey)

A simulated edtech company in PostgreSQL, from raw partner files and payment-gateway settlements to a modelled mart and the
questions a business actually asks: **which channels bring paying learners, whether mis-selling on sales calls hurts NPS, how much EMI money is overdue,
and whether learners keep learning.** I work through 63 self-graded challenges across ingestion, analytics, data modelling and database engineering.

> **About this repository.** The practice environment (data generator, challenge set and automatic grader) was built with
> Claude, Anthropic's AI assistant, to my specification. **The solutions in [`my_solutions/`](my_solutions/) and the write-ups below
> are my own work.** The reference solutions are deliberately not published, so the challenges stay fair for anyone who tries them.

---

## Why this project

<!-- TODO: this is a draft. Edit it until it sounds like you, or delete what you don't want public. -->
I work as a quality data analyst in edtech, where I analyse sales-call audits, mis-selling, NPS and revenue with SQL, Excel and Power BI.
Learnova mirrors that world end to end, so I could practise the data-engineering side (ingestion, modelling, history,
reconciliation, performance) on business problems I understand, and prove each answer against an automatic grader instead of eyeballing it.

## The business problem

Learnova sells online programs (Data Science, MBA, Cloud...) to working professionals across India:

**Marketing** buys leads → **counsellors** call them → some **enrol** into a cohort and pay in full, in EMIs or with a loan →
learners study on the **LMS**, raise **support tickets** and answer **NPS** surveys → the **quality team** audits sales calls for mis-selling.

Leadership doesn't fully trust its numbers. Partner files arrive in different formats, the same person signs up several times, counsellors
move between teams, the payment gateway's records don't quite match the CRM, and reports are slow. The challenges build a trustworthy data
foundation, then use it to answer: *where should we spend, who sells well and honestly, how much of the money is real, and are learners
actually happy and learning?*

## Architecture

```mermaid
flowchart TB
    F1["Partner lead CSVs<br/>3 dialects"] --> L
    F2["897 gateway files<br/>+ control-total manifest"] --> L
    F3["HR change feed<br/>JSON Lines"] --> L
    L["<b>landing / raw</b><br/>everything as text · Level 0"]
    L --> S["<b>stg</b><br/>parsed · cleaned · matched<br/>L6.01–L6.04"]
    L --> C["<b>core</b><br/>CDC replay · SCD Type 2<br/>L6.05–L6.07"]
    L --> X["<b>reconciliation</b><br/>gateway vs CRM<br/>L6.08"]
    OLTP[("<b>Operational database</b><br/>crm · sales · fin · lms<br/>cx · mkt · qa · ref")] --> X
    S --> M["<b>mart</b><br/>date dimension · daily KPIs<br/>materialized views"]
    C --> M
    OLTP --> M
    M --> A["<b>Analytics</b><br/>Levels 1–5 and 8"]
    OLTP --> A
```

## The data

**1,582,141 rows in 23 tables across 9 schemas**, generated deterministically, so every install is byte-identical
and every answer can be checked automatically.

| Schema | Main tables | Rows |
|---|---|---|
| `crm` | leads, lead_stage_events, calls, counsellors | 59,862 leads · 219,943 funnel events · 353,670 calls |
| `qa` | call_audits (mis-selling flags, issue arrays) | 9,330 |
| `sales` / `fin` | enrolments, payments, EMI schedules, refunds | 4,145 enrolments · 18,265 payments |
| `lms` | cohorts, learner_events (JSONB payload that changes shape between app versions) | 637,886 events |
| `cx` | nps_responses, tickets (SLA in business hours) | 4,600 · 4,150 |
| `mkt` | ad_spend, touchpoints | 89,736 · 136,690 |
| `raw` | partner lead files, gateway settlements, HR change feed: all text, as received | 6,110 · 17,815 · 181 |

```mermaid
erDiagram
    COUNSELLORS ||--o{ LEADS : "is assigned"
    COUNSELLORS ||--o{ CALLS : "makes"
    LEADS ||--o{ LEAD_STAGE_EVENTS : "moves through"
    LEADS ||--o{ TOUCHPOINTS : "was reached by"
    LEADS ||--o{ CALLS : "receives"
    CALLS ||--o| CALL_AUDITS : "is audited in"
    LEADS ||--o{ ENROLMENTS : "converts to"
    PROGRAMS ||--o{ ENROLMENTS : "is sold as"
    COHORTS ||--o{ ENROLMENTS : "hosts"
    ENROLMENTS ||--o{ PAYMENTS : "is paid by"
    ENROLMENTS ||--o{ EMI_SCHEDULE : "is scheduled in"
    ENROLMENTS ||--o{ REFUNDS : "is refunded by"
    ENROLMENTS ||--o{ LEARNER_EVENTS : "logs"
    ENROLMENTS ||--o{ NPS_RESPONSES : "is rated in"
    ENROLMENTS ||--o{ TICKETS : "raises"
```

The raw files are deliberately messy: six date formats, five money formats (`₹1,25,000`, `1.25 L`, `125k`...), seven phone formats,
null tokens, duplicates, a mix of UTC and IST timestamps, an out-of-order change feed and a settlement file that arrived damaged.

## What the challenges cover

| Level | Focus | Example business question |
|---|---|---|
| 0 · Ingestion | `\copy`, CSV dialects, control totals, JSON Lines | Did every file the gateway sent arrive intact? |
| 1 · Foundations | joins, FILTER, ranges, NULL traps | Which programs lose the most learners to refunds and drop-outs? |
| 2 · Window functions | ranking, running totals, frames, gap-filling | Who are the top closers per vertical? How did collections trend? |
| 3 · Time and behaviour | gaps and islands, sessions, retention, funnels | How fast are new leads called? Are tickets answered within SLA in business hours? |
| 4 · Semi-structured data | JSONB, arrays, regex, multiranges | What do unhappy learners complain about? |
| 5 · Advanced analytics | attribution, CAC/ROAS, correlation, LTV, FIFO | Which channels bring paying learners, and does mis-selling lower NPS? |
| 6 · Data engineering | parsing, dedup, entity matching, CDC, SCD2, reconciliation, MERGE | Which team really earned last year's revenue? Does the gateway match the CRM? |
| 7 · Engine room | indexes, partitioning, triggers, row-level security, queues, tuning | Can each counsellor see only their own team's data, and can the slow report run fast? |
| 8 · Boss fights | graphs, recursion, data quality, revenue recognition | How many real people are behind 59,862 sign-ups? How much revenue is still deferred? |

The full challenge book is in [`CHALLENGES.md`](CHALLENGES.md).

---

## Featured case studies

-->

**1. Identity resolution: how many real people are behind 59,662 sign-ups? · L8.01**

Business problem. People sign up more than once, sometimes with the same email, sometimes the same phone, sometimes both. Counted naively, lead volumes and conversion rates are inflated and counsellors end up calling the same person twice.

What makes it hard. Matching must be transitive: if lead A shares a phone with B, and B shares an email with C, all three are one person, even though A and C share nothing. No GROUP BY can see that; it is a connected-components problem on a graph.

**My approach.**

Normalised the identifiers of every non-test lead (emails lower-cased and trimmed, blanks turned into NULL) and stacked them as typed keys (e:<email>, p:<phone>), so an email can never collide with a phone and two empty values never link two people.
Built an edge list of leads that share at least one key, then ran a recursive CTE that spreads each lead's id along those edges. UNION (not UNION ALL) stops the walk when it comes back round a loop. Each lead's person id is the smallest lead id that can reach it, which is a stable cluster label across re-runs.
Checked for "super-keys" (placeholder phones or emails shared by many leads) before trusting the clusters, because a single one would glue strangers into one giant person.

**Result. 56,691** distinct people behind 59,662 non-test sign-ups. **2,774** of them signed up more than once, and the largest cluster holds **5** sign-ups. **2,971** sign-ups (about **5%** of the lead base) are repeats, so conversion per person and conversion per lead tell different stories. The super-key check came back clean: no phone is shared by more than 5 leads and no email by more than 4, so no placeholder value is gluing strangers together.

**At scale.** The recursive SQL is fine for tens of thousands of leads. For millions, the same key-to-lead graph goes into Spark GraphFrames connectedComponents() (or iterative label propagation). Identifiers are normalised and blocked first, and known placeholder values are kept on a blocklist. The output is persisted as a crosswalk table (lead_id → person_id) that every downstream model joins to, refreshed incrementally because new leads only touch the clusters they connect to. A fuzzy-matching pass on the unmatched remainder (similar names, typo'd emails) would be the next step.

**2. Keeping history honest: CDC replay → SCD Type 2 → point-in-time attribution · L6.05–L6.07**

**Business problem.** Counsellors move between teams and get promoted. Crediting a 2025 sale to the team a counsellor is in today misstates every team's past performance.

**What makes it hard.** The HR change feed arrives duplicated and out of order (the true order is the log sequence number), contains no-op re-saves and deleted test records, and only some attributes should create a new version, while others (name, email) are simply overwritten.

**My approach.**

**Replay:** ordered the feed by lsn, never by arrival order (load_seq), and treated re-delivered events (same counsellor, same lsn) as one. Current state = each counsellor's latest event, dropped if it is a D. A two-way EXCEPT against crm.counsellors proved the rebuilt table identical.
**SCD Type 2:** turned each JSON after-image into a typed row with jsonb_populate_record. A new version starts only when a tracked column (role, team, manager, city, exit date) changes, detected NULL-safely with ROW(...) IS DISTINCT FROM the previous event, so a NULL → date exit counts as a change. Name and email are Type 1: every version carries the latest value. valid_from is the commit time, valid_to is the next version's valid_from (or 9999-12-31), plus an is_current flag.
**Point-in-time attribution:** joined 2025 bookings to the dimension with valid_from <= enrolled_at < valid_to. The half-open range guarantees exactly one version per sale. Bookings by team at the time of sale and by current team were compared side by side, combined with UNION ALL + GROUP BY so a team present on only one side still appears.

**Result.** The feed replays into **97 versions across 61 counsellors**. **₹2.03 crore** of 2025 bookings (₹2,03,43,375, **6.2%** of ₹32.87 crore) is credited to a different team when attributed at the time of sale. The largest shift is **DA-3**: it sold **₹6.93 crore** in 2025, but crediting sales to counsellors' current teams shows only ₹4.99 crore, understating the team by **₹1.94 crore** (**28%**). DA-1 is overstated by ₹1.25 crore (17%) in the same view.

**At scale.** In a lakehouse the same logic maps onto a CDC stream (e.g. Debezium → Kafka → Delta) applied with MERGE or Databricks' change-apply feature stored as SCD Type 2, sequenced by lsn and tracking history only on the chosen columns. The version's surrogate key is resolved once, at fact-load time, so BI tools use a plain one-to-many relationship and every report is point-in-time by default.

**3. Reconciling the payment gateway with the CRM · L0.02, L6.08**

**Business problem.** Finance needs every rupee in the gateway's settlement files to match a payment in the CRM, and every mismatch explained.

**What makes it hard.** 897 daily files and a control-total manifest (one file arrives damaged), lines re-sent in later files, amounts in paise, and timestamps that mix UTC (Z) with India time (+05:30): a naive cast silently shifts times by five and a half hours.

**My approach.**

**Ingestion:** loaded every settlement file with its file name and line number, validated each file against the manifest's control totals, and quarantined the file that did not match instead of loading it partially.
**Normalising the gateway side:** counted exact re-sent lines once, kept only captured lines, converted paise to rupees, and parsed every timestamp as timestamptz (which respects Z or +05:30) before converting it with AT TIME ZONE 'Asia/Kolkata'. Casting the text straight to timestamp would silently drop the offset.
**Matching:** summed each side per gateway_ref first (so nothing can fan out), took CRM Success payments that carry a gateway reference (loan disbursals have none, test learners included because money is money), and classified a FULL OUTER JOIN into MATCHED, AMOUNT_MISMATCH, MISSING_IN_GATEWAY and MISSING_IN_CRM. A time_mismatches count of 0 serves as a built-in proof that the time-zone handling is right.

**Result.** Across 897 files, 167 re-sent lines were dropped (17,815 lines → 17,648 unique). **16,090** transactions matched (**₹57.88 crore**). 88 amount mismatches (net gap ₹3,100), **97** CRM payments missing in the gateway (**₹29.57 lakh**), **55** settlements missing in the CRM (**₹32.12 lakh**), and 0 time mismatches.

**At scale.** Run daily and incrementally by settlement date, with loads keyed on file and line so re-runs are idempotent. Persist the reconciliation output as a table with an owner and status per exception, and alert when any non-MATCHED count rises. The same recipe (normalise → deduplicate → full outer join → classify) covers bank statements against the ledger and refunds requested against refunds processed.

**4. Making a slow report fast · L7.01, L7.08**

**Business problem.** A counsellor-performance report written with correlated subqueries is too slow to run on demand.

**What makes it hard.** The rewrite must return exactly the same 282 rows and run at least 8× faster than the original on the same machine. Indexes alone don't get there.

**My approach.**

**Diagnosed with EXPLAIN (ANALYZE):** the report builds a counsellor × month grid and runs three correlated subqueries per cell, one of them with a nested EXISTS per lead. Its month filter, to_char(created_at, 'YYYY-MM') = ..., wraps the column in a function, so no index can help.**
**Rewrote it as "aggregate once, join onto the grid":** one GROUP BY per source table (leads per counsellor-month, connected talk time per counsellor-month), each LEFT JOINed onto the grid.
**Replaced the per-lead EXISTS with an equivalent aggregate:** "a connected call exists before created_at + 24h" is the same as "the lead's earliest connected call is before created_at + 24h", so one MIN(call_start) per lead replaces thousands of lookups.
**Used plain date ranges** (created_at >= start AND created_at < end) instead of to_char, and kept every quirk of the original (0 vs NULL, NOT is_test, calls by any counsellor for the 24-hour flag). A two-way EXCEPT against the original proved the rows identical.
**Supported it with targeted indexes from L7.01:** a composite covering index for counsellor talk time, an expression index for case-insensitive email lookups and a GIN index for JSONB containment, each confirmed in the query plan.

**Result.** Original **3,093** ms → mine **126 ms** (**24.5× faster**, against a required 8×), as measured by the grader, with the same 282 rows.

**At scale.** Persist the per-counsellor-month aggregates, either as a materialized view refreshed concurrently or as an incrementally loaded table, so dashboards read a few hundred rows instead of re-scanning calls. Partition the calls table by month. In a lakehouse, cluster it on (counsellor_id, call_start) so the same filters skip most files.

## Skills practised

| Area | Techniques |
|---|---|
| **Analytical SQL** | window functions (ROWS vs RANGE frames, LAG/LEAD, NTILE, ranking), gaps and islands, sessionization, cohort retention, ordered funnels, percentiles, correlation and regression, multi-touch attribution, CAC/ROAS, LTV curves, FIFO allocation |
| **Data engineering** | bulk file ingestion, CSV dialects, control totals, JSON Lines, defensive parsing, standardisation, deduplication, entity resolution, CDC replay, SCD Type 2, point-in-time joins, reconciliation, idempotent incremental loads with MERGE, date dimension |
| **Database engineering** | indexing and EXPLAIN, expression / covering / GIN indexes, range partitioning, generic audit triggers, row-level security, materialized views with concurrent refresh, a SKIP LOCKED job queue, query rewriting |
| **Semi-structured data** | JSONB with schema drift, building JSON documents, arrays, regex, range types and multiranges |
| **Advanced SQL** | recursive CTEs with cycle detection, graph connected components, revenue recognition and deferred revenue |
| **Other platforms** | Level 0 and 6 solutions mapped to T-SQL (SQL Server / Fabric Warehouse) and Spark SQL (Databricks / Fabric Lakehouse) in [`crossplatform/`](crossplatform/) |

## Progress


| Level | Solved | Points |
|---|---|---|
| 0 · Ingestion | 0 / 3 | 0 / 75 |
| 1 · Foundations | 7 / 7 | 70 / 70 |
| 2 · Window functions | 9 / 9 | 135 / 135 |
| 3 · Time and behaviour | 8 / 8 | 160 / 160 |
| 4 · Semi-structured data | 7 / 7 | 140 / 140 |
| 5 · Advanced analytics | 6 / 6 | 150 / 150 |
| 6 · Data engineering | 10 / 10 | 300 / 300 |
| 7 · Engine room | 8 / 8 | 240 / 240 |
| 8 · Boss fights | 5 / 5 | 250 / 250 |
| **Total** | **60 / 63** | **1445 / 1,520** |

---

## Run it yourself

Requires **PostgreSQL 15+** (any normal install). From the project folder:

```bash
createdb learnova
psql -d learnova -f 00_install.sql      # 1–3 minutes; ends with a data check where every table should say OK
```

Then, in any SQL client:

```sql
SELECT * FROM grader.board;                                   -- all 63 challenges and your status
SELECT * FROM grader.check('L1.01', $$ SELECT ... $$);        -- submit a query challenge
SELECT * FROM grader.verify('L6.05');                         -- check a build / behaviour challenge
SELECT * FROM grader.why;                                     -- after a FAIL: which rows and columns are wrong
SELECT * FROM grader.scoreboard;                              -- points and rank
```

**How grading works.** The grader compares your result with an answer key that stores only short hashes of the expected values, so
nothing is spoiled. Row order and column names don't matter; values and column order do. After a failure, `grader.why` matches your rows
to the expected ones by their key columns and tells you which keys are unexpected, missing or duplicated, and which columns are wrong,
without revealing any expected value. Build challenges are checked by querying the objects you created, and behaviour challenges by
exercising them (updates, deletes, switching roles) inside a transaction that is rolled back. The two timed challenges are measured against
the naive version on *your* machine.

**Notes.** Level 0 uses `\copy`, so run it in psql from the project folder (not pgAdmin's Query Tool). Keep auto-commit on in GUI clients,
or your attempts roll back. Upgrading from v1: `psql -d learnova -f 00_upgrade.sql` keeps your progress.

## Repository layout

```
├── 00_install.sql          installs everything (keeps your progress on re-runs)
├── 00_upgrade.sql          v1 → v2 upgrade, grader only
├── 01_schema.sql           9 schemas, 23 tables, constraints and comments
├── 02_seed.sql             deterministic data generator
├── 03_grader.sql           answer key (hashes only), diagnostics, behaviour tests, scoreboard
├── CHALLENGES.md           the challenge book
├── data/                   raw files for Level 0
├── crossplatform/          T-SQL and Spark SQL versions of Levels 0 and 6, PORTING.md
└── my_solutions/           my solutions, by level
```

## Honest notes

* **The data is synthetic.** Names, companies and numbers are generated. Business patterns (for example the link between mis-selling and
  NPS) were built into the generator, so they are practice material, not findings about any real company.
* **Reference solutions are not published**, to keep the challenges fair. The answer key in `03_grader.sql` contains only hashes.
* **The T-SQL and Spark SQL files in `crossplatform/` have not been run** on those platforms; the PostgreSQL versions are the tested ones.

## Contact

**Stanley Raphel** · [LinkedIn](https://www.linkedin.com/in/stanley-raphel-34738b238)  [Email](mailto:stanley.raphel@gmail.com)
