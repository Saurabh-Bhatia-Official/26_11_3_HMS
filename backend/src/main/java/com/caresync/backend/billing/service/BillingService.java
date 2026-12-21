package com.caresync.backend.billing.service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import java.util.Objects;

import jakarta.persistence.criteria.Predicate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;

import com.caresync.backend.billing.dto.BillingDtos;
import com.caresync.backend.billing.entity.BillableService;
import com.caresync.backend.billing.entity.Invoice;
import com.caresync.backend.billing.entity.InvoiceItem;
import com.caresync.backend.billing.entity.Payment;
import com.caresync.backend.billing.repository.BillableServiceRepository;
import com.caresync.backend.billing.repository.InvoiceRepository;
import com.caresync.backend.billing.repository.PaymentRepository;
import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reference.ReferenceService;

@Service
@Transactional
public class BillingService {
    private final AccessContext access;
    private final BillableServiceRepository services;
    private final InvoiceRepository invoices;
    private final PaymentRepository payments;
    private final PatientRepository patients;
    private final ReferenceService references;

    public BillingService(AccessContext access, BillableServiceRepository services, InvoiceRepository invoices,
                          PaymentRepository payments, PatientRepository patients, ReferenceService references) {
        this.access = access;
        this.services = services;
        this.invoices = invoices;
        this.payments = payments;
        this.patients = patients;
        this.references = references;
    }

    @Transactional(readOnly = true)
    public List<BillingDtos.ServiceResponse> services() {
        requireBillingRole();
        return services.findAllByHospitalIdAndDeletedFalseOrderByNameAsc(access.hospitalId())
                .stream().map(BillingService::serviceResponse).toList();
    }

    public BillingDtos.ServiceResponse createService(BillingDtos.ServiceRequest request) {
        requireBillingRole();
        validateCatalogAmounts(request.pricePaise(), request.taxRatePct());
        BillableService service = new BillableService(access.hospitalId(), request.name().trim(),
                request.category(), request.pricePaise(), request.taxRatePct(), !Boolean.FALSE.equals(request.active()));
        return serviceResponse(services.save(service));
    }

    public BillingDtos.ServiceResponse updateService(long id, BillingDtos.ServiceRequest request) {
        requireBillingRole();
        validateCatalogAmounts(request.pricePaise(), request.taxRatePct());
        BillableService service = services.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Service"));
        service.update(request.name().trim(), request.category(), request.pricePaise(), request.taxRatePct(),
                !Boolean.FALSE.equals(request.active()));
        return serviceResponse(service);
    }

    @Transactional(readOnly = true)
    public List<BillingDtos.InvoiceResponse> invoices() {
        requireBillingRole();
        return invoices.findAllByHospitalIdAndDeletedFalseOrderByCreatedAtDesc(access.hospitalId())
                .stream().map(BillingService::invoiceResponse).toList();
    }

    @Transactional(readOnly = true)
    public BillingDtos.InvoiceResponse invoice(long id) {
        requireBillingRole();
        return invoiceResponse(findInvoice(id));
    }

    @Transactional(readOnly = true)
    public PaginationResponse<BillingDtos.InvoiceResponse> pageInvoices(
            String query, String status, String invoiceType, PaginationRequest page) {
        requireBillingRole();
        long hospitalId = access.hospitalId();
        String normalizedQuery = query == null || query.isBlank() ? null : query.trim().toLowerCase(Locale.ROOT);
        String normalizedStatus = status == null || status.isBlank() ? null : status.trim().toLowerCase(Locale.ROOT);
        String normalizedType = invoiceType == null || invoiceType.isBlank() ? null : invoiceType.trim().toLowerCase(Locale.ROOT);
        Specification<Invoice> spec = (root, criteriaQuery, cb) -> {
            List<Predicate> predicates = new ArrayList<>();
            predicates.add(cb.equal(root.get("hospitalId"), hospitalId));
            predicates.add(cb.isFalse(root.get("deleted")));
            if (normalizedQuery != null) {
                String pattern = "%" + normalizedQuery + "%";
                predicates.add(cb.or(
                        cb.like(cb.lower(root.get("invoiceNo")), pattern),
                        cb.like(cb.lower(root.get("patientName")), pattern),
                        cb.like(cb.lower(root.get("uhid")), pattern)));
            }
            if (normalizedStatus != null) {
                predicates.add(cb.equal(cb.lower(root.get("status")), normalizedStatus));
            }
            if (normalizedType != null) {
                predicates.add(cb.equal(cb.lower(root.get("invoiceType")), normalizedType));
            }
            return cb.and(predicates.toArray(Predicate[]::new));
        };
        Page<Invoice> result = invoices.findAll(spec,
                PageRequest.of(page.page(), page.size(), Sort.by(Sort.Order.desc("createdAt"),
                        Sort.Order.desc("id"))));
        return PaginationResponse.of(result.getContent().stream().map(BillingService::invoiceResponse).toList(),
                page, result.getTotalElements());
    }

    @Transactional(readOnly = true)
    public List<BillingDtos.PaymentResponse> payments(long invoiceId) {
        requireBillingRole();
        Invoice invoice = findInvoice(invoiceId);
        return payments.findAllByInvoice_IdAndInvoice_HospitalIdAndInvoice_DeletedFalseOrderByPaidAtDesc(
                        invoice.getId(), access.hospitalId()).stream()
                .map(BillingService::paymentResponse).toList();
    }

    @Transactional(readOnly = true)
    public BillingDtos.PaymentResponse payment(long paymentId) {
        requireBillingRole();
        Payment payment = payments.findByIdAndInvoice_HospitalIdAndInvoice_DeletedFalse(paymentId,
                        access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Payment"));
        return paymentResponse(payment);
    }

    public BillingDtos.InvoiceResponse createInvoice(BillingDtos.InvoiceRequest request) {
        requireBillingRole();
        long hospitalId = access.hospitalId();
        Patient patient = patients.findByIdAndHospital_HospitalIdAndArchivedAtIsNull(request.patientId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Patient"));
        Long visitId = references.resolveVisitId(request.visitId(), request.visitUuid(), patient.getId());
        Long admissionId = references.resolveAdmissionId(request.admissionId(), request.admissionUuid(),
                patient.getId());
        references.validateAdmissionVisitPair(request.admissionId(), request.admissionUuid(),
                request.visitId(), request.visitUuid());
        if (request.discountPaise() < 0) throw BusinessException.invalid("Invoice discount cannot be negative");
        if (request.items() == null || request.items().isEmpty()) {
            throw BusinessException.invalid("An invoice must contain at least one item");
        }
        long subtotal = 0;
        long tax = 0;
        long itemsTotal = 0;
        try {
            for (BillingDtos.InvoiceItemRequest item : request.items()) {
                if (item.qty() <= 0 || item.unitPricePaise() < 0 || item.discountPaise() < 0
                        || !Double.isFinite(item.taxRatePct())
                        || item.taxRatePct() < 0 || item.taxRatePct() > 100) {
                    throw BusinessException.invalid("Invoice item values are invalid");
                }
                long base = Math.multiplyExact(item.unitPricePaise(), item.qty());
                if (item.discountPaise() > base) throw BusinessException.invalid("Item discount exceeds item value");
                long discounted = base - item.discountPaise();
                long itemTax = percent(discounted, item.taxRatePct());
                subtotal = Math.addExact(subtotal, base);
                tax = Math.addExact(tax, itemTax);
                itemsTotal = Math.addExact(itemsTotal, Math.addExact(discounted, itemTax));
            }
        } catch (ArithmeticException exception) {
            throw BusinessException.invalid("Invoice amount exceeds the supported range");
        }
        if (request.discountPaise() > itemsTotal) {
            throw BusinessException.invalid("Invoice discount exceeds invoice value");
        }
        long total = itemsTotal - request.discountPaise();
        if (total < 0) throw BusinessException.invalid("Invoice total cannot be negative");
        String uuid = request.uuid() == null ? null : UUID.fromString(request.uuid()).toString();
        if (uuid != null) {
            Invoice prior = invoices.findByUuid(uuid).orElse(null);
            if (prior != null) {
                if (Objects.equals(prior.getHospitalId(), hospitalId) && !prior.isDeleted()
                        && prior.getPatientId() == patient.getId()
                        && prior.getInvoiceType().equals(request.invoiceType())
                        && prior.getTotalPaise() == total) {
                    return invoiceResponse(prior);
                }
                throw BusinessException.conflict("Invoice UUID is already associated with a different record");
            }
        }
        String invoiceNo = "INV-" + UUID.randomUUID().toString().substring(0, 12).toUpperCase();
        Invoice invoice = new Invoice(hospitalId, uuid, invoiceNo, patient.getId(), patient.getName(),
                patient.getUhid(), visitId, admissionId, request.invoiceType(), subtotal,
                request.discountPaise(), request.discountReason(), tax, total, request.notes());
        for (BillingDtos.InvoiceItemRequest item : request.items()) {
            long base = Math.multiplyExact(item.unitPricePaise(), item.qty());
            long discounted = base - item.discountPaise();
            long itemTax = percent(discounted, item.taxRatePct());
            invoice.addItem(new InvoiceItem(item.itemType(), item.itemId(), item.description().trim(), item.qty(),
                    item.unitPricePaise(), item.discountPaise(), item.taxRatePct(),
                    Math.addExact(discounted, itemTax)));
        }
        return invoiceResponse(invoices.save(invoice));
    }

    public BillingDtos.InvoiceResponse addPayment(long invoiceId, BillingDtos.PaymentRequest request) {
        requireBillingRole();
        String paymentMode = request.paymentMode();
        if (request.amountPaise() <= 0 && request.idempotencyKey() == null) {
            throw BusinessException.invalid("Payment amount must be greater than zero");
        }
        Invoice invoice = invoices.findForUpdate(invoiceId, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Invoice"));
        UUID idempotencyKey = request.idempotencyKey() == null
                ? null : UUID.fromString(request.idempotencyKey());
        if (idempotencyKey != null) {
            Payment existing = payments.findByInvoice_IdAndIdempotencyKey(invoice.getId(), idempotencyKey)
                    .orElse(null);
            if (existing != null) {
                if (!existing.getPaymentMode().equals(paymentMode)
                        || existing.getAmountPaise() != request.amountPaise()
                        || !Objects.equals(existing.getReferenceNo(), request.referenceNo())) {
                    throw BusinessException.conflict("Idempotency key was already used for a different payment request");
                }
                return invoiceResponse(invoice);
            }
        }
        if (request.amountPaise() <= 0) {
            throw BusinessException.invalid("Payment amount must be greater than zero");
        }
        if (invoice.getStatus().equals("cancelled")) throw BusinessException.conflict("Cancelled invoices cannot be paid");
        if (request.amountPaise() > invoice.getDuePaise()) {
            throw BusinessException.invalid("Payment exceeds the invoice balance");
        }
        invoice.addPayment(new Payment(paymentMode, request.amountPaise(), request.referenceNo(),
                access.userId(), idempotencyKey));
        invoices.flush();
        return invoiceResponse(invoice);
    }

    public void cancelInvoice(long invoiceId) {
        requireBillingRole();
        Invoice invoice = invoices.findForUpdate(invoiceId, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Invoice"));
        try {
            invoice.cancel();
        } catch (IllegalStateException exception) {
            throw BusinessException.conflict(exception.getMessage());
        }
    }

    private Invoice findInvoice(long id) {
        return invoices.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Invoice"));
    }

    private void requireBillingRole() {
        access.requireAnyRole(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.ACCOUNTS);
    }

    private static void validateCatalogAmounts(long pricePaise, double taxRatePct) {
        if (pricePaise < 0 || !Double.isFinite(taxRatePct) || taxRatePct < 0 || taxRatePct > 100) {
            throw BusinessException.invalid("Billable service price or tax rate is invalid");
        }
    }

    private static long percent(long amount, double percentage) {
        return BigDecimal.valueOf(amount).multiply(BigDecimal.valueOf(percentage))
                .divide(BigDecimal.valueOf(100), 0, RoundingMode.HALF_UP).longValueExact();
    }

    private static BillingDtos.ServiceResponse serviceResponse(BillableService service) {
        return new BillingDtos.ServiceResponse(service.getId(), service.getUuid(), service.getName(),
                service.getCategory(), service.getPricePaise(), service.getTaxRatePct(), service.isActive(),
                service.getCreatedAt(), service.getUpdatedAt());
    }

    private static BillingDtos.InvoiceResponse invoiceResponse(Invoice invoice) {
        List<BillingDtos.InvoiceItemResponse> items = invoice.getItems().stream()
                .map(item -> new BillingDtos.InvoiceItemResponse(item.getId(), item.getItemType(), item.getItemId(),
                        item.getDescription(), item.getQty(), item.getUnitPricePaise(), item.getDiscountPaise(),
                        item.getTaxRatePct(), item.getTotalPaise())).toList();
        List<BillingDtos.PaymentResponse> payments = invoice.getPayments().stream()
                .map(BillingService::paymentResponse).toList();
        return new BillingDtos.InvoiceResponse(invoice.getId(), invoice.getUuid(), invoice.getInvoiceNo(),
                invoice.getPatientId(), invoice.getPatientName(), invoice.getUhid(), invoice.getVisitId(),
                invoice.getAdmissionId(), invoice.getInvoiceType(), invoice.getSubtotalPaise(),
                invoice.getDiscountPaise(), invoice.getDiscountReason(), invoice.getTaxPaise(),
                invoice.getTotalPaise(), invoice.getPaidPaise(), invoice.getDuePaise(), invoice.getStatus(),
                invoice.getNotes(), invoice.getCreatedAt(), invoice.getUpdatedAt(), items, payments);
    }

    private static BillingDtos.PaymentResponse paymentResponse(Payment payment) {
        return new BillingDtos.PaymentResponse(payment.getId(), payment.getPaymentMode(), payment.getAmountPaise(),
                payment.getReferenceNo(), payment.getReceivedBy(), payment.getPaidAt());
    }
}
