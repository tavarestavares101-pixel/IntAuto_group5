-- Data_cleaning.sql
-- Limpeza dados EEA 2023 - PostgreSQL (Grupo 5)


DROP VIEW IF EXISTS cars_export;
DROP TABLE IF EXISTS cars_clean, cars_by_model, cars_step1, cars_step2, cars_step3, cars_step4, cars_step5, cars_step6;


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

-- Import feito pelo pgAdmin:
--copy cars_raw FROM '2023_Cars_Raw.csv' WITH (FORMAT csv, HEADER true, NULL 'NULL', ENCODING 'UTF8');

-- ver quantas linhas vieram no total 
select count(*) as raw_rows from cars_raw;

-- ver quantos carros sobram em cada filtro

SELECT
    COUNT(*) AS total,
    sum(case when used_in_calculation = 1 then 1 else 0 end) as validated,
    sum(case when used_in_calculation = 1 and distance_km > 1000 then 1 else 0 end) as over_1000km,
    sum(case when used_in_calculation = 1 and distance_km > 1000
        and fuel_l is not null and m_kg is not null and ec_cm3 is not null
        and ep_kw is not null and ewltp_g_km is not null
        and trim(mk) <> '' and trim(cn) <> '' and trim(ft) <> '' and trim(fm) <> ''
        then 1 else 0 end) as no_missing
FROM cars_raw;


-- Filtrar carros validados, com mais de 1000km e sem dados em falta

DROP TABLE IF EXISTS cars_step1;

CREATE TABLE cars_step1 AS
SELECT vehicle_id, fuel_l, distance_km, dist_cd_eng_off_km, dist_cd_eng_on_km,
    grid_energy_kwh, country, mk, cn, m_kg, mt_kg, ewltp_g_km, ft, fm,
    ec_cm3, ep_kw, reg_year, fuel_consumption_wltp, electric_range_km
FROM cars_raw
WHERE used_in_calculation = 1
    and distance_km > 1000
    and fuel_l is not null and m_kg is not null and ec_cm3 is not null
    and ep_kw is not null and ewltp_g_km is not null
    and trim(mk) <> '' and trim(cn) <> '' and trim(ft) <> '' and trim(fm) <> '';

select count(*) as step1_rows from cars_step1; --6 418 481


-- teste rápido para ver as diferentes formas como a Volkswagen aparece escrita

select mk, count(*) as cars from cars_step1
where mk ILIKE '%VOLKS%' or mk = 'VW' group by mk order by cars desc;


-- uniformizar nomes de marcas e modelos (juntar variações)

DROP TABLE IF EXISTS cars_step3;
DROP TABLE IF EXISTS cars_step2;

CREATE TABLE cars_step2 AS
select *, mk_clean || ' | ' || cn_key as model_group
from (
    select *,
        REGEXP_REPLACE(UPPER(TRIM(cn)), '\s+', ' ', 'g') as cn_clean,
        REGEXP_REPLACE(UPPER(cn), '[^A-Z0-9]', '', 'g') as cn_key,
        case
            when upper(mk) like '%VOLKSWAGEN%' or upper(trim(mk)) = 'VW' then 'VOLKSWAGEN'
            when upper(mk) like '%KODA%' then 'SKODA'
            when upper(mk) like '%MERCEDES%' then 'MERCEDES-BENZ'
            when upper(mk) like '%CITRO%' then 'CITROEN'
            when upper(replace(mk, ' ', '')) = 'BMWI' then 'BMW'
            when upper(replace(mk, ' ', '')) like 'MGROEWE%' then 'MG'
            when upper(mk) like 'FORD%' then 'FORD'
            when upper(mk) like 'OPEL%' then 'OPEL'
            when upper(mk) like 'MITSUBISHI%' then 'MITSUBISHI'
            when upper(mk) like 'PORSCHE%' then 'PORSCHE'
            when upper(mk) like 'RENAULT%' then 'RENAULT'
            when upper(mk) like 'VOLVO%' then 'VOLVO'
            when upper(mk) like 'AUDI%' then 'AUDI'
            when upper(mk) like 'DS%' then 'DS'
            when upper(replace(mk, ' ', '')) like 'LANDROVER%' then 'LAND ROVER'
            when upper(mk) like 'MAZDA%' then 'MAZDA'
            when upper(mk) like 'BENTLEY%' then 'BENTLEY'
            when upper(mk) like 'SSANGYONG%' then 'SSANGYONG'
            else upper(trim(mk))
        end as mk_clean
    from cars_step1
) sub;

SELECT COUNT(*) AS cars, COUNT(DISTINCT mk) AS makes_before, COUNT(DISTINCT mk_clean) AS makes_after,
    COUNT(DISTINCT mk || '|' || cn) AS models_before, COUNT(DISTINCT model_group) AS models_after
FROM cars_step2;


-- Classificar motor, calcular consumo real e tirar valores impossíveis
drop table if exists cars_step3;

create table cars_step3 as
select *
from (
    select *,
        lower(trim(ft)) as ft_clean,
        upper(trim(fm)) as fm_clean,
        case
            when upper(trim(fm)) = 'P' and lower(ft) like '%petrol%' then 'PHEV_petrol'
            when upper(trim(fm)) = 'P' and lower(ft) like '%diesel%' then 'PHEV_diesel'
            when lower(ft) like '%petrol%' then 'Petrol_ICE_HEV'
            when lower(ft) like '%diesel%' then 'Diesel_ICE_HEV'
            else 'Other'
        end as powertrain,
        100.0 * fuel_l / distance_km as y_real,
        ep_kw / m_kg as power_to_mass
    from cars_step2
) calc
where powertrain <> 'Other'
    and fuel_l > 0 and ewltp_g_km > 0
    and m_kg between 500 and 4500
    and ec_cm3 between 500 and 8000
    and ep_kw between 20 and 1000
    and ((powertrain in ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') and y_real between 2 and 30)
        or (powertrain in ('PHEV_petrol', 'PHEV_diesel') and y_real > 0 and y_real <= 30));

SELECT COUNT(*) AS step3_rows FROM cars_step3;


-- Verificar se há carros repetidos e contar por tipo de motor
select count(*) as rows, count(distinct vehicle_id) as different_vehicles from cars_step3;

select powertrain, count(*) as cars from cars_step3 group by powertrain order by cars desc;

-- Índices para as próximas queries não demorarem tanto

CREATE INDEX IF NOT EXISTS idx_step3_powertrain ON cars_step3 (powertrain);
CREATE INDEX IF NOT EXISTS idx_step3_mk ON cars_step3 (mk_clean);


drop table if exists cars_step1, cars_step2, cars_step5;



CREATE TABLE cars_step5 AS
select *,
    case when fuel_consumption_wltp > 0 and (ewltp_g_km / fuel_consumption_wltp) between 18 and 30
        then fuel_consumption_wltp
        else null
    end as wltp_ok
from cars_step3;

-- ver quantos valores WLTP estão em falta, errados ou certos
SELECT
    sum(case when fuel_consumption_wltp is null then 1 else 0 end) as wltp_missing,
    sum(case when fuel_consumption_wltp is not null and wltp_ok is null then 1 else 0 end) as wltp_wrong,
    sum(case when wltp_ok is not null then 1 else 0 end) as wltp_good
FROM cars_step5;

--Calcular o fator a para estimar os WLTP que faltam
select powertrain, avg(wltp_ok / ewltp_g_km) as a, avg(ewltp_g_km / wltp_ok) as g_co2_per_l100km
from cars_step5 where wltp_ok is not null group by powertrain;


---Preencher os WLTP em falta e errados e calcular a diferença para o real
DROP TABLE IF EXISTS cars_step6;

CREATE TABLE cars_step6 AS
SELECT c.*,
    case when c.wltp_ok is not null then c.wltp_ok else f.a * c.ewltp_g_km end as wltp,
    case when c.wltp_ok is null then true else false end as wltp_imputed,
    c.y_real - (case when c.wltp_ok is not null then c.wltp_ok else f.a * c.ewltp_g_km end) as delta_y
FROM cars_step5 c
JOIN (
    select powertrain, avg(wltp_ok / ewltp_g_km) as a
    from cars_step5 where wltp_ok is not null
    group by powertrain
) f on c.powertrain = f.powertrain;

---confirmar se ficou tudo preenchido
select
    count(*) as cars,
    sum(case when wltp is null then 1 else 0 end) as still_missing,
    sum(case when wltp_imputed = true then 1 else 0 end) as filled
from cars_step6;

drop table if exists cars_step5;

-- tirar outliers
drop table if exists cars_clean;

CREATE TABLE cars_clean AS
select c.*
from cars_step6 c
join (
    select powertrain, avg(metrica) as media, stddev(metrica) as dp
    from (
        select powertrain,
            case when powertrain in ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') then y_real / wltp else delta_y end as metrica
        from cars_step6
    ) aux
    group by powertrain
) l on c.powertrain = l.powertrain
where (case when c.powertrain in ('Petrol_ICE_HEV', 'Diesel_ICE_HEV') then c.y_real / c.wltp else c.delta_y end)
    between (l.media - 3 * l.dp) and (l.media + 3 * l.dp);

SELECT powertrain, COUNT(*) AS cars FROM cars_clean GROUP BY powertrain ORDER BY cars DESC;


-- comparar os carros removidos com os que ficaram
select case when k.vehicle_id is null then 'removed' else 'kept' end as status,
    count(*) as cars, round(avg(a.ep_kw)) as avg_power_kw,
    round(cast(avg(a.y_real) as numeric), 2) as avg_real_consumption
from cars_step6 a
left join cars_clean k on a.vehicle_id = k.vehicle_id
group by status;


-- top 15 modelos que perderam mais carros no filtro
SELECT a.model_group, COUNT(*) AS removed
FROM cars_step6 a LEFT JOIN cars_clean k ON a.vehicle_id = k.vehicle_id
WHERE k.vehicle_id IS NULL
GROUP BY a.model_group ORDER BY removed DESC LIMIT 15;


-- tabela agregada por modelo e motor
DROP TABLE IF EXISTS cars_by_model;

CREATE TABLE cars_by_model AS
SELECT model_group, powertrain, MIN(mk_clean) AS mk, MIN(cn_clean) AS cn, COUNT(*) AS n_cars,
    percentile_cont(0.5) within group (order by y_real) as median_y_real,
    percentile_cont(0.75) within group (order by y_real) - percentile_cont(0.25) within group (order by y_real) as iqr_y_real,
    percentile_cont(0.5) within group (order by wltp) as median_wltp,
    avg(m_kg) as avg_m_kg, avg(ec_cm3) as avg_ec_cm3, avg(ep_kw) as avg_ep_kw, avg(power_to_mass) as avg_power_to_mass
FROM cars_clean GROUP BY model_group, powertrain;

select count(*) as rows from cars_by_model;


-- ver os gaps principais

-- gap geral por motor
SELECT powertrain, COUNT(*) AS cars,
    round(cast(avg(y_real) as numeric), 2) as avg_real,
    round(cast(avg(wltp) as numeric), 2) as avg_wltp,
    round(cast(100 * (avg(y_real) / avg(wltp) - 1) as numeric), 1) as gap_pct
FROM cars_clean GROUP BY powertrain ORDER BY powertrain;

-- gap por marca (só gasolina/gasóleo, mínimo 10k carros)
select mk_clean as make, count(*) as cars,
    round(cast(avg(y_real) as numeric), 2) as avg_real,
    round(cast(avg(wltp) as numeric), 2) as avg_wltp,
    round(cast(100 * (avg(y_real) / avg(wltp) - 1) as numeric), 1) as gap_pct
from cars_clean where powertrain in ('Petrol_ICE_HEV', 'Diesel_ICE_HEV')
group by mk_clean having count(*) >= 10000 order by gap_pct desc;

-- gap por país
SELECT country, COUNT(*) AS cars,
    round(cast(100 * (avg(y_real) / avg(wltp) - 1) as numeric), 1) as gap_pct
FROM cars_clean WHERE powertrain IN ('Petrol_ICE_HEV', 'Diesel_ICE_HEV')
GROUP BY country HAVING COUNT(*) >= 10000 ORDER BY gap_pct DESC;

--gap por ano de registo e motor
select powertrain, reg_year, count(*) as cars,
    round(cast(100 * (avg(y_real) / avg(wltp) - 1) as numeric), 1) as gap_pct
from cars_clean group by powertrain, reg_year order by powertrain, reg_year;


--view para os notebooks de Python
DROP VIEW IF EXISTS cars_export;

CREATE VIEW cars_export AS
select
round(cast(distance_km as numeric), 1) as total_distance_km,
round(cast(dist_cd_eng_off_km as numeric), 1) as dist_cd_eng_off_km,
round(cast(dist_cd_eng_on_km as numeric), 1) as dist_cd_eng_on_km,
round(cast(grid_energy_kwh as numeric), 1) as grid_energy_kwh,
electric_range_km, country, reg_year,
mk_clean as mk, cn_key as cn, model_group,
m_kg, ec_cm3, ep_kw,
round(cast(power_to_mass as numeric), 5) as power_to_mass,ft_clean, fm_clean, powertrain,
round(cast(wltp as numeric), 4) as fuel_consumption_wltp,wltp_imputed,
round(cast(y_real as numeric), 4) as y_real,
round(cast(delta_y as numeric), 4) as delta_y
from cars_clean;

select count(*) from cars_export;

--exportar os dois ficheiros CSV finais
COPY (SELECT * FROM cars_export) TO 'C:/Users/Public/2023_Cars_Clean_1.csv' WITH (FORMAT csv, HEADER true);
COPY (SELECT * FROM cars_by_model) TO 'C:/Users/Public/cars_by_model1.csv' WITH (FORMAT csv, HEADER true);
