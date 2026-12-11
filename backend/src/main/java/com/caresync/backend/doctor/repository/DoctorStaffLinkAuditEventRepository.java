package com.caresync.backend.doctor.repository;

import com.caresync.backend.doctor.entity.DoctorStaffLinkAuditEvent;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.UUID;

public interface DoctorStaffLinkAuditEventRepository
        extends JpaRepository<DoctorStaffLinkAuditEvent, Long> {
    long countByHospitalUuidAndDoctorUuid(UUID hospitalUuid, UUID doctorUuid);
}
