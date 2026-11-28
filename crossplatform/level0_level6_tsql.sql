/* =====================================================================
   LEARNOVA · Level 0 and Level 6 in T-SQL                 *** SPOILERS ***

   Target : SQL Server 2022+ / Azure SQL Database.
            Notes marked [Fabric] cover Microsoft Fabric Warehouse, which
            supports a subset of T-SQL. Check the current Microsoft docs.
   STATUS : written for reference and NOT executed (no SQL Server was
            available where this was written). The PostgreSQL solutions in
            04_solutions.sql are the tested ones; use this file to learn
            what changes between dialects, and expect to fix small things.

   Assumes the Learnova tables exist in SQL Server with the same schema
   and column names. Type mapping used here:
     text -> nvarchar(n)      jsonb -> nvarchar(max) holding JSON
     timestamp -> datetime2(0) boolean -> bit        numeric -> decimal(p,s)
     daterange -> two columns valid_from / valid_to (half-open)
   ===================================================================== */

IF SCHEMA_ID('landing') IS NULL EXEC ('CREATE SCHEMA landing');
IF SCHEMA_ID('util')    IS NULL EXEC ('CREATE SCHEMA util');
IF SCHEMA_ID('stg')     IS NULL EXEC ('CREATE SCHEMA stg');
IF SCHEMA_ID('core')    IS NULL EXEC ('CREATE SCHEMA core');
IF SCHEMA_ID('mart')    IS NULL EXEC ('CREATE SCHEMA mart');
IF SCHEMA_ID('etl')     IS NULL EXEC ('CREATE SCHEMA etl');
GO

/* ---------------------------------------------------------------------
   L0.01 · Land the partner lead files
   - BULK INSERT reads files on the SQL Server machine: put data\ where the
     server can read it and change @dir below.
   - Empty fields: without KEEPNULLS, BULK INSERT puts the column DEFAULT in
     an empty field. A DEFAULT of N'' therefore plays the role of
     PostgreSQL's FORCE_NOT_NULL.
   - Row order: loading into a heap with an IDENTITY column keeps file order
     in practice, but SQL Server does not guarantee it.
   - [Fabric] No BULK INSERT. Use COPY INTO from OneLake/ADLS (FILE_TYPE='CSV',
     FIRSTROW=2, FIELDTERMINATOR=';'...). COPY INTO gives you no line number,
     so add one before landing (Spark, or the source system).
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS landing.lead_import, landing.lead_stage;
CREATE TABLE landing.lead_stage (
    seq          bigint IDENTITY(1,1) NOT NULL,
    name         nvarchar(400) NOT NULL DEFAULT N'',
    email        nvarchar(400) NOT NULL DEFAULT N'',
    phone        nvarchar(100) NOT NULL DEFAULT N'',
    city         nvarchar(200) NOT NULL DEFAULT N'',
    signup_date  nvarchar(100) NOT NULL DEFAULT N'',
    program      nvarchar(200) NOT NULL DEFAULT N'',
    fee_quoted   nvarchar(100) NOT NULL DEFAULT N''
);
CREATE TABLE landing.lead_import (
    source_file nvarchar(200), row_in_file int,
    name nvarchar(400), email nvarchar(400), phone nvarchar(100), city nvarchar(200),
    signup_date nvarchar(100), program nvarchar(200), fee_quoted nvarchar(100)
);
GO
-- BULK INSERT maps file fields to columns by position, so load through views
-- that expose exactly the file's columns, in the file's order.
CREATE OR ALTER VIEW landing.lead_stage_std AS
    SELECT name, email, phone, city, signup_date, program, fee_quoted FROM landing.lead_stage;
GO
CREATE OR ALTER VIEW landing.lead_stage_webinar AS            -- that partner changed the column order
    SELECT email, phone, name, program, city, signup_date, fee_quoted FROM landing.lead_stage;
GO

DECLARE @dir nvarchar(400) = N'C:\learnova\data\partner_leads\';

TRUNCATE TABLE landing.lead_stage;
EXEC (N'BULK INSERT landing.lead_stage_std FROM ''' + @dir + N'partner_expo_2025_09.csv''
      WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDTERMINATOR = '','', ROWTERMINATOR = ''0x0a'', CODEPAGE = ''65001'')');
INSERT INTO landing.lead_import
SELECT N'partner_expo_2025_09.csv', ROW_NUMBER() OVER (ORDER BY seq), name, email, phone, city, signup_date, program, fee_quoted
FROM landing.lead_stage;

TRUNCATE TABLE landing.lead_stage;
EXEC (N'BULK INSERT landing.lead_stage_std FROM ''' + @dir + N'campus_drive_2025_11.csv''
      WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDTERMINATOR = '';'', ROWTERMINATOR = ''0x0d0a'', CODEPAGE = ''65001'')');
INSERT INTO landing.lead_import
SELECT N'campus_drive_2025_11.csv', ROW_NUMBER() OVER (ORDER BY seq), name, email, phone, city, signup_date, program, fee_quoted
FROM landing.lead_stage;

TRUNCATE TABLE landing.lead_stage;
EXEC (N'BULK INSERT landing.lead_stage_webinar FROM ''' + @dir + N'webinar_offline_2026_02.csv''
      WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDTERMINATOR = '','', ROWTERMINATOR = ''0x0a'', CODEPAGE = ''65001'')');
INSERT INTO landing.lead_import
SELECT N'webinar_offline_2026_02.csv', ROW_NUMBER() OVER (ORDER BY seq), name, email, phone, city, signup_date, program, fee_quoted
FROM landing.lead_stage;
GO

/* ---------------------------------------------------------------------
   L0.02 · 897 settlement files and a manifest
   BULK INSERT does not accept a variable as the file name, so loop over the
   manifest with a cursor and build each statement as dynamic SQL.
   [Fabric] OPENROWSET(BULK '.../settle_*.csv', FORMAT = 'CSV', HEADER_ROW = TRUE)
   with the filepath()/filename() functions reads the whole folder in one
   query, where your version supports it.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS landing.manifest, landing.gw_stage, landing.gateway_settlements, landing.file_audit;
CREATE TABLE landing.manifest (file_name nvarchar(200), record_count int, amount_paise_total decimal(20,0));
CREATE TABLE landing.gw_stage (
    seq bigint IDENTITY(1,1) NOT NULL,
    gateway_ref nvarchar(100), txn_time nvarchar(100), amount_paise nvarchar(50), status nvarchar(50), fee_paise nvarchar(50)
);
CREATE TABLE landing.gateway_settlements (
    file_name nvarchar(200), line_no int,
    gateway_ref nvarchar(100), txn_time nvarchar(100), amount_paise nvarchar(50), status nvarchar(50), fee_paise nvarchar(50)
);
GO
CREATE OR ALTER VIEW landing.gw_stage_v AS
    SELECT gateway_ref, txn_time, amount_paise, status, fee_paise FROM landing.gw_stage;
GO

DECLARE @dir nvarchar(400) = N'C:\learnova\data\gateway\';
DECLARE @f nvarchar(200), @sql nvarchar(max);

EXEC (N'BULK INSERT landing.manifest FROM ''' + @dir + N'_manifest.csv''
      WITH (FORMAT = ''CSV'', FIRSTROW = 2, ROWTERMINATOR = ''0x0a'', CODEPAGE = ''65001'')');

DECLARE files CURSOR LOCAL FAST_FORWARD FOR SELECT file_name FROM landing.manifest ORDER BY file_name;
OPEN files;
FETCH NEXT FROM files INTO @f;
WHILE @@FETCH_STATUS = 0
BEGIN
    TRUNCATE TABLE landing.gw_stage;                                    -- also resets the IDENTITY
    SET @sql = N'BULK INSERT landing.gw_stage_v FROM ''' + @dir + REPLACE(@f, N'''', N'''''') + N'''
                 WITH (FORMAT = ''CSV'', FIRSTROW = 2, ROWTERMINATOR = ''0x0a'', CODEPAGE = ''65001'')';
    EXEC sp_executesql @sql;
    INSERT INTO landing.gateway_settlements
    SELECT @f, ROW_NUMBER() OVER (ORDER BY seq), gateway_ref, txn_time, amount_paise, status, fee_paise
    FROM landing.gw_stage;
    FETCH NEXT FROM files INTO @f;
END
CLOSE files;
DEALLOCATE files;

SELECT m.file_name,
       m.record_count AS expected_lines,
       COUNT(g.file_name) AS loaded_lines,
       m.amount_paise_total AS expected_amount_paise,
       COALESCE(SUM(TRY_CAST(g.amount_paise AS decimal(20,0))), 0) AS loaded_amount_paise,
       CASE WHEN COUNT(g.file_name) = m.record_count
             AND COALESCE(SUM(TRY_CAST(g.amount_paise AS decimal(20,0))), 0) = m.amount_paise_total
            THEN 'OK' ELSE 'MISMATCH' END AS status
INTO landing.file_audit
FROM landing.manifest m
LEFT JOIN landing.gateway_settlements g ON g.file_name = m.file_name
GROUP BY m.file_name, m.record_count, m.amount_paise_total;
GO

/* ---------------------------------------------------------------------
   L0.03 · A change feed in JSON Lines
   OPENROWSET(... SINGLE_CLOB) reads the whole file as one value, and
   STRING_SPLIT(..., 1) (SQL Server 2022) splits it into numbered lines.
   OPENJSON returns SQL NULL for a JSON null, so the PostgreSQL trap
   (jsonb 'null' vs SQL NULL) does not exist here.
   SINGLE_CLOB uses the database code page; this file is pure ASCII, so it
   is safe. For UTF-8 text use a UTF-8 collation or SINGLE_NCLOB with UTF-16.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS landing.counsellor_cdc;
SELECT j.load_seq, j.lsn, j.op, j.commit_ts, j.counsellor_id, j.payload
INTO landing.counsellor_cdc
FROM OPENROWSET(BULK N'C:\learnova\data\hr\counsellor_cdc.jsonl', SINGLE_CLOB) AS f
CROSS APPLY STRING_SPLIT(f.BulkColumn, CHAR(10), 1) AS line
CROSS APPLY OPENJSON(line.value)
     WITH (load_seq bigint, lsn bigint, op char(1), commit_ts datetime2(0), counsellor_id int,
           payload nvarchar(max) AS JSON) AS j
WHERE LTRIM(RTRIM(line.value)) <> '';
GO

/* ---------------------------------------------------------------------
   L6.01 · A date parser that never throws
   No regex before SQL Server 2025, but LIKE character classes are enough
   to recognise each shape. TRY_CONVERT(date, 'yyyy-mm-dd', 23) returns NULL
   for impossible dates (DATEFROMPARTS would raise an error).
   [Fabric] If scalar functions are not available in your warehouse, put the
   same CASE logic in an inline table-valued function or a view.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION util.try_date (@p nvarchar(200))
RETURNS date
AS
BEGIN
    DECLARE @s nvarchar(200) = LTRIM(RTRIM(@p));
    DECLARE @y nvarchar(4), @m nvarchar(2), @d nvarchar(2), @mon nvarchar(3);
    IF @s IS NULL OR @s = N'' RETURN NULL;

    IF @s LIKE N'[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
       OR @s LIKE N'[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'
        SELECT @y = SUBSTRING(@s, 1, 4), @m = SUBSTRING(@s, 6, 2), @d = SUBSTRING(@s, 9, 2);
    ELSE IF @s LIKE N'[0-9][0-9]/[0-9][0-9]/[0-9][0-9][0-9][0-9]'
        SELECT @d = SUBSTRING(@s, 1, 2), @m = SUBSTRING(@s, 4, 2), @y = SUBSTRING(@s, 7, 4);
    ELSE IF @s LIKE N'[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
        SELECT @y = SUBSTRING(@s, 1, 4), @m = SUBSTRING(@s, 5, 2), @d = SUBSTRING(@s, 7, 2);
    ELSE IF @s LIKE N'[0-9][0-9]-[A-Za-z][A-Za-z][A-Za-z]-[0-9][0-9][0-9][0-9]'
        SELECT @d = SUBSTRING(@s, 1, 2), @mon = SUBSTRING(@s, 4, 3), @y = SUBSTRING(@s, 8, 4);
    ELSE IF @s LIKE N'[A-Za-z][A-Za-z][A-Za-z] [0-9][0-9], [0-9][0-9][0-9][0-9]'
        SELECT @mon = SUBSTRING(@s, 1, 3), @d = SUBSTRING(@s, 5, 2), @y = SUBSTRING(@s, 9, 4);
    ELSE
        RETURN NULL;

    IF @mon IS NOT NULL
        SET @m = CASE LOWER(@mon)
                   WHEN N'jan' THEN N'01' WHEN N'feb' THEN N'02' WHEN N'mar' THEN N'03' WHEN N'apr' THEN N'04'
                   WHEN N'may' THEN N'05' WHEN N'jun' THEN N'06' WHEN N'jul' THEN N'07' WHEN N'aug' THEN N'08'
                   WHEN N'sep' THEN N'09' WHEN N'oct' THEN N'10' WHEN N'nov' THEN N'11' WHEN N'dec' THEN N'12'
                 END;
    IF @m IS NULL RETURN NULL;
    RETURN TRY_CONVERT(date, @y + N'-' + @m + N'-' + @d, 23);
END;
GO

/* ---------------------------------------------------------------------
   L6.02 · A money parser for Indian formats
   Peel the string step by step instead of one regex. Note N'' literals:
   '₹' only survives in nvarchar (or a UTF-8 collation).
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION util.parse_inr (@p nvarchar(200))
RETURNS decimal(18,2)
AS
BEGIN
    DECLARE @s nvarchar(200) = LOWER(LTRIM(RTRIM(@p)));
    DECLARE @mult decimal(18,0) = 1;
    IF @s IS NULL OR @s IN (N'', N'na', N'n/a', N'tbd', N'-', N'null', N'nil') RETURN NULL;

    -- 1. one leading currency marker, then any spaces
    IF LEFT(@s, 1) = N'₹'          SET @s = SUBSTRING(@s, 2, 200);
    ELSE IF LEFT(@s, 3) = N'inr'   SET @s = SUBSTRING(@s, 4, 200);
    ELSE IF LEFT(@s, 3) = N'rs.'   SET @s = SUBSTRING(@s, 4, 200);
    ELSE IF LEFT(@s, 2) = N'rs'    SET @s = SUBSTRING(@s, 3, 200);
    SET @s = LTRIM(@s);
    -- 2. a trailing /-
    IF RIGHT(@s, 2) = N'/-' SET @s = RTRIM(LEFT(@s, LEN(@s) - 2));
    -- 3. a unit (longest first)
    IF RIGHT(@s, 5) = N'lakhs'     SELECT @mult = 100000, @s = LEFT(@s, LEN(@s) - 5);
    ELSE IF RIGHT(@s, 4) = N'lakh' SELECT @mult = 100000, @s = LEFT(@s, LEN(@s) - 4);
    ELSE IF RIGHT(@s, 1) = N'l'    SELECT @mult = 100000, @s = LEFT(@s, LEN(@s) - 1);
    ELSE IF RIGHT(@s, 1) = N'k'    SELECT @mult = 1000,   @s = LEFT(@s, LEN(@s) - 1);
    SET @s = RTRIM(@s);
    -- 4. what is left: a digit, then digits/commas, then optionally . and digits
    IF @s = N'' OR @s LIKE N'%[^0-9,.]%' OR LEFT(@s, 1) NOT LIKE N'[0-9]'
       OR @s LIKE N'%.%.%' OR @s LIKE N'%.' OR @s LIKE N'%.%,%'
        RETURN NULL;
    RETURN ROUND(TRY_CONVERT(decimal(20,4), REPLACE(@s, N',', N'')) * @mult, 2);
END;
GO

/* ---------------------------------------------------------------------
   Helper for L6.03: keep only the characters that match a LIKE class.
   An inline table-valued function: SQL Server expands it into the calling
   query, which is much faster than a scalar function with a WHILE loop.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION util.keep_chars (@s nvarchar(400), @class nvarchar(20))
RETURNS TABLE
AS RETURN
    WITH tally AS (
        SELECT a.x + 10 * b.y + 100 * c.z + 1 AS n
        FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS a(x)
        CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS b(y)
        CROSS JOIN (VALUES (0),(1),(2),(3)) AS c(z)
    )
    SELECT STRING_AGG(SUBSTRING(@s, n, 1), N'') WITHIN GROUP (ORDER BY n) AS kept
    FROM tally
    WHERE n <= LEN(@s) AND SUBSTRING(@s, n, 1) LIKE @class;
GO

/* ---------------------------------------------------------------------
   L6.03 · Clean the partner lead files
   T-SQL has no INITCAP: split on spaces (STRING_SPLIT with ordinal, SQL
   Server 2022) and glue the words back. Equivalent to PostgreSQL's initcap
   here only because the names contain nothing but letters and spaces.
   Whitespace runs are collapsed with the classic three-REPLACE trick.
   SQL Server does not promise to short-circuit AND, so every LEFT/RIGHT
   length is wrapped in NULLIF(..., 0): a negative length would raise an error.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS stg.lead_import;
WITH r AS (
    SELECT l.*, LTRIM(RTRIM(l.name)) AS n0, LOWER(LTRIM(RTRIM(l.email))) AS e0
    FROM raw.lead_import l
), n AS (
    SELECT r.*,
           CASE WHEN LOWER(n0) LIKE N'mrs.%' THEN LTRIM(SUBSTRING(n0, 5, 400))
                WHEN LOWER(n0) LIKE N'mrs %' THEN LTRIM(SUBSTRING(n0, 4, 400))
                WHEN LOWER(n0) LIKE N'mr.%' OR LOWER(n0) LIKE N'ms.%' OR LOWER(n0) LIKE N'dr.%' THEN LTRIM(SUBSTRING(n0, 4, 400))
                WHEN LOWER(n0) LIKE N'mr %' OR LOWER(n0) LIKE N'ms %' OR LOWER(n0) LIKE N'dr %' THEN LTRIM(SUBSTRING(n0, 3, 400))
                ELSE n0 END AS n1
    FROM r
), nn AS (
    SELECT n.*, REPLACE(REPLACE(REPLACE(n1, N' ', N' ' + NCHAR(7)), NCHAR(7) + N' ', N''), NCHAR(7), N'') AS n2
    FROM n
)
SELECT x.source_file, x.row_in_file,
       NULLIF(ic.full_name, N'') AS full_name,
       CASE WHEN LEN(x.e0) - LEN(REPLACE(x.e0, N'@', N'')) = 1
             AND CHARINDEX(N'@', x.e0) > 1
             AND LEFT(x.e0, NULLIF(CHARINDEX(N'@', x.e0), 0) - 1) NOT LIKE N'%[^a-z0-9._%+-]%'
             AND dom.d NOT LIKE N'%[^a-z0-9.-]%'
             AND CHARINDEX(N'.', REVERSE(dom.d)) > 2
             AND CHARINDEX(N'.', REVERSE(dom.d)) < LEN(dom.d)
             AND RIGHT(dom.d, NULLIF(CHARINDEX(N'.', REVERSE(dom.d)), 0) - 1) NOT LIKE N'%[^a-z]%'
            THEN x.e0 END AS email,
       CASE WHEN LEN(ph.kept) >= 10 AND RIGHT(ph.kept, 10) LIKE N'[6-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
            THEN RIGHT(ph.kept, 10) END AS phone,
       ca.city_id,
       util.try_date(x.signup_date) AS signup_date,
       (SELECT p.program_id
        FROM ref.programs p
        CROSS APPLY util.keep_chars(p.program_code, N'[A-Za-z]') AS pc
        CROSS APPLY util.keep_chars(p.program_name, N'[A-Za-z]') AS pn
        WHERE LOWER(pg.kept) IN (LOWER(pc.kept), LOWER(pn.kept))) AS program_id,
       util.parse_inr(x.fee_quoted) AS fee_quoted
INTO stg.lead_import
FROM nn AS x
CROSS APPLY (SELECT STRING_AGG(UPPER(LEFT(w.value, 1)) + LOWER(SUBSTRING(w.value, 2, 400)), N' ')
                    WITHIN GROUP (ORDER BY w.ordinal) AS full_name
             FROM STRING_SPLIT(x.n2, N' ', 1) AS w) AS ic
CROSS APPLY (SELECT SUBSTRING(x.e0, CHARINDEX(N'@', x.e0) + 1, 400) AS d) AS dom
CROSS APPLY util.keep_chars(x.phone, N'[0-9]') AS ph
CROSS APPLY util.keep_chars(x.program, N'[A-Za-z]') AS pg
LEFT JOIN ref.city_aliases ca ON ca.alias = LOWER(LTRIM(RTRIM(x.city)));
GO

/* ---------------------------------------------------------------------
   L6.04 · Deduplicate and match to the CRM
   DISTINCT ON -> ROW_NUMBER(). PARTITION BY treats NULLs as equal, like
   PostgreSQL. COLLATE Latin1_General_BIN2 is the equivalent of COLLATE "C".
   LATERAL -> OUTER APPLY.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS stg.lead_import_matched;
WITH ranked AS (
    SELECT s.*, ROW_NUMBER() OVER (PARTITION BY s.email, s.phone, s.signup_date, s.program_id
                                   ORDER BY s.source_file COLLATE Latin1_General_BIN2, s.row_in_file) AS rn
    FROM stg.lead_import s
)
SELECT k.source_file, k.row_in_file,
       COALESCE(em.lead_id, ph.lead_id) AS lead_id,
       CASE WHEN em.lead_id IS NOT NULL THEN 'email' WHEN ph.lead_id IS NOT NULL THEN 'phone' ELSE 'none' END AS match_type
INTO stg.lead_import_matched
FROM ranked k
OUTER APPLY (SELECT TOP (1) l.lead_id FROM crm.leads l
             WHERE l.is_test = 0 AND l.email = k.email
             ORDER BY l.created_at DESC, l.lead_id DESC) AS em
OUTER APPLY (SELECT TOP (1) l.lead_id FROM crm.leads l
             WHERE em.lead_id IS NULL AND l.is_test = 0 AND l.phone = k.phone
             ORDER BY l.created_at DESC, l.lead_id DESC) AS ph
WHERE k.rn = 1;
GO

/* ---------------------------------------------------------------------
   L6.05 · Replay a CDC feed
   OPENJSON ... WITH (...) extracts typed columns in one go.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS core.counsellor_current;
WITH ev AS (
    SELECT c.*, ROW_NUMBER() OVER (PARTITION BY c.lsn ORDER BY c.load_seq) AS dup
    FROM raw.counsellor_cdc c
), last_ev AS (
    SELECT ev.*, ROW_NUMBER() OVER (PARTITION BY ev.counsellor_id ORDER BY ev.lsn DESC) AS rk
    FROM ev WHERE ev.dup = 1
)
SELECT e.counsellor_id, j.full_name, j.email, j.role_level, j.team, j.manager_id, j.city_id, j.hired_on, j.exited_on
INTO core.counsellor_current
FROM last_ev e
CROSS APPLY OPENJSON(e.payload)
     WITH (full_name nvarchar(200), email nvarchar(200), role_level nvarchar(20), team nvarchar(20),
           manager_id int, city_id smallint, hired_on date, exited_on date) AS j
WHERE e.rk = 1 AND e.op <> 'D';
GO

/* ---------------------------------------------------------------------
   L6.06 · Slowly Changing Dimension, Type 2
   T-SQL cannot compare row constructors, so compare column by column.
   IS DISTINCT FROM needs SQL Server 2022 (older: write the NULL logic out).
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS core.dim_counsellor;
WITH ev AS (
    SELECT c.*, ROW_NUMBER() OVER (PARTITION BY c.lsn ORDER BY c.load_seq) AS dup
    FROM raw.counsellor_cdc c
), ev1 AS (
    SELECT * FROM ev WHERE dup = 1
), alive AS (
    SELECT counsellor_id FROM (
        SELECT counsellor_id, op, ROW_NUMBER() OVER (PARTITION BY counsellor_id ORDER BY lsn DESC) AS rk FROM ev1) x
    WHERE rk = 1 AND op <> 'D'
), t AS (
    SELECT e.counsellor_id, e.lsn, e.commit_ts, j.*
    FROM ev1 e
    JOIN alive a ON a.counsellor_id = e.counsellor_id
    CROSS APPLY OPENJSON(e.payload)
         WITH (full_name nvarchar(200), email nvarchar(200), role_level nvarchar(20), team nvarchar(20),
               manager_id int, city_id smallint, exited_on date) AS j
    WHERE e.op IN ('I', 'U')
), chg AS (
    SELECT t.*,
           CASE WHEN LAG(t.lsn) OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn) IS NULL THEN 1
                WHEN t.role_level IS DISTINCT FROM LAG(t.role_level) OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn)
                  OR t.team       IS DISTINCT FROM LAG(t.team)       OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn)
                  OR t.manager_id IS DISTINCT FROM LAG(t.manager_id) OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn)
                  OR t.city_id    IS DISTINCT FROM LAG(t.city_id)    OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn)
                  OR t.exited_on  IS DISTINCT FROM LAG(t.exited_on)  OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn)
                THEN 1 ELSE 0 END AS is_new,
           ROW_NUMBER() OVER (PARTITION BY t.counsellor_id ORDER BY t.lsn DESC) AS newest
    FROM t
), latest AS (
    SELECT counsellor_id, full_name, email FROM chg WHERE newest = 1
)
SELECT ROW_NUMBER() OVER (ORDER BY c.counsellor_id, c.commit_ts) AS counsellor_sk,
       c.counsellor_id, l.full_name, l.email, c.role_level, c.team, c.manager_id, c.city_id, c.exited_on,
       c.commit_ts AS valid_from,
       COALESCE(LEAD(c.commit_ts) OVER (PARTITION BY c.counsellor_id ORDER BY c.lsn), CAST('9999-12-31' AS datetime2(0))) AS valid_to,
       CAST(CASE WHEN LEAD(c.commit_ts) OVER (PARTITION BY c.counsellor_id ORDER BY c.lsn) IS NULL THEN 1 ELSE 0 END AS bit) AS is_current
INTO core.dim_counsellor
FROM chg c
JOIN latest l ON l.counsellor_id = c.counsellor_id
WHERE c.is_new = 1;
GO

/* ---------------------------------------------------------------------
   L6.07 · Point-in-time attribution
   No USING in T-SQL joins: COALESCE the key of a FULL JOIN yourself.
   --------------------------------------------------------------------- */
WITH e AS (
    SELECT e.counsellor_id, e.enrolled_at, e.net_fee
    FROM sales.enrolments e JOIN crm.leads l ON l.lead_id = e.lead_id
    WHERE l.is_test = 0 AND e.status <> 'Refunded'
      AND e.enrolled_at >= '2025-01-01' AND e.enrolled_at < '2026-01-01'
), at_sale AS (
    SELECT d.team, SUM(e.net_fee) AS b
    FROM e JOIN core.dim_counsellor d
      ON d.counsellor_id = e.counsellor_id AND e.enrolled_at >= d.valid_from AND e.enrolled_at < d.valid_to
    GROUP BY d.team
), cur AS (
    SELECT c.team, SUM(e.net_fee) AS b
    FROM e JOIN crm.counsellors c ON c.counsellor_id = e.counsellor_id
    GROUP BY c.team
)
SELECT COALESCE(a.team, c.team) AS team, COALESCE(a.b, 0) AS bookings_at_sale, COALESCE(c.b, 0) AS bookings_current_team
FROM at_sale a FULL JOIN cur c ON c.team = a.team;
GO

/* ---------------------------------------------------------------------
   L6.08 · Reconcile the payment gateway
   datetimeoffset understands both '...Z' and '...+05:30'. SWITCHOFFSET moves
   it to India time; casting to datetime2 then drops the offset.
   (Alternative: AT TIME ZONE 'India Standard Time', using Windows zone names.)
   [Fabric] datetimeoffset may not be available as a column type; using it
   inside an expression, as here, is the part to check.
   --------------------------------------------------------------------- */
WITH g AS (
    SELECT DISTINCT gateway_ref, status, txn_time, amount_paise FROM raw.gateway_settlements
), cap AS (
    SELECT gateway_ref,
           CAST(SWITCHOFFSET(CAST(txn_time AS datetimeoffset(0)), '+05:30') AS datetime2(0)) AS ts,
           CAST(amount_paise AS decimal(20,2)) / 100 AS amt
    FROM g WHERE status = 'captured'
), crm AS (
    SELECT gateway_ref, paid_at, amount FROM fin.payments WHERE status = 'Success' AND gateway_ref IS NOT NULL
), j AS (
    SELECT c.amount, c.paid_at, k.amt, k.ts,
           CASE WHEN c.gateway_ref IS NULL THEN 'MISSING_IN_CRM'
                WHEN k.gateway_ref IS NULL THEN 'MISSING_IN_GATEWAY'
                WHEN c.amount = k.amt THEN 'MATCHED' ELSE 'AMOUNT_MISMATCH' END AS category
    FROM crm c FULL JOIN cap k ON k.gateway_ref = c.gateway_ref
)
SELECT category, COUNT(*) AS txns, COALESCE(SUM(amount), 0) AS crm_amount, COALESCE(SUM(amt), 0) AS gateway_amount,
       SUM(CASE WHEN ts <> paid_at THEN 1 ELSE 0 END) AS time_mismatches   -- no FILTER clause in T-SQL
FROM j GROUP BY category;
GO

/* ---------------------------------------------------------------------
   L6.09 · A proper date dimension
   GENERATE_SERIES needs SQL Server 2022 (else: a tally like util.keep_chars).
   There is no ISO-year function: the ISO year is the calendar year of the
   Thursday of the same ISO week. The weekday formula below is independent
   of SET DATEFIRST. DATENAME(month, ...) follows SET LANGUAGE.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS mart.dim_date;
WITH d AS (
    SELECT DATEADD(day, value, CAST('2024-01-01' AS date)) AS the_date FROM GENERATE_SERIES(0, 1095)
), x AS (
    SELECT the_date,
           (DATEPART(weekday, the_date) + @@DATEFIRST - 2) % 7 + 1 AS iso_dow,
           YEAR(the_date) - CASE WHEN MONTH(the_date) < 4 THEN 1 ELSE 0 END AS fy
    FROM d
)
SELECT YEAR(x.the_date) * 10000 + MONTH(x.the_date) * 100 + DAY(x.the_date) AS date_key,
       x.the_date,
       YEAR(x.the_date) AS [year],
       DATEPART(quarter, x.the_date) AS [quarter],
       MONTH(x.the_date) AS [month],
       DATENAME(month, x.the_date) AS month_name,
       YEAR(DATEADD(day, 4 - x.iso_dow, x.the_date)) AS iso_year,
       DATEPART(iso_week, x.the_date) AS iso_week,
       x.iso_dow,
       CAST(CASE WHEN x.iso_dow IN (6, 7) THEN 1 ELSE 0 END AS bit) AS is_weekend,
       CAST(CASE WHEN h.holiday_date IS NOT NULL THEN 1 ELSE 0 END AS bit) AS is_holiday,
       h.holiday_name,
       CAST(CASE WHEN x.iso_dow <> 7 AND h.holiday_date IS NULL THEN 1 ELSE 0 END AS bit) AS is_support_day,
       CONCAT('FY', x.fy, '-', RIGHT(CAST(x.fy + 1 AS varchar(4)), 2)) AS fiscal_year,
       ((MONTH(x.the_date) + 8) % 12) / 3 + 1 AS fiscal_quarter
INTO mart.dim_date
FROM x LEFT JOIN ref.holidays h ON h.holiday_date = x.the_date;
ALTER TABLE mart.dim_date ALTER COLUMN date_key int NOT NULL;
ALTER TABLE mart.dim_date ADD CONSTRAINT pk_dim_date PRIMARY KEY (date_key);
-- [Fabric] constraints must be declared NONCLUSTERED ... NOT ENFORCED.
GO

/* ---------------------------------------------------------------------
   L6.10 · An idempotent incremental load
   SQL Server's MERGE supports WHEN NOT MATCHED BY SOURCE, so one statement
   inserts, updates and deletes. HOLDLOCK avoids the well-known race between
   two concurrent MERGEs on the same key.
   [Fabric] If MERGE is not available in your warehouse, do DELETE ... WHERE
   kpi_date = @day followed by INSERT ... SELECT, inside one transaction.
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS mart.daily_program_kpis;
CREATE TABLE mart.daily_program_kpis (
    kpi_date     date          NOT NULL,
    program_id   smallint      NOT NULL,
    leads        int           NOT NULL DEFAULT 0,
    enrolments   int           NOT NULL DEFAULT 0,
    bookings     decimal(14,2) NOT NULL DEFAULT 0,
    collections  decimal(14,2) NOT NULL DEFAULT 0,
    loaded_at    datetime2(3)  NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT pk_daily_program_kpis PRIMARY KEY (kpi_date, program_id)
);
GO
CREATE OR ALTER PROCEDURE etl.load_daily_kpis @day date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @next date = DATEADD(day, 1, @day);

    WITH src AS (
        SELECT program_id, SUM(leads) AS leads, SUM(enrolments) AS enrolments,
               SUM(bookings) AS bookings, SUM(collections) AS collections
        FROM (
            SELECT l.program_id, COUNT(*) AS leads, 0 AS enrolments,
                   CAST(0 AS decimal(14,2)) AS bookings, CAST(0 AS decimal(14,2)) AS collections
            FROM crm.leads l
            WHERE l.is_test = 0 AND l.created_at >= @day AND l.created_at < @next
            GROUP BY l.program_id
            UNION ALL
            SELECT e.program_id, 0, COUNT(*), SUM(CASE WHEN e.status <> 'Refunded' THEN e.net_fee ELSE 0 END), 0
            FROM sales.enrolments e JOIN crm.leads l ON l.lead_id = e.lead_id
            WHERE l.is_test = 0 AND e.enrolled_at >= @day AND e.enrolled_at < @next
            GROUP BY e.program_id
            UNION ALL
            SELECT e.program_id, 0, 0, 0, SUM(p.amount)
            FROM fin.payments p
            JOIN sales.enrolments e ON e.enrolment_id = p.enrolment_id
            JOIN crm.leads l ON l.lead_id = e.lead_id
            WHERE l.is_test = 0 AND p.status = 'Success' AND p.paid_at >= @day AND p.paid_at < @next
            GROUP BY e.program_id
        ) x
        GROUP BY program_id
        HAVING SUM(leads) <> 0 OR SUM(enrolments) <> 0 OR SUM(bookings) <> 0 OR SUM(collections) <> 0
    )
    MERGE mart.daily_program_kpis WITH (HOLDLOCK) AS t
    USING src AS s
       ON t.kpi_date = @day AND t.program_id = s.program_id
    WHEN MATCHED AND (t.leads <> s.leads OR t.enrolments <> s.enrolments
                      OR t.bookings <> s.bookings OR t.collections <> s.collections) THEN
        UPDATE SET leads = s.leads, enrolments = s.enrolments, bookings = s.bookings,
                   collections = s.collections, loaded_at = SYSUTCDATETIME()
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (kpi_date, program_id, leads, enrolments, bookings, collections)
        VALUES (@day, s.program_id, s.leads, s.enrolments, s.bookings, s.collections)
    WHEN NOT MATCHED BY SOURCE AND t.kpi_date = @day THEN
        DELETE;
END;
GO
-- EXEC etl.load_daily_kpis @day = '2026-06-01';
