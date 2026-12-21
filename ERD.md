# CampusOS — Entity Relationship Diagram (ERD)

**Document Status:** Phase 1.2 Database Design (Reviewed)  
**Version:** 1.1  
**Related Documents:** [DATABASE-DESIGN.md](./DATABASE-DESIGN.md), [DATA-DICTIONARY.md](./DATA-DICTIONARY.md), [ARCHITECTURE.md](./ARCHITECTURE.md), [PRD.md](./PRD.md)  

---

## 1. Schema Scope Legend

CampusOS partitions **18 relational tables** into two strict security zones:

- **Global / Platform-Level Tables (6 tables):** `tenants`, `users`, `auth_accounts`, `auth_sessions`, `auth_verifications`, `platform_audit_logs`. No `tenant_id` RLS isolation; isolated at the application layer inside `PlatformAdminModule`, `IdentityAuthModule`, and `TenancyModule` (`platformDb`), with `platform_audit_logs` restricted to append-only (`SELECT, INSERT`).
- **Tenant-Scoped Tables (12 tables):** `tenant_invites`, `tenant_memberships`, `clubs`, `club_memberships`, `events`, `event_staff`, `registrations`, `attendance_records`, `certificates`, `outbox_events`, `email_deliveries`, `audit_logs`. Every single tenant-scoped table enforces **`tenant_id uuid NOT NULL`**, **`FORCE ROW LEVEL SECURITY`**, and composite `(tenant_id, ...)` foreign keys.

---

## 2. Complete Entity Relationship Diagram

```mermaid
erDiagram
    %% =========================================================
    %% GLOBAL / PLATFORM-LEVEL TABLES (6)
    %% =========================================================
    TENANTS {
        uuid id PK
        varchar slug UK "Globally unique URL slug"
        varchar name
        text logo_storage_key "Nullable"
        text_arr allowed_domains "Verified auto-join domains"
        boolean auto_join_enabled
        tenant_status status "ACTIVE | SUSPENDED"
        tenant_plan plan "PILOT | PRO | ENTERPRISE"
        jsonb soft_limits
        jsonb settings
        timestamptz created_at
        timestamptz updated_at
    }

    USERS {
        uuid id PK
        varchar email UK "Lowercase canonical"
        boolean email_verified
        varchar full_name
        text avatar_url "Nullable"
        platform_role platform_role "NONE | SUPER_ADMIN"
        timestamptz created_at
        timestamptz updated_at
    }

    AUTH_ACCOUNTS {
        uuid id PK
        uuid user_id FK "-> users.id (CASCADE)"
        varchar provider_id "credential | google"
        varchar account_id
        text password_hash "Argon2id nullable"
        text access_token_enc "Nullable"
        text refresh_token_enc "Nullable"
        timestamptz access_token_expires_at "Nullable"
        text scope "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    AUTH_SESSIONS {
        uuid id PK
        uuid user_id FK "-> users.id (CASCADE)"
        char token_hash UK "SHA-256 session token"
        timestamptz expires_at
        inet ip_address "Nullable"
        varchar user_agent "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    AUTH_VERIFICATIONS {
        uuid id PK
        varchar identifier "Normalized email or state key"
        char token_hash "SHA-256 OTP or token"
        varchar purpose "EMAIL_VERIFY | PASSWORD_RESET | OAUTH_STATE"
        timestamptz expires_at
        timestamptz consumed_at "Nullable"
        timestamptz created_at
    }

    PLATFORM_AUDIT_LOGS {
        uuid id PK
        uuid actor_user_id FK "Nullable -> users.id (SET NULL)"
        varchar actor_role_context "SUPER_ADMIN | SYSTEM"
        uuid target_tenant_id FK "Nullable -> tenants.id (SET NULL)"
        varchar action
        varchar entity_type
        uuid entity_id "Nullable"
        jsonb metadata_json
        char ip_hash "Nullable"
        varchar request_id "Nullable"
        timestamptz created_at
    }

    %% =========================================================
    %% TENANT-SCOPED TABLES (12) — NOT NULL tenant_id + FORCE RLS
    %% =========================================================
    TENANT_INVITES {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT)"
        char token_hash UK "SHA-256 invite token"
        tenant_role target_role "COLLEGE_ADMIN | MEMBER"
        varchar invited_email "Nullable; required for admin invites"
        int max_uses "Nullable"
        int use_count
        timestamptz expires_at
        timestamptz revoked_at "Nullable"
        uuid created_by_user_id FK "-> users.id (RESTRICT)"
        timestamptz created_at
    }

    TENANT_MEMBERSHIPS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT); UK(tenant_id,id)"
        uuid user_id FK "-> users.id (RESTRICT); UK(tenant_id,user_id)"
        tenant_role role "COLLEGE_ADMIN | MEMBER"
        membership_status status "ACTIVE | SUSPENDED"
        enrollment_source enrolled_via "DOMAIN_AUTO | INVITE_LINK | ADMIN_PROVISIONED"
        timestamptz joined_at
        timestamptz updated_at
    }

    CLUBS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT); UK(tenant_id,id)"
        varchar slug "UK(tenant_id,slug)"
        varchar name
        varchar department_tag "Nullable MVP tag"
        text description "Nullable"
        text logo_storage_key "Nullable"
        varchar contact_email "Nullable"
        club_join_policy join_policy "OPEN"
        boolean is_active
        timestamptz created_at
        timestamptz updated_at
    }

    CLUB_MEMBERSHIPS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id & clubs & tenant_memberships"
        uuid club_id FK "Composite -> clubs(tenant_id,id) (CASCADE)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        club_role role "CLUB_ADMIN | EVENT_ORGANIZER | MEMBER"
        club_membership_status status "ACTIVE | REMOVED"
        timestamptz joined_at
        timestamptz updated_at
    }

    EVENTS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT); UK(tenant_id,id)"
        uuid club_id FK "Composite -> clubs(tenant_id,id) (RESTRICT)"
        uuid created_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        varchar slug "UK(tenant_id,slug)"
        varchar title
        text description_md
        event_category category
        varchar venue "Nullable"
        text online_url "Nullable"
        text banner_storage_key "Nullable"
        event_visibility visibility "COLLEGE_WIDE | CLUB_MEMBERS_ONLY"
        event_status status "DRAFT | PUBLISHED | CANCELLED | COMPLETED"
        int capacity "Nullable; >= registered_count"
        int registered_count
        int checked_in_count
        timestamptz registration_opens_at "Nullable"
        timestamptz registration_closes_at "Nullable"
        timestamptz starts_at
        timestamptz ends_at
        varchar timezone
        varchar signatory_name "Nullable"
        varchar signatory_title "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    EVENT_STAFF {
        uuid id PK
        uuid tenant_id FK "-> tenants.id & events & tenant_memberships"
        uuid event_id FK "Composite -> events(tenant_id,id) (CASCADE)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        event_staff_role role "EVENT_ORGANIZER"
        uuid assigned_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        timestamptz created_at
    }

    REGISTRATIONS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id & events & tenant_memberships"
        uuid event_id FK "Composite -> events(tenant_id,id); UK(tenant_id,event_id,id)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        varchar ticket_code "UK(tenant_id,ticket_code)"
        char ticket_secret "32-char CSPRNG HMAC key"
        registration_status status "CONFIRMED | CANCELLED"
        timestamptz registered_at
        timestamptz cancelled_at "Nullable"
        timestamptz updated_at
    }

    ATTENDANCE_RECORDS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id & registrations & tenant_memberships"
        uuid event_id FK "Composite -> registrations(tenant_id,event_id,id) (RESTRICT)"
        uuid registration_id FK "UK(tenant_id,registration_id); UK(tenant_id,event_id,registration_id)"
        uuid checked_in_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        checkin_method method "QR_SCAN | MANUAL"
        varchar note "Nullable"
        timestamptz checked_in_at
        timestamptz reversed_at "Nullable; NULL=active"
        uuid reversed_by_user_id FK "Nullable; composite -> tenant_memberships (RESTRICT)"
        varchar reversal_reason "Nullable; required when reversed"
    }

    CERTIFICATES {
        uuid id PK
        uuid tenant_id FK "-> tenants.id & attendance & tenant_memberships"
        uuid event_id FK "Composite -> attendance_records(tenant_id,event_id,registration_id)"
        uuid registration_id FK "Partial UK active cert per registration"
        uuid issued_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id) (RESTRICT)"
        varchar verification_code UK "128-bit Crockford Base32"
        jsonb snapshot_json "Frozen issued credential facts"
        char integrity_seal "64-char HMAC-SHA256 hex"
        text pdf_storage_key "Nullable until ISSUED"
        certificate_status status "PENDING | ISSUED | REVOKED | FAILED"
        timestamptz issued_at "Nullable"
        timestamptz revoked_at "Nullable"
        uuid revoked_by_user_id FK "Nullable; composite -> tenant_memberships (RESTRICT)"
        revocation_reason_code revocation_reason_code "Nullable"
        uuid superseded_by_id FK "Nullable; composite -> certificates(tenant_id,id) (RESTRICT)"
        text failure_reason "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    OUTBOX_EVENTS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT)"
        varchar event_type
        varchar aggregate_type "REGISTRATION | CERTIFICATE"
        uuid aggregate_id
        varchar idempotency_key UK
        jsonb payload_json
        outbox_status status "PENDING | DISPATCHED | DEAD"
        int attempts
        text last_error "Nullable"
        timestamptz available_at
        timestamptz dispatched_at "Nullable"
        timestamptz created_at
    }

    EMAIL_DELIVERIES {
        uuid id PK
        uuid tenant_id FK "-> tenants.id (RESTRICT)"
        varchar idempotency_key UK
        varchar recipient_email
        varchar template
        email_delivery_status status "PENDING | SENT | FAILED"
        varchar provider "RESEND | SMTP_LOCAL"
        varchar provider_msg_id "Nullable"
        int attempt_count
        text last_error "Nullable"
        timestamptz sent_at "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    AUDIT_LOGS {
        uuid id PK
        uuid tenant_id FK "NOT NULL -> tenants.id (RESTRICT)"
        uuid actor_user_id FK "Nullable -> users.id (SET NULL)"
        varchar actor_role_context
        varchar action
        varchar entity_type
        uuid entity_id "Nullable"
        jsonb metadata_json
        char ip_hash "Nullable"
        varchar request_id "Nullable"
        timestamptz created_at
    }

    %% =========================================================
    %% RELATIONSHIPS
    %% =========================================================
    USERS ||--o{ AUTH_ACCOUNTS : "authenticates_via"
    USERS ||--o{ AUTH_SESSIONS : "holds"
    USERS ||--o{ TENANT_MEMBERSHIPS : "enrolls_in"
    USERS ||--o{ TENANT_INVITES : "creates"
    USERS ||--o{ AUDIT_LOGS : "acts_in"
    USERS ||--o{ PLATFORM_AUDIT_LOGS : "operates_in"

    TENANTS ||--o{ PLATFORM_AUDIT_LOGS : "targeted_by"
    TENANTS ||--o{ TENANT_INVITES : "issues"
    TENANTS ||--o{ TENANT_MEMBERSHIPS : "contains"
    TENANTS ||--o{ CLUBS : "hosts"
    TENANTS ||--o{ CLUB_MEMBERSHIPS : "scopes"
    TENANTS ||--o{ EVENTS : "owns"
    TENANTS ||--o{ EVENT_STAFF : "scopes"
    TENANTS ||--o{ REGISTRATIONS : "scopes"
    TENANTS ||--o{ ATTENDANCE_RECORDS : "scopes"
    TENANTS ||--o{ CERTIFICATES : "scopes"
    TENANTS ||--o{ OUTBOX_EVENTS : "queues"
    TENANTS ||--o{ EMAIL_DELIVERIES : "dispatches"
    TENANTS ||--o{ AUDIT_LOGS : "records"

    TENANT_MEMBERSHIPS ||--o{ CLUB_MEMBERSHIPS : "member_of (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ EVENTS : "creates (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ EVENT_STAFF : "staffed_or_assigned_by (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ REGISTRATIONS : "registers (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ ATTENDANCE_RECORDS : "checks_in (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ CERTIFICATES : "issues_or_revokes (tenant_id,user_id)"

    CLUBS ||--o{ CLUB_MEMBERSHIPS : "has (tenant_id,club_id)"
    CLUBS ||--o{ EVENTS : "sponsors (tenant_id,club_id)"

    EVENTS ||--o{ EVENT_STAFF : "staffed_by (tenant_id,event_id)"
    EVENTS ||--o{ REGISTRATIONS : "receives (tenant_id,event_id)"

    REGISTRATIONS ||--o| ATTENDANCE_RECORDS : "checked_in_as (tenant_id,event_id,registration_id)"
    ATTENDANCE_RECORDS ||--o{ CERTIFICATES : "qualifies_for (tenant_id,event_id,registration_id)"
    CERTIFICATES ||--o| CERTIFICATES : "superseded_by (tenant_id,superseded_by_id)"
```

---

## 3. Composite Foreign-Key Isolation Chain

Every tenant-scoped child relation enforces **structural same-tenant and same-event consistency** directly in PostgreSQL, using `ON DELETE RESTRICT` wherever historical integrity or non-null `tenant_id` protection is required:

| Child Table | Composite Foreign Key Columns | Referenced Target Key | Delete Rule | Cross-Tenant / Integrity Bug Prevented |
| :--- | :--- | :--- | :--- | :--- |
| `club_memberships` | `(tenant_id, club_id)` | `clubs(tenant_id, id)` | `CASCADE` | Prevents joining another tenant's club; only clubs with 0 events can cascade (clubs with events are blocked by `events -> clubs RESTRICT`). |
| `club_memberships` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Prevents adding non-members; keeps roster audit intact (use `status = 'REMOVED'` / `'SUSPENDED'`). |
| `events` | `(tenant_id, club_id)` | `clubs(tenant_id, id)` | `RESTRICT` | Prevents attributing an event to another tenant's club or deleting clubs with events. |
| `events` | `(tenant_id, created_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Prevents external users from owning events inside a tenant. |
| `event_staff` | `(tenant_id, event_id)` | `events(tenant_id, id)` | `CASCADE` | Prevents assigning staff to another tenant's event; draft event deletion cleans staff. |
| `event_staff` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Prevents assigning an external user as event staff. |
| `event_staff` | `(tenant_id, assigned_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Ensures delegator belongs to the tenant. |
| `registrations` | `(tenant_id, event_id)` | `events(tenant_id, id)` | `RESTRICT` | Prevents registering into another tenant's event. |
| `registrations` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Prevents non-tenant students from reserving seats. |
| `attendance_records` | `(tenant_id, event_id, registration_id)` | `registrations(tenant_id, event_id, id)` | `RESTRICT` | Prevents scanning/checking in a ticket from Event A under Event B or Tenant B. |
| `attendance_records` | `(tenant_id, checked_in_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Ensures gate staff belong to the tenant. |
| `attendance_records` | `(tenant_id, reversed_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Ensures staff reversing attendance belong to the tenant; preserves history (soft reversal only). |
| `certificates` | `(tenant_id, event_id, registration_id)` | `attendance_records(tenant_id, event_id, registration_id)` | `RESTRICT` | Physically enforces `FR-CERT-01`: no certificate without verified attendance for that exact tenant and event. |
| `certificates` | `(tenant_id, issued_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Ensures issuer belongs to the tenant. |
| `certificates` | `(tenant_id, revoked_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | `RESTRICT` | Ensures revoker belongs to the tenant. |
| `certificates` | `(tenant_id, superseded_by_id)` | `certificates(tenant_id, id)` | `RESTRICT` | Prevents cross-tenant superseding chains and **prevents standard `ON DELETE SET NULL` from attempting to null `tenant_id`**. |

---

## 4. Key Schema Separation & Lifecycle Notes

- **Tenant vs. Pre-Tenant Email Separation:** `email_deliveries` stays strictly tenant-scoped (`tenant_id NOT NULL`), while pre-tenant authentication OTP delivery (`EMAIL_VERIFY`, `PASSWORD_RESET`) uses `auth_verifications` + provider `Idempotency-Key` headers.
- **Attendance Soft Reversal, Issuance & Cancellation Lock Protocol:** `attendance_records` rows are never hard-deleted (`DELETE` revoked from `campusos_app`). Reversal sets `reversed_at`, `reversed_by_user_id`, and `reversal_reason`, decrements `events.checked_in_count` once, blocks new certificate issuance, and is final for MVP (`409 ATTENDANCE_REVERSED`). Active certificates (`PENDING`/`ISSUED`) must be revoked first (or atomically with reversal by a `CLUB_ADMIN`/`COLLEGE_ADMIN`), preserving `fk_certificates_attendance ON DELETE RESTRICT`. A `registrations` row with active attendance (`reversed_at IS NULL`) cannot be cancelled directly (`409 CHECKED_IN_CANNOT_CANCEL`). Check-in, reversal, cancellation, and certificate issuance all serialize inside `withTenantTx` using the same lock order: `events FOR UPDATE -> registrations FOR UPDATE -> attendance_records FOR UPDATE -> certificates FOR UPDATE`. Worker finalization updates strictly `WHERE status = 'PENDING'`, so a revoked certificate can never revert to `ISSUED`.
