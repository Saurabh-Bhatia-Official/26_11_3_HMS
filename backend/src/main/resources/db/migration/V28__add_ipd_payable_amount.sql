ALTER TABLE ipd_admissions
    ADD COLUMN payable_amount_paise BIGINT;

ALTER TABLE ipd_admissions
    ADD CONSTRAINT ck_ipd_admission_payable_amount
        CHECK (payable_amount_paise IS NULL OR payable_amount_paise >= 0);
