/* ==========================================================================
   HospitalSimple - validation queries (one per planted issue)

   Run these against the RAW tables (dbo.*) to find the problems.
   Expected counts match DQ_PlantedIssues:  40, 50, 60, 30, 100.
   Then re-run against the clean.* views to prove the fixes worked.
   ========================================================================== */

USE HospitalSimple;
GO

/* ---------- 1. Duplicate encounters (expect 40 extra rows) ----------
   Rows identical in every column except encounter_id. */

-- 1a. Which combinations repeat, and how many copies
SELECT patient_id, department_id, encounter_type, admit_date,
       discharge_date, payer_class, no_show_flag,
       COUNT(*) AS copies
FROM dbo.FactEncounter
GROUP BY patient_id, department_id, encounter_type, admit_date,
         discharge_date, payer_class, no_show_flag
HAVING COUNT(*) > 1
ORDER BY patient_id, admit_date;

-- 1b. Total number of surplus rows
SELECT SUM(copies - 1) AS extra_rows
FROM (
    SELECT COUNT(*) AS copies
    FROM dbo.FactEncounter
    GROUP BY patient_id, department_id, encounter_type, admit_date,
             discharge_date, payer_class, no_show_flag
    HAVING COUNT(*) > 1
) d;


/* ---------- 2. Missing department_id (expect 50) ---------- */
SELECT encounter_id, patient_id, encounter_type, admit_date
FROM dbo.FactEncounter
WHERE department_id IS NULL;

-- Also check for orphans: a department_id that is filled in but doesn't exist
SELECT f.encounter_id, f.department_id
FROM dbo.FactEncounter f
LEFT JOIN dbo.DimDepartment d ON d.department_id = f.department_id
WHERE f.department_id IS NOT NULL
  AND d.department_id IS NULL;                 -- expect 0 rows in this dataset


/* ---------- 3. Inpatient with no discharge date (expect 60) ----------
   Only inpatient stays should be checked: ED and outpatient visits
   legitimately have the same-day discharge, and a patient who is still
   admitted could legitimately have no discharge date yet. */
SELECT encounter_id, patient_id, admit_date, discharge_date, length_of_stay
FROM dbo.FactEncounter
WHERE encounter_type = 'Inpatient'
  AND discharge_date IS NULL;


/* ---------- 4. Discharge before admit (expect 30) ---------- */
SELECT encounter_id, patient_id, admit_date, discharge_date, length_of_stay
FROM dbo.FactEncounter
WHERE discharge_date < admit_date;


/* ---------- 5. Inconsistent sex values (expect 100) ---------- */

-- 5a. Profile first: what values exist?
SELECT sex, COUNT(*) AS patients
FROM dbo.DimPatient
GROUP BY sex
ORDER BY patients DESC;

-- 5b. The non-standard rows
SELECT patient_id, mrn, sex
FROM dbo.DimPatient
WHERE sex NOT IN ('M', 'F') OR sex IS NULL;


/* ==========================================================================
   Combined summary: one row per check (good source for a Power BI
   "Data Quality" page, and a single query to re-run after fixes)
   ========================================================================== */
SELECT 'Duplicate encounters' AS check_name, 'FactEncounter' AS table_name,
       COALESCE(SUM(copies - 1), 0) AS failing_rows
FROM (
    SELECT COUNT(*) AS copies
    FROM dbo.FactEncounter
    GROUP BY patient_id, department_id, encounter_type, admit_date,
             discharge_date, payer_class, no_show_flag
    HAVING COUNT(*) > 1
) d

UNION ALL
SELECT 'Missing department_id', 'FactEncounter', COUNT(*)
FROM dbo.FactEncounter
WHERE department_id IS NULL

UNION ALL
SELECT 'Inpatient missing discharge date', 'FactEncounter', COUNT(*)
FROM dbo.FactEncounter
WHERE encounter_type = 'Inpatient' AND discharge_date IS NULL

UNION ALL
SELECT 'Discharge before admit', 'FactEncounter', COUNT(*)
FROM dbo.FactEncounter
WHERE discharge_date < admit_date

UNION ALL
SELECT 'Non-standard sex value', 'DimPatient', COUNT(*)
FROM dbo.DimPatient
WHERE sex NOT IN ('M', 'F') OR sex IS NULL;
GO
