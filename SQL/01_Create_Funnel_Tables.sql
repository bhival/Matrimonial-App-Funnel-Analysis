-- Matrimonial app | MySQL 8.0+ | Run this file before importing the CSVs.
CREATE DATABASE IF NOT EXISTS matrimonial_funnel CHARACTER SET utf8mb4;
USE matrimonial_funnel;

-- In Workbench, right-click this schema and choose Table Data Import Wizard.
-- For each file in Cleaned_Data, choose "Use existing table".
-- Match the file to the table with the same name after removing "_clean.csv".
-- Run each import once. Column names and order match the CSV headers.
-- Some CSV cells are empty. For spend, age, event times and refund time,
-- VARCHAR accepts a blank from the Wizard. File 02 converts values used in calculations.
-- All timestamps are UTC. Monetary amounts are in INR.

-- 1. campaign_daily_clean.csv | one row per day, campaign and platform
CREATE TABLE IF NOT EXISTS campaign_daily (
    report_date   DATE NOT NULL,
    campaign_id   VARCHAR(12) NOT NULL,
    campaign_name VARCHAR(80) NOT NULL,
    channel       VARCHAR(30) NOT NULL,
    platform      VARCHAR(15) NOT NULL,
    currency      CHAR(3) NOT NULL,
    impressions   INT UNSIGNED NOT NULL,
    clicks        INT UNSIGNED NOT NULL,
    spend         VARCHAR(24),
    PRIMARY KEY (report_date, campaign_id, platform)
);

-- 2. web_events_clean.csv | one website action
CREATE TABLE IF NOT EXISTS web_events (
    event_id            VARCHAR(16) PRIMARY KEY,
    event_time_utc      VARCHAR(24),
    event_name          VARCHAR(40),
    visitor_id          VARCHAR(16) NOT NULL,
    session_id          VARCHAR(16) NOT NULL,
    platform            VARCHAR(15),
    acquisition_channel VARCHAR(30) NOT NULL,
    campaign_id         VARCHAR(12),
    INDEX idx_web_visitor (visitor_id)
);

-- 3. store_daily_clean.csv | one row per day, platform and acquisition source
-- The organic source has no campaign ID.
CREATE TABLE IF NOT EXISTS store_daily (
    report_date          DATE NOT NULL,
    platform             VARCHAR(15) NOT NULL,
    acquisition_channel  VARCHAR(30) NOT NULL,
    campaign_id          VARCHAR(12),
    store_visitors       INT UNSIGNED NOT NULL,
    first_time_downloads INT UNSIGNED NOT NULL,
    INDEX idx_store_source (report_date, platform, campaign_id)
);

-- 4. app_events_clean.csv | one in-app action; first opens are anonymous
CREATE TABLE IF NOT EXISTS app_events (
    event_id              VARCHAR(16) PRIMARY KEY,
    event_time_utc        VARCHAR(24),
    event_name            VARCHAR(40),
    app_instance_id       VARCHAR(16) NOT NULL,
    user_id               VARCHAR(16),
    platform              VARCHAR(15),
    acquisition_channel   VARCHAR(30) NOT NULL,
    campaign_id           VARCHAR(12),
    attributed_visitor_id VARCHAR(16),
    thread_id             VARCHAR(16),
    sender_user_id        VARCHAR(16),
    recipient_user_id     VARCHAR(16),
    INDEX idx_app_instance (app_instance_id, event_name),
    INDEX idx_app_thread (thread_id, event_name),
    INDEX idx_app_user (user_id, event_name)
);

-- 5. users_clean.csv | one registered user
CREATE TABLE IF NOT EXISTS users (
    user_id            VARCHAR(16) PRIMARY KEY,
    signup_time_utc    DATETIME NOT NULL,
    app_instance_id    VARCHAR(16) NOT NULL UNIQUE,
    first_name         VARCHAR(60),
    city               VARCHAR(60),
    age                VARCHAR(10),
    profile_managed_by VARCHAR(20)
);

-- 6. payments_clean.csv | one payment attempt; retries share an order ID
CREATE TABLE IF NOT EXISTS payments (
    transaction_id   VARCHAR(16) PRIMARY KEY,
    order_id         VARCHAR(16) NOT NULL,
    user_id          VARCHAR(16) NOT NULL,
    payment_time_utc DATETIME NOT NULL,
    plan_name        VARCHAR(20) NOT NULL,
    amount           DECIMAL(12,2) NOT NULL,
    currency         CHAR(3) NOT NULL,
    payment_status   VARCHAR(15) NOT NULL,
    refund_amount    DECIMAL(12,2) NOT NULL,
    refund_time_utc  VARCHAR(24),
    INDEX idx_payment_user (user_id, payment_status),
    INDEX idx_payment_order (order_id, payment_time_utc)
);
