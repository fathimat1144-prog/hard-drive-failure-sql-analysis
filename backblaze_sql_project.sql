/* =====================================================================
   BACKBLAZE DRIVE STATS - SQL ANALYSIS (MySQL 8.0+)
   Run section by section (select the block, press Ctrl+Enter).
   Before Section 2, run prepare_data.py to create drive_stats_clean.csv
   Dataset: Kaggle "Hard Drive Test Data" (Backblaze). It only covers 2016-01-01 to 01-21 and 2016-04-01 to 04-29 (Feb-Mar are missing).
   ===================================================================== */


/* ---------------------------------------------------------------------
   SECTION 1: DATABASE AND TABLE
   --------------------------------------------------------------------- */
CREATE DATABASE IF NOT EXISTS backblaze;
USE backblaze;

DROP TABLE IF EXISTS drive_stats;
CREATE TABLE drive_stats (
    stat_date       DATE,
    serial_number   VARCHAR(50),
    model           VARCHAR(100),
    failure         TINYINT,
    smart_5         BIGINT,   -- reallocated sectors
    smart_9         BIGINT,   -- power-on hours
    smart_187       BIGINT,   -- reported uncorrectable errors
    smart_194       BIGINT,   -- temperature (C)
    smart_197       BIGINT,   -- current pending sectors
    smart_198       BIGINT    -- offline uncorrectable sectors
);


/* ---------------------------------------------------------------------
   SECTION 2: LOAD DATA
   If you get "local infile" error, run this once:  SET GLOBAL local_infile = 1;
   and in Workbench: Connection > Advanced > Others > add  OPT_LOCAL_INFILE=1
   Change the path below (use forward slashes).
   --------------------------------------------------------------------- */
LOAD DATA LOCAL INFILE 'C:/backblaze/drive_stats_clean.csv'
INTO TABLE drive_stats
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(stat_date, serial_number, model, failure, @s5, @s9, @s187, @s194, @s197, @s198)
SET smart_5        = NULLIF(@s5, ''),
    smart_9        = NULLIF(@s9, ''),
    smart_187      = NULLIF(@s187, ''),
    smart_194      = NULLIF(@s194, ''),
    smart_197      = NULLIF(@s197, ''),
    smart_198      = NULLIF(@s198, '');

-- Quick check
SELECT COUNT(*) AS total_rows FROM drive_stats;


/* ---------------------------------------------------------------------
   SECTION 3: PERFORMANCE TEST - BEFORE INDEXES
   Run this and NOTE THE TIME shown in Workbench "Action Output" panel.
   --------------------------------------------------------------------- */
SELECT model, COUNT(*) AS drive_days, SUM(failure) AS failures
FROM drive_stats
WHERE model LIKE 'ST%'
GROUP BY model
ORDER BY failures DESC
LIMIT 10;


/* ---------------------------------------------------------------------
   SECTION 4: DATA CLEANING
   --------------------------------------------------------------------- */
-- 4.1 Check missing values
SELECT
    SUM(model IS NULL OR model = '')   AS missing_model,
    SUM(failure IS NULL)               AS missing_failure,
    SUM(smart_9 IS NULL)               AS missing_power_on_hours,
    SUM(smart_194 IS NULL)             AS missing_temperature,
    SUM(smart_5 IS NULL)               AS missing_reallocated
FROM drive_stats;

-- 4.2 Remove rows with no model or failure flag
DELETE FROM drive_stats
WHERE model IS NULL OR model = '' OR failure IS NULL;

-- 4.3 Add helper column (manufacturer, derived from the model name)
ALTER TABLE drive_stats
    ADD COLUMN manufacturer VARCHAR(30);

UPDATE drive_stats
SET manufacturer = CASE
        WHEN model LIKE 'HGST%'                              THEN 'HGST'
        WHEN model LIKE 'Hitachi%' OR model LIKE 'HDS%'      THEN 'Hitachi'
        WHEN model LIKE 'ST%'                                THEN 'Seagate'
        WHEN model LIKE 'WDC%' OR model LIKE 'WD%'           THEN 'Western Digital'
        WHEN model LIKE 'TOSHIBA%' OR model LIKE 'MG%'
             OR model LIKE 'MD%'                             THEN 'Toshiba'
        ELSE 'Other'
    END;

-- 4.4 Check for duplicate (date, serial) rows
-- (this dataset has ~120K exact duplicates; they inflate drive-days AND failures)
SELECT COUNT(*) AS duplicated_keys, SUM(c - 1) AS extra_rows
FROM (SELECT COUNT(*) AS c FROM drive_stats
      GROUP BY stat_date, serial_number HAVING c > 1) t;

-- 4.5 Remove duplicates, keeping one copy of each (date, serial) row
ALTER TABLE drive_stats ADD COLUMN id BIGINT AUTO_INCREMENT PRIMARY KEY;
CREATE INDEX idx_date_serial ON drive_stats (stat_date, serial_number);

DELETE d
FROM drive_stats d
JOIN (SELECT stat_date, serial_number, MIN(id) AS keep_id
      FROM drive_stats
      GROUP BY stat_date, serial_number
      HAVING COUNT(*) > 1) k
  ON d.stat_date = k.stat_date
 AND d.serial_number = k.serial_number
 AND d.id > k.keep_id;

-- 4.6 Verify: every (date, serial) is now unique, failures = distinct failed drives
SELECT COUNT(*) AS rows_after_cleaning,
       SUM(failure) AS failure_rows,
       COUNT(DISTINCT CASE WHEN failure = 1 THEN serial_number END) AS distinct_failed_drives
FROM drive_stats;


/* ---------------------------------------------------------------------
   SECTION 5: INDEXES  (then re-run the Section 3 query and compare time)
   --------------------------------------------------------------------- */
CREATE INDEX idx_serial_date ON drive_stats (serial_number, stat_date);
CREATE INDEX idx_model       ON drive_stats (model);
CREATE INDEX idx_failure     ON drive_stats (failure);

-- Re-run (compare time with Section 3)
SELECT model, COUNT(*) AS drive_days, SUM(failure) AS failures
FROM drive_stats
WHERE model LIKE 'ST%'
GROUP BY model
ORDER BY failures DESC
LIMIT 10;

-- Shows the query plan uses the index
EXPLAIN SELECT * FROM drive_stats WHERE serial_number = 'ZA10XXXX' ORDER BY stat_date;


/* ---------------------------------------------------------------------
   SECTION 6: HELPER TABLE - FAILED DRIVES
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS failed_drives;
CREATE TABLE failed_drives AS
SELECT serial_number, MAX(model) AS model, MIN(stat_date) AS fail_date
FROM drive_stats
WHERE failure = 1
GROUP BY serial_number;

CREATE INDEX idx_fd_serial ON failed_drives (serial_number);


/* ---------------------------------------------------------------------
   SECTION 7: ANALYSIS
   AFR (Annual Failure Rate) = failures / drive_days * 365 * 100
   --------------------------------------------------------------------- */

-- Q1. Dataset overview
SELECT
    COUNT(*)                        AS total_rows,
    COUNT(DISTINCT serial_number)   AS unique_drives,
    COUNT(DISTINCT model)           AS unique_models,
    MIN(stat_date)                  AS start_date,
    MAX(stat_date)                  AS end_date,
    SUM(failure)                    AS total_failures
FROM drive_stats;

-- Q2. Annual failure rate by manufacturer
SELECT
    manufacturer,
    COUNT(DISTINCT serial_number)                          AS drives,
    COUNT(*)                                               AS drive_days,
    SUM(failure)                                           AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2)          AS afr_percent
FROM drive_stats
GROUP BY manufacturer
ORDER BY afr_percent DESC;

-- Q3. Annual failure rate by model (only models with enough data)
SELECT
    model,
    manufacturer,
    COUNT(DISTINCT serial_number)                          AS drives,
    COUNT(*)                                               AS drive_days,
    SUM(failure)                                           AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2)          AS afr_percent
FROM drive_stats
GROUP BY model, manufacturer
HAVING drive_days >= 20000
ORDER BY afr_percent DESC;

-- Q4. Top 10 riskiest models (RANK + CTE)
WITH model_afr AS (
    SELECT model, manufacturer,
           COUNT(*) AS drive_days,
           SUM(failure) AS failures,
           ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
    FROM drive_stats
    GROUP BY model, manufacturer
    HAVING drive_days >= 20000
)
SELECT *
FROM (
    SELECT model_afr.*, RANK() OVER (ORDER BY afr_percent DESC) AS risk_rank
    FROM model_afr
) ranked
WHERE risk_rank <= 10;

-- Q5. Riskiest model inside each manufacturer (RANK with PARTITION)
WITH model_afr AS (
    SELECT model, manufacturer,
           COUNT(*) AS drive_days,
           SUM(failure) AS failures,
           ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
    FROM drive_stats
    GROUP BY model, manufacturer
    HAVING drive_days >= 20000
)
SELECT *
FROM (
    SELECT model_afr.*,
           RANK() OVER (PARTITION BY manufacturer ORDER BY afr_percent DESC) AS rank_in_brand
    FROM model_afr
) r
WHERE rank_in_brand <= 3;

-- Q6. Failure rate by drive age (power-on hours converted to years)
SELECT
    CASE
        WHEN smart_9 / 8760 < 1 THEN '0-1 years'
        WHEN smart_9 / 8760 < 2 THEN '1-2 years'
        WHEN smart_9 / 8760 < 3 THEN '2-3 years'
        WHEN smart_9 / 8760 < 4 THEN '3-4 years'
        WHEN smart_9 / 8760 < 5 THEN '4-5 years'
        ELSE '5+ years'
    END AS drive_age,
    COUNT(*)                                       AS drive_days,
    SUM(failure)                                   AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2)  AS afr_percent
FROM drive_stats
WHERE smart_9 IS NOT NULL
GROUP BY drive_age
ORDER BY MIN(smart_9);

-- Q7. Failure rate by manufacturer AND drive age
SELECT manufacturer,
    CASE
        WHEN smart_9 / 8760 < 1 THEN '0-1 years'
        WHEN smart_9 / 8760 < 3 THEN '1-3 years'
        ELSE '3+ years'
    END AS drive_age,
    COUNT(*) AS drive_days,
    SUM(failure) AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
WHERE smart_9 IS NOT NULL AND manufacturer IN ('Seagate', 'HGST', 'Western Digital', 'Toshiba')
GROUP BY manufacturer, drive_age
HAVING drive_days >= 5000
ORDER BY manufacturer, MIN(smart_9);

-- Q8. Failure rate by temperature band
SELECT
    CASE
        WHEN smart_194 < 25 THEN 'Below 25C'
        WHEN smart_194 < 30 THEN '25-29C'
        WHEN smart_194 < 35 THEN '30-34C'
        WHEN smart_194 < 40 THEN '35-39C'
        ELSE '40C and above'
    END AS temp_band,
    COUNT(*) AS drive_days,
    SUM(failure) AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
WHERE smart_194 IS NOT NULL
GROUP BY temp_band
ORDER BY MIN(smart_194);

-- Q9. Do drives that fail show more SMART errors? (failed vs healthy rows)
SELECT
    failure,
    ROUND(AVG(smart_5), 2)   AS avg_reallocated_sectors,
    ROUND(AVG(smart_187), 2) AS avg_uncorrectable_errors,
    ROUND(AVG(smart_197), 2) AS avg_pending_sectors,
    ROUND(AVG(smart_198), 2) AS avg_offline_uncorrectable
FROM drive_stats
GROUP BY failure;

-- Q10. What % of failed drives had each warning sign on the failure day?
-- (COALESCE treats a missing SMART value as 0, so every failed drive is counted)
SELECT
    COUNT(*) AS failed_drives,
    ROUND(100 * SUM(COALESCE(smart_5, 0)   > 0) / COUNT(*), 1) AS pct_reallocated,
    ROUND(100 * SUM(COALESCE(smart_187, 0) > 0) / COUNT(*), 1) AS pct_uncorrectable,
    ROUND(100 * SUM(COALESCE(smart_197, 0) > 0) / COUNT(*), 1) AS pct_pending,
    ROUND(100 * SUM(COALESCE(smart_198, 0) > 0) / COUNT(*), 1) AS pct_offline_uncorrectable,
    ROUND(100 * SUM(COALESCE(smart_5, 0) > 0 OR COALESCE(smart_187, 0) > 0
                 OR COALESCE(smart_197, 0) > 0 OR COALESCE(smart_198, 0) > 0) / COUNT(*), 1)
        AS pct_any_warning
FROM drive_stats
WHERE failure = 1;

-- Q11. How many days BEFORE failure did the first warning sign appear?
DROP TABLE IF EXISTS first_warning;
CREATE TABLE first_warning AS
SELECT f.serial_number, f.model, f.fail_date,
       MIN(d.stat_date) AS first_warn_date
FROM failed_drives f
LEFT JOIN drive_stats d
       ON d.serial_number = f.serial_number
      AND d.stat_date <= f.fail_date
      AND (d.smart_5 > 0 OR d.smart_187 > 0 OR d.smart_197 > 0 OR d.smart_198 > 0)
GROUP BY f.serial_number, f.model, f.fail_date;

WITH buckets AS (
    SELECT
        CASE
            WHEN first_warn_date IS NULL                         THEN 'No warning'
            WHEN DATEDIFF(fail_date, first_warn_date) = 0        THEN 'Same day'
            WHEN DATEDIFF(fail_date, first_warn_date) <= 7       THEN '1-7 days before'
            WHEN DATEDIFF(fail_date, first_warn_date) <= 30      THEN '8-30 days before'
            ELSE '30+ days before'
        END AS warning_lead_time,
        CASE
            WHEN first_warn_date IS NULL                         THEN 5
            WHEN DATEDIFF(fail_date, first_warn_date) = 0        THEN 4
            WHEN DATEDIFF(fail_date, first_warn_date) <= 7       THEN 3
            WHEN DATEDIFF(fail_date, first_warn_date) <= 30      THEN 2
            ELSE 1
        END AS sort_order
    FROM first_warning
)
SELECT warning_lead_time,
       COUNT(*) AS failed_drives,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_failures
FROM buckets
GROUP BY warning_lead_time, sort_order
ORDER BY sort_order;

-- Q12. Last 30 days before failure: SMART trend (LAG + rolling average)
WITH history AS (
    SELECT
        d.serial_number,
        DATEDIFF(f.fail_date, d.stat_date) AS days_before_failure,
        d.smart_5,
        d.smart_197,
        d.smart_5 - LAG(d.smart_5) OVER (PARTITION BY d.serial_number ORDER BY d.stat_date)
            AS reallocated_change,
        AVG(d.smart_194) OVER (PARTITION BY d.serial_number ORDER BY d.stat_date
                               ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS temp_7day_avg
    FROM drive_stats d
    JOIN failed_drives f ON f.serial_number = d.serial_number
    WHERE d.stat_date BETWEEN DATE_SUB(f.fail_date, INTERVAL 30 DAY) AND f.fail_date
)
SELECT days_before_failure,
       COUNT(*)                          AS drives_observed,
       ROUND(AVG(smart_5), 1)            AS avg_reallocated_sectors,
       ROUND(AVG(reallocated_change), 2) AS avg_daily_change,
       ROUND(AVG(smart_197), 1)          AS avg_pending_sectors,
       ROUND(AVG(temp_7day_avg), 1)      AS avg_temp_7day
FROM history
GROUP BY days_before_failure
ORDER BY days_before_failure DESC;

-- Q13. Monthly drive-days, failures and failure rate
SELECT DATE_FORMAT(stat_date, '%Y-%m') AS month,
       COUNT(*) AS drive_days,
       SUM(failure) AS failures,
       ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
GROUP BY month
ORDER BY month;

-- Q14. Month-over-month change in failures (LAG) and running total
WITH monthly AS (
    SELECT DATE_FORMAT(stat_date, '%Y-%m') AS month, SUM(failure) AS failures
    FROM drive_stats
    GROUP BY month
)
SELECT month,
       failures,
       failures - LAG(failures) OVER (ORDER BY month) AS change_vs_prev_month,
       SUM(failures) OVER (ORDER BY month)            AS running_total_failures
FROM monthly;

-- Q15. Watchlist: healthy drives on the latest day that already show warning signs
SELECT
    serial_number, model, manufacturer,
    ROUND(smart_9 / 8760, 1) AS age_years,
    smart_5, smart_187, smart_197, smart_198,
    (COALESCE(smart_5,0) > 0) + (COALESCE(smart_187,0) > 0) + (COALESCE(smart_197,0) > 0) + (COALESCE(smart_198,0) > 0) AS risk_score
FROM drive_stats
WHERE stat_date = (SELECT MAX(stat_date) FROM drive_stats)
  AND failure = 0
  AND (smart_5 > 0 OR smart_187 > 0 OR smart_197 > 0 OR smart_198 > 0)
ORDER BY risk_score DESC, smart_5 DESC
LIMIT 50;


/* ---------------------------------------------------------------------
   SECTION 8: VIEWS (use these as the source for your Power BI dashboard)
   --------------------------------------------------------------------- */
CREATE OR REPLACE VIEW v_model_afr AS
SELECT model, manufacturer,
       COUNT(DISTINCT serial_number) AS drives,
       COUNT(*) AS drive_days,
       SUM(failure) AS failures,
       ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
GROUP BY model, manufacturer
HAVING drive_days >= 20000;

CREATE OR REPLACE VIEW v_age_afr AS
SELECT
    CASE
        WHEN smart_9 / 8760 < 1 THEN '0-1 years'
        WHEN smart_9 / 8760 < 2 THEN '1-2 years'
        WHEN smart_9 / 8760 < 3 THEN '2-3 years'
        WHEN smart_9 / 8760 < 4 THEN '3-4 years'
        WHEN smart_9 / 8760 < 5 THEN '4-5 years'
        ELSE '5+ years'
    END AS drive_age,
    COUNT(*) AS drive_days,
    SUM(failure) AS failures,
    ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
WHERE smart_9 IS NOT NULL
GROUP BY drive_age;

CREATE OR REPLACE VIEW v_monthly_trend AS
SELECT DATE_FORMAT(stat_date, '%Y-%m') AS month,
       COUNT(*) AS drive_days,
       SUM(failure) AS failures,
       ROUND(SUM(failure) / COUNT(*) * 365 * 100, 2) AS afr_percent
FROM drive_stats
GROUP BY month;

CREATE OR REPLACE VIEW v_high_risk_drives AS
SELECT serial_number, model, manufacturer,
       ROUND(smart_9 / 8760, 1) AS age_years,
       smart_5, smart_187, smart_197, smart_198,
       (COALESCE(smart_5,0) > 0) + (COALESCE(smart_187,0) > 0) + (COALESCE(smart_197,0) > 0) + (COALESCE(smart_198,0) > 0) AS risk_score
FROM drive_stats
WHERE stat_date = (SELECT MAX(stat_date) FROM drive_stats)
  AND failure = 0
  AND (smart_5 > 0 OR smart_187 > 0 OR smart_197 > 0 OR smart_198 > 0);

-- Test the views
SELECT * FROM v_model_afr ORDER BY afr_percent DESC LIMIT 10;
SELECT * FROM v_age_afr;
