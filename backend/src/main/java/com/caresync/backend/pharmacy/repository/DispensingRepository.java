package com.caresync.backend.pharmacy.repository;

import com.caresync.backend.pharmacy.entity.Dispensing;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface DispensingRepository extends JpaRepository<Dispensing, Long> {
    List<Dispensing> findAllByHospitalIdAndDeletedFalseOrderByCreatedAtDesc(Long hospitalId);
    Optional<Dispensing> findByHospitalIdAndIdempotencyKeyAndDeletedFalse(Long hospitalId, UUID idempotencyKey);
}
