package com.caresync.backend.ipd.repository;

import com.caresync.backend.ipd.entity.IpdAdmission;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface IpdAdmissionRepository extends JpaRepository<IpdAdmission, Long> {
    @Query("select count(a) from IpdAdmission a, Patient p, Bed b, OpdVisit v " +
            "where a.hospitalUuid = :hospitalUuid and a.status = 'ADMITTED' " +
            "and p.id = a.patientId and p.hospital.id = :hospitalUuid " +
            "and p.archivedAt is null and p.isDeleted = false " +
            "and b.id = a.bedId and b.hospitalId = :hospitalId " +
            "and v.id = a.visitId and v.patientId = a.patientId and (v.hospitalUuid = :hospitalUuid " +
            "or (v.hospitalUuid is null and v.hospitalId = :hospitalId))")
    long countCurrentDashboardAdmissions(@Param("hospitalUuid") UUID hospitalUuid,
                                        @Param("hospitalId") long hospitalId);
    Optional<IpdAdmission> findByUuidAndHospitalUuid(UUID uuid, UUID hospitalUuid);
    Optional<IpdAdmission> findByIdAndHospitalUuid(Long id, UUID hospitalUuid);
    List<IpdAdmission> findAllByHospitalUuidOrderByAdmitDateDesc(UUID hospitalUuid);
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select a from IpdAdmission a where a.uuid = :uuid and a.hospitalUuid = :hospitalUuid")
    Optional<IpdAdmission> lockByUuid(@Param("uuid") UUID uuid, @Param("hospitalUuid") UUID hospitalUuid);
    boolean existsByHospitalUuidAndBedIdAndStatusAndIdNot(UUID hospitalUuid, Long bedId,
                                                           String status, Long id);
    boolean existsByUuidAndHospitalUuid(UUID uuid, UUID hospitalUuid);
}
