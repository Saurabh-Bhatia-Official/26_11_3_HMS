-- V1-V17 do not create Pharmacy tables. This additive change assumes the
-- existing deployment already has the Hibernate-managed public.dispensings table.
-- Verify that precondition before scheduling this migration.
ALTER TABLE public.dispensings
    ADD COLUMN idempotency_key UUID;

ALTER TABLE public.dispensings
    ADD COLUMN request_hash VARCHAR(64);

ALTER TABLE public.dispensings
    ADD CONSTRAINT ck_dispensing_idempotency_pair
    CHECK ((idempotency_key IS NULL AND request_hash IS NULL)
        OR (idempotency_key IS NOT NULL AND request_hash IS NOT NULL));

CREATE UNIQUE INDEX uk_dispensing_hospital_idempotency
    ON public.dispensings (hospital_id, idempotency_key);
