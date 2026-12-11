package com.caresync.backend.ipd.repository;

import com.caresync.backend.ipd.entity.IpdBedTransfer;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;
import java.util.UUID;
import java.util.Optional;

public interface IpdBedTransferRepository extends JpaRepository<IpdBedTransfer, Long> {
    List<IpdBedTransfer> findAllByHospitalUuidAndAdmissionIdOrderByTransferredAtDesc(UUID hospitalUuid, Long admissionId);
    Optional<IpdBedTransfer> findByUuidAndHospitalUuid(UUID uuid, UUID hospitalUuid);
    boolean existsByHospitalUuidAndAdmissionId(UUID hospitalUuid, Long admissionId);
}
