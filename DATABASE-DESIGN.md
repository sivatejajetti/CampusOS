# CampusOS — PostgreSQL Database Architecture & Design

**Document Status:** Phase 1.2 Database Design Specification  
**Version:** 1.0  
**Related Documents:** [ERD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ERD.md), [DATA-DICTIONARY.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/DATA-DICTIONARY.md), [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [TECHNICAL-DECISIONS.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/TECHNICAL-DECISIONS.md), [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md)  

---

## 1. Database Architecture Overview

CampusOS uses **PostgreSQL 16** with **Prisma ORM** under a **Shared Database, Shared Schema** multi-tenancy architecture. Every design choice prioritizes structural tenant isolation, ACID correctness under campus fest bursts, and operational simplicity for a solo developer.

### 1.1 Table Partitioning: Global vs. Tenant-Scoped (17 Tables Total)

| Security Zone | Tables | `tenant_id` Scope | Access Path |
| :--- | :--- | :--- | :--- |
| **Global / Platform-Level (5 tables)** | `tenants`, `users`, `auth_accounts`, `auth_sessions`, `auth_verifications` | No `tenant_id` (platform-wide entities) | `IdentityAuthModule`, `TenancyModule` (slug/domain lookup), and `PlatformAdminModule` via audited `platformDb`. |
| **Tenant-Scoped (12 tables)** | `tenant_invites`, `tenant_memberships`, `clubs`, `club_memberships`, `events`, `event_staff`, `registrations`, `attendance_records`, `certificates`, `outbox_events`, `email_deliveries`, `audit_logs` | Mandatory `tenant_id` (`NOT NULL` on 11 tables; nullable on `audit_logs` only for rare global Super Admin actions) | `tenantDb` (Prisma `$extends`) inside `withTenantTx` running as least-privilege role `campusos_app` with `FORCE ROW LEVEL SECURITY`. |

### 1.2 Deliberate Anti-Bloat Discipline (MVP Scope)
No speculative tables are created for postponed features:
- **Departments:** Modeled via `clubs.department_tag` (`varchar(80)`) rather than a separate `departments` hierarchy table in MVP (`MVP+1` adds an optional `departments` table and FK cleanly).
- **Waitlists / Custom Forms / Payments:** Deferred to Phase 2/3; `registration_status`, `club_join_policy`, and `club_membership_status` enums can be extended additively via `ALTER TYPE ... ADD VALUE` without rewriting table structures.
- **Analytics:** Served from indexed transactional tables + Redis TTL caches (`60s–300s`); `daily_tenant_metrics` rollup tables are deferred until attendance volume warrants OLAP aggregation.

---

## 2. Database Roles & Least-Privilege Access Control

PostgreSQL RLS is ineffective if the application connects as a database superuser or table owner without `FORCE ROW LEVEL SECURITY`. CampusOS enforces a strict **three-role separation**:

| PostgreSQL Role | Privileges | Used By | RLS Enforcement |
| :--- | :--- | :--- | :--- |
| **`campusos_migrator`** | Schema/table owner (`CREATE`, `ALTER`, `DROP`, `MIGRATE`); **never** exposed to `api` or `worker` runtimes. | CI/CD release job (`prisma migrate deploy` via `DATABASE_MIGRATE_URL`) & local migrations. | Owns tables and RLS policies. |
| **`campusos_app`** | `NOSUPERUSER`, `NOBYPASSRLS`, `NOCREATEDB`, `NOCREATEROLE`. Granted `SELECT, INSERT, UPDATE, DELETE` on operational tables, and **`SELECT, INSERT` ONLY on `audit_logs`**. | Runtime NestJS `api` and BullMQ `worker` (`DATABASE_URL`), plus `SECURITY DEFINER` execute grants where listed below. | **Strict `FORCE ROW LEVEL SECURITY`** on all 12 tenant tables. |
| **`campusos_definer`** | Restricted owner of the 3 narrow `SECURITY DEFINER` functions (`search_path = pg_catalog, public` locked down). | Invoked by `campusos_app` only for cross-tenant public verification, invite token resolution, and outbox relay claiming. | Bypasses RLS *strictly inside* audited minimal-projection functions. |

---

## 3. Multi-Tenant Isolation & Defense-in-Depth

Tenant boundaries are enforced across three independent layers so a defect in any single layer cannot expose cross-tenant data:

### 3.1 Layer 1 — Application Context & Prisma Client Extension (`tenantDb`)
- HTTP requests pass through `TenantGuard` / `TenantInterceptor`, which resolves `:tenantSlug`, verifies `tenants.status = 'ACTIVE'`, checks active membership, and binds `{ tenantId, userId, requestId }` into Node `AsyncLocalStorage` (`TenantContext`).
- BullMQ background jobs enter via `WorkerRunner.runTenantJob(job)`, which validates `job.data.tenantId` and binds `TenantContext` before calling any domain service.
- Domain modules are prohibited (via ESLint `no-restricted-imports`) from importing raw `PrismaClient`; they inject `tenantDb` (a Prisma `$extends` client) that:
  1. Injects `where: { tenantId }` and `data: { tenantId }` automatically.
  2. Throws `TenantContextMissingError` immediately if `TenantContext` has no valid UUID `tenantId` (fail-closed).

### 3.2 Layer 2 — PostgreSQL `FORCE ROW LEVEL SECURITY`
All 12 tenant-scoped tables enable both `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`.

| Policy Scope | Policy Predicate Expression | Fail-Closed Behavior |
| :--- | :--- | :--- |
| **Standard 11 Tenant Tables** (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) | `USING (tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid)`<br>`WITH CHECK (tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid)` | When `app.current_tenant_id` is unset (`''`), `NULLIF` yields `NULL`. Since `tenant_id = NULL` evaluates to `UNKNOWN` (`false`), reads return `0` rows and writes abort with PostgreSQL error `42501`. |
| **`audit_logs`** (`SELECT`, `INSERT` only) | `USING (tenant_id IS NOT NULL AND tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid)`<br>`WITH CHECK (tenant_id IS NOT NULL AND tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid)` | Global Super Admin audit rows (`tenant_id IS NULL`) are invisible to `campusos_app`. Lack of `UPDATE`/`DELETE` grants enforces immutability in Postgres. |

### 3.3 Layer 3 — Composite Foreign-Key Referential Integrity
Even if an attacker supplies a valid UUID belonging to Tenant B or Event B in an API payload, PostgreSQL rejects the foreign key at insert/update time:
- Every child relation uses composite foreign keys anchored on `tenant_id`:
  - `club_memberships(tenant_id, club_id)` -> `clubs(tenant_id, id)`
  - `club_memberships(tenant_id, user_id)` -> `tenant_memberships(tenant_id, user_id)`
  - `events(tenant_id, club_id)` -> `clubs(tenant_id, id)`
  - `registrations(tenant_id, event_id)` -> `events(tenant_id, id)` and `(tenant_id, user_id)` -> `tenant_memberships(tenant_id, user_id)`
- **3-Column Event-Bound Integrity:**
  - `attendance_records(tenant_id, event_id, registration_id)` -> `registrations(tenant_id, event_id, id)`
  - `certificates(tenant_id, event_id, registration_id)` -> `attendance_records(tenant_id, event_id, registration_id)`
  - *Guarantee:* It is physically impossible for a gate scan at Event B to mark a registration from Event A as checked in, or for a certificate to exist without verified attendance for that exact tenant and event.

---

## 4. How PostgreSQL RLS Interacts with Prisma Transactions & `withTenantTx`

### 4.1 Why Standalone `set_config` Breaks Under Prisma Pooling
In Prisma, calling `prisma.$executeRaw(SELECT set_config(...))` followed by `prisma.event.findMany()` outside a transaction is **unsafe**: Prisma's query engine checks out a connection from the pool (or PgBouncer transaction pool) per statement. Statement 1 and Statement 2 can hit two *different* PostgreSQL backend processes—leaving Statement 2 with an empty or stale `app.current_tenant_id`.

### 4.2 Deterministic Execution Model (`withTenantTx` + `$extends`)
1. **Explicit Transaction Pinning (`withTenantTx`):**
   - `DatabaseService.withTenantTx(fn)` reads `tenantId` from `TenantContext` (throwing `TenantContextMissingError` if absent), opens an interactive Prisma `$transaction`, and runs `SELECT set_config('app.current_tenant_id', $1, true)` as its first SQL statement.
   - The third argument `true` makes the configuration **transaction-local** (`SET LOCAL`), guaranteeing it remains pinned to that single PostgreSQL backend for the entire transaction and automatically resets on `COMMIT` or `ROLLBACK`—zero cross-tenant leakage under PgBouncer transaction pooling.
2. **Transaction Reuse via `AsyncLocalStorage`:**
   - `withTenantTx` stores the active interactive transaction client (`tx`) inside `AsyncLocalStorage`.
   - When a service calls multiple repositories or cross-module public facades (e.g., `EventsModule` + `AuditLogModule`) within one flow, downstream `tenantDb` calls detect the open `tx` in `AsyncLocalStorage` and execute directly on it—preventing nested transactions and eliminating duplicate `set_config` round-trips.
3. **Fail-Closed Auto-Wrapping for Standalone Reads:**
   - If a controller executes a simple read (e.g., `GET /events`) without explicitly opening `withTenantTx`, the Prisma `$extends` `$allModels.$allOperations` hook detects `activeTx === undefined`, validates `TenantContext.tenantId`, and automatically wraps that single query in `$transaction(set_config(..., true) + query)`.
   - Thus, **100% of tenant-scoped Prisma queries execute inside a transaction with active `set_config`**.
4. **Raw SQL Governance:**
   - `$queryRawUnsafe` and `$executeRawUnsafe` are banned repository-wide via ESLint.
   - Parameterized `$queryRaw` / `$executeRaw` are permitted **only** on the `tx` client inside `withTenantTx` (never on root `PrismaClient`), guaranteeing `set_config` is active on that pinned connection, and must still include `WHERE tenant_id = $tenantId` for B-tree index usage.
5. **Cross-Tenant & Pre-Tenant `SECURITY DEFINER` Bridges:**
   Three narrow operations cannot know `tenant_id` beforehand or must execute across tenants without granting broad `BYPASSRLS` to `campusos_app`:
   - `verify_certificate_by_code(p_code varchar)`: Looks up `certificates` joined with `tenants` for `/v1/public/verify/:code`, returning strictly the 7 non-PII public fields (`status`, `snapshot_json`, `integrity_seal`, `verification_code`, `revoked_at`, `revocation_reason_code`, `tenant_status`).
   - `resolve_tenant_invite_by_token(p_token_hash char(64))`: Resolves `(tenant_id, target_role, invited_email, expires_at, revoked_at)` from an invite hash so `TenancyModule` can immediately transition into `withTenantTx(tenantId, ...)` to consume the invite atomically under RLS.
   - `claim_pending_outbox_events(p_batch_size int, p_min_age_sec int)` & `mark_outbox_dispatched(...)`: Allows the 5-second worker `outbox:relay` poller to claim overdue `PENDING` outbox rows across tenants using `FOR UPDATE SKIP LOCKED` while `outbox_events` keeps `FORCE RLS` enforced against all `campusos_app` API queries. Once claimed, the resulting BullMQ job executes via `runTenantJob(tenantId)` inside `withTenantTx`.

---

## 5. Scoped RBAC Data Model

CampusOS satisfies real campus multi-role semantics (where one student is simultaneously a `Student` globally, `Club Admin` in Club A, and `Event Organizer` for Event X) through four relational layers:

1. **Platform Scope (`users.platform_role`):** `'SUPER_ADMIN'` or `'NONE'`.
2. **Tenant Scope (`tenant_memberships.role`):** `'COLLEGE_ADMIN'` or `'MEMBER'` *(represents the base `Student` role in [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md))*. A unique constraint `(tenant_id, user_id)` enforces one status/role per college, and `status = 'SUSPENDED'` blocks access even if domain auto-join is enabled.
3. **Club Scope (`club_memberships.role`):** `'CLUB_ADMIN'`, `'EVENT_ORGANIZER'`, or `'MEMBER'`, tied to `(tenant_id, club_id)` and `(tenant_id, user_id)`.
4. **Event Scope (`event_staff.role`):** `'EVENT_ORGANIZER'`, allowing delegation to a single `(tenant_id, event_id)` without elevating club-wide privileges.

**Authorization Resolution:** Effective permissions for `(tenantId, userId)` are cached in Redis (`TTL 60s`, invalidated immediately whenever `tenant_memberships`, `club_memberships`, or `event_staff` changes) so `RolesGuard` and `ResourceScopeGuard` evaluate checks in sub-millisecond time.

---

## 6. Concurrency Control & Transaction Boundaries

### 6.1 Concurrency-Critical Operations Matrix

| Operation | Transaction Required? | Protection Strategy & Lock Ordering | Invariant Preserved |
| :--- | :---: | :--- | :--- |
| **1. Event Registration** (`POST /registrations`) | **Yes** (`withTenantTx`, `READ COMMITTED`) | 1. Verify club membership if `CLUB_MEMBERS_ONLY`.<br>2. Atomic conditional `UPDATE events SET registered_count = registered_count + 1 WHERE id = $1 AND tenant_id = $2 AND status = 'PUBLISHED' AND (registration_opens_at IS NULL OR now() >= registration_opens_at) AND (registration_closes_at IS NULL OR now() <= registration_closes_at) AND (capacity IS NULL OR registered_count < capacity) RETURNING id`.<br>3. `INSERT INTO registrations` (unique partial index `WHERE status = 'CONFIRMED'` aborts simultaneous duplicate clicks from same student with `23505`, rolling back step 2).<br>4. `INSERT INTO outbox_events`. | Zero seat overselling (`registered_count <= capacity`); at most 1 active seat per student; zero lost confirmation emails. |
| **2. Registration Cancellation** (`POST /registrations/:id/cancel`) | **Yes** (`withTenantTx`) | 1. Reject if `attendance_records` exists (`checked_in_count` invariant).<br>2. Conditional `UPDATE registrations SET status = 'CANCELLED', cancelled_at = now(), ticket_secret = <new_random_hex> WHERE id = $1 AND tenant_id = $2 AND user_id = $3 AND status = 'CONFIRMED' RETURNING event_id`.<br>3. Only if 1 row updated: `UPDATE events SET registered_count = registered_count - 1 WHERE id = $1 AND tenant_id = $2`. | Concurrent double-cancels decrement `registered_count` at most once; old QR token fails HMAC instantly. |
| **3. QR & Manual Check-In** (`POST /check-ins`) | **Yes** (`withTenantTx`) | 1. Fetch `registrations` and verify HMAC + `status = 'CONFIRMED'`.<br>2. `INSERT INTO attendance_records (...) ON CONFLICT (tenant_id, registration_id) DO NOTHING RETURNING id`.<br>3. Only if inserted: `UPDATE events SET checked_in_count = checked_in_count + 1`. (If manual, also `INSERT INTO audit_logs`).<br>4. If conflict (`0` inserted): read existing `attendance_records` and return `409 ALREADY_CHECKED_IN`. | Idempotent parallel gate scans; accurate `checked_in_count`; zero duplicate attendance rows. |
| **4. Manual Check-In Reversal** (`DELETE /check-ins/:regId`) | **Yes** (`withTenantTx`) | 1. Delete `attendance_records` (`ON DELETE RESTRICT` blocks reversal if a certificate exists).<br>2. Only if deleted: decrement `events.checked_in_count = checked_in_count - 1`.<br>3. `INSERT INTO audit_logs` (`CHECKIN_REVERSED`). | Prevents orphaned certificates; keeps `checked_in_count` exact. |
| **5. Batch Certificate Issuance** (`POST /certificates/issue`) | **Yes** (`withTenantTx`) | 1. Lock/query `attendance_records` lacking active (`PENDING`/`ISSUED`) certificates.<br>2. Bulk insert `certificates` (`PENDING`, 128-bit CSPRNG code, frozen `snapshot_json`, `integrity_seal`) — partial unique index prevents concurrent double-clicks from duplicating active jobs.<br>3. Bulk insert `outbox_events` (`certificates:render`) + `audit_logs`. | Every eligible attendee gets at most 1 active certificate; batch survives API restarts. |
| **6. Worker Certificate Finalization** (`certificates:render`) | **Yes** (`runTenantJob` + `withTenantTx`) | 1. Pre-check `status === 'PENDING'` before rendering PDF + uploading to deterministic R2 key (`certificates/{tenantId}/{eventId}/{certId}.pdf`).<br>2. Atomic transition `UPDATE certificates SET status = 'ISSUED', pdf_storage_key = $1, issued_at = now() WHERE id = $2 AND tenant_id = $3 AND status = 'PENDING' RETURNING id`.<br>3. Only if updated: `INSERT INTO outbox_events` (`notifications:certificate-issued`). | Exactly-once transition from `PENDING -> ISSUED`; duplicate BullMQ runs never send duplicate emails. |
| **7. Certificate Revocation / Re-issuance** | **Yes** (`withTenantTx`) | Revoke transitions `ISSUED -> REVOKED` + `audit_logs`; Re-issue revokes prior cert (`ISSUED_IN_ERROR`), inserts new `PENDING` cert (`superseded_by_id` linked on old cert inside same tx), and inserts `outbox_events`. | Atomic swap preserves public auditability and partial unique index invariant. |
| **8. Invite Token Redemption** | **Yes** (`withTenantTx`) | 1. `resolve_tenant_invite_by_token` resolves `tenant_id`.<br>2. Inside `withTenantTx(tenantId)`: `UPDATE tenant_invites SET use_count = use_count + 1 WHERE id = $1 AND tenant_id = $2 AND revoked_at IS NULL AND expires_at > now() AND (max_uses IS NULL OR use_count < max_uses)`.<br>3. Upsert/insert `tenant_memberships` (reject if already `SUSPENDED`). | Prevents exceeding `max_uses` on popular campus invite links. |
| **9. Google OAuth Pre-Hijack Guard** | **Yes** (Global Auth Tx) | Inside `IdentityAuthModule` transaction: if `users` exists for verified Google email with `email_verified = false`, lock `users` row (`FOR UPDATE`), wipe stale `auth_accounts` (`provider_id = 'credential'`) & `auth_sessions`, mark `email_verified = true`, and link `google` account. | Eliminates pre-account-takeover via unverified email stubs. |

### 6.2 Deadlock Prevention & Connection Pool Rules
- **Consistent Lock Order:** Mutations always lock parent before child (`tenants -> events -> registrations -> attendance_records -> certificates`), and never acquire locks on multiple `events` rows in a single transaction.
- **Zero External I/O Inside Transactions:** S3/R2 uploads, Resend HTTP API calls, and `PDFKit` CPU rendering **always execute outside PostgreSQL transactions**. Transactions open only for fast local state transitions (<10ms), keeping PgBouncer transaction pool utilization healthy under 150 req/sec fest spikes.

---

## 7. Certificate Verification & Transactional Outbox Mechanics

### 7.1 Database-Backed Verification + HMAC Integrity Seal
1. **Why Authoritative DB Verification:** External recruiters inspect `/verify/{code}` so revocations (`ATTENDANCE_INVALIDATED`, `MISCONDUCT`, `ISSUED_IN_ERROR`) take effect instantaneously without waiting for CRL caches.
2. **Why `snapshot_json` + `integrity_seal`:** Rather than joining mutable `users.full_name` or `events.title` at read time, `CertificatesModule` freezes canonical issuance facts in `snapshot_json` and signs them with `HMAC-SHA256(CERT_SIGNING_SECRET, canonicalJson(snapshot_json))`. During `GET /v1/public/verify/:code`, the API recomputes the HMAC over `snapshot_json` and compares using `crypto.timingSafeEqual`. Any unauthorized row modification immediately fails closed as `TAMPERED / INVALID`.
3. **128-bit Verification Code:** Generated from `crypto.randomBytes(16)` encoded in Crockford Base32 (`CMP-YYYY-<20-char>`), giving 100+ bits of unguessable entropy inside the prefixed URL without exposing sequential counts or UUIDs.

### 7.2 Outbox Relay & Email Idempotency Lifecycle
1. Domain transaction commits entity change + `outbox_events` (`status = 'PENDING'`, unique `idempotency_key`).
2. Post-commit fast-path immediately calls `queue.add(eventType, payload, { jobId: idempotencyKey })` and marks `status = 'DISPATCHED'`.
3. If fast-path fails (API crash / Redis blip), the worker's 5-second `outbox:relay` repeatable job invokes `claim_pending_outbox_events(100, 2)` (`FOR UPDATE SKIP LOCKED` on `idx_outbox_pending_poll`), enqueues missing jobs to BullMQ with identical `jobId`, and marks `DISPATCHED` (or increments `attempts` / moves to `DEAD` after max attempts).
4. `NotificationsModule` email workers insert/check `email_deliveries` by `idempotency_key` and pass `Idempotency-Key` to Resend so retries never duplicate user emails.

---

## 8. Indexing Strategy & Schema Evolution Seams

### 8.1 High-Priority Index Rationale
- **Leading `tenant_id` Composite Indexes:** Every tenant index starts with `tenant_id` (e.g., `(tenant_id, status, starts_at)` on `events`), ensuring PostgreSQL narrows B-tree scans to one college partition before filtering status or dates.
- **Partial Indexes for Hot Paths:**
  - `idx_events_discovery` (`WHERE status = 'PUBLISHED'`) shrinks event feed indexes by excluding drafts/cancelled/completed historical events.
  - `idx_outbox_pending_poll` (`WHERE status = 'PENDING'`) keeps the 5-second relay scan constant-time regardless of millions of historical `DISPATCHED` rows.
  - `uq_registrations_active_seat` (`WHERE status = 'CONFIRMED'`) and `uq_certificates_active_per_reg` (`WHERE status IN ('PENDING', 'ISSUED')`) enforce business uniqueness cleanly while preserving full audit history of cancelled/revoked rows.
- **GIN Index:** `idx_tenants_allowed_domains_gin` enables fast `@>` domain lookup during verified user auto-enrollment.

### 8.2 Additive Evolution Seams (No Breaking Migrations)
- **MVP+1 (`departments` & `APPROVAL_REQUIRED`):** Add `departments` table + nullable `clubs.department_id` (backfilled from `department_tag`); run `ALTER TYPE club_join_policy ADD VALUE 'APPROVAL_REQUIRED'` and `ALTER TYPE club_membership_status ADD VALUE 'PENDING'`.
- **Phase 2 (Waitlists & Rotating QR):** `ALTER TYPE registration_status ADD VALUE 'WAITLISTED'` and `registration.waitlist_position`; add optional `events.qr_mode` (`STATIC_SIGNED | ROTATING_TOTP`).
- **Phase 3 (Analytics Scale):** Connect `AnalyticsModule` to a PostgreSQL Read Replica and add nightly BullMQ rollup jobs into `daily_tenant_metrics` without modifying transactional tables.
