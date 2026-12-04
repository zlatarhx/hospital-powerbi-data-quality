/* ==========================================================================
   HospitalSimple - clean layer (fixes for the 5 planted issues)

   Raw tables in dbo are NEVER modified. Power BI should read from the
   clean.* views. Each fix below is one step:

     Issue 1  Duplicate encounters        -> ROW_NUMBER(), keep rn = 1
     Issue 2  NULL department_id          -> map to Unknown department (id 0)
     Issue 3  Inpatient, no discharge     -> flag + exclude from length of stay
     Issue 4  Discharge before admit      -> flag + exclude from length of stay
     Issue 5  Inconsistent sex values     -> CASE on first letter

   Run 01_generate_data.sql first. Run this file in the HospitalSimple database.
   ========================================================================== */

USE HospitalSimple;
GO

DROP VIEW IF EXISTS clean.FactEncounter;
DROP VIEW IF EXISTS clean.DimPatient;
DROP VIEW IF EXISTS clean.DimDepartment;
GO

IF SCHEMA_ID('clean') IS NULL
    EXEC('CREATE SCHEMA clean');
GO

/* ---------- Issue 5: standardize sex ---------- */
CREATE VIEW clean.DimPatient AS
SELECT patient_id,
       mrn,
       first_name,
       last_name,
       CASE WHEN UPPER(LEFT(sex, 1)) IN ('M', 'F') THEN UPPER(LEFT(sex, 1))
            ELSE 'U' END AS sex,
       birth_date,
       age_group
FROM dbo.DimPatient;
GO

/* ---------- Issue 2 (part 1): an Unknown department row ---------- */
CREATE VIEW clean.DimDepartment AS
SELECT department_id, department_name, service_line, dept_type
FROM dbo.DimDepartment
UNION ALL
SELECT 0, 'Unknown', 'Unknown', 'Unknown';
GO

/* ---------- Issues 1-4: the clean fact view ---------- */
CREATE VIEW clean.FactEncounter AS
WITH ranked AS (
    SELECT f.*,
           -- Issue 1: rows identical in every column except encounter_id are duplicates
           ROW_NUMBER() OVER (
               PARTITION BY patient_id, department_id, encounter_type, admit_date,
                            discharge_date, payer_class, no_show_flag
               ORDER BY encounter_id) AS rn
    FROM dbo.FactEncounter f
)
SELECT encounter_id,
       patient_id,
       ISNULL(department_id, 0) AS department_id,                -- Issue 2
       encounter_type,
       admit_date,
       discharge_date,
       -- Issues 3 and 4: recompute LOS from the dates; NULL when dates are missing or impossible
       CASE WHEN discharge_date >= admit_date
            THEN DATEDIFF(DAY, admit_date, discharge_date) END AS length_of_stay,
       payer_class,
       no_show_flag,
       readmit_30d_flag,
       CASE WHEN encounter_type = 'Inpatient' AND discharge_date IS NULL THEN 'Missing discharge date'
            WHEN discharge_date < admit_date                             THEN 'Discharge before admit'
       END AS dq_flag
FROM ranked
WHERE rn = 1;
GO

/* ==========================================================================
   Reconciliation: prove the clean layer ties back to the raw data
   ========================================================================== */

-- Row counts: raw vs clean (the difference should equal the duplicates removed)
SELECT 'raw encounters'   AS metric, COUNT(*) AS n FROM dbo.FactEncounter
UNION ALL SELECT 'clean encounters', COUNT(*) FROM clean.FactEncounter
UNION ALL SELECT 'duplicates removed',
       (SELECT COUNT(*) FROM dbo.FactEncounter) - (SELECT COUNT(*) FROM clean.FactEncounter)
UNION ALL SELECT 'raw patients',   COUNT(*) FROM dbo.DimPatient
UNION ALL SELECT 'clean patients', COUNT(*) FROM clean.DimPatient;

-- Rows flagged instead of fixed
SELECT dq_flag, COUNT(*) AS encounters
FROM clean.FactEncounter
WHERE dq_flag IS NOT NULL
GROUP BY dq_flag;

-- Encounters now mapped to the Unknown department
SELECT COUNT(*) AS encounters_in_unknown_department
FROM clean.FactEncounter
WHERE department_id = 0;

-- Sex values: before and after
SELECT 'raw'   AS layer, sex, COUNT(*) AS patients FROM dbo.DimPatient   GROUP BY sex
UNION ALL
SELECT 'clean' AS layer, sex, COUNT(*) AS patients FROM clean.DimPatient GROUP BY sex
ORDER BY layer, sex;

-- Orphan check: every clean encounter should match a department (expect 0 rows)
SELECT f.encounter_id, f.department_id
FROM clean.FactEncounter f
LEFT JOIN clean.DimDepartment d ON d.department_id = f.department_id
WHERE d.department_id IS NULL;

-- Compare to the answer key
SELECT issue_id, issue, rows_affected FROM dbo.DQ_PlantedIssues ORDER BY issue_id;
GO
