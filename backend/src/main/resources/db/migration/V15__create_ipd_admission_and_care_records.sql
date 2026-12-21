-- IPD admissions and care records. PostgreSQL only.
-- The legacy numeric hospital_id remains intact. UUID backfill is an exact join
-- to hospitals.hospital_id and deliberately aborts when any row is ambiguous,
-- orphaned, or has an inconsistent parent relationship.

DO $$
DECLARE
    bad_wards BIGINT;
    bad_rooms BIGINT;
    bad_beds BIGINT;
    bad_visits BIGINT;
    bad_room_ward BIGINT;
    bad_bed_room BIGINT;
    bad_visit_patient BIGINT;
    bad_visit_doctor BIGINT;
    bad_departments BIGINT;
    bad_staff BIGINT;
    bad_staff_department BIGINT;
BEGIN
    IF to_regclass('public.hospitals') IS NULL OR to_regclass('public.wards') IS NULL
       OR to_regclass('public.rooms') IS NULL OR to_regclass('public.beds') IS NULL
       OR to_regclass('public.visits') IS NULL OR to_regclass('public.patients') IS NULL
       OR to_regclass('public.staff') IS NULL OR to_regclass('public.staff_departments') IS NULL THEN
        RAISE EXCEPTION 'V15 preflight failed: required hospital, facility, visit, or patient table is missing';
    END IF;

    SELECT count(*) INTO bad_wards FROM public.wards w
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = w.hospital_id) <> 1;
    SELECT count(*) INTO bad_rooms FROM public.rooms r
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = r.hospital_id) <> 1;
    SELECT count(*) INTO bad_beds FROM public.beds b
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = b.hospital_id) <> 1;
    SELECT count(*) INTO bad_visits FROM public.visits v
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = v.hospital_id) <> 1;
    SELECT count(*) INTO bad_room_ward FROM public.rooms r
      LEFT JOIN public.wards w ON w.id = r.ward_id
      WHERE w.id IS NULL OR r.hospital_id IS DISTINCT FROM w.hospital_id;
    SELECT count(*) INTO bad_bed_room FROM public.beds b
      LEFT JOIN public.rooms r ON r.id = b.room_id
      WHERE r.id IS NULL OR b.hospital_id IS DISTINCT FROM r.hospital_id;
    SELECT count(*) INTO bad_visit_patient FROM public.visits v
      LEFT JOIN public.patients p ON p.patient_id = v.patient_id
      LEFT JOIN public.hospitals h ON h.hospital_id = v.hospital_id
      WHERE p.patient_id IS NULL OR h.hospital_uuid IS NULL
         OR p.hospital_uuid IS DISTINCT FROM h.hospital_uuid;
    SELECT count(*) INTO bad_visit_doctor FROM public.visits v
      LEFT JOIN public.staff s ON s.id = v.doctor_id
      WHERE v.doctor_id IS NOT NULL
        AND (s.id IS NULL OR s.hospital_id IS DISTINCT FROM v.hospital_id);
    SELECT count(*) INTO bad_departments FROM public.staff_departments d
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = d.hospital_id) <> 1;
    SELECT count(*) INTO bad_staff FROM public.staff s
      WHERE (SELECT count(*) FROM public.hospitals h WHERE h.hospital_id = s.hospital_id) <> 1;
    SELECT count(*) INTO bad_staff_department FROM public.staff s
      LEFT JOIN public.staff_departments d ON d.id = s.department_id
      WHERE s.department_id IS NOT NULL AND (d.id IS NULL OR s.hospital_id IS DISTINCT FROM d.hospital_id);

    IF bad_wards + bad_rooms + bad_beds + bad_visits + bad_room_ward
       + bad_bed_room + bad_visit_patient + bad_visit_doctor + bad_departments + bad_staff + bad_staff_department > 0 THEN
        RAISE EXCEPTION 'V15 preflight rejected data: unmapped wards %, rooms %, beds %, visits %, staff departments %, staff %; cross-hospital room/ward %, bed/room %, visit/patient %, visit/doctor %, staff/department %',
            bad_wards, bad_rooms, bad_beds, bad_visits, bad_departments, bad_staff,
            bad_room_ward, bad_bed_room, bad_visit_patient, bad_visit_doctor, bad_staff_department;
    END IF;
END $$;

-- Add hospital UUID identity to existing legacy facility and visit rows without
-- removing or changing their numeric identifiers.
ALTER TABLE public.wards ADD COLUMN hospital_uuid UUID;
ALTER TABLE public.rooms ADD COLUMN hospital_uuid UUID;
ALTER TABLE public.beds ADD COLUMN hospital_uuid UUID;
ALTER TABLE public.visits ADD COLUMN hospital_uuid UUID;
ALTER TABLE public.staff_departments ADD COLUMN hospital_uuid UUID;
ALTER TABLE public.staff ADD COLUMN hospital_uuid UUID;

UPDATE public.wards w SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = w.hospital_id;
UPDATE public.rooms r SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = r.hospital_id;
UPDATE public.beds b SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = b.hospital_id;
UPDATE public.visits v SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = v.hospital_id;
UPDATE public.staff_departments d SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = d.hospital_id;
UPDATE public.staff s SET hospital_uuid = h.hospital_uuid
  FROM public.hospitals h WHERE h.hospital_id = s.hospital_id;

ALTER TABLE public.wards ALTER COLUMN hospital_uuid SET NOT NULL;
ALTER TABLE public.rooms ALTER COLUMN hospital_uuid SET NOT NULL;
ALTER TABLE public.beds ALTER COLUMN hospital_uuid SET NOT NULL;
ALTER TABLE public.visits ALTER COLUMN hospital_uuid SET NOT NULL;
ALTER TABLE public.staff_departments ALTER COLUMN hospital_uuid SET NOT NULL;
ALTER TABLE public.staff ALTER COLUMN hospital_uuid SET NOT NULL;

ALTER TABLE public.wards ADD CONSTRAINT fk_ward_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);
ALTER TABLE public.rooms ADD CONSTRAINT fk_room_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);
ALTER TABLE public.beds ADD CONSTRAINT fk_bed_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);
ALTER TABLE public.visits ADD CONSTRAINT fk_visit_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);
ALTER TABLE public.staff_departments ADD CONSTRAINT fk_staff_department_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);
ALTER TABLE public.staff ADD CONSTRAINT fk_staff_hospital_uuid
  FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid);

ALTER TABLE public.wards ADD CONSTRAINT uk_ward_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.rooms ADD CONSTRAINT uk_room_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.beds ADD CONSTRAINT uk_bed_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.visits ADD CONSTRAINT uk_visit_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.staff_departments ADD CONSTRAINT uk_staff_department_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.staff ADD CONSTRAINT uk_staff_id_hospital_uuid UNIQUE (id, hospital_uuid);
ALTER TABLE public.patients ADD CONSTRAINT uk_patient_id_hospital_uuid_v15 UNIQUE (patient_id, hospital_uuid);

ALTER TABLE public.rooms ADD CONSTRAINT fk_room_ward_hospital_uuid
  FOREIGN KEY (ward_id, hospital_uuid) REFERENCES public.wards(id, hospital_uuid);
ALTER TABLE public.beds ADD CONSTRAINT fk_bed_room_hospital_uuid
  FOREIGN KEY (room_id, hospital_uuid) REFERENCES public.rooms(id, hospital_uuid);
ALTER TABLE public.visits ADD CONSTRAINT fk_visit_patient_hospital_uuid_v15
  FOREIGN KEY (patient_id, hospital_uuid) REFERENCES public.patients(patient_id, hospital_uuid);
ALTER TABLE public.visits ADD CONSTRAINT fk_visit_doctor_hospital_uuid_v15
  FOREIGN KEY (doctor_id, hospital_uuid) REFERENCES public.staff(id, hospital_uuid);
ALTER TABLE public.staff ADD CONSTRAINT fk_staff_department_hospital_uuid_v15
  FOREIGN KEY (department_id, hospital_uuid) REFERENCES public.staff_departments(id, hospital_uuid);

-- Existing facility JPA entities only write numeric hospital_id. These triggers
-- populate the new tenant UUID from that authenticated, server-derived value and
-- reject inconsistent parent references. They never infer a tenant from a name.
CREATE FUNCTION public.caresync_set_facility_hospital_uuid() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE resolved_uuid UUID;
BEGIN
  SELECT h.hospital_uuid INTO resolved_uuid FROM public.hospitals h
    WHERE h.hospital_id = NEW.hospital_id;
  IF resolved_uuid IS NULL THEN RAISE EXCEPTION 'Unknown hospital_id for facility row'; END IF;
  IF TG_OP = 'INSERT' OR NEW.hospital_uuid IS NULL THEN NEW.hospital_uuid := resolved_uuid; END IF;
  IF NEW.hospital_uuid IS DISTINCT FROM resolved_uuid THEN RAISE EXCEPTION 'Facility hospital identity mismatch'; END IF;
  RETURN NEW;
END $$;

CREATE FUNCTION public.caresync_set_room_hospital_uuid() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE resolved_uuid UUID; parent_uuid UUID;
BEGIN
  SELECT h.hospital_uuid INTO resolved_uuid FROM public.hospitals h WHERE h.hospital_id = NEW.hospital_id;
  SELECT w.hospital_uuid INTO parent_uuid FROM public.wards w WHERE w.id = NEW.ward_id;
  IF resolved_uuid IS NULL OR parent_uuid IS DISTINCT FROM resolved_uuid THEN
    RAISE EXCEPTION 'Room hospital and ward must belong to the same hospital';
  END IF;
  NEW.hospital_uuid := resolved_uuid;
  RETURN NEW;
END $$;

CREATE FUNCTION public.caresync_set_bed_hospital_uuid() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE resolved_uuid UUID; parent_uuid UUID;
BEGIN
  SELECT h.hospital_uuid INTO resolved_uuid FROM public.hospitals h WHERE h.hospital_id = NEW.hospital_id;
  SELECT r.hospital_uuid INTO parent_uuid FROM public.rooms r WHERE r.id = NEW.room_id;
  IF resolved_uuid IS NULL OR parent_uuid IS DISTINCT FROM resolved_uuid THEN
    RAISE EXCEPTION 'Bed hospital and room must belong to the same hospital';
  END IF;
  NEW.hospital_uuid := resolved_uuid;
  RETURN NEW;
END $$;

CREATE FUNCTION public.caresync_set_visit_hospital_uuid() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE resolved_uuid UUID; patient_uuid UUID;
BEGIN
  SELECT h.hospital_uuid INTO resolved_uuid FROM public.hospitals h WHERE h.hospital_id = NEW.hospital_id;
  SELECT p.hospital_uuid INTO patient_uuid FROM public.patients p WHERE p.patient_id = NEW.patient_id;
  IF resolved_uuid IS NULL OR patient_uuid IS DISTINCT FROM resolved_uuid THEN
    RAISE EXCEPTION 'Visit hospital and patient must belong to the same hospital';
  END IF;
  NEW.hospital_uuid := resolved_uuid;
  RETURN NEW;
END $$;

CREATE FUNCTION public.caresync_set_staff_hospital_uuid() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE resolved_uuid UUID; department_uuid UUID;
BEGIN
  SELECT h.hospital_uuid INTO resolved_uuid FROM public.hospitals h WHERE h.hospital_id = NEW.hospital_id;
  IF resolved_uuid IS NULL THEN RAISE EXCEPTION 'Unknown hospital_id for staff row'; END IF;
  IF TG_OP = 'UPDATE' AND NEW.hospital_uuid IS NOT NULL AND NEW.hospital_uuid IS DISTINCT FROM resolved_uuid THEN
    RAISE EXCEPTION 'Staff hospital identity mismatch';
  END IF;
  IF NEW.department_id IS NOT NULL THEN
    SELECT d.hospital_uuid INTO department_uuid FROM public.staff_departments d WHERE d.id = NEW.department_id;
    IF department_uuid IS DISTINCT FROM resolved_uuid THEN RAISE EXCEPTION 'Staff department belongs to another hospital'; END IF;
  END IF;
  NEW.hospital_uuid := resolved_uuid;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_ward_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, hospital_uuid
  ON public.wards FOR EACH ROW EXECUTE FUNCTION public.caresync_set_facility_hospital_uuid();
CREATE TRIGGER trg_room_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, ward_id, hospital_uuid
  ON public.rooms FOR EACH ROW EXECUTE FUNCTION public.caresync_set_room_hospital_uuid();
CREATE TRIGGER trg_bed_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, room_id, hospital_uuid
  ON public.beds FOR EACH ROW EXECUTE FUNCTION public.caresync_set_bed_hospital_uuid();
CREATE TRIGGER trg_visit_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, patient_id, hospital_uuid
  ON public.visits FOR EACH ROW EXECUTE FUNCTION public.caresync_set_visit_hospital_uuid();
CREATE TRIGGER trg_staff_department_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, hospital_uuid
  ON public.staff_departments FOR EACH ROW EXECUTE FUNCTION public.caresync_set_facility_hospital_uuid();
CREATE TRIGGER trg_staff_hospital_uuid BEFORE INSERT OR UPDATE OF hospital_id, department_id, hospital_uuid
  ON public.staff FOR EACH ROW EXECUTE FUNCTION public.caresync_set_staff_hospital_uuid();
CREATE INDEX ix_ward_hospital_uuid ON public.wards(hospital_uuid, is_active, name);
CREATE INDEX ix_room_hospital_uuid ON public.rooms(hospital_uuid, ward_id, is_active);
CREATE INDEX ix_bed_hospital_uuid_status ON public.beds(hospital_uuid, status, room_id);
CREATE INDEX ix_visit_hospital_uuid_date ON public.visits(hospital_uuid, visit_date DESC);
CREATE INDEX ix_staff_hospital_uuid_role ON public.staff(hospital_uuid, role, is_deleted);
CREATE INDEX ix_staff_department_hospital_uuid ON public.staff_departments(hospital_uuid, is_deleted);

CREATE TABLE public.ipd_admissions (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  uuid UUID NOT NULL,
  hospital_uuid UUID NOT NULL,
  admission_number VARCHAR(40) NOT NULL,
  patient_id BIGINT NOT NULL,
  visit_id BIGINT NOT NULL,
  doctor_id BIGINT,
  bed_id BIGINT NOT NULL,
  admit_date TIMESTAMPTZ NOT NULL,
  reason TEXT NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'ADMITTED',
  deposit_paise BIGINT NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uk_ipd_admission_uuid UNIQUE (uuid),
  CONSTRAINT uk_ipd_admission_number UNIQUE (hospital_uuid, admission_number),
  CONSTRAINT uk_ipd_admission_id_hospital UNIQUE (id, hospital_uuid),
  CONSTRAINT fk_ipd_admission_hospital FOREIGN KEY (hospital_uuid) REFERENCES public.hospitals(hospital_uuid),
  CONSTRAINT fk_ipd_admission_patient FOREIGN KEY (patient_id, hospital_uuid) REFERENCES public.patients(patient_id, hospital_uuid),
  CONSTRAINT fk_ipd_admission_visit FOREIGN KEY (visit_id, hospital_uuid) REFERENCES public.visits(id, hospital_uuid),
  CONSTRAINT fk_ipd_admission_bed FOREIGN KEY (bed_id, hospital_uuid) REFERENCES public.beds(id, hospital_uuid),
  CONSTRAINT fk_ipd_admission_doctor FOREIGN KEY (doctor_id, hospital_uuid) REFERENCES public.staff(id, hospital_uuid),
  CONSTRAINT ck_ipd_admission_status CHECK (status IN ('ADMITTED', 'DISCHARGED', 'CANCELLED')),
  CONSTRAINT ck_ipd_admission_deposit CHECK (deposit_paise >= 0)
);
CREATE UNIQUE INDEX ux_ipd_active_bed ON public.ipd_admissions(hospital_uuid, bed_id) WHERE status = 'ADMITTED';
CREATE UNIQUE INDEX ux_ipd_active_patient ON public.ipd_admissions(hospital_uuid, patient_id) WHERE status = 'ADMITTED';
CREATE INDEX ix_ipd_admission_hospital_date ON public.ipd_admissions(hospital_uuid, admit_date DESC);

CREATE TABLE public.ipd_bed_transfers (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  uuid UUID NOT NULL UNIQUE,
  hospital_uuid UUID NOT NULL REFERENCES public.hospitals(hospital_uuid),
  admission_id BIGINT NOT NULL,
  from_bed_id BIGINT,
  to_bed_id BIGINT NOT NULL,
  reason TEXT,
  transferred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  transferred_by BIGINT NOT NULL REFERENCES public.auth_accounts(id),
  CONSTRAINT fk_ipd_transfer_admission FOREIGN KEY (admission_id, hospital_uuid) REFERENCES public.ipd_admissions(id, hospital_uuid),
  CONSTRAINT fk_ipd_transfer_from_bed FOREIGN KEY (from_bed_id, hospital_uuid) REFERENCES public.beds(id, hospital_uuid),
  CONSTRAINT fk_ipd_transfer_to_bed FOREIGN KEY (to_bed_id, hospital_uuid) REFERENCES public.beds(id, hospital_uuid),
  CONSTRAINT ck_ipd_transfer_different_beds CHECK (from_bed_id IS NULL OR from_bed_id <> to_bed_id)
);
CREATE INDEX ix_ipd_transfer_admission ON public.ipd_bed_transfers(hospital_uuid, admission_id, transferred_at DESC);

CREATE TABLE public.ipd_nursing_notes (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  uuid UUID NOT NULL UNIQUE,
  hospital_uuid UUID NOT NULL REFERENCES public.hospitals(hospital_uuid),
  admission_id BIGINT NOT NULL,
  note TEXT NOT NULL,
  observations TEXT,
  created_by BIGINT NOT NULL REFERENCES public.auth_accounts(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_ipd_nursing_admission FOREIGN KEY (admission_id, hospital_uuid) REFERENCES public.ipd_admissions(id, hospital_uuid)
);
CREATE INDEX ix_ipd_nursing_admission ON public.ipd_nursing_notes(hospital_uuid, admission_id, created_at DESC);

CREATE TABLE public.ipd_treatment_records (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  uuid UUID NOT NULL UNIQUE,
  hospital_uuid UUID NOT NULL REFERENCES public.hospitals(hospital_uuid),
  admission_id BIGINT NOT NULL,
  record_type VARCHAR(24) NOT NULL,
  details TEXT NOT NULL,
  medication_status VARCHAR(20),
  created_by BIGINT NOT NULL REFERENCES public.auth_accounts(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_ipd_treatment_admission FOREIGN KEY (admission_id, hospital_uuid) REFERENCES public.ipd_admissions(id, hospital_uuid),
  CONSTRAINT ck_ipd_treatment_type CHECK (record_type IN ('TREATMENT', 'PROGRESS', 'MEDICATION'))
);
CREATE INDEX ix_ipd_treatment_admission ON public.ipd_treatment_records(hospital_uuid, admission_id, created_at DESC);

CREATE TABLE public.ipd_discharges (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  uuid UUID NOT NULL UNIQUE,
  hospital_uuid UUID NOT NULL REFERENCES public.hospitals(hospital_uuid),
  admission_id BIGINT NOT NULL,
  discharge_date TIMESTAMPTZ NOT NULL,
  disposition VARCHAR(80) NOT NULL,
  summary TEXT NOT NULL,
  follow_up TEXT,
  discharged_by BIGINT NOT NULL REFERENCES public.auth_accounts(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uk_ipd_discharge_admission UNIQUE (hospital_uuid, admission_id),
  CONSTRAINT fk_ipd_discharge_admission FOREIGN KEY (admission_id, hospital_uuid) REFERENCES public.ipd_admissions(id, hospital_uuid)
);


