# Hard Drive Failure Analysis with SQL (Backblaze Drive Stats)
![Power BI dashboard](powerbi/dashboard_screenshot.png)

Analysis of 3M+ daily hard drive health records in **MySQL**, using CTEs, window functions, indexing and views, to find which drives fail, when, and what warning signs appear first.

## Dataset
- Backblaze Drive Stats (daily SMART snapshots of data center drives), via Kaggle "Hard Drive Test Data". Data credit: Backblaze.
- Covers 2016-01-01 to 01-21 and 2016-04-01 to 04-29 (50 days; Feb-Mar are not in this file).
- After cleaning: **3,058,798 daily records, 65,993 drives, 69 models, 205 failures.**

## Data cleaning (SQL)
- Loaded 3.18M rows, kept 10 relevant columns (key SMART attributes: 5, 9, 187, 194, 197, 198).
- Found and removed **120,497 exact duplicate (date, drive) rows**. They inflated failures from 205 to 215.
- Dropped two columns that were corrupted in the source file (`capacity_bytes`, `smart_188`).
- Derived `manufacturer` from the model name.
- Added indexes. Query time on the same aggregation: **[X] s before indexing vs [Y] s after** (fill in your measured times).

## Key findings
Annual failure rate (AFR) = failures / drive-days x 365 x 100.
![Failure rate by manufacturer](screenshots/afr_by_manufacturer.png)
![Failure rate by drive age](screenshots/afr_by_drive_age.png)

| Manufacturer | Failures | AFR % |
|---|---|---|
| Western Digital | 25 | 8.34 |
| Toshiba | 2 | 6.15 |
| Seagate | 154 | 3.18 |
| Hitachi | 21 | 1.23 |
| HGST | 3 | 0.20 |

| Drive age | AFR % |
|---|---|
| 0-1 years | 1.61 |
| 1-2 years | 1.65 |
| 2-3 years | 5.06 |
| 3-4 years | 2.44 |
| 4-5 years | 3.05 |
| 5+ years | 3.19 |

1. **Brand matters a lot.** HGST drives failed about 40x less often than Western Digital drives in this data. Toshiba and WD figures rest on few failures, so treat them as indicative.
2. **Failure risk jumps at 2-3 years** (5.06%, over 3x the rate of drives under 2 years old).
3. **60% of failed drives (123 of 205) showed at least one SMART warning sign** (reallocated, uncorrectable, pending or offline-uncorrectable sectors above 0) on or before the failure day. 40% failed with no warning.
4. Among failed drives, **51% showed a warning at least 1 day before failure and 28% at least 8 days before**. Early warning exists for many drives, but not all, so SMART monitoring alone cannot catch every failure.
5. On the failure day, 43.9% of failed drives had pending sectors and 36.6% had offline-uncorrectable sectors.

**Limitations:** only 50 days of data, so warning lead times are capped by the data window. Some groups (Toshiba, older drives) have few failures, so their rates are noisy.

## SQL techniques used
Joins, CTEs, `RANK()` / `LAG()` / running totals / rolling averages (window functions), `CASE` bucketing, `GROUP BY ... HAVING`, deduplication with a self-join delete, indexes with `EXPLAIN`, and views for reporting.

## Contents
- `prepare_data.py`: trims the raw CSV to the needed columns.
- `backblaze_sql_project.sql`: schema, loading, cleaning, indexing, 15 analysis queries and 4 views.

## How to run
1. Download the data and run `prepare_data.py` (set the file paths at the top).
2. Run `backblaze_sql_project.sql` section by section in MySQL Workbench (MySQL 8.0+).
