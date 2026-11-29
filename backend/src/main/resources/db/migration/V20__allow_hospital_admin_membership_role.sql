-- Widen the existing membership role constraint to include the role already
-- supported by MembershipRole and the membership authorization services.
-- This preserves all existing rows and does not backfill or alter memberships.
ALTER TABLE hospital_memberships
    DROP CONSTRAINT ck_membership_role;

ALTER TABLE hospital_memberships
    ADD CONSTRAINT ck_membership_role CHECK (membership_role IN (
        'HOSPITAL_SUPER_ADMIN', 'HOSPITAL_ADMIN', 'ADMIN', 'DOCTOR', 'NURSE',
        'RECEPTIONIST', 'PHARMACIST', 'LAB_TECHNICIAN', 'ACCOUNTS', 'STAFF'
    ));
