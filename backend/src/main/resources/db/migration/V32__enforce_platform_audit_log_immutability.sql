-- Enforce database-level immutability on platform_audit_logs.
CREATE OR REPLACE FUNCTION prevent_platform_audit_log_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'platform_audit_logs is append-only; % operations are prohibited', TG_OP;
END;
$$;

DROP TRIGGER IF EXISTS trg_platform_audit_logs_immutable ON platform_audit_logs;

CREATE TRIGGER trg_platform_audit_logs_immutable
BEFORE UPDATE OR DELETE ON platform_audit_logs
FOR EACH ROW
EXECUTE FUNCTION prevent_platform_audit_log_mutation();
