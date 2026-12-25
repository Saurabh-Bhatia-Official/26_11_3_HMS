package com.caresync.backend.platform.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

import java.time.Instant;

/** Single-row global platform configuration separate from per-hospital settings. */
@Entity
@Table(name = "platform_settings")
public class PlatformSettings {
    public static final short SINGLETON_ID = 1;

    @Id
    private short id = SINGLETON_ID;

    @Column(name = "platform_name", nullable = false, length = 160)
    private String platformName = "CareSync HMS";

    @Column(name = "platform_logo_url", length = 500)
    private String platformLogoUrl;

    @Column(name = "support_email", length = 255)
    private String supportEmail;

    @Column(name = "support_phone", length = 64)
    private String supportPhone;

    @Column(name = "global_announcement", length = 1000)
    private String globalAnnouncement;

    @Column(name = "maintenance_mode", nullable = false)
    private boolean maintenanceMode;

    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt = Instant.now();

    @Column(name = "updated_by_account_id")
    private Long updatedByAccountId;

    protected PlatformSettings() {}

    public PlatformSettings(Instant now) {
        this.id = SINGLETON_ID;
        this.platformName = "CareSync HMS";
        this.maintenanceMode = false;
        this.updatedAt = now;
    }

    public short getId() { return id; }
    public String getPlatformName() { return platformName; }
    public String getPlatformLogoUrl() { return platformLogoUrl; }
    public String getSupportEmail() { return supportEmail; }
    public String getSupportPhone() { return supportPhone; }
    public String getGlobalAnnouncement() { return globalAnnouncement; }
    public boolean isMaintenanceMode() { return maintenanceMode; }
    public Instant getUpdatedAt() { return updatedAt; }
    public Long getUpdatedByAccountId() { return updatedByAccountId; }

    public void update(String platformName, String platformLogoUrl, String supportEmail,
                       String supportPhone, String globalAnnouncement, boolean maintenanceMode,
                       Long actorId, Instant now) {
        this.platformName = platformName.trim();
        this.platformLogoUrl = blankToNull(platformLogoUrl);
        this.supportEmail = blankToNull(supportEmail);
        this.supportPhone = blankToNull(supportPhone);
        this.globalAnnouncement = blankToNull(globalAnnouncement);
        this.maintenanceMode = maintenanceMode;
        this.updatedByAccountId = actorId;
        this.updatedAt = now;
    }

    private static String blankToNull(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }
}
