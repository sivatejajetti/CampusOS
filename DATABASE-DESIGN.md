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
| **`campusos_app`** | `LOGIN`, `NOSUPERUSER`, `NOBYPASSRLS`, `NOCREATEDB`, `NOCREATEROLE`.<br>- `SELECT, INSERT, UPDATE, DELETE` on operational tables (except `attendance_records`, `certificates`, `audit_logs`, `platform_audit_logs`).<br>- **`SELECT, INSERT, UPDATE` ONLY** on `attendance_records` and `certificates` (no `DELETE` — preserves credential & attendance history).<br>- **`SELECT, INSERT` ONLY** on `audit_logs` & `platform_audit_logs` (append-only).<br>- **`EXECUTE` ONLY** on the 4 audited `SECURITY DEFINER` functions below. | Runtime NestJS `api` and BullMQ `worker` (`DATABASE_URL`). | **Strict `FORCE ROW LEVEL SECURITY`** on all 12 tenant-scoped tables. Zero cross-tenant table grants. |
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
- **Certificate & Attendance History Protection:** `certificates(tenant_id, superseded_by_id) -> certificates(tenant_id, id)` uses **`ON DELETE RESTRICT`** (never `ON DELETE SET NULL`, which in standard PostgreSQL composite FKs attempts to null `tenant_id` as well as `superseded_by_id` and fails/corrupts tenant isolation). Combined with revoking `DELETE` on both `certificates` and `attendance_records` from `campusos_app`, attendance reversals use soft-reversal columns (`reversed_at`, `reversed_by_user_id`, `reversal_reason`) and certificate history remains immutable.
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
   - **`certificates:render`:** Pre-checks `certificates.status` and skips rendering/upload if already `'ISSUED'`, `'REVOKED'`, or `'FAILED'`. Writes to deterministic R2 key `certificates/{tenantId}/{eventId}/{certId}.pdf`; performs an atomic conditional transition `UPDATE certificates SET status = 'ISSUED', pdf_storage_key = $1, issued_at = now() WHERE id = $2 AND tenant_id = $3 AND status = 'PENDING' RETURNING id`. If `0` rows updated (e.g., revoked mid-render while `PENDING`), the worker **never** flips `'REVOKED'` back to `'ISSUED'`, **never** inserts a `notifications:certificate-issued` outbox row, and returns as an idempotent no-op. (Any orphaned R2 object from a mid-render revocation is harmless because public verification reads DB status and never exposes `pdf_storage_key` on revoked certificates.)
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
| **2. Registration Cancellation** (`POST /registrations/:id/cancel`) | **Yes** (`withTenantTx`) | Lock order: `events FOR UPDATE` -> `registrations FOR UPDATE`. Reject `409 ALREADY_CANCELLED` if cancelled; reject `409 CHECKED_IN_CANNOT_CANCEL` if `attendance_records` exists with `reversed_at IS NULL`. Conditional `UPDATE registrations SET status = 'CANCELLED', cancelled_at = now(), ticket_secret = <new_hex> ... WHERE status = 'CONFIRMED'`. Only if 1 row updated: `UPDATE events SET registered_count = registered_count - 1`. | Concurrent cancels decrement `registered_count` at most once; `checked_in_count <= registered_count` holds at every statement; old QR token fails HMAC immediately. |
| **3. QR & Manual Check-In** (`POST /check-ins`, `/check-ins/manual`) | **Yes** (`withTenantTx`) | Lock order: `events FOR UPDATE` -> `registrations FOR UPDATE`. Verify HMAC (QR) + `status = 'CONFIRMED'` (`409 REGISTRATION_CANCELLED` / `422 INVALID_TICKET`). Check `attendance_records`: active -> `409 ALREADY_CHECKED_IN`; reversed (`reversed_at IS NOT NULL`) -> `409 ATTENDANCE_REVERSED` (final for MVP). `INSERT INTO attendance_records` + `UPDATE events SET checked_in_count = checked_in_count + 1` (plus `audit_logs` if `MANUAL`). | Serializes against cancellation; zero duplicate check-ins; exact `checked_in_count`; reversed registrations stay final. |
| **4. Attendance Reversal** (`POST /check-ins/:regId/reverse`) | **Yes** (`withTenantTx`) | Lock order: `events FOR UPDATE` -> `registrations FOR UPDATE` -> `attendance_records FOR UPDATE` -> `certificates FOR UPDATE` (`ORDER BY id`). Missing -> `404`; already reversed -> `409 ATTENDANCE_ALREADY_REVERSED`. Active `PENDING`/`ISSUED` cert blocks `EVENT_ORGANIZER` (`409 ACTIVE_CERTIFICATE_EXISTS`); `CLUB_ADMIN`/`COLLEGE_ADMIN` with `revokeCertificate: true` atomically revokes (`ATTENDANCE_INVALIDATED`). Conditional `UPDATE attendance_records SET reversed_at = now(), reversed_by_user_id = $actor, reversal_reason = $reason WHERE reversed_at IS NULL`. Only if 1 row updated: `UPDATE events SET checked_in_count = checked_in_count - 1` + `audit_logs` (`CHECKIN_REVERSED`). | Serializes against issuance & check-in; preserves attendance & certificate FK history; decrements `checked_in_count` at most once. |
| **5. Certificate Issuance** (`POST /certificates/issue`) | **Yes** (`withTenantTx`) | Lock order: `events FOR UPDATE` -> `registrations FOR UPDATE` (`ORDER BY id`) -> `attendance_records FOR UPDATE` (`ORDER BY registration_id`) -> existing `certificates FOR UPDATE` (`ORDER BY id`). Validate `reversed_at IS NULL` (`409 ATTENDANCE_REVERSED` on single issue; skip on batch) and no active `PENDING`/`ISSUED` cert (`409 ACTIVE_CERTIFICATE_EXISTS` on single; skip on batch). Insert `certificates` (`PENDING`, 128-bit CSPRNG code, frozen `snapshot_json`, `integrity_seal`) + `outbox_events` (`certificates:render`) + `audit_logs` in the same transaction. | Serializes against reversal; reversed attendance never receives a certificate; at most 1 active certificate per registration; durable outbox handoff. |
| **6. Worker Certificate Finalization** (`certificates:render`) | **Yes** (`runTenantJob` + `withTenantTx`) | Pre-check skips `'ISSUED'`, `'REVOKED'`, or `'FAILED'`. After R2 upload, conditional `UPDATE certificates SET status = 'ISSUED', pdf_storage_key = $1, issued_at = now() WHERE id = $2 AND tenant_id = $3 AND status = 'PENDING' RETURNING id`; only when 1 row updates does it insert the `cert-email` outbox event. Zero rows updated (e.g., revoked mid-render) exits as an idempotent no-op. | Cannot resurrect `'REVOKED'` to `'ISSUED'`; atomic `PENDING -> ISSUED` transition; duplicate runs never emit duplicate emails. |
| **7. Certificate Revocation / Re-issuance** | **Yes** (`withTenantTx`) | Revoke transitions `ISSUED -> REVOKED` + `audit_logs`; Re-issue revokes prior cert (`ISSUED_IN_ERROR`), inserts new `PENDING` cert (`superseded_by_id` linked on old cert inside same tx), and inserts `outbox_events`. | Preserves credential history; atomic swap keeps partial unique index valid. |
| **8. Invite Token Redemption** | **Yes** (`withTenantTx`) | 1. `resolve_tenant_invite_by_token` fetches `tenant_id`.<br>2. Inside `withTenantTx(tenantId)`: atomic `UPDATE tenant_invites SET use_count = use_count + 1 WHERE id = $1 AND tenant_id = $2 AND revoked_at IS NULL AND expires_at > now() AND (max_uses IS NULL OR use_count < max_uses)`.<br>3. Insert `tenant_memberships` (reject if `SUSPENDED`). | Prevents exceeding `max_uses` on concurrent invite claims. |
| **9. Google OAuth Pre-Hijack Guard** | **Yes** (Global Auth Tx) | Lock `users` row (`FOR UPDATE`); if `email_verified = false`, wipe stale `credential` `auth_accounts` & `auth_sessions`, set `email_verified = true`, and link `google` account. | Eliminates pre-account-takeover via unverified stubs. |

### 7.1 Attendance Lifecycle, Reversal, Cancellation & Certificate Issuance Row-Locking Protocol
Because `attendance_records` is **never hard-deleted** (preserving `fk_certificates_attendance ON DELETE RESTRICT` and full historical auditability), and because PostgreSQL evaluates `CHECK (checked_in_count >= 0 AND checked_in_count <= registered_count)` **immediately after each SQL statement**, QR check-in, manual check-in, attendance reversal, registration cancellation, and certificate issuance all share one strict lock order inside `withTenantTx` (`READ COMMITTED`):

1. **Lock `events` row** (`SELECT ... FROM events WHERE tenant_id = $1 AND id = $2 FOR UPDATE`).
2. **Lock `registrations` row(s)** (`ORDER BY id FOR UPDATE`).
3. **Lock `attendance_records` row(s)** where applicable (`ORDER BY registration_id FOR UPDATE`).
4. **Lock existing `certificates` row(s)** where applicable (`ORDER BY id FOR UPDATE`).
5. **Validate current state** (status, QR HMAC signature, `reversed_at IS NULL`, active `certificates`).
6. **Perform state changes** (insert `PENDING` certificate + `outbox_events` in the same tx; soft-reverse attendance; revoke certificates; cancel registration).
7. **Update `events` counters and insert `audit_logs`, then commit.**

**Race Outcomes (Deterministic Winner-Takes-All):**
- **Check-In vs. Cancellation:** Both serialize on `events FOR UPDATE -> registrations FOR UPDATE`. If check-in wins, cancellation sees active `attendance_records` (`reversed_at IS NULL`) and returns `409 CHECKED_IN_CANNOT_CANCEL`. If cancellation wins, check-in sees `registrations.status = 'CANCELLED'` (and rotated `ticket_secret`) and returns `409 REGISTRATION_CANCELLED` (or `422 INVALID_TICKET`).
- **Certificate Issuance vs. Attendance Reversal:** Both serialize on `events FOR UPDATE -> registrations FOR UPDATE -> attendance_records FOR UPDATE -> certificates FOR UPDATE`.
  - *If Certificate Issuance wins first:* It inserts the `PENDING` certificate and `outbox_events` row and commits. Attendance Reversal then runs, sees the active `PENDING` certificate, and either returns `409 ACTIVE_CERTIFICATE_EXISTS` (for `EVENT_ORGANIZER` or without `revokeCertificate: true`) or—for `CLUB_ADMIN`/`COLLEGE_ADMIN` with `revokeCertificate: true`—atomically revokes it (`status = 'REVOKED'`, `revocation_reason_code = 'ATTENDANCE_INVALIDATED'`), reverses attendance, and decrements `checked_in_count`. If a worker was already rendering the PDF for that `PENDING` certificate, its final conditional `UPDATE ... WHERE status = 'PENDING'` affects `0` rows, so it **cannot** overwrite `'REVOKED'` back to `'ISSUED'` and emits no email.
  - *If Attendance Reversal wins first:* It sets `reversed_at = now()`, decrements `checked_in_count`, and commits. Certificate Issuance then runs, sees `reversed_at IS NOT NULL`, and returns `409 ATTENDANCE_REVERSED` (single issuance) or skips the attendee as ineligible (batch issuance)—creating no `PENDING` certificate and no outbox event.

**Why No Cross-Table Database Trigger Is Added for `reversed_at` on `certificates`:**
- PostgreSQL `CHECK` constraints cannot reference another table (`attendance_records.reversed_at`), and adding `reversed_at` to a composite FK would break legitimate later reversals (mutating the referenced key).
- A `BEFORE INSERT` PL/pgSQL trigger is **not justified for MVP**: all certificate writes flow through `CertificatesModule` inside `withTenantTx` using the unified lock order above, which already eliminates the issuance-vs-reversal race completely. Avoiding triggers keeps business rules explicit in application code, lowers solo-developer migration/testing complexity, and remains easy to revisit if multiple independent services/writers ever insert into `certificates` directly.

**Checked-In Registration Cancellation & Issued Certificate Rules:**
1. **Active Attendance Blocks Cancellation:** A registration with an active `attendance_records` row (`reversed_at IS NULL`) cannot be cancelled directly (`409 CHECKED_IN_CANNOT_CANCEL`).
2. **Reverse Attendance First (`POST /check-ins/:regId/reverse`):**
   - Reversal sets `reversed_at = now()`, `reversed_by_user_id = $actor`, `reversal_reason = $reason` via conditional `UPDATE ... WHERE reversed_at IS NULL` and decrements `events.checked_in_count` exactly once.
   - **If a certificate is `PENDING` or `ISSUED`:** `EVENT_ORGANIZER` cannot revoke certificates per RBAC policy and receives `409 ACTIVE_CERTIFICATE_EXISTS`. A `CLUB_ADMIN` or `COLLEGE_ADMIN` must either revoke the certificate first or pass `revokeCertificate: true` to revoke it atomically inside the same transaction (`status = 'REVOKED'`, `revocation_reason_code = 'ATTENDANCE_INVALIDATED'`). Historical `REVOKED` certificates remain linked to the preserved `attendance_records` row.
   - **Reversal Is Final for MVP:** A reversed attendance record remains in `attendance_records`; `uq_attendance_tenant_reg` prevents inserting a new row, so subsequent check-in attempts return `409 ATTENDANCE_REVERSED`, and certificate issuance ignores `reversed_at IS NOT NULL`.
3. **Then Cancel Registration (`POST /registrations/:id/cancel`):**
   - Once `attendance_records` is reversed (or never existed), cancellation transitions `registrations.status = 'CONFIRMED' -> 'CANCELLED'`, rotates `ticket_secret`, and decrements `events.registered_count` once.
   - *(If an admin triggers a combined "Reverse Attendance & Cancel" workflow in one transaction, `events.checked_in_count` **must** be decremented before—or inside the same `UPDATE` statement as—`events.registered_count` so `chk_events_checked_in_bounds` holds when `checked_in_count == registered_count`.)*

**Conflict Response Summary:**

| HTTP Response | Meaning |
| :--- | :--- |
| `404 ATTENDANCE_NOT_FOUND` | Reversal attempted when no attendance record exists. |
| `409 ALREADY_CHECKED_IN` | Duplicate QR or manual check-in for active attendance (`reversed_at IS NULL`). |
| `409 ATTENDANCE_ALREADY_REVERSED` | Duplicate reversal attempt on an already-reversed record. |
| `409 ATTENDANCE_REVERSED` | Check-in attempted on a registration whose attendance was previously reversed (final for MVP). |
| `409 ACTIVE_CERTIFICATE_EXISTS` | Attendance reversal blocked because a `PENDING`/`ISSUED` certificate exists and was not atomically revoked by an authorized admin. |
| `409 CHECKED_IN_CANNOT_CANCEL` | Registration cancellation attempted while active attendance exists. |
| `409 ALREADY_CANCELLED` / `409 REGISTRATION_CANCELLED` | Duplicate cancel / check-in attempted on a cancelled registration. |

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
