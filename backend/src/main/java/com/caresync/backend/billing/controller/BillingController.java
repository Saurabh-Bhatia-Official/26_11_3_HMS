package com.caresync.backend.billing.controller;

import com.caresync.backend.billing.dto.BillingDtos;
import com.caresync.backend.billing.service.BillingService;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.validation.annotation.Validated;

import java.util.List;

@RestController
@Validated
@RequestMapping("/api/billing")
public class BillingController {
    private final BillingService service;

    public BillingController(BillingService service) { this.service = service; }

    @GetMapping("/services")
    public List<BillingDtos.ServiceResponse> services() { return service.services(); }

    @PostMapping("/services")
    @ResponseStatus(HttpStatus.CREATED)
    public BillingDtos.ServiceResponse createService(@Valid @RequestBody BillingDtos.ServiceRequest request) {
        return service.createService(request);
    }

    @PutMapping("/services/{id}")
    public BillingDtos.ServiceResponse updateService(@PathVariable long id,
                                                       @Valid @RequestBody BillingDtos.ServiceRequest request) {
        return service.updateService(id, request);
    }

    @GetMapping("/invoices")
    public List<BillingDtos.InvoiceResponse> invoices() { return service.invoices(); }

    @GetMapping("/invoices/page")
    public PaginationResponse<BillingDtos.InvoiceResponse> pageInvoices(
            @RequestParam(required = false) @Size(max = 120) String query,
            @RequestParam(required = false) @Pattern(regexp = "(?i)issued|partial|paid|cancelled") String status,
            @RequestParam(required = false) @Pattern(regexp = "(?i)opd|ipd|lab|pharmacy|counter|other") String invoiceType,
            @RequestParam(defaultValue = "0") @Min(0) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size) {
        return service.pageInvoices(query, status, invoiceType, new PaginationRequest(page, size));
    }

    @GetMapping("/invoices/{id}")
    public BillingDtos.InvoiceResponse invoice(@PathVariable @Min(1) long id) { return service.invoice(id); }

    @GetMapping("/invoices/{id}/payments")
    public List<BillingDtos.PaymentResponse> payments(@PathVariable @Min(1) long id) {
        return service.payments(id);
    }

    @GetMapping("/payments/{id}")
    public BillingDtos.PaymentResponse payment(@PathVariable @Min(1) long id) {
        return service.payment(id);
    }

    @PostMapping("/invoices")
    @ResponseStatus(HttpStatus.CREATED)
    public BillingDtos.InvoiceResponse createInvoice(@Valid @RequestBody BillingDtos.InvoiceRequest request) {
        return service.createInvoice(request);
    }

    @PostMapping("/invoices/{id}/payments")
    public BillingDtos.InvoiceResponse addPayment(@PathVariable long id,
                                                   @Valid @RequestBody BillingDtos.PaymentRequest request) {
        return service.addPayment(id, request);
    }

    @DeleteMapping("/invoices/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void cancelInvoice(@PathVariable long id) { service.cancelInvoice(id); }
}
