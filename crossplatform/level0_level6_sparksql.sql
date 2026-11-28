-- =====================================================================
--  LEARNOVA · Level 0 and Level 6 in Spark SQL            *** SPOILERS ***
--
--  Target : Databricks (Unity Catalog, Delta tables, Runtime 14+).
--           Notes marked [Fabric] cover Microsoft Fabric Lakehouse
--           notebooks (open-source Spark 3.4/3.5 with Delta Lake).
--  STATUS : written for reference and NOT executed (no Spark cluster was
--           available where this was written). The PostgreSQL solutions in
--           04_solutions.sql are the tested ones; use this file to learn
--           what changes between dialects, and expect to fix small things.
--
--  Assumes the Learnova tables exist as Delta tables with the same schema
--  and column names, in the current catalog. Type mapping used here:
--    text -> STRING     jsonb -> STRING holding JSON     numeric -> DECIMAL(p,s)
--    timestamp -> TIMESTAMP_NTZ (wall-clock India time, no zone)
--    daterange -> two columns valid_from / valid_to (half-open)
--  File paths: put the data/ folder in a Unity Catalog volume, e.g.
--    /Volumes/main/learnova/files/data/...
--  [Fabric] use the lakehouse Files area instead, e.g. 'Files/learnova/data/...'.
--
--  String literals: Spark SQL treats a backslash as an escape character, so a
--  regex \s is written '\\s' below.
-- =====================================================================

SET TIME ZONE 'UTC';   -- L6.08 depends on it; never rely on the cluster default

CREATE SCHEMA IF NOT EXISTS landing;
CREATE SCHEMA IF NOT EXISTS util;
CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS mart;

-- ---------------------------------------------------------------------
--  L0.01 · Land the partner lead files
--  * read_files() (Databricks) reads a file with an explicit schema: Spark
--    then ignores the header's names, which also neutralises the byte-order
--    mark that would otherwise end up inside the first column name.
--  * _metadata.file_name (Spark 3.3+) gives each row's file.
--  * Spark has NO reliable line number for CSV rows. monotonically_increasing_id()
--    follows the read order and, for small files, matches the file order,
--    but that is an implementation detail, not a guarantee. Production
--    pipelines add a line number at the source or parse lines themselves.
--  * Spark reads an unquoted empty field as NULL; coalesce(col, '') turns
--    it back into '' (safe here because the landing zone has no real NULLs).
--  [Fabric] no read_files(). In a PySpark cell:
--      df = (spark.read.schema("name STRING, email STRING, ...").option("header", True)
--                 .option("sep", ";").csv("Files/learnova/data/partner_leads/campus_drive_2025_11.csv")
--                 .select("*", "_metadata.file_name", F.monotonically_increasing_id().alias("seq")))
--      df.createOrReplaceTempView("partner_semicolon")
--    then run the CREATE TABLE ... AS SELECT below against those views.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE landing.lead_import AS
WITH all_rows AS (
  SELECT _metadata.file_name AS source_file, monotonically_increasing_id() AS seq,
         name, email, phone, city, signup_date, program, fee_quoted
  FROM read_files('/Volumes/main/learnova/files/data/partner_leads/partner_expo_2025_09.csv',
                  format => 'csv', header => true, sep => ',',
                  schema => 'name STRING, email STRING, phone STRING, city STRING, signup_date STRING, program STRING, fee_quoted STRING')
  UNION ALL
  SELECT _metadata.file_name, monotonically_increasing_id(),
         name, email, phone, city, signup_date, program, fee_quoted
  FROM read_files('/Volumes/main/learnova/files/data/partner_leads/campus_drive_2025_11.csv',
                  format => 'csv', header => true, sep => ';',
                  schema => 'name STRING, email STRING, phone STRING, city STRING, signup_date STRING, program STRING, fee_quoted STRING')
  UNION ALL
  SELECT _metadata.file_name, monotonically_increasing_id(),                   -- this partner changed the column order
         name, email, phone, city, signup_date, program, fee_quoted
  FROM read_files('/Volumes/main/learnova/files/data/partner_leads/webinar_offline_2026_02.csv',
                  format => 'csv', header => true, sep => ',',
                  schema => 'email STRING, phone STRING, name STRING, program STRING, city STRING, signup_date STRING, fee_quoted STRING')
)
SELECT source_file,
       CAST(row_number() OVER (PARTITION BY source_file ORDER BY seq) AS INT) AS row_in_file,
       coalesce(name, '') AS name, coalesce(email, '') AS email, coalesce(phone, '') AS phone,
       coalesce(city, '') AS city, coalesce(signup_date, '') AS signup_date,
       coalesce(program, '') AS program, coalesce(fee_quoted, '') AS fee_quoted
FROM all_rows;

-- ---------------------------------------------------------------------
--  L0.02 · 897 settlement files and a manifest
--  No loop needed: Spark reads the whole folder with a glob, and
--  _metadata.file_name says which file each row came from. Same caveat on
--  line numbers as L0.01.
--  (Databricks alternative: COPY INTO / Auto Loader also remember which
--  files were already loaded, which makes re-runs idempotent.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE landing.gateway_settlements AS
SELECT file_name,
       CAST(row_number() OVER (PARTITION BY file_name ORDER BY seq) AS INT) AS line_no,
       gateway_ref, txn_time, amount_paise, status, fee_paise
FROM (
  SELECT _metadata.file_name AS file_name, monotonically_increasing_id() AS seq,
         gateway_ref, txn_time, amount_paise, status, fee_paise
  FROM read_files('/Volumes/main/learnova/files/data/gateway/settle_*.csv',
                  format => 'csv', header => true,
                  schema => 'gateway_ref STRING, txn_time STRING, amount_paise STRING, status STRING, fee_paise STRING')
);

CREATE OR REPLACE TABLE landing.file_audit AS
WITH m AS (
  SELECT * FROM read_files('/Volumes/main/learnova/files/data/gateway/_manifest.csv',
                           format => 'csv', header => true,
                           schema => 'file_name STRING, record_count INT, amount_paise_total DECIMAL(20,0)')
)
SELECT m.file_name,
       m.record_count AS expected_lines,
       CAST(count(g.file_name) AS INT) AS loaded_lines,
       m.amount_paise_total AS expected_amount_paise,
       coalesce(sum(try_cast(g.amount_paise AS DECIMAL(20,0))), 0) AS loaded_amount_paise,
       CASE WHEN count(g.file_name) = m.record_count
             AND coalesce(sum(try_cast(g.amount_paise AS DECIMAL(20,0))), 0) = m.amount_paise_total
            THEN 'OK' ELSE 'MISMATCH' END AS status
FROM m
LEFT JOIN landing.gateway_settlements g ON g.file_name = m.file_name
GROUP BY m.file_name, m.record_count, m.amount_paise_total;

-- ---------------------------------------------------------------------
--  L0.03 · A change feed in JSON Lines
--  Read each line as text and extract fields with get_json_object, which
--  returns SQL NULL for a JSON null, so the PostgreSQL trap disappears.
--  (format => 'json' would also work, but it turns the payload into a
--  struct; L6.05/L6.06 below expect it as a JSON string.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE landing.counsellor_cdc AS
SELECT CAST(get_json_object(value, '$.load_seq') AS BIGINT)            AS load_seq,
       CAST(get_json_object(value, '$.lsn') AS BIGINT)                 AS lsn,
       get_json_object(value, '$.op')                                  AS op,
       CAST(get_json_object(value, '$.commit_ts') AS TIMESTAMP_NTZ)    AS commit_ts,
       CAST(get_json_object(value, '$.counsellor_id') AS INT)          AS counsellor_id,
       get_json_object(value, '$.payload')                             AS payload
FROM read_files('/Volumes/main/learnova/files/data/hr/counsellor_cdc.jsonl', format => 'text')
WHERE trim(value) <> '';

-- ---------------------------------------------------------------------
--  L6.01 · A date parser that never throws
--  Databricks SQL UDFs are a single expression. Validate the shape with
--  RLIKE, rebuild an ISO string, and try_cast it: try_cast returns NULL for
--  impossible dates instead of failing (with ANSI mode on, CAST would fail).
--  [Fabric] open-source Spark has no CREATE FUNCTION ... RETURN for SQL
--  bodies: inline the CASE expression in your query, or register a Python UDF.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION util.month_no(m STRING) RETURNS STRING
RETURN lpad(CAST(array_position(array('jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'),
                                lower(m)) AS STRING), 2, '0');      -- '00' when unknown -> try_cast gives NULL

CREATE OR REPLACE FUNCTION util.try_date(p STRING) RETURNS DATE
RETURN CASE
  WHEN trim(p) RLIKE '^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)?$'
    THEN try_cast(substr(trim(p), 1, 10) AS DATE)
  WHEN trim(p) RLIKE '^[0-9]{2}/[0-9]{2}/[0-9]{4}$'
    THEN try_cast(concat(substr(trim(p), 7, 4), '-', substr(trim(p), 4, 2), '-', substr(trim(p), 1, 2)) AS DATE)
  WHEN trim(p) RLIKE '^[0-9]{8}$'
    THEN try_cast(concat(substr(trim(p), 1, 4), '-', substr(trim(p), 5, 2), '-', substr(trim(p), 7, 2)) AS DATE)
  WHEN trim(p) RLIKE '^[0-9]{2}-[A-Za-z]{3}-[0-9]{4}$'
    THEN try_cast(concat(substr(trim(p), 8, 4), '-', util.month_no(substr(trim(p), 4, 3)), '-', substr(trim(p), 1, 2)) AS DATE)
  WHEN trim(p) RLIKE '^[A-Za-z]{3} [0-9]{2}, [0-9]{4}$'
    THEN try_cast(concat(substr(trim(p), 9, 4), '-', util.month_no(substr(trim(p), 1, 3)), '-', substr(trim(p), 5, 2)) AS DATE)
END;

-- ---------------------------------------------------------------------
--  L6.02 · A money parser for Indian formats
--  Java regex, so the PostgreSQL pattern carries over almost unchanged.
--  round() on DECIMAL rounds half up, like PostgreSQL for positive values.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION util.inr_clean(p STRING) RETURNS STRING
RETURN trim(regexp_replace(regexp_replace(lower(trim(p)), '^(₹|inr|rs\\.?)\\s*', ''), '\\s*/-$', ''));

CREATE OR REPLACE FUNCTION util.parse_inr(p STRING) RETURNS DECIMAL(18,2)
RETURN CASE
  WHEN p IS NULL OR lower(trim(p)) IN ('', 'na', 'n/a', 'tbd', '-', 'null', 'nil') THEN NULL
  WHEN util.inr_clean(p) RLIKE '^[0-9][0-9,]*(\\.[0-9]+)?\\s*(l|lakh|lakhs|k)?$'
    THEN CAST(round(
           CAST(regexp_replace(regexp_extract(util.inr_clean(p), '^([0-9][0-9,]*(\\.[0-9]+)?)', 1), ',', '') AS DECIMAL(20,4))
           * CASE regexp_extract(util.inr_clean(p), '(l|lakh|lakhs|k)$', 1)
               WHEN 'k' THEN 1000 WHEN '' THEN 1 ELSE 100000 END, 2) AS DECIMAL(18,2))
END;

-- ---------------------------------------------------------------------
--  L6.03 · Clean the partner lead files
--  (?i) makes a Java regex case-insensitive. Spark's initcap capitalises
--  after whitespace only (PostgreSQL also after punctuation); identical here
--  because the names contain only letters and spaces.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE stg.lead_import AS
SELECT r.source_file, r.row_in_file,
       nullif(initcap(regexp_replace(regexp_replace(trim(r.name), '(?i)^(mr|mrs|ms|dr)(\\.\\s*|\\s+)', ''), '\\s+', ' ')), '') AS full_name,
       CASE WHEN lower(trim(r.email)) RLIKE '^[a-z0-9._%+-]+@[a-z0-9.-]+\\.[a-z]{2,}$' THEN lower(trim(r.email)) END AS email,
       CASE WHEN length(regexp_replace(r.phone, '[^0-9]', '')) >= 10
             AND right(regexp_replace(r.phone, '[^0-9]', ''), 10) RLIKE '^[6-9][0-9]{9}$'
            THEN right(regexp_replace(r.phone, '[^0-9]', ''), 10) END AS phone,
       ca.city_id,
       util.try_date(r.signup_date) AS signup_date,
       p.program_id,
       util.parse_inr(r.fee_quoted) AS fee_quoted
FROM raw.lead_import r
LEFT JOIN ref.city_aliases ca
       ON ca.alias = lower(trim(r.city))
LEFT JOIN ref.programs p
       ON lower(regexp_replace(r.program, '[^A-Za-z]', '')) IN (lower(regexp_replace(p.program_code, '[^A-Za-z]', '')),
                                                               lower(regexp_replace(p.program_name, '[^A-Za-z]', '')));

-- ---------------------------------------------------------------------
--  L6.04 · Deduplicate and match to the CRM
--  DISTINCT ON -> row_number(). Spark compares strings byte by byte by
--  default, which is what COLLATE "C" does in PostgreSQL. No LATERAL ... LIMIT
--  here: rank the candidate matches and keep rank 1.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE stg.lead_import_matched AS
WITH kept AS (
  SELECT * FROM (
    SELECT s.*, row_number() OVER (PARTITION BY email, phone, signup_date, program_id
                                   ORDER BY source_file, row_in_file) AS rn
    FROM stg.lead_import s)
  WHERE rn = 1
), em AS (
  SELECT k.source_file, k.row_in_file, l.lead_id,
         row_number() OVER (PARTITION BY k.source_file, k.row_in_file ORDER BY l.created_at DESC, l.lead_id DESC) AS r
  FROM kept k JOIN crm.leads l ON l.email = k.email AND NOT l.is_test
), ph AS (
  SELECT k.source_file, k.row_in_file, l.lead_id,
         row_number() OVER (PARTITION BY k.source_file, k.row_in_file ORDER BY l.created_at DESC, l.lead_id DESC) AS r
  FROM kept k JOIN crm.leads l ON l.phone = k.phone AND NOT l.is_test
)
SELECT k.source_file, k.row_in_file,
       coalesce(em.lead_id, ph.lead_id) AS lead_id,
       CASE WHEN em.lead_id IS NOT NULL THEN 'email' WHEN ph.lead_id IS NOT NULL THEN 'phone' ELSE 'none' END AS match_type
FROM kept k
LEFT JOIN em ON em.source_file = k.source_file AND em.row_in_file = k.row_in_file AND em.r = 1
LEFT JOIN ph ON ph.source_file = k.source_file AND ph.row_in_file = k.row_in_file AND ph.r = 1;

-- ---------------------------------------------------------------------
--  L6.05 · Replay a CDC feed
--  from_json with a DDL schema string gives typed fields in one step.
--  (Databricks shortcut: payload:full_name::string.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE core.counsellor_current AS
WITH ev AS (
  SELECT * FROM (SELECT c.*, row_number() OVER (PARTITION BY lsn ORDER BY load_seq) AS dup FROM raw.counsellor_cdc c)
  WHERE dup = 1
), last_ev AS (
  SELECT * FROM (SELECT ev.*, row_number() OVER (PARTITION BY counsellor_id ORDER BY lsn DESC) AS rk FROM ev)
  WHERE rk = 1 AND op <> 'D'
)
SELECT counsellor_id, j.full_name, j.email, j.role_level, j.team, j.manager_id, j.city_id, j.hired_on, j.exited_on
FROM (SELECT counsellor_id,
             from_json(payload, 'full_name STRING, email STRING, role_level STRING, team STRING, manager_id INT, city_id SMALLINT, hired_on DATE, exited_on DATE') AS j
      FROM last_ev);

-- ---------------------------------------------------------------------
--  L6.06 · Slowly Changing Dimension, Type 2
--  <=> is Spark's NULL-safe equality, so NOT (a <=> b) means "a IS DISTINCT FROM b".
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE core.dim_counsellor AS
WITH ev AS (
  SELECT * FROM (SELECT c.*, row_number() OVER (PARTITION BY lsn ORDER BY load_seq) AS dup FROM raw.counsellor_cdc c)
  WHERE dup = 1
), alive AS (
  SELECT counsellor_id FROM (
    SELECT counsellor_id, op, row_number() OVER (PARTITION BY counsellor_id ORDER BY lsn DESC) AS rk FROM ev)
  WHERE rk = 1 AND op <> 'D'
), t AS (
  SELECT e.counsellor_id, e.lsn, e.commit_ts,
         from_json(e.payload, 'full_name STRING, email STRING, role_level STRING, team STRING, manager_id INT, city_id SMALLINT, exited_on DATE') AS j
  FROM ev e JOIN alive a ON a.counsellor_id = e.counsellor_id
  WHERE e.op IN ('I', 'U')
), chg AS (
  SELECT t.*,
         lag(lsn) OVER w IS NULL
           OR NOT (j.role_level <=> lag(j.role_level) OVER w)
           OR NOT (j.team       <=> lag(j.team)       OVER w)
           OR NOT (j.manager_id <=> lag(j.manager_id) OVER w)
           OR NOT (j.city_id    <=> lag(j.city_id)    OVER w)
           OR NOT (j.exited_on  <=> lag(j.exited_on)  OVER w) AS is_new,
         row_number() OVER (PARTITION BY counsellor_id ORDER BY lsn DESC) AS newest
  FROM t
  WINDOW w AS (PARTITION BY counsellor_id ORDER BY lsn)
), latest AS (
  SELECT counsellor_id, j.full_name AS full_name, j.email AS email FROM chg WHERE newest = 1
), versions AS (
  SELECT * FROM chg WHERE is_new
)
SELECT row_number() OVER (ORDER BY v.counsellor_id, v.commit_ts) AS counsellor_sk,
       v.counsellor_id, l.full_name, l.email,
       v.j.role_level AS role_level, v.j.team AS team, v.j.manager_id AS manager_id,
       v.j.city_id AS city_id, v.j.exited_on AS exited_on,
       v.commit_ts AS valid_from,
       coalesce(lead(v.commit_ts) OVER (PARTITION BY v.counsellor_id ORDER BY v.lsn), TIMESTAMP_NTZ'9999-12-31 00:00:00') AS valid_to,
       lead(v.commit_ts) OVER (PARTITION BY v.counsellor_id ORDER BY v.lsn) IS NULL AS is_current
FROM versions v JOIN latest l ON l.counsellor_id = v.counsellor_id;

-- ---------------------------------------------------------------------
--  L6.07 · Point-in-time attribution
-- ---------------------------------------------------------------------
WITH e AS (
  SELECT e.counsellor_id, e.enrolled_at, e.net_fee
  FROM sales.enrolments e JOIN crm.leads l ON l.lead_id = e.lead_id
  WHERE NOT l.is_test AND e.status <> 'Refunded'
    AND e.enrolled_at >= TIMESTAMP_NTZ'2025-01-01 00:00:00' AND e.enrolled_at < TIMESTAMP_NTZ'2026-01-01 00:00:00'
), at_sale AS (
  SELECT d.team, sum(e.net_fee) AS b
  FROM e JOIN core.dim_counsellor d
    ON d.counsellor_id = e.counsellor_id AND e.enrolled_at >= d.valid_from AND e.enrolled_at < d.valid_to
  GROUP BY d.team
), cur AS (
  SELECT c.team, sum(e.net_fee) AS b FROM e JOIN crm.counsellors c ON c.counsellor_id = e.counsellor_id GROUP BY c.team
)
SELECT coalesce(a.team, c.team) AS team, coalesce(a.b, 0) AS bookings_at_sale, coalesce(c.b, 0) AS bookings_current_team
FROM at_sale a FULL OUTER JOIN cur c ON c.team = a.team;

-- ---------------------------------------------------------------------
--  L6.08 · Reconcile the payment gateway
--  CAST(string AS TIMESTAMP) understands 'Z' and '+05:30' and gives an
--  instant. With the session in UTC, from_utc_timestamp(..., 'Asia/Kolkata')
--  shifts it to India wall-clock time, and the cast to TIMESTAMP_NTZ keeps
--  that wall-clock value. Spark supports FILTER (WHERE ...) like PostgreSQL.
-- ---------------------------------------------------------------------
WITH g AS (
  SELECT DISTINCT gateway_ref, status, txn_time, amount_paise FROM raw.gateway_settlements
), cap AS (
  SELECT gateway_ref,
         CAST(from_utc_timestamp(CAST(txn_time AS TIMESTAMP), 'Asia/Kolkata') AS TIMESTAMP_NTZ) AS ts,
         CAST(amount_paise AS DECIMAL(20,2)) / 100 AS amt
  FROM g WHERE status = 'captured'
), crm AS (
  SELECT gateway_ref, paid_at, amount FROM fin.payments WHERE status = 'Success' AND gateway_ref IS NOT NULL
), j AS (
  SELECT c.amount, c.paid_at, k.amt, k.ts,
         CASE WHEN c.gateway_ref IS NULL THEN 'MISSING_IN_CRM'
              WHEN k.gateway_ref IS NULL THEN 'MISSING_IN_GATEWAY'
              WHEN c.amount = k.amt THEN 'MATCHED' ELSE 'AMOUNT_MISMATCH' END AS category
  FROM crm c FULL OUTER JOIN cap k ON k.gateway_ref = c.gateway_ref
)
SELECT category, count(*) AS txns, coalesce(sum(amount), 0) AS crm_amount, coalesce(sum(amt), 0) AS gateway_amount,
       count(*) FILTER (WHERE ts <> paid_at) AS time_mismatches
FROM j GROUP BY category;

-- ---------------------------------------------------------------------
--  L6.09 · A proper date dimension
--  sequence() + explode() replaces generate_series. dayofweek() is 1 = Sunday,
--  so it is shifted to ISO (1 = Monday). weekofyear() is already the ISO week.
--  ISO year = calendar year of the Thursday of the same week.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE mart.dim_date AS
WITH d AS (
  SELECT explode(sequence(DATE'2024-01-01', DATE'2026-12-31', INTERVAL 1 DAY)) AS the_date
), x AS (
  SELECT the_date,
         (dayofweek(the_date) + 5) % 7 + 1 AS iso_dow,
         year(the_date) - CASE WHEN month(the_date) < 4 THEN 1 ELSE 0 END AS fy
  FROM d
)
SELECT CAST(date_format(x.the_date, 'yyyyMMdd') AS INT) AS date_key,
       x.the_date,
       year(x.the_date) AS year,
       quarter(x.the_date) AS quarter,
       month(x.the_date) AS month,
       date_format(x.the_date, 'MMMM') AS month_name,
       year(date_add(x.the_date, 4 - x.iso_dow)) AS iso_year,
       weekofyear(x.the_date) AS iso_week,
       x.iso_dow,
       x.iso_dow IN (6, 7) AS is_weekend,
       h.holiday_date IS NOT NULL AS is_holiday,
       h.holiday_name,
       x.iso_dow <> 7 AND h.holiday_date IS NULL AS is_support_day,
       concat('FY', CAST(x.fy AS STRING), '-', right(CAST(x.fy + 1 AS STRING), 2)) AS fiscal_year,
       CAST((month(x.the_date) + 8) % 12 DIV 3 + 1 AS INT) AS fiscal_quarter
FROM x LEFT JOIN ref.holidays h ON h.holiday_date = x.the_date;

-- ---------------------------------------------------------------------
--  L6.10 · An idempotent incremental load
--  Delta MERGE supports WHEN NOT MATCHED BY SOURCE (Databricks Runtime 12.2+,
--  Delta Lake 2.3+), with an extra condition so only that day is deleted.
--  Delta does not enforce primary keys: the MERGE source must be unique per key.
--  The day is a session variable (Databricks Runtime 14.1+). In a notebook or
--  job you would pass it as a parameter instead.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS mart.daily_program_kpis (
  kpi_date     DATE          NOT NULL,
  program_id   SMALLINT      NOT NULL,
  leads        INT,
  enrolments   INT,
  bookings     DECIMAL(14,2),
  collections  DECIMAL(14,2),
  loaded_at    TIMESTAMP
) USING DELTA;

DECLARE OR REPLACE VARIABLE p_day DATE DEFAULT DATE'2026-06-01';

MERGE INTO mart.daily_program_kpis AS t
USING (
  SELECT p_day AS kpi_date, program_id,
         CAST(sum(leads) AS INT) AS leads, CAST(sum(enrolments) AS INT) AS enrolments,
         CAST(sum(bookings) AS DECIMAL(14,2)) AS bookings, CAST(sum(collections) AS DECIMAL(14,2)) AS collections
  FROM (
    SELECT l.program_id, count(*) AS leads, 0 AS enrolments, CAST(0 AS DECIMAL(14,2)) AS bookings, CAST(0 AS DECIMAL(14,2)) AS collections
    FROM crm.leads l
    WHERE NOT l.is_test AND to_date(l.created_at) = p_day
    GROUP BY l.program_id
    UNION ALL
    SELECT e.program_id, 0, count(*), coalesce(sum(e.net_fee) FILTER (WHERE e.status <> 'Refunded'), 0), 0
    FROM sales.enrolments e JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE NOT l.is_test AND to_date(e.enrolled_at) = p_day
    GROUP BY e.program_id
    UNION ALL
    SELECT e.program_id, 0, 0, 0, sum(p.amount)
    FROM fin.payments p
    JOIN sales.enrolments e ON e.enrolment_id = p.enrolment_id
    JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE NOT l.is_test AND p.status = 'Success' AND to_date(p.paid_at) = p_day
    GROUP BY e.program_id
  )
  GROUP BY program_id
  HAVING sum(leads) <> 0 OR sum(enrolments) <> 0 OR sum(bookings) <> 0 OR sum(collections) <> 0
) AS s
ON t.kpi_date = s.kpi_date AND t.program_id = s.program_id
WHEN MATCHED AND (t.leads <> s.leads OR t.enrolments <> s.enrolments
                  OR t.bookings <> s.bookings OR t.collections <> s.collections) THEN
  UPDATE SET leads = s.leads, enrolments = s.enrolments, bookings = s.bookings,
             collections = s.collections, loaded_at = current_timestamp()
WHEN NOT MATCHED THEN
  INSERT (kpi_date, program_id, leads, enrolments, bookings, collections, loaded_at)
  VALUES (s.kpi_date, s.program_id, s.leads, s.enrolments, s.bookings, s.collections, current_timestamp())
WHEN NOT MATCHED BY SOURCE AND t.kpi_date = p_day THEN
  DELETE;
