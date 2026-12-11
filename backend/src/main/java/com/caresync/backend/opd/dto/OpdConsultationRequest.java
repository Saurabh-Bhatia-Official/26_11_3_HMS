package com.caresync.backend.opd.dto;

import jakarta.validation.constraints.Size;
import java.time.LocalDate;
import java.util.List;
import java.util.Map;

public record OpdConsultationRequest(
        @Size(max=10000) String complaint,
        @Size(max=20000) String history,
        @Size(max=20000) String examination,
        @Size(max=10000) String diagnosis,
        @Size(max=20000) String advice,
        List<Map<String, String>> medications,
        LocalDate followUpDate) {}
