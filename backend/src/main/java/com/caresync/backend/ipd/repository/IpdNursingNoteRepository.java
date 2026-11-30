package com.caresync.backend.ipd.repository;

import com.caresync.backend.ipd.entity.IpdNursingNote;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;
import java.util.UUID;
import java.util.Optional;

public interface IpdNursingNoteRepository extends JpaRepository<IpdNursingNote, Long> {
    List<IpdNursingNote> findAllByHospitalUuidAndAdmissionIdOrderByCreatedAtDesc(UUID hospitalUuid, Long admissionId);
    Optional<IpdNursingNote> findByUuidAndHospitalUuid(UUID uuid, UUID hospitalUuid);
    boolean existsByHospitalUuidAndAdmissionId(UUID hospitalUuid, Long admissionId);
}
