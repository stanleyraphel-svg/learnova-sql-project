-- =====================================================================
--  LEARNOVA  ·  File 02 — Seed data
--
--  Fully deterministic: no random(), no now(). Pseudo-randomness comes
--  from md5() so every install, on every OS and every Postgres 15+
--  version, produces byte-identical data. That is what lets the grader
--  check your answers with hashes.
--
--  Business "as of" date for the whole dataset: 2026-06-30 23:59:59.
--  Expect 1–3 minutes on a laptop.
-- =====================================================================
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
SET client_min_messages = warning;
SET search_path = public;

DROP SCHEMA IF EXISTS gen CASCADE;
CREATE SCHEMA gen;

-- uniform [0,1) from a salt + key, stable everywhere
CREATE FUNCTION gen.u(salt text, k bigint) RETURNS numeric
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$ SELECT ('x' || substr(md5(salt || ':' || k::text), 1, 8))::bit(32)::bigint / 4294967296.0 $$;

-- integer in [lo, hi]
CREATE FUNCTION gen.ri(salt text, k bigint, lo int, hi int) RETURNS int
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$ SELECT lo + floor(gen.u(salt, k) * (hi - lo + 1))::int $$;

-- element of an array
CREATE FUNCTION gen.pick(arr text[], salt text, k bigint) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$ SELECT arr[1 + floor(gen.u(salt, k) * cardinality(arr))::int] $$;

-- weighted element of an array
CREATE FUNCTION gen.wpick(arr text[], w numeric[], salt text, k bigint) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$
  SELECT x FROM (
     SELECT x, i, sum(wt) OVER (ORDER BY i) AS c, sum(wt) OVER () AS t
     FROM unnest(arr, w) WITH ORDINALITY AS z(x, wt, i)) s
  WHERE c > gen.u(salt, k) * t
  ORDER BY i LIMIT 1
$$;

-- approx standard normal (Irwin–Hall, 4 uniforms)
CREATE FUNCTION gen.n(salt text, k bigint) RETURNS numeric
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$ SELECT (gen.u(salt||'a',k)+gen.u(salt||'b',k)+gen.u(salt||'c',k)+gen.u(salt||'d',k) - 2) * 1.7320508 $$;

CREATE TABLE gen.cfg AS SELECT timestamp '2026-06-30 23:59:59' AS as_of, date '2026-06-30' AS as_of_date;

-- =====================================================================
--  REF
-- =====================================================================
INSERT INTO ref.cities VALUES
 (1,'Mumbai','Maharashtra',1),(2,'Delhi','Delhi',1),(3,'Bengaluru','Karnataka',1),(4,'Hyderabad','Telangana',1),
 (5,'Chennai','Tamil Nadu',1),(6,'Kolkata','West Bengal',1),(7,'Pune','Maharashtra',1),(8,'Ahmedabad','Gujarat',1),
 (9,'Jaipur','Rajasthan',2),(10,'Lucknow','Uttar Pradesh',2),(11,'Kochi','Kerala',2),(12,'Indore','Madhya Pradesh',2),
 (13,'Chandigarh','Chandigarh',2),(14,'Coimbatore','Tamil Nadu',2),(15,'Nagpur','Maharashtra',2),(16,'Bhopal','Madhya Pradesh',2),
 (17,'Surat','Gujarat',2),(18,'Vadodara','Gujarat',2),(19,'Visakhapatnam','Andhra Pradesh',2),(20,'Patna','Bihar',2),
 (21,'Noida','Uttar Pradesh',2),(22,'Gurugram','Haryana',2),(23,'Mysuru','Karnataka',3),(24,'Ranchi','Jharkhand',3),
 (25,'Dehradun','Uttarakhand',3),(26,'Guwahati','Assam',3),(27,'Raipur','Chhattisgarh',3),(28,'Madurai','Tamil Nadu',3),
 (29,'Nashik','Maharashtra',3),(30,'Udaipur','Rajasthan',3);

INSERT INTO ref.city_aliases
SELECT lower(city), city_id FROM ref.cities
UNION ALL SELECT * FROM (VALUES
 ('bombay',1::smallint),('new delhi',2),('ncr',2),('bangalore',3),('blr',3),('bengalore',3),('hyd',4),('secunderabad',4),
 ('madras',5),('calcutta',6),('poona',7),('amdavad',8),('pink city',9),('cochin',11),('ernakulam',11),('baroda',18),
 ('vizag',19),('gurgaon',22),('mysore',23),('bengaluru urban',3)) v;

INSERT INTO ref.programs VALUES
 (1,'DS','Data Science','DA',40,'2019-06-01',NULL),
 (2,'ML','Machine Learning & AI','DA',44,'2020-01-15',NULL),
 (3,'GAI','Generative AI','DA',24,'2025-01-15',NULL),
 (4,'DE','Data Engineering','DA',32,'2021-07-01',NULL),
 (5,'BA','Business Analytics','DA',28,'2020-09-01',NULL),
 (6,'FSD','Full Stack Development','TE',48,'2019-06-01',NULL),
 (7,'CC','Cloud Computing','TE',30,'2021-03-01',NULL),
 (8,'CS','Cybersecurity','TE',36,'2021-11-01',NULL),
 (9,'DVO','DevOps','TE',26,'2020-05-01','2025-06-30'),
 (10,'MBA','Online MBA','BU',52,'2019-06-01',NULL),
 (11,'PM','Product Management','BU',24,'2020-02-01',NULL),
 (12,'DM','Digital Marketing','BU',20,'2019-06-01',NULL),
 (13,'UX','UX Design','BU',22,'2022-04-01',NULL);

CREATE TABLE gen.base_price(program_id smallint, p numeric);
INSERT INTO gen.base_price VALUES (1,300000),(2,350000),(3,180000),(4,250000),(5,160000),(6,280000),(7,190000),
 (8,220000),(9,150000),(10,450000),(11,170000),(12,120000),(13,140000);

INSERT INTO ref.program_prices
SELECT b.program_id, daterange(v.f, v.t, '[)'),
       round(b.p * CASE WHEN b.program_id = 9 AND v.k >= 2 THEN 0.90
                        WHEN b.program_id = 12 AND v.k = 3 THEN 1.00 * 1.08      -- DM skipped the 2026 hike
                        ELSE power(1.08::numeric, (v.k >= 2)::int) * power(1.05::numeric, (v.k >= 3)::int) END / 1000) * 1000
FROM gen.base_price b
CROSS JOIN (VALUES (1, date '2019-01-01', date '2025-01-01'),
                   (2, date '2025-01-01', date '2026-01-01'),
                   (3, date '2026-01-01', NULL::date)) v(k, f, t)
WHERE NOT (b.program_id = 3 AND v.k = 1)                       -- GAI launched in 2025
  AND NOT (b.program_id = 9 AND v.k = 3);                      -- DVO retired
UPDATE ref.program_prices SET valid_during = daterange('2025-01-15','2026-01-01','[)')
 WHERE program_id = 3 AND lower(valid_during) = '2025-01-01';
UPDATE ref.program_prices SET valid_during = daterange('2025-01-01','2025-07-01','[)')
 WHERE program_id = 9 AND lower(valid_during) = '2025-01-01';

INSERT INTO ref.holidays VALUES
 ('2024-01-26','Republic Day'),('2024-03-25','Holi'),('2024-08-15','Independence Day'),('2024-10-02','Gandhi Jayanti'),
 ('2024-10-31','Diwali'),('2024-11-01','Diwali (Day 2)'),('2024-12-25','Christmas'),
 ('2025-01-26','Republic Day'),('2025-03-14','Holi'),('2025-08-15','Independence Day'),('2025-10-02','Gandhi Jayanti'),
 ('2025-10-20','Diwali'),('2025-10-21','Diwali (Day 2)'),('2025-12-25','Christmas'),
 ('2026-01-26','Republic Day'),('2026-03-04','Holi'),('2026-08-15','Independence Day'),('2026-10-02','Gandhi Jayanti'),
 ('2026-11-08','Diwali'),('2026-11-09','Diwali (Day 2)'),('2026-12-25','Christmas');

CREATE TABLE gen.first_names(i int, v text);
INSERT INTO gen.first_names SELECT i, v FROM unnest(ARRAY[
 'Aarav','Vivaan','Aditya','Vihaan','Arjun','Sai','Reyansh','Ayaan','Krishna','Ishaan','Rohan','Kabir','Aniket','Rahul','Siddharth',
 'Karan','Nikhil','Varun','Manish','Pranav','Harsh','Yash','Tushar','Gaurav','Abhishek','Saurabh','Deepak','Vikram','Rajesh','Imran',
 'Aanya','Diya','Saanvi','Ananya','Pari','Myra','Aadhya','Kiara','Ishita','Riya','Sneha','Pooja','Neha','Priya','Kavya','Meera',
 'Anjali','Shreya','Nandini','Divya','Tanvi','Sakshi','Aditi','Bhavna','Ritu','Swati','Fatima','Zoya','Simran','Harpreet'
]) WITH ORDINALITY t(v, i);
CREATE TABLE gen.last_names(i int, v text);
INSERT INTO gen.last_names SELECT i, v FROM unnest(ARRAY[
 'Sharma','Verma','Patel','Shah','Iyer','Nair','Reddy','Rao','Gupta','Agarwal','Mehta','Desai','Joshi','Kulkarni','Patil',
 'Singh','Kaur','Gill','Chopra','Malhotra','Kapoor','Bose','Banerjee','Chatterjee','Das','Mukherjee','Menon','Pillai','Khan','Ansari',
 'Mishra','Tiwari','Pandey','Yadav','Jain','Saxena','Bhatt','Naidu','Krishnan','Fernandes'
]) WITH ORDINALITY t(v, i);

-- =====================================================================
--  COUNSELLORS + their full history (later emitted as CDC)
-- =====================================================================
CREATE TABLE gen.c_base AS
WITH ids AS (SELECT generate_series(1, 61) AS id)
SELECT id,
       (SELECT v FROM gen.first_names WHERE i = 1 + (id * 7) % 60) || ' ' ||
       (SELECT v FROM gen.last_names  WHERE i = 1 + (id * 11) % 40) AS full_name,
       CASE WHEN id = 1 THEN 'Head' WHEN id <= 4 THEN 'Manager' WHEN id <= 13 THEN 'Team Lead'
            WHEN gen.u('lvl', id) < 0.35 THEN 'Senior' ELSE 'Associate' END AS level0,
       CASE WHEN id = 1 THEN 'HQ'
            WHEN id <= 4 THEN (ARRAY['DA','TE','BU'])[id - 1]
            WHEN id <= 13 THEN (ARRAY['DA','TE','BU'])[1 + (id - 5) / 3] || '-' || (1 + (id - 5) % 3)
            ELSE (ARRAY['DA','TE','BU'])[1 + ((id - 14) % 9) / 3] || '-' || (1 + ((id - 14) % 9) % 3) END AS team0,
       (1 + floor(gen.u('city', id) * 8))::smallint AS city0,
       CASE WHEN id = 1 THEN date '2019-04-01'
            WHEN id <= 4 THEN date '2020-01-06' + gen.ri('h', id, 0, 300)
            WHEN id <= 49 THEN date '2021-01-04' + gen.ri('h', id, 0, 1090)
            ELSE date '2024-03-01' + gen.ri('h', id, 0, 640) END AS hired_on
FROM ids;

-- change events for front-line counsellors (14..61)
CREATE TABLE gen.c_evt AS
SELECT id,
       CASE WHEN gen.u('xfer', id) < 0.25 THEN greatest(hired_on + 60, date '2024-02-01') + gen.ri('xd', id, 0, 780) END AS xfer_on,
       CASE WHEN level0 = 'Associate' AND gen.u('promo', id) < 0.35
            THEN greatest(hired_on + 180, date '2024-01-15') + gen.ri('pd', id, 0, 700) END AS promo_on,
       CASE WHEN gen.u('exit', id) < 0.22 THEN greatest(hired_on + 150, date '2024-03-01') + gen.ri('ed', id, 0, 820) END AS exit_on,
       CASE WHEN gen.u('reloc', id) < 0.10 THEN greatest(hired_on + 90, date '2024-04-01') + gen.ri('rd', id, 0, 700) END AS reloc_on
FROM gen.c_base WHERE id >= 14;
UPDATE gen.c_evt SET xfer_on  = NULL WHERE xfer_on  > date '2026-06-25';
UPDATE gen.c_evt SET promo_on = NULL WHERE promo_on > date '2026-06-25';
UPDATE gen.c_evt SET exit_on  = NULL WHERE exit_on  > date '2026-06-25';
UPDATE gen.c_evt SET reloc_on = NULL WHERE reloc_on > date '2026-06-25';
UPDATE gen.c_evt SET xfer_on  = NULL WHERE xfer_on  >= exit_on;
UPDATE gen.c_evt SET promo_on = NULL WHERE promo_on >= exit_on;
UPDATE gen.c_evt SET reloc_on = NULL WHERE reloc_on >= exit_on;
-- TL of DA-3 (id 7) leaves on 2025-09-30; a DA-3 associate with no other events is promoted to Team Lead on 2025-10-01
INSERT INTO gen.c_evt VALUES (7, NULL, NULL, date '2025-09-30', NULL);
CREATE TABLE gen.c_newtl AS
SELECT b.id FROM gen.c_base b JOIN gen.c_evt e USING (id)
WHERE b.team0 = 'DA-3' AND b.hired_on < '2024-01-01' AND e.xfer_on IS NULL AND e.promo_on IS NULL AND e.exit_on IS NULL
ORDER BY b.id LIMIT 1;

-- transfer target team: other team in same vertical (75%) or another vertical (25%)
CREATE TABLE gen.c_xfer AS
SELECT b.id,
  CASE WHEN gen.u('xv', b.id) < 0.25
       THEN (ARRAY['DA','TE','BU'])[1 + ((array_position(ARRAY['DA','TE','BU'], split_part(b.team0,'-',1)) ) % 3)] || '-' || (1 + (b.id % 3))
       ELSE split_part(b.team0,'-',1) || '-' || (1 + (split_part(b.team0,'-',2)::int % 3)) END AS team1
FROM gen.c_base b JOIN gen.c_evt e USING (id) WHERE e.xfer_on IS NOT NULL;

-- state of a counsellor on a given date
CREATE FUNCTION gen.c_state(p_id int, d date) RETURNS jsonb LANGUAGE sql STABLE AS $$
WITH b AS (SELECT * FROM gen.c_base WHERE id = p_id),
     e AS (SELECT * FROM gen.c_evt  WHERE id = p_id),
     x AS (SELECT team1 FROM gen.c_xfer WHERE id = p_id),
     t AS (
       SELECT b.full_name, b.hired_on,
         CASE WHEN p_id = (SELECT id FROM gen.c_newtl) AND d >= '2025-10-01' THEN 'Team Lead'
              WHEN e.promo_on IS NOT NULL AND d >= e.promo_on THEN 'Senior'
              ELSE b.level0 END AS role_level,
         CASE WHEN e.xfer_on IS NOT NULL AND d >= e.xfer_on THEN (SELECT team1 FROM x) ELSE b.team0 END AS team,
         CASE WHEN e.reloc_on IS NOT NULL AND d >= e.reloc_on THEN (1 + floor(gen.u('city2', p_id) * 30))::smallint ELSE b.city0 END AS city_id,
         CASE WHEN e.exit_on IS NOT NULL AND d >= e.exit_on THEN e.exit_on END AS exited_on
       FROM b LEFT JOIN e ON true)
SELECT jsonb_build_object(
   'counsellor_id', p_id,
   'full_name', t.full_name,
   'email', lower(replace(t.full_name, ' ', '.')) || '.' || p_id ||
            CASE WHEN d >= '2025-04-01' THEN '@learnova.com' ELSE '@learnova.in' END,
   'role_level', t.role_level,
   'team', t.team,
   'manager_id',
     CASE WHEN p_id = 1 THEN NULL
          WHEN t.role_level = 'Manager' THEN 1
          WHEN t.role_level = 'Team Lead' THEN 1 + array_position(ARRAY['DA','TE','BU'], split_part(t.team,'-',1))
          WHEN t.team = 'DA-3' AND d >= '2025-10-01' THEN (SELECT id FROM gen.c_newtl)
          ELSE 5 + (array_position(ARRAY['DA','TE','BU'], split_part(t.team,'-',1)) - 1) * 3 + split_part(t.team,'-',2)::int - 1 END,
   'city_id', t.city_id,
   'hired_on', t.hired_on,
   'exited_on', t.exited_on)
FROM t
$$;

-- version boundaries per counsellor
CREATE TABLE gen.c_bound AS
SELECT DISTINCT id, d FROM (
  SELECT id, hired_on AS d FROM gen.c_base
  UNION ALL SELECT id, xfer_on  FROM gen.c_evt
  UNION ALL SELECT id, promo_on FROM gen.c_evt
  UNION ALL SELECT id, exit_on  FROM gen.c_evt
  UNION ALL SELECT id, reloc_on FROM gen.c_evt
  UNION ALL SELECT id, date '2025-04-01' FROM gen.c_base
  UNION ALL SELECT id, date '2025-10-01' FROM gen.c_base
) s
WHERE d IS NOT NULL;
DELETE FROM gen.c_bound bd USING gen.c_base b WHERE b.id = bd.id AND bd.d < b.hired_on;
DELETE FROM gen.c_bound bd USING gen.c_evt e WHERE e.id = bd.id AND e.exit_on IS NOT NULL AND bd.d > e.exit_on;

CREATE TABLE gen.c_ver AS
WITH s AS (SELECT id, d, gen.c_state(id, d) AS st FROM gen.c_bound),
     c AS (SELECT *, lag(st) OVER (PARTITION BY id ORDER BY d) AS prev FROM s)
SELECT id, d, st FROM c WHERE prev IS DISTINCT FROM st;

-- SCD2-style helper used by the generator (vertical / level validity windows)
CREATE TABLE gen.c_window AS
SELECT id, d AS valid_from,
       coalesce(lead(d) OVER (PARTITION BY id ORDER BY d), date '2100-01-01') AS valid_to,
       st->>'role_level' AS role_level, split_part(st->>'team','-',1) AS vertical, st->>'team' AS team,
       (st->>'manager_id')::int AS manager_id, (st->>'exited_on')::date AS exited_on
FROM gen.c_ver;
UPDATE gen.c_window SET valid_to = exited_on WHERE exited_on IS NOT NULL;
CREATE TABLE gen.c_exit AS SELECT id, exit_on FROM gen.c_evt;

-- current state
INSERT INTO crm.counsellors (counsellor_id, full_name, email, role_level, team, manager_id, city_id, hired_on, exited_on)
SELECT DISTINCT ON (id) id, st->>'full_name', st->>'email', st->>'role_level', st->>'team',
       NULL, (st->>'city_id')::smallint, (st->>'hired_on')::date, (st->>'exited_on')::date
FROM gen.c_ver ORDER BY id, d DESC;
UPDATE crm.counsellors c SET manager_id = (v.st->>'manager_id')::int
FROM (SELECT DISTINCT ON (id) id, st FROM gen.c_ver ORDER BY id, d DESC) v WHERE v.id = c.counsellor_id;

-- =====================================================================
--  LEADS
-- =====================================================================
CREATE TABLE gen.days AS
SELECT d::date AS d,
  CASE WHEN d BETWEEN '2025-08-14' AND '2025-08-16' THEN 0            -- CRM outage: no leads captured
  ELSE round( 46 * power(1.025::numeric, ((extract(year from d)-2024)*12 + extract(month from d)-1))
           * (CASE extract(month from d) WHEN 1 THEN 1.20 WHEN 4 THEN 1.10 WHEN 5 THEN 1.12 WHEN 7 THEN 1.18
                                          WHEN 10 THEN 0.85 WHEN 11 THEN 0.88 WHEN 12 THEN 0.80 ELSE 1 END)
           * (CASE extract(isodow from d) WHEN 7 THEN 0.70 WHEN 6 THEN 0.85 WHEN 1 THEN 1.15 ELSE 1 END)
           * (0.80 + 0.40 * gen.u('day', (d::date - date '2024-01-01'))) )::int END AS n
FROM generate_series(date '2024-01-01', date '2026-06-30', interval '1 day') d;

CREATE TABLE gen.l0 AS
SELECT row_number() OVER (ORDER BY ts, k) AS lead_id, ts, k
FROM (
  SELECT (d.d + make_interval(secs =>
           (CASE WHEN h < 0.04 THEN 7*3600 + h/0.04*3*3600        -- 07-10
                 WHEN h < 0.55 THEN 10*3600 + (h-0.04)/0.51*9*3600 -- 10-19
                 WHEN h < 0.93 THEN 19*3600 + (h-0.55)/0.38*4*3600 -- 19-23
                 ELSE (h-0.93)/0.07*7*3600 END)::int))::timestamp AS ts,   -- 00-07
         (d.d - date '2024-01-01') * 1000 + s AS k
  FROM gen.days d
  CROSS JOIN LATERAL generate_series(1, d.n) s
  CROSS JOIN LATERAL (SELECT gen.u('hour', (d.d - date '2024-01-01') * 1000 + s) AS h) hh
) x;

CREATE TABLE gen.l1 AS
SELECT l.lead_id, l.ts AS created_at,
  gen.wpick(ARRAY['Google Ads','Meta Ads','Organic','Referral','Webinar','Partner','Affiliate'],
            ARRAY[30,25,18,8,9,5,5]::numeric[], 'src', l.lead_id) AS source,
  gen.wpick(ARRAY['1','2','3','4','5','6','7','8','9','10','11','12','13'],
            ARRAY[16,11, CASE WHEN l.ts >= '2025-01-15' THEN 14 ELSE 0 END, 8, 7, 12, 6, 6,
                  CASE WHEN l.ts < '2025-05-15' THEN 4 ELSE 0 END, 7, 6, 5, 4]::numeric[], 'prog', l.lead_id)::smallint AS program_id,
  gen.wpick(ARRAY(SELECT city_id::text FROM ref.cities ORDER BY city_id),
            ARRAY(SELECT CASE tier WHEN 1 THEN 6 WHEN 2 THEN 2 ELSE 1 END::numeric FROM ref.cities ORDER BY city_id),
            'city', l.lead_id)::smallint AS city_id,
  gen.ri('fn', l.lead_id, 1, 60) AS fn, gen.ri('ln', l.lead_id, 1, 40) AS ln
FROM gen.l0 l;

-- people: ~5% of sign-ups are repeat sign-ups of an earlier person (same email, same phone, or both)
CREATE TABLE gen.l2 AS
SELECT l.*,
  CASE WHEN l.lead_id > 500 AND gen.u('dup', l.lead_id) < 0.05
       THEN l.lead_id - gen.ri('dupback', l.lead_id, 1, least(6000, l.lead_id - 1)::int) END AS dup_of,
  gen.wpick(ARRAY['email','phone','both'], ARRAY[45,40,15]::numeric[], 'duptype', l.lead_id) AS dup_type
FROM gen.l1 l;

CREATE TABLE gen.l3 AS
SELECT l.lead_id, l.created_at, l.source, l.program_id, l.city_id, l.dup_of, l.dup_type,
  f.v || ' ' || s.v AS full_name,
  lower(f.v) || CASE WHEN gen.u('sep', l.lead_id) < 0.5 THEN '.' ELSE '' END || lower(s.v)
     || (gen.ri('en', l.lead_id, 1, 9999))::text
     || '@' || gen.wpick(ARRAY['gmail.com','yahoo.co.in','outlook.com','hotmail.com','rediffmail.com','icloud.com'],
                         ARRAY[62,12,10,6,5,5]::numeric[], 'dom', l.lead_id) AS email0,
  (gen.ri('p1', l.lead_id, 6, 9))::text || lpad((gen.ri('p2', l.lead_id, 0, 999999999))::text, 9, '0') AS phone0
FROM gen.l2 l
JOIN gen.first_names f ON f.i = l.fn
JOIN gen.last_names  s ON s.i = l.ln;

-- resolve repeat sign-ups iteratively so chains (A->B->C) inherit correctly
CREATE TABLE gen.l4 AS SELECT lead_id, full_name, email0 AS email, phone0 AS phone FROM gen.l3;
CREATE UNIQUE INDEX ON gen.l4(lead_id);
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT lead_id, dup_of, dup_type FROM gen.l3 WHERE dup_of IS NOT NULL ORDER BY lead_id LOOP
    UPDATE gen.l4 t SET
      full_name = s.full_name,
      email = CASE WHEN r.dup_type IN ('email','both') THEN s.email ELSE t.email END,
      phone = CASE WHEN r.dup_type IN ('phone','both') THEN s.phone ELSE t.phone END
    FROM gen.l4 s WHERE s.lead_id = r.dup_of AND t.lead_id = r.lead_id;
  END LOOP;
END $$;

-- counsellor assignment: active front-line counsellor of the program's vertical, not leaving within 120 days
CREATE TABLE gen.l5 AS
SELECT l.*, p.vertical,
  (SELECT (array_agg(w.id ORDER BY w.id))[1 + floor(gen.u('asg', l.lead_id) * count(*))::int]
   FROM gen.c_window w LEFT JOIN gen.c_exit x ON x.id = w.id
   WHERE w.vertical = p.vertical AND w.role_level IN ('Associate','Senior')
     AND l.created_at::date >= w.valid_from AND l.created_at::date < w.valid_to
     AND (x.exit_on IS NULL OR x.exit_on > l.created_at::date + 120)) AS counsellor_id
FROM gen.l3 l JOIN ref.programs p USING (program_id);

-- =====================================================================
--  COHORTS
-- =====================================================================
INSERT INTO lms.cohorts
SELECT row_number() OVER (ORDER BY s.start_date, s.program_id)::int,
       s.program_id, s.code || '-' || to_char(s.start_date, 'YYMM'), s.start_date,
       s.start_date + s.duration_weeks * 7 - 1,
       gen.ri('cap', s.program_id * 10000 + extract(year from s.start_date)::int * 12 + extract(month from s.start_date)::int, 10, 120)
FROM (
  SELECT p.program_id, p.program_code AS code, p.duration_weeks,
         m10 + ((8 - extract(isodow from m10)::int) % 7) AS start_date
  FROM ref.programs p
  CROSS JOIN LATERAL (SELECT (date_trunc('month', g) + interval '9 days')::date AS m10
                      FROM generate_series(date '2024-02-01', date '2026-11-01', interval '1 month') g) mm
  WHERE (p.program_id IN (1,2,3,4,6) OR extract(month from m10)::int % 2 = 0)
) s
JOIN ref.programs p USING (program_id)
WHERE s.start_date >= p.launched_on + 14
  AND (p.retired_on IS NULL OR s.start_date <= p.retired_on);

-- =====================================================================
--  FUNNEL
-- =====================================================================
CREATE TABLE gen.f0 AS
SELECT l.lead_id, l.created_at AS t0, l.program_id, l.counsellor_id, l.source,
  least(1.6, (CASE l.source WHEN 'Referral' THEN 1.45 WHEN 'Webinar' THEN 1.2 WHEN 'Organic' THEN 1.1 WHEN 'Partner' THEN 1.0
                            WHEN 'Google Ads' THEN 0.95 WHEN 'Meta Ads' THEN 0.85 ELSE 0.7 END)
           * (0.75 + 0.5 * gen.u('skill', l.counsellor_id))
           * (CASE l.program_id WHEN 10 THEN 0.85 WHEN 3 THEN 1.1 ELSE 1 END)
           * (CASE WHEN l.created_at >= '2026-01-01' THEN 1.02 ELSE 1 END)) AS f
FROM gen.l5 l;

CREATE TABLE gen.f1 AS
SELECT lead_id, t0, program_id, counsellor_id, source,
  CASE WHEN gen.u('s1', lead_id) >= 0.82 THEN 0
       WHEN gen.u('s2', lead_id) >= least(0.95, 0.50 * f) THEN 1
       WHEN gen.u('s3', lead_id) >= least(0.95, 0.50 * f) THEN 2
       WHEN gen.u('s4', lead_id) >= least(0.95, 0.50 * f) THEN 3
       WHEN gen.u('s5', lead_id) >= 0.70 THEN 4
       WHEN gen.u('s6', lead_id) >= 0.80 THEN 5
       ELSE 6 END AS depth,
  gen.u('skipdemo', lead_id) < 0.12 AS skip_demo,
  t0 + make_interval(mins => gen.ri('d1', lead_id, 10, 2880)) AS t1
FROM gen.f0;

CREATE TABLE gen.f2 AS
SELECT f.*,
  t1 + make_interval(mins => gen.ri('d2', lead_id, 1440, 8640))  AS t2
FROM gen.f1 f;
ALTER TABLE gen.f2 ADD t3 timestamp, ADD t4 timestamp, ADD t5 timestamp, ADD t6 timestamp;
UPDATE gen.f2 SET t3 = t2 + make_interval(mins => gen.ri('d3', lead_id, 1440, 14400));
UPDATE gen.f2 SET t4 = t3 + make_interval(mins => gen.ri('d4', lead_id, 1440, 11520));
UPDATE gen.f2 SET t5 = t4 + make_interval(mins => gen.ri('d5', lead_id, 30, 5760));
UPDATE gen.f2 SET t6 = t5 + make_interval(mins => gen.ri('d6', lead_id, 5, 4320));

-- a lead can only enrol if a cohort of its program starts >= 5 days later
ALTER TABLE gen.f2 ADD cohort_id int;
UPDATE gen.f2 f SET cohort_id = (SELECT c.cohort_id FROM lms.cohorts c
                                 WHERE c.program_id = f.program_id AND c.start_date >= f.t6::date + 5
                                 ORDER BY c.start_date LIMIT 1)
WHERE depth = 6;
UPDATE gen.f2 SET depth = 5 WHERE depth = 6 AND cohort_id IS NULL;

CREATE TABLE gen.f3 AS
SELECT f.*,
  (CASE depth WHEN 0 THEN t0 WHEN 1 THEN t1 WHEN 2 THEN t2 WHEN 3 THEN t3 WHEN 4 THEN t4 ELSE t5 END)
     + make_interval(mins => gen.ri('dl', lead_id, 4320, 36000)) AS lost_at
FROM gen.f2 f;
ALTER TABLE gen.f3 ADD reopen_at timestamp, ADD lost2_at timestamp;
UPDATE gen.f3 SET reopen_at = lost_at + make_interval(days => gen.ri('ro', lead_id, 30, 120), mins => gen.ri('rom', lead_id, 0, 600))
 WHERE depth < 6 AND gen.u('reopen', lead_id) < 0.05;
UPDATE gen.f3 SET lost2_at = reopen_at + make_interval(mins => gen.ri('dl2', lead_id, 7200, 30240)) WHERE reopen_at IS NOT NULL;

CREATE TABLE gen.stage AS
SELECT f.lead_id, s.stage, s.ts, s.ord
FROM gen.f3 f
CROSS JOIN LATERAL (VALUES
   (1, 'New', f.t0, true),
   (2, 'Contacted', f.t1, f.depth >= 1),
   (3, 'Qualified', f.t2, f.depth >= 2),
   (4, 'Demo Attended', f.t3, f.depth >= 3 AND NOT f.skip_demo),
   (5, 'Application', f.t4, f.depth >= 4),
   (6, 'Payment Initiated', f.t5, f.depth >= 5),
   (7, 'Enrolled', f.t6, f.depth >= 6),
   (8, 'Lost', f.lost_at, f.depth < 6),
   (9, 'Contacted', f.reopen_at, f.reopen_at IS NOT NULL),
   (10,'Lost', f.lost2_at, f.lost2_at IS NOT NULL)) s(ord, stage, ts, keep)
WHERE s.keep AND s.ts <= timestamp '2026-06-30 23:59:59';

-- leads that were still mid-funnel at the as-of date must not have later stages
DELETE FROM gen.stage s USING gen.f3 f
WHERE s.lead_id = f.lead_id AND s.stage = 'Lost' AND s.ord = 8
  AND f.depth >= 1 AND (CASE f.depth WHEN 1 THEN f.t1 WHEN 2 THEN f.t2 WHEN 3 THEN f.t3 WHEN 4 THEN f.t4 ELSE f.t5 END) > timestamp '2026-06-30 23:59:59';

-- final enrolled flag
CREATE TABLE gen.enr0 AS
SELECT f.lead_id, f.t6 AS enrolled_at, f.program_id, f.cohort_id, f.counsellor_id, f.source
FROM gen.f3 f WHERE f.depth = 6 AND f.t6 <= timestamp '2026-06-30 23:59:59';

-- =====================================================================
--  LEADS → crm
-- =====================================================================
CREATE INDEX ON gen.enr0 (enrolled_at, lead_id);
CREATE TABLE gen.ref_pool AS SELECT row_number() OVER (ORDER BY enrolled_at, lead_id) AS rn, lead_id, enrolled_at FROM gen.enr0;
CREATE INDEX ON gen.ref_pool (enrolled_at);
CREATE UNIQUE INDEX ON gen.ref_pool (rn);

INSERT INTO crm.leads (lead_id, created_at, full_name, email, phone, city_id, source, campaign, program_id, counsellor_id, referred_by, is_test)
SELECT l.lead_id, l.created_at,
  CASE WHEN t.is_test THEN 'QA Test User' ELSE p.full_name END,
  CASE WHEN t.is_test THEN 'qa.test+' || l.lead_id || '@learnova-test.in' ELSE p.email END,
  p.phone, l.city_id, l.source,
  CASE l.source
    WHEN 'Google Ads' THEN 'GADS_' || pr.program_code || '_' || gen.pick(ARRAY['Brand','Generic','Competitor','Retarget'], 'cmp', l.lead_id)
    WHEN 'Meta Ads'   THEN 'META_' || pr.program_code || '_' || gen.pick(ARRAY['Lookalike','Interest','Retarget','Video'], 'cmp', l.lead_id)
    WHEN 'Webinar'    THEN 'WEB_'  || pr.program_code || '_' || to_char(l.created_at, 'YYYYMM')
    WHEN 'Affiliate'  THEN 'AFF_'  || gen.pick(ARRAY['EduMitra','SkillScout','CareerKart'], 'cmp', l.lead_id)
    WHEN 'Partner'    THEN 'PTR_'  || gen.pick(ARRAY['CorpTieup','UniAlliance','BankOffer'], 'cmp', l.lead_id)
  END,
  l.program_id, l.counsellor_id,
  CASE WHEN l.source = 'Referral' THEN
    (SELECT r.lead_id FROM gen.ref_pool r
     WHERE r.rn = 1 + floor(gen.u('refby', l.lead_id) *
                  (SELECT count(*) FROM gen.ref_pool r2 WHERE r2.enrolled_at < l.created_at))::bigint
       AND r.enrolled_at < l.created_at)
  END,
  t.is_test
FROM gen.l5 l
JOIN gen.l4 p USING (lead_id)
JOIN ref.programs pr ON pr.program_id = l.program_id
CROSS JOIN LATERAL (SELECT gen.u('test', l.lead_id) < 0.003 AS is_test) t
ORDER BY l.lead_id;

INSERT INTO crm.lead_stage_events (event_id, lead_id, stage, changed_at)
SELECT row_number() OVER (ORDER BY ts, lead_id, ord), lead_id, stage, ts FROM gen.stage;

-- =====================================================================
--  ENROLMENTS (first purchase + upsells)
-- =====================================================================
CREATE TABLE gen.pushy AS                       -- a few counsellors cut corners
SELECT id AS counsellor_id, (gen.u('pushy', id) > 0.80) AS pushy FROM gen.c_base;

CREATE TABLE gen.e1 AS
SELECT e.lead_id, e.enrolled_at, e.program_id, e.cohort_id, e.counsellor_id, e.source, 1 AS seq
FROM gen.enr0 e;

-- upsells: ~7% of first enrolments buy a second program 90–400 days later
INSERT INTO gen.e1
SELECT u.lead_id, u.ts, u.prog, c.cohort_id, u.counsellor_id, 'Upsell', 2
FROM (
  SELECT e.lead_id, e.counsellor_id,
         e.enrolled_at + make_interval(days => gen.ri('upd', e.lead_id, 90, 400), mins => gen.ri('upm', e.lead_id, 0, 600)) AS ts,
         (1 + (e.program_id - 1 + gen.ri('upp', e.lead_id, 1, 12)) % 13)::smallint AS prog
  FROM gen.enr0 e
  WHERE gen.u('upsell', e.lead_id) < 0.07
) u
LEFT JOIN gen.c_exit x ON x.id = u.counsellor_id
CROSS JOIN LATERAL (SELECT c.cohort_id FROM lms.cohorts c
                    WHERE c.program_id = u.prog AND c.start_date >= u.ts::date + 5
                    ORDER BY c.start_date LIMIT 1) c
WHERE u.ts <= timestamp '2026-06-30 23:59:59'
  AND (x.exit_on IS NULL OR x.exit_on > u.ts::date);

CREATE TABLE gen.e2 AS
SELECT row_number() OVER (ORDER BY e.enrolled_at, e.lead_id)::int AS enrolment_id, e.*,
  pp.list_price, c.start_date, c.end_date, p.duration_weeks, coalesce(pu.pushy, false) AS pushy
FROM gen.e1 e
JOIN ref.program_prices pp ON pp.program_id = e.program_id AND pp.valid_during @> e.enrolled_at::date
JOIN lms.cohorts c ON c.cohort_id = e.cohort_id
JOIN ref.programs p ON p.program_id = e.program_id
LEFT JOIN gen.pushy pu ON pu.counsellor_id = e.counsellor_id;

-- a few customers who were quoted before a price rise keep the old price (grandfathered)
UPDATE gen.e2 e SET list_price = pp_old.list_price
FROM ref.program_prices pp_cur, ref.program_prices pp_old
WHERE pp_cur.program_id = e.program_id AND pp_cur.valid_during @> e.enrolled_at::date
  AND e.enrolled_at::date < lower(pp_cur.valid_during) + 10
  AND pp_old.program_id = e.program_id AND pp_old.valid_during @> (lower(pp_cur.valid_during) - 1)
  AND gen.u('grandfather', e.enrolment_id) < 0.35;

CREATE TABLE gen.e3 AS
SELECT e.*,
  least(40, round(( 5 + 15 * gen.u('disc', enrolment_id)
              + 8 * gen.u('cdisc', counsellor_id)
              + CASE WHEN extract(day from enrolled_at) >= extract(day from (date_trunc('month', enrolled_at) + interval '1 month - 1 day')) - 2 THEN 6 ELSE 0 END
              + CASE WHEN source = 'Referral' THEN 5 WHEN source = 'Upsell' THEN 10 ELSE 0 END
              + CASE WHEN pushy THEN 7 ELSE 0 END) * 2) / 2) AS discount_pct,
  gen.wpick(ARRAY['Full','EMI-6','EMI-12','Loan'],
            CASE WHEN program_id = 10 THEN ARRAY[15,20,30,35] ELSE ARRAY[35,25,25,15] END::numeric[], 'plan', enrolment_id) AS payment_plan,
  greatest(enrolled_at + interval '1 day', start_date::timestamp)
     + make_interval(days => gen.ri('rfd', enrolment_id, 0, 13), mins => gen.ri('rfm', enrolment_id, 540, 1140)) AS refund_ts,
  start_date + (duration_weeks * 7 * (0.05 + 0.75 * gen.u('drd', enrolment_id)))::int
     + make_interval(mins => gen.ri('drm', enrolment_id, 540, 1260)) AS drop_ts,
  gen.u('refund', enrolment_id) < 0.045 AS will_refund,
  gen.u('drop', enrolment_id) < (CASE WHEN pushy THEN 0.16 ELSE 0.08 END) AS will_drop
FROM gen.e2 e;

INSERT INTO sales.enrolments (enrolment_id, lead_id, program_id, cohort_id, counsellor_id, enrolled_at, list_price, discount_pct, payment_plan, status, status_changed_at)
SELECT enrolment_id, lead_id, program_id, cohort_id, counsellor_id, enrolled_at, list_price, discount_pct, payment_plan,
  CASE WHEN will_refund AND refund_ts <= timestamp '2026-06-30 23:59:59' THEN 'Refunded'
       WHEN NOT will_refund AND will_drop AND drop_ts <= timestamp '2026-06-30 23:59:59' THEN 'Dropped'
       WHEN end_date <= date '2026-06-30' THEN 'Completed'
       ELSE 'Active' END,
  CASE WHEN will_refund AND refund_ts <= timestamp '2026-06-30 23:59:59' THEN refund_ts
       WHEN NOT will_refund AND will_drop AND drop_ts <= timestamp '2026-06-30 23:59:59' THEN drop_ts
       WHEN end_date <= date '2026-06-30' THEN end_date + time '18:00'
  END
FROM gen.e3 ORDER BY enrolment_id;

-- =====================================================================
--  EMI SCHEDULE, PAYMENTS, REFUNDS
-- =====================================================================
CREATE TABLE gen.e4 AS
SELECT e.enrolment_id, e.enrolled_at, e.payment_plan, e.net_fee, e.status, e.status_changed_at, g.pushy,
  CASE e.payment_plan WHEN 'EMI-6' THEN 6 WHEN 'EMI-12' THEN 12 END AS n_inst,
  CASE WHEN e.payment_plan LIKE 'EMI%' THEN round(e.net_fee * 0.10, 0) END AS down_amt,
  gen.wpick(ARRAY['good','late','default'],
            CASE WHEN g.pushy THEN ARRAY[55,25,20] ELSE ARRAY[72,19,9] END::numeric[], 'beh', e.enrolment_id) AS behaviour
FROM sales.enrolments e JOIN gen.e3 g USING (enrolment_id);

INSERT INTO fin.emi_schedule
SELECT e.enrolment_id, k,
  (e.enrolled_at::date + make_interval(months => k))::date,
  CASE WHEN k < e.n_inst THEN floor((e.net_fee - e.down_amt) / e.n_inst)
       ELSE (e.net_fee - e.down_amt) - floor((e.net_fee - e.down_amt) / e.n_inst) * (e.n_inst - 1) END
FROM gen.e4 e CROSS JOIN LATERAL generate_series(1, e.n_inst) k
WHERE e.n_inst IS NOT NULL;

CREATE TABLE gen.pay (enrolment_id int, paid_at timestamp, amount numeric(10,2), method text, status text, is_down boolean, k bigint, uid text);

-- full payments and EMI down payments, sometimes after a failed attempt
INSERT INTO gen.pay
SELECT e.enrolment_id, e.enrolled_at - make_interval(mins => gen.ri('pm', e.enrolment_id, 1, 20)),
       CASE WHEN e.payment_plan = 'Full' THEN e.net_fee ELSE e.down_amt END,
       gen.wpick(ARRAY['UPI','Card','NetBanking'], ARRAY[50,30,20]::numeric[], 'meth', e.enrolment_id),
       'Success', e.payment_plan <> 'Full', e.enrolment_id * 100, 'first:' || e.enrolment_id
FROM gen.e4 e WHERE e.payment_plan IN ('Full','EMI-6','EMI-12');

INSERT INTO gen.pay
SELECT p.enrolment_id, p.paid_at - make_interval(mins => gen.ri('fm', p.enrolment_id, 2, 30)), p.amount, 'Card', 'Failed', p.is_down, p.k - 1, 'fail0:' || p.enrolment_id
FROM gen.pay p WHERE gen.u('fail0', p.enrolment_id) < 0.12;

-- loan disbursals
INSERT INTO gen.pay
SELECT e.enrolment_id, e.enrolled_at + make_interval(days => gen.ri('ld', e.enrolment_id, 7, 20), mins => gen.ri('ldm', e.enrolment_id, 0, 480)),
       e.net_fee, 'Loan Disbursal', 'Success', false, e.enrolment_id * 100 + 50, 'loan:' || e.enrolment_id
FROM gen.e4 e
WHERE e.payment_plan = 'Loan'
  AND e.enrolled_at + make_interval(days => gen.ri('ld', e.enrolment_id, 7, 20), mins => gen.ri('ldm', e.enrolment_id, 0, 480))
      <= least(timestamp '2026-06-30 23:59:59', CASE WHEN e.status = 'Refunded' THEN e.status_changed_at ELSE timestamp '2026-06-30 23:59:59' END);

-- EMI installments
CREATE TABLE gen.inst AS
SELECT s.enrolment_id, s.installment_no, s.due_date, s.amount_due, e.behaviour, e.n_inst, e.status, e.status_changed_at,
  s.enrolment_id * 100 + s.installment_no AS k,
  s.due_date + make_interval(days => CASE e.behaviour WHEN 'late' THEN gen.ri('lt', s.enrolment_id * 100 + s.installment_no, 5, 45)
                                                       ELSE gen.ri('gd', s.enrolment_id * 100 + s.installment_no, -3, 3) END,
                             mins => gen.ri('im', s.enrolment_id * 100 + s.installment_no, 480, 1380)) AS pay_ts,
  CASE WHEN e.behaviour = 'default' THEN gen.ri('stop', s.enrolment_id, 1, e.n_inst - 1) END AS stop_after,
  gen.u('dropstop', s.enrolment_id) < 0.5 AS stops_on_drop
FROM fin.emi_schedule s JOIN gen.e4 e USING (enrolment_id);

INSERT INTO gen.pay
SELECT i.enrolment_id, i.pay_ts,
       CASE WHEN gen.u('partial', i.k) < 0.06 THEN round(i.amount_due * (0.4 + 0.3 * gen.u('pf', i.k))) ELSE i.amount_due END,
       gen.wpick(ARRAY['UPI','Card','NetBanking'], ARRAY[55,25,20]::numeric[], 'meth', i.k), 'Success', false, i.k * 10, 'inst:' || i.k
FROM gen.inst i
WHERE i.pay_ts <= timestamp '2026-06-30 23:59:59'
  AND (i.stop_after IS NULL OR i.installment_no <= i.stop_after)
  AND NOT (i.status = 'Refunded' AND i.pay_ts >= i.status_changed_at)
  AND NOT (i.status = 'Dropped' AND i.stops_on_drop AND i.pay_ts >= i.status_changed_at);

-- second half of partial payments
INSERT INTO gen.pay
SELECT i.enrolment_id, i.pay_ts + make_interval(days => gen.ri('p2d', i.k, 3, 20)),
       i.amount_due - round(i.amount_due * (0.4 + 0.3 * gen.u('pf', i.k))), 'UPI', 'Success', false, i.k * 10 + 1, 'part2:' || i.k
FROM gen.inst i
WHERE gen.u('partial', i.k) < 0.06
  AND i.pay_ts + make_interval(days => gen.ri('p2d', i.k, 3, 20)) <= timestamp '2026-06-30 23:59:59'
  AND (i.stop_after IS NULL OR i.installment_no <= i.stop_after)
  AND NOT (i.status IN ('Refunded','Dropped') AND i.pay_ts >= coalesce(i.status_changed_at, timestamp '2100-01-01'));

-- failed installment attempts
INSERT INTO gen.pay
SELECT p.enrolment_id, p.paid_at - make_interval(hours => gen.ri('fh', p.k, 1, 30)), p.amount, 'Card', 'Failed', false, p.k - 5, 'ifail:' || p.uid
FROM gen.pay p WHERE p.status = 'Success' AND p.uid LIKE 'inst:%' AND gen.u('fail', p.k) < 0.08;

-- duplicate captures by the gateway (later refunded)
INSERT INTO gen.pay
SELECT p.enrolment_id, p.paid_at + make_interval(secs => gen.ri('dups', p.k, 40, 200)), p.amount, p.method, 'Success', false, p.k + 7, 'dup:' || p.uid
FROM gen.pay p WHERE p.status = 'Success' AND p.method IN ('UPI','Card') AND gen.u('dupcap', p.k) < 0.005;

INSERT INTO fin.payments (payment_id, enrolment_id, paid_at, amount, method, status, gateway_ref, is_down_payment)
SELECT rn, enrolment_id, paid_at, amount, method, status,
       CASE WHEN method <> 'Loan Disbursal' THEN 'pay_' || substr(md5('gw:' || uid), 1, 14) END, is_down
FROM (SELECT p.*, row_number() OVER (ORDER BY paid_at, uid COLLATE "C") AS rn FROM gen.pay p) s
ORDER BY rn;

-- refunds: cooling-off refunds (95% of what was collected) + duplicate-charge reversals
INSERT INTO fin.refunds (refund_id, enrolment_id, refunded_at, amount, reason)
SELECT row_number() OVER (ORDER BY ts, enrolment_id, reason COLLATE "C")::int, enrolment_id, ts, amt, reason
FROM (
  SELECT e.enrolment_id, e.status_changed_at AS ts,
         round(0.95 * (SELECT sum(p.amount) FROM fin.payments p
                       WHERE p.enrolment_id = e.enrolment_id AND p.status = 'Success' AND p.paid_at < e.status_changed_at)) AS amt,
         'Cooling-off refund' AS reason
  FROM sales.enrolments e WHERE e.status = 'Refunded'
  UNION ALL
  SELECT p.enrolment_id, p.paid_at + make_interval(days => gen.ri('dupr', p.payment_id, 2, 7)), p.amount, 'Duplicate charge'
  FROM fin.payments p JOIN gen.pay g ON p.gateway_ref = 'pay_' || substr(md5('gw:' || g.uid), 1, 14) AND g.uid LIKE 'dup:%'
  WHERE p.paid_at + make_interval(days => gen.ri('dupr', p.payment_id, 2, 7)) <= timestamp '2026-06-30 23:59:59'
) r WHERE amt > 0;

-- =====================================================================
--  CALLS + QA AUDITS
-- =====================================================================
CREATE TABLE gen.lc AS
SELECT s.lead_id, min(s.ts) AS t0, greatest(max(s.ts), min(s.ts) + interval '2 days') AS t_end,
       count(*) FILTER (WHERE s.stage NOT IN ('New','Lost')) AS progress, l.counsellor_id
FROM gen.stage s JOIN crm.leads l USING (lead_id)
GROUP BY s.lead_id, l.counsellor_id;

CREATE TABLE gen.calls0 AS
SELECT c.lead_id, i, c.t0, c.counsellor_id,
  (c.t0 + (least(c.t_end, timestamp '2026-06-30 20:00') - c.t0) * ((i - 1 + gen.u('cf', c.lead_id * 100 + i)) / n))::date
     + make_interval(mins => gen.ri('ct', c.lead_id * 100 + i, 540, 1260)) AS ts0,
  c.lead_id * 100 + i AS k
FROM gen.lc c
CROSS JOIN LATERAL (SELECT least(40, 1 + (c.progress * 1.6)::int + gen.ri('nc', c.lead_id, 0, 4)) AS n) nn
CROSS JOIN LATERAL generate_series(1, nn.n) i;

CREATE TABLE gen.calls1 AS
SELECT c.lead_id, c.k,
  CASE WHEN c.ts0 < c.t0 THEN c.t0 + make_interval(mins => gen.ri('cfix', c.k, 3, 90)) ELSE c.ts0 END AS call_start,
  CASE WHEN gen.u('cover', c.k) < 0.08 THEN coalesce(w.manager_id, c.counsellor_id) ELSE c.counsellor_id END AS counsellor_id,
  CASE WHEN gen.u('conn', c.k) < CASE WHEN c.i = 1 THEN 0.45 ELSE 0.62 END THEN 'Connected'
       ELSE gen.wpick(ARRAY['No Answer','Busy','Callback Requested','Wrong Number'], ARRAY[60,20,16,4]::numeric[], 'nco', c.k) END AS outcome
FROM gen.calls0 c
LEFT JOIN gen.c_window w ON w.id = c.counsellor_id AND c.ts0::date >= w.valid_from AND c.ts0::date < w.valid_to;

INSERT INTO crm.calls (call_id, lead_id, counsellor_id, call_start, duration_sec, outcome)
SELECT row_number() OVER (ORDER BY call_start, k), lead_id, counsellor_id, call_start,
  CASE outcome
    WHEN 'Connected' THEN least(3600, 45 + round(exp(5.3 + 0.75 * gen.n('dur', k)))::int)
    WHEN 'Callback Requested' THEN gen.ri('cbd', k, 15, 90)
    WHEN 'Busy' THEN gen.ri('bd', k, 0, 6)
    ELSE 0 END,
  outcome
FROM gen.calls1
WHERE call_start <= timestamp '2026-06-30 23:59:59';

INSERT INTO qa.call_audits (audit_id, call_id, auditor, audited_at, score, mis_selling, issues)
SELECT row_number() OVER (ORDER BY a.audited_at, a.call_id)::int, a.call_id, a.auditor, a.audited_at,
       greatest(15, least(100, round(82 + 9 * gen.n('asc', a.call_id) - CASE WHEN a.mis THEN 22 ELSE 0 END - CASE WHEN a.pushy THEN 6 ELSE 0 END)))::smallint,
       a.mis,
       CASE WHEN a.mis THEN
              ARRAY[gen.wpick(ARRAY['fee_misquote','false_placement_promise','pressure_tactics','no_refund_disclosure'], ARRAY[25,40,20,15]::numeric[], 'is1', a.call_id)]
              || CASE WHEN gen.u('is2', a.call_id) < 0.35 THEN ARRAY[gen.wpick(ARRAY['pressure_tactics','no_refund_disclosure','fee_misquote'], ARRAY[40,40,20]::numeric[], 'is2b', a.call_id)] ELSE '{}'::text[] END
            WHEN gen.u('pnd', a.call_id) < 0.18 THEN ARRAY['poor_needs_discovery']
            ELSE '{}'::text[] END
FROM (
  SELECT c.call_id, c.call_start + make_interval(days => gen.ri('ad', c.call_id, 1, 10), mins => gen.ri('adm', c.call_id, 0, 480)) AS audited_at,
         gen.pick(ARRAY['QA-Ritu','QA-Manoj','QA-Farah','QA-Kunal','QA-Leela'], 'aud', c.call_id) AS auditor,
         coalesce(p.pushy, false) AS pushy,
         gen.u('mis', c.call_id) < CASE WHEN coalesce(p.pushy, false) THEN 0.32 ELSE 0.04 END AS mis
  FROM crm.calls c LEFT JOIN gen.pushy p USING (counsellor_id)
  WHERE c.outcome = 'Connected' AND c.duration_sec >= 120 AND gen.u('audit', c.call_id) < 0.05
) a
WHERE a.audited_at <= timestamp '2026-06-30 23:59:59';

-- =====================================================================
--  LMS EVENTS
-- =====================================================================
CREATE TABLE gen.lrn AS
SELECT e.enrolment_id, e.lead_id, e.status, p.program_code, p.duration_weeks, c.start_date,
  least(c.end_date + 1, date '2026-07-01',
        CASE WHEN e.status = 'Dropped' THEN e.status_changed_at::date ELSE date '2100-01-01' END) AS stop_date,
  CASE WHEN e.status = 'Dropped' THEN 0.15 + 0.35 * gen.u('eng', e.enrolment_id) ELSE 0.25 + 0.75 * gen.u('eng', e.enrolment_id) END AS eng,
  gen.wpick(ARRAY['android','ios','web'], ARRAY[60,25,15]::numeric[], 'os', e.enrolment_id) AS os,
  date '2024-12-01' + gen.ri('upg', e.enrolment_id, 0, 210) AS upgrade_on
FROM sales.enrolments e
JOIN lms.cohorts c USING (cohort_id)
JOIN ref.programs p ON p.program_id = e.program_id
WHERE e.status <> 'Refunded' AND c.start_date <= date '2026-06-30';

CREATE TABLE gen.sess AS
SELECT l.enrolment_id, j, l.program_code, l.duration_weeks, l.os, l.upgrade_on, l.start_date, l.stop_date,
  l.enrolment_id::bigint * 1000 + j AS sk,
  (l.start_date + floor((j - 1 + gen.u('sd', l.enrolment_id::bigint * 1000 + j)) / n.n * (l.stop_date - l.start_date))::int)
     + make_interval(mins => gen.ri('st', l.enrolment_id::bigint * 1000 + j, 420, 1380)) AS s_ts,
  (j::numeric / n.n) AS progress
FROM gen.lrn l
CROSS JOIN LATERAL (SELECT greatest(1, floor((l.stop_date - l.start_date) / 7.0 * (0.3 + 1.5 * l.eng)))::int AS n) n
CROSS JOIN LATERAL generate_series(1, n.n) j
WHERE l.stop_date > l.start_date;

-- learning sprints: engaged learners binge for a run of consecutive days
INSERT INTO gen.sess
SELECT l.enrolment_id, 1000 + k, l.program_code, l.duration_weeks, l.os, l.upgrade_on, l.start_date, l.stop_date,
  l.enrolment_id::bigint * 1000 + 900 + k AS sk,
  (sp.d0 + k) + make_interval(mins => gen.ri('spt', l.enrolment_id::bigint * 1000 + 900 + k, 1140, 1410)) AS s_ts,
  least(1, (sp.d0 + k - l.start_date)::numeric / greatest(1, l.stop_date - l.start_date)) AS progress
FROM gen.lrn l
CROSS JOIN LATERAL (SELECT l.start_date + floor(gen.u('sp0', l.enrolment_id) * greatest(1, l.stop_date - l.start_date - 20))::int AS d0,
                           3 + floor(power(gen.u('spl', l.enrolment_id), 2) * 26)::int AS len) sp
CROSS JOIN LATERAL generate_series(0, sp.len - 1) k
WHERE l.eng > 0.70 AND l.stop_date - l.start_date > 30 AND sp.d0 + k < l.stop_date;

CREATE TABLE gen.ev AS
WITH acts AS (
  SELECT s.*, a,
    gen.ri('na', s.sk, 1, 5) AS n_act,
    gen.wpick(ARRAY['video_play','quiz_submit','assignment_submit','live_class_join'], ARRAY[55,20,8,17]::numeric[], 'et', s.sk * 10 + a) AS etype
  FROM gen.sess s CROSS JOIN LATERAL generate_series(1, 5) a
)
SELECT sk, a AS pos, etype, s_ts + make_interval(mins => a * 3 + gen.ri('eg', sk * 10 + a, 0, 22)) AS ts,
       enrolment_id, program_code, duration_weeks, os, upgrade_on, progress, sk * 10 + a AS ek
FROM acts WHERE a <= n_act
UNION ALL
SELECT sk, 0, 'login', s_ts, enrolment_id, program_code, duration_weeks, os, upgrade_on, progress, sk * 10
FROM gen.sess
UNION ALL
SELECT s.sk, 9, 'logout', s.s_ts + make_interval(mins => gen.ri('na', s.sk, 1, 5) * 3 + 25 + gen.ri('lo', s.sk, 1, 10)),
       s.enrolment_id, s.program_code, s.duration_weeks, s.os, s.upgrade_on, s.progress, s.sk * 10 + 9
FROM gen.sess s WHERE gen.u('haslogout', s.sk) < 0.85;

INSERT INTO lms.learner_events (event_id, enrolment_id, event_ts, event_type, payload)
SELECT row_number() OVER (ORDER BY ts, ek), enrolment_id, ts, etype,
  CASE WHEN ts::date < upgrade_on
       THEN jsonb_build_object('platform', CASE os WHEN 'ios' THEN 'iOS' ELSE initcap(os) END,
                               'app_ver', '4.' || gen.ri('mv', enrolment_id, 6, 9) || '.' || gen.ri('pv', enrolment_id, 0, 3))
       ELSE jsonb_build_object('device', jsonb_build_object('os', os,
                               'app_version', '5.' || (CASE WHEN ts >= '2026-05-01' THEN 10 + gen.ri('mv5', ek, 0, 1) WHEN ts >= '2026-01-01' THEN 3 + gen.ri('mv5', ek, 0, 1) ELSE gen.ri('mv5', ek, 0, 2) END) || '.' || gen.ri('pv5', enrolment_id, 0, 4)))
  END
  || CASE etype
       WHEN 'video_play' THEN jsonb_build_object(
            'video_id', program_code || '-M' || lpad(m::text, 2, '0') || '-V' || lpad(gen.ri('vid', ek, 1, 12)::text, 2, '0'),
            'module', m, 'watch_sec', gen.ri('ws', ek, 20, 2400), 'speed', (ARRAY[1.0, 1.25, 1.5, 2.0])[gen.ri('sp', enrolment_id, 1, 4)])
       WHEN 'quiz_submit' THEN jsonb_build_object(
            'quiz_id', program_code || '-M' || lpad(m::text, 2, '0') || '-Q' || gen.ri('qid', ek, 1, 3),
            'module', m, 'score', least(10, greatest(0, round(6.5 + 2.2 * gen.n('qs', ek)))), 'max_score', 10, 'attempt', gen.ri('att', ek, 1, 3))
       WHEN 'assignment_submit' THEN jsonb_build_object(
            'assignment_id', program_code || '-M' || lpad(m::text, 2, '0') || '-A1',
            'module', m, 'late', gen.u('late', ek) < 0.22,
            'grade', gen.wpick(ARRAY['A','B+','B','C','F'], ARRAY[20,30,28,15,7]::numeric[], 'gr', ek))
       WHEN 'live_class_join' THEN jsonb_build_object(
            'class_id', program_code || '-LC-' || to_char(ts, 'YYYYMMDD'), 'minutes_attended', gen.ri('mins', ek, 3, 90))
       ELSE '{}'::jsonb END
FROM (SELECT ev.*, greatest(1, ceil(progress * duration_weeks / 4.0))::int AS m FROM gen.ev ev) x
WHERE ts <= timestamp '2026-06-30 23:59:59';

-- =====================================================================
--  NPS
-- =====================================================================
CREATE TABLE gen.nps0 AS
SELECT e.enrolment_id, t.tp, t.ts, coalesce(p.pushy, false) AS pushy, e.status, e.program_id,
       e.enrolment_id * 10 + t.n AS k
FROM sales.enrolments e
JOIN lms.cohorts c USING (cohort_id)
LEFT JOIN gen.pushy p ON p.counsellor_id = e.counsellor_id
CROSS JOIN LATERAL (VALUES
   (1, 'Onboarding',  c.start_date + gen.ri('n1', e.enrolment_id, 7, 14) + time '11:00' + make_interval(mins => gen.ri('n1m', e.enrolment_id, 0, 600)), 0.60),
   (2, 'Mid-Program', c.start_date + (c.end_date - c.start_date) / 2 + time '11:00' + make_interval(mins => gen.ri('n2m', e.enrolment_id, 0, 600)), 0.45),
   (3, 'Completion',  c.end_date + gen.ri('n3', e.enrolment_id, 3, 10) + time '11:00' + make_interval(mins => gen.ri('n3m', e.enrolment_id, 0, 600)), 0.50)
) t(n, tp, ts, rate)
WHERE e.status <> 'Refunded'
  AND gen.u('nps', e.enrolment_id * 10 + t.n) < t.rate
  AND t.ts <= timestamp '2026-06-30 23:59:59'
  AND (t.tp <> 'Completion' OR e.status = 'Completed')
  AND (e.status <> 'Dropped' OR t.ts < e.status_changed_at);

CREATE TABLE gen.nps1 AS
SELECT n.*,
  greatest(0, least(10, round(8.3 + 1.7 * gen.n('ns', k)
      - CASE WHEN pushy THEN 1.9 ELSE 0 END
      - CASE WHEN status = 'Dropped' THEN 1.6 ELSE 0 END
      + CASE tp WHEN 'Completion' THEN 0.4 WHEN 'Mid-Program' THEN -0.3 ELSE 0 END
      + CASE program_id WHEN 3 THEN 0.5 WHEN 10 THEN -0.6 WHEN 8 THEN -0.3 ELSE 0 END)))::smallint AS score
FROM gen.nps0 n;

INSERT INTO cx.nps_responses (response_id, enrolment_id, touchpoint, responded_at, score, comment)
SELECT row_number() OVER (ORDER BY ts, k)::int, enrolment_id, tp, ts, score,
  CASE WHEN gen.u('hascomment', k) < 0.45 THEN
    CASE WHEN score >= 9 THEN gen.pick(ARRAY[
            'Mentors are excellent and very patient.','Loved the live classes!','Great content, totally worth it',
            'The capstone project was the best part.','Support team is quick. Happy with the program.',
            'Industry-relevant curriculum, great mentors','Placement prep sessions were really useful'], 'cm', k)
         WHEN score >= 7 THEN gen.pick(ARRAY[
            'Good content but the pace is too fast','Decent program. Mentor sessions get rescheduled often',
            'Okay overall, assignments need clearer instructions','Content is good, app is a bit slow',
            'Live classes are good but recordings come late'], 'cm', k)
         ELSE CASE WHEN pushy AND gen.u('pp', k) < 0.6 THEN gen.pick(ARRAY[
            'Counsellor promised guaranteed PLACEMENT, that is not true',
            'I was told fees were lower. Fee misquoted by the counsellor!!',
            'Sales person pushed me to join same day. Refund process is painful',
            'placement assistance is nothing like what was promised on the call'], 'cm', k)
         ELSE gen.pick(ARRAY[
            'Mentor sessions keep getting cancelled','Support does not respond for days',
            'Too expensive for the content provided','Placement support is weak',
            'Content is outdated, expected better','Refund request still pending, very disappointed',
            'App crashes during quizzes'], 'cm', k) END
    END
  END
FROM gen.nps1;

-- =====================================================================
--  SUPPORT TICKETS
-- =====================================================================
CREATE TABLE gen.tk0 AS
SELECT l.enrolment_id, l.status, j, l.enrolment_id * 10 + j AS k,
  (l.start_date + floor(gen.u('to', l.enrolment_id * 10 + j) * greatest(1, l.stop_date - l.start_date))::int)
     + make_interval(mins => gen.ri('tom', l.enrolment_id * 10 + j, 0, 1439)) AS opened_at
FROM gen.lrn l
CROSS JOIN LATERAL generate_series(1, gen.wpick(ARRAY['0','1','2','3','4'], ARRAY[40,30,17,9,4]::numeric[], 'ntk', l.enrolment_id)::int) j
WHERE l.stop_date > l.start_date;

CREATE TABLE gen.tk1 AS
SELECT t.*,
  gen.wpick(ARRAY['Technical','Content','Payment','Placement','Certificate','Refund'],
            CASE WHEN t.status = 'Dropped' THEN ARRAY[20,15,15,15,5,30] ELSE ARRAY[32,22,15,15,10,6] END::numeric[], 'cat', t.k) AS category,
  gen.wpick(ARRAY['P1','P2','P3'], ARRAY[15,35,50]::numeric[], 'pri', t.k) AS priority,
  CASE WHEN gen.u('noresp', t.k) < 0.03 THEN NULL
       ELSE t.opened_at + make_interval(mins => round(exp(5.3 + 1.1 * gen.n('frt', t.k))
              * CASE gen.wpick(ARRAY['P1','P2','P3'], ARRAY[15,35,50]::numeric[], 'pri', t.k) WHEN 'P1' THEN 0.35 WHEN 'P2' THEN 1.0 ELSE 2.4 END)::int) END AS first_response_at
FROM gen.tk0 t;

INSERT INTO cx.tickets (ticket_id, enrolment_id, opened_at, category, priority, first_response_at, resolved_at, csat, tags)
SELECT row_number() OVER (ORDER BY opened_at, k)::int, enrolment_id, opened_at, category, priority,
  CASE WHEN first_response_at <= timestamp '2026-06-30 23:59:59' THEN first_response_at END,
  CASE WHEN first_response_at + make_interval(hours => gen.ri('res', k, 1, 160)) <= timestamp '2026-06-30 23:59:59'
       THEN first_response_at + make_interval(hours => gen.ri('res', k, 1, 160)) END,
  CASE WHEN first_response_at IS NOT NULL
        AND first_response_at + make_interval(hours => gen.ri('res', k, 1, 160)) <= timestamp '2026-06-30 23:59:59'
        AND gen.u('csat', k) < 0.6
       THEN greatest(1, least(5, round(4.3 + 0.9 * gen.n('cs', k)
                                       - least(2.5, extract(epoch from first_response_at - opened_at) / 86400.0)
                                       - CASE WHEN category IN ('Refund','Placement') THEN 0.7 ELSE 0 END)))::smallint
  END,
  array_remove(ARRAY[
     CASE WHEN priority = 'P1' AND gen.u('esc', k) < 0.35 THEN 'escalated' END,
     CASE WHEN gen.u('reo', k) < 0.06 THEN 'reopened' END,
     CASE WHEN category = 'Technical' AND gen.u('crash', k) < 0.4 THEN 'app_crash' END,
     CASE WHEN category = 'Payment' AND gen.u('emi', k) < 0.5 THEN 'emi' END], NULL)
FROM gen.tk1
WHERE opened_at <= timestamp '2026-06-30 23:59:59';

-- =====================================================================
--  MARKETING: touchpoints + ad spend
-- =====================================================================
CREATE TABLE gen.tp AS
SELECT l.lead_id, j, n.n, l.source, l.campaign, l.created_at, pr.program_code, l.lead_id * 10 + j AS k
FROM crm.leads l
JOIN ref.programs pr USING (program_id)
CROSS JOIN LATERAL (SELECT gen.wpick(ARRAY['1','2','3','4','5'], ARRAY[35,28,18,12,7]::numeric[], 'ntp', l.lead_id)::int AS n) n
CROSS JOIN LATERAL generate_series(1, n.n) j;

INSERT INTO mkt.touchpoints (touch_id, lead_id, touch_ts, channel, campaign)
SELECT row_number() OVER (ORDER BY ts, k), lead_id, ts, ch,
  CASE WHEN j = n THEN campaign
       WHEN ch = 'Google Ads' THEN 'GADS_' || program_code || '_' || gen.pick(ARRAY['Brand','Generic','Competitor','Retarget'], 'tcmp', k)
       WHEN ch = 'Meta Ads'   THEN 'META_' || program_code || '_' || gen.pick(ARRAY['Lookalike','Interest','Retarget','Video'], 'tcmp', k)
  END
FROM (
  SELECT t.*,
    CASE WHEN j = n THEN created_at - make_interval(mins => gen.ri('tlm', k, 1, 30))
         ELSE created_at - make_interval(mins => (n - j) * gen.ri('tgap', k, 600, 8000) + 30) END AS ts,
    CASE WHEN j = n THEN source
         ELSE gen.wpick(ARRAY['Google Ads','Meta Ads','Organic','Webinar','Email','YouTube'], ARRAY[30,30,15,8,10,7]::numeric[], 'tch', k) END AS ch
  FROM gen.tp t
) x;

CREATE TABLE gen.camp AS
SELECT campaign, source, min(created_at)::date AS d0, max(created_at)::date AS d1,
       max(program_id) AS program_id
FROM crm.leads WHERE source IN ('Google Ads','Meta Ads','Affiliate') AND NOT is_test
GROUP BY campaign, source;

INSERT INTO mkt.ad_spend (spend_date, source, campaign, impressions, clicks, spend)
SELECT d, source, campaign,
  round(spend * (60 + 80 * gen.u('imp', k)))::int,
  round(spend * (60 + 80 * gen.u('imp', k)) * (0.008 + 0.022 * gen.u('ctr', k)))::int,
  spend
FROM (
  SELECT d::date AS d, c.source, c.campaign,
    ('x' || substr(md5(c.campaign), 1, 6))::bit(24)::int::bigint * 100000 + (d::date - date '2024-01-01') AS k,
    CASE WHEN c.source = 'Affiliate' THEN 900.00 * coalesce(n.leads, 0)
         ELSE round((CASE c.source WHEN 'Google Ads' THEN 650 ELSE 480 END)
                    * (CASE WHEN c.program_id = 10 THEN 2.0 WHEN c.program_id IN (1,2) THEN 1.3 ELSE 1 END)
                    * (coalesce(n.leads, 0) + 0.6)
                    * (0.7 + 0.6 * gen.u('spend', ('x' || substr(md5(c.campaign), 1, 6))::bit(24)::int::bigint * 100000 + (d::date - date '2024-01-01'))), 2) END AS spend
  FROM gen.camp c
  CROSS JOIN LATERAL generate_series(c.d0, c.d1, interval '1 day') d
  LEFT JOIN (SELECT campaign, created_at::date AS dd, count(*) AS leads FROM crm.leads GROUP BY 1, 2) n
         ON n.campaign = c.campaign AND n.dd = d::date
) s
WHERE spend > 0;

-- =====================================================================
--  RAW: offline / partner lead files
-- =====================================================================
CREATE TABLE gen.ri0 AS
SELECT n,
  (ARRAY['partner_expo_2025_09.csv','campus_drive_2025_11.csv','webinar_offline_2026_02.csv'])[1 + (n - 1) / 2000] AS f,
  (ARRAY[date '2025-09-01', date '2025-11-01', date '2026-02-01'])[1 + (n - 1) / 2000] AS fd,
  CASE WHEN gen.u('rexist', n) < 0.70 THEN
       (SELECT lead_id FROM crm.leads WHERE lead_id = 1 + floor(gen.u('rlead', n) * 59000)::bigint AND NOT is_test) END AS lead_id
FROM generate_series(1, 6000) n;

CREATE TABLE gen.ri1 AS
SELECT r.n, r.f, r.fd,
  coalesce(l.full_name, f.v || ' ' || s.v) AS nm,
  coalesce(l.email, lower(f.v) || '.' || lower(s.v) || gen.ri('rem', r.n, 10, 99) || '@gmail.com') AS em,
  coalesce(l.phone, (gen.ri('rp1', r.n, 6, 9))::text || lpad((gen.ri('rp2', r.n, 0, 999999999))::text, 9, '0')) AS ph,
  coalesce(c.city, (SELECT city FROM ref.cities WHERE city_id = gen.ri('rc', r.n, 1, 30))) AS ct,
  coalesce(l.program_id, gen.ri('rpr', r.n, 1, 13)::smallint) AS pid,
  r.fd + gen.ri('rd', r.n, 0, 27) AS sd
FROM gen.ri0 r
LEFT JOIN crm.leads l USING (lead_id)
LEFT JOIN ref.cities c ON c.city_id = l.city_id
LEFT JOIN gen.first_names f ON f.i = gen.ri('rfn', r.n, 1, 60)
LEFT JOIN gen.last_names  s ON s.i = gen.ri('rln', r.n, 1, 40);
UPDATE gen.ri1 SET pid = 1 WHERE pid = 9;    -- DevOps is retired by then

CREATE TABLE gen.ri2 AS
SELECT r.n, r.f,
  -- NAME
  (CASE WHEN gen.u('np', n) < 0.08 THEN gen.pick(ARRAY['Mr. ','Ms. ','Dr. ','mr ','MS.'], 'npx', n) ELSE '' END)
   || CASE gen.ri('nc', n, 1, 4) WHEN 1 THEN upper(nm) WHEN 2 THEN lower(nm) ELSE nm END AS name0,
  -- EMAIL
  CASE WHEN gen.u('enull', n) < 0.05 THEN gen.pick(ARRAY['', 'NA', 'n/a', '-', 'null', 'NULL'], 'enp', n)
       WHEN gen.u('ebad', n) < 0.02 THEN gen.pick(ARRAY[replace(em, '@', '.'), split_part(em, '@', 1) || '@', em || '.'], 'ebp', n)
       ELSE (CASE WHEN gen.u('esp', n) < 0.10 THEN '  ' ELSE '' END)
            || CASE WHEN gen.u('eup', n) < 0.20 THEN upper(em) WHEN gen.u('eup', n) < 0.30 THEN initcap(em) ELSE em END
            || (CASE WHEN gen.u('esp2', n) < 0.10 THEN ' ' ELSE '' END) END AS email0,
  -- PHONE
  CASE WHEN gen.u('pnull', n) < 0.04 THEN gen.pick(ARRAY['', 'NA', 'not given'], 'pnp', n)
       WHEN gen.u('pbad', n) < 0.02 THEN left(ph, 8)
       ELSE CASE gen.ri('pf', n, 1, 7)
              WHEN 1 THEN '+91 ' || left(ph, 5) || ' ' || right(ph, 5)
              WHEN 2 THEN '+91-' || ph
              WHEN 3 THEN '0' || ph
              WHEN 4 THEN '91 ' || ph
              WHEN 5 THEN left(ph, 5) || ' ' || right(ph, 5)
              WHEN 6 THEN '(+91) ' || left(ph, 5) || '-' || right(ph, 5)
              ELSE ph END END AS phone0,
  -- CITY
  CASE WHEN gen.u('cnull', n) < 0.03 THEN ''
       WHEN gen.u('cunk', n) < 0.05 THEN gen.pick(ARRAY['Bhubaneswar','Shimla','Thane','Mangalore','Agra'], 'cup', n)
       ELSE (SELECT CASE gen.ri('ccase', n, 1, 3) WHEN 1 THEN upper(a) WHEN 2 THEN ' ' || initcap(a) ELSE a END
             FROM (SELECT alias AS a FROM ref.city_aliases ca JOIN ref.cities c USING (city_id) WHERE c.city = r.ct
                   ORDER BY md5(alias || n) COLLATE "C" LIMIT 1) z) END AS city0,
  -- DATE
  CASE WHEN gen.u('dbad', n) < 0.02 THEN gen.pick(ARRAY['TBD', '', '31/02/2025', '2025-13-01'], 'dbp', n)
       ELSE CASE gen.ri('dfmt', n, 1, 6)
              WHEN 1 THEN to_char(sd, 'YYYY-MM-DD')
              WHEN 2 THEN to_char(sd, 'DD/MM/YYYY')
              WHEN 3 THEN to_char(sd, 'DD-Mon-YYYY')
              WHEN 4 THEN to_char(sd, 'YYYYMMDD')
              WHEN 5 THEN to_char(sd + make_interval(mins => gen.ri('dtm', n, 0, 1000)), 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
              ELSE to_char(sd, 'Mon DD, YYYY') END END AS date0,
  -- PROGRAM
  CASE WHEN gen.u('pgunk', n) < 0.03 THEN gen.pick(ARRAY['Blockchain','Animation','IAS Prep'], 'pgu', n)
       ELSE (SELECT CASE gen.ri('pgf', n, 1, 5)
                      WHEN 1 THEN program_name WHEN 2 THEN lower(program_name) WHEN 3 THEN program_code
                      WHEN 4 THEN replace(program_name, ' ', '-') ELSE upper(replace(program_name, ' ', '')) END
             FROM ref.programs WHERE program_id = r.pid) END AS program0,
  -- FEE
  (SELECT round(pp.list_price * (0.8 + 0.2 * gen.u('fee', n)) / 1000) * 1000 FROM ref.program_prices pp
     WHERE pp.program_id = r.pid AND pp.valid_during @> r.sd) AS fee
FROM gen.ri1 r;

CREATE TABLE gen.ri3 AS
SELECT n, f, name0, email0, phone0, city0, date0, program0,
  CASE WHEN gen.u('fnull', n) < 0.04 THEN gen.pick(ARRAY['', 'NA', 'TBD'], 'fnp', n)
       ELSE CASE gen.ri('ffmt', n, 1, 6)
              WHEN 1 THEN '₹' || regexp_replace(fee::bigint::text, '(\d)(?=(\d\d)+\d$)', '\1,', 'g')   -- placeholder, fixed below
              WHEN 2 THEN 'INR ' || fee::bigint
              WHEN 3 THEN to_char(fee, 'FM999999990.00')
              WHEN 4 THEN 'Rs. ' || fee::bigint || '/-'
              WHEN 5 THEN trim(to_char(fee / 100000.0, 'FM990.00')) || ' L'
              ELSE (fee / 1000)::bigint || 'k' END END AS fee0
FROM gen.ri2;

-- Indian digit grouping (1,25,000) — Postgres regex has no lookahead, so build it explicitly
UPDATE gen.ri3 SET fee0 = '₹' ||
   CASE WHEN length(d) <= 3 THEN d
        ELSE regexp_replace(reverse(regexp_replace(reverse(left(d, length(d) - 3)), '(\d\d)(?=\d)', '\1,', 'g')), '^,', '')
             || ',' || right(d, 3) END
FROM (SELECT n AS nn, regexp_replace(fee0, '\D', '', 'g') AS d FROM gen.ri3 WHERE fee0 LIKE '₹%') z
WHERE z.nn = gen.ri3.n;

INSERT INTO raw.lead_import (source_file, row_in_file, name, email, phone, city, signup_date, program, fee_quoted)
SELECT f, row_number() OVER (PARTITION BY f ORDER BY n), name0, email0, phone0, city0, date0, program0, fee0
FROM (
  SELECT * FROM gen.ri3
  UNION ALL                                       -- the same row re-sent inside a later/same file
  SELECT n + 100000, CASE WHEN f LIKE 'partner%' THEN 'campus_drive_2025_11.csv' ELSE f END,
         name0, email0, phone0, city0, date0, program0, fee0
  FROM gen.ri3 WHERE gen.u('rdup', n) < 0.03 AND f <> 'webinar_offline_2026_02.csv'
) x;

-- =====================================================================
--  RAW: payment gateway settlement files
-- =====================================================================
CREATE TABLE gen.gw AS
SELECT p.payment_id, p.gateway_ref, p.paid_at, p.amount, p.method, p.status,
  CASE WHEN gen.u('gmis', p.payment_id) < 0.005 THEN p.amount + gen.ri('gdelta', p.payment_id, -500, 500) ELSE p.amount END AS amt,
  gen.u('gz', p.payment_id) < 0.6 AS utc
FROM fin.payments p
WHERE p.method <> 'Loan Disbursal' AND gen.u('gmiss', p.payment_id) >= 0.006;
UPDATE gen.gw SET amt = amt + 1 WHERE amt = amount AND gen.u('gmis', payment_id) < 0.005;

CREATE TABLE gen.gw2 AS
SELECT gateway_ref, paid_at AS ts, amt, method,
       CASE status WHEN 'Success' THEN 'captured' ELSE 'failed' END AS st, utc, payment_id AS k
FROM gen.gw
UNION ALL   -- duplicate captures get reversed by the gateway a few days later
SELECT g.gateway_ref, r.refunded_at, g.amt, g.method, 'refunded', g.utc, g.payment_id + 9000000
FROM gen.gw g JOIN fin.payments p USING (payment_id)
JOIN fin.refunds r ON r.enrolment_id = p.enrolment_id AND r.reason = 'Duplicate charge' AND r.amount = p.amount
     AND r.refunded_at BETWEEN p.paid_at AND p.paid_at + interval '8 days'
WHERE EXISTS (SELECT 1 FROM fin.payments p2
              WHERE p2.enrolment_id = p.enrolment_id AND p2.amount = p.amount AND p2.status = 'Success'
                AND p2.paid_at >= p.paid_at - interval '5 minutes' AND p2.paid_at < p.paid_at)
UNION ALL   -- captures the CRM never recorded
SELECT 'pay_' || substr(md5('orphan:' || n), 1, 14),
       timestamp '2024-02-01' + make_interval(mins => gen.ri('ots', n, 0, 1270000)),
       gen.ri('oamt', n, 5, 120) * 1000, 'UPI', 'captured', gen.u('ogz', n) < 0.6, 8000000 + n
FROM generate_series(1, 55) n;

CREATE TABLE gen.gw3 AS
SELECT g.*, 'settle_' || to_char(g.ts + interval '1 day', 'YYYYMMDD') || '.csv' AS file_name
FROM gen.gw2 g WHERE g.ts + interval '1 day' <= timestamp '2026-07-01 23:59:59'
UNION ALL   -- some lines are re-sent in the following day's file
SELECT g.*, 'settle_' || to_char(g.ts + interval '2 days', 'YYYYMMDD') || '.csv'
FROM gen.gw2 g WHERE gen.u('gresend', g.k) < 0.01 AND g.ts + interval '2 days' <= timestamp '2026-07-02 23:59:59';

INSERT INTO raw.gateway_settlements (file_name, line_no, gateway_ref, txn_time, amount_paise, status, fee_paise)
SELECT file_name, row_number() OVER (PARTITION BY file_name ORDER BY ts, k)::int, gateway_ref,
  CASE WHEN utc THEN to_char(ts - interval '5 hours 30 minutes', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
       ELSE to_char(ts, 'YYYY-MM-DD"T"HH24:MI:SS"+05:30"') END,
  (amt * 100)::bigint::text,
  st,
  CASE WHEN st = 'captured' THEN (round(amt * 100 * CASE method WHEN 'Card' THEN 0.02 WHEN 'NetBanking' THEN 0.012 ELSE 0 END))::bigint::text ELSE '0' END
FROM gen.gw3;

-- =====================================================================
--  RAW: counsellor CDC feed
-- =====================================================================
CREATE TABLE gen.cdc0 AS
SELECT v.id, v.st, v.d,
  CASE WHEN v.d = date '2025-04-01' AND (v.st->>'hired_on')::date < date '2025-04-01'
       THEN v.d + time '02:00' + make_interval(secs => v.id)
       ELSE v.d + time '09:30' + make_interval(mins => gen.ri('cts', v.id * 100000 + (v.d - date '2019-01-01'), 0, 480)) END AS commit_ts,
  CASE WHEN row_number() OVER (PARTITION BY v.id ORDER BY v.d) = 1 THEN 'I' ELSE 'U' END AS op
FROM gen.c_ver v;

INSERT INTO gen.cdc0      -- no-op re-saves: same payload as the current version
SELECT v.id, v.st, v.d + 20 + gen.ri('noopd', v.id, 0, 40), (v.d + 20 + gen.ri('noopd', v.id, 0, 40)) + time '15:10', 'U'
FROM (SELECT DISTINCT ON (id) id, st, d FROM gen.c_ver WHERE gen.u('noop', id) < 0.25 AND d >= '2024-01-01' ORDER BY id, d) v
WHERE NOT EXISTS (SELECT 1 FROM gen.c_ver v2 WHERE v2.id = v.id AND v2.d > v.d AND v2.d <= v.d + 61);

INSERT INTO gen.cdc0 VALUES   -- test records created by mistake and deleted next day
 (901, '{"counsellor_id":901,"full_name":"Test Counsellor","email":"test.counsellor.901@learnova.in","role_level":"Associate","team":"DA-1","manager_id":5,"city_id":1,"hired_on":"2024-05-10","exited_on":null}', '2024-05-10', '2024-05-10 16:45:00', 'I'),
 (901, NULL, '2024-05-11', '2024-05-11 10:05:00', 'D'),
 (902, '{"counsellor_id":902,"full_name":"Dummy User","email":"dummy.902@learnova.in","role_level":"Associate","team":"TE-2","manager_id":9,"city_id":3,"hired_on":"2025-02-03","exited_on":null}', '2025-02-03', '2025-02-03 12:00:00', 'I'),
 (902, '{"counsellor_id":902,"full_name":"Dummy User","email":"dummy.902@learnova.com","role_level":"Associate","team":"TE-2","manager_id":9,"city_id":3,"hired_on":"2025-02-03","exited_on":null}', '2025-02-04', '2025-02-04 09:00:00', 'U'),
 (902, NULL, '2025-02-04', '2025-02-04 09:20:00', 'D');

CREATE TABLE gen.cdc1 AS
SELECT row_number() OVER (ORDER BY commit_ts, id) * 10 + 1000 AS lsn, * FROM gen.cdc0;

CREATE TABLE gen.cdc2 AS
SELECT lsn, op, commit_ts, id, st, lsn::numeric + CASE WHEN gen.u('late', lsn) < 0.10 THEN gen.ri('lateby', lsn, 15, 400) ELSE 0 END AS arrival
FROM gen.cdc1
UNION ALL
SELECT lsn, op, commit_ts, id, st, lsn + gen.ri('redeliver', lsn, 30, 900) + 0.5
FROM gen.cdc1 WHERE gen.u('dupdel', lsn) < 0.08;

INSERT INTO raw.counsellor_cdc (load_seq, lsn, op, commit_ts, counsellor_id, payload)
SELECT row_number() OVER (ORDER BY arrival, lsn), lsn, op, commit_ts, id, st FROM gen.cdc2;

-- =====================================================================
--  Finish
-- =====================================================================
DROP SCHEMA gen CASCADE;
VACUUM ANALYZE;   -- also sets the visibility map, which index-only scans need (L7.01)

SELECT 'crm.leads' AS table_name, count(*) AS rows FROM crm.leads
UNION ALL SELECT 'crm.lead_stage_events', count(*) FROM crm.lead_stage_events
UNION ALL SELECT 'crm.calls', count(*) FROM crm.calls
UNION ALL SELECT 'qa.call_audits', count(*) FROM qa.call_audits
UNION ALL SELECT 'sales.enrolments', count(*) FROM sales.enrolments
UNION ALL SELECT 'fin.payments', count(*) FROM fin.payments
UNION ALL SELECT 'fin.emi_schedule', count(*) FROM fin.emi_schedule
UNION ALL SELECT 'fin.refunds', count(*) FROM fin.refunds
UNION ALL SELECT 'lms.learner_events', count(*) FROM lms.learner_events
UNION ALL SELECT 'cx.nps_responses', count(*) FROM cx.nps_responses
UNION ALL SELECT 'cx.tickets', count(*) FROM cx.tickets
UNION ALL SELECT 'mkt.touchpoints', count(*) FROM mkt.touchpoints
UNION ALL SELECT 'mkt.ad_spend', count(*) FROM mkt.ad_spend
UNION ALL SELECT 'raw.lead_import', count(*) FROM raw.lead_import
UNION ALL SELECT 'raw.gateway_settlements', count(*) FROM raw.gateway_settlements
UNION ALL SELECT 'raw.counsellor_cdc', count(*) FROM raw.counsellor_cdc
ORDER BY 1;
