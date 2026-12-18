package com.caresync.backend.pharmacy.service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.nio.charset.StandardCharsets;
import java.util.HexFormat;

import jakarta.persistence.criteria.Predicate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;

import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.pharmacy.dto.PharmacyDtos;
import com.caresync.backend.pharmacy.entity.Dispensing;
import com.caresync.backend.pharmacy.entity.DispensingItem;
import com.caresync.backend.pharmacy.entity.Medicine;
import com.caresync.backend.pharmacy.entity.MedicineBatch;
import com.caresync.backend.pharmacy.entity.StockAdjustment;
import com.caresync.backend.pharmacy.entity.Supplier;
import com.caresync.backend.pharmacy.repository.DispensingRepository;
import com.caresync.backend.pharmacy.repository.MedicineBatchRepository;
import com.caresync.backend.pharmacy.repository.MedicineRepository;
import com.caresync.backend.pharmacy.repository.StockAdjustmentRepository;
import com.caresync.backend.pharmacy.repository.SupplierRepository;
import com.caresync.backend.reference.ReferenceService;

@Service
@Transactional
public class PharmacyService {
    private final AccessContext access;
    private final SupplierRepository suppliers;
    private final MedicineRepository medicines;
    private final MedicineBatchRepository batches;
    private final StockAdjustmentRepository adjustments;
    private final DispensingRepository dispensings;
    private final PatientRepository patients;
    private final ReferenceService references;
    private final HospitalRepository hospitals;

    public PharmacyService(AccessContext access, SupplierRepository suppliers, MedicineRepository medicines,
                           MedicineBatchRepository batches, StockAdjustmentRepository adjustments,
                           DispensingRepository dispensings, PatientRepository patients,
                           ReferenceService references, HospitalRepository hospitals) {
        this.access = access;
        this.suppliers = suppliers;
        this.medicines = medicines;
        this.batches = batches;
        this.adjustments = adjustments;
        this.dispensings = dispensings;
        this.patients = patients;
        this.references = references;
        this.hospitals = hospitals;
    }

    @Transactional(readOnly = true)
    public List<PharmacyDtos.SupplierResponse> suppliers() {
        requirePharmacyRole();
        return suppliers.findAllByHospitalIdAndDeletedFalseOrderByNameAsc(access.hospitalId())
                .stream().map(PharmacyService::supplierResponse).toList();
    }

    public PharmacyDtos.SupplierResponse createSupplier(PharmacyDtos.SupplierRequest request) {
        requirePharmacyRole();
        Supplier supplier = new Supplier(access.hospitalId(), request.name().trim(), request.contactPerson(),
                request.phone(), request.email(), request.address(), request.gstNo());
        return supplierResponse(suppliers.save(supplier));
    }

    public PharmacyDtos.SupplierResponse updateSupplier(long id, PharmacyDtos.SupplierRequest request) {
        requirePharmacyRole();
        Supplier supplier = suppliers.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Supplier"));
        supplier.update(request.name().trim(), request.contactPerson(), request.phone(), request.email(),
                request.address(), request.gstNo());
        return supplierResponse(supplier);
    }

    @Transactional(readOnly = true)
    public List<PharmacyDtos.MedicineResponse> medicines() {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        return medicines.findAllByHospitalIdAndDeletedFalseOrderByNameAsc(hospitalId)
                .stream().map(medicine -> medicineResponse(medicine, stockFor(hospitalId, medicine.getId()))).toList();
    }

    public PharmacyDtos.MedicineResponse createMedicine(PharmacyDtos.MedicineRequest request) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        lockHospital(hospitalId);
        ensureMedicineVariantAvailable(hospitalId, request, null);
        Medicine medicine = new Medicine(hospitalId, request.name().trim(), request.genericName(),
                request.form(), request.strength(), request.manufacturer(), request.category(), request.unit(),
                request.taxRatePct(), request.reorderLevel(), request.hsnCode());
        return medicineResponse(medicines.save(medicine), 0);
    }

    public PharmacyDtos.MedicineResponse updateMedicine(long id, PharmacyDtos.MedicineRequest request) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        lockHospital(hospitalId);
        Medicine medicine = medicines.findForUpdate(id, hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Medicine"));
        ensureMedicineVariantAvailable(hospitalId, request, id);
        medicine.update(request.name().trim(), request.genericName(), request.form(), request.strength(),
                request.manufacturer(), request.category(), request.unit(), request.taxRatePct(),
                request.reorderLevel(), request.hsnCode());
        return medicineResponse(medicine, stockFor(access.hospitalId(), id));
    }

    public void deleteMedicine(long id) { requirePharmacyRole(); findMedicine(id).markDeleted(); }

    @Transactional(readOnly = true)
    public PharmacyDtos.MedicineResponse medicine(long id) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        Medicine medicine = findMedicine(id);
        return medicineResponse(medicine, stockFor(hospitalId, id));
    }

    @Transactional(readOnly = true)
    public PaginationResponse<PharmacyDtos.MedicineResponse> pageMedicines(
            String query, String category, PaginationRequest page) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        String normalizedQuery = query == null || query.isBlank() ? null : query.trim().toLowerCase(Locale.ROOT);
        String normalizedCategory = category == null || category.isBlank() ? null : category.trim().toLowerCase(Locale.ROOT);
        Specification<Medicine> spec = (root, criteriaQuery, cb) -> {
            List<Predicate> predicates = new ArrayList<>();
            predicates.add(cb.equal(root.get("hospitalId"), hospitalId));
            predicates.add(cb.isFalse(root.get("deleted")));
            if (normalizedQuery != null) {
                String pattern = "%" + normalizedQuery + "%";
                predicates.add(cb.or(
                        cb.like(cb.lower(root.get("name")), pattern),
                        cb.like(cb.lower(root.get("genericName")), pattern)));
            }
            if (normalizedCategory != null) {
                predicates.add(cb.equal(cb.lower(root.get("category")), normalizedCategory));
            }
            return cb.and(predicates.toArray(Predicate[]::new));
        };
        Page<Medicine> result = medicines.findAll(spec, PageRequest.of(page.page(), page.size(),
                Sort.by(Sort.Order.asc("name"), Sort.Order.asc("id"))));
        List<Long> ids = result.getContent().stream().map(Medicine::getId).toList();
        List<MedicineBatch> pageBatches = ids.isEmpty() ? List.of()
                : batches.findAllByHospitalIdAndMedicineIdInAndDeletedFalse(access.hospitalId(), ids);
        Map<Long, Integer> stockByMedicine = new HashMap<>();
        pageBatches.stream().filter(batch -> batch.isUnexpiredOn(LocalDate.now(ZoneOffset.UTC)))
                .forEach(batch -> stockByMedicine.merge(batch.getMedicine().getId(),
                        batch.getQuantityOnHand(), PharmacyService::sumStock));
        List<PharmacyDtos.MedicineResponse> items = result.getContent().stream()
                .map(medicine -> medicineResponse(medicine, stockByMedicine.getOrDefault(medicine.getId(), 0)))
                .toList();
        return PaginationResponse.of(items, page, result.getTotalElements());
    }

    @Transactional(readOnly = true)
    public List<PharmacyDtos.BatchResponse> batches(long medicineId) {
        requirePharmacyRole();
        findMedicine(medicineId);
        return batches.findAllByHospitalIdAndMedicineIdAndDeletedFalseOrderByExpiryDateAsc(access.hospitalId(), medicineId)
                .stream().map(PharmacyService::batchResponse).toList();
    }

    @Transactional(readOnly = true)
    public PharmacyDtos.BatchResponse batch(long batchId) {
        requirePharmacyRole();
        MedicineBatch batch = batches.findByIdAndHospitalIdAndDeletedFalse(batchId, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Medicine batch"));
        return batchResponse(batch);
    }

    public PharmacyDtos.BatchResponse receive(PharmacyDtos.ReceiveStockRequest request) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        if (request.quantity() <= 0 || request.purchasePricePaise() < 0 || request.mrpPaise() < 0) {
            throw BusinessException.invalid("Stock quantity must be positive and prices cannot be negative");
        }
        Medicine medicine = medicines.findForUpdate(request.medicineId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Medicine"));
        if (!request.expiryDate().isAfter(LocalDate.now(ZoneOffset.UTC))) {
            throw BusinessException.invalid("Cannot receive an expired or expiring-today batch");
        }
        if (request.manufactureDate() != null && (request.manufactureDate().isAfter(LocalDate.now(ZoneOffset.UTC))
                || !request.manufactureDate().isBefore(request.expiryDate()))) {
            throw BusinessException.invalid("Manufacture date must be on or before today and before expiry");
        }
        Supplier supplier = request.supplierId() == null ? null : suppliers
                .findByIdAndHospitalIdAndDeletedFalse(request.supplierId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Supplier"));
        MedicineBatch batch = batches.findBatchForUpdate(hospitalId, medicine.getId(), request.batchNo().trim())
                .orElse(null);
        if (batch == null) {
            batch = new MedicineBatch(hospitalId, medicine, request.batchNo().trim(), request.expiryDate(),
                    request.manufactureDate(), request.quantity(), request.purchasePricePaise(), request.mrpPaise(), supplier);
        } else {
            if (!batch.getExpiryDate().equals(request.expiryDate())) {
                throw BusinessException.conflict("Batch expiry does not match the existing batch");
            }
            if (!java.util.Objects.equals(batch.getManufactureDate(), request.manufactureDate())) {
                throw BusinessException.conflict("Batch manufacture date does not match the existing batch");
            }
            try {
                batch.receive(request.quantity(), request.purchasePricePaise(), request.mrpPaise());
            } catch (ArithmeticException exception) {
                throw BusinessException.conflict("Batch quantity exceeds the supported inventory range");
            }
        }
        return batchResponse(batches.save(batch));
    }

    public PharmacyDtos.AdjustmentResponse adjust(PharmacyDtos.AdjustmentRequest request) {
        requirePharmacyRole();
        if (request.adjustmentQuantity() == 0) throw BusinessException.invalid("Adjustment quantity cannot be zero");
        MedicineBatch batch = batches.findForUpdate(request.batchId(), access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Medicine batch"));
        try {
            batch.adjust(request.adjustmentQuantity());
        } catch (IllegalArgumentException | ArithmeticException exception) {
            throw BusinessException.conflict("Stock adjustment would make inventory invalid");
        }
        StockAdjustment adjustment = adjustments.save(new StockAdjustment(access.hospitalId(), batch,
                request.adjustmentQuantity(), request.reason().trim(), access.userId()));
        return adjustmentResponse(adjustment);
    }

    @Transactional(readOnly = true)
    public List<PharmacyDtos.AdjustmentResponse> adjustments() {
        requirePharmacyRole();
        return adjustments.findAllByHospitalIdAndDeletedFalseOrderByCreatedAtDesc(access.hospitalId())
                .stream().map(PharmacyService::adjustmentResponse).toList();
    }

    public PharmacyDtos.DispensingResponse dispense(PharmacyDtos.DispenseRequest request) {
        requirePharmacyRole();
        long hospitalId = access.hospitalId();
        UUID idempotencyKey = request.idempotencyKey() == null
                ? null : UUID.fromString(request.idempotencyKey());
        String requestHash = idempotencyKey == null ? null : requestHash(request);
        if (idempotencyKey != null) {
            lockHospital(hospitalId);
            Dispensing prior = dispensings.findByHospitalIdAndIdempotencyKeyAndDeletedFalse(hospitalId,
                    idempotencyKey).orElse(null);
            if (prior != null) {
                if (!requestHash.equals(prior.getRequestHash())) {
                    throw BusinessException.conflict("Idempotency key was already used for a different dispensing request");
                }
                return dispensingResponse(prior);
            }
        }
        if (request.patientId() <= 0 || request.prescriptionId() != null && request.prescriptionId() <= 0
                || request.visitId() != null && request.visitId() <= 0) {
            throw BusinessException.invalid("Patient, prescription, and visit identifiers must be positive");
        }
        Patient patient = patients.findByIdAndHospital_HospitalIdAndArchivedAtIsNull(request.patientId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Patient"));
        Long visitId = references.resolveVisitId(request.visitId(), request.visitUuid(), patient.getId());
        Long prescriptionId = references.resolvePrescriptionId(request.prescriptionId(), request.prescriptionUuid(),
                patient.getId(), visitId, request.visitUuid());
        if (request.items() == null || request.items().isEmpty()) {
            throw BusinessException.invalid("A dispensing must contain at least one item");
        }
        Set<Long> medicineIds = new HashSet<>();
        for (PharmacyDtos.DispensingItemRequest item : request.items()) {
            if (item == null || item.medicineId() <= 0 || item.quantity() <= 0 || item.quantity() > 1_000_000) {
                throw BusinessException.invalid("Medicine identifiers and dispensing quantities must be positive");
            }
            if (!medicineIds.add(item.medicineId())) {
                throw BusinessException.invalid("A medicine can only appear once in a dispensing request");
            }
        }

        Dispensing dispensing = new Dispensing(hospitalId, request.patientId(), prescriptionId,
                visitId, access.userId(), Boolean.TRUE.equals(request.counterSale()), 0,
                idempotencyKey, requestHash);
        if (idempotencyKey != null) {
            // Claim the hospital-scoped key before touching inventory; failure later rolls it back with stock.
            dispensing = dispensings.saveAndFlush(dispensing);
        }

        List<DispensedLine> lines = request.items().stream()
                .sorted(Comparator.comparingLong(PharmacyDtos.DispensingItemRequest::medicineId))
                .flatMap(item -> allocate(hospitalId, item).stream()).toList();
        long total;
        try {
            total = lines.stream().mapToLong(DispensedLine::totalPaise).reduce(0, Math::addExact);
        } catch (ArithmeticException exception) {
            throw BusinessException.invalid("Dispensing total exceeds the supported amount");
        }
        if (total < 0) throw BusinessException.invalid("Dispensing total cannot be negative");
        dispensing.setTotalAmountPaise(total);
        for (DispensedLine line : lines) {
            dispensing.addItem(new DispensingItem(line.medicine(), line.batch(), line.quantity(),
                    line.unitPricePaise(), line.taxRatePct(), line.totalPaise()));
        }
        return dispensingResponse(dispensings.save(dispensing));
    }

    @Transactional(readOnly = true)
    public List<PharmacyDtos.DispensingResponse> dispensings() {
        requirePharmacyRole();
        return dispensings.findAllByHospitalIdAndDeletedFalseOrderByCreatedAtDesc(access.hospitalId())
                .stream().map(PharmacyService::dispensingResponse).toList();
    }

    private List<DispensedLine> allocate(long hospitalId, PharmacyDtos.DispensingItemRequest requested) {
        Medicine medicine = medicines.findForUpdate(requested.medicineId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Medicine"));
        int remaining = requested.quantity();
        List<DispensedLine> allocations = new java.util.ArrayList<>();
        List<MedicineBatch> available = batches.findAvailableForUpdate(hospitalId, medicine.getId());
        for (MedicineBatch batch : available) {
            if (!batch.isUnexpiredOn(LocalDate.now(ZoneOffset.UTC))) continue;
            int allocated = Math.min(remaining, batch.getQuantityOnHand());
            if (allocated == 0) continue;
            int updated = batches.decrementStockIfAvailable(batch.getId(), hospitalId, allocated,
                    LocalDate.now(ZoneOffset.UTC));
            if (updated != 1) {
                throw BusinessException.conflict("Stock changed while dispensing; retry the request");
            }
            try {
                long base = Math.multiplyExact(batch.getMrpPaise(), allocated);
                long tax = percent(base, medicine.getTaxRatePct());
                allocations.add(new DispensedLine(medicine, batch, allocated, batch.getMrpPaise(),
                        medicine.getTaxRatePct(), Math.addExact(base, tax)));
            } catch (ArithmeticException exception) {
                throw BusinessException.invalid("Dispensing amount exceeds the supported range");
            }
            remaining -= allocated;
            if (remaining == 0) break;
        }
        if (remaining > 0) throw BusinessException.conflict("Insufficient unexpired stock for " + medicine.getName());
        return allocations;
    }

    private int stockFor(long hospitalId, long medicineId) {
        int total = 0;
        for (MedicineBatch batch : batches.findAllByHospitalIdAndMedicineIdAndDeletedFalseOrderByExpiryDateAsc(
                hospitalId, medicineId)) {
            if (batch.isUnexpiredOn(LocalDate.now(ZoneOffset.UTC))) {
                total = sumStock(total, batch.getQuantityOnHand());
            }
        }
        return total;
    }

    private static int sumStock(int current, int addition) {
        try {
            return Math.addExact(current, addition);
        } catch (ArithmeticException exception) {
            throw BusinessException.conflict("Available inventory exceeds the supported quantity range");
        }
    }

    private void requirePharmacyRole() {
        access.requireAnyRole(MembershipRole.ADMIN, MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.PHARMACIST);
    }

    private void lockHospital(long hospitalId) {
        hospitals.findByHospitalIdForUpdate(hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Hospital"));
    }

    private void ensureMedicineVariantAvailable(long hospitalId, PharmacyDtos.MedicineRequest request,
                                                Long excludedMedicineId) {
        String name = request.name().trim();
        String strength = request.strength() == null ? "" : request.strength().trim();
        boolean exists = excludedMedicineId == null
                ? medicines.existsByHospitalIdAndNameIgnoreCaseAndFormIgnoreCaseAndStrengthIgnoreCaseAndDeletedFalse(
                        hospitalId, name, request.form(), strength)
                : medicines.existsByHospitalIdAndNameIgnoreCaseAndFormIgnoreCaseAndStrengthIgnoreCaseAndDeletedFalseAndIdNot(
                        hospitalId, name, request.form(), strength, excludedMedicineId);
        if (exists) throw BusinessException.conflict("Medicine with this name, form, and strength already exists");
    }

    private static String requestHash(PharmacyDtos.DispenseRequest request) {
        StringBuilder canonical = new StringBuilder()
                .append(request.patientId()).append('\n')
                .append(request.prescriptionId()).append('\n')
                .append(request.prescriptionUuid()).append('\n')
                .append(request.visitId()).append('\n')
                .append(request.visitUuid()).append('\n')
                .append(Boolean.TRUE.equals(request.counterSale())).append('\n');
        if (request.items() == null) {
            canonical.append("null\n");
        } else {
            request.items().stream().sorted(Comparator.comparingLong(PharmacyDtos.DispensingItemRequest::medicineId)
                            .thenComparingInt(PharmacyDtos.DispensingItemRequest::quantity))
                    .forEach(item -> canonical.append(item.medicineId()).append(':')
                            .append(item.quantity()).append('\n'));
        }
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256")
                    .digest(canonical.toString().getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException("SHA-256 is unavailable", impossible);
        }
    }

    private Medicine findMedicine(long id) {
        return medicines.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Medicine"));
    }

    private static long percent(long amount, double percentage) {
        return BigDecimal.valueOf(amount).multiply(BigDecimal.valueOf(percentage))
                .divide(BigDecimal.valueOf(100), 0, RoundingMode.HALF_UP).longValueExact();
    }

    private static PharmacyDtos.SupplierResponse supplierResponse(Supplier supplier) {
        return new PharmacyDtos.SupplierResponse(supplier.getId(), supplier.getUuid(), supplier.getName(),
                supplier.getContactPerson(), supplier.getPhone(), supplier.getEmail(), supplier.getAddress(),
                supplier.getGstNo(), supplier.getCreatedAt(), supplier.getUpdatedAt());
    }

    private static PharmacyDtos.MedicineResponse medicineResponse(Medicine medicine, int stock) {
        return new PharmacyDtos.MedicineResponse(medicine.getId(), medicine.getUuid(), medicine.getName(),
                medicine.getGenericName(), medicine.getForm(), medicine.getStrength(), medicine.getManufacturer(),
                medicine.getCategory(), medicine.getUnit(), medicine.getTaxRatePct(), medicine.getReorderLevel(),
                medicine.getHsnCode(), stock, medicine.getCreatedAt(), medicine.getUpdatedAt());
    }

    private static PharmacyDtos.BatchResponse batchResponse(MedicineBatch batch) {
        return new PharmacyDtos.BatchResponse(batch.getId(), batch.getMedicine().getId(),
                batch.getMedicine().getName(), batch.getBatchNo(), batch.getExpiryDate(), batch.getManufactureDate(),
                batch.getQuantityOnHand(), batch.getPurchasePricePaise(), batch.getMrpPaise(),
                batch.getSupplier() == null ? null : batch.getSupplier().getId(), batch.getUpdatedAt());
    }

    private static PharmacyDtos.AdjustmentResponse adjustmentResponse(StockAdjustment adjustment) {
        return new PharmacyDtos.AdjustmentResponse(adjustment.getId(), adjustment.getBatch().getId(),
                adjustment.getBatch().getMedicine().getName(), adjustment.getBatch().getBatchNo(),
                adjustment.getAdjustmentQuantity(), adjustment.getReason(), adjustment.getAdjustedBy(),
                adjustment.getCreatedAt());
    }

    private static PharmacyDtos.DispensingResponse dispensingResponse(Dispensing dispensing) {
        List<PharmacyDtos.DispensingItemResponse> items = dispensing.getItems().stream()
                .map(item -> new PharmacyDtos.DispensingItemResponse(item.getMedicine().getId(),
                        item.getMedicine().getName(), item.getBatch().getId(), item.getBatch().getBatchNo(),
                        item.getQuantity(), item.getUnitPricePaise(), item.getTaxRatePct(), item.getTotalPaise()))
                .toList();
        return new PharmacyDtos.DispensingResponse(dispensing.getId(), dispensing.getPatientId(),
                dispensing.getPrescriptionId(), dispensing.getVisitId(), dispensing.getDispensedBy(),
                dispensing.isCounterSale(), dispensing.getTotalAmountPaise(), dispensing.getCreatedAt(), items);
    }

    private record DispensedLine(Medicine medicine, MedicineBatch batch, int quantity, long unitPricePaise,
                                 double taxRatePct, long totalPaise) {}
}
