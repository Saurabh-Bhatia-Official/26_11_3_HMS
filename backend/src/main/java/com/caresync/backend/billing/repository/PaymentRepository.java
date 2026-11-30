package com.caresync.backend.billing.repository;

import com.caresync.backend.billing.entity.Payment;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface PaymentRepository extends JpaRepository<Payment, Long> {
    Optional<Payment> findByInvoice_IdAndIdempotencyKey(Long invoiceId, UUID idempotencyKey);

    Optional<Payment> findByIdAndInvoice_HospitalIdAndInvoice_DeletedFalse(Long id, Long hospitalId);

    List<Payment> findAllByInvoice_IdAndInvoice_HospitalIdAndInvoice_DeletedFalseOrderByPaidAtDesc(
            Long invoiceId, Long hospitalId);
}
