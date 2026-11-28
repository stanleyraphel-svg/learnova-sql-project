# Porting Learnova SQL: PostgreSQL → T-SQL → Spark SQL

The challenges are written for PostgreSQL. The *ideas* (window functions, gaps and islands, SCD2, MERGE, control totals) are the same everywhere;
the *syntax* is not. This sheet maps every PostgreSQL feature the project uses to its closest equivalent in:

* **T-SQL**: SQL Server 2022 / Azure SQL Database. Microsoft Fabric Warehouse supports a subset of it (marked *Fabric?* where support is limited or has changed over time).
* **Spark SQL**: Databricks (Runtime 14+) and Microsoft Fabric Lakehouse notebooks (open-source Spark 3.4/3.5 with Delta Lake).

Worked examples: `level0_level6_tsql.sql` and `level0_level6_sparksql.sql` in this folder, covering Levels 0 and 6.
**Neither file has been run** on those platforms (only the PostgreSQL solutions are tested), and features marked with a version change often,
so check the current docs before relying on a line.

## Types

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `text` | `nvarchar(n)` / `nvarchar(max)` (use `N'...'` literals for `₹`) | `STRING` |
| `numeric(p,s)` | `decimal(p,s)` | `DECIMAL(p,s)` |
| `timestamp` | `datetime2(0)` | `TIMESTAMP_NTZ` (Spark 3.4+); plain `TIMESTAMP` is an instant shown in the session time zone |
| `timestamptz` | `datetimeoffset` (*Fabric?* as a column type) | `TIMESTAMP` |
| `boolean` | `bit`, and a predicate can't be a SELECT column: write `CASE WHEN ... THEN 1 ELSE 0 END` | `BOOLEAN` |
| `jsonb` | `nvarchar(max)` + `ISJSON()`; native `json` type in Azure SQL / SQL Server 2025 | `STRING` + JSON functions; `VARIANT` on newer Databricks |
| `text[]` | no arrays: a child table, a delimited string, or JSON | `ARRAY<STRING>` |
| `daterange`, `tsrange`, multiranges | two columns `[from, to)` | two columns `[from, to)` |
| generated column | computed column `AS (...) PERSISTED` | `GENERATED ALWAYS AS (...)` (Delta) |
| `GENERATED ALWAYS AS IDENTITY` | `IDENTITY(1,1)` | `GENERATED ALWAYS AS IDENTITY` (Delta) |

## Everyday syntax

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `x::int` | `CAST(x AS int)`, `TRY_CAST`, `TRY_CONVERT` | `CAST`, `try_cast`, `x::int` on Databricks |
| `count(*) FILTER (WHERE c)` | `SUM(CASE WHEN c THEN 1 ELSE 0 END)` | same as PostgreSQL, or `count_if(c)` |
| `DISTINCT ON (k) ... ORDER BY k, x` | `ROW_NUMBER() OVER (PARTITION BY k ORDER BY x) = 1` | same as T-SQL (Databricks also has `QUALIFY`) |
| `LIMIT n` | `TOP (n)` / `OFFSET ... FETCH` | `LIMIT n` |
| `LATERAL (... LIMIT 1)` | `CROSS APPLY` / `OUTER APPLY (SELECT TOP (1) ...)` | `LATERAL` subqueries on newer versions; or rank and keep rank 1 |
| `JOIN ... USING (k)` | not supported: `ON a.k = b.k`, `COALESCE` the key of a FULL JOIN | supported |
| `a IS DISTINCT FROM b` | supported from SQL Server 2022 | `NOT (a <=> b)`, or `IS DISTINCT FROM` |
| `(a, b) IS DISTINCT FROM (c, d)` | compare column by column | compare column by column |
| `WINDOW w AS (...)` | supported from SQL Server 2022 | supported |
| `generate_series(a, b, step)` | `GENERATE_SERIES(a, b)` (2022+, integers), or a tally table | `explode(sequence(a, b, INTERVAL 1 DAY))` |
| `WITH RECURSIVE` | `WITH` (no keyword), `OPTION (MAXRECURSION n)` | Recent Databricks runtimes support recursive CTEs; older ones need a loop |
| `CYCLE ... SET ... USING` | track the path yourself (string of ids) | track the path yourself (array of ids) |
| `string_agg(x, ',' ORDER BY y)` | `STRING_AGG(x, ',') WITHIN GROUP (ORDER BY y)` | `array_join(transform(array_sort(collect_list(struct(y, x))), s -> s.x), ',')`; `collect_list` alone does **not** guarantee order |
| `percentile_cont(0.5) WITHIN GROUP (ORDER BY x)` | only as a window function: `PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY x) OVER (PARTITION BY ...)` | `percentile(x, 0.5)`; Databricks also accepts the `WITHIN GROUP` form |
| `corr(y, x)`, `regr_slope(y, x)` | no built-ins: compute from `SUM`, `AVG`, `STDEV` | `corr`, `regr_slope` (Spark 3.4+) |
| `COLLATE "C"` (byte order) | `COLLATE Latin1_General_BIN2` | default string order is already binary |
| `ILIKE` | default collations are case-insensitive already | `ilike` (Spark 3.3+) |

## Dates and times

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `date_trunc('month', ts)::date` | `DATETRUNC(month, ts)` (2022+) or `DATEFROMPARTS(YEAR(ts), MONTH(ts), 1)` | `trunc(ts, 'MM')` (a date) or `date_trunc('MONTH', ts)` (a timestamp) |
| `ts + interval '24 hours'` | `DATEADD(hour, 24, ts)` | `ts + INTERVAL 24 HOURS` |
| `extract(epoch FROM b - a)` | `DATEDIFF_BIG(second, a, b)` | `timestampdiff(SECOND, a, b)` (Spark 3.3+) or `unix_timestamp(b) - unix_timestamp(a)` |
| `date2 - date1` (days) | `DATEDIFF(day, date1, date2)` | `datediff(date2, date1)` |
| `extract(isodow ...)` | `(DATEPART(weekday, d) + @@DATEFIRST - 2) % 7 + 1` | `(dayofweek(d) + 5) % 7 + 1` |
| `extract(week ...)`, `extract(isoyear ...)` | `DATEPART(iso_week, d)`; ISO year = year of that week's Thursday | `weekofyear(d)`; same Thursday trick |
| `to_char(d, 'FMMonth')` | `DATENAME(month, d)` (follows `SET LANGUAGE`) | `date_format(d, 'MMMM')` |
| `'2024-01-11T11:53:35Z'::timestamptz AT TIME ZONE 'Asia/Kolkata'` | `CAST(SWITCHOFFSET(CAST(s AS datetimeoffset), '+05:30') AS datetime2)` or `AT TIME ZONE 'India Standard Time'` (Windows zone names) | `SET TIME ZONE 'UTC'`, then `CAST(from_utc_timestamp(CAST(s AS TIMESTAMP), 'Asia/Kolkata') AS TIMESTAMP_NTZ)` |
| `make_date(y, m, d)` (raises on bad dates) | `DATEFROMPARTS` (raises) / `TRY_CONVERT(date, 'yyyy-mm-dd', 23)` (NULL) | `make_date` (raises in ANSI mode) / `try_cast('yyyy-mm-dd' AS DATE)` (NULL) |

## Text and regex

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `s ~ 'regex'`, `~*` | `LIKE` with character classes (`'[0-9][0-9]-%'`); SQL Server 2025 / Azure SQL add `REGEXP_LIKE` | `s RLIKE 'regex'` (Java regex); `(?i)` for case-insensitive |
| `regexp_replace(s, re, r, 'g')` | `REPLACE` chains, or `REGEXP_REPLACE` where available | `regexp_replace(s, re, r)` (always global) |
| `regexp_match(s, re)` | `SUBSTRING` + `CHARINDEX`/`PATINDEX` | `regexp_extract(s, re, group)` (returns `''` when there is no match) |
| regex word boundaries `\m` `\M` | no equivalent with `LIKE` | `\\b` (Java) |
| `btrim`, `initcap` | `TRIM` (2017+), no `INITCAP`: split, capitalise, `STRING_AGG` back | `trim`, `initcap` (capitalises after whitespace only) |
| backslashes in literals | no escaping | `'\\s'` means regex `\s` (Spark SQL literals treat `\` as an escape) |

## JSON

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `j ->> 'key'`, `j #>> '{a,b}'` | `JSON_VALUE(j, '$.key')`, `JSON_VALUE(j, '$.a.b')` | `get_json_object(j, '$.key')`; Databricks `j:a.b` |
| `j -> 'obj'` | `JSON_QUERY(j, '$.obj')` | `get_json_object(j, '$.obj')` (returns JSON text) |
| `j ? 'key'` | `JSON_PATH_EXISTS(j, '$.key')` (2022+) | `get_json_object(j, '$.key') IS NOT NULL`, or Databricks `j:key IS NOT NULL` |
| `j @> '{"k": "v"}'` | `JSON_VALUE(j, '$.k') = 'v'` | `get_json_object(j, '$.k') = 'v'` |
| typed extraction | `OPENJSON(j) WITH (col type '$.path', ...)` | `from_json(j, 'col TYPE, ...')` |
| `jsonb_build_object`, `jsonb_agg` | `FOR JSON PATH`; `JSON_OBJECT` (2022+); `JSON_ARRAYAGG` on Azure SQL / SQL Server 2025 | `to_json(named_struct(...))`, `to_json(collect_list(...))` |
| JSON `null` vs SQL NULL | `JSON_VALUE` / `OPENJSON` return SQL NULL | `get_json_object` returns SQL NULL |

## Loading files (Level 0)

| PostgreSQL | T-SQL | Spark SQL |
|---|---|---|
| `\copy` (client file) / `COPY ... FROM 'file'` (server file) | `BULK INSERT` / `OPENROWSET(BULK ...)` (server file); Fabric: `COPY INTO` from OneLake/ADLS | `read_files()` (Databricks), `spark.read.csv(...)`, `COPY INTO` (Databricks) |
| `FORCE_NOT_NULL (cols)` | column `DEFAULT N''` + no `KEEPNULLS` | `coalesce(col, '')`, or set the reader's `nullValue` |
| file name per row | dynamic SQL per file | `_metadata.file_name` |
| line number per row | `IDENTITY` staging column (file order in practice, not guaranteed) | none reliable; `monotonically_increasing_id()` in practice for small files |
| loop over many files | cursor + `sp_executesql` | a glob: `'.../settle_*.csv'` |

## Engine features (Level 7)

| PostgreSQL | T-SQL | Spark / Delta |
|---|---|---|
| B-tree, expression, partial, `INCLUDE` indexes | clustered / nonclustered, computed-column, filtered indexes, `INCLUDE`, columnstore | no indexes: partitioning, Z-ORDER or liquid clustering, data skipping statistics |
| GIN on `jsonb` | computed column on `JSON_VALUE` + index | not applicable |
| `PARTITION BY RANGE` | partition function + scheme | `PARTITIONED BY (col)`; liquid clustering |
| triggers | triggers (*Fabric?* not in Fabric Warehouse) | none: Delta Change Data Feed for "what changed" |
| row-level security policies | `CREATE SECURITY POLICY` + inline TVF predicate | Unity Catalog row filters / dynamic views |
| materialized view + `REFRESH ... CONCURRENTLY` | indexed views (always up to date, many restrictions) | Databricks materialized views; otherwise a table you rebuild |
| `MERGE` (15+; `WHEN NOT MATCHED BY SOURCE` from 17) | `MERGE` with `BY SOURCE`; add `WITH (HOLDLOCK)` for concurrency | Delta `MERGE INTO` with `WHEN NOT MATCHED BY SOURCE` |
| `FOR UPDATE SKIP LOCKED` | `WITH (UPDLOCK, READPAST, ROWLOCK)` | not applicable |
| `EXPLAIN (ANALYZE)` | actual execution plan, `SET STATISTICS IO, TIME ON` | `EXPLAIN FORMATTED`, the Spark UI / query profile |
