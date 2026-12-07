# Email Deliverability Watchdog

Automated monitoring for an outbound email setup: DNS authentication, blacklists and DMARC reports, checked every day, stored in Postgres, with a Telegram alert only when something new breaks.

Built with **n8n**, **Supabase (Postgres)**, **Google DNS-over-HTTPS** and **Telegram**. Total cost: about ₹530 (domain + mailbox); everything else runs on free tiers.

---

## Why this exists

Outbound email fails silently. If a DKIM record breaks or a sending IP lands on a blacklist, the sending tool still reports "sent" and even "delivered", because a spam folder counts as delivered. Reply rates drop, and teams usually notice weeks later, from a pipeline dip.

This project makes those failures visible within a day, keeps a history of every check, and alerts only on problems worth a human's attention.

## What it does

| Workflow | Trigger | What it checks | Alerts when |
| --- | --- | --- | --- |
| **DNS Watchdog** | Daily, 09:00 IST | SPF, DMARC, two DKIM selectors, MX | A record is missing, wrong, or duplicated |
| **Blacklist Watchdog** | Daily, 09:15 IST | Real sending IPs (from DMARC reports) and the domain against SpamCop, Spamhaus ZEN/DBL, PSBL, UCEPROTECT L3, SURBL, plus canary tests | A real listing appears, or a working canary stops detecting |
| **DMARC Reader** | New report email (IMAP) | Parses DMARC aggregate XML into one row per sending IP | An IP fails both aligned SPF and DKIM |
| **Error Alert** | Any watchdog crashes | n8n Error Workflow | Always, with the failed node, error and execution link |

## Architecture

```mermaid
flowchart LR
    subgraph Sending
        D[Domain + mailbox<br/>SPF · DKIM · DMARC]
        I[Instantly warm-up]
    end
    subgraph n8n
        W1[DNS Watchdog]
        W2[Blacklist Watchdog]
        W3[DMARC Reader]
        E[Error Alert]
    end
    G[(Google DNS-over-HTTPS)]
    S[(Supabase Postgres)]
    T[Telegram]
    R[Google DMARC reports] -->|IMAP| W3
    W1 --> G
    W2 --> G
    W1 & W2 & W3 --> S
    S -->|recent sending IPs| W2
    W1 & W2 & W3 -->|failures only| T
    W1 & W2 & W3 -.->|on crash| E --> T
```

## Design decisions

- **Alert on what's new, not what's known.** Every check is logged; only real changes alert. Known, accepted issues (UCEPROTECT L3 lists GoDaddy's whole network; Spamhaus can't be queried from public DNS) are logged with alerts off, so real alerts aren't drowned out.
- **Test every monitor with a known positive.** Each blacklist has a canary: an address the list guarantees is always listed. If a canary comes back "clean", the check itself is broken.
- **Blacklist targets come from real data.** GoDaddy sends from a pool of shared IPs. The Blacklist Watchdog queries `dmarc_reports` for every sending IP seen in the last 7 days instead of hardcoding one.
- **Idempotent DMARC ingestion.** Rows are unique on `(report_id, source_ip)` and written with upsert, so reprocessing a report never double-counts.
- **DMARC judged on `policy_evaluated`.** That's the aligned result receivers actually enforce, not the raw `auth_results`.
- **Alerts on Telegram, not email.** If email is what's broken, an email alert may never arrive.
- **A watchdog for the watchdogs.** An n8n Error Workflow alerts if any workflow crashes, so silence always means healthy, never broken.

## The Spamhaus finding

Early runs showed Spamhaus as "clean" for every sending IP. Canary tests proved the result was meaningless: Spamhaus's own test addresses, which are always listed, also came back "clean". Spamhaus silently refuses queries arriving through public resolvers such as Google DNS, returning nothing rather than an error.

Fix: a "clean" answer from Spamhaus is now recorded as **unverified**, its canaries are flagged `known_broken` so they don't alert daily, and Spamhaus is checked manually once a week. A green light that was never tested is worse than no light.

## Results so far

- **Authentication:** SPF, DKIM, DMARC and Microsoft compauth all pass.
- **First DMARC report** (Google, 5 Dec 2026): 3 emails from 3 GoDaddy IPs, all passing aligned SPF and DKIM.
- **Blacklists:** clean on SpamCop and PSBL; listed on UCEPROTECT L3 (network-wide, alert off); Spamhaus unverified; all working canaries detecting correctly.
- **Week 0 seed placement:** Gmail 2/2 inbox; Outlook junk (SCL 5); Yahoo spam. Authentication passed everywhere, so this points to reputation (new domain, shared IP) and content, not configuration. Warm-up started 6 Dec 2026; weekly re-tests follow.

## Repo structure

```
README.md
schema.sql                 Supabase table definitions
dns-watchdog.json          n8n workflow
blacklist-watchdog.json    n8n workflow
dmarc-reader.json          n8n workflow
error-alert.json           n8n workflow
```

## Setup

1. **Tables:** run `schema.sql` in the Supabase SQL editor.
2. **Credentials in n8n:** create Postgres (Supabase connection), IMAP (the mailbox receiving DMARC reports) and Telegram (bot token) credentials. Keep secrets in n8n Credentials only.
3. **Import** the four workflow JSON files and attach the credentials to each node that needs one.
4. **Edit for your domain:** the check list in DNS Watchdog's `Check list` node, the domain entries in Blacklist Watchdog's `Blacklist list` node, and `YOUR_TELEGRAM_CHAT_ID` in every Telegram node.
5. **DMARC reports:** make sure your DMARC record has `rua=mailto:<the IMAP mailbox>`.
6. **Connect errors:** in each watchdog, Settings → Error workflow → Error Alert. Set the timezone, then activate.

## Limitations

- One domain and one mailbox; no live campaign data yet (the mailbox is warming up).
- Spamhaus can't be verified through public DNS; it is checked manually.
- Seed placement uses 4 inboxes, and the two Gmail seeds have account history that may favour inbox placement.
- Check lists live in Code nodes rather than a config table.
- The Error Alert has been tested with a forced crash, not a real outage.

## Roadmap

- Move DMARC from `p=none` to `p=quarantine` after two clean weeks of reports, then `p=reject`.
- Config table for domains and mailboxes so the system scales past one domain.
- Spamhaus Data Query Service key or a private resolver for real Spamhaus checks.
- Pull bounces, replies and complaints per mailbox from the sending tool's API; auto-pause campaigns on a failing domain.
- Incident log to report time-to-detect and time-to-recover.
