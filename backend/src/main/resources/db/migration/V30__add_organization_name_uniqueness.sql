-- BUG-007 follow-up: Enforce case- and whitespace-insensitive uniqueness on organization_name
-- without deleting, merging, or modifying any existing records.
CREATE INDEX IF NOT EXISTS ix_hospital_organization_name_norm
    ON hospital_organizations (UPPER(TRIM(organization_name)));

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM hospital_organizations
        GROUP BY UPPER(TRIM(organization_name))
        HAVING COUNT(*) > 1
    ) THEN
        IF NOT EXISTS (
            SELECT 1
            FROM pg_indexes
            WHERE schemaname = current_schema()
              AND indexname = 'uk_hospital_organization_name_norm'
        ) THEN
            CREATE UNIQUE INDEX uk_hospital_organization_name_norm
                ON hospital_organizations (UPPER(TRIM(organization_name)));
        END IF;
    ELSE
        RAISE NOTICE 'Skipped uk_hospital_organization_name_norm because duplicate organization_name rows already exist. Resolve duplicates before enabling the hard unique index.';
    END IF;
END $$;
