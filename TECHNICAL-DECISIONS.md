# CampusOS — Technical Decisions & Architecture Decision Records (ADRs)

**Document Status:** Approved Baseline Decisions  
**Version:** 1.0  
**Related Documents:** [PRD.md](./PRD.md), [ARCHITECTURE.md](./ARCHITECTURE.md), [ROADMAP.md](./ROADMAP.md), [DATABASE-DESIGN.md](./DATABASE-DESIGN.md)  

---

## 1. Decision Framework for a Solo SaaS Founder

Every architectural decision in CampusOS is evaluated against five solo-founder realities:
1. **Operational Simplicity:** Can one engineer debug, deploy, back up, and recover production in under 15 minutes at 2 AM?
2. **Unit Economics at Campus Scale:** Colleges bring *large student headcounts* (5,000–25,000 users/college) with *episodic usage* (fest peaks) and *institution-sized budgets*. Per-MAU vendor bills can destroy margins.
3. **Strict Multi-Tenant Safety:** One cross-tenant leak destroys institutional trust permanently. Safety must be structural, not reliant on developer memory.
4. **No Premature Distribution:** Avoid distributed systems complexity until physics (CPU, memory, compliance) proves a module needs isolation.
5. **Clean Exit Paths:** MVP shortcuts must include low-cost upgrade seams (e.g., path-based routing -> subdomains, PDFKit -> dedicated render node).

---

## 2. Architecture Decision Records (ADRs)

### ADR-001: NestJS Modular Monolith over Microservices or Serverless-Only Next.js API Routes
- **Status:** Accepted
- **Context:** CampusOS requires HTTP APIs, complex RBAC, transactional seat locking, background job queues (BullMQ), and CPU-heavy PDF certificate generation.
- **Options Considered:**
  1. *Microservices (separate Auth, Events, CheckIn, Certificates services):* High network latency, distributed transactions, N deployment pipelines, and massive cognitive overhead for 1 developer.
  2. *Next.js Route Handlers Only (Vercel Serverless):* Cannot run persistent BullMQ workers cleanly, suffers from cold-start DB connection spikes without external proxy, and mixes React UI lifecycle with deep domain logic.
  3. *NestJS Modular Monolith (1 codebase -> `api` process + `worker` process):* Strong module encapsulation via NestJS DI, shared Prisma schema, single transactional boundary, and separate runtime worker process for BullMQ.
- **Decision:** Build a **NestJS Modular Monolith** with strict module facades and two runtime processes (`api` and `worker`) compiled from one Docker artifact.
- **Consequences & Risks:** Requires discipline to avoid circular imports or cross-module table access; mitigated by module boundary conventions and ESLint import restrictions. Easy to extract `CertificatesModule` later since it already communicates asynchronously via BullMQ.

---

### ADR-002: Shared Database, Shared Schema (`tenant_id`) + PostgreSQL RLS over DB-per-Tenant or Schema-per-Tenant
- **Status:** Accepted
- **Context:** CampusOS must onboard dozens to hundreds of colleges with strict isolation while allowing Super Admin management and predictable database ops.
- **Options Considered:**
  1. *Database-per-Tenant:* Strongest physical isolation, but creates connection-pool fragmentation, high fixed cloud cost per tenant, and painful automated migration orchestration across 100+ databases for a solo developer.
  2. *Schema-per-Tenant (`tenant_slug.events`):* Poor Prisma ergonomics (dynamic `search_path`), degraded PostgreSQL query plan caching, and slow migration rollouts as tenant count grows.
  3. *Shared Schema + Mandatory `tenant_id` + Composite FKs + PostgreSQL RLS:* Single migration (`prisma migrate deploy`), instant zero-cost tenant creation, and defense-in-depth at both ORM and Postgres layers.
- **Decision:** **Shared Database, Shared Schema** with mandatory `tenant_id`, composite `(tenant_id, id)` foreign keys, fail-closed Prisma `$extends` enforcement, and PostgreSQL `FORCE ROW LEVEL SECURITY` executed strictly under transaction-local `SELECT set_config('app.current_tenant_id', $1, true)` via a least-privilege non-owner runtime role (`campusos_app`, separate from `campusos_migrator`).
- **Consequences & Risks:**
  - *Problem Prevented:* Issuing `set_config` outside `$transaction` lets Prisma send the setting and the query on two different pooled connections, causing random empty results or cross-tenant contamination under PgBouncer.
  - *Solution Mechanics:* Every `tenantDb` operation runs inside `withTenantTx` (storing the active `tx` in `AsyncLocalStorage` so nested calls share one transaction) or is auto-wrapped in a lightweight `$transaction` by `$extends`. Raw SQL (`$queryRaw` only; `*Unsafe` banned via ESLint) is permitted only on `tx`, and BullMQ workers initialize `TenantContext` via `runTenantJob(job)`.
  - *Infrastructure Gate (Open Milestone 0 Requirement):* Before committing to a managed PostgreSQL provider, validate two requirements live: (1) provisioning `campusos_app` (`NOBYPASSRLS`) and `campusos_definer` (`NOLOGIN BYPASSRLS`) with `FORCE ROW LEVEL SECURITY` (never weaken RLS if restricted), and (2) **testing the selected provider's pooler configuration in transaction mode** to prove `withTenantTx` executes `set_config('app.current_tenant_id', $1, true)` and tenant-scoped queries on the same transaction/connection, with zero tenant context leakage across consecutive transactions and fail-closed behavior when tenant context is missing. Record the selected provider, pooler mode, connection URL type (pooled vs. direct), test results, and any limitations in [ROADMAP.md](./ROADMAP.md) once validated.
  - *Trade-off:* Standalone reads pay ~0.5–1ms for a single-query `BEGIN; set_config; SELECT; COMMIT;` round-trip on Railway's private network—negligible against a 200ms p95 budget and far safer than unguarded queries.
  - *Reversibility:* Enterprise tenants requiring dedicated single-tenant DBs in Phase 3 can be supported via a `tenant.connection_tier` router without altering domain services.

---

### ADR-003: Path-Based Tenant Routing (`app.campusos.app/{slug}`) in MVP over Day-1 Wildcard Subdomains
- **Status:** Accepted (MVP); Revisit in Phase 2
- **Context:** Colleges eventually enjoy branded portals (`oakridge.campusos.app`), yet wildcard subdomains introduce sharp friction on Day 1.
- **Options Considered:**
  1. *Wildcard Subdomains Day 1 (`*.campusos.app`):* Google OAuth does **not** allow wildcard redirect URIs (`https://*.campusos.app/callback`), forcing a centralized OAuth token-broker flow; requires wildcard SSL/CORS rules and complicates Vercel PR previews and local `localhost` testing.
  2. *Path-Based Tenant Routes (`app.campusos.app/{slug}/...`) with `TenantResolverService` abstraction:* Single origin for CORS/cookies/OAuth callbacks, instant compatibility with Vercel preview URLs and mobile QR links, zero DNS/SSL configuration overhead.
- **Decision:** Use **Path-Based Routing (`app.campusos.app/{slug}`) for MVP**, abstracting tenant resolution inside Next.js middleware and NestJS `TenantResolverService` so **Subdomain (`{slug}.campusos.app`) and Custom CNAME Domains** can be added cleanly in Phase 2.
- **Consequences & Risks:** Less white-labeled in pilot phase; acceptable since pilot colleges value speed and reliability over vanity URLs.

---

### ADR-004: Self-Hosted Better Auth (in NestJS + Prisma + Redis) over Clerk, Auth.js, Supabase Auth, or Bespoke Auth
- **Status:** Accepted
- **Context:** We need Google OAuth + Email/Password + Email Verification/OTP shared cleanly between Next.js App Router (Vercel) and NestJS (Railway), with campus-friendly economics for 10,000+ students per college.
- **Comparison Matrix:**

| Solution | Campus Economics (30k MAU) | NestJS Integration | Multi-Tenant / OAuth Control | Ops Burden | Verdict |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Clerk** | Expensive (~$400+/mo after 10k MAU + org add-ons) | Good (JWKS verify), requires webhook sync | Managed UI, vendor lock-in on IDs | Very Low | Rejected (MAU cost cliff) |
| **Auth.js (NextAuth)** | Free | Poor (Next.js coupled; awkward for NestJS API) | DIY orgs/roles | Medium | Rejected (Split-brain session) |
| **Supabase Auth** | Low ($25/mo up to 100k MAU) | Good (JWKS verify), requires user-table sync | Tied to Supabase Postgres ecosystem | Low | Strong managed alternative |
| **Bespoke NestJS Auth** | Free | Native | Total control | High (OAuth PKCE, CSRF, rotation bugs) | Rejected (Security risk) |
| **Better Auth (in NestJS)** | **Free ($0 MAU)** | **Native (Prisma + Redis + Express/Fastify)** | **Full control, plugin ecosystem** | **Low-Medium** | **Selected** |

- **Decision:** Embed **Better Auth inside NestJS `IdentityAuthModule`**, backed by PostgreSQL (Prisma adapter) and Redis (session cache + auth rate limiting), using an environment-specific cookie matrix: host-only `campusos_dev_session` on `http://localhost` (omitting `Domain` and `Secure`), Next.js server-side proxy for cross-origin `*.vercel.app` PR previews, and `Domain=.campusos.app; HttpOnly; Secure; SameSite=Lax` with isolated cookie names (`campusos_stg_session` vs. `__Secure-campusos_prod_session`) in Staging/Production.
- **Consequences & Risks:**
  - *Problem Prevented:* Using `Domain=.campusos.app; Secure` breaks local `localhost` development and `*.vercel.app` PR previews, while sharing one cookie name between Staging and Production lets staging tests overwrite production sessions.
  - *Institutional Email Safety & OTP Separation:* Domain auto-enrollment triggers strictly on `email_verified === true` with exact lowercase domain matching, and Google OAuth invalidates unverified password stubs before linking to prevent pre-hijacking. Pre-tenant auth OTP email delivery uses `auth_verifications` + provider `Idempotency-Key` headers rather than writing to the tenant-scoped `email_deliveries` table.
  - *Maintenance Trade-off:* Auth library upgrades must be tracked by the founder; mitigated by pinning versions, isolating Better Auth inside `IdentityAuthModule`, and avoiding custom cryptographic auth code.

---

### ADR-005: Scoped Multi-Role RBAC (`TenantMembership` + `ClubMembership` + `EventStaff`) over Single `User.role` Column
- **Status:** Accepted
- **Context:** A single student can be a regular `Student` in their college, `Club Admin` of one club, and `Event Organizer` for a specific symposium—all simultaneously.
- **Options Considered:**
  1. *Single `role` column on `User`:* Forces users to create multiple emails/accounts or leaks Club A's admin powers into Club B.
  2. *Full enterprise ReBAC/Zanzibar graph (e.g., SpiceDB/OpenFGA):* Unnecessary external infrastructure and learning curve for 5 straightforward campus roles.
  3. *Hierarchical + Resource-Scoped Membership Tables:* `User.platformRole` (`SUPER_ADMIN`), `TenantMembership.role` (`COLLEGE_ADMIN` | `MEMBER`), `ClubMembership.role` (`CLUB_ADMIN` | `EVENT_ORGANIZER` | `MEMBER`), and `EventStaff.role` (`EVENT_ORGANIZER`).
- **Decision:** Implement **Relational Scoped RBAC** evaluated via a 4-stage NestJS Guard chain (`AuthGuard -> TenantGuard -> RolesGuard -> ResourceScopeGuard`) with short-TTL Redis permission caching.
- **Consequences & Risks:** Slightly richer queries on authorization; mitigated by caching resolved user tenant/club role map in Redis (60s TTL, invalidated immediately on role mutation).

---

### ADR-006: Atomic PostgreSQL Conditional Counter Updates over App-Layer Counts or Redis Seat Counters
- **Status:** Accepted
- **Context:** Popular campus events experience thundering-herd bursts at registration opening (e.g., 300 clicks in 2 seconds for 100 seats).
- **Options Considered:**
  1. *Read `COUNT(*)` then `INSERT` in app code:* Classic TOCTOU race condition causing overselling.
  2. *Redis `DECR` semaphore as primary inventory:* Creates split-brain drift between Redis and Postgres if a crash happens mid-registration.
  3. *PostgreSQL Atomic Conditional `UPDATE` (`registered_count = registered_count + 1 WHERE ... AND registered_count < capacity`) inside `$transaction`:* Zero oversell, ACID durability, single source of truth.
- **Decision:** Enforce capacity via **PostgreSQL Atomic Conditional `UPDATE` inside Prisma `$transaction`** (with `registered_count` column maintained transactionally on registration and cancellation).
- **Consequences & Risks:** High contention on a single `events` row if thousands hit one mega-concert simultaneously (>500 writes/sec); acceptable for campus scale (100–2,000 seats) and upgradeable with a Redis pre-filter semaphore later without changing the DB invariant.

---

### ADR-007: Signed Static QR Passes (`HMAC-SHA256`) + Mobile Browser Scanner over Dynamic TOTP QR or Native Apps in MVP
- **Status:** Accepted (MVP); TOTP + Offline Sync in Phase 2
- **Context:** Gate check-in must work smoothly on organizer phones without forcing attendees or volunteers to install native iOS/Android apps.
- **Options Considered:**
  1. *Native Flutter/React Native Scanner App:* Doubles/triples maintenance, App Store review delays, and volunteer onboarding friction.
  2. *Rotating 30s TOTP QR Only:* Prevents screenshot sharing, but breaks if student opens an emailed QR pass in a basement with weak cell reception or prints a pass.
  3. *Browser Camera Scanner (`html5-qrcode` / `ZXing`) + Server-Signed Static QR (`v1.<regId>.<hmac>`) with Visual Identity Check:* Works in mobile Safari/Chrome in <2s, works from email/PDF/screenshot if student loses connectivity outside, and displays student name/email on organizer screen upon scan to deter buddy-sharing.
- **Decision:** Use **Mobile Web Camera Scanner + Signed Static QR (`HMAC-SHA256`)** for MVP, adding optional per-event Rotating QR + IndexedDB offline queue in Phase 2.
- **Consequences & Risks:** Screenshot sharing is theoretically possible if gate volunteers ignore the displayed student name; mitigated visually on scanner UI and upgraded optionally in Phase 2 for high-stakes events. Attendance uses **soft reversal** (`reversed_at`, `reversed_by_user_id`, `reversal_reason`) with `DELETE` revoked from `campusos_app`, keeping `fk_certificates_attendance ON DELETE RESTRICT` intact; reversal is final for MVP (`409 ATTENDANCE_REVERSED`) and all check-in/reversal/cancel mutations serialize on `events FOR UPDATE -> registrations FOR UPDATE`.

---

### ADR-008: Async BullMQ Worker + `PDFKit` + Cloudflare R2 over Synchronous Puppeteer/Headless Chrome
- **Status:** Accepted
- **Context:** Generating 500–2,000 PDF certificates with embedded verification QR codes must not exhaust RAM or stall API endpoints.
- **Options Considered:**
  1. *Synchronous PDF streaming from NestJS HTTP handler:* Triggers HTTP timeouts (Vercel/proxies cap 30–60s) and stalls API event loop.
  2. *Puppeteer / Playwright HTML-to-PDF in worker:* Pixel-flexible, but launches Chromium (~350–500MB RAM per tab), breaks easily in slim Alpine Docker images, and drives up container costs.
  3. *Pure Node `PDFKit` (or `@react-pdf/renderer`) inside BullMQ Worker + Cloudflare R2:* ~30MB memory overhead, ~40–80ms per PDF, deterministic Docker builds, and zero egress fees on Cloudflare R2 downloads.
- **Decision:** Generate certificates asynchronously via **BullMQ Worker using `PDFKit` + `qrcode`**, uploading resulting PDFs to **Cloudflare R2** via S3 SDK and serving via presigned URLs.
- **Consequences & Risks:** Programmatic coordinate layout in `PDFKit` is less visual than HTML/CSS templates; acceptable for MVP's clean standardized template, with an optional dedicated Playwright sidecar microservice seam available if Phase 2 introduces custom user-designed HTML templates.

---

### ADR-009: Deployment Topology — Vercel + Railway Compute/Redis + Managed PostgreSQL (Pending M0 Role Validation) + Cloudflare R2
- **Status:** Accepted (Compute/Web/Storage); **Provisional (PostgreSQL Host Pending M0 Role Validation)**
- **Context:** Solo developer needs managed PostgreSQL, Redis, separate API and Worker containers on private networking, GitHub Actions CI/CD, and low fixed monthly baseline cost—AND requires managed PostgreSQL to support `NOBYPASSRLS` (`campusos_app`), `NOLOGIN BYPASSRLS` (`campusos_definer`), and `FORCE ROW LEVEL SECURITY`.
- **Options Considered:**
  1. *AWS (ECS Fargate + RDS + ElastiCache + CloudFront + S3):* Enterprise gold standard, but ~$130–200/mo baseline plus Terraform/VPC/NAT Gateway/IAM maintenance burden that steals weeks from product building.
  2. *Render:* Strong PaaS, though Redis/worker pricing and cold-starts/egress can scale awkwardly; internal private network tooling is slightly heavier than Railway.
  3. *Vercel (`apps/web`) + Railway (`api`, `worker`, Redis) + Managed PostgreSQL (Railway Managed Postgres vs. Neon vs. AWS RDS, pending M0 role validation) + Cloudflare R2 (files) + Resend (email):* Zero-egress private networking on Railway for compute/Redis, usage-based ~$15–40/mo startup cost, seamless Vercel SSR + PR previews.
- **Decision:** Deploy **Frontend to Vercel**, **Backend API + BullMQ Worker + Redis to Railway**, **Object Storage to Cloudflare R2**, and **Email to Resend**. Keep the **Managed PostgreSQL provider decision open** between Railway Managed PostgreSQL, Neon, and AWS RDS until a Milestone 0 validation test verifies full support for `campusos_app` (`NOBYPASSRLS`), `campusos_definer` (`NOLOGIN BYPASSRLS`), and `FORCE ROW LEVEL SECURITY` without weakening RLS.
- **Consequences & Risks:** If Railway Managed PostgreSQL restricts `BYPASSRLS` or multi-role creation, we select Neon or AWS RDS without changing any application code (only `DATABASE_URL` / `DATABASE_MIGRATE_URL`). Backups + PITR restore drills remain mandatory regardless of host.

---

### ADR-010: pnpm Workspace Monorepo with Shared Zod Contracts over Polyrepo or GraphQL/gRPC
- **Status:** Accepted
- **Context:** Keeping Next.js forms/fetchers and NestJS DTOs/validators synchronized as a solo developer.
- **Decision:** Maintain a single **pnpm workspace monorepo** (`apps/web`, `apps/api`, `packages/contracts`) sharing Zod schemas, response types, and permission enums, using standard REST JSON endpoints (`/v1/...`). Reject GraphQL (unnecessary N+1/authorization complexity for standard CRUD+actions) and gRPC (poor browser ergonomics).
- **Consequences & Risks:** Must keep `packages/contracts` pure (no Node-only or DOM-only dependencies) so both Next.js Client Components and NestJS runtimes consume it cleanly.

---

### ADR-011: PostgreSQL Transactional Outbox + Fast-Path BullMQ Relay over Direct Post-Commit Enqueue or Debezium CDC
- **Status:** Accepted
- **Context:** Enqueuing BullMQ jobs after PostgreSQL `COMMIT` creates a dual-write race where process crashes or Redis blips leave confirmed registrations without emails or certificates stuck in `PENDING` permanently.
- **Options Considered:**
  1. *Direct `queue.add()` after `COMMIT`:* Fast, but silently drops jobs on transient Redis errors or container restarts between commit and enqueue.
  2. *Kafka + Debezium WAL CDC:* Industrial-strength outbox streaming, but massive operational overkill for a solo developer on Railway.
  3. *PostgreSQL `outbox_events` Table + Fast-Path Enqueue + 5s `FOR UPDATE SKIP LOCKED` Relay:* Atomic with the domain write inside `withTenantTx`; uses existing Postgres + BullMQ with zero new infrastructure.
- **Decision:** Persist `outbox_events` rows inside the domain `withTenantTx` transaction, trigger an immediate best-effort post-commit `queue.add(..., { jobId: idempotencyKey })`, and run a 5-second BullMQ repeatable relay poller (`SELECT ... FOR UPDATE SKIP LOCKED`) plus idempotent worker state checks (`EmailDelivery` & Resend `Idempotency-Key`).
- **Consequences & Risks:**
  - *Trade-off:* Adds one lightweight `INSERT` inside registration/issuance transactions and periodic empty poll queries every 5 seconds when idle; eliminates lost jobs and provides **at-least-once** BullMQ delivery paired with **exactly-once DB state transitions** and idempotent consumers (safe even if an outbox status update fails after Redis enqueue). Certificate finalization guards `WHERE status = 'PENDING'`, so a certificate revoked mid-render can never revert to `'ISSUED'` or emit a completion email.

---

### ADR-012: Database-Backed Verification with HMAC Integrity Seal & 128-bit CSPRNG Code over Unkeyed SHA-256 or Offline-Only Credentials
- **Status:** Accepted
- **Context:** Earlier design stored an unkeyed `SHA-256` payload hash alongside a short 8-character code (`CMP-2026-XXXXXXXX`). An unkeyed hash does not prevent database tampering, 32-bit codes invite enumeration/collision attacks, and offline-only cryptographic tokens cannot communicate real-time certificate revocations.
- **Options Considered:**
  1. *Offline Asymmetric Verifiable Credentials Only (Ed25519 JWT/QR):* Cannot reflect revocations reliably without maintaining external status lists/CRLs.
  2. *Plain DB Lookup with Unkeyed SHA-256 & 8-Char Code:* Supports revocation, but short codes are enumerable and live joins to mutable `Event`/`User` rows can retroactively mutate issued certificates.
  3. *DB-Backed Verification + Frozen `snapshot_json` + Keyed `HMAC-SHA256` (`integrity_seal`) + 128-bit CSPRNG Crockford Base32 Code:* Supports instantaneous revocation, protects against DB column tampering via `timingSafeEqual`, preserves historical issued text, and stops enumeration.
- **Decision:** Use **Database-Backed Authoritative Verification** backed by an immutable `snapshot_json`, server-keyed `HMAC-SHA256` `integrity_seal`, and **128-bit CSPRNG Crockford Base32** verification codes (`CMP-YYYY-<20-char-Base32>`).
- **Consequences & Risks:**
  - *Trade-off:* Public verification depends on CampusOS API availability (mitigated by 60s public HTTP caching on `GET /v1/public/verify/:code`). Certificates remain publicly verifiable even when their college tenant is `SUSPENDED` (`tenant_status` is returned strictly as contextual UI information rather than automatically invalidating earned credentials, while individual `REVOKED` status and HMAC integrity checks still enforce validity). Issuance serializes against attendance reversal via unified row locking (`events -> registrations -> attendance_records -> certificates FOR UPDATE`) without a cross-table DB trigger in MVP. Leaves a clean seam to add `Ed25519` JWS public keys in Phase 3 if external W3C offline verification is demanded.

---

## 3. Consolidated Risk & Trade-Off Register

| Risk / Trade-Off | Probability | Impact | Mitigation Strategy | Revisit Trigger |
| :--- | :---: | :---: | :--- | :--- |
| **ORM forgets `tenantId`, raw SQL bypasses RLS, or pooled `set_config` leaks** | Medium | Critical | Fail-closed Prisma `$extends` auto-tx wrapper + `campusos_app` `NOBYPASSRLS` role + `FORCE RLS` + banned `*Unsafe` raw SQL + Worker `runTenantJob` + CI cross-tenant test suite. | Continuous (every PR) |
| **Transaction wrapper overhead on high-volume standalone reads** | Low | Medium | Keep `withTenantTx` reuse via `AsyncLocalStorage`; benchmark p95 latency in M6 `k6` load tests; Redis-cache public discovery feeds. | Read API p95 > 200ms |
| **Dual-write lost BullMQ jobs or duplicate notification emails** | Medium | High | `outbox_events` atomic commit + 5s `SKIP LOCKED` relay + deterministic `jobId` + `EmailDelivery` / Resend `Idempotency-Key`. | Dead-letter / stuck `PENDING` alert > 0 |
| **Cross-site cookie rejection on localhost or Vercel PR previews** | High | Medium | Environment-scoped cookie matrix (host-only `localhost` in dev, Next.js server proxy for `*.vercel.app` previews, isolated `.campusos.app` cookies for Staging vs Prod). | Auth E2E test failure in Staging/Preview |
| **Certificate code enumeration or post-issuance text drift** | Low | High | 128-bit CSPRNG Crockford Base32 codes + frozen `snapshot_json` + keyed `HMAC-SHA256` `integrity_seal` verified via `timingSafeEqual`. | Enterprise request for offline W3C JWS verification |
| **Managed Postgres role support (`BYPASSRLS` / `NOBYPASSRLS`), pooler mode, or backup/HA limits** | Medium | High | Validate `campusos_app` (`NOBYPASSRLS`), `campusos_definer` (`NOLOGIN BYPASSRLS`), `FORCE RLS`, and **transaction-mode pooler isolation** (`set_config` pinning, no cross-tx leakage, fail-closed) in M0 before locking in provider (never weaken RLS); enable daily backups + offsite R2 `pg_dump` + restore tests. | M0 provider/pooler check fails, or >10 paying colleges / SOC2 -> Select/migrate DB to Neon or AWS RDS |
| **Better Auth version churn / breaking changes** | Medium | Medium | Encapsulate inside `IdentityAuthModule`; pin minor versions; test OAuth & cookie flow in staging before upgrade. | Major security/API shift |
| **QR screenshot sharing at large fests** | Medium | Medium | Display attendee full name + ID prominently on scanner screen for human verification. | College reports abuse -> Enable Phase 2 rotating 30s TOTP QR |
| **Transactional email domain reputation drops** | High | High | Use dedicated subdomain (`mail.campusos.app`), configure SPF/DKIM/DMARC, keep QR passes visible directly in web UI (`My Tickets`), monitor Resend bounce webhooks. | Bounce rate > 2% |
| **Solo developer scope bloat / burnout** | High | High | Strict MVP cutline in [PRD.md](./PRD.md); postponed non-critical UI in [ROADMAP.md](./ROADMAP.md). | Any milestone slipping > 1 week triggers feature deferral, not security cuts |
