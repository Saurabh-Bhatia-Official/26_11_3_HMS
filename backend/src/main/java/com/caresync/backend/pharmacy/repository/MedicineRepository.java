package com.caresync.backend.pharmacy.repository;

import com.caresync.backend.pharmacy.entity.Medicine;
import java.time.LocalDate;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import jakarta.persistence.LockModeType;

import java.util.List;
import java.util.Optional;

public interface MedicineRepository extends JpaRepository<Medicine, Long> {
    interface LowStockProjection {
        Long getMedicineId();
        String getMedicineName();
        Long getStockQty();
        Integer getReorderLevel();
    }

    List<Medicine> findAllByHospitalIdAndDeletedFalseOrderByNameAsc(Long hospitalId);

    @Query("select m.id as medicineId, m.name as medicineName, " +
            "coalesce(sum(b.quantityOnHand), 0L) as stockQty, m.reorderLevel as reorderLevel " +
            "from Medicine m left join MedicineBatch b on b.medicine.id = m.id " +
            "and b.hospitalId = :hospitalId and b.medicine.hospitalId = :hospitalId " +
            "and b.deleted = false and b.medicine.deleted = false and b.expiryDate > :today " +
            "where m.hospitalId = :hospitalId and m.deleted = false " +
            "group by m.id, m.name, m.reorderLevel " +
            "having coalesce(sum(b.quantityOnHand), 0L) <= m.reorderLevel " +
            "order by m.name asc")
    List<LowStockProjection> findDashboardLowStock(@Param("hospitalId") long hospitalId,
                                                   @Param("today") LocalDate today);
    Optional<Medicine> findByIdAndHospitalIdAndDeletedFalse(Long id, Long hospitalId);
    boolean existsByHospitalIdAndNameIgnoreCaseAndFormIgnoreCaseAndStrengthIgnoreCaseAndDeletedFalse(
            Long hospitalId, String name, String form, String strength);
    boolean existsByHospitalIdAndNameIgnoreCaseAndFormIgnoreCaseAndStrengthIgnoreCaseAndDeletedFalseAndIdNot(
            Long hospitalId, String name, String form, String strength, Long id);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select m from Medicine m where m.id = :id and m.hospitalId = :hospitalId and m.deleted = false")
    Optional<Medicine> findForUpdate(@Param("id") long id, @Param("hospitalId") long hospitalId);

    @Query("select m from Medicine m where m.hospitalId = :hospitalId and m.deleted = false " +
            "and (:query is null or lower(m.name) like concat('%', lower(:query), '%') " +
            "or lower(m.genericName) like concat('%', lower(:query), '%')) " +
            "and (:category is null or lower(m.category) = lower(:category))")
    Page<Medicine> searchHospitalMedicines(@Param("hospitalId") long hospitalId,
                                           @Param("query") String query,
                                           @Param("category") String category,
                                           Pageable pageable);
}
