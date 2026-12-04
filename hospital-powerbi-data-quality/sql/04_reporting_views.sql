/* ==========================================================================
   HospitalSimple - reporting views for the Power BI "Data Quality" page

   vw_DQ_Summary    one row per data quality check: how many rows were affected
                    and how each issue is treated in the clean layer
   vw_DQ_RowCounts  raw vs clean encounter row counts (reconciliation)

   Run after 01_generate_data.sql and 03_clean_layer.sql.
   These read from both dbo (raw) and clean, so the Data Quality page always
   reflects the current state of the data.
   ========================================================================== */

USE HospitalSimple;
GO

DROP VIEW IF EXISTS dbo.vw_DQ_Summary;
DROP VIEW IF EXISTS dbo.vw_DQ_RowCounts;
GO

CREATE VIEW dbo.vw_DQ_Summary AS
SELECT 'Duplicate encounters' AS check_name,
       (SELECT COUNT(*) FROM dbo.FactEncounter) - (SELECT COUNT(*) FROM clean.FactEncounter) AS rows_affected,
       'Removed (kept lowest encounter_id)' AS treatment
UNION ALL
SELECT 'Missing department', COUNT(*), 'Mapped to Unknown (id 0)'
FROM dbo.FactEncounter
WHERE department_id IS NULL
UNION ALL
SELECT 'Inpatient missing discharge date', COUNT(*), 'Flagged; excluded from length of stay'
FROM dbo.FactEncounter
WHERE encounter_type = 'Inpatient' AND discharge_date IS NULL
UNION ALL
SELECT 'Discharge before admit', COUNT(*), 'Flagged; excluded from length of stay'
FROM dbo.FactEncounter
WHERE discharge_date < admit_date
UNION ALL
SELECT 'Non-standard sex value', COUNT(*), 'Standardized to M / F / U'
FROM dbo.DimPatient
WHERE sex NOT IN ('M', 'F') OR sex IS NULL;
GO

CREATE VIEW dbo.vw_DQ_RowCounts AS
SELECT (SELECT COUNT(*) FROM dbo.FactEncounter)   AS raw_encounters,
       (SELECT COUNT(*) FROM clean.FactEncounter) AS clean_encounters;
GO

-- Quick check: the difference between raw and clean should equal the duplicate count
SELECT * FROM dbo.vw_DQ_Summary;
SELECT *, raw_encounters - clean_encounters AS rows_removed FROM dbo.vw_DQ_RowCounts;
GO
