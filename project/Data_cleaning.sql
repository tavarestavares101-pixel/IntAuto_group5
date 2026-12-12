-- 01_cleaning.sql
-- Cleaning of the EEA 2023 raw data in PostgreSQL (Group 5)


-- Creates the raw table with the same columns as the CSV.
CREATE TABLE IF NOT EXISTS cars_raw (
    vehicle_id            BIGINT,
    obfcm_source          TEXT,
    obfcm_period          INT,
    fuel_l                DOUBLE PRECISION,
    distance_km           DOUBLE PRECISION,
    dist_cd_eng_off_km    DOUBLE PRECISION,
    dist_cd_eng_on_km     DOUBLE PRECISION,
    dist_ci_km            DOUBLE PRECISION,
    fuel_cd_l             DOUBLE PRECISION,
    fuel_ci_l             DOUBLE PRECISION,
    grid_energy_kwh       DOUBLE PRECISION,
    country               TEXT,
    vfn                   TEXT,
    mh                    TEXT,
    t                     TEXT,
    va                    TEXT,
    ve                    TEXT,
    mk                    TEXT,
    cn                    TEXT,
    cr                    TEXT,
    m_kg                  DOUBLE PRECISION,
    mt_kg                 DOUBLE PRECISION,
    ewltp_g_km            DOUBLE PRECISION,
    ft                    TEXT,
    fm                    TEXT,
    ec_cm3                DOUBLE PRECISION,
    ep_kw                 DOUBLE PRECISION,
    z_wh_km               DOUBLE PRECISION,
    reg_year              INT,
    fuel_consumption_wltp DOUBLE PRECISION,
    electric_range_km     DOUBLE PRECISION,
    used_in_calculation   INT
);

-- The CSV was imported with pgAdmin (CSV, UTF8, header on, NULL = 'NULL').
-- Same thing in psql:
-- \copy cars_raw FROM '2023_Cars_Raw.csv' WITH (FORMAT csv, HEADER true, NULL 'NULL', ENCODING 'UTF8')

-- Checks the import (7 791 120 rows).
SELECT COUNT(*) AS raw_rows FROM cars_raw;


-- Counts how many cars are left after each filter (funnel for the report).
SELECT
    COUNT(*) AS total,
    COUNT(*) FILTER (WHERE used_in_calculation = 1) AS validated,
    COUNT(*) FILTER (WHERE used_in_calculation = 1
                       AND distance_km > 1000) AS over_1000km,
    COUNT(*) FILTER (WHERE used_in_calculation = 1
                       AND distance_km > 1000
                       AND fuel_l IS NOT NULL
                       AND m_kg IS NOT NULL AND ec_cm3 IS NOT NULL
                       AND ep_kw IS NOT NULL AND ewltp_g_km IS NOT NULL
                       AND COALESCE(TRIM(mk), '') <> ''
                       AND COALESCE(TRIM(cn), '') <> ''
                       AND COALESCE(TRIM(ft), '') <> ''
                       AND COALESCE(TRIM(fm), '') <> '') AS no_missing
FROM cars_raw;


-- Step 1: keeps validated cars with more than 1000 km and no missing values.
-- COALESCE/TRIM also catches empty text, not only NULL.
DROP TABLE IF EXISTS cars_step1;

CREATE TABLE cars_step1 AS
SELECT vehicle_id, fuel_l, distance_km,
       dist_cd_eng_off_km, dist_cd_eng_on_km, grid_energy_kwh,
       country, mk, cn, m_kg, mt_kg, ewltp_g_km, ft, fm,
       ec_cm3, ep_kw, reg_year, fuel_consumption_wltp, electric_range_km
FROM cars_raw
WHERE used_in_calculation = 1
  AND distance_km > 1000
  AND fuel_l IS NOT NULL
  AND m_kg IS NOT NULL AND ec_cm3 IS NOT NULL
  AND ep_kw IS NOT NULL AND ewltp_g_km IS NOT NULL
  AND COALESCE(TRIM(mk), '') <> ''
  AND COALESCE(TRIM(cn), '') <> ''
  AND COALESCE(TRIM(ft), '') <> ''
  AND COALESCE(TRIM(fm), '') <> '';

SELECT COUNT(*) AS step1_rows FROM cars_step1;   -- 6 418 481


-- Shows the different spellings of Volkswagen in the data.
SELECT mk, COUNT(*) AS cars
FROM cars_step1
WHERE mk ILIKE '%VOLKS%' OR mk = 'VW'
GROUP BY mk
ORDER BY cars DESC;


-- Step 2: cleans the make and model names.
-- b = name in upper case with single spaces.
-- k = only letters A-Z, used to match the different spellings.
-- Each CASE line merges the spellings of one make.
DROP TABLE IF EXISTS cars_step2;

CREATE TABLE cars_step2 AS
SELECT s.*,
    CASE
        WHEN k LIKE '%VOLKSWAGEN%' OR k = 'VW'             THEN 'VOLKSWAGEN'
        WHEN k LIKE '%KODA'                                THEN 'SKODA'
        WHEN k LIKE 'MERCEDES%'                            THEN 'MERCEDES-BENZ'
        WHEN k LIKE 'CITROEN%' OR k = 'AUTOMOBILESCITROEN' THEN 'CITROEN'
        WHEN k = 'BMWI'                                    THEN 'BMW'
        WHEN k LIKE 'MGROEWE%'                             THEN 'MG'
        WHEN k LIKE 'FORD%'                                THEN 'FORD'
        WHEN k LIKE 'OPEL%'                                THEN 'OPEL'
        WHEN k LIKE 'MITSUBISHI%'                          THEN 'MITSUBISHI'
        WHEN k LIKE 'PORSCHE%'                             THEN 'PORSCHE'
        WHEN k LIKE 'RENAULT%'                             THEN 'RENAULT'
        WHEN k LIKE 'VOLVO%'                               THEN 'VOLVO'
        ELSE b
    END AS mk_clean,
    REGEXP_REPLACE(UPPER(TRIM(s.cn)), '\s+', ' ', 'g') AS cn_clean
FROM (
    SELECT c.*,
        REGEXP_REPLACE(UPPER(TRIM(c.mk)), '\s+', ' ', 'g') AS b,
        REGEXP_REPLACE(
            TRANSLATE(REGEXP_REPLACE(UPPER(TRIM(c.mk)), '\s+', ' ', 'g'), 'ŠËÉ', 'SEE'),
            '[^A-Z]', '', 'g') AS k
    FROM cars_step1 c
) s;

-- Removes the helper columns.
ALTER TABLE cars_step2 DROP COLUMN b, DROP COLUMN k;


-- Checks the result: 140 -> 72 makes, 5001 -> 4239 make-model combinations.
SELECT COUNT(*)                                      AS cars,
       COUNT(DISTINCT mk)                            AS makes_before,
       COUNT(DISTINCT mk_clean)                      AS makes_after,
       COUNT(DISTINCT mk || '|' || cn)               AS models_before,
       COUNT(DISTINCT mk_clean || ' | ' || cn_clean) AS models_after
FROM cars_step2;


-- Step 3: adds powertrain, real consumption and power-to-mass,
-- and removes physically impossible values.
-- Plug-in hybrids (fm = 'P') are checked first.
-- Petrol and diesel cars (including normal hybrids): 2 to 30 L/100 km.
-- Plug-in hybrids can go lower because they also use electricity.
DROP TABLE IF EXISTS cars_step3;

CREATE TABLE cars_step3 AS
SELECT *
FROM (
    SELECT s.*,
        LOWER(TRIM(ft)) AS ft_clean,
        UPPER(TRIM(fm)) AS fm_clean,
        CASE
            WHEN UPPER(TRIM(fm)) = 'P' AND LOWER(ft) LIKE '%petrol%' THEN 'PHEV_petrol'
            WHEN UPPER(TRIM(fm)) = 'P' AND LOWER(ft) LIKE '%diesel%' THEN 'PHEV_diesel'
            WHEN LOWER(ft) LIKE '%petrol%'                            THEN 'Petrol_ICE_HEV'
            WHEN LOWER(ft) LIKE '%diesel%'                            THEN 'Diesel_ICE_HEV'
            ELSE 'Other'
        END AS powertrain,
        100.0 * fuel_l / distance_km AS y_real,       -- real consumption (L/100 km)
        ep_kw / m_kg                 AS power_to_mass
    FROM cars_step2 s
) t
WHERE powertrain <> 'Other'
  AND fuel_l > 0
  AND ewltp_g_km > 0
  AND m_kg   BETWEEN 500 AND 4500
  AND ec_cm3 BETWEEN 500 AND 8000
  AND ep_kw  BETWEEN 20  AND 1000
  AND (
        (powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') AND y_real BETWEEN 2 AND 30)
     OR (powertrain IN ('PHEV_petrol', 'PHEV_diesel')       AND y_real > 0 AND y_real <= 30)
  );

SELECT COUNT(*) AS step3_rows FROM cars_step3;   -- 6 417 188


-- Checks for duplicated cars (same numbers = no duplicates).
SELECT COUNT(*)                   AS rows,
       COUNT(DISTINCT vehicle_id) AS different_vehicles
FROM cars_step3;


-- Counts the cars of each powertrain.
SELECT powertrain, COUNT(*) AS cars
FROM cars_step3
GROUP BY powertrain
ORDER BY cars DESC;

-- Indexes to speed up the queries by powertrain and by make.
CREATE INDEX idx_step3_powertrain ON cars_step3 (powertrain);
CREATE INDEX idx_step3_mk         ON cars_step3 (mk_clean);