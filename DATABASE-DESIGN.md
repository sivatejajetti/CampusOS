# CampusOS — PostgreSQL Database Architecture & Design

**Document Status:** Phase 1.2 Database Design Specification (Reviewed)  
**Version:** 1.1  
**Related Documents:** [ERD.md](./ERD.md), [DATA-DICTIONARY.md](./DATA-DICTIONARY.md), [ARCHITECTURE.md](./ARCHITECTURE.md), [TECHNICAL-DECISIONS.md](./TECHNICAL-DECISIONS.md), [PRD.md](./PRD.md)  

---

## 1. Database Architecture Overview

CampusOS uses **PostgreSQL 16** with **Prisma ORM** under a **Shared Database, Shared Schema** multi-tenancy architecture. Every design choice prioritizes structural tenant isolation, ACID correctness under campus fest bursts, and operational simplicity for a solo developer.

### 1.1 Table Partitioning: Global vs. Tenant-Scoped (18 Tables Total)

| Security Zone | Tables | `tenant_id` Scope | Access Path |
| :--- | :--- | :--- | :--- |
| **Global / Platform-Level (6 tables)** | `tenants`, `users`, `auth_accounts`, `auth_sessions`, `auth_verifications`, `platform_audit_logs` | No `tenant_id` RLS discriminator (`platform_audit_logs` carries optional `target_tenant_id`) | `IdentityAuthModule`, `TenancyModule` (slug/domain lookup), and `PlatformAdminModule` via ESLint-restricted `platformDb`. |
| **Tenant-Scoped (12 tables)** | `tenant_invites`, `tenant_memberships`, `clubs`, `club_memberships`, `events`, `event_staff`, `registrations`, `attendance_records`, `certificates`, `outbox_events`, `email_deliveries`, `audit_logs` | Mandatory **`tenant_id uuid NOT NULL`** on all 12 tables | `tenantDb` (Prisma `$extends`) inside `withTenantTx` running as least-privilege role `campusos_app` with **`FORCE ROW LEVEL SECURITY`**. |

### 1.2 Global vs. Tenant Audit Log Separation (Resolving `audit_logs` Nullability)
Combining tenant governance trails and global Super Admin logs into one table with nullable `tenant_id` creates an RLS contradiction: either RLS allows `tenant_id IS NULL` (weakening tenant isolation) or RLS rejects `NULL` (blocking global audit inserts). CampusOS resolves this cleanly with two append-only tables:
- **`platform_audit_logs` (Global):** Records Super Admin and platform-wide events (`TENANT_CREATED`, `TENANT_SUSPENDED`, `PLAN_CHANGED`, `CERT_TAMPER_DETECTED`) with an optional `target_tenant_id` FK. Not governed by tenant RLS; only injectable inside `PlatformAdminModule` / security handlers via `platformDb`.
- **`audit_logs` (Tenant-Scoped):** Enforces `tenant_id uuid NOT NULL` and strict `FORCE ROW LEVEL SECURITY` identical to all other tenant tables, recording tenant-level actions (`ROLE_GRANTED`, `CHECKIN_MANUAL`, `CHECKIN_REVERSED`, `CERT_REVOKED`).

### 1.3 Deliberate Anti-Bloat Discipline (MVP Scope)
No speculative tables are created for postponed features:
- **Departments:** Modeled via `clubs.department_tag` (`varchar(80)`) rather than a separate `departments` hierarchy table in MVP (`MVP+1` adds an optional `departments` table and FK cleanly).
- **Waitlists / Custom Forms / Payments:** Deferred to Phase 2/3; `registration_status`, `club_join_policy`, and `club_membership_status` enums can be extended additively via `ALTER TYPE ... ADD VALUE` without rewriting tables.
- **Analytics:** Served from indexed transactional tables + Redis TTL caches (`60s–300s`); `daily_tenant_metrics` rollup tables are deferred until attendance volume warrants OLAP aggregation.

---

## 2. Database Roles & Least-Privilege Access Control

PostgreSQL RLS fails silently if the application connects as a database superuser or table owner without `FORCE ROW LEVEL SECURITY`. CampusOS enforces a strict **three-role privilege model**:

| PostgreSQL Role | Role Attributes & Grants | Used By | RLS Enforcement |
| :--- | :--- | :--- | :--- |
| **`campusos_migrator`** | `LOGIN`, `NOSUPERUSER` (table/schema owner). Owns all tables, sequences, and RLS policies. **Never** exposed to `api` or `worker` runtimes. | CI/CD release pre-deploy (`prisma migrate deploy` via `DATABASE_MIGRATE_URL`) & local migrations. | Owns schema; subject to `FORCE ROW LEVEL SECURITY` if querying tenant tables directly. |
| **`campusos_app`** | `LOGIN`, `NOSUPERUSER`, `NOBYPASSRLS`, `NOCREATEDB`, `NOCREATEROLE`.<br>- `SELECT, INSERT, UPDATE, DELETE` on operational tables (except `certificates`, `audit_logs`, `platform_audit_logs`).<br>- **`SELECT, INSERT, UPDATE` ONLY** on `certificates` (no `DELETE`).<br>- **`SELECT, INSERT` ONLY** on `audit_logs` & `platform_audit_logs` (append-only).<br>- **`EXECUTE` ONLY** on the 4 audited `SECURITY DEFINER` functions below. | Runtime NestJS `api` and BullMQ `worker` (`DATABASE_URL`). | **Strict `FORCE ROW LEVEL SECURITY`** on all 12 tenant-scoped tables. Zero cross-tenant table grants. |
| **`campusos_definer`** | **`NOLOGIN`**, `NOSUPERUSER`, `NOCREATEDB`, `NOCREATEROLE`, **`BYPASSRLS`**. Owns the 4 narrow `SECURITY DEFINER` functions; holds minimal direct table grants (`SELECT` on `certificates`/`tenants`/`tenant_invites`, `SELECT, UPDATE` on `outbox_events`). | Activated **only** inside compiled `SECURITY DEFINER` function calls invoked by `campusos_app`. | `BYPASSRLS` is **required** because all tenant tables enable `FORCE ROW LEVEL SECURITY`; `NOLOGIN` prevents any external/application connection from authenticating as `campusos_definer`. |

### 2.1 Managed PostgreSQL Role-Capability Validation (Open Infrastructure Gate)
Provisioning `campusos_app` (`NOSUPERUSER NOBYPASSRLS`) and `campusos_definer` (`NOLOGIN BYPASSRLS`) alongside `FORCE ROW LEVEL SECURITY` is an **unconfirmed infrastructure requirement**, not a guaranteed capability across every PaaS managed Postgres offering.
- **Validation Requirement (Milestone 0):** Before locking in a staging/production PostgreSQL provider (e.g., Railway Managed PostgreSQL vs. Neon vs. AWS RDS/Cloud SQL), execute a live provisioning test confirming the provider's admin role can create `NOBYPASSRLS` and `NOLOGIN BYPASSRLS` roles and enforce `FORCE ROW LEVEL SECURITY`.
- **Non-Negotiable Constraint:** **Never weaken RLS** (do not run `api`/`worker` as table owner or `BYPASSRLS`, and do not remove `FORCE ROW LEVEL SECURITY`) if a candidate provider blocks those role attributes. If the evaluated provider does not support them, move the PostgreSQL host to a provider that does (e.g., Neon or AWS RDS) while keeping the rest of the stack unchanged.

---

## 3. Multi-Tenant Isolation & Defense-in-Depth

### 3.1 Layer 1 — Application Context & Prisma Client Extension (`tenantDb`)
- HTTP requests pass through `TenantGuard` / `TenantInterceptor`, resolving `:tenantSlug`, verifying `tenants.status = 'ACTIVE'`, validating active membership, and binding `{ tenantId, userId, requestId }` into Node `AsyncLocalStorage` (`TenantContext`).
- BullMQ background jobs enter via `WorkerRunner.runTenantJob(job)`, which validates `job.data.tenantId` and binds `TenantContext` before calling any domain service.
- Domain modules are barred (via ESLint `no-restricted-imports`) from importing raw `PrismaClient`; they inject `tenantDb` (Prisma `$extends`), which injects `where: { tenantId }` / `data: { tenantId }` and throws `TenantContextMissingError` before SQL execution if `TenantContext` lacks a valid UUID.

### 3.2 Layer 2 — PostgreSQL `FORCE ROW LEVEL SECURITY`
All 12 tenant-scoped tables enable both `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY` with uniform `USING` and `WITH CHECK` policies:
- **Predicate:** `tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid`
- **Fail-Closed Behavior:** When `app.current_tenant_id` is unset (`''`), `NULLIF` yields `NULL`. Since `tenant_id = NULL` evaluates to `UNKNOWN` (`false`), reads return `0` rows and writes abort with PostgreSQL error `42501`.

### 3.3 Layer 3 — Composite Foreign-Key Referential Integrity & Soft-Deletion Protection
- Every child relation uses composite foreign keys anchored on `tenant_id` (`(tenant_id, club_id)`, `(tenant_id, user_id)`, `(tenant_id, event_id)`), and 3-column event-bound keys:
  - `attendance_records(tenant_id, event_id, registration_id) -> registrations(tenant_id, event_id, id)`
  - `certificates(tenant_id, event_id, registration_id) -> attendance_records(tenant_id, event_id, registration_id)`
- **Certificate Self-Reference Protection:** `certificates(tenant_id, superseded_by_id) -> certificates(tenant_id, id)` uses **`ON DELETE RESTRICT`** (never `ON DELETE SET NULL`, which in standard PostgreSQL composite FKs attempts to null `tenant_id` as well as `superseded_by_id` and fails/corrupts tenant isolation). Combined with revoking `DELETE` on `certificates` from `campusos_app`, certificate history is immutable.
- **Tenant Delete Protection:** All `tenant_id -> tenants(id)` foreign keys use `ON DELETE RESTRICT` to prevent accidental cascading purges of college history (colleges are suspended via `tenants.status = 'SUSPENDED'`).

---

## 4. Prisma Transactions, `withTenantTx` & `SECURITY DEFINER` Bridges

### 4.1 Why Standalone `set_config` Fails Under Prisma Pooling
Issuing `SELECT set_config(...)` and `prisma.event.findMany()` as separate statements outside an explicit transaction allows Prisma's pool (or PgBouncer transaction mode) to route them to different PostgreSQL backend connections—causing empty reads or cross-tenant contamination.

### 4.2 Deterministic Execution Model (`withTenantTx` + `$extends`)
1. **`withTenantTx` Pinning:** `DatabaseService.withTenantTx(fn)` reads `tenantId` from `TenantContext` (throwing `TenantContextMissingError` if absent), opens an interactive `$transaction`, and runs `SELECT set_config('app.current_tenant_id', $1, true)` (`is_local = true` = `SET LOCAL`), binding the tenant UUID strictly to that transaction on one pinned connection until `COMMIT`/`ROLLBACK`.
2. **Transaction Reuse via `AsyncLocalStorage`:** `withTenantTx` binds the active `tx` handle into `AsyncLocalStorage`. Nested repository and cross-module facade calls automatically detect and reuse `tx`, avoiding nested transactions and duplicate `set_config` round-trips.
3. **Auto-Wrapped Standalone Reads:** Single reads invoked outside `withTenantTx` are automatically wrapped by Prisma `$extends` (`$allModels.$allOperations`) into a lightweight `$transaction` executing `set_config(..., true)` first, guaranteeing 100% of tenant queries run under active RLS.
4. **Raw SQL Governance:** `$queryRawUnsafe` and `$executeRawUnsafe` are banned repository-wide via ESLint. Parameterized `$queryRaw` / `$executeRaw` are permitted **only** on `tx` inside `withTenantTx`, with explicit `WHERE tenant_id = $tenantId` filters.
5. **Worker RLS Enforcement:** BullMQ consumers execute via `WorkerRunner.runTenantJob`, which validates `job.data.tenantId`, initializes `TenantContext`, and executes DB calls inside `withTenantTx` as `campusos_app`.

### 4.3 `SECURITY DEFINER` Privilege & Hardening Specification
Four narrow functions require cross-tenant or pre-tenant lookup where `tenant_id` is unknown ahead of time. Every function adheres to strict PostgreSQL hardening rules:

1. **Ownership & `BYPASSRLS`:** Created by `campusos_migrator`, altered `OWNER TO campusos_definer` (`NOLOGIN`, `NOSUPERUSER`, `BYPASSRLS` — required solely because `FORCE ROW LEVEL SECURITY` blocks even owners without `BYPASSRLS`).
2. **Privilege Isolation:** `REVOKE ALL ON FUNCTION ... FROM PUBLIC; GRANT EXECUTE ON FUNCTION ... TO campusos_app;`
3. **Fixed `search_path`:** Header sets `SECURITY DEFINER SET search_path = pg_catalog, public` with schema-qualified table names (`public.certificates`, `public.tenants`, etc.) to prevent search-path shadowing.
4. **SQL Injection Defense:** Pure static parameterized SQL / PL/pgSQL queries—zero dynamic `EXECUTE` string construction.
5. **Input Validation & Narrow Return Projections:**

| Function Signature | Parameter Validation | Returned Columns (Strict Projection) |
| :--- | :--- | :--- |
| `verify_certificate_by_code(p_code text)` | Rejects `NULL` or mismatch against `^CMP-[0-9]{4}-[0-9A-HJKMNP-TV-Z]{20}$` (returns 0 rows immediately). | `(verification_code, status, snapshot_json, integrity_seal, issued_at, revoked_at, revocation_reason_code, tenant_status)` — **no PII, no `user_id`, no `tenant_id`**. |
| `resolve_tenant_invite_by_token(p_token_hash text)` | Validates `p_token_hash ~ '^[0-9a-f]{64}$'` (throws `22023` otherwise). | `(invite_id, tenant_id, tenant_slug, tenant_status, target_role, invited_email, max_uses, use_count, expires_at, revoked_at)` — then backend enters `withTenantTx(tenantId)` as `campusos_app` to consume invite. |
| `claim_pending_outbox_events(p_batch_size int, p_lease_seconds int, p_max_attempts int)` | Enforces `p_batch_size BETWEEN 1 AND 500`, `p_lease_seconds BETWEEN 10 AND 300`, `p_max_attempts BETWEEN 1 AND 20`. | Moves `attempts >= p_max_attempts` rows to `'DEAD'`; claims eligible `'PENDING'` rows via `FOR UPDATE SKIP LOCKED`, sets lease `available_at = now() + make_interval(secs => p_lease_seconds)`, increments `attempts`, and returns `(id, tenant_id, event_type, idempotency_key, payload_json)`. |
| `mark_outbox_dispatched(p_id uuid, p_error text DEFAULT NULL)` | Validates `p_id IS NOT NULL`; marks `'DISPATCHED'` (`dispatched_at = now()`) when `p_error IS NULL`, or records `last_error` leaving lease intact for retry. | Returns `boolean` (whether row transitioned from `'PENDING'`). |

---

## 5. Scoped RBAC Data Model

1. **Platform Scope (`users.platform_role`):** `'SUPER_ADMIN'` or `'NONE'`.
2. **Tenant Scope (`tenant_memberships.role`):** `'COLLEGE_ADMIN'` or `'MEMBER'` *(represents the base `Student` role in [PRD.md](./PRD.md))*. `UNIQUE (tenant_id, user_id)` + `status = 'SUSPENDED'` prevents auto-join reactivation of banned users.
3. **Club Scope (`club_memberships.role`):** `'CLUB_ADMIN'`, `'EVENT_ORGANIZER'`, or `'MEMBER'`, anchored to `(tenant_id, club_id)` and `tenant_memberships(tenant_id, user_id)`.
4. **Event Scope (`event_staff.role`):** `'EVENT_ORGANIZER'`, anchored to `(tenant_id, event_id)` and `tenant_memberships(tenant_id, user_id)`.

Effective permissions per `(tenantId, userId)` are cached in Redis (`TTL 60s`) and invalidated synchronously on membership/role changes.

---

## 6. Transactional Outbox & At-Least-Once Job Reliability

BullMQ provides **at-least-once** execution—not exactly-once execution. CampusOS separates **database state invariants (exactly-once atomic transitions)** from **queue execution (at-least-once with idempotent consumers)**:

1. **Atomic Enqueue (`outbox_events`):** Domain mutations (`registrations`, `certificates`) and `outbox_events` (`status = 'PENDING'`, unique `idempotency_key`) commit inside the same `withTenantTx` transaction.
2. **Best-Effort Fast-Path + Crash Reconciliation:**
   - Post-commit, the API attempts `queue.add(eventType, payload, { jobId: idempotencyKey })` and updates `outbox_events` to `'DISPATCHED'` inside `withTenantTx`.
   - **Crash Window Handling (Enqueued to Redis, Status Update Fails):** If `queue.add()` succeeds in Redis and the process crashes before marking `'DISPATCHED'`, `outbox_events.status` remains `'PENDING'`. The 5-second worker `outbox:relay` reclaims the row via `claim_pending_outbox_events` (using a 30-second lease `available_at`) and retries `queue.add(..., { jobId: idempotencyKey })`. While the retained job (`removeOnComplete: { age: 3600 }`) is still in BullMQ, Redis ignores the duplicate enqueue; if it already completed and expired from Redis, BullMQ re-dispatches the job—which the **idempotent consumer safely absorbs**.
3. **Idempotent Consumers & Atomic DB State Transitions:**
   - **`certificates:render`:** Skips rendering if `certificates.status` is already `'ISSUED'` or `'REVOKED'`; writes to deterministic R2 key `certificates/{tenantId}/{eventId}/{certId}.pdf`; performs an atomic DB transition `UPDATE certificates SET status = 'ISSUED', pdf_storage_key = $1, issued_at = now() WHERE id = $2 AND tenant_id = $3 AND status = 'PENDING' RETURNING id`; only the single winning worker inserts the `notifications:certificate-issued` outbox row.
   - **`notifications:send`:** Atomically claims/checks `email_deliveries` on `idempotency_key` (`INSERT ... ON CONFLICT DO NOTHING`, skipping if `status = 'SENT'`), passes `Idempotency-Key` to Resend API so HTTP timeout retries do not duplicate email sends, and transitions `email_deliveries` to `'SENT'` (or `'FAILED'` after exhaustion).
4. **Retry Limits & Dead-Letter Handling:**
   - **Relay Dispatch Limits:** After `max_attempts = 10`, `claim_pending_outbox_events` marks un-enqueueable rows `'DEAD'` and triggers a Sentry alert.
   - **BullMQ Worker Retries:** Exponential backoff up to **5 attempts** (`10s, 30s, 2m, 10m, 30m`) on transient `429`/`5xx`/timeout errors; permanent `4xx` errors move directly to BullMQ failed DLQ (`DEAD` on `email_deliveries` / `FAILED` on `certificates`) and emit a `platform_audit_logs` / Sentry alert.

### 6.1 Separation of Pre-Tenant Auth OTPs vs. Tenant `email_deliveries`
`email_deliveries` remains **strictly tenant-scoped** (`tenant_id uuid NOT NULL`, `FORCE ROW LEVEL SECURITY`) and records only tenant-owned emails (`REGISTRATION_CONFIRMED`, `CERTIFICATE_ISSUED`, `COLLEGE_INVITE`). Pre-tenant / global authentication OTPs (`EMAIL_VERIFY`, `PASSWORD_RESET`) occur outside any tenant boundary and therefore **never write to `email_deliveries`** (avoiding nullable `tenant_id` exceptions). Instead, `IdentityAuthModule` persists hashed OTP state in **`auth_verifications`** (with `expires_at` and `consumed_at`) and passes a deterministic **`Idempotency-Key`** (e.g., `auth-otp:{verificationId}`) directly to the email provider API.

---

## 7. Concurrency Control & Transaction Boundaries

| Operation | Transaction Required? | Protection Strategy & Lock Ordering | Invariant Preserved |
| :--- | :---: | :--- | :--- |
| **1. Event Registration** (`POST /registrations`) | **Yes** (`withTenantTx`, `READ COMMITTED`) | 1. Verify club membership if `CLUB_MEMBERS_ONLY`.<br>2. Conditional `UPDATE events SET registered_count = registered_count + 1 WHERE id = $1 AND tenant_id = $2 AND status = 'PUBLISHED' AND (registration_opens_at IS NULL OR now() >= registration_opens_at) AND (registration_closes_at IS NULL OR now() <= registration_closes_at) AND (capacity IS NULL OR registered_count < capacity) RETURNING id`.<br>3. `INSERT INTO registrations` (partial unique `WHERE status = 'CONFIRMED'` aborts duplicate clicks with `23505`, rolling back step 2).<br>4. `INSERT INTO outbox_events`. | Zero seat oversell (`registered_count <= capacity`); max 1 active seat per student; zero lost confirmation outbox rows. |
| **2. Registration Cancellation** (`POST /registrations/:id/cancel`) | **Yes** (`withTenantTx`) | 1. Query/check `attendance_records` for `(tenant_id, registration_id)`; if present, reject with `409 CHECKED_IN_CANNOT_CANCEL` (checked-in registrations cannot be cancelled directly—an authorized organizer must reverse attendance first).<br>2. Conditional `UPDATE registrations SET status = 'CANCELLED', cancelled_at = now(), ticket_secret = <new_hex> WHERE id = $1 AND tenant_id = $2 AND user_id = $3 AND status = 'CONFIRMED' RETURNING event_id`.<br>3. Only if 1 row updated: `UPDATE events SET registered_count = registered_count - 1 WHERE id = $1 AND tenant_id = $2`. | Concurrent cancels decrement `registered_count` at most once; `checked_in_count <= registered_count` holds at every statement; old QR token fails HMAC immediately. |
| **3. QR & Manual Check-In** (`POST /check-ins`) | **Yes** (`withTenantTx`) | 1. Fetch `registrations` and verify HMAC + `status = 'CONFIRMED'`.<br>2. `INSERT INTO attendance_records (...) ON CONFLICT (tenant_id, registration_id) DO NOTHING RETURNING id`.<br>3. Only if inserted: `UPDATE events SET checked_in_count = checked_in_count + 1` (plus `audit_logs` if `MANUAL`).<br>4. If `0` inserted: read existing `attendance_records` and return `409 ALREADY_CHECKED_IN`. | Idempotent parallel gate scans; exact `checked_in_count`; zero duplicate attendance rows. |
| **4. Manual Check-In Reversal** (`DELETE /check-ins/:regId`) | **Yes** (`withTenantTx`) | 1. Delete `attendance_records` (`ON DELETE RESTRICT` blocks if a certificate exists).<br>2. Only if deleted: decrement `events.checked_in_count = checked_in_count - 1`.<br>3. `INSERT INTO audit_logs` (`CHECKIN_REVERSED`). | Prevents orphaned certificates; preserves exact `checked_in_count`. |
| **5. Batch Certificate Issuance** (`POST /certificates/issue`) | **Yes** (`withTenantTx`) | 1. Query `attendance_records` lacking active (`PENDING`/`ISSUED`) certificates.<br>2. Insert `certificates` (`PENDING`, 128-bit CSPRNG code, frozen `snapshot_json`, `integrity_seal`) — partial unique index blocks concurrent duplicate issuance.<br>3. Insert `outbox_events` (`certificates:render`) + `audit_logs`. | At most 1 active certificate per attended registration; durable queue handoff. |
| **6. Worker Certificate Finalization** (`certificates:render`) | **Yes** (`runTenantJob` + `withTenantTx`) | Conditional `UPDATE certificates SET status = 'ISSUED', pdf_storage_key = $1, issued_at = now() WHERE id = $2 AND tenant_id = $3 AND status = 'PENDING' RETURNING id`; only winning update inserts `cert-email` outbox event. | Atomic `PENDING -> ISSUED` transition; duplicate runs never emit duplicate emails. |
| **7. Certificate Revocation / Re-issuance** | **Yes** (`withTenantTx`) | Revoke transitions `ISSUED -> REVOKED` + `audit_logs`; Re-issue revokes prior cert (`ISSUED_IN_ERROR`), inserts new `PENDING` cert (`superseded_by_id` linked on old cert inside same tx), and inserts `outbox_events`. | Preserves credential history; atomic swap keeps partial unique index valid. |
| **8. Invite Token Redemption** | **Yes** (`withTenantTx`) | 1. `resolve_tenant_invite_by_token` fetches `tenant_id`.<br>2. Inside `withTenantTx(tenantId)`: atomic `UPDATE tenant_invites SET use_count = use_count + 1 WHERE id = $1 AND tenant_id = $2 AND revoked_at IS NULL AND expires_at > now() AND (max_uses IS NULL OR use_count < max_uses)`.<br>3. Insert `tenant_memberships` (reject if `SUSPENDED`). | Prevents exceeding `max_uses` on concurrent invite claims. |
| **9. Google OAuth Pre-Hijack Guard** | **Yes** (Global Auth Tx) | Lock `users` row (`FOR UPDATE`); if `email_verified = false`, wipe stale `credential` `auth_accounts` & `auth_sessions`, set `email_verified = true`, and link `google` account. | Eliminates pre-account-takeover via unverified stubs. |

### 7.1 Checked-In Registration Cancellation Sequence
Because PostgreSQL enforces row-level `CHECK (checked_in_count >= 0 AND checked_in_count <= registered_count)` **immediately after each SQL statement**, a checked-in registration **cannot** be cancelled directly (by a student or organizer) without reversing attendance first:

1. **Precondition — Reverse Attendance First (`DELETE /check-ins/:regId` inside `withTenantTx`):**
   - Authorized staff (`EVENT_ORGANIZER` / `CLUB_ADMIN` / `COLLEGE_ADMIN`) deletes the `attendance_records` row (`DELETE FROM attendance_records WHERE tenant_id = $1 AND event_id = $2 AND registration_id = $3 RETURNING id`). If any `certificates` row references that attendance record, `fk_certificates_attendance` (`ON DELETE RESTRICT`) rejects the reversal to preserve credential history.
   - Only if 1 row was deleted: execute `UPDATE events SET checked_in_count = checked_in_count - 1 WHERE id = $1 AND tenant_id = $2`.
   - Record `CHECKIN_REVERSED` in `audit_logs` and commit.
2. **Cancel Registration (`POST /registrations/:id/cancel` inside `withTenantTx`):**
   - Verify no `attendance_records` row exists (rejecting with `409 CHECKED_IN_CANNOT_CANCEL` if still checked in).
   - Transition `registrations` (`status = 'CONFIRMED' -> 'CANCELLED'`, rotate `ticket_secret`).
   - Only if 1 row transitioned: execute `UPDATE events SET registered_count = registered_count - 1 WHERE id = $1 AND tenant_id = $2`.
   - *(If an authorized organizer triggers an explicit combined "Reverse Attendance & Cancel" workflow in one `withTenantTx` transaction, `checked_in_count` **must** be decremented before—or inside the same `UPDATE` statement as—`registered_count` so `chk_events_checked_in_bounds` never fails mid-transaction when `checked_in_count == registered_count`.)*

### 7.2 Deadlock Prevention & Short-Transaction Discipline
- **Consistent Lock Order:** Mutations always lock parent before child (`tenants -> events -> registrations -> attendance_records -> certificates`), and never lock multiple `events` rows in one transaction.
- **Zero External I/O Inside Transactions:** R2 uploads, Resend API calls, and `PDFKit` rendering **always execute outside PostgreSQL transactions**, keeping transaction durations <10ms under PgBouncer transaction pooling.

---

## 8. Certificate Integrity & Verification Model

1. **Database-Backed Authoritative Verification:** Public `/verify/{code}` queries live status via `verify_certificate_by_code` so revocations (`ATTENDANCE_INVALIDATED`, `MISCONDUCT`, `ISSUED_IN_ERROR`) take effect immediately.
2. **Tenant Suspension Behavior (Contextual, Not Auto-Invalidation):** Certificates remain **publicly verifiable** even if the issuing college tenant is subsequently `SUSPENDED` (`tenants.status = 'SUSPENDED'`). `verify_certificate_by_code` returns `tenant_status` strictly as **contextual information** for the verification portal UI (e.g., an institutional notice banner), rather than automatically invalidating earned student credentials. Individual certificate `REVOKED` status and HMAC integrity checks continue to apply identically.
3. **Immutable Snapshot & Keyed HMAC Seal:** `snapshot_json` freezes issuance metadata and is signed via `integrity_seal = HMAC-SHA256(CERT_SIGNING_SECRET, canonicalJson(snapshot_json))`, verified with `crypto.timingSafeEqual` on every lookup. Tampering fails closed as `TAMPERED / INVALID` and records a `CERT_TAMPER_DETECTED` row in `platform_audit_logs`.
4. **128-bit Verification Code:** Generated via `crypto.randomBytes(16)` encoded in Crockford Base32 (`CMP-YYYY-<20-char>`), eliminating enumeration and collision risks.

---

## 9. Indexing Strategy & Schema Evolution Seams

- **Leading `tenant_id` Composite Indexes:** All tenant indexes start with `tenant_id` to prune scans to a single college partition first.
- **Partial Indexes:** `idx_events_discovery` (`WHERE status = 'PUBLISHED'`), `idx_outbox_pending_poll` (`WHERE status = 'PENDING'`), `uq_registrations_active_seat` (`WHERE status = 'CONFIRMED'`), `uq_certificates_active_per_reg` (`WHERE status IN ('PENDING', 'ISSUED')`), `uq_certificates_superseded_by` (`WHERE superseded_by_id IS NOT NULL`), and `idx_auth_verifications_token_purpose` (`WHERE consumed_at IS NULL`).
- **Additive Seams:** `MVP+1` adds `departments` table + `ALTER TYPE club_join_policy ADD VALUE 'APPROVAL_REQUIRED'` and `club_membership_status ADD VALUE 'PENDING'`; Phase 2 adds `WAITLISTED` to `registration_status`; Phase 3 connects `AnalyticsModule` to a PostgreSQL Read Replica and `daily_tenant_metrics`.
