# Data Quality Log

Project: Hospital Operations & Data Quality Dashboard (synthetic data)

This log records each data quality issue found in the raw tables, how it was detected, how it was handled in the `clean` layer, and what I would recommend upstream. Raw tables in `dbo` were never modified. All fixes live in views in the `clean` schema.

**Note:** "Likely cause" entries are hypotheses. The data is synthetic and there is no source-system owner to confirm them. In a real project each one would be confirmed with the people who own the source system.

## Summary

| ID | Issue | Table | Rows affected | Treatment | Status |
|---|---|---|---|---|---|
| DQ-01 | Duplicate encounters | FactEncounter | 41 | Removed (kept lowest `encounter_id`) | Resolved, with a documented assumption |
| DQ-02 | Missing department | FactEncounter | 50 | Mapped to "Unknown" (id 0) | Resolved |
| DQ-03 | Inpatient with no discharge date | FactEncounter | 60 | Flagged; excluded from length of stay | Mitigated |
| DQ-04 | Discharge before admit | FactEncounter | 30 | Flagged; excluded from length of stay | Mitigated |
| DQ-05 | Non-standard sex values | DimPatient | 100 | Standardized to M / F / U | Resolved |

Reconciliation: raw encounters 10,040, clean encounters 9,999, difference 41 (equals DQ-01).

Row counts are from one run of the generator script. The planted issues are fixed in number (40 duplicates, 50, 60, 30, and 100), but the data is random, so other values can vary slightly between runs.

---

## DQ-01: Duplicate encounters

- **Table:** `FactEncounter`
- **How detected:** `GROUP BY` every column except `encounter_id`, `HAVING COUNT(*) > 1`
- **Rows affected:** 41 removed (40 planted duplicates plus 1 coincidental match)
- **Likely cause (hypothesis):** the same encounter entered or loaded twice
- **Treatment:** `ROW_NUMBER()` partitioned on all columns except `encounter_id`; keep row number 1 (lowest `encounter_id`)
- **Result after fix:** clean layer has 9,999 rows (10,040 raw minus 41)
- **Assumption and risk:** the rule treats rows that are identical in every column as duplicates. A legitimate repeat visit (for example, two same-day outpatient visits to one clinic with the same payer) would be removed by the same rule. In my run, encounters 969 and 3419 (patient 142, department 6, outpatient, 2024-10-23) matched this way. Both IDs are below 10,001, so they were not part of the planted duplicates. There is no time, visit number, or provider column to tell them apart.
- **Upstream recommendation:** confirm with the source-system owner whether two identical encounters can legitimately occur. If a visit ID, appointment time, or provider ID exists, add it to the match rule so legitimate repeats are kept.
- **Status:** resolved, with the assumption documented

## DQ-02: Missing department

- **Table:** `FactEncounter`
- **How detected:** `WHERE department_id IS NULL`
- **Rows affected:** 50
- **Likely cause (hypothesis):** department not captured at registration, or a failed lookup during load
- **Treatment:** `ISNULL(department_id, 0)` in `clean.FactEncounter`, plus an "Unknown" row (id 0) added in `clean.DimDepartment`
- **Why not delete:** these encounters are real. Dropping them would understate encounter volume.
- **Result after fix:** zero NULL departments in the clean layer; the 50 encounters appear under "Unknown"
- **Upstream recommendation:** make department a required field at the source, and add a load-time check that rejects or reports missing keys
- **Status:** resolved

## DQ-03: Inpatient encounters with no discharge date

- **Table:** `FactEncounter`
- **How detected:** `WHERE encounter_type = 'Inpatient' AND discharge_date IS NULL`
- **Rows affected:** 60
- **Likely cause (hypothesis):** discharge not recorded, or patients still admitted at extract time. The raw `length_of_stay` was still populated, which suggests the date was lost.
- **Treatment:** do not invent a date. `length_of_stay` is recomputed from the dates in the clean layer and is NULL when the discharge date is missing. The row is labeled "Missing discharge date" in `dq_flag`. The encounter still counts toward volume.
- **Result after fix:** 60 rows flagged; excluded from the average length of stay
- **Scope note:** the check applies only to inpatient stays. Emergency and outpatient visits have same-day discharge, and an inpatient who is still admitted could legitimately have no discharge date yet.
- **Upstream recommendation:** validation at entry, plus a report of inpatient stays open longer than a set number of days
- **Status:** mitigated (the underlying values are still unknown)

## DQ-04: Discharge before admit

- **Table:** `FactEncounter`
- **How detected:** `WHERE discharge_date < admit_date`
- **Rows affected:** 30
- **Likely cause (hypothesis):** date entry error, or admit and discharge fields swapped
- **Treatment:** do not guess which date is wrong. `length_of_stay` is NULL in the clean layer when the discharge date is earlier than the admit date. The row is labeled "Discharge before admit" in `dq_flag`.
- **Result after fix:** 30 rows flagged; excluded from the average length of stay
- **Upstream recommendation:** add a rule at entry that rejects a discharge date earlier than the admit date
- **Status:** mitigated

## DQ-05: Non-standard sex values

- **Table:** `DimPatient`
- **How detected:** profiled the column with `GROUP BY sex`, then `WHERE sex NOT IN ('M','F') OR sex IS NULL`
- **Rows affected:** 100 (values such as "Male" and "female" instead of M/F)
- **Likely cause (hypothesis):** free-text entry or inconsistent coding between source systems
- **Treatment:** `CASE` on the first letter, uppercased; anything that is not M or F becomes "U" (unknown)
- **Result after fix:** `clean.DimPatient` contains only M, F, and U
- **Upstream recommendation:** use a coded value list with validation at entry, and agree on how to record unknown values
- **Status:** resolved

---

## Decisions and trade-offs

| Decision | Reasoning |
|---|---|
| Raw tables are never edited | Every fix is auditable and reversible, and raw vs clean can be reconciled |
| Fix only when the right answer is certain | Standardizing "Male" to "M" is safe. Inventing a discharge date is not. |
| Flag and exclude, not delete, for bad dates | The encounter still counts toward volume; only the length-of-stay metric loses it |
| Unknown department instead of dropping rows | Keeps encounter totals accurate |
| Report reads only from the `clean` views | The dashboard cannot accidentally show raw, uncleaned data |

## Verification performed

- Total encounters in Power BI matched `SELECT COUNT(*) FROM clean.FactEncounter`
- Average length of stay, 30-day readmission rate, and no-show rate matched their SQL equivalents
- Encounters for 2025 matched `WHERE YEAR(admit_date) = 2025` (4,820 in my run)
- Raw minus clean rows (41) matched the duplicate count
- All five validation queries returned the expected counts against the raw tables
