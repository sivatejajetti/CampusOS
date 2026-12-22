-- CreateSchema
CREATE SCHEMA IF NOT EXISTS "public";

-- CreateEnum
CREATE TYPE "tenant_status" AS ENUM ('ACTIVE', 'SUSPENDED');

-- CreateEnum
CREATE TYPE "tenant_plan" AS ENUM ('PILOT', 'PRO', 'ENTERPRISE');

-- CreateEnum
CREATE TYPE "platform_role" AS ENUM ('NONE', 'SUPER_ADMIN');

-- CreateEnum
CREATE TYPE "tenant_role" AS ENUM ('COLLEGE_ADMIN', 'MEMBER');

-- CreateEnum
CREATE TYPE "membership_status" AS ENUM ('ACTIVE', 'SUSPENDED');

-- CreateEnum
CREATE TYPE "enrollment_source" AS ENUM ('DOMAIN_AUTO', 'INVITE_LINK', 'ADMIN_PROVISIONED');

-- CreateEnum
CREATE TYPE "club_join_policy" AS ENUM ('OPEN');

-- CreateEnum
CREATE TYPE "club_role" AS ENUM ('CLUB_ADMIN', 'EVENT_ORGANIZER', 'MEMBER');

-- CreateEnum
CREATE TYPE "club_membership_status" AS ENUM ('ACTIVE', 'REMOVED');

-- CreateEnum
CREATE TYPE "event_category" AS ENUM ('WORKSHOP', 'HACKATHON', 'SEMINAR', 'CULTURAL', 'COMPETITION', 'OTHER');

-- CreateEnum
CREATE TYPE "event_visibility" AS ENUM ('COLLEGE_WIDE', 'CLUB_MEMBERS_ONLY');

-- CreateEnum
CREATE TYPE "event_status" AS ENUM ('DRAFT', 'PUBLISHED', 'CANCELLED', 'COMPLETED');

-- CreateEnum
CREATE TYPE "event_staff_role" AS ENUM ('EVENT_ORGANIZER');

-- CreateEnum
CREATE TYPE "registration_status" AS ENUM ('CONFIRMED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "checkin_method" AS ENUM ('QR_SCAN', 'MANUAL');

-- CreateEnum
CREATE TYPE "certificate_status" AS ENUM ('PENDING', 'ISSUED', 'REVOKED', 'FAILED');

-- CreateEnum
CREATE TYPE "revocation_reason_code" AS ENUM ('ATTENDANCE_INVALIDATED', 'MISCONDUCT', 'ISSUED_IN_ERROR');

-- CreateEnum
CREATE TYPE "outbox_status" AS ENUM ('PENDING', 'DISPATCHED', 'DEAD');

-- CreateEnum
CREATE TYPE "email_delivery_status" AS ENUM ('PENDING', 'SENT', 'FAILED');

-- CreateTable
CREATE TABLE "tenants" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "slug" VARCHAR(64) NOT NULL,
    "name" VARCHAR(160) NOT NULL,
    "logo_storage_key" TEXT,
    "allowed_domains" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    "auto_join_enabled" BOOLEAN NOT NULL DEFAULT true,
    "status" "tenant_status" NOT NULL DEFAULT 'ACTIVE',
    "plan" "tenant_plan" NOT NULL DEFAULT 'PILOT',
    "soft_limits" JSONB NOT NULL DEFAULT '{}',
    "settings" JSONB NOT NULL DEFAULT '{}',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "tenants_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "users" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "email" VARCHAR(320) NOT NULL,
    "email_verified" BOOLEAN NOT NULL DEFAULT false,
    "full_name" VARCHAR(120) NOT NULL,
    "avatar_url" TEXT,
    "platform_role" "platform_role" NOT NULL DEFAULT 'NONE',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "users_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "auth_accounts" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "user_id" UUID NOT NULL,
    "provider_id" VARCHAR(64) NOT NULL,
    "account_id" VARCHAR(255) NOT NULL,
    "password_hash" TEXT,
    "access_token_enc" TEXT,
    "refresh_token_enc" TEXT,
    "access_token_expires_at" TIMESTAMPTZ,
    "scope" TEXT,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "auth_accounts_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "auth_sessions" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "user_id" UUID NOT NULL,
    "token_hash" CHAR(64) NOT NULL,
    "expires_at" TIMESTAMPTZ NOT NULL,
    "ip_address" INET,
    "user_agent" VARCHAR(512),
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "auth_sessions_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "auth_verifications" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "identifier" VARCHAR(320) NOT NULL,
    "token_hash" CHAR(64) NOT NULL,
    "purpose" VARCHAR(64) NOT NULL,
    "expires_at" TIMESTAMPTZ NOT NULL,
    "consumed_at" TIMESTAMPTZ,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "auth_verifications_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "platform_audit_logs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "actor_user_id" UUID,
    "actor_role_context" VARCHAR(40) NOT NULL,
    "target_tenant_id" UUID,
    "action" VARCHAR(80) NOT NULL,
    "entity_type" VARCHAR(64) NOT NULL,
    "entity_id" UUID,
    "metadata_json" JSONB NOT NULL DEFAULT '{}',
    "ip_hash" CHAR(64),
    "request_id" VARCHAR(64),
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "platform_audit_logs_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "tenant_invites" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "token_hash" CHAR(64) NOT NULL,
    "target_role" "tenant_role" NOT NULL DEFAULT 'MEMBER',
    "invited_email" VARCHAR(320),
    "max_uses" INTEGER,
    "use_count" INTEGER NOT NULL DEFAULT 0,
    "expires_at" TIMESTAMPTZ NOT NULL,
    "revoked_at" TIMESTAMPTZ,
    "created_by_user_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "tenant_invites_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "tenant_memberships" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "role" "tenant_role" NOT NULL DEFAULT 'MEMBER',
    "status" "membership_status" NOT NULL DEFAULT 'ACTIVE',
    "enrolled_via" "enrollment_source" NOT NULL,
    "joined_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "tenant_memberships_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "clubs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "slug" VARCHAR(80) NOT NULL,
    "name" VARCHAR(120) NOT NULL,
    "department_tag" VARCHAR(80),
    "description" TEXT,
    "logo_storage_key" TEXT,
    "contact_email" VARCHAR(320),
    "join_policy" "club_join_policy" NOT NULL DEFAULT 'OPEN',
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "clubs_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "club_memberships" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "club_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "role" "club_role" NOT NULL DEFAULT 'MEMBER',
    "status" "club_membership_status" NOT NULL DEFAULT 'ACTIVE',
    "joined_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "club_memberships_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "events" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "club_id" UUID NOT NULL,
    "created_by_user_id" UUID NOT NULL,
    "slug" VARCHAR(100) NOT NULL,
    "title" VARCHAR(160) NOT NULL,
    "description_md" TEXT NOT NULL,
    "category" "event_category" NOT NULL,
    "venue" VARCHAR(200),
    "online_url" TEXT,
    "banner_storage_key" TEXT,
    "visibility" "event_visibility" NOT NULL DEFAULT 'COLLEGE_WIDE',
    "status" "event_status" NOT NULL DEFAULT 'DRAFT',
    "capacity" INTEGER,
    "registered_count" INTEGER NOT NULL DEFAULT 0,
    "checked_in_count" INTEGER NOT NULL DEFAULT 0,
    "registration_opens_at" TIMESTAMPTZ,
    "registration_closes_at" TIMESTAMPTZ,
    "starts_at" TIMESTAMPTZ NOT NULL,
    "ends_at" TIMESTAMPTZ NOT NULL,
    "timezone" VARCHAR(64) NOT NULL DEFAULT 'UTC',
    "signatory_name" VARCHAR(120),
    "signatory_title" VARCHAR(120),
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "events_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "event_staff" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "event_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "role" "event_staff_role" NOT NULL DEFAULT 'EVENT_ORGANIZER',
    "assigned_by_user_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "event_staff_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "registrations" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "event_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "ticket_code" VARCHAR(24) NOT NULL,
    "ticket_secret" CHAR(32) NOT NULL,
    "status" "registration_status" NOT NULL DEFAULT 'CONFIRMED',
    "registered_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "cancelled_at" TIMESTAMPTZ,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "registrations_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "attendance_records" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "event_id" UUID NOT NULL,
    "registration_id" UUID NOT NULL,
    "checked_in_by_user_id" UUID NOT NULL,
    "method" "checkin_method" NOT NULL,
    "note" VARCHAR(280),
    "checked_in_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "reversed_at" TIMESTAMPTZ,
    "reversed_by_user_id" UUID,
    "reversal_reason" VARCHAR(280),

    CONSTRAINT "attendance_records_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "certificates" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "event_id" UUID NOT NULL,
    "registration_id" UUID NOT NULL,
    "issued_by_user_id" UUID NOT NULL,
    "verification_code" VARCHAR(32) NOT NULL,
    "snapshot_json" JSONB NOT NULL,
    "integrity_seal" CHAR(64) NOT NULL,
    "pdf_storage_key" TEXT,
    "status" "certificate_status" NOT NULL DEFAULT 'PENDING',
    "issued_at" TIMESTAMPTZ,
    "revoked_at" TIMESTAMPTZ,
    "revoked_by_user_id" UUID,
    "revocation_reason_code" "revocation_reason_code",
    "superseded_by_id" UUID,
    "failure_reason" TEXT,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "certificates_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "outbox_events" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "event_type" VARCHAR(64) NOT NULL,
    "aggregate_type" VARCHAR(40) NOT NULL,
    "aggregate_id" UUID NOT NULL,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "payload_json" JSONB NOT NULL,
    "status" "outbox_status" NOT NULL DEFAULT 'PENDING',
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "last_error" TEXT,
    "available_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "dispatched_at" TIMESTAMPTZ,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "outbox_events_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "email_deliveries" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "recipient_email" VARCHAR(320) NOT NULL,
    "template" VARCHAR(64) NOT NULL,
    "status" "email_delivery_status" NOT NULL DEFAULT 'PENDING',
    "provider" VARCHAR(32) NOT NULL DEFAULT 'RESEND',
    "provider_msg_id" VARCHAR(128),
    "attempt_count" INTEGER NOT NULL DEFAULT 0,
    "last_error" TEXT,
    "sent_at" TIMESTAMPTZ,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "email_deliveries_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "audit_logs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "actor_user_id" UUID,
    "actor_role_context" VARCHAR(40) NOT NULL,
    "action" VARCHAR(80) NOT NULL,
    "entity_type" VARCHAR(64) NOT NULL,
    "entity_id" UUID,
    "metadata_json" JSONB NOT NULL DEFAULT '{}',
    "ip_hash" CHAR(64),
    "request_id" VARCHAR(64),
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "audit_logs_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "uq_tenants_slug" ON "tenants"("slug");

-- CreateIndex
CREATE INDEX "idx_tenants_status" ON "tenants"("status");

-- CreateIndex
CREATE INDEX "idx_tenants_allowed_domains_gin" ON "tenants" USING GIN ("allowed_domains");

-- CreateIndex
CREATE UNIQUE INDEX "uq_users_email" ON "users"("email");

-- CreateIndex
CREATE INDEX "idx_auth_accounts_user_id" ON "auth_accounts"("user_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_auth_accounts_provider_account" ON "auth_accounts"("provider_id", "account_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_auth_accounts_user_provider" ON "auth_accounts"("user_id", "provider_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_auth_sessions_token_hash" ON "auth_sessions"("token_hash");

-- CreateIndex
CREATE INDEX "idx_auth_sessions_user_id" ON "auth_sessions"("user_id");

-- CreateIndex
CREATE INDEX "idx_auth_sessions_expires_at" ON "auth_sessions"("expires_at");

-- CreateIndex
CREATE INDEX "idx_auth_verifications_expires_at" ON "auth_verifications"("expires_at");

-- CreateIndex
CREATE INDEX "idx_platform_audit_created" ON "platform_audit_logs"("created_at" DESC);

-- CreateIndex
CREATE UNIQUE INDEX "uq_tenant_invites_token_hash" ON "tenant_invites"("token_hash");

-- CreateIndex
CREATE INDEX "idx_tenant_memberships_user" ON "tenant_memberships"("user_id", "status");

-- CreateIndex
CREATE INDEX "idx_tenant_memberships_tenant_role" ON "tenant_memberships"("tenant_id", "role", "status");

-- CreateIndex
CREATE UNIQUE INDEX "uq_tenant_memberships_tenant_id_id" ON "tenant_memberships"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_tenant_memberships_tenant_user" ON "tenant_memberships"("tenant_id", "user_id");

-- CreateIndex
CREATE INDEX "idx_clubs_tenant_active" ON "clubs"("tenant_id", "is_active", "department_tag");

-- CreateIndex
CREATE UNIQUE INDEX "uq_clubs_tenant_id_id" ON "clubs"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_clubs_tenant_slug" ON "clubs"("tenant_id", "slug");

-- CreateIndex
CREATE INDEX "idx_club_memberships_club_roster" ON "club_memberships"("tenant_id", "club_id", "status", "role");

-- CreateIndex
CREATE UNIQUE INDEX "uq_club_memberships_club_user" ON "club_memberships"("tenant_id", "club_id", "user_id");

-- CreateIndex
CREATE INDEX "idx_events_club" ON "events"("tenant_id", "club_id", "starts_at" DESC);

-- CreateIndex
CREATE UNIQUE INDEX "uq_events_tenant_id_id" ON "events"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_events_tenant_slug" ON "events"("tenant_id", "slug");

-- CreateIndex
CREATE INDEX "idx_event_staff_user" ON "event_staff"("tenant_id", "user_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_event_staff_event_user" ON "event_staff"("tenant_id", "event_id", "user_id");

-- CreateIndex
CREATE INDEX "idx_registrations_user_tickets" ON "registrations"("tenant_id", "user_id", "registered_at" DESC);

-- CreateIndex
CREATE INDEX "idx_registrations_event_roster" ON "registrations"("tenant_id", "event_id", "status", "registered_at");

-- CreateIndex
CREATE UNIQUE INDEX "uq_registrations_tenant_id_id" ON "registrations"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_registrations_tenant_event_id" ON "registrations"("tenant_id", "event_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_registrations_ticket_code" ON "registrations"("tenant_id", "ticket_code");

-- CreateIndex
CREATE INDEX "idx_attendance_event_time" ON "attendance_records"("tenant_id", "event_id", "checked_in_at" DESC);

-- CreateIndex
CREATE UNIQUE INDEX "uq_attendance_tenant_reg" ON "attendance_records"("tenant_id", "registration_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_attendance_tenant_event_reg" ON "attendance_records"("tenant_id", "event_id", "registration_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_certificates_verification_code" ON "certificates"("verification_code");

-- CreateIndex
CREATE INDEX "idx_certificates_event_status" ON "certificates"("tenant_id", "event_id", "status");

-- CreateIndex
CREATE INDEX "idx_certificates_reg" ON "certificates"("tenant_id", "registration_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_certificates_tenant_id_id" ON "certificates"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_certificates_superseded_by" ON "certificates"("tenant_id", "superseded_by_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_outbox_events_idempotency_key" ON "outbox_events"("idempotency_key");

-- CreateIndex
CREATE INDEX "idx_outbox_tenant_created" ON "outbox_events"("tenant_id", "created_at" DESC);

-- CreateIndex
CREATE UNIQUE INDEX "uq_email_deliveries_idempotency_key" ON "email_deliveries"("idempotency_key");

-- CreateIndex
CREATE INDEX "idx_email_deliveries_tenant_status" ON "email_deliveries"("tenant_id", "status", "created_at" DESC);

-- CreateIndex
CREATE INDEX "idx_audit_logs_tenant_time" ON "audit_logs"("tenant_id", "created_at" DESC);

-- CreateIndex
CREATE INDEX "idx_audit_logs_entity" ON "audit_logs"("tenant_id", "entity_type", "entity_id", "created_at" DESC);

-- AddForeignKey
ALTER TABLE "auth_accounts" ADD CONSTRAINT "fk_auth_accounts_user" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "auth_sessions" ADD CONSTRAINT "fk_auth_sessions_user" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "platform_audit_logs" ADD CONSTRAINT "fk_platform_audit_actor" FOREIGN KEY ("actor_user_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "platform_audit_logs" ADD CONSTRAINT "fk_platform_audit_target_tenant" FOREIGN KEY ("target_tenant_id") REFERENCES "tenants"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "tenant_invites" ADD CONSTRAINT "fk_tenant_invites_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "tenant_invites" ADD CONSTRAINT "fk_tenant_invites_creator" FOREIGN KEY ("created_by_user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "tenant_memberships" ADD CONSTRAINT "fk_tenant_memberships_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "tenant_memberships" ADD CONSTRAINT "fk_tenant_memberships_user" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "clubs" ADD CONSTRAINT "fk_clubs_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "club_memberships" ADD CONSTRAINT "fk_club_memberships_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "club_memberships" ADD CONSTRAINT "fk_club_memberships_club" FOREIGN KEY ("tenant_id", "club_id") REFERENCES "clubs"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "club_memberships" ADD CONSTRAINT "fk_club_memberships_member" FOREIGN KEY ("tenant_id", "user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "events" ADD CONSTRAINT "fk_events_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "events" ADD CONSTRAINT "fk_events_club" FOREIGN KEY ("tenant_id", "club_id") REFERENCES "clubs"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "events" ADD CONSTRAINT "fk_events_creator" FOREIGN KEY ("tenant_id", "created_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "event_staff" ADD CONSTRAINT "fk_event_staff_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "event_staff" ADD CONSTRAINT "fk_event_staff_event" FOREIGN KEY ("tenant_id", "event_id") REFERENCES "events"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "event_staff" ADD CONSTRAINT "fk_event_staff_user" FOREIGN KEY ("tenant_id", "user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "event_staff" ADD CONSTRAINT "fk_event_staff_assigner" FOREIGN KEY ("tenant_id", "assigned_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "registrations" ADD CONSTRAINT "fk_registrations_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "registrations" ADD CONSTRAINT "fk_registrations_event" FOREIGN KEY ("tenant_id", "event_id") REFERENCES "events"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "registrations" ADD CONSTRAINT "fk_registrations_user" FOREIGN KEY ("tenant_id", "user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "attendance_records" ADD CONSTRAINT "fk_attendance_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "attendance_records" ADD CONSTRAINT "fk_attendance_registration" FOREIGN KEY ("tenant_id", "event_id", "registration_id") REFERENCES "registrations"("tenant_id", "event_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "attendance_records" ADD CONSTRAINT "fk_attendance_staff" FOREIGN KEY ("tenant_id", "checked_in_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "attendance_records" ADD CONSTRAINT "fk_attendance_reverser" FOREIGN KEY ("tenant_id", "reversed_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "certificates" ADD CONSTRAINT "fk_certificates_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "certificates" ADD CONSTRAINT "fk_certificates_attendance" FOREIGN KEY ("tenant_id", "event_id", "registration_id") REFERENCES "attendance_records"("tenant_id", "event_id", "registration_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "certificates" ADD CONSTRAINT "fk_certificates_issuer" FOREIGN KEY ("tenant_id", "issued_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "certificates" ADD CONSTRAINT "fk_certificates_revoker" FOREIGN KEY ("tenant_id", "revoked_by_user_id") REFERENCES "tenant_memberships"("tenant_id", "user_id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "certificates" ADD CONSTRAINT "fk_certificates_superseded" FOREIGN KEY ("tenant_id", "superseded_by_id") REFERENCES "certificates"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "outbox_events" ADD CONSTRAINT "fk_outbox_events_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "email_deliveries" ADD CONSTRAINT "fk_email_deliveries_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "audit_logs" ADD CONSTRAINT "fk_audit_logs_tenant" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "audit_logs" ADD CONSTRAINT "fk_audit_logs_actor" FOREIGN KEY ("actor_user_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;
