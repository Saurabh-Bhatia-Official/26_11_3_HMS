package com.caresync.backend.ipd.repository;

import com.caresync.backend.ipd.entity.IpdDischarge;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.Optional;
import java.util.UUID;

public interface IpdDischargeRepository extends JpaRepository<IpdDischarge, Long> {
    Optional<IpdDischarge> findByHospitalUuidAndAdmissionId(UUID hospitalUuid, Long admissionId);
}
