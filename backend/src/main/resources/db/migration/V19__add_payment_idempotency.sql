-- V1-V18 do not create Billing tables. This additive change assumes the
-- existing deployment already has the Hibernate-managed public.invoice_payments table.
-- Idempotency scope is per invoice; invoice IDs are globally unique and lookups are tenant-scoped.
ALTER TABLE public.invoice_payments
    ADD COLUMN idempotency_key UUID;

CREATE UNIQUE INDEX uk_payment_invoice_idempotency
    ON public.invoice_payments (invoice_id, idempotency_key);
