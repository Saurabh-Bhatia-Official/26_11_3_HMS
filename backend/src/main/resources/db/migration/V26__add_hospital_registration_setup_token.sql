ALTER TABLE hospital_registrations
    ADD COLUMN IF NOT EXISTS setup_token_hash VARCHAR(64);
