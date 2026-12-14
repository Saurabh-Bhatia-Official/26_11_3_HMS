package com.caresync.backend.opd.controller;

import com.caresync.backend.opd.dto.VitalsRequest;
import com.caresync.backend.opd.dto.VitalsResponse;
import com.caresync.backend.opd.service.VitalsService;
import com.caresync.backend.security.BearerTokenFilter.AuthPrincipal;
import jakarta.validation.Valid;
import java.util.UUID;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/opd/visits/by-uuid/{visitUuid}/vitals")
public class OpdVitalsUuidController {
    private final VitalsService vitals;
    public OpdVitalsUuidController(VitalsService vitals) { this.vitals=vitals; }
    @GetMapping public ResponseEntity<VitalsResponse> get(@AuthenticationPrincipal AuthPrincipal actor,
            @PathVariable UUID visitUuid) { return ResponseEntity.ok(vitals.getByUuid(visitUuid,actor)); }
    @PutMapping public ResponseEntity<VitalsResponse> put(@AuthenticationPrincipal AuthPrincipal actor,
            @PathVariable UUID visitUuid,@Valid @RequestBody VitalsRequest request) {
        return ResponseEntity.ok(vitals.putByUuid(visitUuid,request,actor));
    }
}
