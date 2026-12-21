-- Cancellation metadata and a tenant-safe doctor-membership assignment.
--
-- V15 stores ipd_admissions.doctor_id as a FK to staff.id. No persisted
-- relationship connects that legacy staff row to hospital_memberships or
-- doctor_profiles. Names, emails and coincident numeric identifiers are not
-- proof of assignment, so this migration intentionally backfills no rows.
-- Legacy admissions remain unassigned and cannot be cancelled by a doctor.

ALTER TABLE public.ipd_admissions
    ADD COLUMN assigned_doctor_membership_id UUID NULL,
    ADD COLUMN cancelled_at TIMESTAMPTZ NULL,
    ADD COLUMN cancelled_by BIGINT NULL,
    ADD COLUMN cancellation_reason TEXT NULL;

ALTER TABLE public.ipd_admissions
    ADD CONSTRAINT fk_ipd_admission_assigned_doctor_membership_hospital
        FOREIGN KEY (assigned_doctor_membership_id, hospital_uuid)
        REFERENCES public.hospital_memberships (membership_id, hospital_uuid),
    ADD CONSTRAINT fk_ipd_admission_cancelled_by
        FOREIGN KEY (cancelled_by)
        REFERENCES public.auth_accounts (id),
    ADD CONSTRAINT ck_ipd_cancellation_metadata_all_or_none
        CHECK (
            (cancelled_at IS NULL AND cancelled_by IS NULL AND cancellation_reason IS NULL)
            OR
            (cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL
                AND cancellation_reason IS NOT NULL
                AND length(btrim(cancellation_reason)) > 0)
        );

CREATE INDEX ix_ipd_admission_assigned_doctor
    ON public.ipd_admissions (hospital_uuid, assigned_doctor_membership_id)
    WHERE assigned_doctor_membership_id IS NOT NULL;

-- Operational count query after applying V16. Matched is intentionally zero;
-- unmatched is all legacy rows. No ambiguous candidates can be established
-- from the current persisted identifiers because no staff/membership link exists.
-- SELECT count(*) AS total_admissions,
--        0::BIGINT AS matched_legacy_assignments,
--        count(*) AS unmatched_legacy_assignments,
--        0::BIGINT AS ambiguous_legacy_assignments
-- FROM public.ipd_admissions
-- WHERE assigned_doctor_membership_id IS NULL;
