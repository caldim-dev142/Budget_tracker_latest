-- Card payment due day (1-31, 0 = reminder off). Additive and nullable; no existing rows change.
ALTER TABLE "credit_cards" ADD COLUMN "due_day" INTEGER;
