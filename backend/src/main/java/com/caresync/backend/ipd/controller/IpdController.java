package com.caresync.backend.ipd.controller;

import com.caresync.backend.ipd.dto.IpdDtos;
import com.caresync.backend.ipd.service.IpdService;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;
import java.util.List;
import java.util.UUID;

@RestController
@RequestMapping("/api/ipd")
public class IpdController {
    private final IpdService service;
    public IpdController(IpdService service) { this.service = service; }

    @PostMapping("/admissions")
    @ResponseStatus(HttpStatus.CREATED)
    public IpdDtos.AdmissionResponse create(@Valid @RequestBody IpdDtos.AdmissionRequest request) {
        return service.create(request);
    }

    @GetMapping("/admissions")
    public List<IpdDtos.AdmissionResponse> list(@RequestParam(required = false) String status) {
        return service.list(status);
    }

    @GetMapping("/admissions/{uuid}")
    public IpdDtos.AdmissionResponse get(@PathVariable UUID uuid) { return service.get(uuid); }

    @PostMapping("/admissions/{uuid}/transfers")
    public IpdDtos.AdmissionResponse transfer(@PathVariable UUID uuid,
            @Valid @RequestBody IpdDtos.TransferRequest request) { return service.transfer(uuid, request); }

    @PostMapping("/admissions/{uuid}/nursing-notes")
    @ResponseStatus(HttpStatus.CREATED)
    public IpdDtos.NursingNoteResponse note(@PathVariable UUID uuid,
            @Valid @RequestBody IpdDtos.NursingNoteRequest request) { return service.addNote(uuid, request); }

    @PostMapping("/admissions/{uuid}/treatments")
    @ResponseStatus(HttpStatus.CREATED)
    public IpdDtos.TreatmentResponse treatment(@PathVariable UUID uuid,
            @Valid @RequestBody IpdDtos.TreatmentRequest request) { return service.addTreatment(uuid, request); }

    @PostMapping("/admissions/{uuid}/discharge")
    public IpdDtos.AdmissionResponse discharge(@PathVariable UUID uuid,
            @Valid @RequestBody IpdDtos.DischargeRequest request) { return service.discharge(uuid, request); }

    @PostMapping("/admissions/{uuid}/cancel")
    public IpdDtos.AdmissionResponse cancel(@PathVariable UUID uuid,
            @Valid @RequestBody IpdDtos.CancellationRequest request) {
        return service.cancel(uuid, request);
    }
}
