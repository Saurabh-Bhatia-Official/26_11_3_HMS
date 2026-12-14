package com.caresync.backend.hospital.repository;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import jakarta.persistence.LockModeType;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface HospitalRepository extends JpaRepository<Hospital, UUID> {
    List<Hospital> findAllByStatusOrderByNameAsc(HospitalStatus status);
    Page<Hospital> findAllByStatusOrderByNameAscIdAsc(HospitalStatus status, Pageable pageable);
    Page<Hospital> findAllByOrderByNameAscIdAsc(Pageable pageable);
    Optional<Hospital> findByHospitalIdAndStatus(Long hospitalId, HospitalStatus status);
    boolean existsByHospitalId(Long hospitalId);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select h from Hospital h where h.id = :hospitalUuid")
    Optional<Hospital> findByIdForUpdate(@Param("hospitalUuid") UUID hospitalUuid);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select h from Hospital h where h.hospitalId = :hospitalId")
    Optional<Hospital> findByHospitalIdForUpdate(@Param("hospitalId") long hospitalId);
}
