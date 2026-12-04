-- Migration: 20261204000000_tier2_planner_rules_roles
-- Tier 2. Additive only: new nullable columns, a defaulted column and two new
-- tables. No existing row is modified except receiving the column default.

-- #10 Saving goal target date
ALTER TABLE "saving_goals" ADD COLUMN "target_date" TIMESTAMPTZ;

-- #9 Debt payoff planner: card interest + minimum payment
ALTER TABLE "credit_cards" ADD COLUMN "annual_rate_bps" INTEGER;
ALTER TABLE "credit_cards" ADD COLUMN "min_payment_paise" BIGINT;

-- #9 Loans
CREATE TABLE "loans" (
    "id"                TEXT        NOT NULL,
    "household_id"      TEXT        NOT NULL,
    "name"              TEXT        NOT NULL,
    "loan_type"         TEXT        NOT NULL DEFAULT 'personal',
    "outstanding_paise" BIGINT      NOT NULL,
    "annual_rate_bps"   INTEGER     NOT NULL,
    "emi_paise"         BIGINT      NOT NULL,
    "is_active"         BOOLEAN     NOT NULL DEFAULT TRUE,
    "updated_at"        TIMESTAMPTZ NOT NULL,
    "deleted_at"        TIMESTAMPTZ,

    CONSTRAINT "loans_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "loans_household_id_fkey"
        FOREIGN KEY ("household_id") REFERENCES "households"("id")
        ON DELETE RESTRICT ON UPDATE NO ACTION
);
CREATE INDEX "loans_household_id_idx" ON "loans"("household_id");

-- #11 Auto-categorisation rules
CREATE TABLE "category_rules" (
    "id"           TEXT        NOT NULL,
    "household_id" TEXT        NOT NULL,
    "pattern"      TEXT        NOT NULL,
    "kind"         TEXT        NOT NULL,
    "category_id"  TEXT        NOT NULL,
    "updated_at"   TIMESTAMPTZ NOT NULL,
    "deleted_at"   TIMESTAMPTZ,

    CONSTRAINT "category_rules_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "category_rules_household_id_fkey"
        FOREIGN KEY ("household_id") REFERENCES "households"("id")
        ON DELETE RESTRICT ON UPDATE NO ACTION
);
CREATE INDEX "category_rules_household_id_idx" ON "category_rules"("household_id");

-- #12 Household roles for non-owners ('member' | 'viewer'). Existing members
-- keep full member rights (default 'member'), so nobody loses access.
ALTER TABLE "users" ADD COLUMN "household_role" TEXT NOT NULL DEFAULT 'member';
