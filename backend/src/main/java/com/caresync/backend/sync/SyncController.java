package com.caresync.backend.sync;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/sync")
public class SyncController {
    private final DatabaseSyncService syncService;

    public SyncController(DatabaseSyncService syncService) {
        this.syncService = syncService;
    }

    @GetMapping("/status")
    public DatabaseSyncService.SyncStatusSnapshot status() {
        return syncService.getStatus();
    }
}
