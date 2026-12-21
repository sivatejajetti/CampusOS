# CampusOS — PostgreSQL Data Dictionary

**Document Status:** Phase 1.2 Database Design  
**Version:** 1.0  
**Related Documents:** [DATABASE-DESIGN.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/DATABASE-DESIGN.md), [ERD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ERD.md), [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md)  

---

## 1. Conventions & Shared Types

- **Primary Keys:** Every table uses `id uuid NOT NULL DEFAULT gen_random_uuid()` as its primary key (`PK`). Using PostgreSQL 16 built-in `gen_random_uuid()` avoids external extension dependencies (`uuid-ossp`) and prevents ID enumeration.
- **Timestamps:** All timestamps use `timestamptz` (UTC stored; formatted per event/tenant timezone in presentation). Tables with mutable state include `created_at` (`DEFAULT now()`) and `updated_at` (`DEFAULT now()`, updated transactionally by ORM/app).
- **Email Normalization:** All stored emails use `varchar(320)` paired with `CHECK (email = lower(btrim(email)))` rather than relying on the `citext` extension.
- **Tenant Isolation:** Every tenant-scoped table carries `tenant_id uuid NOT NULL` (except `audit_logs.tenant_id`, which is nullable strictly for rare global Super Admin events and hidden from tenant queries via RLS), `FORCE ROW LEVEL SECURITY`, and composite `(tenant_id, ...)` keys.

---

## 2. PostgreSQL Enum Types Catalog

| Enum Name | Values (MVP v1.0) | Future Additive Evolution |
| :--- | :--- | :--- |
| `tenant_status` | `'ACTIVE'`, `'SUSPENDED'` | — |
| `tenant_plan` | `'PILOT'`, `'PRO'`, `'ENTERPRISE'` | — |
| `platform_role` | `'NONE'`, `'SUPER_ADMIN'` | — |
| `tenant_role` | `'COLLEGE_ADMIN'`, `'MEMBER'` | `'MEMBER'` represents `Student` base role in PRD |
| `membership_status` | `'ACTIVE'`, `'SUSPENDED'` | — |
| `enrollment_source` | `'DOMAIN_AUTO'`, `'INVITE_LINK'`, `'ADMIN_PROVISIONED'` | — |
| `club_join_policy` | `'OPEN'` | Add `'APPROVAL_REQUIRED'` in MVP+1 |
| `club_role` | `'CLUB_ADMIN'`, `'EVENT_ORGANIZER'`, `'MEMBER'` | — |
| `club_membership_status` | `'ACTIVE'`, `'REMOVED'` | Add `'PENDING'`, `'REJECTED'` in MVP+1 |
| `event_category` | `'WORKSHOP'`, `'HACKATHON'`, `'SEMINAR'`, `'CULTURAL'`, `'COMPETITION'`, `'OTHER'` | — |
| `event_visibility` | `'COLLEGE_WIDE'`, `'CLUB_MEMBERS_ONLY'` | Add `'PUBLIC_CROSS_CAMPUS'` in Phase 3 |
| `event_status` | `'DRAFT'`, `'PUBLISHED'`, `'CANCELLED'`, `'COMPLETED'` | — |
| `event_staff_role` | `'EVENT_ORGANIZER'` | Add `'CHECKIN_VOLUNTEER'` if finer gate role needed |
| `registration_status` | `'CONFIRMED'`, `'CANCELLED'` | Add `'WAITLISTED'` in Phase 2 |
| `checkin_method` | `'QR_SCAN'`, `'MANUAL'` | Add `'OFFLINE_SYNC'` in Phase 2 |
| `certificate_status` | `'PENDING'`, `'ISSUED'`, `'REVOKED'`, `'FAILED'` | — |
| `revocation_reason_code` | `'ATTENDANCE_INVALIDATED'`, `'MISCONDUCT'`, `'ISSUED_IN_ERROR'` | — |
| `outbox_status` | `'PENDING'`, `'DISPATCHED'`, `'DEAD'` | — |
| `email_delivery_status` | `'PENDING'`, `'SENT'`, `'FAILED'` | — |

---

## 3. Global / Platform-Level Tables (5 Tables)

### 3.1 `tenants`
Root institutional registry representing each college customer. **Global table (no RLS; guarded by `PlatformAdminModule` and public non-PII tenant shell lookup).**

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `slug` | `varchar(64)` | No | — | Unique URL slug (`app.campusos.app/{slug}`). `CHECK (slug ~ '^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$')`. |
| `name` | `varchar(160)` | No | — | Official institution display name. |
| `logo_storage_key` | `text` | Yes | `NULL` | Cloudflare R2 object key in `campusos-assets`. |
| `allowed_domains` | `text[]` | No | `'{}'` | Verified lowercase email domains eligible for auto-join (e.g., `{'oakridge.edu'}`). |
| `auto_join_enabled` | `boolean` | No | `true` | Enables/disables verified domain self-enrollment. |
| `status` | `tenant_status` | No | `'ACTIVE'` | Blocks tenant logins/mutations when `'SUSPENDED'`. |
| `plan` | `tenant_plan` | No | `'PILOT'` | Commercial tier. |
| `soft_limits` | `jsonb` | No | `'{}'` | Soft quota configuration (e.g., `maxClubs`, `maxEventsPerMonth`). |
| `settings` | `jsonb` | No | `'{}'` | Branding theme color, tagline, default timezone. |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last update timestamp. |

- **Unique Constraints:** `uq_tenants_slug (slug)`
- **Indexes:** `idx_tenants_status (status)` (Super Admin filtering); `idx_tenants_allowed_domains_gin USING GIN (allowed_domains)` (domain discovery lookup).

---

### 3.2 `users`
Canonical human identity across CampusOS (supports multi-context roles within a college and platform operators). **Global table.**

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `email` | `varchar(320)` | No | — | Canonical email. `CHECK (email = lower(btrim(email)))`. |
| `email_verified` | `boolean` | No | `false` | Gate for domain auto-enrollment and safe OAuth linking. |
| `full_name` | `varchar(120)` | No | — | Display name printed on tickets and certificates. |
| `avatar_url` | `text` | Yes | `NULL` | Optional OAuth or uploaded profile avatar URL. |
| `platform_role` | `platform_role` | No | `'NONE'` | `'SUPER_ADMIN'` strictly for CampusOS platform operators. |
| `created_at` | `timestamptz` | No | `now()` | Account creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last profile/verification update. |

- **Unique Constraints:** `uq_users_email (email)`
- **Indexes:** `idx_users_platform_super_admin (id) WHERE platform_role = 'SUPER_ADMIN'` (partial index for fast operator checks).

---

### 3.3 `auth_accounts`
Credential passwords and linked OAuth providers managed by Better Auth inside `IdentityAuthModule`. **Global table.**

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `user_id` | `uuid` | No | — | `FK -> users(id) ON DELETE CASCADE`. |
| `provider_id` | `varchar(64)` | No | — | `'credential'` or `'google'`. |
| `account_id` | `varchar(255)` | No | — | Provider subject ID (`sub` for Google; `user_id` string for credential). |
| `password_hash` | `text` | Yes | `NULL` | Argon2id password hash (`NULL` for OAuth-only accounts). |
| `access_token_enc` | `text` | Yes | `NULL` | Encrypted OAuth access token (if stored). |
| `refresh_token_enc` | `text` | Yes | `NULL` | Encrypted OAuth refresh token (if stored). |
| `access_token_expires_at` | `timestamptz` | Yes | `NULL` | OAuth token expiry timestamp. |
| `scope` | `text` | Yes | `NULL` | OAuth scopes granted. |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last update timestamp. |

- **Unique Constraints:** `uq_auth_accounts_provider_account (provider_id, account_id)`, `uq_auth_accounts_user_provider (user_id, provider_id)`.
- **Indexes:** `idx_auth_accounts_user_id (user_id)`.

---

### 3.4 `auth_sessions`
Persistent authentication session records (mirrored in Redis for sub-ms verification). **Global table.**

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `user_id` | `uuid` | No | — | `FK -> users(id) ON DELETE CASCADE`. |
| `token_hash` | `char(64)` | No | — | SHA-256 hex digest of cookie session token. |
| `expires_at` | `timestamptz` | No | — | Session expiration timestamp. |
| `ip_address` | `inet` | Yes | `NULL` | Client IP recorded at session creation. |
| `user_agent` | `varchar(512)` | Yes | `NULL` | Browser/device user-agent metadata. |
| `created_at` | `timestamptz` | No | `now()` | Login timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last session refresh timestamp. |

- **Unique Constraints:** `uq_auth_sessions_token_hash (token_hash)`
- **Indexes:** `idx_auth_sessions_user_id (user_id)`, `idx_auth_sessions_expires_at (expires_at)` (expired session cleanup job).

---

### 3.5 `auth_verifications`
Short-lived hashed OTPs, email verification tokens, password-reset tokens, and OAuth PKCE states. **Global table.**

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `identifier` | `varchar(320)` | No | — | Normalized email or OAuth state key. |
| `token_hash` | `char(64)` | No | — | SHA-256 hash of OTP or verification token. |
| `purpose` | `varchar(64)` | No | — | `'EMAIL_VERIFY'`, `'PASSWORD_RESET'`, or `'OAUTH_STATE'`. |
| `expires_at` | `timestamptz` | No | — | Short TTL expiry (e.g., 15 minutes). |
| `consumed_at` | `timestamptz` | Yes | `NULL` | Timestamp when redeemed (prevents replay). |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |

- **Indexes:** `idx_auth_verifications_lookup (identifier, purpose, expires_at) WHERE consumed_at IS NULL`, `idx_auth_verifications_expires_at (expires_at)`.

---

## 4. Tenant-Scoped Tables (12 Tables — `FORCE ROW LEVEL SECURITY`)

> All tables in Section 4 enforce PostgreSQL RLS using `tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid` (with `audit_logs` additionally requiring `tenant_id IS NOT NULL` for tenant queries).

### 4.1 `tenant_invites`
Tenant-scoped invitations for initial College Admins and non-`.edu` student enrollment links.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `token_hash` | `char(64)` | No | — | SHA-256 hash of secret URL invite token. |
| `target_role` | `tenant_role` | No | `'MEMBER'` | Role granted on acceptance (`'COLLEGE_ADMIN'` or `'MEMBER'`). |
| `invited_email` | `varchar(320)` | Yes | `NULL` | Optional pinned email (`CHECK (invited_email IS NULL OR invited_email = lower(btrim(invited_email)))`). Required for `'COLLEGE_ADMIN'` invites (`CHECK (target_role <> 'COLLEGE_ADMIN' OR invited_email IS NOT NULL)`). |
| `max_uses` | `integer` | Yes | `NULL` | Max redemptions (`1` for admin invites; `NULL` or `N` for campus links). |
| `use_count` | `integer` | No | `0` | Atomic counter of redemptions. `CHECK (use_count >= 0 AND (max_uses IS NULL OR use_count <= max_uses))`. |
| `expires_at` | `timestamptz` | No | — | Invite expiration timestamp. |
| `revoked_at` | `timestamptz` | Yes | `NULL` | Admin revocation timestamp. |
| `created_by_user_id` | `uuid` | No | — | `FK -> users(id) ON DELETE RESTRICT` (allows Super Admin creation before any tenant member exists). |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |

- **Unique Constraints:** `uq_tenant_invites_token_hash (token_hash)`
- **Indexes:** `idx_tenant_invites_active (tenant_id, expires_at) WHERE revoked_at IS NULL`

---

### 4.2 `tenant_memberships`
Binds a global user to a college tenant with their institutional role (`COLLEGE_ADMIN` or `MEMBER` [Student]).

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `user_id` | `uuid` | No | — | `FK -> users(id) ON DELETE RESTRICT`. |
| `role` | `tenant_role` | No | `'MEMBER'` | `'COLLEGE_ADMIN'` or `'MEMBER'` (Student). |
| `status` | `membership_status` | No | `'ACTIVE'` | `'ACTIVE'` or `'SUSPENDED'`. |
| `enrolled_via` | `enrollment_source` | No | — | `'DOMAIN_AUTO'`, `'INVITE_LINK'`, or `'ADMIN_PROVISIONED'`. |
| `joined_at` | `timestamptz` | No | `now()` | Enrollment timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last role/status change. |

- **Unique Constraints:** `uq_tenant_memberships_tenant_id_id (tenant_id, id)`, `uq_tenant_memberships_tenant_user (tenant_id, user_id)` *(serves as composite FK target ensuring all club/event/registration rows belong to an enrolled member of the same tenant)*.
- **Indexes:** `idx_tenant_memberships_user (user_id, status)`, `idx_tenant_memberships_tenant_role (tenant_id, role, status)`.

---

### 4.3 `clubs`
Student clubs and departmental societies within a tenant.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `slug` | `varchar(80)` | No | — | Per-tenant club URL slug. `CHECK (slug ~ '^[a-z0-9][a-z0-9-]{1,78}[a-z0-9]$')`. |
| `name` | `varchar(120)` | No | — | Club display name. |
| `department_tag` | `varchar(80)` | Yes | `NULL` | Flat MVP department grouping (e.g., `'Computer Science'`). |
| `description` | `text` | Yes | `NULL` | Club bio/overview. |
| `logo_storage_key` | `text` | Yes | `NULL` | R2 object key for club emblem. |
| `contact_email` | `varchar(320)` | Yes | `NULL` | Public club contact email. |
| `join_policy` | `club_join_policy` | No | `'OPEN'` | `'OPEN'` in MVP (`'APPROVAL_REQUIRED'` in MVP+1). |
| `is_active` | `boolean` | No | `true` | Soft archival toggle without breaking historical events. |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last update timestamp. |

- **Unique Constraints:** `uq_clubs_tenant_id_id (tenant_id, id)` *(composite FK target)*, `uq_clubs_tenant_slug (tenant_id, slug)`.
- **Indexes:** `idx_clubs_tenant_active (tenant_id, is_active, department_tag)`.

---

### 4.4 `club_memberships`
Club roster and club-scoped RBAC (`CLUB_ADMIN`, `EVENT_ORGANIZER`, `MEMBER`).

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | Tenant discriminator. |
| `club_id` | `uuid` | No | — | Sponsoring club ID. |
| `user_id` | `uuid` | No | — | Tenant member user ID. |
| `role` | `club_role` | No | `'MEMBER'` | `'CLUB_ADMIN'`, `'EVENT_ORGANIZER'`, or `'MEMBER'`. |
| `status` | `club_membership_status` | No | `'ACTIVE'` | `'ACTIVE'` or `'REMOVED'`. |
| `joined_at` | `timestamptz` | No | `now()` | Initial join timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last role or removal update. |

- **Composite Foreign Keys:**
  - `fk_club_memberships_club`: `(tenant_id, club_id) -> clubs(tenant_id, id) ON DELETE CASCADE`
  - `fk_club_memberships_member`: `(tenant_id, user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE CASCADE`
- **Unique Constraints:** `uq_club_memberships_club_user (tenant_id, club_id, user_id)`.
- **Indexes:** `idx_club_memberships_user_active (tenant_id, user_id, role) WHERE status = 'ACTIVE'`, `idx_club_memberships_club_roster (tenant_id, club_id, status, role)`.

---

### 4.5 `events`
Campus events with atomic seat and check-in counters.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `club_id` | `uuid` | No | — | Owning club ID. |
| `created_by_user_id` | `uuid` | No | — | Author user ID. |
| `slug` | `varchar(100)` | No | — | Unique per-tenant URL slug. |
| `title` | `varchar(160)` | No | — | Event headline. |
| `description_md` | `text` | No | — | Markdown event description. |
| `category` | `event_category` | No | — | `'WORKSHOP'`, `'HACKATHON'`, `'SEMINAR'`, `'CULTURAL'`, `'COMPETITION'`, `'OTHER'`. |
| `venue` | `varchar(200)` | Yes | `NULL` | Physical campus venue (nullable for online events). |
| `online_url` | `text` | Yes | `NULL` | Meeting/stream link (nullable for in-person events). |
| `banner_storage_key` | `text` | Yes | `NULL` | R2 key for cover banner. |
| `visibility` | `event_visibility` | No | `'COLLEGE_WIDE'` | `'COLLEGE_WIDE'` or `'CLUB_MEMBERS_ONLY'`. |
| `status` | `event_status` | No | `'DRAFT'` | `'DRAFT'`, `'PUBLISHED'`, `'CANCELLED'`, `'COMPLETED'`. |
| `capacity` | `integer` | Yes | `NULL` | Seat cap (`NULL` = unlimited). `CHECK (capacity IS NULL OR capacity > 0)`. |
| `registered_count` | `integer` | No | `0` | Atomically maintained confirmed registration counter. |
| `checked_in_count` | `integer` | No | `0` | Atomically maintained check-in counter. |
| `registration_opens_at` | `timestamptz` | Yes | `NULL` | Optional registration start window. |
| `registration_closes_at` | `timestamptz` | Yes | `NULL` | Optional registration cutoff. |
| `starts_at` | `timestamptz` | No | — | Event start timestamp. |
| `ends_at` | `timestamptz` | No | — | Event end timestamp. |
| `timezone` | `varchar(64)` | No | `'UTC'` | IANA timezone name (e.g., `'Asia/Kolkata'`). |
| `signatory_name` | `varchar(120)` | Yes | `NULL` | Printed certificate signatory name. |
| `signatory_title` | `varchar(120)` | Yes | `NULL` | Printed certificate signatory title. |
| `created_at` | `timestamptz` | No | `now()` | Creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last update timestamp. |

- **Composite Foreign Keys:**
  - `fk_events_club`: `(tenant_id, club_id) -> clubs(tenant_id, id) ON DELETE RESTRICT`
  - `fk_events_creator`: `(tenant_id, created_by_user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
- **Unique Constraints:** `uq_events_tenant_id_id (tenant_id, id)` *(composite FK target)*, `uq_events_tenant_slug (tenant_id, slug)`.
- **Check Invariants:**
  - `chk_events_capacity_positive`: `capacity IS NULL OR capacity > 0`
  - `chk_events_registered_bounds`: `registered_count >= 0 AND (capacity IS NULL OR registered_count <= capacity)`
  - `chk_events_checked_in_bounds`: `checked_in_count >= 0 AND checked_in_count <= registered_count`
  - `chk_events_time_order`: `ends_at > starts_at`
  - `chk_events_reg_window`: `registration_opens_at IS NULL OR registration_closes_at IS NULL OR registration_closes_at > registration_opens_at`
  - `chk_events_location_present`: `status <> 'PUBLISHED' OR venue IS NOT NULL OR online_url IS NOT NULL` *(allows saving incomplete drafts while guaranteeing published events specify a venue or link)*
- **Indexes:**
  - `idx_events_discovery (tenant_id, status, starts_at) WHERE status = 'PUBLISHED'` (partial index for fast upcoming discovery feed)
  - `idx_events_club (tenant_id, club_id, starts_at DESC)`
  - `idx_events_category (tenant_id, category, starts_at) WHERE status = 'PUBLISHED'`

---

### 4.6 `event_staff`
Event-level organizer assignments (`Event Organizer` scoped to a specific `event_id`).

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | Tenant discriminator. |
| `event_id` | `uuid` | No | — | Target event ID. |
| `user_id` | `uuid` | No | — | Assigned staff member ID. |
| `role` | `event_staff_role` | No | `'EVENT_ORGANIZER'` | Scoped event role. |
| `assigned_by_user_id` | `uuid` | No | — | Admin who delegated permission. |
| `created_at` | `timestamptz` | No | `now()` | Assignment timestamp. |

- **Composite Foreign Keys:**
  - `fk_event_staff_event`: `(tenant_id, event_id) -> events(tenant_id, id) ON DELETE CASCADE`
  - `fk_event_staff_user`: `(tenant_id, user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE CASCADE`
  - `fk_event_staff_assigner`: `(tenant_id, assigned_by_user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
- **Unique Constraints:** `uq_event_staff_event_user (tenant_id, event_id, user_id)`
- **Indexes:** `idx_event_staff_user (tenant_id, user_id)`.

---

### 4.7 `registrations`
Student event seats, human-readable ticket codes, and per-ticket HMAC secrets.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | Tenant discriminator. |
| `event_id` | `uuid` | No | — | Registered event ID. |
| `user_id` | `uuid` | No | — | Registered student ID. |
| `ticket_code` | `varchar(24)` | No | — | Human-readable fallback ticket code (e.g., `TKT-8F2K9P4M`). |
| `ticket_secret` | `char(32)` | No | — | 128-bit CSPRNG hex secret used in QR `HMAC-SHA256`; rotated on cancellation to invalidate old QR passes. |
| `status` | `registration_status` | No | `'CONFIRMED'` | `'CONFIRMED'` or `'CANCELLED'`. |
| `registered_at` | `timestamptz` | No | `now()` | Confirmation timestamp. |
| `cancelled_at` | `timestamptz` | Yes | `NULL` | Cancellation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last state update. |

- **Composite Foreign Keys:**
  - `fk_registrations_event`: `(tenant_id, event_id) -> events(tenant_id, id) ON DELETE RESTRICT`
  - `fk_registrations_user`: `(tenant_id, user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
- **Unique & Partial Unique Constraints:**
  - `uq_registrations_tenant_id_id (tenant_id, id)`
  - `uq_registrations_tenant_event_id (tenant_id, event_id, id)` *(3-column composite FK target for `attendance_records`)*
  - `uq_registrations_ticket_code (tenant_id, ticket_code)`
  - `uq_registrations_active_seat (tenant_id, event_id, user_id) WHERE status = 'CONFIRMED'` *(partial unique index preventing double booking while allowing re-registration after cancellation)*
- **Check Invariants:**
  - `chk_registrations_cancelled_at`: `(status = 'CANCELLED' AND cancelled_at IS NOT NULL) OR (status = 'CONFIRMED' AND cancelled_at IS NULL)`
- **Indexes:** `idx_registrations_user_tickets (tenant_id, user_id, registered_at DESC)`, `idx_registrations_event_roster (tenant_id, event_id, status, registered_at)`.

---

### 4.8 `attendance_records`
Idempotent gate check-in records (`QR_SCAN` or `MANUAL`).

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | Tenant discriminator. |
| `event_id` | `uuid` | No | — | Event ID (must match registration's event). |
| `registration_id` | `uuid` | No | — | Verified registration ID. |
| `checked_in_by_user_id` | `uuid` | No | — | Organizer/Admin who performed scan or manual override. |
| `method` | `checkin_method` | No | — | `'QR_SCAN'` or `'MANUAL'`. |
| `note` | `varchar(280)` | Yes | `NULL` | Optional reason for manual check-in or Admin eligibility override. |
| `checked_in_at` | `timestamptz` | No | `now()` | Authoritative first check-in timestamp. |

- **Composite Foreign Keys:**
  - `fk_attendance_registration`: `(tenant_id, event_id, registration_id) -> registrations(tenant_id, event_id, id) ON DELETE RESTRICT`
  - `fk_attendance_staff`: `(tenant_id, checked_in_by_user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
- **Unique Constraints:**
  - `uq_attendance_tenant_reg (tenant_id, registration_id)` *(prevents concurrent duplicate check-in via `ON CONFLICT DO NOTHING`)*
  - `uq_attendance_tenant_event_reg (tenant_id, event_id, registration_id)` *(composite FK target for `certificates`)*
- **Indexes:** `idx_attendance_event_time (tenant_id, event_id, checked_in_at DESC)`.

---

### 4.9 `certificates`
Verifiable participation credentials with frozen snapshots, 128-bit verification codes, HMAC integrity seals, and revocation metadata.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | Tenant discriminator. |
| `event_id` | `uuid` | No | — | Event ID. |
| `registration_id` | `uuid` | No | — | Attended registration ID. |
| `issued_by_user_id` | `uuid` | No | — | Organizer/Admin who triggered issuance. |
| `verification_code` | `varchar(32)` | No | — | Globally unique 128-bit CSPRNG Crockford Base32 code (`CMP-YYYY-<20-char>`). |
| `snapshot_json` | `jsonb` | No | — | Immutable frozen credential payload (`recipientName`, `collegeName`, `clubName`, `departmentTag`, `eventTitle`, `eventDate`, `signatoryName`, `signatoryTitle`, `issuedAt`, `verificationCode`). |
| `integrity_seal` | `char(64)` | No | — | Hex `HMAC-SHA256(CERT_SIGNING_SECRET, canonicalJson(snapshot_json))`. |
| `pdf_storage_key` | `text` | Yes | `NULL` | Private Cloudflare R2 object key (`certificates/{tenantId}/{eventId}/{id}.pdf`). |
| `status` | `certificate_status` | No | `'PENDING'` | `'PENDING'`, `'ISSUED'`, `'REVOKED'`, or `'FAILED'`. |
| `issued_at` | `timestamptz` | Yes | `NULL` | Timestamp when worker finalized PDF + transition to `'ISSUED'`. |
| `revoked_at` | `timestamptz` | Yes | `NULL` | Revocation timestamp. |
| `revoked_by_user_id` | `uuid` | Yes | `NULL` | Admin who revoked certificate. |
| `revocation_reason_code` | `revocation_reason_code` | Yes | `NULL` | `'ATTENDANCE_INVALIDATED'`, `'MISCONDUCT'`, or `'ISSUED_IN_ERROR'`. |
| `superseded_by_id` | `uuid` | Yes | `NULL` | Points to replacement certificate ID when re-issued. |
| `failure_reason` | `text` | Yes | `NULL` | Diagnostic message if rendering permanently moved to `'FAILED'`. |
| `created_at` | `timestamptz` | No | `now()` | Issuance queue timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last status transition timestamp. |

- **Composite Foreign Keys:**
  - `fk_certificates_attendance`: `(tenant_id, event_id, registration_id) -> attendance_records(tenant_id, event_id, registration_id) ON DELETE RESTRICT`
  - `fk_certificates_issuer`: `(tenant_id, issued_by_user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
  - `fk_certificates_revoker`: `(tenant_id, revoked_by_user_id) -> tenant_memberships(tenant_id, user_id) ON DELETE RESTRICT`
  - `fk_certificates_superseded`: `(tenant_id, superseded_by_id) -> certificates(tenant_id, id) ON DELETE SET NULL`
- **Unique & Partial Unique Constraints:**
  - `uq_certificates_tenant_id_id (tenant_id, id)`
  - `uq_certificates_verification_code (verification_code)` *(globally unique for unauthenticated `/verify/:code`)*
  - `uq_certificates_active_per_reg (tenant_id, registration_id) WHERE status IN ('PENDING', 'ISSUED')` *(prevents duplicate issuance; allows re-issuance after `REVOKED`/`FAILED`)*
- **Check Invariants:**
  - `chk_cert_issued_fields`: `status <> 'ISSUED' OR (pdf_storage_key IS NOT NULL AND issued_at IS NOT NULL)`
  - `chk_cert_revoked_fields`: `status <> 'REVOKED' OR (revoked_at IS NOT NULL AND revoked_by_user_id IS NOT NULL AND revocation_reason_code IS NOT NULL)`
- **Indexes:** `idx_certificates_event_status (tenant_id, event_id, status)`.

---

### 4.10 `outbox_events`
PostgreSQL Transactional Outbox ensuring zero lost background jobs across `EventsModule` and `CertificatesModule`.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `event_type` | `varchar(64)` | No | — | Queue/job name (e.g., `'notifications:registration-confirmed'`, `'certificates:render'`, `'notifications:certificate-issued'`). |
| `aggregate_type` | `varchar(40)` | No | — | `'REGISTRATION'` or `'CERTIFICATE'`. |
| `aggregate_id` | `uuid` | No | — | Source record ID. |
| `idempotency_key` | `varchar(128)` | No | — | Deterministic deduplication key reused as BullMQ `jobId` (e.g., `'reg-email:<regId>'`). |
| `payload_json` | `jsonb` | No | — | Self-contained job arguments (must include `tenantId`). |
| `status` | `outbox_status` | No | `'PENDING'` | `'PENDING'`, `'DISPATCHED'`, or `'DEAD'`. |
| `attempts` | `integer` | No | `0` | Relay dispatch attempts. |
| `last_error` | `text` | Yes | `NULL` | Last BullMQ enqueue error. |
| `available_at` | `timestamptz` | No | `now()` | Earliest eligible dispatch/retry time. |
| `dispatched_at` | `timestamptz` | Yes | `NULL` | Timestamp when handed off to BullMQ. |
| `created_at` | `timestamptz` | No | `now()` | Enqueue commit timestamp. |

- **Unique Constraints:** `uq_outbox_events_idempotency_key (idempotency_key)`
- **Indexes:**
  - `idx_outbox_pending_poll (available_at, created_at) WHERE status = 'PENDING'` *(partial index keeping 5s `SKIP LOCKED` polling O(pending))*
  - `idx_outbox_tenant_created (tenant_id, created_at DESC)`

---

### 4.11 `email_deliveries`
Idempotency ledger and delivery audit trail for tenant transactional emails sent via Resend/Mailpit.

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | No | — | `FK -> tenants(id) ON DELETE CASCADE`. |
| `idempotency_key` | `varchar(128)` | No | — | Matches `outbox_events.idempotency_key` and Resend `Idempotency-Key` header. |
| `recipient_email` | `varchar(320)` | No | — | Target email address. |
| `template` | `varchar(64)` | No | — | `'REGISTRATION_CONFIRMED'`, `'CERTIFICATE_ISSUED'`, or `'COLLEGE_INVITE'`. |
| `status` | `email_delivery_status` | No | `'PENDING'` | `'PENDING'`, `'SENT'`, or `'FAILED'`. |
| `provider` | `varchar(32)` | No | `'RESEND'` | Email provider identifier (`'RESEND'` \| `'SMTP_LOCAL'`). |
| `provider_msg_id` | `varchar(128)` | Yes | `NULL` | Provider message tracking ID. |
| `attempt_count` | `integer` | No | `0` | Delivery attempt counter. |
| `last_error` | `text` | Yes | `NULL` | Last SMTP/API failure message. |
| `sent_at` | `timestamptz` | Yes | `NULL` | Confirmed send timestamp. |
| `created_at` | `timestamptz` | No | `now()` | Record creation timestamp. |
| `updated_at` | `timestamptz` | No | `now()` | Last attempt timestamp. |

- **Unique Constraints:** `uq_email_deliveries_idempotency_key (idempotency_key)`
- **Indexes:** `idx_email_deliveries_tenant_status (tenant_id, status, created_at DESC)`.

---

### 4.12 `audit_logs`
Append-only security and governance audit trail (`campusos_app` granted `SELECT, INSERT` only).

| Column | PostgreSQL Type | Nullable | Default | Constraints & Purpose |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `uuid` | No | `gen_random_uuid()` | Primary key. |
| `tenant_id` | `uuid` | Yes | `NULL` | `FK -> tenants(id) ON DELETE SET NULL`. `NULL` strictly for rare global Super Admin actions; RLS hides `NULL` rows from tenant queries. |
| `actor_user_id` | `uuid` | Yes | `NULL` | `FK -> users(id) ON DELETE SET NULL` (nullable for system/worker actions). |
| `actor_role_context` | `varchar(40)` | No | — | `'SUPER_ADMIN'`, `'COLLEGE_ADMIN'`, `'CLUB_ADMIN'`, `'EVENT_ORGANIZER'`, or `'SYSTEM'`. |
| `action` | `varchar(80)` | No | — | Canonical verb (e.g., `'TENANT_SUSPENDED'`, `'ROLE_GRANTED'`, `'CHECKIN_MANUAL'`, `'CERT_REVOKED'`). |
| `entity_type` | `varchar(64)` | No | — | Target entity name (`'TENANT'`, `'CLUB_MEMBERSHIP'`, `'EVENT'`, `'ATTENDANCE_RECORD'`, `'CERTIFICATE'`). |
| `entity_id` | `uuid` | Yes | `NULL` | Target entity UUID. |
| `metadata_json` | `jsonb` | No | `'{}'` | Structured before/after state diff or reason (no secrets/passwords). |
| `ip_hash` | `char(64)` | Yes | `NULL` | Salted SHA-256 hash of client IP for abuse investigation without raw IP retention. |
| `request_id` | `varchar(64)` | Yes | `NULL` | Correlating API/worker log trace ID. |
| `created_at` | `timestamptz` | No | `now()` | Event timestamp. |

- **Indexes:**
  - `idx_audit_logs_tenant_time (tenant_id, created_at DESC) WHERE tenant_id IS NOT NULL`
  - `idx_audit_logs_entity (tenant_id, entity_type, entity_id, created_at DESC)`
  - `idx_audit_logs_actor (actor_user_id, created_at DESC)`
