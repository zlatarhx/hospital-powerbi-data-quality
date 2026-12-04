/* ==========================================================================
   HospitalSimple - a smaller, simpler synthetic hospital dataset

   Tables:  DimDate, DimDepartment, DimPatient, FactEncounter
            + DQ_PlantedIssues (answer key; do NOT load it into Power BI)

   Only 5 planted data quality issues, each with a one-step fix:
     1. Duplicate encounters         -> dedupe with ROW_NUMBER()
     2. Missing department_id        -> map to an "Unknown" department
     3. Inpatient missing discharge  -> flag it, exclude from length of stay
     4. Discharge before admit       -> flag it, exclude from length of stay
     5. Inconsistent sex values      -> standardize with CASE

   - ALL DATA IS RANDOMLY GENERATED. No real patient data.
   - Needs SQL Server 2016+ (Express is fine). Run in ONE session.
   - Sizes: 2,000 patients, ~10,000 encounters, 2024-01-01 .. 2025-12-31.
   - Results differ slightly each run (NEWID() randomness).

   Power BI relationships (one-to-many, single direction, dim -> fact):
     DimDate[date]                 -> FactEncounter[admit_date]
     DimPatient[patient_id]        -> FactEncounter[patient_id]
     DimDepartment[department_id]  -> FactEncounter[department_id]
   ========================================================================== */

SET NOCOUNT ON;
GO

IF DB_ID('HospitalSimple') IS NULL
    CREATE DATABASE HospitalSimple;
GO
USE HospitalSimple;
GO

/* ---------- 1. Clean slate ---------- */
DROP TABLE IF EXISTS dbo.FactEncounter;
DROP TABLE IF EXISTS dbo.DimPatient;
DROP TABLE IF EXISTS dbo.DimDepartment;
DROP TABLE IF EXISTS dbo.DimDate;
DROP TABLE IF EXISTS dbo.DQ_PlantedIssues;
GO

/* ---------- 2. Tables ---------- */
CREATE TABLE dbo.DimDate (
    date_key     INT         NOT NULL PRIMARY KEY,   -- yyyymmdd
    [date]       DATE        NOT NULL,
    [year]       INT         NOT NULL,
    [quarter]    INT         NOT NULL,
    [month]      INT         NOT NULL,
    month_name   VARCHAR(10) NOT NULL,
    weekday_name VARCHAR(10) NOT NULL
);

CREATE TABLE dbo.DimDepartment (
    department_id   INT         NOT NULL PRIMARY KEY,
    department_name VARCHAR(60) NOT NULL,
    service_line    VARCHAR(40) NOT NULL,
    dept_type       VARCHAR(12) NOT NULL,   -- Inpatient / Emergency / Outpatient
    type_seq        INT         NOT NULL    -- position within dept_type (used by the generator)
);

CREATE TABLE dbo.DimPatient (
    patient_id INT         NOT NULL PRIMARY KEY,
    mrn        VARCHAR(15) NOT NULL,
    first_name VARCHAR(30) NULL,
    last_name  VARCHAR(30) NULL,
    sex        VARCHAR(10) NULL,
    birth_date DATE        NULL,
    age_group  VARCHAR(10) NULL
);

-- No foreign keys on purpose, so the planted NULL department can exist.
CREATE TABLE dbo.FactEncounter (
    encounter_id     INT         NOT NULL PRIMARY KEY,
    patient_id       INT         NULL,
    department_id    INT         NULL,
    encounter_type   VARCHAR(12) NOT NULL,   -- Inpatient / Emergency / Outpatient
    admit_date       DATE        NOT NULL,
    discharge_date   DATE        NULL,
    length_of_stay   INT         NULL,
    payer_class      VARCHAR(12) NULL,
    no_show_flag     BIT         NOT NULL DEFAULT 0,   -- outpatient appointments only
    readmit_30d_flag BIT         NOT NULL DEFAULT 0    -- inpatient only
);

CREATE TABLE dbo.DQ_PlantedIssues (
    issue_id      INT IDENTITY(1,1) PRIMARY KEY,
    table_name    VARCHAR(30),
    issue         VARCHAR(150),
    rows_affected INT,
    how_to_detect VARCHAR(250),
    suggested_fix VARCHAR(250)
);
GO

/* ---------- 3. Lookup lists (temp) ---------- */
DROP TABLE IF EXISTS #FirstNames;
DROP TABLE IF EXISTS #LastNames;

CREATE TABLE #FirstNames (id INT PRIMARY KEY, name VARCHAR(30));
CREATE TABLE #LastNames  (id INT PRIMARY KEY, name VARCHAR(30));

INSERT #FirstNames VALUES
 (1,'James'),(2,'Maria'),(3,'Robert'),(4,'Linda'),(5,'Michael'),
 (6,'Patricia'),(7,'William'),(8,'Jennifer'),(9,'David'),(10,'Elizabeth'),
 (11,'Richard'),(12,'Susan'),(13,'Joseph'),(14,'Jessica'),(15,'Thomas'),
 (16,'Sarah'),(17,'Daniel'),(18,'Karen'),(19,'Matthew'),(20,'Nancy');

INSERT #LastNames VALUES
 (1,'Smith'),(2,'Johnson'),(3,'Williams'),(4,'Brown'),(5,'Jones'),
 (6,'Garcia'),(7,'Miller'),(8,'Davis'),(9,'Rodriguez'),(10,'Martinez'),
 (11,'Hernandez'),(12,'Lopez'),(13,'Wilson'),(14,'Anderson'),(15,'Thomas'),
 (16,'Taylor'),(17,'Moore'),(18,'Jackson'),(19,'Martin'),(20,'Lee');
GO

/* ---------- 4. DimDate (731 days) ---------- */
;WITH n AS (
    SELECT TOP (731) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
INSERT dbo.DimDate (date_key, [date], [year], [quarter], [month], month_name, weekday_name)
SELECT CONVERT(INT, CONVERT(CHAR(8), x.d, 112)),
       x.d,
       YEAR(x.d),
       DATEPART(QUARTER, x.d),
       MONTH(x.d),
       DATENAME(MONTH, x.d),
       DATENAME(WEEKDAY, x.d)
FROM n
CROSS APPLY (SELECT DATEADD(DAY, n.i, CAST('2024-01-01' AS DATE)) AS d) x;
GO

/* ---------- 5. DimDepartment (7 departments) ---------- */
INSERT dbo.DimDepartment (department_id, department_name, service_line, dept_type, type_seq) VALUES
 (1, 'Medical-Surgical Unit', 'Medicine',     'Inpatient',  1),
 (2, 'Cardiac Care Unit',     'Cardiology',   'Inpatient',  2),
 (3, 'Orthopedic Unit',       'Orthopedics',  'Inpatient',  3),
 (4, 'Emergency Department',  'Emergency',    'Emergency',  1),
 (5, 'Primary Care Clinic',   'Primary Care', 'Outpatient', 1),
 (6, 'Cardiology Clinic',     'Cardiology',   'Outpatient', 2),
 (7, 'Orthopedic Clinic',     'Orthopedics',  'Outpatient', 3);
GO

/* ---------- 6. DimPatient (2,000 adult patients) ----------
   Random numbers are saved into a temp table first, because NEWID() gets
   re-evaluated every time a CTE column is referenced. */
DROP TABLE IF EXISTS #pat_stage;

SELECT TOP (2000)
       ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS i,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r1,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r2,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r3,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r4
INTO #pat_stage
FROM sys.all_objects a CROSS JOIN sys.all_objects b;

INSERT dbo.DimPatient (patient_id, mrn, first_name, last_name, sex, birth_date, age_group)
SELECT s.i,
       'MRN' + CAST(1000000 + s.i AS VARCHAR(10)),
       fn.name,
       ln.name,
       CASE WHEN s.r2 % 2 = 0 THEN 'F' ELSE 'M' END,
       b.birth_date,
       CASE WHEN a.age < 35 THEN '18-34'
            WHEN a.age < 50 THEN '35-49'
            WHEN a.age < 65 THEN '50-64'
            WHEN a.age < 80 THEN '65-79'
            ELSE '80+' END
FROM #pat_stage s
JOIN #FirstNames fn ON fn.id = 1 + (s.r3 % 20)
JOIN #LastNames  ln ON ln.id = 1 + (s.r4 % 20)
CROSS APPLY (SELECT DATEADD(DAY, -(6570 + s.r1 % 28470), CAST('2025-12-31' AS DATE)) AS birth_date) b
CROSS APPLY (SELECT DATEDIFF(DAY, b.birth_date, CAST('2025-12-31' AS DATE)) / 365 AS age) a;
GO

/* ---------- 7. FactEncounter (clean load, 10,000 rows) ----------
   Mix: 25% inpatient, 25% emergency, 50% outpatient.
   20% of encounters go to the first 200 patients ("frequent" patients),
   so 30-day readmissions actually occur. */
DROP TABLE IF EXISTS #enc_stage;
DROP TABLE IF EXISTS #enc2;

SELECT TOP (10000)
       ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r1,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r2,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r3,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r4,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r5,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r6,
       ABS(CHECKSUM(NEWID()) % 1000000) AS r7
INTO #enc_stage
FROM sys.all_objects a CROSS JOIN sys.all_objects b;

SELECT s.n AS encounter_id,
       p.patient_id,
       d.department_id,
       t.enc_type AS encounter_type,
       a.admit_date,
       DATEADD(DAY, l.los, a.admit_date) AS discharge_date,
       l.los AS length_of_stay,
       CASE WHEN s.r7 % 100 < 40 THEN 'Commercial'
            WHEN s.r7 % 100 < 70 THEN 'Medicare'
            WHEN s.r7 % 100 < 90 THEN 'Medicaid'
            ELSE 'Self-Pay' END AS payer_class,
       CASE WHEN t.enc_type = 'Outpatient' AND s.r6 % 100 < 8 THEN 1 ELSE 0 END AS no_show_flag
INTO #enc2
FROM #enc_stage s
CROSS APPLY (SELECT CASE WHEN s.r1 % 100 < 25 THEN 'Inpatient'
                         WHEN s.r1 % 100 < 50 THEN 'Emergency'
                         ELSE 'Outpatient' END AS enc_type) t
JOIN dbo.DimDepartment d
  ON d.dept_type = t.enc_type
 AND d.type_seq  = CASE WHEN t.enc_type = 'Emergency' THEN 1 ELSE 1 + s.r2 % 3 END
CROSS APPLY (SELECT CASE WHEN s.r3 % 10 < 2 THEN 1 + (s.r3 / 10) % 200
                         ELSE 1 + (s.r3 / 10) % 2000 END AS patient_id) p
CROSS APPLY (SELECT DATEADD(DAY, s.r4 % 715, CAST('2024-01-01' AS DATE)) AS admit_date) a
CROSS APPLY (SELECT CASE WHEN t.enc_type = 'Inpatient'
                         THEN 1 + (s.r5 / 7) % 4
                              + CASE WHEN s.r5 % 10 < 3 THEN (s.r5 / 10) % 8 ELSE 0 END
                         ELSE 0 END AS los) l;

INSERT dbo.FactEncounter
       (encounter_id, patient_id, department_id, encounter_type, admit_date,
        discharge_date, length_of_stay, payer_class, no_show_flag, readmit_30d_flag)
SELECT encounter_id, patient_id, department_id, encounter_type, admit_date,
       discharge_date, length_of_stay, payer_class, no_show_flag, 0
FROM #enc2;

CREATE INDEX IX_FactEncounter_Patient
    ON dbo.FactEncounter (patient_id, encounter_type, admit_date)
    INCLUDE (discharge_date);
GO

/* ---------- 8. 30-day readmission flag (computed on the CLEAN data) ----------
   An inpatient stay is flagged if the same patient has another inpatient
   admission after discharge and within 30 days. */
UPDATE e
SET    readmit_30d_flag = 1
FROM   dbo.FactEncounter AS e
WHERE  e.encounter_type = 'Inpatient'
  AND  EXISTS (SELECT 1
               FROM dbo.FactEncounter AS e2
               WHERE e2.patient_id     = e.patient_id
                 AND e2.encounter_type = 'Inpatient'
                 AND e2.admit_date     > e.discharge_date
                 AND e2.admit_date    <= DATEADD(DAY, 30, e.discharge_date));
GO

/* ==========================================================================
   9. PLANT THE 5 DATA QUALITY ISSUES (everything below is deliberate)
   ========================================================================== */
DECLARE @maxid INT;

DROP TABLE IF EXISTS #pool_ip;
DROP TABLE IF EXISTS #pool_all;
DROP TABLE IF EXISTS #pool_pat;

-- Random, non-overlapping row sets for each issue
SELECT encounter_id, ROW_NUMBER() OVER (ORDER BY NEWID()) AS rk
INTO #pool_ip
FROM dbo.FactEncounter
WHERE encounter_type = 'Inpatient';

SELECT encounter_id, ROW_NUMBER() OVER (ORDER BY NEWID()) AS rk
INTO #pool_all
FROM dbo.FactEncounter
WHERE encounter_id NOT IN (SELECT encounter_id FROM #pool_ip WHERE rk <= 90);

SELECT patient_id, ROW_NUMBER() OVER (ORDER BY NEWID()) AS rk
INTO #pool_pat
FROM dbo.DimPatient;

/* --- Issue 1: exact duplicate encounters (new encounter_id, all else identical) --- */
SELECT @maxid = MAX(encounter_id) FROM dbo.FactEncounter;

INSERT dbo.FactEncounter
       (encounter_id, patient_id, department_id, encounter_type, admit_date,
        discharge_date, length_of_stay, payer_class, no_show_flag, readmit_30d_flag)
SELECT @maxid + ROW_NUMBER() OVER (ORDER BY f.encounter_id),
       f.patient_id, f.department_id, f.encounter_type, f.admit_date,
       f.discharge_date, f.length_of_stay, f.payer_class, f.no_show_flag, f.readmit_30d_flag
FROM dbo.FactEncounter f
JOIN #pool_all p ON p.encounter_id = f.encounter_id
WHERE p.rk BETWEEN 1 AND 40;

INSERT dbo.DQ_PlantedIssues (table_name, issue, rows_affected, how_to_detect, suggested_fix)
VALUES ('FactEncounter', 'Duplicate encounters (identical except encounter_id)',
        @@ROWCOUNT,
        'GROUP BY patient_id, department_id, encounter_type, admit_date, payer_class HAVING COUNT(*) > 1',
        'Keep one row per group using ROW_NUMBER() OVER (PARTITION BY ...) and keep rn = 1');

/* --- Issue 2: missing department_id --- */
UPDATE f
SET    department_id = NULL
FROM   dbo.FactEncounter f
JOIN   #pool_all p ON p.encounter_id = f.encounter_id
WHERE  p.rk BETWEEN 41 AND 90;

INSERT dbo.DQ_PlantedIssues (table_name, issue, rows_affected, how_to_detect, suggested_fix)
VALUES ('FactEncounter', 'NULL department_id',
        @@ROWCOUNT,
        'WHERE department_id IS NULL',
        'Map to an Unknown department (id 0) so the encounter still counts in totals');

/* --- Issue 3: inpatient missing discharge date --- */
UPDATE f
SET    discharge_date = NULL
FROM   dbo.FactEncounter f
JOIN   #pool_ip p ON p.encounter_id = f.encounter_id
WHERE  p.rk BETWEEN 1 AND 60;

INSERT dbo.DQ_PlantedIssues (table_name, issue, rows_affected, how_to_detect, suggested_fix)
VALUES ('FactEncounter', 'Inpatient encounters with NULL discharge_date (length_of_stay still filled in)',
        @@ROWCOUNT,
        'WHERE encounter_type = ''Inpatient'' AND discharge_date IS NULL',
        'Do not guess a date. Flag the row and exclude it from length-of-stay metrics');

/* --- Issue 4: discharge before admit --- */
UPDATE f
SET    discharge_date = DATEADD(DAY, -(1 + f.encounter_id % 3), f.admit_date)
FROM   dbo.FactEncounter f
JOIN   #pool_ip p ON p.encounter_id = f.encounter_id
WHERE  p.rk BETWEEN 61 AND 90;

INSERT dbo.DQ_PlantedIssues (table_name, issue, rows_affected, how_to_detect, suggested_fix)
VALUES ('FactEncounter', 'discharge_date earlier than admit_date',
        @@ROWCOUNT,
        'WHERE discharge_date < admit_date',
        'Flag the row and exclude it from length-of-stay metrics');

/* --- Issue 5: inconsistent sex coding --- */
UPDATE p
SET    sex = CASE WHEN pl.rk % 2 = 0 THEN 'Male' ELSE 'female' END
FROM   dbo.DimPatient p
JOIN   #pool_pat pl ON pl.patient_id = p.patient_id
WHERE  pl.rk BETWEEN 1 AND 100;

INSERT dbo.DQ_PlantedIssues (table_name, issue, rows_affected, how_to_detect, suggested_fix)
VALUES ('DimPatient', 'Non-standard sex values (Male, female) instead of M/F',
        @@ROWCOUNT,
        'SELECT sex, COUNT(*) FROM DimPatient GROUP BY sex',
        'Standardize with CASE: take the first letter, uppercase it, keep only M or F');
GO

/* ---------- 10. Sanity checks ---------- */
SELECT 'DimDate' AS table_name, COUNT(*) AS row_count FROM dbo.DimDate
UNION ALL SELECT 'DimDepartment', COUNT(*) FROM dbo.DimDepartment
UNION ALL SELECT 'DimPatient',    COUNT(*) FROM dbo.DimPatient
UNION ALL SELECT 'FactEncounter', COUNT(*) FROM dbo.FactEncounter;

SELECT encounter_type,
       COUNT(*)                                   AS encounters,
       AVG(CAST(length_of_stay AS DECIMAL(9,2))) AS avg_los,
       SUM(CAST(readmit_30d_flag AS INT))         AS readmits,
       SUM(CAST(no_show_flag AS INT))             AS no_shows
FROM dbo.FactEncounter
GROUP BY encounter_type;

-- Answer key: use this AFTER you've written your own validation queries
SELECT * FROM dbo.DQ_PlantedIssues ORDER BY issue_id;
GO
