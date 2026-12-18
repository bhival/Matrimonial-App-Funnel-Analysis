/*
Matrimonial-App-Funnel-Analysis
12 business questions for MySQL 8.0+ | All amounts in INR
*/

-- Use the same database as the import script.
-- The data covers 1 April to 30 September 2026. All times are in UTC.
CREATE DATABASE IF NOT EXISTS matrimonial_funnel CHARACTER SET utf8mb4;
USE matrimonial_funnel;

-- View 1. Keep one row per website visitor and campaign.
-- A visitor can land twice. Use the first visit and check for a later store click.
CREATE OR REPLACE VIEW v_web_visits AS
SELECT visitor_id, campaign_id, acquisition_channel, platform,
       MIN(CASE WHEN event_name = 'landing_page_view' THEN event_time_utc END) AS landed_at,
       MAX(CASE WHEN event_name = 'app_store_click' THEN event_time_utc END) AS clicked_at
FROM web_events
WHERE event_time_utc <> ''
GROUP BY visitor_id, campaign_id, acquisition_channel, platform
HAVING landed_at IS NOT NULL;


-- View 2. Follow one interest through acceptance, first message and reply.
-- If A sends an interest to B, only a message from B back to A counts as a reply.
-- LEFT JOIN keeps the interests that never received a response.
CREATE OR REPLACE VIEW v_interest_conversations AS
SELECT i.thread_id, i.sender_user_id,
       CAST(i.event_time_utc AS DATETIME) AS interest_at,
       MIN(a.event_time_utc) AS accepted_at,
       MIN(m.event_time_utc) AS message_at,
       MIN(r.event_time_utc) AS reply_at
FROM app_events i
LEFT JOIN app_events a
       ON a.thread_id = i.thread_id AND a.event_name = 'interest_accepted'
      AND a.sender_user_id = i.recipient_user_id
      AND a.event_time_utc >= i.event_time_utc
LEFT JOIN app_events m
       ON m.thread_id = i.thread_id AND m.event_name = 'message_sent'
      AND m.sender_user_id = i.sender_user_id
      AND m.event_time_utc >= i.event_time_utc
LEFT JOIN app_events r
       ON r.thread_id = i.thread_id AND r.event_name = 'message_sent'
      AND r.sender_user_id = i.recipient_user_id
      AND r.recipient_user_id = i.sender_user_id
      AND r.event_time_utc > m.event_time_utc
WHERE i.event_name = 'interest_sent' AND i.event_time_utc <> ''
GROUP BY i.thread_id, i.sender_user_id, i.event_time_utc;


-- View 3. Keep the first date each member reached a milestone.
-- A member might get a reply to their second interest before their first.
-- MIN finds the earliest reply across all their conversations.
CREATE OR REPLACE VIEW v_member_dates AS
SELECT u.user_id, u.app_instance_id,
       u.signup_time_utc AS signup_at,
       COALESCE(NULLIF(u.profile_managed_by, ''), 'Unknown') AS managed_by,
       CAST(MIN(e.event_time_utc) AS DATETIME) AS profile_at,
       MIN(c.interest_at) AS interest_at,
       CAST(MIN(c.reply_at) AS DATETIME) AS reply_at,
       MIN(p.payment_time_utc) AS purchase_at
FROM users u
LEFT JOIN app_events e
       ON e.user_id = u.user_id AND e.event_name = 'profile_completed'
      AND e.event_time_utc <> ''
LEFT JOIN v_interest_conversations c ON c.sender_user_id = u.user_id
LEFT JOIN payments p ON p.user_id = u.user_id AND p.payment_status = 'Success'
GROUP BY u.user_id, u.app_instance_id, u.signup_time_utc, u.profile_managed_by;


-- View 4. Start with the first app open, including people who never signed up.
-- Each step has a start time and the time the person reached the next step.
-- Use the first two steps in Q03 and all three in Q12.
CREATE OR REPLACE VIEW v_steps AS
WITH first_opens AS (
    SELECT app_instance_id, CAST(MIN(event_time_utc) AS DATETIME) AS opened
    FROM app_events
    WHERE event_name = 'first_open' AND event_time_utc <> ''
    GROUP BY app_instance_id
),
journey AS (
    SELECT o.opened, m.signup_at, m.profile_at, m.interest_at, m.purchase_at
    FROM first_opens o
    LEFT JOIN v_member_dates m
           ON m.app_instance_id = o.app_instance_id AND m.signup_at >= o.opened
)
SELECT 1 AS id, 'First open to signup' AS step, opened,
       opened AS start_at, signup_at AS next_at, purchase_at
FROM journey
UNION ALL
SELECT 2, 'Signup to completed profile', opened, signup_at, profile_at, purchase_at
FROM journey
UNION ALL
SELECT 3, 'Completed profile to interest', opened, profile_at, interest_at, purchase_at
FROM journey
WHERE profile_at >= signup_at;

-- =========================== SETUP END ===========================


-- ================= ACQUISITION AND ONBOARDING ====================

-- Q01. Which campaigns attract clicks and acquire first-time buyers at the lowest cost?
-- Match each first purchase to the day the visitor landed on the website.
-- Give every visitor 30 days to buy. Count a buyer only once per campaign day and platform.
WITH daily_buyers AS (
    SELECT DATE(w.landed_at) AS report_date, w.campaign_id, w.platform,
           COUNT(DISTINCT m.user_id) AS buyers
    FROM v_web_visits w
    JOIN app_events a
      ON a.attributed_visitor_id = w.visitor_id AND a.campaign_id = w.campaign_id
    JOIN v_member_dates m ON m.app_instance_id = a.app_instance_id
    WHERE w.campaign_id <> ''
      AND m.purchase_at >= w.landed_at
      AND m.purchase_at < DATE_ADD(w.landed_at, INTERVAL 30 DAY)
    GROUP BY DATE(w.landed_at), w.campaign_id, w.platform
),
-- Missing spend affects acquisition cost only. Keep those clicks and impressions.
campaigns AS (
    SELECT a.campaign_name,
           SUM(a.impressions) AS impressions,
           SUM(a.clicks) AS clicks,
           SUM(COALESCE(b.buyers, 0)) AS matched_first_buyers,
           SUM(CAST(NULLIF(a.spend, '') AS DECIMAL(12,2))) AS known_spend_inr,
           COUNT(*) - COUNT(NULLIF(a.spend, '')) AS rows_missing_spend,
           SUM(CASE WHEN a.spend <> '' THEN COALESCE(b.buyers, 0) ELSE 0 END) AS buyers_for_cac
    FROM campaign_daily a
    LEFT JOIN daily_buyers b
           ON b.report_date = a.report_date AND b.campaign_id = a.campaign_id
          AND b.platform = a.platform
    WHERE a.report_date < DATE_SUB('2026-10-01', INTERVAL 30 DAY)
    GROUP BY a.campaign_name
)
SELECT campaign_name, impressions, clicks,
       ROUND(100.0 * clicks / NULLIF(impressions, 0), 2) AS ctr_pct,
       matched_first_buyers, known_spend_inr, rows_missing_spend, buyers_for_cac,
       ROUND(known_spend_inr / NULLIF(buyers_for_cac, 0), 2) AS cac_inr
FROM campaigns
ORDER BY cac_inr;


-- Q02. Where do people drop off on the website and in the store?
-- The website tracks individual visitors. The store gives daily totals.
-- Use each source's own visitor count to calculate its conversion rate.
WITH steps AS (
    SELECT acquisition_channel,
           COALESCE(NULLIF(platform, ''), 'Unknown') AS platform,
           'Website to store click' AS step,
           COUNT(*) AS entrants,
           COUNT(CASE WHEN clicked_at >= landed_at THEN 1 END) AS converted
    FROM v_web_visits
    GROUP BY acquisition_channel, platform
    UNION ALL
    SELECT acquisition_channel, platform, 'Store visit to download',
           SUM(store_visitors), SUM(first_time_downloads)
    FROM store_daily
    GROUP BY acquisition_channel, platform
)
SELECT acquisition_channel, platform, step, entrants, converted,
       entrants - converted AS lost,
       ROUND(100.0 * converted / NULLIF(entrants, 0), 2) AS conversion_pct
FROM steps
ORDER BY acquisition_channel, platform, step DESC;


-- Q03. Which onboarding step loses the most people within seven days of first open?
-- Both steps share the same deadline. A person who signs up on day six
-- has only the rest of that first week to complete their profile.
WITH step_counts AS (
    SELECT step, COUNT(*) AS entrants,
           COUNT(CASE WHEN next_at >= start_at
                       AND next_at < DATE_ADD(opened, INTERVAL 7 DAY) THEN 1 END) AS converted
    FROM v_steps
    WHERE id IN (1, 2)
      AND start_at < DATE_ADD(opened, INTERVAL 7 DAY)
      AND DATE_ADD(opened, INTERVAL 7 DAY) <= '2026-10-01'
    GROUP BY step
)
SELECT step, entrants, converted,
       entrants - converted AS people_lost,
       ROUND(100.0 * converted / entrants, 2) AS conversion_pct,
       ROUND(100.0 * (entrants - converted) / entrants, 2) AS dropoff_pct
FROM step_counts
ORDER BY step;


-- ===================== INTERESTS AND REPLIES =====================

-- Q04. Which profile managers are least likely to send an interest within seven days?
-- Start the week when the profile is complete. Each profile counts once.
WITH profiles AS (
    SELECT managed_by,
           CASE WHEN interest_at >= profile_at
                 AND interest_at < DATE_ADD(profile_at, INTERVAL 7 DAY)
                THEN 1 ELSE 0 END AS sent
    FROM v_member_dates
    WHERE DATE_ADD(profile_at, INTERVAL 7 DAY) <= '2026-10-01'
)
SELECT managed_by,
       COUNT(*) AS profiles,
       SUM(sent) AS senders,
       SUM(1 - sent) AS no_interest_in_7d,
       ROUND(100 * AVG(sent), 2) AS first_interest_pct
FROM profiles
GROUP BY managed_by
ORDER BY first_interest_pct;


-- Q05. Where does the first interest fail to become a two-way conversation?
-- Follow only the first interest each member sent. All three steps must
-- happen in that same conversation within seven days of sending the interest.
WITH interests AS (
    SELECT accepted_at, message_at, reply_at,
           DATE_ADD(interest_at, INTERVAL 7 DAY) AS deadline,
           ROW_NUMBER() OVER (PARTITION BY sender_user_id ORDER BY interest_at, thread_id) AS interest_no
    FROM v_interest_conversations
),
totals AS (
    SELECT COUNT(*) AS sent,
           COUNT(CASE WHEN accepted_at < deadline THEN 1 END) AS accepted,
           COUNT(CASE WHEN message_at >= accepted_at AND message_at < deadline THEN 1 END) AS messaged,
           COUNT(CASE WHEN message_at >= accepted_at AND reply_at < deadline THEN 1 END) AS replied
    FROM interests
    WHERE interest_no = 1 AND deadline <= '2026-10-01'
),
steps AS (
    SELECT 1 AS step_no, 'Interest to acceptance' AS step, sent AS entrants, accepted AS converted
    FROM totals
    UNION ALL
    SELECT 2, 'Acceptance to first message', accepted, messaged FROM totals
    UNION ALL
    SELECT 3, 'First message to reply', messaged, replied FROM totals
)
SELECT step, entrants, converted,
       entrants - converted AS senders_lost,
       ROUND(100.0 * converted / NULLIF(entrants, 0), 2) AS conversion_pct
FROM steps
ORDER BY step_no;


-- Q06. What share of new users receive a reply in seven days, and how long does it take?
-- Count every eligible signup in the rate. Only members who received a reply
-- in their first week have a waiting time.
WITH reply_times AS (
    SELECT CASE WHEN reply_at >= signup_at AND reply_at < DATE_ADD(signup_at, INTERVAL 7 DAY)
                THEN TIMESTAMPDIFF(SECOND, signup_at, reply_at) / 3600.0 END AS hours_waited
    FROM v_member_dates
    WHERE DATE_ADD(signup_at, INTERVAL 7 DAY) <= '2026-10-01'
),
-- Sort longest to shortest so missing replies come last.
ranked AS (
    SELECT hours_waited,
           ROW_NUMBER() OVER (ORDER BY hours_waited DESC) AS position_no,
           COUNT(hours_waited) OVER () AS replies
    FROM reply_times
)
-- With five replies take row 3. With six replies average rows 3 and 4.
SELECT COUNT(*) AS eligible_signups,
       COUNT(hours_waited) AS replied_in_7d,
       ROUND(100.0 * COUNT(hours_waited) / NULLIF(COUNT(*), 0), 2) AS reply_pct,
       ROUND(AVG(CASE WHEN position_no BETWEEN FLOOR((replies + 1) / 2) AND FLOOR((replies + 2) / 2)
                      THEN hours_waited END), 2) AS median_hours_to_reply
FROM ranked;


-- ====================== PREMIUM CONVERSION =======================

-- Q07. Are newer signup cohorts more likely to purchase by day 7, 14 or 30?
-- Group signups by Monday. Give everyone in the week enough time to buy.
-- Someone who buys on day 10 counts in the 14-day and 30-day results.
WITH cohorts AS (
    SELECT DATE_SUB(DATE(signup_at), INTERVAL WEEKDAY(signup_at) DAY) AS signup_week,
           signup_at, purchase_at
    FROM v_member_dates
),
periods AS (
    SELECT 7 AS days_after_signup
    UNION ALL SELECT 14
    UNION ALL SELECT 30
),
purchases AS (
    SELECT c.signup_week, p.days_after_signup,
           CASE WHEN c.purchase_at >= c.signup_at
                 AND c.purchase_at < DATE_ADD(c.signup_at, INTERVAL p.days_after_signup DAY)
                THEN 1 ELSE 0 END AS bought
    FROM cohorts c
    CROSS JOIN periods p
    WHERE DATE_ADD(c.signup_week, INTERVAL 7 DAY)
          <= DATE_SUB('2026-10-01', INTERVAL p.days_after_signup DAY)
)
SELECT signup_week, days_after_signup,
       COUNT(*) AS signups,
       SUM(bought) AS first_buyers,
       ROUND(100 * AVG(bought), 2) AS paid_pct
FROM purchases
GROUP BY signup_week, days_after_signup
ORDER BY signup_week, days_after_signup;


-- Q08. Does an early reply predict later purchase?
-- Start with members who were still unpaid after seven days.
-- Compare first purchases on days 8 to 30 for the two reply groups.
WITH unpaid AS (
    SELECT CASE WHEN reply_at >= signup_at AND reply_at < DATE_ADD(signup_at, INTERVAL 7 DAY)
                THEN 'Received a reply' ELSE 'No observed reply' END AS first_week,
           CASE WHEN purchase_at < DATE_ADD(signup_at, INTERVAL 30 DAY)
                THEN 1 ELSE 0 END AS bought
    FROM v_member_dates
    WHERE DATE_ADD(signup_at, INTERVAL 30 DAY) <= '2026-10-01'
      AND (purchase_at IS NULL OR purchase_at >= DATE_ADD(signup_at, INTERVAL 7 DAY))
)
SELECT first_week,
       COUNT(*) AS eligible_users,
       SUM(bought) AS later_buyers,
       ROUND(100 * AVG(bought), 2) AS later_purchase_pct
FROM unpaid
GROUP BY first_week
ORDER BY first_week;


-- Q09. Which engagement milestone had buyers reached before their first purchase?
-- Check for a reply first. A buyer who sent an interest and received
-- a reply should appear only in the reply group.
WITH buyer_groups AS (
    SELECT CASE WHEN reply_at < purchase_at THEN '3. Received a reply'
                WHEN interest_at < purchase_at THEN '2. Sent interest, no observed reply yet'
                ELSE '1. No observed interest sent' END AS stage_before_purchase,
           COUNT(*) AS buyers
    FROM v_member_dates
    WHERE purchase_at IS NOT NULL
    GROUP BY stage_before_purchase
)
SELECT stage_before_purchase, buyers,
       ROUND(100.0 * buyers / SUM(buyers) OVER (), 2) AS share_of_buyers_pct
FROM buyer_groups
ORDER BY stage_before_purchase;


-- ===================== PAYMENTS AND REVENUE ======================

-- Q10. Which premium plans earn the most after refunds?
-- Renewals count towards revenue. A member who paid three times
-- contributes three purchases and one unique buyer.
SELECT plan_name,
       COUNT(*) AS successful_purchases,
       COUNT(DISTINCT user_id) AS unique_buyers,
       SUM(amount) AS gross_revenue_inr,
       SUM(refund_amount) AS refunds_inr,
       ROUND(100 * AVG(CASE WHEN refund_amount > 0 THEN 1 ELSE 0 END), 2) AS refunded_charge_pct,
       SUM(amount - refund_amount) AS net_revenue_inr
FROM payments
WHERE payment_status = 'Success'
GROUP BY plan_name
ORDER BY net_revenue_inr DESC;


-- Q11. How often is a failed first payment attempt recovered within seven days?
-- Number the attempts before filtering for failures. A successful retry
-- must belong to the same order as the failed first attempt.
WITH attempts AS (
    SELECT order_id, plan_name, payment_status, payment_time_utc,
           ROW_NUMBER() OVER (
               PARTITION BY order_id ORDER BY payment_time_utc, transaction_id
           ) AS attempt_no
    FROM payments
),
failed_orders AS (
    SELECT a.order_id, a.plan_name, MIN(p.payment_time_utc) AS recovered_at
    FROM attempts a
    LEFT JOIN payments p
           ON p.order_id = a.order_id AND p.payment_status = 'Success'
          AND p.payment_time_utc >= a.payment_time_utc
          AND p.payment_time_utc < DATE_ADD(a.payment_time_utc, INTERVAL 7 DAY)
    WHERE a.attempt_no = 1 AND a.payment_status = 'Failed'
      AND DATE_ADD(a.payment_time_utc, INTERVAL 7 DAY) <= '2026-10-01'
    GROUP BY a.order_id, a.plan_name
)
SELECT plan_name,
       COUNT(*) AS initially_failed_orders,
       COUNT(recovered_at) AS recovered_in_7d,
       COUNT(*) - COUNT(recovered_at) AS still_unpaid_at_7d,
       ROUND(100.0 * COUNT(recovered_at) / COUNT(*), 2) AS recovery_pct
FROM failed_orders
GROUP BY plan_name
ORDER BY recovery_pct DESC;


-- ======================= FUNNEL IMPROVEMENT ======================

-- Q12. Which five-percentage-point improvement could yield the most additional buyers?
-- Step 1. Follow each app open for 30 days. Only include people who
-- entered the step before the deadline and had no earlier purchase.
WITH entrants AS (
    SELECT step, start_at, next_at, purchase_at,
           DATE_ADD(opened, INTERVAL 30 DAY) AS deadline
    FROM v_steps
    WHERE DATE_ADD(opened, INTERVAL 30 DAY) <= '2026-10-01'
      AND start_at < DATE_ADD(opened, INTERVAL 30 DAY)
      AND (purchase_at IS NULL OR purchase_at >= start_at)
),
-- Step 2. Someone can buy premium without completing their profile.
-- Track the purchase and the step separately.
outcomes AS (
    SELECT step,
           CASE WHEN next_at >= start_at AND next_at < deadline
                 AND (purchase_at IS NULL OR next_at <= purchase_at)
                THEN 1 ELSE 0 END AS completed,
           CASE WHEN purchase_at < deadline THEN 1 ELSE 0 END AS bought
    FROM entrants
),
-- Step 3. Compare purchase rates for people who finished the step and those who did not.
rates AS (
    SELECT step,
           COUNT(*) AS entrants,
           SUM(completed) AS finished,
           AVG(CASE WHEN completed = 1 THEN bought END) AS paid_if_completed,
           AVG(CASE WHEN completed = 0 THEN bought END) AS paid_if_incomplete
    FROM outcomes
    GROUP BY step
)
-- Step 4. At 1,000 entrants, a move from 60% to 65% means 50 extra completions.
-- Multiply by the observed gap in purchase rates. The estimate assumes that gap holds.
SELECT step, entrants,
       ROUND(100.0 * finished / entrants, 2) AS current_conversion_pct,
       ROUND(100 * paid_if_completed, 2) AS completer_paid_pct,
       ROUND(100 * paid_if_incomplete, 2) AS noncompleter_paid_pct,
       ROUND(LEAST(0.05 * entrants, entrants - finished)
             * (paid_if_completed - paid_if_incomplete), 1) AS estimated_additional_buyers
FROM rates
ORDER BY estimated_additional_buyers DESC;
