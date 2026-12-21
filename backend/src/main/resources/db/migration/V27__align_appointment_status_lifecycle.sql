-- Align persisted appointment states with the six-state CareSync lifecycle.
-- IN_PROGRESS was the legacy name for In Consultation; NO_SHOW is retired
-- and folded into the supported terminal state CANCELLED.
ALTER TABLE appointments DROP CONSTRAINT IF EXISTS ck_appointment_status;
UPDATE appointments SET status = 'IN_CONSULTATION' WHERE status = 'IN_PROGRESS';
UPDATE appointments SET status = 'CANCELLED' WHERE status = 'NO_SHOW';
ALTER TABLE appointments ADD CONSTRAINT ck_appointment_status CHECK
    (status IN ('SCHEDULED', 'CONFIRMED', 'CHECKED_IN', 'IN_CONSULTATION', 'COMPLETED', 'CANCELLED'));
