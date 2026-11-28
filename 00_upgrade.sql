-- =====================================================================
--  LEARNOVA  ·  Upgrade an existing install to v2
--
--    psql -d learnova -f 00_upgrade.sql        (run it from the project folder)
--
--  Replaces the grader only. Your data, the objects you built and your
--  progress (grader.attempts) are all kept. Takes a few seconds.
--  New in v2: Level 0 (the data/ folder), SELECT * FROM grader.why;,
--  timed challenges measured against your own machine.
-- =====================================================================
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
\echo 'Upgrading the grader to v2 (your progress is kept)...'
\ir 03_grader.sql
\echo ''
\echo 'Checking that your data is identical to the reference data (every table should be OK):'
SELECT status, count(*) AS tables FROM grader.verify_install() GROUP BY status;
\echo ''
\echo 'Done. Try:   SELECT * FROM grader.scoreboard;'
