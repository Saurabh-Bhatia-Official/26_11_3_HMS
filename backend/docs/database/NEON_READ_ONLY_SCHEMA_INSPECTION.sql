-- CareSync Neon schema and migration inspection (READ ONLY)
-- Run in Neon SQL Editor against CareSync / production / neondb / public.
-- No DDL, DML, temp objects, or extensions are created.

-- 1. Server and selected namespace identity.
SELECT current_database() AS database_name,
       current_schema() AS current_schema,
       current_user AS inspection_role,
       current_setting('server_version') AS postgres_version,
       current_setting('search_path') AS search_path;

-- 2. All non-system schemas and relations (tables, partitions, views, sequences).
SELECT n.nspname AS schema_name, c.relname AS object_name,
       CASE c.relkind WHEN 'r' THEN 'table' WHEN 'p' THEN 'partitioned table'
         WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized view'
         WHEN 'S' THEN 'sequence' WHEN 'f' THEN 'foreign table' ELSE c.relkind::text END AS object_type
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY n.nspname,c.relkind,c.relname;

-- 3. Columns, types, nullability, defaults and identity/generated metadata.
SELECT table_schema, table_name, ordinal_position, column_name,
       data_type, udt_name, character_maximum_length, numeric_precision,
       numeric_scale, is_nullable, column_default, is_identity, identity_generation,
       is_generated, generation_expression
FROM information_schema.columns
WHERE table_schema NOT IN ('pg_catalog','information_schema')
ORDER BY table_schema,table_name,ordinal_position;

-- 4. Constraints with definitions, including PK/FK/unique/check/exclusion.
SELECT n.nspname AS schema_name, t.relname AS table_name, con.conname,
       CASE con.contype WHEN 'p' THEN 'PRIMARY KEY' WHEN 'f' THEN 'FOREIGN KEY'
         WHEN 'u' THEN 'UNIQUE' WHEN 'c' THEN 'CHECK' WHEN 'x' THEN 'EXCLUSION' END AS constraint_type,
       con.convalidated AS validated, pg_get_constraintdef(con.oid,true) AS definition
FROM pg_constraint con JOIN pg_class t ON t.oid=con.conrelid
JOIN pg_namespace n ON n.oid=t.relnamespace
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY n.nspname,t.relname,con.conname;


-- 5. Index definitions and validity.
SELECT
    ns.nspname AS schema_name,
    t.relname AS table_name,
    i.relname AS index_name,
    pg_get_indexdef(i.oid) AS index_definition,
    idx.indisvalid,
    idx.indisready
FROM pg_index idx
JOIN pg_class t ON t.oid = idx.indrelid
JOIN pg_class i ON i.oid = idx.indexrelid
JOIN pg_namespace ns ON ns.oid = t.relnamespace
WHERE ns.nspname NOT IN ('pg_catalog', 'information_schema')
ORDER BY ns.nspname, t.relname, i.relname;


-- 6. Sequences, ownership/dependency, parameters and current value (read only).
SELECT sn.nspname AS sequence_schema, s.relname AS sequence_name,
       format_type(ps.seqtypid,NULL) AS data_type, ps.seqstart, ps.seqincrement,
       ps.seqmin, ps.seqmax, ps.seqcache, ps.seqcycle,
       tn.nspname AS owning_table_schema, t.relname AS owning_table,
       a.attname AS owning_column, dep.deptype AS ownership_type
FROM pg_class s JOIN pg_namespace sn ON sn.oid=s.relnamespace
JOIN pg_sequence ps ON ps.seqrelid=s.oid
LEFT JOIN pg_depend dep ON dep.objid=s.oid AND dep.classid='pg_class'::regclass
 AND dep.refclassid='pg_class'::regclass AND dep.refobjsubid>0
LEFT JOIN pg_class t ON t.oid=dep.refobjid
LEFT JOIN pg_namespace tn ON tn.oid=t.relnamespace
LEFT JOIN pg_attribute a ON a.attrelid=t.oid AND a.attnum=dep.refobjsubid
WHERE s.relkind='S' AND sn.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY sn.nspname,s.relname;

-- 7. Triggers and user-defined functions.
SELECT n.nspname AS schema_name, c.relname AS table_name, t.tgname,
       pg_get_triggerdef(t.oid,true) AS trigger_definition
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE NOT t.tgisinternal AND n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY n.nspname,c.relname,t.tgname;
SELECT n.nspname AS schema_name, p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       pg_get_function_result(p.oid) AS result_type, l.lanname AS language,
       p.prosecdef AS security_definer
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
JOIN pg_language l ON l.oid=p.prolang
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY n.nspname,p.proname;

-- 8. Views and definitions.
SELECT schemaname, viewname, definition FROM pg_views
WHERE schemaname NOT IN ('pg_catalog','information_schema')
ORDER BY schemaname,viewname;

-- 9. Flyway history tables in every schema, if present.
SELECT n.nspname AS schema_name, c.relname AS history_table
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE c.relkind IN ('r','p') AND c.relname='flyway_schema_history'
ORDER BY n.nspname;
-- For each returned schema, query that schema's history table separately:
-- SELECT installed_rank, version, description, type, script, checksum,
--        installed_by, installed_on, execution_time, success
-- FROM <schema>.flyway_schema_history ORDER BY installed_rank;

-- 10. Presence and exact definitions of V18/V19 prerequisites and key CareSync tables.
SELECT x.table_name, to_regclass('public.'||quote_ident(x.table_name)) AS public_object
FROM (VALUES ('dispensings'),('dispensing_items'),('medicines'),('medicine_batches'),
 ('pharmacy_suppliers'),('stock_adjustments'),('invoices'),('invoice_items'),
 ('invoice_payments'),('hospital_memberships'),('ipd_admissions'),('patients'),
 ('appointments'),('opd_visits'),('visits'),('staff'),('wards'),('rooms'),('beds')) x(table_name)
ORDER BY x.table_name;

-- 11. Membership role check definitions.
SELECT con.conname, pg_get_constraintdef(con.oid,true) AS definition, con.convalidated
FROM pg_constraint con JOIN pg_class t ON t.oid=con.conrelid
JOIN pg_namespace n ON n.oid=t.relnamespace
WHERE n.nspname='public' AND t.relname='hospital_memberships' AND con.contype='c'
ORDER BY con.conname;

-- 12. Exact row counts for selected business tables, generated only for relations
-- that exist. query_to_xml evaluates SELECT count(*) and does not write database state.

-- 12. Exact row counts for selected business tables.
WITH wanted(schema_name, table_name) AS (
    VALUES
    ('public','hospitals'),
    ('public','hospital_registrations'),
    ('public','auth_accounts'),
    ('public','hospital_memberships'),
    ('public','patients'),
    ('public','appointments'),
    ('public','opd_visits'),
    ('public','visits'),
    ('public','ipd_admissions'),
    ('public','wards'),
    ('public','rooms'),
    ('public','beds'),
    ('public','staff'),
    ('public','doctor_profiles'),
    ('public','dispensings'),
    ('public','dispensing_items'),
    ('public','medicines'),
    ('public','medicine_batches'),
    ('public','invoices'),
    ('public','invoice_items'),
    ('public','invoice_payments'),
    ('public','appointment_events'),
    ('public','doctor_schedules'),
    ('public','doctor_schedule_exceptions'),
    ('public','departments'),
    ('public','membership_audit_events'),
    ('public','security_audit_events'),
    ('public','auth_refresh_tokens'),
    ('public','hospital_id_allocations'),
    ('public','ipd_bed_transfers'),
    ('public','ipd_nursing_notes'),
    ('public','ipd_treatment_records'),
    ('public','ipd_discharges'),
    ('public','lab_tests'),
    ('public','lab_test_parameters'),
    ('public','lab_orders'),
    ('public','lab_results'),
    ('public','prescriptions'),
    ('public','admissions'),
    ('public','billable_services'),
    ('public','pharmacy_suppliers'),
    ('public','stock_adjustments'),
    ('public','staff_departments')
)
SELECT
    w.schema_name,
    w.table_name,
    CASE
        WHEN to_regclass(
            format('%I.%I', w.schema_name, w.table_name)
        ) IS NULL THEN NULL
        ELSE (
            xpath(
                '/table/row/c/text()',
                query_to_xml(
                    format(
                        'SELECT count(*) AS c FROM %I.%I',
                        w.schema_name,
                        w.table_name
                    ),
                    false,
                    true,
                    ''
                )
            )
        )[1]::text::bigint
    END AS exact_row_count
FROM wanted w
ORDER BY w.table_name;

-- 13. Out-of-order/failure indicators are available only by reading the history rows.
-- Preserve all output exactly; do not click any UI action that applies or repairs migrations.
