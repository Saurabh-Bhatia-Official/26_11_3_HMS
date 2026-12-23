CREATE TABLE hospital_organizations (
    organization_id UUID NOT NULL,
    organization_name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL,
    CONSTRAINT pk_hospital_organizations PRIMARY KEY (organization_id)
);

CREATE INDEX ix_hospital_organization_name ON hospital_organizations(organization_name);

ALTER TABLE hospitals
    ADD COLUMN organization_id UUID;

-- Preserve every existing hospital as its own organization without merging records.
INSERT INTO hospital_organizations (organization_id, organization_name, created_at, updated_at)
SELECT hospital_uuid, name, created_at, created_at
FROM hospitals;

UPDATE hospitals
SET organization_id = hospital_uuid
WHERE organization_id IS NULL;

UPDATE hospitals
SET code = UPPER(TRIM(code))
WHERE code <> UPPER(TRIM(code));

ALTER TABLE hospitals
    ALTER COLUMN organization_id SET NOT NULL;

ALTER TABLE hospitals
    ADD CONSTRAINT fk_hospital_organization
        FOREIGN KEY (organization_id) REFERENCES hospital_organizations(organization_id);

ALTER TABLE hospitals
    ADD CONSTRAINT uk_hospital_organization_code
        UNIQUE (organization_id, code);

CREATE INDEX ix_hospital_organization_id ON hospitals(organization_id);
