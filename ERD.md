# CampusOS — Entity Relationship Diagram (ERD)

**Document Status:** Phase 1.2 Database Design  
**Version:** 1.0  
**Related Documents:** [DATABASE-DESIGN.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/DATABASE-DESIGN.md), [DATA-DICTIONARY.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/DATA-DICTIONARY.md), [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md)  

---

## 1. Schema Scope Legend

CampusOS partitions **17 relational tables** into two strict security zones:

- **Global / Platform-Level Tables (5 tables):** `tenants`, `users`, `auth_accounts`, `auth_sessions`, `auth_verifications`. No `tenant_id` discriminator; managed by `PlatformAdminModule`, `IdentityAuthModule`, and `TenancyModule` (slug/domain resolution).
- **Tenant-Scoped Tables (12 tables):** `tenant_invites`, `tenant_memberships`, `clubs`, `club_memberships`, `events`, `event_staff`, `registrations`, `attendance_records`, `certificates`, `outbox_events`, `email_deliveries`, `audit_logs`. Every table enforces `FORCE ROW LEVEL SECURITY` scoped by `tenant_id` and uses composite `(tenant_id, ...)` foreign keys to make cross-tenant links impossible at the PostgreSQL constraint layer.

---

## 2. Complete Entity Relationship Diagram

```mermaid
erDiagram
    %% =========================================================
    %% GLOBAL / PLATFORM-LEVEL TABLES (5)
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
        uuid user_id FK "-> users.id"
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
        uuid user_id FK "-> users.id"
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

    %% =========================================================
    %% TENANT-SCOPED TABLES (12) — FORCE RLS ON tenant_id
    %% =========================================================
    TENANT_INVITES {
        uuid id PK
        uuid tenant_id FK "-> tenants.id"
        char token_hash UK "SHA-256 invite token"
        tenant_role target_role "COLLEGE_ADMIN | MEMBER"
        varchar invited_email "Nullable; pinned for admin invites"
        int max_uses "Nullable"
        int use_count
        timestamptz expires_at
        timestamptz revoked_at "Nullable"
        uuid created_by_user_id FK "-> users.id"
        timestamptz created_at
    }

    TENANT_MEMBERSHIPS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id; UK(tenant_id,id)"
        uuid user_id FK "-> users.id; UK(tenant_id,user_id)"
        tenant_role role "COLLEGE_ADMIN | MEMBER"
        membership_status status "ACTIVE | SUSPENDED"
        enrollment_source enrolled_via "DOMAIN_AUTO | INVITE_LINK | ADMIN_PROVISIONED"
        timestamptz joined_at
        timestamptz updated_at
    }

    CLUBS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id; UK(tenant_id,id)"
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
        uuid tenant_id FK "-> clubs & tenant_memberships"
        uuid club_id FK "Composite -> clubs(tenant_id,id)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        club_role role "CLUB_ADMIN | EVENT_ORGANIZER | MEMBER"
        club_membership_status status "ACTIVE | REMOVED"
        timestamptz joined_at
        timestamptz updated_at
    }

    EVENTS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id; UK(tenant_id,id)"
        uuid club_id FK "Composite -> clubs(tenant_id,id)"
        uuid created_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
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
        uuid tenant_id FK "Composite -> events & tenant_memberships"
        uuid event_id FK "Composite -> events(tenant_id,id)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        event_staff_role role "EVENT_ORGANIZER"
        uuid assigned_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        timestamptz created_at
    }

    REGISTRATIONS {
        uuid id PK
        uuid tenant_id FK "Composite -> events & tenant_memberships"
        uuid event_id FK "Composite -> events(tenant_id,id); UK(tenant_id,event_id,id)"
        uuid user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        varchar ticket_code "UK(tenant_id,ticket_code)"
        char ticket_secret "32-char CSPRNG HMAC key"
        registration_status status "CONFIRMED | CANCELLED"
        timestamptz registered_at
        timestamptz cancelled_at "Nullable"
        timestamptz updated_at
    }

    ATTENDANCE_RECORDS {
        uuid id PK
        uuid tenant_id FK "Composite -> registrations & tenant_memberships"
        uuid event_id FK "Composite -> registrations(tenant_id,event_id,id)"
        uuid registration_id FK "UK(tenant_id,registration_id); UK(tenant_id,event_id,registration_id)"
        uuid checked_in_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        checkin_method method "QR_SCAN | MANUAL"
        varchar note "Nullable"
        timestamptz checked_in_at
    }

    CERTIFICATES {
        uuid id PK
        uuid tenant_id FK "Composite -> attendance_records & tenant_memberships"
        uuid event_id FK "Composite -> attendance_records(tenant_id,event_id,registration_id)"
        uuid registration_id FK "Partial UK active cert per registration"
        uuid issued_by_user_id FK "Composite -> tenant_memberships(tenant_id,user_id)"
        varchar verification_code UK "128-bit Crockford Base32"
        jsonb snapshot_json "Frozen issued credential facts"
        char integrity_seal "64-char HMAC-SHA256 hex"
        text pdf_storage_key "Nullable until ISSUED"
        certificate_status status "PENDING | ISSUED | REVOKED | FAILED"
        timestamptz issued_at "Nullable"
        timestamptz revoked_at "Nullable"
        uuid revoked_by_user_id FK "Nullable; composite -> tenant_memberships"
        revocation_reason_code revocation_reason_code "Nullable"
        uuid superseded_by_id FK "Nullable; composite -> certificates(tenant_id,id)"
        text failure_reason "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    OUTBOX_EVENTS {
        uuid id PK
        uuid tenant_id FK "-> tenants.id"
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
        uuid tenant_id FK "-> tenants.id"
        varchar idempotency_key UK
        varchar recipient_email
        varchar template
        email_delivery_status status "PENDING | SENT | FAILED"
        varchar provider "RESEND"
        varchar provider_msg_id "Nullable"
        int attempt_count
        text last_error "Nullable"
        timestamptz sent_at "Nullable"
        timestamptz created_at
        timestamptz updated_at
    }

    AUDIT_LOGS {
        uuid id PK
        uuid tenant_id FK "Nullable ONLY for global Super Admin events"
        uuid actor_user_id FK "Nullable -> users.id"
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

    TENANTS ||--o{ TENANT_INVITES : "issues"
    TENANTS ||--o{ TENANT_MEMBERSHIPS : "contains"
    TENANTS ||--o{ CLUBS : "hosts"
    TENANTS ||--o{ EVENTS : "owns"
    TENANTS ||--o{ OUTBOX_EVENTS : "queues"
    TENANTS ||--o{ EMAIL_DELIVERIES : "dispatches"
    TENANTS ||--o{ AUDIT_LOGS : "scopes"

    TENANT_MEMBERSHIPS ||--o{ CLUB_MEMBERSHIPS : "member_of (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ EVENTS : "creates (tenant_id,user_id)"
    TENANT_MEMBERSHIPS ||--o{ EVENT_STAFF : "staffs (tenant_id,user_id)"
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

Every tenant-scoped child relation enforces **structural same-tenant and same-event consistency** directly in PostgreSQL:

| Child Table | Composite Foreign Key Columns | Referenced Target Key | Cross-Tenant / Cross-Resource Bug Prevented |
| :--- | :--- | :--- | :--- |
| `club_memberships` | `(tenant_id, club_id)` | `clubs(tenant_id, id)` | Prevents joining a club from another tenant. |
| `club_memberships` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | Prevents adding a user who is not enrolled in that tenant. |
| `events` | `(tenant_id, club_id)` | `clubs(tenant_id, id)` | Prevents attributing an event to another tenant's club. |
| `events` | `(tenant_id, created_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | Prevents external users from owning events inside a tenant. |
| `event_staff` | `(tenant_id, event_id)` | `events(tenant_id, id)` | Prevents assigning staff to another tenant's event. |
| `event_staff` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | Prevents assigning an external user as event staff. |
| `registrations` | `(tenant_id, event_id)` | `events(tenant_id, id)` | Prevents registering into another tenant's event. |
| `registrations` | `(tenant_id, user_id)` | `tenant_memberships(tenant_id, user_id)` | Prevents non-tenant students from reserving seats. |
| `attendance_records` | `(tenant_id, event_id, registration_id)` | `registrations(tenant_id, event_id, id)` | Prevents scanning/checking in a ticket from Event A under Event B or Tenant B. |
| `attendance_records` | `(tenant_id, checked_in_by_user_id)` | `tenant_memberships(tenant_id, user_id)` | Ensures gate staff belong to the tenant. |
| `certificates` | `(tenant_id, event_id, registration_id)` | `attendance_records(tenant_id, event_id, registration_id)` | Physically enforces `FR-CERT-01`: no certificate without verified attendance for that exact tenant and event. |
| `certificates` | `(tenant_id, superseded_by_id)` | `certificates(tenant_id, id)` | Prevents certificate replacement chains from crossing tenant boundaries. |
