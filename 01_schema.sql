-- =====================================================================
--  LEARNOVA  ·  God-Level SQL Project for PostgreSQL 15+
--  File 01 — Schema (DDL)
--
--  Learnova is a fictional Indian edtech company. Leads come in from
--  marketing, counsellors call them, some enrol into cohort-based
--  programs, pay in full / EMI / loan, learn on the LMS, raise support
--  tickets and answer NPS surveys. A "raw" landing zone holds messy
--  files exactly as they arrived from outside systems.
--
--  Indexes beyond primary keys / unique constraints are DELIBERATELY
--  missing. Level 7 asks you to design them.
-- =====================================================================
\set ON_ERROR_STOP on
SET client_encoding = 'UTF8';
SET client_min_messages = warning;

CREATE EXTENSION IF NOT EXISTS btree_gist;   -- needed for the EXCLUDE constraint on price history

DROP SCHEMA IF EXISTS ref, crm, qa, sales, fin, lms, cx, mkt, raw, gen CASCADE;

CREATE SCHEMA ref;   COMMENT ON SCHEMA ref   IS 'Reference / master data';
CREATE SCHEMA crm;   COMMENT ON SCHEMA crm   IS 'Leads, counsellors, funnel stages, calls';
CREATE SCHEMA qa;    COMMENT ON SCHEMA qa    IS 'Quality team: sales-call audits';
CREATE SCHEMA sales; COMMENT ON SCHEMA sales IS 'Enrolments (orders)';
CREATE SCHEMA fin;   COMMENT ON SCHEMA fin   IS 'Payments, EMI schedules, refunds';
CREATE SCHEMA lms;   COMMENT ON SCHEMA lms   IS 'Cohorts and learner activity events';
CREATE SCHEMA cx;    COMMENT ON SCHEMA cx    IS 'Customer experience: NPS and support tickets';
CREATE SCHEMA mkt;   COMMENT ON SCHEMA mkt   IS 'Marketing spend and pre-lead touchpoints';
CREATE SCHEMA raw;   COMMENT ON SCHEMA raw   IS 'Landing zone. Everything is text, nothing is trusted';

-- ---------------------------------------------------------------------
--  REF
-- ---------------------------------------------------------------------
CREATE TABLE ref.cities (
    city_id     smallint PRIMARY KEY,
    city        text     NOT NULL UNIQUE,
    state       text     NOT NULL,
    tier        smallint NOT NULL CHECK (tier BETWEEN 1 AND 3)
);

CREATE TABLE ref.city_aliases (
    alias       text     PRIMARY KEY,          -- always lower-case, trimmed
    city_id     smallint NOT NULL REFERENCES ref.cities
);
COMMENT ON TABLE ref.city_aliases IS 'Known spellings of city names. Lookup key is lower(trim(alias)). Not every spelling seen in raw data is here.';

CREATE TABLE ref.programs (
    program_id      smallint PRIMARY KEY,
    program_code    text     NOT NULL UNIQUE,
    program_name    text     NOT NULL UNIQUE,
    vertical        text     NOT NULL CHECK (vertical IN ('DA','TE','BU')),  -- Data & AI / Tech / Business
    duration_weeks  smallint NOT NULL CHECK (duration_weeks > 0),
    launched_on     date     NOT NULL,
    retired_on      date,
    CHECK (retired_on IS NULL OR retired_on > launched_on)
);

CREATE TABLE ref.program_prices (
    program_id    smallint      NOT NULL REFERENCES ref.programs,
    valid_during  daterange     NOT NULL,
    list_price    numeric(10,2) NOT NULL CHECK (list_price > 0),
    PRIMARY KEY (program_id, valid_during),
    EXCLUDE USING gist (program_id WITH =, valid_during WITH &&)   -- no overlapping prices per program
);
COMMENT ON TABLE ref.program_prices IS 'Price history. valid_during is a half-open daterange [from, to).';

CREATE TABLE ref.holidays (
    holiday_date  date PRIMARY KEY,
    holiday_name  text NOT NULL
);
COMMENT ON TABLE ref.holidays IS 'Company holidays. Support business hours are Mon–Sat 09:00–18:00 excluding these dates.';

-- ---------------------------------------------------------------------
--  CRM
-- ---------------------------------------------------------------------
CREATE TABLE crm.counsellors (
    counsellor_id  int      PRIMARY KEY,
    full_name      text     NOT NULL,
    email          text     NOT NULL UNIQUE,
    role_level     text     NOT NULL CHECK (role_level IN ('Head','Manager','Team Lead','Senior','Associate')),
    team           text     NOT NULL,
    manager_id     int      REFERENCES crm.counsellors,
    city_id        smallint REFERENCES ref.cities,
    hired_on       date     NOT NULL,
    exited_on      date,
    CHECK (exited_on IS NULL OR exited_on >= hired_on)
);
COMMENT ON TABLE crm.counsellors IS 'CURRENT state only (as of 2026-06-30). Full change history lives in raw.counsellor_cdc.';

CREATE TABLE crm.leads (
    lead_id        bigint    PRIMARY KEY,
    created_at     timestamp NOT NULL,
    full_name      text      NOT NULL,
    email          text      NOT NULL,
    phone          text      NOT NULL CHECK (phone ~ '^[6-9][0-9]{9}$'),
    city_id        smallint  REFERENCES ref.cities,
    source         text      NOT NULL CHECK (source IN ('Google Ads','Meta Ads','Organic','Referral','Webinar','Partner','Affiliate')),
    campaign       text,
    program_id     smallint  NOT NULL REFERENCES ref.programs,
    counsellor_id  int       REFERENCES crm.counsellors,
    referred_by    bigint    REFERENCES crm.leads,
    is_test        boolean   NOT NULL DEFAULT false
);
COMMENT ON COLUMN crm.leads.is_test IS 'Internal QA leads. Exclude from every business metric unless told otherwise.';
COMMENT ON COLUMN crm.leads.referred_by IS 'Lead that referred this lead (source = Referral). Referral chains can be several levels deep.';
COMMENT ON TABLE  crm.leads IS 'One row per sign-up. The same PERSON can sign up more than once (same email and/or same phone).';

CREATE TABLE crm.lead_stage_events (
    event_id     bigint    PRIMARY KEY,
    lead_id      bigint    NOT NULL REFERENCES crm.leads,
    stage        text      NOT NULL CHECK (stage IN ('New','Contacted','Qualified','Demo Attended','Application','Payment Initiated','Enrolled','Lost')),
    changed_at   timestamp NOT NULL
);
COMMENT ON TABLE crm.lead_stage_events IS 'Funnel history. Stages can be skipped (Demo Attended) and repeated (a Lost lead can be Contacted again).';

CREATE TABLE crm.calls (
    call_id        bigint    PRIMARY KEY,
    lead_id        bigint    NOT NULL REFERENCES crm.leads,
    counsellor_id  int       NOT NULL REFERENCES crm.counsellors,
    call_start     timestamp NOT NULL,
    duration_sec   int       NOT NULL CHECK (duration_sec >= 0),
    outcome        text      NOT NULL CHECK (outcome IN ('Connected','No Answer','Busy','Callback Requested','Wrong Number'))
);

-- ---------------------------------------------------------------------
--  QA
-- ---------------------------------------------------------------------
CREATE TABLE qa.call_audits (
    audit_id     int       PRIMARY KEY,
    call_id      bigint    NOT NULL UNIQUE REFERENCES crm.calls,
    auditor      text      NOT NULL,
    audited_at   timestamp NOT NULL,
    score        smallint  NOT NULL CHECK (score BETWEEN 0 AND 100),
    mis_selling  boolean   NOT NULL,
    issues       text[]    NOT NULL DEFAULT '{}'
);
COMMENT ON COLUMN qa.call_audits.issues IS 'Zero or more of: fee_misquote, false_placement_promise, pressure_tactics, no_refund_disclosure, poor_needs_discovery';

-- ---------------------------------------------------------------------
--  LMS cohorts, SALES, FIN
-- ---------------------------------------------------------------------
CREATE TABLE lms.cohorts (
    cohort_id    int      PRIMARY KEY,
    program_id   smallint NOT NULL REFERENCES ref.programs,
    cohort_code  text     NOT NULL UNIQUE,
    start_date   date     NOT NULL,
    end_date     date     NOT NULL,
    capacity     int      NOT NULL CHECK (capacity > 0),
    CHECK (end_date > start_date)
);

CREATE TABLE sales.enrolments (
    enrolment_id      int           PRIMARY KEY,
    lead_id           bigint        NOT NULL REFERENCES crm.leads,
    program_id        smallint      NOT NULL REFERENCES ref.programs,
    cohort_id         int           NOT NULL REFERENCES lms.cohorts,
    counsellor_id     int           NOT NULL REFERENCES crm.counsellors,
    enrolled_at       timestamp     NOT NULL,
    list_price        numeric(10,2) NOT NULL,
    discount_pct      numeric(5,2)  NOT NULL CHECK (discount_pct BETWEEN 0 AND 100),
    net_fee           numeric(10,2) GENERATED ALWAYS AS (round(list_price * (1 - discount_pct / 100), 2)) STORED,
    payment_plan      text          NOT NULL CHECK (payment_plan IN ('Full','EMI-6','EMI-12','Loan')),
    status            text          NOT NULL CHECK (status IN ('Active','Completed','Dropped','Refunded')),
    status_changed_at timestamp
);
COMMENT ON TABLE sales.enrolments IS 'One row per enrolment. A learner (lead_id) can have several enrolments (upsell into a second program).';
COMMENT ON COLUMN sales.enrolments.status_changed_at IS 'When the enrolment moved into its current status (drop / refund / completion). NULL while Active.';

CREATE TABLE fin.emi_schedule (
    enrolment_id    int           NOT NULL REFERENCES sales.enrolments,
    installment_no  smallint      NOT NULL CHECK (installment_no > 0),
    due_date        date          NOT NULL,
    amount_due      numeric(10,2) NOT NULL CHECK (amount_due > 0),
    PRIMARY KEY (enrolment_id, installment_no)
);
COMMENT ON TABLE fin.emi_schedule IS 'Only for EMI-6 / EMI-12 plans. Installment 0 does not exist: the down payment is not part of the schedule.';

CREATE TABLE fin.payments (
    payment_id    bigint        PRIMARY KEY,
    enrolment_id  int           NOT NULL REFERENCES sales.enrolments,
    paid_at       timestamp     NOT NULL,
    amount        numeric(10,2) NOT NULL CHECK (amount > 0),
    method        text          NOT NULL CHECK (method IN ('UPI','Card','NetBanking','Loan Disbursal')),
    status        text          NOT NULL CHECK (status IN ('Success','Failed')),
    gateway_ref   text          UNIQUE,
    is_down_payment boolean     NOT NULL DEFAULT false
);
COMMENT ON TABLE fin.payments IS 'All payment attempts. Only status = Success moves money. Loan disbursals have no gateway_ref.';

CREATE TABLE fin.refunds (
    refund_id     int           PRIMARY KEY,
    enrolment_id  int           NOT NULL REFERENCES sales.enrolments,
    refunded_at   timestamp     NOT NULL,
    amount        numeric(10,2) NOT NULL CHECK (amount > 0),
    reason        text          NOT NULL
);

-- ---------------------------------------------------------------------
--  LMS events, CX, MKT
-- ---------------------------------------------------------------------
CREATE TABLE lms.learner_events (
    event_id      bigint    PRIMARY KEY,
    enrolment_id  int       NOT NULL REFERENCES sales.enrolments,
    event_ts      timestamp NOT NULL,
    event_type    text      NOT NULL CHECK (event_type IN ('login','video_play','quiz_submit','assignment_submit','live_class_join','logout')),
    payload       jsonb     NOT NULL
);
COMMENT ON COLUMN lms.learner_events.payload IS
 'App >= 5.0: {"device":{"os":"android|ios|web","app_version":"5.x.y"}, ...type fields}. '
 'App < 5.0 (legacy): {"platform":"Android|iOS|Web","app_ver":"4.x.y", ...}. Type fields: '
 'video_play {video_id,module,watch_sec,speed}; quiz_submit {quiz_id,module,score,max_score,attempt}; '
 'assignment_submit {assignment_id,module,late,grade}; live_class_join {class_id,minutes_attended}.';

CREATE TABLE cx.nps_responses (
    response_id   int       PRIMARY KEY,
    enrolment_id  int       NOT NULL REFERENCES sales.enrolments,
    touchpoint    text      NOT NULL CHECK (touchpoint IN ('Onboarding','Mid-Program','Completion')),
    responded_at  timestamp NOT NULL,
    score         smallint  NOT NULL CHECK (score BETWEEN 0 AND 10),
    comment       text
);

CREATE TABLE cx.tickets (
    ticket_id          int       PRIMARY KEY,
    enrolment_id       int       NOT NULL REFERENCES sales.enrolments,
    opened_at          timestamp NOT NULL,
    category           text      NOT NULL CHECK (category IN ('Payment','Technical','Content','Placement','Refund','Certificate')),
    priority           text      NOT NULL CHECK (priority IN ('P1','P2','P3')),
    first_response_at  timestamp,
    resolved_at        timestamp,
    csat               smallint  CHECK (csat BETWEEN 1 AND 5),
    tags               text[]    NOT NULL DEFAULT '{}'
);
COMMENT ON TABLE cx.tickets IS 'SLA for first response, in BUSINESS hours (Mon-Sat 09:00-18:00, minus ref.holidays): P1 = 1h, P2 = 4h, P3 = 8h. csat <= 2 is a DSAT.';

CREATE TABLE mkt.ad_spend (
    spend_date   date          NOT NULL,
    source       text          NOT NULL,
    campaign     text          NOT NULL,
    impressions  int           NOT NULL,
    clicks       int           NOT NULL,
    spend        numeric(12,2) NOT NULL,
    PRIMARY KEY (spend_date, campaign)
);

CREATE TABLE mkt.touchpoints (
    touch_id   bigint    PRIMARY KEY,
    lead_id    bigint    NOT NULL REFERENCES crm.leads,
    touch_ts   timestamp NOT NULL,
    channel    text      NOT NULL,
    campaign   text
);
COMMENT ON TABLE mkt.touchpoints IS 'Marketing touches BEFORE the lead was created. The last touch always equals crm.leads.source.';

-- ---------------------------------------------------------------------
--  RAW landing zone (all text, as received)
-- ---------------------------------------------------------------------
CREATE TABLE raw.lead_import (
    source_file   text NOT NULL,
    row_in_file   int  NOT NULL,
    name          text,
    email         text,
    phone         text,
    city          text,
    signup_date   text,
    program       text,
    fee_quoted    text,
    PRIMARY KEY (source_file, row_in_file)
);
COMMENT ON TABLE raw.lead_import IS 'Offline / partner lead files. Mixed date formats, money formats, phone formats, casing, null tokens, duplicates.';

CREATE TABLE raw.gateway_settlements (
    file_name     text NOT NULL,
    line_no       int  NOT NULL,
    gateway_ref   text,
    txn_time      text,
    amount_paise  text,
    status        text,
    fee_paise     text,
    PRIMARY KEY (file_name, line_no)
);
COMMENT ON TABLE raw.gateway_settlements IS 'Daily settlement files from the payment gateway. Amounts in paise. Timestamps ISO-8601 with offset. A transaction may appear in more than one file.';

CREATE TABLE raw.counsellor_cdc (
    load_seq       bigint    PRIMARY KEY,
    lsn            bigint    NOT NULL,
    op             char(1)   NOT NULL,
    commit_ts      timestamp NOT NULL,
    counsellor_id  int       NOT NULL,
    payload        jsonb
);
COMMENT ON TABLE raw.counsellor_cdc IS
 'Change-data-capture feed of the HR/CRM counsellor table. op: I/U/D. payload = full row AFTER the change (NULL for D). '
 'Events can be delivered more than once and out of order: the true order is lsn, load_seq is arrival order.';
