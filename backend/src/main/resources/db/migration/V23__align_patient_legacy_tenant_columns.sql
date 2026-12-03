-- Add legacy tenant/UUID columns required by the current Patient entity and
-- HospitalScopedEntity-based repository paths. Backfill only through the
-- persisted patient hospital UUID -> hospitals.hospital_uuid relationship.
ALTER TABLE public.patients
    ADD COLUMN hospital_id BIGINT,
    ADD COLUMN uuid VARCHAR(36),
    ADD COLUMN is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

UPDATE public.patients p
SET hospital_id = h.hospital_id,
    uuid = p.patient_uuid::text
FROM public.hospitals h
WHERE p.hospital_uuid = h.hospital_uuid;

ALTER TABLE public.patients
    ALTER COLUMN hospital_id SET NOT NULL,
    ALTER COLUMN uuid SET NOT NULL;

ALTER TABLE public.patients
    ADD CONSTRAINT fk_patient_legacy_hospital_id
        FOREIGN KEY (hospital_id) REFERENCES public.hospitals(hospital_id),
    ADD CONSTRAINT uk_patient_legacy_uuid UNIQUE (uuid),
    ADD CONSTRAINT uk_patient_hospital_id_uhid UNIQUE (hospital_id, uhid);

CREATE INDEX ix_patient_hospital_id_status_created
    ON public.patients(hospital_id, status, created_at DESC);
