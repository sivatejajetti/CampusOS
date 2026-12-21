# CampusOS — System & Software Architecture

**Document Status:** Target Architecture Specification  
**Version:** 1.0  
**Related Documents:** [PRD.md](./PRD.md), [TECHNICAL-DECISIONS.md](./TECHNICAL-DECISIONS.md), [ROADMAP.md](./ROADMAP.md), [DATABASE-DESIGN.md](./DATABASE-DESIGN.md), [ERD.md](./ERD.md)  

---

## 1. Architectural Philosophy & Design Tenets

CampusOS is designed for a **solo founder/engineer** operating a serious multi-tenant B2B/B2C institutional SaaS:

1. **Modular Monolith First:** All backend business capabilities reside in a single NestJS codebase and deployable artifact, split into strictly encapsulated domain modules. Zero distributed microservice tax (no network RPC hops, no distributed tracing headaches, no split database schemas).
2. **Process Separation Where Physics Demands It:** Although code lives in one modular monolith, runtime execution separates into two processes built from the same Docker image: an **HTTP API server** (`api`) and a **BullMQ Background Worker** (`worker`), ensuring heavy PDF certificate generation and email fan-out never degrade live QR check-ins.
3. **Defense-in-Depth Tenant Isolation:** Tenant boundaries are enforced at three independent layers—API Routing/Guards, ORM Query Scoping (Prisma Client Extensions), and Database Row-Level Security (PostgreSQL RLS) + Composite Foreign Keys.
4. **Pragmatic Managed Infrastructure:** Zero Kubernetes, zero self-managed database clusters. Rely on Vercel (Edge/SSR frontend), Railway (API, Worker, PostgreSQL, Redis), Cloudflare R2 (zero-egress object storage), and Resend (transactional email).

---

## 2. High-Level System Architecture

### 2.1 System Topology Diagram

```mermaid
flowchart TB
    subgraph Clients["Client Layer"]
        WebUser["Students / Admins / Organizers\n(Desktop & Mobile Browsers)"]
        GateScanner["Gate Staff Mobile Browser\n(WebRTC Camera QR Scanner)"]
        Verifier["Public Certificate Verifier\n(Recruiters / Faculty)"]
    end

    subgraph Vercel["Vercel Edge & Compute (app.campusos.app)"]
        NextApp["Next.js App Router + TypeScript\nTailwind CSS + shadcn/ui"]
        EdgeMW["Next.js Middleware\n(Tenant Slug & Auth Cookie Routing)"]
    end

    subgraph Railway["Railway Private Network (api.campusos.app)"]
        API["NestJS Modular Monolith API\n(HTTP REST + Better Auth + Swagger)"]
        Worker["NestJS Headless Worker\n(BullMQ Job Consumers + PDFKit)"]
        Postgres[("PostgreSQL 16\nShared Schema + RLS")]
        Redis[("Redis 7\nCache, Sessions, Rate Limits, BullMQ")]
    end

    subgraph External["Managed Cloud Services"]
        R2["Cloudflare R2\n(Event Banners, Logos, Certificate PDFs)"]
        Email["Resend / SES\n(Transactional Email + DKIM/SPF)"]
        OAuth["Google OAuth 2.0\n(.edu / Campus Sign-In)"]
        Obs["Sentry + OpenTelemetry Logs\n(Errors & Structured Traces)"]
    end

    WebUser --> EdgeMW
    GateScanner --> EdgeMW
    Verifier --> EdgeMW
    EdgeMW --> NextApp
    NextApp -- "SSR / Client HTTPS + Shared Cookie (.campusos.app)" --> API
    NextApp -- "Direct Presigned Upload/Download" --> R2

    API -- "Prisma + RLS Context" --> Postgres
    API -- "Cache / Session / Rate Limit / Enqueue" --> Redis
    API -- "OAuth PKCE" --> OAuth
    API -- "Presigned URLs" --> R2

    Worker -- "Consume Jobs" --> Redis
    Worker -- "Update Status / Read Data" --> Postgres
    Worker -- "Upload Generated PDFs" --> R2
    Worker -- "Send Emails" --> Email

    API --> Obs
    Worker --> Obs
```

### 2.2 Workspace & Monorepo Layout

To maximize solo developer velocity and eliminate frontend/backend contract drift without heavy build orchestration, CampusOS uses a lightweight **pnpm workspace monorepo**:

- `apps/web` — Next.js App Router frontend (`app.campusos.app`). Handles SSR marketing/discovery pages, tenant dashboards, mobile-web QR scanner UI, and public `/verify/[code]` portal.
- `apps/api` — NestJS Modular Monolith backend (`api.campusos.app`). Contains two bootstrap entrypoints: HTTP API server and BullMQ Worker process.
- `packages/contracts` — Shared Zod validation schemas, TypeScript DTO types, permission enum constants, and error code catalogs imported by both `apps/web` and `apps/api`.
- `packages/config` — Shared ESLint, TypeScript (`tsconfig.base.json`), and formatting rules.
- `infra/` — `docker-compose.yml` (local PostgreSQL, Redis, MinIO S3-compatible emulator, Mailpit SMTP trap), production multi-stage `Dockerfile`, and database migration scripts.

---

## 3. NestJS Modular Monolith Architecture

### 3.1 Core Infrastructure vs. Domain Modules

```mermaid
flowchart LR
    subgraph Core["Platform Core & Shared Kernel"]
        TC["TenantContextModule\n(AsyncLocalStorage)"]
        DB["DatabaseModule\n(Prisma + RLS Wrapper)"]
        RD["RedisModule\n(Cache & Rate Limiter)"]
        QM["QueueModule\n(BullMQ Producers/Consumers)"]
        ST["StorageModule\n(Cloudflare R2 Presigner)"]
        AL["AuditLogModule\n(Immutable Security Trail)"]
    end

    subgraph Domains["Encapsulated Domain Modules"]
        Auth["IdentityAuthModule"]
        Ten["TenancyModule"]
        Org["OrganizationModule\n(Depts, Clubs, Rosters)"]
        Evt["EventsModule\n(Events, Registrations)"]
        Chk["CheckInModule\n(QR Sign/Verify, Attendance)"]
        Cert["CertificatesModule\n(PDF Gen, Public Verify)"]
        Notif["NotificationsModule\n(Email Dispatch)"]
        Anl["AnalyticsModule\n(Cached Aggregations)"]
        Plat["PlatformAdminModule\n(Super Admin Controls)"]
    end

    Plat --> Ten
    Auth --> Ten
    Org --> Ten
    Evt --> Org
    Chk --> Evt
    Cert --> Chk
    Anl -. "Reads / Event Listeners" .-> Evt
    Anl -. "Reads / Event Listeners" .-> Chk
    Notif -. "Subscribes via BullMQ / Events" .-> Evt
    Notif -. "Subscribes via BullMQ / Events" .-> Cert
```

### 3.2 Strict Module Boundary Rules
To prevent the modular monolith from decaying into a "big ball of mud":

1. **No Cross-Module Direct Prisma Access to Another Domain's Tables:** Only the owning module writes to its tables (e.g., only `EventsModule` mutates `Event` and `Registration`; `CheckInModule` invokes `EventsService.getRegistrationForCheckIn()` or reads via a narrow read-only query interface).
2. **Public Facade Exports Only:** Each domain module exports a single explicit Service/Facade (e.g., `OrganizationPublicApi`, `EventsPublicApi`) and internal repository classes stay private to the module.
3. **Cross-Cutting Side Effects via Domain Events & BullMQ:**
   - Synchronous in-process events (`EventEmitter2`) handle lightweight internal updates (e.g., `event.published` invalidating Redis discovery cache).
   - Asynchronous durable jobs (`BullMQ`) handle side effects requiring retries or heavy CPU (e.g., `RegistrationConfirmed` -> send confirmation email; `CertificatesBatchRequested` -> render PDFs).
4. **No Circular Module Dependencies:** Strict DAG dependency order: `PlatformCore` <- `Tenancy` <- `IdentityAuth` <- `Organization` <- `Events` <- `CheckIn` <- `Certificates`; `Analytics` and `Notifications` sit as leaf consumers.
5. **Future Microservice Extraction Seam:** Because `CertificatesModule` (CPU-bound PDF rendering) and `AnalyticsModule` (heavy OLAP reads) already communicate via BullMQ queues and narrow facades, either can be extracted into a separate service later with minimal refactoring if scale demands.

### 3.3 Module Responsibilities Inventory

| Module | Owned Entities | Core Responsibilities |
| :--- | :--- | :--- |
| **`IdentityAuthModule`** | `User`, `Session`, `Account`, `Verification` | Hosts Better Auth instance (Google OAuth, Email/Password, OTP), issues/validates `.campusos.app` cookies, handles account profile. |
| **`TenancyModule`** | `Tenant`, `TenantInvite` *(plus `TenantDomain` in Phase 2)* | Slug resolution, tenant status enforcement (`ACTIVE`/`SUSPENDED`), branding settings, plan quotas, domain auto-join verification. |
| **`PlatformAdminModule`** | `PlatformAuditLog` *(operates via privileged service)* | Super Admin endpoints: tenant provisioning, suspension, plan overrides, platform-wide operational telemetry & global audit trail. |
| **`OrganizationModule`** | `TenantMembership`, `Club`, `ClubMembership` *(plus `Department` tag/lookup)* | Tenant member roster, club directories, direct member management, scoped role assignments (`College Admin`, `Club Admin`). |
| **`EventsModule`** | `Event`, `EventStaff`, `Registration` | Event lifecycle (`DRAFT`/`PUBLISHED`/`CANCELLED`/`COMPLETED`), discovery queries, atomic seat reservation & cancellation, CSV roster export. |
| **`CheckInModule`** | `AttendanceRecord` | HMAC-SHA256 QR payload signing/verification, idempotent check-in endpoint, manual gate override, live attendance counts. |
| **`CertificatesModule`** | `Certificate` | Eligibility validation (`CHECKED_IN`), outbox-triggered BullMQ batch enqueue, PDFKit rendering + QR embedding + R2 upload, public `/verify/:code`, revocation. |
| **`NotificationsModule`** | `OutboxEvent`, `EmailDelivery` | Outbox relay + BullMQ consumers rendering React Email templates and calling Resend API with `Idempotency-Key`, exponential backoff, and DLQ handling. |
| **`AnalyticsModule`** | *(Read-only aggregations; `DailyTenantMetric` in Phase 2)* | Read-optimized event & college summary KPI endpoints backed by Redis TTL caches (60s–300s). |

---

## 4. Core Domain Data Model

### 4.1 Conceptual Entity-Relationship Diagram

> For the complete 18-table physical PostgreSQL ERD and column reference, see [ERD.md](./ERD.md) and [DATA-DICTIONARY.md](./DATA-DICTIONARY.md).

```mermaid
erDiagram
    TENANT ||--o{ TENANT_MEMBERSHIP : has
    TENANT ||--o{ CLUB : hosts
    TENANT ||--o{ EVENT : owns
    TENANT ||--o{ OUTBOX_EVENT : queues
    TENANT ||--o{ AUDIT_LOG : records

    USER ||--o{ TENANT_MEMBERSHIP : belongs_to
    USER ||--o{ CLUB_MEMBERSHIP : joins
    USER ||--o{ EVENT_STAFF : staffs
    USER ||--o{ REGISTRATION : registers

    CLUB ||--o{ CLUB_MEMBERSHIP : has_members
    CLUB ||--o{ EVENT : sponsors

    EVENT ||--o{ EVENT_STAFF : assigned_to
    EVENT ||--o{ REGISTRATION : receives
    REGISTRATION ||--o| ATTENDANCE_RECORD : verified_by
    ATTENDANCE_RECORD ||--o{ CERTIFICATE : earns

    TENANT {
        uuid id PK
        string slug UK
        string name
        string[] allowed_domains
        boolean auto_join_enabled
        enum status "ACTIVE | SUSPENDED"
        enum plan "PILOT | PRO | ENTERPRISE"
        jsonb settings
    }

    USER {
        uuid id PK
        string email UK
        string full_name
        enum platform_role "NONE | SUPER_ADMIN"
        boolean email_verified
    }

    TENANT_MEMBERSHIP {
        uuid id PK
        uuid tenant_id FK
        uuid user_id FK
        enum role "COLLEGE_ADMIN | MEMBER"
        enum status "ACTIVE | SUSPENDED"
    }

    CLUB {
        uuid id PK
        uuid tenant_id FK
        string department_tag
        string slug
        string name
        enum join_policy "OPEN"
    }

    CLUB_MEMBERSHIP {
        uuid id PK
        uuid tenant_id FK
        uuid club_id FK
        uuid user_id FK
        enum role "CLUB_ADMIN | EVENT_ORGANIZER | MEMBER"
        enum status "ACTIVE | REMOVED"
    }

    EVENT {
        uuid id PK
        uuid tenant_id FK
        uuid club_id FK
        string title
        enum status "DRAFT | PUBLISHED | CANCELLED | COMPLETED"
        enum visibility "COLLEGE_WIDE | CLUB_MEMBERS_ONLY"
        int capacity
        int registered_count
        timestamp starts_at
    }

    EVENT_STAFF {
        uuid id PK
        uuid tenant_id FK
        uuid event_id FK
        uuid user_id FK
        enum role "EVENT_ORGANIZER"
    }

    REGISTRATION {
        uuid id PK
        uuid tenant_id FK
        uuid event_id FK
        uuid user_id FK
        string ticket_code UK
        string ticket_secret
        enum status "CONFIRMED | CANCELLED"
    }

    ATTENDANCE_RECORD {
        uuid id PK
        uuid tenant_id FK
        uuid event_id FK
        uuid registration_id UK
        uuid checked_in_by FK
        enum method "QR_SCAN | MANUAL"
        timestamp checked_in_at
    }

    CERTIFICATE {
        uuid id PK
        uuid tenant_id FK
        uuid event_id FK
        uuid registration_id FK
        string verification_code UK
        jsonb snapshot_json
        string integrity_seal
        string pdf_storage_key
        enum status "PENDING | ISSUED | REVOKED | FAILED"
        string revocation_reason_code
        uuid superseded_by_id FK
    }

    OUTBOX_EVENT {
        uuid id PK
        uuid tenant_id FK
        string event_type
        string idempotency_key UK
        jsonb payload_json
        enum status "PENDING | DISPATCHED | DEAD"
        int attempts
        timestamp available_at
    }

    EMAIL_DELIVERY {
        uuid id PK
        uuid tenant_id FK
        string idempotency_key UK
        string recipient_email
        string template
        string provider_msg_id
        enum status "SENT | FAILED"
    }
```

### 4.2 Structural Integrity Invariants
1. **Every tenant-owned table includes `tenant_id UUID NOT NULL`**, indexed as the leading column of composite indexes `(tenant_id, ...)`.
2. **Composite Foreign Keys `(tenant_id, target_id)`**: Child tables reference parent tables via composite foreign keys `(tenant_id, event_id) -> events(tenant_id, id)` and `(tenant_id, club_id) -> clubs(tenant_id, id)`. This makes cross-tenant foreign-key references physically impossible at the PostgreSQL constraint layer, even if application logic has a bug.
3. **Uniqueness Constraints**:
   - `tenants.slug`: Globally unique.
   - `clubs(tenant_id, slug)`: Unique per college.
   - `tenant_memberships(tenant_id, user_id)`: A user has at most one membership record per college.
   - `registrations(tenant_id, event_id, user_id)` (partial unique index `WHERE status = 'CONFIRMED'`): Prevents duplicate active registrations while allowing re-registration after cancellation.
   - `attendance_records(tenant_id, registration_id)`: Guarantees idempotent single check-in per ticket.
   - `certificates(tenant_id, registration_id)` (partial unique index `WHERE status IN ('PENDING', 'ISSUED')`): Allows at most one active certificate per registration while permitting clean re-issuance after revocation.
   - `certificates.verification_code`: Globally unique 128-bit CSPRNG code (`CMP-YYYY-<20-char-Crockford-Base32>`) enabling unguessable public verification without requiring `tenant_id` in the public URL.
   - `outbox_events.idempotency_key` & `email_deliveries.idempotency_key`: Globally unique deduplication keys enabling idempotent, effectively-once consumer outcomes under at-least-once BullMQ delivery.
4. **Role Mapping Alignment ([PRD.md](./PRD.md) <-> Schema):**
   - `User.platform_role = SUPER_ADMIN` -> **Super Admin**
   - `TenantMembership.role = COLLEGE_ADMIN` -> **College Admin**
   - `TenantMembership.role = MEMBER` -> **Student** (default campus participant scope)
   - `ClubMembership.role = CLUB_ADMIN` -> **Club Admin** (scoped to that `club_id`)
   - `ClubMembership.role = EVENT_ORGANIZER` or `EventStaff.role = EVENT_ORGANIZER` -> **Event Organizer** (scoped to club events or specific `event_id`)

---

## 5. Multi-Tenancy Strategy

### 5.1 Tenancy Model: Shared Database, Shared Schema + RLS
CampusOS adopts **Shared Database, Shared Schema with `tenant_id` Discriminator + PostgreSQL Row-Level Security (RLS)**:

| Dimension | Design Choice |
| :--- | :--- |
| **Storage Topology** | Single PostgreSQL database; single Prisma schema; `tenant_id` column on all tenant-scoped tables. |
| **Tenant Identification (Web)** | **MVP:** Path-prefixed routes `app.campusos.app/{tenantSlug}/...` resolved by Next.js middleware and passed as explicit `X-Tenant-Slug` / path param `:tenantSlug` to NestJS API.<br>**Phase 2 Readiness:** `TenantResolverService` abstracts lookup (`slug` or `Host` header), enabling `{slug}.campusos.app` and custom CNAME domains without touching domain services. |
| **Context Propagation** | `TenantInterceptor` extracts `:tenantSlug`, validates tenant exists and is `ACTIVE` (cached in Redis for 60s), and stores `{ tenantId, tenantSlug, userId, requestId }` in Node `AsyncLocalStorage` (`TenantContext`). |
| **Layer 1 Isolation (App/ORM)** | A **Prisma Client Extension** (`$extends`) reads `TenantContext` and automatically injects `where: { tenantId }` on reads/updates/deletes and `data: { tenantId }` on creates for all tenant-scoped models. Missing `TenantContext` on a tenant-scoped model throws a hard runtime `TenantContextMissingError` (fail-closed!). |
| **Layer 2 Isolation (Database RLS)** | PostgreSQL RLS is enabled on all tenant tables (`FORCE ROW LEVEL SECURITY` for the app DB role). Policies enforce `tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid`. |
| **Layer 3 Isolation (Constraint Integrity)** | Composite `(tenant_id, id)` foreign keys ensure joins and inserts cannot link entities across tenants. |

### 5.2 Deterministic PostgreSQL RLS, Prisma Extensions, Raw SQL & Worker Enforcement

A classic failure mode with Prisma + PostgreSQL RLS + PgBouncer (transaction pooling mode) is assuming `SET` persists on the right connection or calling `set_config` in a separate query before `findMany`—Prisma can execute those two statements on *different* pooled connections, leaving RLS unset or leaking context across tenants. CampusOS eliminates this class of bugs completely:

1. **Two Distinct Database Roles (Least Privilege):**
   - `campusos_migrator`: Table owner used **only** by CI/release pre-deploy `prisma migrate deploy`. Never used by runtime application processes.
   - `campusos_app`: Runtime role used by both `api` and `worker` processes, created with `NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE`. Every tenant-owned table enforces `ENABLE ROW LEVEL SECURITY` **and** `FORCE ROW LEVEL SECURITY` so even table-owner privileges cannot bypass policies accidentally.
2. **Transaction-Scoped Context Propagation (`set_config(..., true)`):**
   - All tenant-scoped queries execute **strictly inside an explicit PostgreSQL transaction** where the first statement is `SELECT set_config('app.current_tenant_id', $1, true)` (`is_local = true`, equivalent to `SET LOCAL`). Transaction-local settings bind to that single transaction on one pinned pool connection and automatically evaporate on `COMMIT` or `ROLLBACK`—making PgBouncer transaction pooling 100% leak-free.
   - **No Per-Query Double Round-Trip inside Multi-Step Flows:** `DatabaseService.withTenantTx(fn)` opens an interactive `$transaction`, executes `set_config(..., true)` once, stores the active `tx` handle in `AsyncLocalStorage` (`TenantContext`), and lets every downstream repository method reuse that active `tx` automatically.
3. **Fail-Closed Prisma Client Extension (`tenantDb`):**
   - All domain services inject `tenantDb` (a Prisma `$extends` client), never the raw `PrismaClient`.
   - The `$allModels.$allOperations` interceptor checks `TenantContext`:
     - **Fail-Closed Guard:** If `tenantId` is missing or invalid UUID, it immediately throws `TenantContextMissingError` **before** issuing any SQL.
     - **Automatic Transaction Wrapping:** If a standalone single read (e.g., `GET /events`) runs outside an existing `withTenantTx` transaction, the extension automatically wraps that operation in `$transaction` starting with `set_config(..., true)` and injects `where.tenantId` / `data.tenantId`.
     - **Database Fail-Closed Policy:** RLS policies define `tenant_id = NULLIF(current_setting('app.current_tenant_id', true), '')::uuid`. If `set_config` was ever omitted, `NULLIF` returns `NULL`, `tenant_id = NULL` evaluates to `false`, returning `0` rows on `SELECT` and throwing PostgreSQL error `42501` (`new row violates row-level security policy`) on `INSERT`/`UPDATE`.
4. **Raw SQL Governance:**
   - `$queryRawUnsafe` and `$executeRawUnsafe` are **banned repository-wide via ESLint rules**.
   - Parameterized `$queryRaw` / `$executeRaw` (needed for atomic seat locks or `FOR UPDATE SKIP LOCKED` outbox polling) are permitted **only** on the `tx` handle inside `withTenantTx` (never on root `PrismaClient`), guaranteeing `set_config` is active on that exact connection, and must still include explicit `WHERE tenant_id = ...` predicates for index utilization.
5. **Background Worker (`BullMQ`) RLS Enforcement:**
   - Workers operate outside HTTP requests and therefore have no `TenantInterceptor`. Instead, every tenant-scoped BullMQ job payload in `packages/contracts` mandates `tenantId: uuid`.
   - Every processor wraps execution in `WorkerRunner.runTenantJob(job, async () => ...)`, which validates `tenantId`, initializes `TenantContext` (`AsyncLocalStorage`), and runs database logic inside `withTenantTx` under the identical `campusos_app` RLS role. A missing `tenantId` immediately moves the job to dead-letter without touching the database.
6. **Privileged Cross-Tenant & Unauthenticated Lookup Boundaries:**
   - Standard tenant modules can **never** inject raw `PrismaClient` (enforced via ESLint `no-restricted-imports`).
   - Only three narrow boundaries bypass tenant RLS:
     - `PlatformAdminModule` (Super Admin tenant provisioning/telemetry) and `IdentityAuthModule` (global `User`/`Session` lookup before tenant resolution) use an explicitly audited `platformDb` service.
     - Public Certificate Verification (`/v1/public/verify/:code`), invite token resolution, and outbox relay claiming execute via 4 narrow PostgreSQL `SECURITY DEFINER` functions owned by a `NOLOGIN`, `NOSUPERUSER`, `BYPASSRLS` role (`campusos_definer`), with `SET search_path = pg_catalog, public`, strict input validation, `REVOKE ALL FROM PUBLIC`, and `GRANT EXECUTE TO campusos_app` (see [DATABASE-DESIGN.md](./DATABASE-DESIGN.md)).
     - Global Super Admin actions record into `platform_audit_logs` (no RLS; restricted to `PlatformAdminModule`), keeping tenant `audit_logs` strictly `tenant_id NOT NULL` under `FORCE ROW LEVEL SECURITY`.

### 5.3 Noisy-Neighbor Mitigation
- **API Rate Limiting:** Redis sliding-window rate limits keyed by `(tenantId, ip)` and `(tenantId, userId)` so one college's fest launch burst does not exhaust API capacity for other colleges.
- **BullMQ Fair Queuing:** Certificate generation jobs enqueue one BullMQ job per certificate (or small batch chunks of 25 PDFs) with tenant-aware concurrency limits (`group` / round-robin scheduling or max active jobs per tenant check), preventing a 2,000-student hackathon from starving a 30-person workshop's certificate emails at another college.

---

## 6. Security Architecture & RBAC

### 6.1 Authentication, Cookie Strategy & Institutional Email Verification

#### Cookie Configuration Across Environments
Better Auth runs inside NestJS `IdentityAuthModule` (`api`), issuing session cookies consumed by Next.js SSR and Client Components (`web`). Because browser cookie security rules differ sharply between `localhost`, Vercel PR previews, staging, and production, CampusOS enforces an explicit environment matrix:

| Environment | Web Origin | API Origin | Cookie Name | `Domain` Attribute | `Secure` | `SameSite` | Cross-Origin / SSR Mechanism |
| :--- | :--- | :--- | :--- | :--- | :---: | :---: | :--- |
| **Local Dev** | `http://localhost:3000` | `http://localhost:4000` | `campusos_dev_session` | *(Omitted — host-only `localhost`)* | `false` | `Lax` | Browsers share host-only `localhost` cookies across ports `3000`/`4000` (with CORS `credentials: true`); Next.js dev rewrite `/api/backend/*` also supported. Never set `Domain=localhost`. |
| **Vercel PR Previews** | `https://*-campusos.vercel.app` | `https://api-staging.campusos.app` | `campusos_stg_session` | *(Scoped via Next.js server proxy)* | `true` | `Lax` | Cross-site cookies fail under `SameSite=Lax` between `.vercel.app` and `.campusos.app`; PR previews route API calls through a Next.js Route Handler proxy (`app/api/proxy/[...path]`) and keep OAuth bound to staging. |
| **Staging** | `https://staging.campusos.app` | `https://api-staging.campusos.app` | `campusos_stg_session` | `.campusos.app` | `true` | `Lax` | Shares eTLD+1 `.campusos.app`; distinct cookie name prevents Staging sessions from colliding with Production sessions in the same browser. |
| **Production** | `https://app.campusos.app` | `https://api.campusos.app` | `__Secure-campusos_prod_session` | `.campusos.app` | `true` | `Lax` | `HttpOnly; Secure; SameSite=Lax; Path=/`. Immune to XSS theft, works in Next.js SSR (forwards `Cookie` header), avoids Safari `SameSite=None` blocking. |

- **CSRF Mitigation:** All state-mutating requests enforce strict `Origin`/`Referer` allowlists (`app.campusos.app` in prod, `staging.campusos.app` in staging, `localhost:3000` in dev) plus Better Auth's built-in CSRF validation on auth endpoints.

#### Google OAuth & Institutional Email Verification Flow
1. **Verified-Email Gate (Fail-Closed Auto-Enrollment):**
   - Domain-based tenant auto-join (`Tenant.allowed_domains`, e.g., `oakridge.edu` when `auto_join_enabled = true`) **never** triggers on unverified emails.
   - *Email/Password Signup:* Account starts with `email_verified = false`; Better Auth sends a 6-digit OTP / signed link (15-min TTL, SHA-256 hashed in DB) via `NotificationsModule`. Auto-enrollment executes only after OTP/link verification completes.
   - *Google OAuth:* Enforces `email_verified === true` from Google's signed ID token before accepting sign-in. Exact normalized domain matching (`email.toLowerCase().split('@')[1] === domain`) prevents substring spoofing (e.g., `fakeoakridge.edu`).
2. **Pre-Hijacking Prevention (Account Linking Guard):**
   - If a user signs in with Google OAuth (`priya@oakridge.edu`) and a `User` row with that email already exists:
     - If `existingUser.email_verified === true`, Google links cleanly to that identity.
     - If `existingUser.email_verified === false` (an unverified password stub possibly planted by an attacker), the unverified stub password/sessions are **invalidated and overwritten** by the verified Google identity rather than silently inheriting attacker-set credentials!
3. **Dual Campus Onboarding & Suspension Protection:**
   - **Path A (Institutional Domain):** Verified `.edu` / college domain emails auto-create `TenantMembership(role: MEMBER, status: ACTIVE)`.
   - **Path B (Invite Link for Colleges Without `.edu` Emails):** College Admin generates a tenant invite link (`invite_token` with expiry & optional max-uses), enabling verified personal emails (`@gmail.com`) to enroll into that college tenant explicitly.
   - **Suspension Check:** Before auto-enrolling, `TenancyModule` checks if a `TenantMembership` already exists. If `status === 'SUSPENDED'`, login is rejected (`403 MEMBERSHIP_SUSPENDED`)—auto-join never resurrects a banned student.

### 6.2 Four-Stage NestJS Authorization Pipeline
Every protected API endpoint executes a deterministic guard chain:

1. **`AuthGuard`:** Verifies valid Better Auth session (Redis session cache -> Postgres fallback); attaches `User` (`id`, `platformRole`). Rejects `401` if unauthenticated.
2. **`TenantGuard`:** Resolves `:tenantSlug`, verifies `Tenant.status === 'ACTIVE'` (returns `403 TENANT_SUSPENDED` if suspended), verifies `TenantMembership` exists with `status === 'ACTIVE'` (unless `Super Admin` in explicit support mode). Populates `TenantContext`.
3. **`RolesGuard` (`@RequirePermission(...)`):** Evaluates declarative permission requirements (e.g., `EVENT_MANAGE`, `CHECKIN_SCAN`, `CERT_ISSUE`) against the user's effective scopes.
4. **`ResourceScopeGuard`:** Verifies ownership at the specific resource level (`ClubMembership.role === 'CLUB_ADMIN'` for the target `clubId`, OR `EventStaff.role === 'EVENT_ORGANIZER'` for the target `eventId`, OR `TenantMembership.role === 'COLLEGE_ADMIN'`).

### 6.3 Role-Based Permission Matrix

| Capability / Action | Super Admin | College Admin | Club Admin | Event Organizer | Student | Public |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| Provision / Suspend Tenants | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Manage College Settings & Domains | ❌ *(Audit only)* | ✅ | ❌ | ❌ | ❌ | ❌ |
| Create/Edit Departments & Clubs | ❌ | ✅ | ❌ *(Own Club Edit)* | ❌ | ❌ | ❌ |
| Assign Club Admins | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ |
| Approve/Remove Club Members | ❌ | ✅ | ✅ *(Own Club)* | ❌ | ❌ | ❌ |
| Assign Event Organizers | ❌ | ✅ | ✅ *(Own Club)* | ❌ | ❌ | ❌ |
| Create/Publish/Cancel Event | ❌ | ✅ *(Any)* | ✅ *(Own Club)* | ✅ *(Assigned)* | ❌ | ❌ |
| Export Attendee CSV | ❌ | ✅ *(Any)* | ✅ *(Own Club)* | ✅ *(Assigned)* | ❌ | ❌ |
| Scan QR / Manual Check-In | ❌ | ✅ *(Any)* | ✅ *(Own Club)* | ✅ *(Assigned)* | ❌ | ❌ |
| Issue / Revoke Certificates | ❌ | ✅ *(Any)* | ✅ *(Own Club)* | ✅ *(Issue Assigned)* | ❌ | ❌ |
| View College Analytics | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ |
| View Club Analytics | ❌ | ✅ | ✅ *(Own Club)* | ❌ | ❌ | ❌ |
| Discover & Register for Events | ❌ | ✅ *(As Member)* | ✅ *(As Member)* | ✅ *(As Member)* | ✅ | ❌ |
| View Personal QR Pass & PDFs | ❌ | ✅ *(Own)* | ✅ *(Own)* | ✅ *(Own)* | ✅ *(Own)* | ❌ |
| Verify Certificate (`/verify/:code`) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

### 6.4 QR Security & Certificate Verification Integrity
- **QR Ticket Payload (`CheckInModule`):**
  - Compact format: `v1.<registrationId>.<hmacSha256Truncated16Bytes>` signed with `HMAC(SERVER_QR_SECRET, tenantId + ":" + eventId + ":" + registrationId + ":" + ticketSecret)`.
  - Changing a single character or scanning a ticket from Event A at Event B's scanner fails HMAC validation immediately before touching database state.
  - Because `ticket_secret` rotates/invalidates if a registration is cancelled, cancelled tickets fail verification even if cached locally.
- **Certificate Verification: Database-Backed Authority vs. Cryptographic Integrity (`CertificatesModule`):**
  - **Why Database-Backed Verification is Primary:** Offline-only cryptographic signatures cannot reflect real-time **revocation** without querying a live authority or revocation list. Public `/verify/:code` queries CampusOS directly so revocations take effect immediately.
  - **Cryptographic Integrity Seal (`integrity_seal`):** At issuance, `CertificatesModule` freezes an immutable JSON snapshot (`snapshot_json`: `{ recipientName, collegeName, clubName, eventTitle, eventDate, issuedAt, verificationCode }`) and computes `integrity_seal = HMAC-SHA256(CERT_SIGNING_SECRET, canonicalJson(snapshot_json))`. On every verification request, the server recomputes the HMAC and compares using `crypto.timingSafeEqual`. This guarantees (1) subsequent edits to a club/event/user profile do not retroactively alter historical certificates, and (2) unauthorized database column tampering is detected immediately and fails closed as `TAMPERED / INVALID`. *(Future Phase 3 seam: upgrade to asymmetric `Ed25519` JWS + `/.well-known/jwks.json` if W3C offline verification is requested.)*
  - **Secure Verification-Code Generation:** Generated via 128 bits of CSPRNG entropy (`crypto.randomBytes(16)` encoded in Crockford Base32 without ambiguous `0/O/1/I/L` chars), formatted as `CMP-YYYY-XXXXXXXXXXXXXXXXXXXX` (20+ chars). This prevents enumeration attacks and eliminates collision risk across millions of certificates.
  - **Immutable Snapshot & Revocation Lifecycle:** Post-issuance credential facts (`snapshot_json`, `integrity_seal`, `pdf_storage_key`) are write-once, and `DELETE` on `certificates` is revoked from `campusos_app`. Revocation transitions only `status` (`ISSUED -> REVOKED`), `revoked_at`, `revoked_by`, and `revocation_reason_code` (`ATTENDANCE_INVALIDATED`, `MISCONDUCT`, `ISSUED_IN_ERROR`), logged to `AuditLog`. Re-issuing for a typo revokes the prior record (`superseded_by_id` with `ON DELETE RESTRICT` composite FK) and generates a new `Certificate` with a fresh `verification_code` and `integrity_seal`. Tenant suspension preserves verification of historically earned valid certificates unless individually revoked.
  - **Public Endpoint Hardening:** `/v1/public/verify/:code` is rate-limited (`30 req/min/IP`), returns `Cache-Control: public, max-age=60`, maps `PENDING`/`FAILED`/`NOT_FOUND` uniformly to `404`, and exposes zero student PII (no email, phone, or internal user IDs).
- **CSV Export Hardening:** Prefix any cell starting with `=`, `+`, `-`, `@`, `\t`, `\r` with a single quote (`'`) to prevent Excel/Sheets formula injection attacks from malicious student display names.
- **Immutable Audit Trail (`AuditLogModule`):** Records actor, tenant, action type, target entity ID, before/after summary metadata, IP hash, and timestamp for all tenant lifecycle, role changes, manual check-ins, and certificate revocations.

---

## 7. Core End-to-End Sequence Flows

### 7.1 Atomic Event Registration Flow

```mermaid
sequenceDiagram
    actor Student
    participant Web as Next.js Web
    participant API as NestJS EventsModule
    participant DB as PostgreSQL (RLS Tx)
    participant Queue as BullMQ / Redis

    Student->>Web: Click "Register" on Event X
    Web->>API: POST /v1/t/:slug/events/:eventId/registrations
    API->>API: AuthGuard + TenantGuard (set TenantContext)
    API->>DB: BEGIN TX + set_config('app.current_tenant_id', tenantId, true)
    API->>DB: Check no active registration exists for (eventId, userId)
    API->>DB: UPDATE events SET registered_count = registered_count + 1<br/>WHERE id = eventId AND tenant_id = tenantId<br/>AND status = 'PUBLISHED' AND (capacity IS NULL OR registered_count < capacity)
    alt Affected Rows == 0
        DB-->>API: Rollback TX
        API-->>Web: 409 Conflict (EVENT_FULL or REGISTRATION_CLOSED)
    else Affected Rows == 1
        API->>DB: INSERT registration (status=CONFIRMED, ticket_code, ticket_secret)
        API->>DB: INSERT outbox_event (idempotency_key="reg-email:"+regId, status=PENDING)
        DB-->>API: COMMIT TX
        API->>Queue: Fast-path enqueue (jobId=idempotency_key) & mark DISPATCHED
        API-->>Web: 201 Created (registration + signed QR payload)
        Web-->>Student: Show QR Pass immediately
    end
```

### 7.2 QR Check-In & Idempotency Flow

```mermaid
sequenceDiagram
    actor Organizer
    participant Scanner as Mobile Web Scanner
    participant API as NestJS CheckInModule
    participant DB as PostgreSQL (RLS Tx)

    Organizer->>Scanner: Scans Student QR Pass
    Scanner->>API: POST /v1/t/:slug/events/:eventId/check-ins { qrToken }
    API->>API: AuthGuard + TenantGuard + EventStaffScopeGuard
    API->>DB: BEGIN TX + set_config(tenantId)
    API->>DB: Fetch Registration by ID from token
    API->>API: Verify HMAC(tenantId, eventId, regId, ticketSecret) & status == CONFIRMED
    alt Invalid Token / Wrong Event / Cancelled
        API-->>Scanner: 400 / 422 (INVALID_TICKET or CANCELLED)
    else Valid Signature & Confirmed Seat
        API->>DB: INSERT INTO attendance_records (tenant_id, event_id, registration_id, checked_in_by, method='QR_SCAN')<br/>ON CONFLICT (tenant_id, registration_id) DO NOTHING
        alt Inserted == 1
            DB-->>API: COMMIT TX
            API-->>Scanner: 201 Created { status: "CHECKED_IN_NOW", studentName, checkedInCount }
        else Inserted == 0 (Already Checked In)
            API->>DB: SELECT existing AttendanceRecord + scanner name
            DB-->>API: COMMIT TX
            API-->>Scanner: 409 Conflict { status: "ALREADY_CHECKED_IN", checkedInAt, checkedInBy }
        end
    end
```

### 7.3 Async Certificate Issuance & Public Verification

```mermaid
sequenceDiagram
    actor Organizer
    participant API as NestJS CertificatesModule
    participant Queue as BullMQ (Redis)
    participant Worker as NestJS Worker (PDFKit)
    participant R2 as Cloudflare R2
    participant DB as PostgreSQL
    actor Verifier as Public Verifier

    Organizer->>API: POST /v1/t/:slug/events/:eventId/certificates/issue
    API->>DB: BEGIN TX + set_config(tenantId)
    API->>DB: Find CHECKED_IN registrations without active Certificate
    API->>DB: Insert Certificate (PENDING, CSPRNG code, snapshot_json, HMAC integrity_seal)<br/>+ OutboxEvent ("certificates:render", idempotency_key)
    DB-->>API: COMMIT TX
    API->>Queue: Fast-path enqueue (jobId="cert-render:"+certId)
    API-->>Organizer: 202 Accepted { queuedCount }

    loop Per Certificate Job (Worker inside runTenantJob + withTenantTx)
        Worker->>DB: Fetch Certificate (skip if already ISSUED)
        Worker->>Worker: Render PDF via PDFKit + embed /verify/:code QR
        Worker->>R2: PutObject(certificates/{tenantId}/{eventId}/{certId}.pdf)
        Worker->>DB: BEGIN TX: UPDATE Certificate (status=ISSUED WHERE status='PENDING')<br/>+ INSERT OutboxEvent ("notifications:certificate-issued")
        DB-->>Worker: COMMIT TX
    end

    Verifier->>API: GET /v1/public/verify/:verificationCode
    API->>DB: Call SECURITY DEFINER verify_certificate_by_code(code)
    API->>API: Recompute HMAC(snapshot_json) & timingSafeEqual(integrity_seal)
    API-->>Verifier: 200 OK { status: VALID/REVOKED, studentName, collegeName, eventTitle, issuedAt }
```

### 7.4 Background Job Reliability: Transactional Outbox & Worker Idempotency

Directly calling `queue.add()` *after* a database transaction commits creates a **dual-write window**: if the NestJS API crashes or Redis times out between `COMMIT` and `queue.add()`, the registration or certificate record persists while the email/PDF job is permanently lost. Conversely, calling `queue.add()` *before* `COMMIT` risks the worker reading uncommitted rows.

CampusOS prevents lost background jobs using a **PostgreSQL Transactional Outbox** providing **at-least-once** BullMQ delivery paired with **exactly-once DB state transitions** and idempotent consumers (zero Kafka/Debezium needed):

1. **Atomic Write (`outbox_events`):** Inside the same `withTenantTx` transaction that persists `Registration` or `Certificate (PENDING)`, the service inserts an `OutboxEvent` row containing `{ tenant_id, event_type, idempotency_key, payload_json, status: 'PENDING' }`.
2. **Fast-Path Dispatch, Lease Reconciliation & Crash Recovery:**
   - *Fast-Path:* Immediately post-commit, the API attempts `queue.add(eventType, payload, { jobId: idempotencyKey })` and updates `status = 'DISPATCHED'` inside `withTenantTx` (<50ms latency in the happy path).
   - *Crash Window Reconciliation:* If `queue.add()` succeeds in Redis and the subsequent `outbox_events` update fails (process crash or DB hiccup), `outbox_events.status` stays `'PENDING'`. The 5-second worker `outbox:relay` repeatable job calls `claim_pending_outbox_events` (`FOR UPDATE SKIP LOCKED` + 30-second `available_at` lease), re-enqueues with identical `jobId` (deduplicated if still retained in BullMQ via `removeOnComplete: { age: 3600 }`), and marks `'DISPATCHED'`. Any duplicate consumer run after Redis job eviction is safely absorbed by idempotent DB transitions.
   - *Stuck-Job Reaper:* After `10` failed relay attempts, rows transition to `'DEAD'` and trigger a Sentry alert for solo-operator triage.
3. **Idempotent Consumers & Retry Boundaries:**
   - **Queue Deduplication:** Setting BullMQ `jobId` to the domain `idempotency_key` (`reg-email:{registrationId}`, `cert-render:{certificateId}`, `cert-email:{certificateId}`) causes Redis/BullMQ to ignore duplicate enqueues while a job is queued or active.
   - **Certificate Consumer (`certificates:render`):** Checks `Certificate.status`; if already `ISSUED` or `REVOKED`, returns immediately as a no-op. Writes to a deterministic R2 key (`certificates/{tenantId}/{eventId}/{certificateId}.pdf`), making `PutObject` overwrite-safe. Atomically transitions `UPDATE certificates SET status = 'ISSUED' WHERE id = $1 AND tenant_id = $2 AND status = 'PENDING'` and inserts the `cert-email:{certificateId}` outbox event in one transaction—so duplicate retries never send duplicate emails.
   - **Email Consumer (`notifications:send`):** Checks `email_deliveries` by `idempotency_key` before sending, passes `Idempotency-Key` to the Resend HTTP API, and records `SENT` atomically.
   - **Backoff & DLQ:** Retries up to 5 times with exponential backoff (`10s, 30s, 2m, 10m, 30m`) on `429`/`5xx`/network errors; permanent `4xx` errors (invalid email syntax) move immediately to BullMQ `failed` set (`DEAD`) and raise a structured alert.

---

## 8. Scalability & Performance Considerations

| Bottleneck / Scenario | Architectural Solution | Trigger to Evolve |
| :--- | :--- | :--- |
| **Fest Registration Stampede** (1,000 students hitting "Register" at 12:00 PM) | Atomic conditional `UPDATE` in PostgreSQL avoids lock-queue pileups better than read-then-write; Redis caches event detail page JSON (`TTL 30s`, invalidated on publish/edit); `registered_count` updates take <5ms. | At >500 concurrent writes/sec on a single event row, add Redis pre-gate seat semaphore before hitting DB. |
| **Database Connection Exhaustion** (Vercel SSR + API + BullMQ Workers) | Enable PgBouncer transaction pooling (built-in on Railway/Supabase/Neon or sidecar); configure strict `connection_limit` on Prisma (`api`: 15, `worker`: 5); keep transactions ultra-short (never make external HTTP/R2 calls inside a DB transaction!). | >50 active colleges or >80% pool saturation -> upgrade Postgres tier & add Read Replica for `AnalyticsModule`. |
| **Heavy PDF Rendering Blocking API** | Dedicated BullMQ `worker` process renders PDFs using **PDFKit** (~30MB RAM/job, ~50ms/PDF) instead of headless Chromium/Puppeteer (~400MB/tab). Worker runs in its own container with bounded concurrency (`5`). | At >10,000 certificates/hour -> horizontally scale Railway worker replicas (`2–4` instances) with zero code changes. |
| **Slow Analytics Queries Over Time** | Composite indexes `(tenant_id, status, starts_at)` on `events` and `(tenant_id, event_id)` on `attendance_records`; cache College/Club dashboards in Redis (`TTL 120s`, tagged by `tenantId`). | At >500k attendance rows -> add nightly BullMQ rollup into `daily_tenant_metrics` summary table. |
| **Large File Transfer Bandwidth** | Images (event banners, college/club logos) and PDF downloads never stream through NestJS; API issues short-lived **Cloudflare R2 Presigned URLs** (`PUT` max 5MB validated via content-length policy, `GET` cached at Cloudflare CDN). | Zero egress cost on R2; scales effortlessly to millions of downloads. |
| **Gate Check-In Latency on Campus 4G** | Check-in payload is <500 bytes JSON; `AttendanceRecord` inserts use composite index without heavy joins; API keeps warm DB pool and avoids triggering synchronous analytics recalculation on check-in. | If pilot campuses report basement Wi-Fi dead zones -> add Phase 2 IndexedDB offline check-in queue. |

---

## 9. Infrastructure, Deployment & CI/CD Architecture

### 9.1 Environment Topology
1. **Local Development (`infra/docker-compose.yml`):**
   - PostgreSQL 16 (with `campusos_migrator` for schema migrations and `campusos_app` `NOSUPERUSER NOBYPASSRLS` role so RLS is exercised locally—never develop as Postgres superuser `postgres`!), Redis 7, MinIO (S3/R2 compatible), Mailpit (local email capture UI).
2. **Staging (`staging.campusos.app` / PR Previews):**
   - Vercel Staging branch + PR Previews (using `/api/proxy/*` server proxy on `*.vercel.app` for cookie compatibility) + Railway Staging environment (`api-staging`, `worker-staging`, isolated Staging DB & Redis). Runs automated E2E smoke tests after every merge to `main`.
3. **Production (`app.campusos.app` / `api.campusos.app`):**
   - **Vercel Pro/Hobby:** Hosts `apps/web` with global Edge CDN and automatic preview deployments for PRs.
   - **Railway:** Hosts `apps/api` (HTTP API, 1–2 replicas with healthcheck `/health/ready`, connecting as `campusos_app`), `apps/api` Worker mode (1 replica running BullMQ processors + `outbox:relay`), Managed PostgreSQL (daily backups + PITR), Managed Redis (AOF persistence enabled for BullMQ durability).
   - **Cloudflare R2:** Separate `campusos-prod-assets` (public-read CDN for banners/logos) and `campusos-prod-certs` (private bucket accessed via presigned download URLs).

### 9.2 CI/CD Pipeline (GitHub Actions)
Every Pull Request and push to `main` executes:
1. **Static Verification:** `pnpm lint` + `pnpm typecheck` (`apps/web`, `apps/api`, `packages/contracts`).
2. **Unit & Integration Tests (with Ephemeral Postgres + Redis service containers):**
   - Runs domain unit tests + **mandatory Multi-Tenant Isolation & RLS Test Suite** (verifies Tenant A cannot read/mutate Tenant B even via raw queries under `campusos_app`, plus Transactional Outbox & worker idempotency tests).
3. **Prisma Migration Safety Check:** Validates `prisma migrate diff` and checks for destructive unguarded schema drops (`DROP TABLE`/`DROP COLUMN`).
4. **Build & Deploy (on `main`):**
   - Builds production Docker image (`apps/api`), pushes to Railway Registry (or triggers Railway deploy).
   - Runs `prisma migrate deploy` using `DATABASE_MIGRATE_URL` (`campusos_migrator`) as a release pre-deploy job (only once, before rolling `api` and `worker` containers!).
   - Vercel builds and deploys `apps/web`.
   - Post-deploy synthetic smoke test verifies `/health/ready` and `/v1/public/verify/test-smoke`.
