package com.caresync.backend.opd.dto;

import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import java.util.Map;
import java.util.UUID;

public record OpdConsultationResponse(UUID uuid, Long visitId, String complaint, String history,
        String examination, String diagnosis, String advice, List<Map<String,String>> medications,
        LocalDate followUpDate, Instant createdAt, Instant updatedAt) {}
