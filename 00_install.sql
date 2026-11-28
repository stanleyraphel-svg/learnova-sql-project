-- =====================================================================
--  LEARNOVA  ·  God-Level SQL Project — installer
--
--    createdb learnova
--    psql -d learnova -f 00_install.sql
--
--  Run it from the folder that contains the other .sql files.
--  Do NOT use psql -1 / --single-transaction (the seed runs VACUUM).
--  Re-running it rebuilds all the data but KEEPS your progress.
--  (To start from zero: SELECT grader.reset_progress();)
--  Already on v1? Use 00_upgrade.sql instead: much faster, same result.
-- =====================================================================
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
\echo 'Installing Learnova. The seed takes 1-3 minutes...'
\ir 01_schema.sql
\ir 02_seed.sql
\ir 03_grader.sql
\echo ''
\echo 'Checking that your data is identical to the reference data (every row should say OK):'
SELECT * FROM grader.verify_install();
\echo ''
\echo 'Ready. Open CHALLENGES.md, then try:   SELECT * FROM grader.board;'
