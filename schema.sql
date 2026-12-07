-- P7 Email Deliverability Watchdog: Supabase (Postgres) tables
-- Run in the Supabase SQL editor before importing the workflows.

-- 1. DNS Watchdog: one row per record checked per run
create table if not exists dns_checks (
  id                                     bigint generated always as identity primary key,
  created_at                             timestamptz default now(),
  checked_at                             timestamptz,
  "record_type (MX, SPF, DKIM, DMARC)"   text,
  expected_value                         text,
  found_value                            text,
  "status (pass, fail, missing)"         text
);

-- 2. Blacklist Watchdog: one row per list per target per run
create table if not exists blacklist_checks (
  id          bigint generated always as identity primary key,
  created_at  timestamptz default now(),
  checked_at  timestamptz,
  list_name   text,          -- e.g. SpamCop, Spamhaus ZEN, TEST SURBL
  target      text,          -- sending IP or domain
  result      text,          -- clean | listed | unknown | unverified
  raw_answer  text,          -- e.g. 127.0.0.2
  alert       text           -- 'true' when a Telegram alert was sent
);

-- 3. DMARC Reader: one row per sending IP per aggregate report
create table if not exists dmarc_reports (
  id           bigint generated always as identity primary key,
  created_at   timestamptz default now(),
  report_id    text not null,
  reporter     text,          -- e.g. google.com
  date_begin   timestamptz,
  date_end     timestamptz,
  policy       text,          -- published policy: none | quarantine | reject
  source_ip    text not null,
  count        integer,
  disposition  text,
  dkim_result  text,          -- policy_evaluated (aligned) result
  spf_result   text,          -- policy_evaluated (aligned) result
  header_from  text,
  -- one report holds many IPs, so identity is report + IP.
  -- Lets the workflow upsert, so reprocessing a report never double-counts.
  constraint dmarc_reports_report_ip_key unique (report_id, source_ip)
);

-- 4. Manual seed placement tests: one row per seed inbox per test
create table if not exists placement_tests (
  id          bigint generated always as identity primary key,
  created_at  timestamptz default now(),
  test_date   date,
  seed        text,          -- e.g. Gmail 1, Outlook
  provider    text,          -- gmail | outlook | yahoo
  placement   text,          -- inbox | promotions | spam
  notes       text
);
