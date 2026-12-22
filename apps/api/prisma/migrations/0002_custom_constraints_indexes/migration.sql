-- CampusOS Custom SQL Migration: Mandatory CHECK Constraints & Partial Indexes
-- Migration: 0002_custom_constraints_indexes
--
-- Scope:
--   - 36 mandatory CHECK constraints (all constraints documented in DATA-DICTIONARY.md §3–§4
--     and SCHEMA-NOTES.md §4; note MIGRATION-REVIEW.md §3.6 previously mislabeled the count as 35).
--   - 2 mandatory partial unique indexes (uq_registrations_active_seat, uq_certificates_active_per_reg).
--   - 12 mandatory partial non-unique performance indexes.
--
-- Explicitly excluded from this migration:
--   - Roles and grants (pending managed PostgreSQL provider validation).
--   - Row-Level Security (RLS) policies and FORCE ROW LEVEL SECURITY.
--   - SECURITY DEFINER functions.
--   - Optional uq_certificates_superseded_by partial index conversion (already exists as a full
--     unique index in 0001_initial/migration.sql).
--   - Destructive statements or data modifications.
--
-- Generated offline; NOT executed against PostgreSQL.

-- =============================================================================
-- 1. MANDATORY CHECK CONSTRAINTS (36)
-- =============================================================================

-- Global / Platform-Level Tables (6 constraints)

ALTER TABLE "tenants"
    ADD CONSTRAINT "chk_tenants_slug"
    CHECK (
        "slug" ~ '^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$'
        AND "slug" NOT IN ('admin', 'api', 'auth', 'verify', 'health', 'assets', 'static')
    );

ALTER TABLE "users"
    ADD CONSTRAINT "chk_users_email_norm"
    CHECK ("email" = lower(btrim("email")));

ALTER TABLE "users"
    ADD CONSTRAINT "chk_users_full_name"
    CHECK (char_length(btrim("full_name")) >= 1);

ALTER TABLE "auth_accounts"
    ADD CONSTRAINT "chk_auth_accounts_credential_pw"
    CHECK ("provider_id" <> 'credential' OR "password_hash" IS NOT NULL);

ALTER TABLE "auth_sessions"
    ADD CONSTRAINT "chk_auth_sessions_expiry"
    CHECK ("expires_at" > "created_at");

ALTER TABLE "auth_verifications"
    ADD CONSTRAINT "chk_auth_verifications_expiry"
    CHECK ("expires_at" > "created_at");

-- Tenant-Scoped Tables (30 constraints)

-- tenant_invites (5)
ALTER TABLE "tenant_invites"
    ADD CONSTRAINT "chk_tenant_invites_email"
    CHECK ("invited_email" IS NULL OR "invited_email" = lower(btrim("invited_email")));

ALTER TABLE "tenant_invites"
    ADD CONSTRAINT "chk_tenant_invites_admin_email"
    CHECK ("target_role" <> 'COLLEGE_ADMIN'::"tenant_role" OR "invited_email" IS NOT NULL);

ALTER TABLE "tenant_invites"
    ADD CONSTRAINT "chk_tenant_invites_max_uses"
    CHECK ("max_uses" IS NULL OR "max_uses" > 0);

ALTER TABLE "tenant_invites"
    ADD CONSTRAINT "chk_tenant_invites_use_bounds"
    CHECK ("use_count" >= 0 AND ("max_uses" IS NULL OR "use_count" <= "max_uses"));

ALTER TABLE "tenant_invites"
    ADD CONSTRAINT "chk_tenant_invites_expiry"
    CHECK ("expires_at" > "created_at");

-- clubs (3)
ALTER TABLE "clubs"
    ADD CONSTRAINT "chk_clubs_slug"
    CHECK ("slug" ~ '^[a-z0-9][a-z0-9-]{1,78}[a-z0-9]$');

ALTER TABLE "clubs"
    ADD CONSTRAINT "chk_clubs_name"
    CHECK (char_length(btrim("name")) >= 1);

ALTER TABLE "clubs"
    ADD CONSTRAINT "chk_clubs_contact_email"
    CHECK ("contact_email" IS NULL OR "contact_email" = lower(btrim("contact_email")));

-- events (8)
ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_slug"
    CHECK ("slug" ~ '^[a-z0-9][a-z0-9-]{1,98}[a-z0-9]$');

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_title"
    CHECK (char_length(btrim("title")) >= 1);

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_capacity_positive"
    CHECK ("capacity" IS NULL OR "capacity" > 0);

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_registered_bounds"
    CHECK ("registered_count" >= 0 AND ("capacity" IS NULL OR "registered_count" <= "capacity"));

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_checked_in_bounds"
    CHECK ("checked_in_count" >= 0 AND "checked_in_count" <= "registered_count");

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_time_order"
    CHECK ("ends_at" > "starts_at");

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_reg_window"
    CHECK (
        "registration_opens_at" IS NULL
        OR "registration_closes_at" IS NULL
        OR "registration_closes_at" > "registration_opens_at"
    );

ALTER TABLE "events"
    ADD CONSTRAINT "chk_events_location_present"
    CHECK (
        "status" <> 'PUBLISHED'::"event_status"
        OR "venue" IS NOT NULL
        OR "online_url" IS NOT NULL
    );

-- registrations (1)
ALTER TABLE "registrations"
    ADD CONSTRAINT "chk_registrations_cancelled_at"
    CHECK (
        ("status" = 'CANCELLED'::"registration_status" AND "cancelled_at" IS NOT NULL)
        OR ("status" = 'CONFIRMED'::"registration_status" AND "cancelled_at" IS NULL)
    );

-- attendance_records (2)
ALTER TABLE "attendance_records"
    ADD CONSTRAINT "chk_attendance_reversal_fields"
    CHECK (
        (
            "reversed_at" IS NULL
            AND "reversed_by_user_id" IS NULL
            AND "reversal_reason" IS NULL
        )
        OR (
            "reversed_at" IS NOT NULL
            AND "reversed_by_user_id" IS NOT NULL
            AND char_length(btrim("reversal_reason")) >= 1
        )
    );

ALTER TABLE "attendance_records"
    ADD CONSTRAINT "chk_attendance_reversal_time"
    CHECK ("reversed_at" IS NULL OR "reversed_at" >= "checked_in_at");

-- certificates (5)
ALTER TABLE "certificates"
    ADD CONSTRAINT "chk_cert_verification_code_fmt"
    CHECK ("verification_code" ~ '^CMP-[0-9]{4}-[0-9A-HJKMNP-TV-Z]{20}$');

ALTER TABLE "certificates"
    ADD CONSTRAINT "chk_cert_issued_fields"
    CHECK (
        "status" <> 'ISSUED'::"certificate_status"
        OR ("pdf_storage_key" IS NOT NULL AND "issued_at" IS NOT NULL)
    );

ALTER TABLE "certificates"
    ADD CONSTRAINT "chk_cert_revoked_fields"
    CHECK (
        "status" <> 'REVOKED'::"certificate_status"
        OR (
            "revoked_at" IS NOT NULL
            AND "revoked_by_user_id" IS NOT NULL
            AND "revocation_reason_code" IS NOT NULL
        )
    );

ALTER TABLE "certificates"
    ADD CONSTRAINT "chk_cert_failed_fields"
    CHECK ("status" <> 'FAILED'::"certificate_status" OR "failure_reason" IS NOT NULL);

ALTER TABLE "certificates"
    ADD CONSTRAINT "chk_cert_superseded_valid"
    CHECK (
        "superseded_by_id" IS NULL
        OR ("status" = 'REVOKED'::"certificate_status" AND "superseded_by_id" <> "id")
    );

-- outbox_events (3)
ALTER TABLE "outbox_events"
    ADD CONSTRAINT "chk_outbox_aggregate_type"
    CHECK ("aggregate_type" IN ('REGISTRATION', 'CERTIFICATE'));

ALTER TABLE "outbox_events"
    ADD CONSTRAINT "chk_outbox_attempts"
    CHECK ("attempts" >= 0);

ALTER TABLE "outbox_events"
    ADD CONSTRAINT "chk_outbox_dispatched_at"
    CHECK ("status" <> 'DISPATCHED'::"outbox_status" OR "dispatched_at" IS NOT NULL);

-- email_deliveries (3)
ALTER TABLE "email_deliveries"
    ADD CONSTRAINT "chk_email_deliveries_recipient"
    CHECK ("recipient_email" = lower(btrim("recipient_email")));

ALTER TABLE "email_deliveries"
    ADD CONSTRAINT "chk_email_deliveries_attempts"
    CHECK ("attempt_count" >= 0);

ALTER TABLE "email_deliveries"
    ADD CONSTRAINT "chk_email_deliveries_sent_at"
    CHECK ("status" <> 'SENT'::"email_delivery_status" OR "sent_at" IS NOT NULL);

-- =============================================================================
-- 2. MANDATORY PARTIAL UNIQUE INDEXES (2)
-- =============================================================================

CREATE UNIQUE INDEX "uq_registrations_active_seat"
    ON "registrations" ("tenant_id", "event_id", "user_id")
    WHERE "status" = 'CONFIRMED'::"registration_status";

CREATE UNIQUE INDEX "uq_certificates_active_per_reg"
    ON "certificates" ("tenant_id", "registration_id")
    WHERE "status" IN ('PENDING'::"certificate_status", 'ISSUED'::"certificate_status");

-- =============================================================================
-- 3. MANDATORY PARTIAL NON-UNIQUE PERFORMANCE INDEXES (12)
-- =============================================================================

CREATE INDEX "idx_users_platform_super_admin"
    ON "users" ("id")
    WHERE "platform_role" = 'SUPER_ADMIN'::"platform_role";

CREATE INDEX "idx_auth_verifications_lookup"
    ON "auth_verifications" ("identifier", "purpose", "expires_at")
    WHERE "consumed_at" IS NULL;

CREATE INDEX "idx_auth_verifications_token_purpose"
    ON "auth_verifications" ("token_hash", "purpose")
    WHERE "consumed_at" IS NULL;

CREATE INDEX "idx_platform_audit_tenant"
    ON "platform_audit_logs" ("target_tenant_id", "created_at" DESC)
    WHERE "target_tenant_id" IS NOT NULL;

CREATE INDEX "idx_platform_audit_actor"
    ON "platform_audit_logs" ("actor_user_id", "created_at" DESC)
    WHERE "actor_user_id" IS NOT NULL;

CREATE INDEX "idx_tenant_invites_active"
    ON "tenant_invites" ("tenant_id", "expires_at")
    WHERE "revoked_at" IS NULL;

CREATE INDEX "idx_club_memberships_user_active"
    ON "club_memberships" ("tenant_id", "user_id", "role")
    WHERE "status" = 'ACTIVE'::"club_membership_status";

CREATE INDEX "idx_events_discovery"
    ON "events" ("tenant_id", "status", "starts_at")
    WHERE "status" = 'PUBLISHED'::"event_status";

CREATE INDEX "idx_events_category"
    ON "events" ("tenant_id", "category", "starts_at")
    WHERE "status" = 'PUBLISHED'::"event_status";

CREATE INDEX "idx_attendance_active_event_time"
    ON "attendance_records" ("tenant_id", "event_id", "checked_in_at" DESC)
    WHERE "reversed_at" IS NULL;

CREATE INDEX "idx_outbox_pending_poll"
    ON "outbox_events" ("available_at", "created_at")
    WHERE "status" = 'PENDING'::"outbox_status";

CREATE INDEX "idx_audit_logs_actor"
    ON "audit_logs" ("tenant_id", "actor_user_id", "created_at" DESC)
    WHERE "actor_user_id" IS NOT NULL;
