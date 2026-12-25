-- Platform Super Admin module foundation (additive, backward-compatible).

CREATE TABLE IF NOT EXISTS developer_access_credentials (
    id SMALLINT PRIMARY KEY DEFAULT 1,
    username VARCHAR(64) NOT NULL,
    pin_hash VARCHAR(100) NOT NULL,
    provisioned_at TIMESTAMP WITH TIME ZONE NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0,
    locked_until TIMESTAMP WITH TIME ZONE,
    CONSTRAINT ck_developer_access_singleton CHECK (id = 1)
);

CREATE TABLE IF NOT EXISTS platform_settings (
    id SMALLINT PRIMARY KEY DEFAULT 1,
    platform_name VARCHAR(160) NOT NULL DEFAULT 'CareSync HMS',
    platform_logo_url VARCHAR(500),
    support_email VARCHAR(255),
    support_phone VARCHAR(64),
    global_announcement VARCHAR(1000),
    maintenance_mode BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_by_account_id BIGINT,
    CONSTRAINT ck_platform_settings_singleton CHECK (id = 1)
);

INSERT INTO platform_settings (id, platform_name, maintenance_mode, updated_at)
VALUES (1, 'CareSync HMS', FALSE, CURRENT_TIMESTAMP)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS platform_audit_logs (
    id UUID PRIMARY KEY,
    actor_account_id BIGINT,
    actor_username VARCHAR(64),
    actor_role VARCHAR(32),
    action VARCHAR(64) NOT NULL,
    target_entity VARCHAR(64) NOT NULL,
    target_id VARCHAR(128),
    previous_value TEXT,
    new_value TEXT,
    reason VARCHAR(500),
    result VARCHAR(16) NOT NULL,
    occurred_at TIMESTAMP WITH TIME ZONE NOT NULL
);

CREATE INDEX IF NOT EXISTS ix_platform_audit_occurred_at ON platform_audit_logs(occurred_at DESC);
CREATE INDEX IF NOT EXISTS ix_platform_audit_action ON platform_audit_logs(action);
CREATE INDEX IF NOT EXISTS ix_platform_audit_actor_username ON platform_audit_logs(actor_username);
CREATE INDEX IF NOT EXISTS ix_platform_audit_target_entity ON platform_audit_logs(target_entity);

ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS city VARCHAR(100);
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS district VARCHAR(100);
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS state VARCHAR(100);
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS pincode VARCHAR(32);
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS status_reason VARCHAR(500);
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS status_updated_at TIMESTAMP WITH TIME ZONE;
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS updated_at TIMESTAMP WITH TIME ZONE;
