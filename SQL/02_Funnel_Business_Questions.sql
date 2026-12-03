-- Matrimonial app | Product funnel and conversion analysis | MySQL 8.0+
-- Import all six cleaned CSVs first. Run the setup below once per session.
-- Then run Q01 to Q12 individually in Workbench to inspect each result grid.
USE matrimonial_funnel;

-- The export covers April 1 through September 30, 2026, in UTC.
-- The end boundary is exclusive. Example: a seven-day window is [start, start + 7 days).
SET @data_end = CAST('2026-10-01 00:00:00' AS DATETIME);

-- Import check: the actual and expected counts should match before analysis.
SELECT 'campaign_daily' AS table_name, COUNT(*) AS actual_rows, 1830 AS expected_rows FROM campaign_daily
UNION ALL SELECT 'web_events', COUNT(*), 158786 FROM web_events
UNION ALL SELECT 'store_daily', COUNT(*), 2196 FROM store_daily
UNION ALL SELECT 'app_events', COUNT(*), 200572 FROM app_events
UNION ALL SELECT 'users', COUNT(*), 25251 FROM users
UNION ALL SELECT 'payments', COUNT(*), 4664 FROM payments;

-- Shared view 1: use dated events for sequence and time-window calculations.
CREATE OR REPLACE VIEW v_app_activity AS
SELECT event_id, event_name, CAST(event_time_utc AS DATETIME) AS event_time,
       app_instance_id, user_id, thread_id, sender_user_id, recipient_user_id
FROM app_events
WHERE NULLIF(event_time_utc, '') IS NOT NULL
  AND NULLIF(event_name, '') IS NOT NULL;

-- Shared view 2: follow each observed interest by its thread ID and participants.
-- A reply is the recipient messaging the original sender after the sender's message.
CREATE OR REPLACE VIEW v_interest_threads AS
WITH interests AS (
    SELECT thread_id, sender_user_id, recipient_user_id, event_time AS interest_at
    FROM v_app_activity
    WHERE event_name = 'interest_sent'
),
outreach AS (
    SELECT i.thread_id, i.sender_user_id, i.recipient_user_id, i.interest_at,
           MIN(CASE WHEN e.event_name = 'interest_accepted'
                     AND e.sender_user_id = i.recipient_user_id THEN e.event_time END) AS accepted_at,
           MIN(CASE WHEN e.event_name = 'message_sent'
                     AND e.sender_user_id = i.sender_user_id THEN e.event_time END) AS message_at
    FROM interests i
    LEFT JOIN v_app_activity e ON e.thread_id = i.thread_id AND e.event_time >= i.interest_at
    GROUP BY i.thread_id, i.sender_user_id, i.recipient_user_id, i.interest_at
)
SELECT o.thread_id, o.sender_user_id, o.interest_at, o.accepted_at, o.message_at,
       MIN(r.event_time) AS reply_at
FROM outreach o
LEFT JOIN v_app_activity r ON r.thread_id = o.thread_id
    AND r.event_name = 'message_sent'
    AND r.sender_user_id = o.recipient_user_id
    AND r.recipient_user_id = o.sender_user_id
    AND r.event_time > o.message_at
GROUP BY o.thread_id, o.sender_user_id, o.interest_at, o.accepted_at, o.message_at;

-- Shared view 3: one row per registered member. Aggregate each source before joining.
CREATE OR REPLACE VIEW v_member_milestones AS
WITH profiles AS (
    SELECT user_id, MIN(event_time) AS profile_at
    FROM v_app_activity WHERE event_name = 'profile_completed'
    GROUP BY user_id
),
interactions AS (
    SELECT sender_user_id, MIN(interest_at) AS interest_at, MIN(reply_at) AS reply_at
    FROM v_interest_threads
    GROUP BY sender_user_id
),
buyers AS (
    SELECT user_id, MIN(payment_time_utc) AS purchase_at
    FROM payments WHERE payment_status = 'Success'
    GROUP BY user_id
)
SELECT u.user_id, u.app_instance_id, u.signup_time_utc AS signup_at,
       COALESCE(NULLIF(u.profile_managed_by, ''), 'Unknown') AS managed_by,
       p.profile_at, i.interest_at, i.reply_at, b.purchase_at
FROM users u
LEFT JOIN profiles p ON p.user_id = u.user_id
LEFT JOIN interactions i ON i.sender_user_id = u.user_id
LEFT JOIN buyers b ON b.user_id = u.user_id;

-- Shared view 4: start with app instances, including people who never registered.
-- The cohort has one row per dated first open. Each milestone must follow the previous one.
CREATE OR REPLACE VIEW v_open_funnel AS
WITH opens AS (
    SELECT app_instance_id, MIN(event_time) AS open_at
    FROM v_app_activity WHERE event_name = 'first_open'
    GROUP BY app_instance_id
)
SELECT o.app_instance_id, o.open_at, m.signup_at,
       CASE WHEN m.profile_at >= m.signup_at THEN m.profile_at END AS profile_at,
       CASE WHEN m.profile_at >= m.signup_at AND m.interest_at >= m.profile_at
            THEN m.interest_at END AS interest_at,
       m.purchase_at
FROM opens o
LEFT JOIN v_member_milestones m ON m.app_instance_id = o.app_instance_id
    AND m.signup_at >= o.open_at;

-- Q01. Which campaigns attract clicks and acquire first-time buyers at the lowest cost?
-- Attribute each buyer to their linked landing visit. Allow 30 days after landing.
-- Compare fully observed acquisition dates. For CAC, include buyers and spend only
-- for date/platform/campaign combinations with known spend. CTR uses all eligible rows.
WITH landings AS (
    SELECT visitor_id, campaign_id, MAX(NULLIF(platform, '')) AS platform,
           MIN(CAST(NULLIF(event_time_utc, '') AS DATETIME)) AS landed_at
    FROM web_events
    WHERE event_name = 'landing_page_view' AND NULLIF(campaign_id, '') IS NOT NULL
    GROUP BY visitor_id, campaign_id
),
attribution AS (
    SELECT DISTINCT app_instance_id, campaign_id, attributed_visitor_id
    FROM app_events
    WHERE NULLIF(attributed_visitor_id, '') IS NOT NULL AND NULLIF(campaign_id, '') IS NOT NULL
),
daily_buyers AS (
    SELECT DATE(l.landed_at) AS report_date, l.campaign_id, l.platform, COUNT(DISTINCT m.user_id) AS buyers
    FROM attribution a
    JOIN landings l ON l.visitor_id = a.attributed_visitor_id AND l.campaign_id = a.campaign_id
    JOIN v_member_milestones m ON m.app_instance_id = a.app_instance_id
    WHERE m.purchase_at >= l.landed_at AND m.purchase_at < l.landed_at + INTERVAL 30 DAY
    GROUP BY DATE(l.landed_at), l.campaign_id, l.platform
),
ad_days AS (
    SELECT a.campaign_name, a.impressions, a.clicks,
           CAST(NULLIF(a.spend, '') AS DECIMAL(12,2)) AS spend_inr,
           COALESCE(d.buyers, 0) AS buyers
    FROM campaign_daily a
    LEFT JOIN daily_buyers d ON d.report_date = a.report_date
        AND d.campaign_id = a.campaign_id AND d.platform = a.platform
    WHERE a.report_date < DATE(@data_end) - INTERVAL 30 DAY
)
SELECT campaign_name, SUM(impressions) AS impressions, SUM(clicks) AS clicks,
       ROUND(100.0 * SUM(clicks) / NULLIF(SUM(impressions), 0), 2) AS ctr_pct,
       SUM(buyers) AS matched_first_buyers, SUM(spend_inr) AS known_spend_inr,
       COUNT(*) - COUNT(spend_inr) AS rows_missing_spend,
       SUM(CASE WHEN spend_inr IS NOT NULL THEN buyers ELSE 0 END) AS buyers_for_cac,
       ROUND(SUM(spend_inr) / NULLIF(SUM(CASE WHEN spend_inr IS NOT NULL THEN buyers ELSE 0 END), 0), 2) AS cac_inr
FROM ad_days
GROUP BY campaign_name
ORDER BY cac_inr;

-- Q02. Where do people drop off on the website and in the store?
-- Count visitors once. A store click must follow a landing by the same visitor.
-- Store metrics are daily aggregates, so the two rates have separate denominators.
WITH visitors AS (
    SELECT visitor_id, acquisition_channel, COALESCE(MAX(NULLIF(platform, '')), 'Unknown') AS platform,
           MIN(CASE WHEN event_name = 'landing_page_view' THEN NULLIF(event_time_utc, '') END) AS landed_at,
           MAX(CASE WHEN event_name = 'app_store_click' THEN NULLIF(event_time_utc, '') END) AS clicked_at
    FROM web_events GROUP BY visitor_id, acquisition_channel
),
stages AS (
    SELECT acquisition_channel, platform, 'Website to store click' AS step,
           COUNT(*) AS entrants, SUM(CASE WHEN clicked_at >= landed_at THEN 1 ELSE 0 END) AS converted
    FROM visitors WHERE landed_at IS NOT NULL GROUP BY acquisition_channel, platform
    UNION ALL
    SELECT acquisition_channel, platform, 'Store visit to download', SUM(store_visitors), SUM(first_time_downloads)
    FROM store_daily GROUP BY acquisition_channel, platform
)
SELECT acquisition_channel, platform, step, entrants, converted, entrants - converted AS lost,
       ROUND(100.0 * converted / NULLIF(entrants, 0), 2) AS conversion_pct
FROM stages ORDER BY acquisition_channel, platform, step DESC;

-- Q03. Which onboarding step loses the most people within seven days of first open?
WITH totals AS (
    SELECT COUNT(*) AS opened,
           COUNT(CASE WHEN signup_at < open_at + INTERVAL 7 DAY THEN 1 END) AS signed_up,
           COUNT(CASE WHEN profile_at < open_at + INTERVAL 7 DAY THEN 1 END) AS completed
    FROM v_open_funnel WHERE open_at + INTERVAL 7 DAY <= @data_end
),
steps AS (
    SELECT 1 AS step_no, 'First open to signup' AS step, opened AS entrants, signed_up AS converted FROM totals
    UNION ALL
    SELECT 2, 'Signup to completed profile', signed_up, completed FROM totals
)
SELECT step, entrants, converted, entrants - converted AS people_lost,
       ROUND(100.0 * converted / NULLIF(entrants, 0), 2) AS conversion_pct,
       ROUND(100.0 * (entrants - converted) / NULLIF(entrants, 0), 2) AS dropoff_pct
FROM steps ORDER BY step_no;

-- Q04. Which profile managers are least likely to send an interest within seven days?
WITH groups_by_manager AS (
    SELECT managed_by, COUNT(*) AS profiles,
           COUNT(CASE WHEN interest_at >= profile_at AND interest_at < profile_at + INTERVAL 7 DAY
                      THEN 1 END) AS senders
    FROM v_member_milestones WHERE profile_at + INTERVAL 7 DAY <= @data_end
    GROUP BY managed_by
)
SELECT managed_by, profiles, senders, profiles - senders AS no_interest_in_7d,
       ROUND(100.0 * senders / profiles, 2) AS first_interest_pct
FROM groups_by_manager ORDER BY first_interest_pct;

-- Q05. Where does the first interest fail to become a two-way conversation?
-- Follow only the first observed interest per sender. All stages share its seven-day deadline.
WITH ranked AS (
    SELECT t.*, ROW_NUMBER() OVER (PARTITION BY sender_user_id ORDER BY interest_at, thread_id) AS rn
    FROM v_interest_threads t
),
totals AS (
    SELECT COUNT(*) AS sent,
           COUNT(CASE WHEN accepted_at < interest_at + INTERVAL 7 DAY THEN 1 END) AS accepted,
           COUNT(CASE WHEN message_at >= accepted_at AND message_at < interest_at + INTERVAL 7 DAY THEN 1 END) AS messaged,
           COUNT(CASE WHEN message_at >= accepted_at AND reply_at < interest_at + INTERVAL 7 DAY THEN 1 END) AS replied
    FROM ranked WHERE rn = 1 AND interest_at + INTERVAL 7 DAY <= @data_end
),
steps AS (
    SELECT 1 AS step_no, 'Interest to acceptance' AS step, sent AS entrants, accepted AS converted FROM totals
    UNION ALL SELECT 2, 'Acceptance to first message', accepted, messaged FROM totals
    UNION ALL SELECT 3, 'First message to reply', messaged, replied FROM totals
)
SELECT step, entrants, converted, entrants - converted AS senders_lost,
       ROUND(100.0 * converted / NULLIF(entrants, 0), 2) AS conversion_pct
FROM steps ORDER BY step_no;

-- Q06. What share of new users receive a reply in seven days, and how long does it take?
-- The median describes only those who received a reply within the window.
WITH eligible AS (
    SELECT signup_at, reply_at FROM v_member_milestones
    WHERE signup_at + INTERVAL 7 DAY <= @data_end
),
reply_times AS (
    SELECT TIMESTAMPDIFF(SECOND, signup_at, reply_at) / 3600.0 AS hours_waited
    FROM eligible WHERE reply_at >= signup_at AND reply_at < signup_at + INTERVAL 7 DAY
),
ordered AS (
    SELECT hours_waited, ROW_NUMBER() OVER (ORDER BY hours_waited) AS position_no,
           COUNT(*) OVER () AS total FROM reply_times
)
SELECT (SELECT COUNT(*) FROM eligible) AS eligible_signups, COUNT(*) AS replied_in_7d,
       ROUND(100.0 * COUNT(*) / NULLIF((SELECT COUNT(*) FROM eligible), 0), 2) AS reply_pct,
       ROUND(AVG(CASE WHEN position_no BETWEEN FLOOR((total + 1) / 2) AND FLOOR((total + 2) / 2)
                      THEN hours_waited END), 2) AS median_hours_to_reply
FROM ordered;

-- Q07. Are newer signup cohorts more likely to purchase by day 7, 14 or 30?
-- Weeks start on Monday. Include a horizon only after the whole cohort has had that much follow-up.
WITH cohorts AS (
    SELECT DATE_SUB(DATE(signup_at), INTERVAL WEEKDAY(signup_at) DAY) AS signup_week,
           signup_at, purchase_at
    FROM v_member_milestones
),
horizons AS (
    SELECT 7 AS days_after_signup UNION ALL SELECT 14 UNION ALL SELECT 30
)
SELECT c.signup_week, h.days_after_signup, COUNT(*) AS signups,
       COUNT(CASE WHEN c.purchase_at >= c.signup_at
                   AND c.purchase_at < DATE_ADD(c.signup_at, INTERVAL h.days_after_signup DAY)
                  THEN 1 END) AS first_buyers,
       ROUND(100.0 * COUNT(CASE WHEN c.purchase_at >= c.signup_at
                                 AND c.purchase_at < DATE_ADD(c.signup_at, INTERVAL h.days_after_signup DAY)
                                THEN 1 END) / COUNT(*), 2) AS paid_pct
FROM cohorts c CROSS JOIN horizons h
WHERE DATE_ADD(c.signup_week + INTERVAL 7 DAY, INTERVAL h.days_after_signup DAY) <= @data_end
GROUP BY c.signup_week, h.days_after_signup
ORDER BY c.signup_week, h.days_after_signup;

-- Q08. Does an early reply predict later purchase?
-- Start at day 7 with unpaid members. Compare their first purchases in the rest of the 30-day window.
WITH unpaid_at_day_7 AS (
    SELECT CASE WHEN reply_at >= signup_at AND reply_at < signup_at + INTERVAL 7 DAY
                THEN 'Received a reply' ELSE 'No observed reply' END AS first_week,
           signup_at, purchase_at
    FROM v_member_milestones
    WHERE signup_at + INTERVAL 30 DAY <= @data_end
      AND (purchase_at IS NULL OR purchase_at >= signup_at + INTERVAL 7 DAY)
)
SELECT first_week, COUNT(*) AS eligible_users,
       COUNT(CASE WHEN purchase_at < signup_at + INTERVAL 30 DAY THEN 1 END) AS later_buyers,
       ROUND(100.0 * COUNT(CASE WHEN purchase_at < signup_at + INTERVAL 30 DAY THEN 1 END)
             / COUNT(*), 2) AS later_purchase_pct
FROM unpaid_at_day_7 GROUP BY first_week;

-- Q09. Which engagement milestone had buyers reached before their first purchase?
-- Every observed first buyer belongs to exactly one group. Use strictly earlier events.
WITH paths AS (
    SELECT CASE WHEN reply_at < purchase_at THEN '3. Received a reply'
                WHEN interest_at < purchase_at THEN '2. Sent interest, no observed reply yet'
                ELSE '1. No observed interest sent' END AS stage_before_purchase
    FROM v_member_milestones WHERE purchase_at IS NOT NULL
),
totals AS (
    SELECT stage_before_purchase, COUNT(*) AS buyers FROM paths GROUP BY stage_before_purchase
)
SELECT stage_before_purchase, buyers,
       ROUND(100.0 * buyers / SUM(buyers) OVER (), 2) AS share_of_buyers_pct
FROM totals ORDER BY stage_before_purchase;

-- Q10. Which premium plans earn the most after refunds?
-- Count all successful charges, including renewals. Refund rate is the % of charges refunded.
SELECT plan_name, COUNT(*) AS successful_purchases, COUNT(DISTINCT user_id) AS unique_buyers,
       SUM(amount) AS gross_revenue_inr, SUM(refund_amount) AS refunds_inr,
       ROUND(100.0 * COUNT(CASE WHEN refund_amount > 0 THEN 1 END) / COUNT(*), 2) AS refunded_charge_pct,
       SUM(amount - refund_amount) AS net_revenue_inr
FROM payments WHERE payment_status = 'Success'
GROUP BY plan_name ORDER BY net_revenue_inr DESC;

-- Q11. How often is a failed first payment attempt recovered within seven days?
-- Track retries on the same order. Each order is counted once.
WITH attempts AS (
    SELECT order_id, plan_name, payment_status, payment_time_utc,
           ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY payment_time_utc, transaction_id) AS rn
    FROM payments
),
failed_orders AS (
    SELECT order_id, plan_name, payment_time_utc AS failed_at FROM attempts
    WHERE rn = 1 AND payment_status = 'Failed' AND payment_time_utc + INTERVAL 7 DAY <= @data_end
),
outcomes AS (
    SELECT f.order_id, f.plan_name, MIN(p.payment_time_utc) AS recovered_at
    FROM failed_orders f
    LEFT JOIN payments p ON p.order_id = f.order_id AND p.payment_status = 'Success'
        AND p.payment_time_utc >= f.failed_at AND p.payment_time_utc < f.failed_at + INTERVAL 7 DAY
    GROUP BY f.order_id, f.plan_name
)
SELECT plan_name, COUNT(*) AS initially_failed_orders, COUNT(recovered_at) AS recovered_in_7d,
       COUNT(*) - COUNT(recovered_at) AS still_unpaid_at_7d,
       ROUND(100.0 * COUNT(recovered_at) / COUNT(*), 2) AS recovery_pct
FROM outcomes GROUP BY plan_name ORDER BY recovery_pct DESC;

-- Q12. Which five-percentage-point improvement could yield the most additional buyers?
-- Use one 30-day window from first open. At each step, include people still unpaid
-- when entering it. People can buy without completing the step.
-- Scenario assumption: people newly completing a step would buy at the observed rate
-- for completers instead of the rate for noncompleters. The difference is observational.
WITH cohort AS (
    SELECT open_at, signup_at, profile_at, interest_at, purchase_at,
           open_at + INTERVAL 30 DAY AS deadline
    FROM v_open_funnel WHERE open_at + INTERVAL 30 DAY <= @data_end
),
steps AS (
    SELECT 'First open to signup' AS step, open_at AS entered_at, signup_at AS next_at, purchase_at, deadline FROM cohort
    UNION ALL SELECT 'Signup to completed profile', signup_at, profile_at, purchase_at, deadline FROM cohort
    UNION ALL SELECT 'Completed profile to interest', profile_at, interest_at, purchase_at, deadline FROM cohort
),
flags AS (
    SELECT step,
           CASE WHEN next_at < deadline AND (purchase_at IS NULL OR next_at <= purchase_at)
                THEN 1 ELSE 0 END AS completed,
           CASE WHEN purchase_at < deadline THEN 1 ELSE 0 END AS bought
    FROM steps
    WHERE entered_at < deadline AND (purchase_at IS NULL OR purchase_at >= entered_at)
),
rates AS (
    SELECT step, COUNT(*) AS entrants, SUM(completed) AS completers,
           AVG(CASE WHEN completed = 1 THEN bought END) AS paid_if_completed,
           AVG(CASE WHEN completed = 0 THEN bought END) AS paid_if_incomplete
    FROM flags GROUP BY step
)
SELECT step, entrants, ROUND(100.0 * completers / entrants, 2) AS current_conversion_pct,
       ROUND(100.0 * paid_if_completed, 2) AS completer_paid_pct,
       ROUND(100.0 * paid_if_incomplete, 2) AS noncompleter_paid_pct,
       ROUND(LEAST(0.05 * entrants, entrants - completers)
             * (paid_if_completed - paid_if_incomplete), 1) AS estimated_additional_buyers
FROM rates ORDER BY estimated_additional_buyers DESC;
