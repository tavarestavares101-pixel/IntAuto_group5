-- 01_cleaning.sql
-- Limpeza dados EEA 2023 - PostgreSQL (Grupo 5)


--DROP VIEW  IF EXISTS cars_export;
--DROP TABLE IF EXISTS cars_clean, cars_by_model,
                    -- cars_step1, cars_step2, cars_step3,
                   --  cars_step4, cars_step5, cars_step6;




-- Criar a tabela inicial com as colunas do CSV
CREATE TABLE IF NOT EXISTS cars_raw (
    vehicle_id BIGINT, obfcm_source TEXT, obfcm_period INT,
    fuel_l DOUBLE PRECISION, distance_km DOUBLE PRECISION,
    dist_cd_eng_off_km DOUBLE PRECISION, dist_cd_eng_on_km DOUBLE PRECISION,
    dist_ci_km DOUBLE PRECISION, fuel_cd_l DOUBLE PRECISION,
    fuel_ci_l DOUBLE PRECISION, grid_energy_kwh DOUBLE PRECISION,
    country TEXT, vfn TEXT, mh TEXT, t TEXT, va TEXT, ve TEXT,
    mk TEXT, cn TEXT, cr TEXT,
    m_kg DOUBLE PRECISION, mt_kg DOUBLE PRECISION, ewltp_g_km DOUBLE PRECISION,
    ft TEXT, fm TEXT, ec_cm3 DOUBLE PRECISION, ep_kw DOUBLE PRECISION,
    z_wh_km DOUBLE PRECISION, reg_year INT,
    fuel_consumption_wltp DOUBLE PRECISION, electric_range_km DOUBLE PRECISION,
    used_in_calculation INT
);

-- Import feito pelo pgAdmin (ou psql):
-- \copy cars_raw FROM '2023_Cars_Raw.csv' WITH (FORMAT csv, HEADER true, NULL 'NULL', ENCODING 'UTF8')

-- Ver quantas linhas vieram no total 
SELECT COUNT(*) AS raw_rows FROM cars_raw;

-- Ver o funil de filtragem básico para o relatório
SELECT
    COUNT(*) AS total,
    COUNT(*) FILTER (WHERE used_in_calculation = 1) AS validated,
    COUNT(*) FILTER (WHERE used_in_calculation = 1 AND distance_km > 1000) AS over_1000km,
    COUNT(*) FILTER (WHERE used_in_calculation = 1 AND distance_km > 1000
                       AND fuel_l IS NOT NULL AND m_kg IS NOT NULL 
                       AND ec_cm3 IS NOT NULL AND ep_kw IS NOT NULL 
                       AND ewltp_g_km IS NOT NULL 
                       AND TRIM(mk) <> '' AND TRIM(cn) <> '' AND TRIM(ft) <> '' AND TRIM(fm) <> '') AS no_missing
FROM cars_raw;


--  Filtrar carros validados, com mais de 1000km e sem dados em falta
DROP TABLE IF EXISTS cars_step1;

CREATE TABLE cars_step1 AS
SELECT vehicle_id, fuel_l, distance_km, dist_cd_eng_off_km, dist_cd_eng_on_km, 
       grid_energy_kwh, country, mk, cn, m_kg, mt_kg, ewltp_g_km, ft, fm,
       ec_cm3, ep_kw, reg_year, fuel_consumption_wltp, electric_range_km
FROM cars_raw
WHERE used_in_calculation = 1
  AND distance_km > 1000
  AND fuel_l IS NOT NULL AND m_kg IS NOT NULL AND ec_cm3 IS NOT NULL 
  AND ep_kw IS NOT NULL AND ewltp_g_km IS NOT NULL
  AND TRIM(mk) <> '' AND TRIM(cn) <> '' AND TRIM(ft) <> '' AND TRIM(fm) <> '';

SELECT COUNT(*) AS step1_rows FROM cars_step1;    -- 6 418 481


-- Teste rápido para ver as diferentes formas como a Volkswagen aparece escrita
SELECT mk, COUNT(*) AS cars FROM cars_step1
WHERE mk ILIKE '%VOLKS%' OR mk = 'VW' GROUP BY mk ORDER BY cars DESC;


--  Uniformizar nomes de marcas e modelos (juntar variações)
DROP TABLE IF EXISTS cars_step3;
DROP TABLE IF EXISTS cars_step2;

CREATE TABLE cars_step2 AS
WITH prep AS (
    SELECT *,
        REGEXP_REPLACE(UPPER(TRIM(mk)), '\s+', ' ', 'g') AS b,
        REGEXP_REPLACE(TRANSLATE(REGEXP_REPLACE(UPPER(TRIM(mk)), '\s+', ' ', 'g'), 'ŠËÉ', 'SEE'), '[^A-Z]', '', 'g') AS k,
        REGEXP_REPLACE(UPPER(TRIM(cn)), '\s+', ' ', 'g') AS cn_clean,
        REGEXP_REPLACE(UPPER(cn), '[^A-Z0-9]', '', 'g') AS cn_key
    FROM cars_step1
),
cleaned AS (
    SELECT *,
        CASE
            WHEN k LIKE '%VOLKSWAGEN%' OR k = 'VW' THEN 'VOLKSWAGEN'
            WHEN k LIKE '%KODA' THEN 'SKODA'
            WHEN k LIKE 'MERCEDES%' THEN 'MERCEDES-BENZ'
            WHEN k LIKE 'CITROEN%' OR k = 'AUTOMOBILESCITROEN' THEN 'CITROEN'
            WHEN k = 'BMWI' THEN 'BMW'
            WHEN k LIKE 'MGROEWE%' THEN 'MG'
            WHEN k LIKE 'FORD%' THEN 'FORD'
            WHEN k LIKE 'OPEL%' THEN 'OPEL'
            WHEN k LIKE 'MITSUBISHI%' THEN 'MITSUBISHI'
            WHEN k LIKE 'PORSCHE%' THEN 'PORSCHE'
            WHEN k LIKE 'RENAULT%' THEN 'RENAULT'
            WHEN k LIKE 'VOLVO%' THEN 'VOLVO'
            WHEN k LIKE 'AUDI%' THEN 'AUDI'
            WHEN k LIKE 'DS%' THEN 'DS'
            WHEN k LIKE 'LANDROVER%' THEN 'LAND ROVER'
            WHEN k LIKE 'MAZDA%' THEN 'MAZDA'
            WHEN k LIKE 'BENTLEY%' THEN 'BENTLEY'
            WHEN k LIKE 'SSANGYONG%' THEN 'SSANGYONG'
            ELSE b
        END AS mk_clean
    FROM prep
)
SELECT *, mk_clean || ' | ' || cn_key AS model_group FROM cleaned;

-- Tirar as colunas auxiliares que já não fazem falta
ALTER TABLE cars_step2 DROP COLUMN b, DROP COLUMN k;

SELECT COUNT(*) AS cars, COUNT(DISTINCT mk) AS makes_before, COUNT(DISTINCT mk_clean) AS makes_after,
       COUNT(DISTINCT mk || '|' || cn) AS models_before, COUNT(DISTINCT model_group) AS models_after
FROM cars_step2;


--  Classificar motor (powertrain), calcular consumo real e tirar valores impossíveis
DROP TABLE IF EXISTS cars_step3;

CREATE TABLE cars_step3 AS
WITH calc AS (
    SELECT *,
        LOWER(TRIM(ft)) AS ft_clean,
        UPPER(TRIM(fm)) AS fm_clean,
        CASE
            WHEN UPPER(TRIM(fm)) = 'P' AND LOWER(ft) LIKE '%petrol%' THEN 'PHEV_petrol'
            WHEN UPPER(TRIM(fm)) = 'P' AND LOWER(ft) LIKE '%diesel%' THEN 'PHEV_diesel'
            WHEN LOWER(ft) LIKE '%petrol%' THEN 'Petrol_ICE_HEV'
            WHEN LOWER(ft) LIKE '%diesel%' THEN 'Diesel_ICE_HEV'
            ELSE 'Other'
        END AS powertrain,
        100.0 * fuel_l / distance_km AS y_real,
        ep_kw / m_kg AS power_to_mass
    FROM cars_step2
)
SELECT * FROM calc
WHERE powertrain <> 'Other'
  AND fuel_l > 0 AND ewltp_g_km > 0
  AND m_kg BETWEEN 500 AND 4500
  AND ec_cm3 BETWEEN 500 AND 8000
  AND ep_kw BETWEEN 20 AND 1000
  AND ((powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') AND y_real BETWEEN 2 AND 30)
    OR (powertrain IN ('PHEV_petrol', 'PHEV_diesel') AND y_real > 0 AND y_real <= 30));

SELECT COUNT(*) AS step3_rows FROM cars_step3;


--  Verificar se há carros repetidos e contar por tipo de motor
SELECT COUNT(*) AS rows, COUNT(DISTINCT vehicle_id) AS different_vehicles FROM cars_step3;

SELECT powertrain, COUNT(*) AS cars FROM cars_step3 GROUP BY powertrain ORDER BY cars DESC;

-- Índices para as próximas queries não demorarem tanto
CREATE INDEX IF NOT EXISTS idx_step3_powertrain ON cars_step3 (powertrain);
CREATE INDEX IF NOT EXISTS idx_step3_mk ON cars_step3 (mk_clean);

DROP TABLE IF EXISTS cars_step4;
DROP TABLE IF EXISTS cars_step5;


-- Validar o WLTP oficial cruzando com o CO2
CREATE TABLE cars_step5 AS
SELECT *,
       CASE WHEN ewltp_g_km / NULLIF(fuel_consumption_wltp, 0) BETWEEN 18 AND 30 THEN fuel_consumption_wltp END AS wltp_ok
FROM cars_step3;

-- Ver quantos valores WLTP estão em falta, errados ou certos
SELECT COUNT(*) FILTER (WHERE fuel_consumption_wltp IS NULL) AS wltp_missing,
       COUNT(*) FILTER (WHERE fuel_consumption_wltp IS NOT NULL AND wltp_ok IS NULL) AS wltp_wrong,
       COUNT(*) FILTER (WHERE wltp_ok IS NOT NULL) AS wltp_good
FROM cars_step5;

-- Calcular o fator 'a' para estimar os WLTP que faltam
SELECT powertrain, 
       SUM(wltp_ok * ewltp_g_km) / SUM(ewltp_g_km ^ 2) AS a,
       SUM(ewltp_g_km ^ 2) / SUM(wltp_ok * ewltp_g_km) AS g_co2_per_l100km
FROM cars_step5 WHERE wltp_ok IS NOT NULL GROUP BY powertrain;


--  Preencher os WLTP em falta/errados e calcular a diferença para o real
DROP TABLE IF EXISTS cars_step6;

CREATE TABLE cars_step6 AS
WITH f AS (
    SELECT powertrain, SUM(wltp_ok * ewltp_g_km) / SUM(ewltp_g_km ^ 2) AS a
    FROM cars_step5 WHERE wltp_ok IS NOT NULL GROUP BY powertrain
)
SELECT c.*,
       COALESCE(c.wltp_ok, f.a * c.ewltp_g_km) AS wltp,
       (c.wltp_ok IS NULL) AS wltp_imputed,
       c.y_real - COALESCE(c.wltp_ok, f.a * c.ewltp_g_km) AS delta_y
FROM cars_step5 c JOIN f USING (powertrain);

-- Confirmar se ficou tudo preenchido
SELECT COUNT(*) AS cars,
       COUNT(*) FILTER (WHERE wltp IS NULL) AS still_missing,
       COUNT(*) FILTER (WHERE wltp_imputed) AS filled
FROM cars_step6;


--  Limpeza final de outliers extremos 
DROP TABLE IF EXISTS cars_clean;

CREATE TABLE cars_clean AS
WITH lim AS (
    SELECT powertrain,
           percentile_cont(0.25) WITHIN GROUP (ORDER BY CASE WHEN powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') THEN y_real / wltp ELSE delta_y END) AS q1,
           percentile_cont(0.75) WITHIN GROUP (ORDER BY CASE WHEN powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') THEN y_real / wltp ELSE delta_y END) AS q3
    FROM cars_step6 GROUP BY powertrain
)
SELECT c.* FROM cars_step6 c JOIN lim l USING (powertrain)
WHERE (CASE WHEN c.powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') THEN c.y_real / c.wltp ELSE c.delta_y END)
      BETWEEN l.q1 - 3 * (l.q3 - l.q1) AND l.q3 + 3 * (l.q3 - l.q1);

SELECT powertrain, COUNT(*) AS cars FROM cars_clean GROUP BY powertrain ORDER BY cars DESC;


-- Comparar os carros removidos com os que ficaram

SELECT CASE WHEN k.vehicle_id IS NULL THEN 'removed' ELSE 'kept' END AS status,
       COUNT(*) AS cars, ROUND(AVG(a.ep_kw)) AS avg_power_kw, ROUND(AVG(a.y_real)::numeric, 2) AS avg_real_consumption
FROM cars_step6 a LEFT JOIN cars_clean k USING (vehicle_id) GROUP BY status;



--  Top 15 modelos que perderam mais carros no filtro


SELECT a.model_group, COUNT(*) AS removed
FROM cars_step6 a LEFT JOIN cars_clean k USING (vehicle_id)
WHERE k.vehicle_id IS NULL GROUP BY a.model_group ORDER BY removed DESC LIMIT 15;



--   Tabela agregada por modelo e motor


DROP TABLE IF EXISTS cars_by_model;

CREATE TABLE cars_by_model AS
SELECT model_group, powertrain,
       MIN(mk_clean) AS mk, MIN(cn_clean) AS cn, COUNT(*) AS n_cars,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY y_real) AS median_y_real,
       percentile_cont(0.75) WITHIN GROUP (ORDER BY y_real) - percentile_cont(0.25) WITHIN GROUP (ORDER BY y_real) AS iqr_y_real,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY wltp) AS median_wltp,
       AVG(m_kg) AS avg_m_kg, AVG(ec_cm3) AS avg_ec_cm3, AVG(ep_kw) AS avg_ep_kw, AVG(power_to_mass) AS avg_power_to_mass
FROM cars_clean GROUP BY model_group, powertrain;

SELECT COUNT(*) AS rows FROM cars_by_model;




--   Consultas para análise dos resultados (Gaps)
-- Gap geral por motor
SELECT powertrain, COUNT(*) AS cars,
       ROUND(AVG(y_real)::numeric, 2) AS avg_real,
       ROUND(AVG(wltp)::numeric, 2) AS avg_wltp,
       ROUND((100 * (AVG(y_real) / AVG(wltp) - 1))::numeric, 1) AS gap_pct
FROM cars_clean GROUP BY powertrain ORDER BY powertrain;

-- Gap por marca (só gasolina/gasóleo, mínimo 10k carros)
SELECT mk_clean AS make, COUNT(*) AS cars,
       ROUND(AVG(y_real)::numeric, 2) AS avg_real,
       ROUND(AVG(wltp)::numeric, 2) AS avg_wltp,
       ROUND((100 * (AVG(y_real) / AVG(wltp) - 1))::numeric, 1) AS gap_pct
FROM cars_clean WHERE powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV')
GROUP BY mk_clean HAVING COUNT(*) >= 10000 ORDER BY gap_pct DESC;

-- Gap por país
SELECT country, COUNT(*) AS cars,
       ROUND((100 * (AVG(y_real) / AVG(wltp) - 1))::numeric, 1) AS gap_pct
FROM cars_clean WHERE powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV')
GROUP BY country HAVING COUNT(*) >= 10000 ORDER BY gap_pct DESC;

-- Gap por ano de registo e motor
SELECT powertrain, reg_year, COUNT(*) AS cars,
       ROUND((100 * (AVG(y_real) / AVG(wltp) - 1))::numeric, 1) AS gap_pct
FROM cars_clean GROUP BY powertrain, reg_year ORDER BY powertrain, reg_year;


--View para os notebooks de Python
DROP VIEW IF EXISTS cars_export;

CREATE VIEW cars_export AS
SELECT ROUND(distance_km::numeric, 1) AS total_distance_km,
       ROUND(dist_cd_eng_off_km::numeric, 1) AS dist_cd_eng_off_km,
       ROUND(dist_cd_eng_on_km::numeric, 1) AS dist_cd_eng_on_km,
       ROUND(grid_energy_kwh::numeric, 1) AS grid_energy_kwh,
       electric_range_km, country, reg_year,
       mk_clean AS mk, cn_key AS cn, model_group,
       m_kg, ec_cm3, ep_kw,
       ROUND(power_to_mass::numeric, 5) AS power_to_mass,
       ft_clean, fm_clean, powertrain,
       ROUND(wltp::numeric, 4) AS fuel_consumption_wltp,
       wltp_imputed,
       ROUND(y_real::numeric, 4) AS y_real,
       ROUND(delta_y::numeric, 4) AS delta_y
FROM cars_clean
ORDER BY vehicle_id;
SELECT COUNT(*) FROM cars_export;

--Exportar os dois ficheiros CSV finais
COPY (SELECT * FROM cars_export) TO 'C:/Users/Public/2023_Cars_Clean_1.csv' WITH (FORMAT csv, HEADER true);
COPY (SELECT * FROM cars_by_model) TO 'C:/Users/Public/cars_by_model1.csv' WITH (FORMAT csv, HEADER true);


