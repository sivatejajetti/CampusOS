# CampusOS — Prisma Schema Notes & Custom SQL Migration Requirements

**Document Status:** Phase 1.3 Prisma Schema Design  
**Companion Schema:** [`schema.prisma`](./schema.prisma)  
**Approved References:** [`DATABASE-DESIGN.md`](../../../DATABASE-DESIGN.md), [`ERD.md`](../../../ERD.md), [`DATA-DICTIONARY.md`](../../../DATA-DICTIONARY.md), [`TECHNICAL-DECISIONS.md`](../../../TECHNICAL-DECISIONS.md)

Prisma schema DSL cannot express every PostgreSQL 16 security, integrity, and indexing guarantee required by CampusOS. Every item below **must** be included inside custom SQL migrations during Milestone 0/1 database bootstrap (never replaced with application-only checks).

---

## 1. Database Roles & Least-Privilege Grants
**References:** `DATABASE-DESIGN.md` §2, §2.1; `TECHNICAL-DECISIONS.md` ADR-002, ADR-009

Prisma does not manage PostgreSQL roles or table-level grants:
- **`campusos_migrator`:** `LOGIN`, `NOSUPERUSER` schema/table owner used solely for `prisma migrate deploy` (`DATABASE_MIGRATE_URL`).
- **`campusos_app`:** `LOGIN`, `NOSUPERUSER`, `NOBYPASSRLS`, `NOCREATEDB`, `NOCREATEROLE` runtime role (`DATABASE_URL`):
  - `SELECT, INSERT, UPDATE, DELETE` on operational tables except restricted tables below.
  - **`SELECT, INSERT, UPDATE` ONLY** on `attendance_records` and `certificates` (no `DELETE` — preserves credential & attendance history).
  - **`SELECT, INSERT` ONLY** on `audit_logs` and `platform_audit_logs` (append-only).
  - **`EXECUTE` ONLY** on the 4 audited `SECURITY DEFINER` functions below.
- **`campusos_definer`:** `NOLOGIN`, `NOSUPERUSER`, `NOCREATEDB`, `NOCREATEROLE`, `BYPASSRLS` function-owner role with minimal table grants (`SELECT` on `certificates`, `tenants`, `tenant_invites`; `SELECT, UPDATE` on `outbox_events`).
- **Open Milestone 0 Gate:** Validate that the chosen managed PostgreSQL provider permits creating `NOBYPASSRLS` and `NOLOGIN BYPASSRLS` roles with `FORCE ROW LEVEL SECURITY`. Never weaken RLS if unsupported.

---

## 2. Row-Level Security (RLS) & `FORCE ROW LEVEL SECURITY`
**References:** `DATABASE-DESIGN.md` §3.2, §4.2; `DATA-DICTIONARY.md` §4

Prisma does not declare RLS policies. All **12 tenant-scoped tables** must enable both `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`:
- `tenant_invites`, `tenant_memberships`, `clubs`, `club_memberships`, `events`, `event_staff`, `registrations`, `attendance_records`, `certificates`, `outbox_events`, `email_deliveries`, `audit_logs`.
- Uniform fail-closed `USING` and `WITH CHECK` predicate:
  `tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid`
- Global tables (`tenants`, `users`, `auth_accounts`, `auth_sessions`, `auth_verifications`, `platform_audit_logs`) do **not** enable tenant RLS.

---

## 3. Partial Unique Indexes & Partial Performance Indexes
**References:** `DATABASE-DESIGN.md` §9; `DATA-DICTIONARY.md` §3–§4

Prisma DSL cannot express `WHERE ...` predicates on `@unique`, `@@unique`, or `@@index`:

### Partial Unique Indexes (Mandatory for Business Correctness)
| Index Name | Table | Columns & Predicate | Why Necessary |
| :--- | :--- | :--- | :--- |
| `uq_registrations_active_seat` | `registrations` | `(tenant_id, event_id, user_id) WHERE status = 'CONFIRMED'` | Prevents duplicate active registrations while allowing re-registration after cancellation. |
| `uq_certificates_active_per_reg` | `certificates` | `(tenant_id, registration_id) WHERE status IN ('PENDING', 'ISSUED')` | Ensures at most one active certificate per registration while preserving revoked/failed history. |
| `uq_certificates_superseded_by` | `certificates` | `(tenant_id, superseded_by_id) WHERE superseded_by_id IS NOT NULL` | Modeled as `@@unique([tenantId, supersededById])` in `schema.prisma` (PostgreSQL permits multiple `NULL`s natively); convert to partial unique index in SQL migration if smaller index footprint is desired. |

### Partial Non-Unique Performance Indexes
| Index Name | Table | Columns & Predicate |
| :--- | :--- | :--- |
| `idx_users_platform_super_admin` | `users` | `(id) WHERE platform_role = 'SUPER_ADMIN'` |
| `idx_auth_verifications_lookup` | `auth_verifications` | `(identifier, purpose, expires_at) WHERE consumed_at IS NULL` |
| `idx_auth_verifications_token_purpose` | `auth_verifications` | `(token_hash, purpose) WHERE consumed_at IS NULL` |
| `idx_platform_audit_tenant` | `platform_audit_logs` | `(target_tenant_id, created_at DESC) WHERE target_tenant_id IS NOT NULL` |
| `idx_platform_audit_actor` | `platform_audit_logs` | `(actor_user_id, created_at DESC) WHERE actor_user_id IS NOT NULL` |
| `idx_tenant_invites_active` | `tenant_invites` | `(tenant_id, expires_at) WHERE revoked_at IS NULL` |
| `idx_club_memberships_user_active` | `club_memberships` | `(tenant_id, user_id, role) WHERE status = 'ACTIVE'` |
| `idx_events_discovery` | `events` | `(tenant_id, status, starts_at) WHERE status = 'PUBLISHED'` |
| `idx_events_category` | `events` | `(tenant_id, category, starts_at) WHERE status = 'PUBLISHED'` |
| `idx_attendance_active_event_time` | `attendance_records` | `(tenant_id, event_id, checked_in_at DESC) WHERE reversed_at IS NULL` |
| `idx_outbox_pending_poll` | `outbox_events` | `(available_at, created_at) WHERE status = 'PENDING'` |
| `idx_audit_logs_actor` | `audit_logs` | `(tenant_id, actor_user_id, created_at DESC) WHERE actor_user_id IS NOT NULL` |

---

## 4. Database `CHECK` Constraints
**References:** `DATA-DICTIONARY.md` §3–§4; `DATABASE-DESIGN.md` §7.1

Prisma does not support SQL `CHECK` constraints in `schema.prisma`. All of the following must be added via custom SQL:

| Table | Constraint Name | Expression Summary |
| :--- | :--- | :--- |
| `tenants` | `chk_tenants_slug` | `slug ~ '^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$' AND slug NOT IN ('admin','api','auth','verify','health','assets','static')` |
| `users` | `chk_users_email_norm` | `email = lower(btrim(email))` |
| `users` | `chk_users_full_name` | `char_length(btrim(full_name)) >= 1` |
| `auth_accounts` | `chk_auth_accounts_credential_pw` | `provider_id <> 'credential' OR password_hash IS NOT NULL` |
| `auth_sessions` | `chk_auth_sessions_expiry` | `expires_at > created_at` |
| `auth_verifications` | `chk_auth_verifications_expiry` | `expires_at > created_at` |
| `tenant_invites` | `chk_tenant_invites_email` | `invited_email IS NULL OR invited_email = lower(btrim(invited_email))` |
| `tenant_invites` | `chk_tenant_invites_admin_email` | `target_role <> 'COLLEGE_ADMIN' OR invited_email IS NOT NULL` |
| `tenant_invites` | `chk_tenant_invites_max_uses` | `max_uses IS NULL OR max_uses > 0` |
| `tenant_invites` | `chk_tenant_invites_use_bounds` | `use_count >= 0 AND (max_uses IS NULL OR use_count <= max_uses)` |
| `tenant_invites` | `chk_tenant_invites_expiry` | `expires_at > created_at` |
| `clubs` | `chk_clubs_slug` | `slug ~ '^[a-z0-9][a-z0-9-]{1,78}[a-z0-9]$'` |
| `clubs` | `chk_clubs_name` | `char_length(btrim(name)) >= 1` |
| `clubs` | `chk_clubs_contact_email` | `contact_email IS NULL OR contact_email = lower(btrim(contact_email))` |
| `events` | `chk_events_slug` | `slug ~ '^[a-z0-9][a-z0-9-]{1,98}[a-z0-9]$'` |
| `events` | `chk_events_title` | `char_length(btrim(title)) >= 1` |
| `events` | `chk_events_capacity_positive` | `capacity IS NULL OR capacity > 0` |
| `events` | `chk_events_registered_bounds` | `registered_count >= 0 AND (capacity IS NULL OR registered_count <= capacity)` |
| `events` | `chk_events_checked_in_bounds` | `checked_in_count >= 0 AND checked_in_count <= registered_count` |
| `events` | `chk_events_time_order` | `ends_at > starts_at` |
| `events` | `chk_events_reg_window` | `registration_opens_at IS NULL OR registration_closes_at IS NULL OR registration_closes_at > registration_opens_at` |
| `events` | `chk_events_location_present` | `status <> 'PUBLISHED' OR venue IS NOT NULL OR online_url IS NOT NULL` |
| `registrations` | `chk_registrations_cancelled_at` | `(status = 'CANCELLED' AND cancelled_at IS NOT NULL) OR (status = 'CONFIRMED' AND cancelled_at IS NULL)` |
| `attendance_records` | `chk_attendance_reversal_fields` | `(reversed_at IS NULL AND reversed_by_user_id IS NULL AND reversal_reason IS NULL) OR (reversed_at IS NOT NULL AND reversed_by_user_id IS NOT NULL AND char_length(btrim(reversal_reason)) >= 1)` |
| `attendance_records` | `chk_attendance_reversal_time` | `reversed_at IS NULL OR reversed_at >= checked_in_at` |
| `certificates` | `chk_cert_verification_code_fmt` | `verification_code ~ '^CMP-[0-9]{4}-[0-9A-HJKMNP-TV-Z]{20}$'` |
| `certificates` | `chk_cert_issued_fields` | `status <> 'ISSUED' OR (pdf_storage_key IS NOT NULL AND issued_at IS NOT NULL)` |
| `certificates` | `chk_cert_revoked_fields` | `status <> 'REVOKED' OR (revoked_at IS NOT NULL AND revoked_by_user_id IS NOT NULL AND revocation_reason_code IS NOT NULL)` |
| `certificates` | `chk_cert_failed_fields` | `status <> 'FAILED' OR failure_reason IS NOT NULL` |
| `certificates` | `chk_cert_superseded_valid` | `superseded_by_id IS NULL OR (status = 'REVOKED' AND superseded_by_id <> id)` |
| `outbox_events` | `chk_outbox_aggregate_type` | `aggregate_type IN ('REGISTRATION', 'CERTIFICATE')` |
| `outbox_events` | `chk_outbox_attempts` | `attempts >= 0` |
| `outbox_events` | `chk_outbox_dispatched_at` | `status <> 'DISPATCHED' OR dispatched_at IS NOT NULL` |
| `email_deliveries` | `chk_email_deliveries_recipient` | `recipient_email = lower(btrim(recipient_email))` |
| `email_deliveries` | `chk_email_deliveries_attempts` | `attempt_count >= 0` |
| `email_deliveries` | `chk_email_deliveries_sent_at` | `status <> 'SENT' OR sent_at IS NOT NULL` |

---

## 5. Composite Foreign Keys & Prisma Drift Verification
**References:** `ERD.md` §3; `DATABASE-DESIGN.md` §3.3

All composite tenant-aware foreign keys from `ERD.md` §3 are modeled directly in `schema.prisma`, including:
- `club_memberships(tenant_id, club_id)` -> `clubs(tenant_id, id)` (`CASCADE`)
- `club_memberships(tenant_id, user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `events(tenant_id, club_id)` -> `clubs(tenant_id, id)` (`RESTRICT`)
- `events(tenant_id, created_by_user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `event_staff(tenant_id, event_id)` -> `events(tenant_id, id)` (`CASCADE`)
- `event_staff(tenant_id, user_id)` / `(tenant_id, assigned_by_user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `registrations(tenant_id, event_id)` -> `events(tenant_id, id)` (`RESTRICT`)
- `registrations(tenant_id, user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `attendance_records(tenant_id, event_id, registration_id)` -> `registrations(tenant_id, event_id, id)` (`RESTRICT`)
- `attendance_records(tenant_id, checked_in_by_user_id)` / `(tenant_id, reversed_by_user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `certificates(tenant_id, event_id, registration_id)` -> `attendance_records(tenant_id, event_id, registration_id)` (`RESTRICT`)
- `certificates(tenant_id, issued_by_user_id)` / `(tenant_id, revoked_by_user_id)` -> `tenant_memberships(tenant_id, user_id)` (`RESTRICT`)
- `certificates(tenant_id, superseded_by_id)` -> `certificates(tenant_id, id)` (`RESTRICT`)

**Important Note for Milestone 0 Migration Review:** Prisma generates **multiple** single-column/composite foreign keys that share `tenant_id` cleanly in PostgreSQL; inspect the generated migration SQL once before applying to confirm `fk_certificates_superseded` emits `ON DELETE RESTRICT` and all tenant FKs match the approved design.

---

## 6. `SECURITY DEFINER` Functions
**References:** `DATABASE-DESIGN.md` §4.3; `TECHNICAL-DECISIONS.md` ADR-002, ADR-011, ADR-012

Prisma does not manage stored functions. All 4 functions must be created in custom SQL migrations, owned by `campusos_definer` (`NOLOGIN`, `NOSUPERUSER`, `BYPASSRLS`), with `SET search_path = pg_catalog, public`, schema-qualified `public.*` table references, static parameterized SQL, `REVOKE ALL FROM PUBLIC`, and `GRANT EXECUTE ... TO campusos_app`:
1. `verify_certificate_by_code(p_code text)`
2. `resolve_tenant_invite_by_token(p_token_hash text)`
3. `claim_pending_outbox_events(p_batch_size int, p_lease_seconds int, p_max_attempts int)`
4. `mark_outbox_dispatched(p_id uuid, p_error text DEFAULT NULL)`

---

## 7. Triggers & Deliberate Omissions
**References:** `DATABASE-DESIGN.md` §7.1; `TECHNICAL-DECISIONS.md` ADR-012

- **No cross-table trigger on `certificates` for `attendance_records.reversed_at`:** Deliberately omitted in MVP because unified row locking (`events -> registrations -> attendance_records -> certificates FOR UPDATE`) inside `withTenantTx` prevents issuance-vs-reversal races without hidden trigger logic.
- **No `updated_at` database trigger required:** Prisma `@updatedAt` updates `updated_at` automatically on ORM writes; optional SQL `moddatetime` triggers may be added later only if raw SQL updates become frequent.

---

## 8. Validation Note: Prisma Version Compatibility
- `schema.prisma` uses `url` and `directUrl` inside `datasource db` (standard **Prisma 5/6** syntax). If Milestone 0 adopts **Prisma 7+**, connection URLs move into `prisma.config.ts` while all models, enums, types, and relations remain unchanged.
