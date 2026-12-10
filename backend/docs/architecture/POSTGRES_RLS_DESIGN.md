# PostgreSQL Row-Level Security design (documentation only)

## Roles and ownership

- `caresync_owner`: `NOLOGIN` schema/table owner used by controlled migrations only.
- `caresync_migrator`: deployment identity allowed to assume owner or run Flyway migrations; never used by web processes.
- `caresync_app`: runtime login, not owner, no superuser, no `BYPASSRLS`, no DDL, no ability to assume owner/migrator. Grant only required DML on approved tables and sequence usage.
- Separate read-only analytics role only if it can enforce tenant scoping and does not bypass RLS.

`FORCE ROW LEVEL SECURITY` is required because ordinary table owners otherwise bypass policies. Runtime ownership and grants must be confirmed on managed PostgreSQL (including Neon) before rollout.

## Transaction-local tenant setting

After authentication and active membership resolution, begin a database transaction and set UUID context transaction-locally:

```sql
-- Example only; do not execute from this documentation task.
SELECT set_config('app.tenant_uuid', CAST(:hospital_uuid AS text), true);
```

The third argument `true` makes the setting transaction-local (`SET LOCAL` equivalent). Never use session-scoped `SET` on pooled connections. Every tenant operation must run inside a transaction whose setting came from validated `TenantContext.hospitalUuid()`. A missing, empty, malformed, or null setting returns no tenant rows and fails writes. Platform jobs use a separate explicit job design and should iterate one tenant per transaction; no global unset RLS policy.

## Example policy and table constraints

Illustrative SQL only; actual table/column names must match the approved UUID migration design:

```sql
-- Example only. Define after hospital_uuid exists and is populated.
ALTER TABLE patients ENABLE ROW LEVEL SECURITY;
ALTER TABLE patients FORCE ROW LEVEL SECURITY;

CREATE POLICY patients_tenant_isolation ON patients
  USING (hospital_uuid = NULLIF(current_setting('app.tenant_uuid', true), '')::uuid)
  WITH CHECK (hospital_uuid = NULLIF(current_setting('app.tenant_uuid', true), '')::uuid);

ALTER TABLE appointments ENABLE ROW LEVEL SECURITY;
ALTER TABLE appointments FORCE ROW LEVEL SECURITY;
CREATE POLICY appointments_tenant_isolation ON appointments
  USING (hospital_uuid = NULLIF(current_setting('app.tenant_uuid', true), '')::uuid)
  WITH CHECK (hospital_uuid = NULLIF(current_setting('app.tenant_uuid', true), '')::uuid);
```

Use composite keys to ensure linked data cannot cross tenants even if application predicates fail:

```sql
-- Example only; names/IDs must be reconciled to actual schema.
ALTER TABLE patients ADD CONSTRAINT uq_patients_hospital_id UNIQUE (hospital_uuid, id);
ALTER TABLE appointments ADD CONSTRAINT fk_appointments_patient_same_tenant
  FOREIGN KEY (hospital_uuid, patient_id)
  REFERENCES patients (hospital_uuid, id);
ALTER TABLE appointments ADD CONSTRAINT uq_appointments_hospital_id UNIQUE (hospital_uuid, id);
ALTER TABLE appointment_events ADD CONSTRAINT fk_appointment_events_parent_same_tenant
  FOREIGN KEY (hospital_uuid, appointment_id)
  REFERENCES appointments (hospital_uuid, id);
ALTER TABLE invoices ADD CONSTRAINT fk_invoices_patient_same_tenant
  FOREIGN KEY (hospital_uuid, patient_id)
  REFERENCES patients (hospital_uuid, id);
```

For tenant-scoped natural keys use `UNIQUE (hospital_uuid, normalized_code)` or the specific pair such as `(hospital_uuid, ward_code)`. For clinical relations, add composite FKs for each edge: patient/visit, doctor/membership, department/doctor, ward/room, room/bed, medicine/batch, invoice/payment, order/result, and membership/account. Child tables may inherit tenant through a parent only if composite FK guarantees the parent and child key agree; explicit tenant key is recommended for RLS on independently queried child tables.

## Fail-closed and connection-pool rules

1. Authentication resolves an active membership before a tenant transaction starts.
2. Tenant UUID is immutable in request context; client path/query/body values cannot override it.
3. Transaction interceptor sets `app.tenant_uuid` after obtaining the transaction-bound connection and before repository access.
4. No tenant context → no `set_config` value; policy predicate becomes NULL and matches no rows. Writes fail RLS check.
5. Commit/rollback automatically resets transaction-local setting. Pool returns connection only after transaction completion.
6. Test same physical connection sequentially for Hospital A, no-tenant, then Hospital B. Also test exceptions, nested transactions, async dispatch, and retries.

`set_config` uses a custom GUC that the runtime role can itself set, so RLS is defense against forgotten tenant predicates and accidental query paths, not a defense against an attacker who has stolen the application database credential or arbitrary SQL execution as that role. Prevent injection, limit SQL construction, restrict credentials/network, and retain service authorization. Stronger DB-verifiable identity binding would require a separate trusted database context mechanism, such as tightly controlled per-tenant roles or a signed context verifier; that trade-off needs review.

## Transaction lifecycle

```mermaid
sequenceDiagram
    participant C as Client
    participant S as Security filters
    participant M as Membership store
    participant T as Tenant service
    participant DB as PostgreSQL pool
    C->>S: Bearer token + request
    S->>M: validate account and active membership
    M-->>S: hospital UUID + membership + role
    S->>T: bind immutable request tenant context
    T->>DB: begin transaction
    T->>DB: set_config(app.tenant_uuid, UUID, true)
    T->>DB: tenant-scoped query/write (RLS + composite FKs)
    DB-->>T: tenant-visible result only
    T->>DB: commit or rollback
    Note over DB: transaction-local setting resets before pool reuse
    S->>S: clear request context in finally
```

## Required PostgreSQL verification

Use the non-owner runtime role and real Flyway migrations. Verify select/insert/update/delete, joins, aggregates, bulk JPQL/native SQL, child records, missing-context behavior, cross-tenant FK rejection, table owner force-RLS, role privileges, connection reuse, concurrent requests, and scheduled-job tenant loops. Current migrations show no RLS policies, and current application configuration is not ready for this design. No SQL in this document was executed.

