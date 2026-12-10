# Production readiness checklist and current status

This is a requirements checklist, not a claim of readiness or compliance.

## Profile and schema management review

Current Hibernate DDL modes: `src/main/resources/application.properties` = `update`; `application-local.properties` = `update`; `application-postgres.properties` = `update`; `application-neon.properties` omits the key and inherits the default `update`. Test-only `application-test.properties` uses `create-drop` and disables Flyway; `application-postgres-test.properties` uses `validate`, enables Flyway validation, and disables clean. Production must never use the test profile. The local profile's Flyway baseline version 8 requires review against existing Flyway history before any database rollout.

Safe future transition (no config changed in this phase): (1) inventory deployed schema/history and take/restore-test a backup; (2) verify all environments' existing schema against V1–V12 history without mutating them; (3) design reviewed additive forward Flyway migrations and test them on disposable PostgreSQL; (4) set production Hibernate DDL to `validate` and explicitly enable/validate Flyway; (5) provision separate non-owner runtime and migration identities; (6) rehearse deployment and rollback/forward-fix; (7) monitor schema version and app health. Never enable Flyway clean or run Hibernate update against existing production data as a shortcut.

Credential-bearing locations found by key/path only (values withheld): `src/main/resources/application-local.properties` and `application-postgres.properties` contain literal `spring.datasource.url`, `spring.datasource.username`, and `spring.datasource.password`; `backend/run-local.cmd` assigns `CARESYNC_JWT_SECRET`; `backend/scripts/H2ToPostgresMigration.java` has `username` and `password` variables with literal fallback settings; `security/AuthAccountBootstrap.java` contains hard-coded demo-account credentials in code. `application-neon.properties` uses environment-backed datasource URL/username/password keys. `application.properties` contains environment-backed datasource, JWT-secret and bootstrap username/password placeholders. `src/test/resources/application-test.properties` and `application-postgres-test.properties` define test datasource URL/username/password keys; they are test-only. No credential values are copied, no rotation was performed, and no configuration was changed.

`AuthAccountBootstrap` is a release blocker: it is a component without an explicit profile guard and seeds demo accounts (including platform Super Admin) when the account table is empty and configured bootstrap username/password are blank. Default placeholders are blank. A production startup could therefore create a known demo identity unless the deployment supplies safe bootstrap settings; prevent that path before production and preserve demo data only behind an explicit development profile.

| Area | Current source evidence | Required before production |
|---|---|---|
| Transport | No deployment topology in inspected source | TLS end-to-end, secure proxy config, HSTS, certificate renewal. |
| Secrets | Environment placeholders exist; local property files contain literals | Rotate and externalize secrets/keys, least privilege, rotation/runbook; fail startup on missing production values. |
| Authentication | JWT, BCrypt, refresh rotation/reuse detection present | Validate key management, expiry, abuse limits, recovery, session policy and role lifecycle. |
| Tenant isolation | Context in selected services | Cover all routes/services, PostgreSQL composite constraints and RLS, negative/concurrency tests. |
| Database | SQLite default; PostgreSQL profiles; Flyway migrations; Hibernate update settings | Production PostgreSQL only, Flyway-only DDL, migration rehearsal, connection TLS/pooling, least-privileged roles. |
| Sensitive data | Business audit events exist in selected workflows | Data classification, minimization, encryption at rest/in transit, key ownership, field/export protection, retention/deletion. |
| Input/abuse | Bean validation, registration limiter, request size bounds | Per-route/account/IP limits, search bounds, upload scanning if uploads added, fuzzing and request validation review. |
| Audit/logs | Security and selected business audit entities | Append-only protected audit with tenant/actor/purpose; structured redacted logs and correlation IDs. |
| Monitoring | Actuator health exposed; health detail hidden | Readiness/liveness, database/migration state, latency/error/saturation, security alerts and on-call ownership. |
| Backup/recovery | No operational backup evidence | Encrypted backups, PITR, retention, restore drills, defined RPO/RTO and disaster recovery runbook. |
| Supply chain | Maven dependency declarations present | CI tests, SAST, dependency/CVE and secret scanning, SBOM, signed artifacts and patch process. |
| Deployment | No deployment manifests evidenced in inspected backend inventory | Separate environments, immutable artifacts, controlled rollout, rollback/forward-fix and config validation. |
| Privacy/compliance | No evidence establishes compliance | Indian legal/privacy review, data processing responsibilities, patient rights/workflows, incident response and contractual controls. |

Before launch, attach evidence for each control and name its operational owner. Applicable Indian healthcare/privacy obligations require counsel review; this document does not certify regulatory compliance.

