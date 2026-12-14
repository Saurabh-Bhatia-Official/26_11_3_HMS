-- PatientRecord is an existing read-only legacy JPA mapping of the patients
-- table. Expose the established patient_id as its expected id column without
-- creating a second independent identifier or changing patient_id values.
ALTER TABLE public.patients
    ADD COLUMN id BIGINT GENERATED ALWAYS AS (patient_id) STORED;

ALTER TABLE public.patients
    ADD CONSTRAINT uk_patients_legacy_record_id UNIQUE (id);
