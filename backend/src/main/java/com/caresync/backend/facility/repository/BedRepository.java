package com.caresync.backend.facility.repository;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;

import com.caresync.backend.facility.entity.Bed;
import com.caresync.backend.facility.entity.BedStatus;

import jakarta.persistence.LockModeType;

@Repository
public interface BedRepository extends JpaRepository<Bed, Long> {

    @Query("select b.status, count(b) from Bed b join b.room r join r.ward w " +
            "where b.hospitalId = :hospitalId and r.hospitalId = :hospitalId and w.hospitalId = :hospitalId " +
            "group by b.status")
    List<Object[]> countDashboardBedsByStatus(@Param("hospitalId") Long hospitalId);

    @Query("""
        SELECT b
        FROM Bed b
        JOIN b.room r
        JOIN r.ward w
        WHERE b.hospitalId = :hospitalId
          AND (:roomId IS NULL OR r.id = :roomId)
          AND (:wardId IS NULL OR w.id = :wardId)
          AND (:status IS NULL OR b.status = :status)
        ORDER BY b.id DESC
    """)
    List<Bed> findBeds(
            @Param("hospitalId") Long hospitalId,
            @Param("roomId") Long roomId,
            @Param("wardId") Long wardId,
            @Param("status") BedStatus status
    );

    Optional<Bed> findByIdAndHospitalId(Long id, Long hospitalId);

    Optional<Bed> findByUuidAndHospitalId(UUID uuid, Long hospitalId);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select b from Bed b where b.uuid = :uuid and b.hospitalId = :hospitalId")
    Optional<Bed> lockByUuidAndHospitalId(@Param("uuid") UUID uuid, @Param("hospitalId") Long hospitalId);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select b from Bed b where b.id = :id and b.hospitalId = :hospitalId")
    Optional<Bed> lockByIdAndHospitalId(@Param("id") Long id, @Param("hospitalId") Long hospitalId);

    boolean existsByRoom_IdAndBedNo(Long roomId, String bedNo);

    boolean existsByRoom_IdAndBedNoAndIdNot(
            Long roomId,
            String bedNo,
            Long bedId
    );
}
