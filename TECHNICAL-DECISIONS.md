# CampusOS — Technical Decisions & Architecture Decision Records (ADRs)

**Document Status:** Approved Baseline Decisions  
**Version:** 1.0  
**Related Documents:** [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md), [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [ROADMAP.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ROADMAP.md)  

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
- **Decision:** **Shared Database, Shared Schema** with mandatory `tenant_id`, composite `(tenant_id, id)` foreign keys, Prisma `$extends` enforcement, and PostgreSQL `FORCE ROW LEVEL SECURITY` scoped via transaction-local `set_config('app.current_tenant_id', ..., true)`.
- **Consequences & Risks:**
  - *Caveat:* Executing `set_config` on every individual query adds a transaction wrapper overhead in Prisma. We mitigate this by using `withTenantTx` for mutations/sensitive flows alongside Prisma `$extends` mandatory `where.tenantId` filters and non-superuser DB credentials (`campusos_app`) tested in CI.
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

- **Decision:** Embed **Better Auth inside NestJS `IdentityAuthModule`**, backed by PostgreSQL (Prisma adapter) and Redis (session cache + auth rate limiting), issuing `Domain=.campusos.app; HttpOnly; Secure; SameSite=Lax` cookies.
- **Consequences & Risks:** Auth library upgrades must be tracked by the founder; mitigated by pinning versions, keeping `IdentityAuthModule` decoupled behind an internal `AuthUser` abstraction, and avoiding custom cryptographic code.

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
- **Consequences & Risks:** Screenshot sharing is theoretically possible if gate volunteers ignore the displayed student name; mitigated visually on scanner UI and upgraded optionally in Phase 2 for high-stakes events.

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

### ADR-009: Deployment Topology — Vercel + Railway + Cloudflare R2 over AWS ECS/RDS or Fly.io/Render
- **Status:** Accepted
- **Context:** Solo developer needs managed PostgreSQL, Redis, separate API and Worker containers on private networking, GitHub Actions CI/CD, and low fixed monthly baseline cost.
- **Options Considered:**
  1. *AWS (ECS Fargate + RDS + ElastiCache + CloudFront + S3):* Enterprise gold standard, but ~$130–200/mo baseline plus Terraform/VPC/NAT Gateway/IAM maintenance burden that steals weeks from product building.
  2. *Render:* Strong PaaS, though Redis/worker pricing and cold-starts/egress can scale awkwardly; internal private network tooling is slightly heavier than Railway.
  3. *Vercel (`apps/web`) + Railway (`api`, `worker`, PostgreSQL, Redis) + Cloudflare R2 (files) + Resend (email):* Zero-egress private networking on Railway, effortless 2-process deployment from one repo, usage-based ~$15–40/mo startup cost, seamless Vercel SSR + PR previews.
- **Decision:** Deploy **Frontend to Vercel**, **Backend API + BullMQ Worker + PostgreSQL + Redis to Railway**, **Object Storage to Cloudflare R2**, and **Email to Resend**.
- **Consequences & Risks:** Railway Postgres backups must be explicitly verified and automated (or migrated to Neon/AWS RDS once ARR justifies multi-AZ PITR compliance). Because everything runs standard Docker, Postgres, Redis, and S3 APIs, migrating off Railway to AWS ECS/RDS later requires zero application rewrites.

---

### ADR-010: pnpm Workspace Monorepo with Shared Zod Contracts over Polyrepo or GraphQL/gRPC
- **Status:** Accepted
- **Context:** Keeping Next.js forms/fetchers and NestJS DTOs/validators synchronized as a solo developer.
- **Decision:** Maintain a single **pnpm workspace monorepo** (`apps/web`, `apps/api`, `packages/contracts`) sharing Zod schemas, response types, and permission enums, using standard REST JSON endpoints (`/v1/...`). Reject GraphQL (unnecessary N+1/authorization complexity for standard CRUD+actions) and gRPC (poor browser ergonomics).
- **Consequences & Risks:** Must keep `packages/contracts` pure (no Node-only or DOM-only dependencies) so both Next.js Client Components and NestJS runtimes consume it cleanly.

---

## 3. Consolidated Risk & Trade-Off Register

| Risk / Trade-Off | Probability | Impact | Mitigation Strategy | Revisit Trigger |
| :--- | :---: | :---: | :--- | :--- |
| **ORM forgets `tenantId` or raw SQL bypasses isolation** | Medium | Critical | Fail-closed Prisma `$extends` check + PostgreSQL `FORCE RLS` + Composite `(tenant_id, id)` FKs + CI cross-tenant test suite. | Continuous (every PR) |
| **Prisma `SET LOCAL` per-query latency overhead** | Low | Medium | Use `withTenantTx` batching; benchmark p95 latency in M6 load tests; keep transactions short without external I/O. | Check-in p95 > 250ms |
| **Railway single-node Postgres backup/HA limitation** | Medium | High | Enable automated daily backups + offsite `pg_dump` snapshot job to private R2 bucket; test restore quarterly. | >10 paying colleges or SOC2 requirement -> Migrate DB to AWS RDS / Neon Scale |
| **Better Auth version churn / breaking changes** | Medium | Medium | Encapsulate inside `IdentityAuthModule`; pin minor versions; test OAuth & cookie flow in staging before upgrade. | Major security/API shift |
| **QR screenshot sharing at large fests** | Medium | Medium | Display attendee full name + ID prominently on scanner screen for human verification. | College reports abuse -> Enable Phase 2 rotating 30s TOTP QR |
| **Transactional email domain reputation drops** | High | High | Use dedicated subdomain (`mail.campusos.app`), configure SPF/DKIM/DMARC, keep QR passes visible directly in web UI (`My Tickets`), monitor Resend bounce webhooks. | Bounce rate > 2% |
| **Solo developer scope bloat / burnout** | High | High | Strict MVP cutline in [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md); timeboxed 1–2 week milestones in [ROADMAP.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ROADMAP.md). | Any milestone slipping > 1 week triggers feature deferral, not deadline extension |
