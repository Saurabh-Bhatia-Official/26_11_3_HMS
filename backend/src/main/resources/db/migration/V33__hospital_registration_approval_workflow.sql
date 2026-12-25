-- Add deferred starter role accounts (BCrypt hashes only) and mandatory rejection reason
-- to hospital_registrations for Platform Super Admin controlled approval workflow.
ALTER TABLE hospital_registrations
    ADD COLUMN IF NOT EXISTS pending_role_accounts_json VARCHAR(4000);

ALTER TABLE hospital_registrations
    ADD COLUMN IF NOT EXISTS rejection_reason VARCHAR(500);
