package com.caresync.backend.ipd.repository;

import com.caresync.backend.ipd.entity.IpdTreatmentRecord;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;
import java.util.UUID;
import java.util.Optional;

public interface IpdTreatmentRecordRepository extends JpaRepository<IpdTreatmentRecord, Long> {
    List<IpdTreatmentRecord> findAllByHospitalUuidAndAdmissionIdOrderByCreatedAtDesc(UUID hospitalUuid, Long admissionId);
    Optional<IpdTreatmentRecord> findByUuidAndHospitalUuid(UUID uuid, UUID hospitalUuid);
    boolean existsByHospitalUuidAndAdmissionId(UUID hospitalUuid, Long admissionId);
}
