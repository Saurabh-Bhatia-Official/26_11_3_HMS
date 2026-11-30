package com.caresync.backend.opd.repository;

import com.caresync.backend.opd.entity.OpdConsultation;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface OpdConsultationRepository extends JpaRepository<OpdConsultation, Long> {
    Optional<OpdConsultation> findByVisitIdAndHospitalUuid(Long visitId, UUID hospitalUuid);
}
