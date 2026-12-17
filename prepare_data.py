"""
Clean the Kaggle Backblaze file (harddrive.csv) into a slim CSV for MySQL.

Usage:
  1. Unzip archive.zip so you have harddrive.csv
  2. Edit INPUT_FILE and OUTPUT_FILE below
  3. Run:  python prepare_data.py

Notes:
  - Kaggle's capacity_bytes column is corrupted (shows values like 1.4e-311),
    so it is dropped. smart_188 is also partly corrupted, so it is dropped too.
  - 'NA' values become empty (NULL in MySQL).
"""
import os
import pandas as pd

INPUT_FILE = r"C:/backblaze/harddrive.csv"            # <-- change this
OUTPUT_FILE = r"C:/backblaze/drive_stats_clean.csv"   # <-- change this

KEEP = ["date", "serial_number", "model", "failure",
        "smart_5_raw", "smart_9_raw", "smart_187_raw",
        "smart_194_raw", "smart_197_raw", "smart_198_raw"]
INT_COLS = [c for c in KEEP if c not in ("date", "serial_number", "model")]

if os.path.exists(OUTPUT_FILE):
    os.remove(OUTPUT_FILE)

total = 0
first = True
for chunk in pd.read_csv(INPUT_FILE, usecols=KEEP, na_values=["NA"], chunksize=500_000):
    chunk = chunk[KEEP]
    for c in INT_COLS:
        chunk[c] = pd.to_numeric(chunk[c], errors="coerce").round().astype("Int64")
    chunk = chunk.rename(columns={
        "date": "stat_date", "smart_5_raw": "smart_5", "smart_9_raw": "smart_9",
        "smart_187_raw": "smart_187", "smart_194_raw": "smart_194",
        "smart_197_raw": "smart_197", "smart_198_raw": "smart_198"})
    chunk.to_csv(OUTPUT_FILE, mode="a", header=first, index=False, lineterminator="\n")
    first = False
    total += len(chunk)
    print(f"  {total:,} rows written")

print(f"Done. {total:,} rows saved to {OUTPUT_FILE}")
