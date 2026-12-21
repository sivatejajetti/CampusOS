# CampusOS — Engineering & Product Development Roadmap

**Document Status:** Execution Plan  
**Version:** 1.0  
**Related Documents:** [PRD.md](./PRD.md), [ARCHITECTURE.md](./ARCHITECTURE.md), [TECHNICAL-DECISIONS.md](./TECHNICAL-DECISIONS.md), [DATABASE-DESIGN.md](./DATABASE-DESIGN.md)  

---

## 1. Solo-Developer Delivery Philosophy & Assumptions

### 1.1 Pacing & Capacity Assumptions
- **Target Team:** 1 full-stack engineer / solo founder (~30–35 focused engineering hours/week).
- **MVP Horizon:** **16 Weeks (Milestones M0–M6)** to launch with 1–3 live pilot colleges.
- **Vertical Slice Rule:** Never spend 4 weeks building "all backend APIs" followed by 4 weeks of "all frontend UI". Every milestone delivers working end-to-end vertical slices (DB migration -> NestJS module -> Next.js UI -> Automated isolation tests).
- **Hard Scope Guardrail:** If any MVP milestone slips by >5 days, cut UI polish or defer secondary features to Phase 2—never skip multi-tenant isolation tests, atomic locking, or backup verification.

### 1.2 Timeline & Dependency Flow (Reassessed Solo-Founder Schedule)

*Review Adjustment:* Initial estimates allocated only 2 weeks to Authentication + Multi-Tenancy + Scoped RBAC while putting full Recharts analytics, Department hierarchies, and Club Approval queues inside the 16-week MVP. To protect security depth (RLS, Transactional Outbox, RBAC, HMAC verification) without slipping launch, `M1` is expanded to **3 weeks** and non-critical UI workflows move cleanly to **MVP+1 Fast-Follow (Weeks 17–20)**.

```mermaid
flowchart LR
    M0["M0 (Wks 1-2)\nFoundation, Monorepo,\nCI, RLS & Outbox Core"] --> M1["M1 (Wks 3-5)\nAuth Cookies, OAuth,\nTenancy & Scoped RBAC"]
    M1 --> M2["M2 (Wks 6-7)\nClubs, Dept Tags\n& Direct Rosters"]
    M2 --> M3["M3 (Wks 8-10)\nEvents, Atomic Seats\n& Outbox Tickets"]
    M3 --> M4["M4 (Wks 11-12)\nQR Check-In &\nMobile Scanner UI"]
    M4 --> M5["M5 (Wks 13-14)\nPDFKit Certs, HMAC\nVerify & Summary KPIs"]
    M5 --> M6["M6 (Wks 15-16)\nLoad/IDOR Hardening,\nBackups & Pilot"]
    M6 --> P11["MVP+1 (Wks 17-20)\nClub Approvals, Dept CRUD,\nRecharts & Quota UI"]
    P11 --> P2["Phase 2 (Mos 6-8)\nWaitlists, Offline QR,\nSubdomains, Custom Forms"]
    P2 --> P3["Phase 3 (Mos 9-12)\nPaid Ticketing, SSO,\nERP & Public Marketplace"]
```

---

## 2. MVP Milestones (Weeks 1–16)

### Milestone 0: Foundation, Monorepo, CI/CD & Multi-Tenant Skeleton (Weeks 1–2)
**Goal:** Establish a production-grade workspace, local parity environment, CI checks, transactional outbox table, and fail-closed multi-tenant database foundation before writing feature code.

- **Key Deliverables:**
  - Initialize `pnpm` workspace (`apps/web`, `apps/api`, `packages/contracts`, `packages/config`).
  - Configure `apps/web` (Next.js App Router, Tailwind CSS, `shadcn/ui` base theme) and `apps/api` (NestJS modular monolith shell with `api` + headless `worker` entrypoints).
  - Create `infra/docker-compose.yml` running PostgreSQL 16 (configured with `campusos_migrator` vs. non-owner `campusos_app` `NOBYPASSRLS` role), Redis 7, MinIO, and Mailpit.
  - Implement `DatabaseModule` (`TenantContextModule` using `AsyncLocalStorage`, `withTenantTx` reusing active `tx`, Prisma `$extends` auto-tx wrapper with fail-closed `TenantContextMissingError`, ESLint rule banning raw `*Unsafe` and direct `PrismaClient` imports).
  - Implement `outbox_events` schema + BullMQ `outbox:relay` repeatable poller (`SKIP LOCKED`), `StorageModule` (R2 presigner), `RedisModule`, and Pino JSON logger.
  - Configure GitHub Actions CI workflow (`lint`, `typecheck`, `test` against Postgres+Redis service containers) + verify skeleton deploy on Vercel Staging & Railway Staging.
  - **Open Milestone 0 Infrastructure Validation (Managed PostgreSQL Role & Pooler Transaction-Mode Test):** Verify the candidate provider's actual pooler in **transaction mode** (`DATABASE_URL` pooled vs. `DATABASE_MIGRATE_URL` direct) alongside `campusos_app` (`NOBYPASSRLS`), `campusos_definer` (`NOLOGIN BYPASSRLS`), and `FORCE ROW LEVEL SECURITY`. Specifically verify that:
    1. `withTenantTx` executes `SELECT set_config('app.current_tenant_id', $1, true)` and the tenant-scoped query on the **same transaction and backend connection** through the provider's actual pooler.
    2. Tenant context **does not leak** between consecutive or concurrent pooled transactions (Tenant A -> Tenant B -> unset).
    3. Missing tenant context **fails closed** (throws `TenantContextMissingError` in app layer; returns `0` rows / `42501` in Postgres RLS).
- **Exit Criteria / Verification Gate:**
  - Pushing a PR runs CI green in <4 minutes.
  - Automated test proves tenant-scoped queries without active `TenantContext` throw `TenantContextMissingError` *and* direct queries as `campusos_app` without `set_config` fail closed via Postgres RLS (`0` rows / `42501`).
  - Provider pooler transaction-mode validation test passes and results are recorded below (provider remains unselected until this gate passes).
  - Staging `/health/ready` returns `200 OK` verifying live Postgres + Redis connectivity.

#### Milestone 0 Validation Record Template *(To Be Completed Upon Provider Selection)*
| Field | Recorded Value |
| :--- | :--- |
| **PostgreSQL Provider** | *TBD (Open — Railway Managed PostgreSQL vs. Neon vs. AWS RDS)* |
| **Pooler Mode** | *TBD (must be verified in Transaction Mode)* |
| **Connection URL Type** | *TBD (pooled `DATABASE_URL` for `api`/`worker` vs. direct `DATABASE_MIGRATE_URL` for migrations)* |
| **Role Support (`NOBYPASSRLS` / `NOLOGIN BYPASSRLS` / `FORCE RLS`)** | *Pending live validation* |
| **Transaction-Mode Test Results** | *Pending (same-tx/connection pinning, no cross-tx leakage, fail-closed unset context)* |
| **Known Limitations / Notes** | *TBD* |

---

### Milestone 1: Identity, Authentication, Tenancy & Scoped RBAC Core (Weeks 3–5)
**Goal:** Deliver production-hardened auth across all cookie environments, verified institutional domain onboarding, and tested cross-tenant RBAC isolation. *(Expanded from 2 to 3 weeks to eliminate security shortcuts.)*

- **PRD Coverage:** `FR-AUTH-01`..`04`, `FR-TEN-01`..`03`
- **Key Deliverables:**
  - Embed **Better Auth** inside `IdentityAuthModule` (Email/Password, Google OAuth, 6-digit Email OTP verification & password reset via Outbox + Mailpit/Resend).
  - Implement environment-scoped cookie matrix (`campusos_dev_session` on `localhost`, Next.js proxy `/api/proxy/*` for Vercel PR previews, isolated `campusos_stg_session` / `__Secure-campusos_prod_session` on `.campusos.app`), plus CSRF `Origin` checks.
  - Implement Google OAuth pre-hijacking guard (require `email_verified === true`; invalidate unverified password stubs before linking) + verified-only exact-domain auto-join (`allowed_domains`) + controlled tenant invite links + suspended-member block.
  - Implement `TenancyModule` & `PlatformAdminModule`: Super Admin console (`/admin`) to create/suspend tenants, set soft DB limits, and send time-limited College Admin onboarding invites.
  - Implement Next.js tenant middleware & `/{tenantSlug}` app router shell + 4-stage NestJS Guard chain (`AuthGuard -> TenantGuard -> RolesGuard -> ResourceScopeGuard`) + `AuditLogModule`.
- **Exit Criteria / Verification Gate:**
  - Super Admin provisions Tenant A (`oakridge`) and Tenant B (`riverside`).
  - Automated **Cross-Tenant Isolation Integration Test Suite** proves a user/College Admin in Tenant A receives `403`/`404` when querying or mutating Tenant B resources—including raw SQL attempts inside `withTenantTx` and background `runTenantJob` workers.
  - Auth tests verify unverified `.edu` password accounts cannot auto-join a tenant until OTP verification completes.
  - Suspended tenant users are immediately rejected with `403 TENANT_SUSPENDED`.

---

### Milestone 2: Campus Ecosystem — Clubs, Department Tags & Rosters (Weeks 6–7)
**Goal:** Let College Admins launch their campus clubs cleanly and delegate organizer permissions without building premature department-admin hierarchies or approval queues.

- **PRD Coverage:** `FR-ORG-01`..`03`
- **Key Deliverables:**
  - Build `OrganizationModule`: Clubs CRUD with `department_tag` string categorization (`OPEN` join policy in MVP), direct member add/remove, and `Club Admin` / `Event Organizer` scoped assignments.
  - Build College Admin Management UI (`/{slug}/admin/settings`, `/clubs`): college branding logo upload via Cloudflare R2 presigned URL, club creation, College Admin roster view.
  - Build Student Club Directory (`/{slug}/clubs`) & Club Detail page with 1-click join/leave.
  - Build Club Admin Workspace (`/{slug}/clubs/{clubSlug}/manage`): view member roster, remove ineligible members, assign/revoke `Event Organizer` permissions, audit-log role changes.
- **Exit Criteria / Verification Gate:**
  - A single user who is `Student` across `oakridge` and `Club Admin` of `Robotics Club` can manage `Robotics Club` roster while receiving `403` on `Drama Club` admin endpoints.
  - Logo upload succeeds directly browser-to-R2 without buffering bytes through NestJS.

---

### Milestone 3: Event Management & Atomic Registration Engine (Weeks 8–10)
**Goal:** Deliver the core event discovery, publishing, and zero-oversell registration loop with outbox-guaranteed digital QR ticket delivery.

- **PRD Coverage:** `FR-EVT-01`..`05`, `FR-CHK-01`
- **Key Deliverables:**
  - Build `EventsModule`: Event lifecycle (`DRAFT`, `PUBLISHED`, `CANCELLED`, `COMPLETED`), Markdown description + cover banner upload, visibility (`COLLEGE_WIDE` vs. `CLUB_MEMBERS_ONLY`), capacity limits, and `EventStaff` assignments.
  - Build Event Creation & Management UI for Club Admins / Event Organizers (`/{slug}/manage/events`).
  - Build Student Discovery Feed (`/{slug}/events`) with search, club/department-tag filters, category chips, and Redis-cached queries (`TTL 30s` invalidated via domain events).
  - Implement **Atomic Registration Engine** (PostgreSQL conditional `UPDATE` inside `withTenantTx` + unique partial index + cancellation seat release + atomic `outbox_events` insert).
  - Generate signed `HMAC-SHA256` QR ticket payloads on registration confirmation.
  - Build `NotificationsModule` BullMQ consumer (`runTenantJob` + `EmailDelivery` + Resend `Idempotency-Key`) sending Registration Confirmation + QR Ticket Pass emails + in-app `My Tickets` page (`/{slug}/my-tickets`).
  - Build Organizer Attendee Roster view + formula-injection-sanitized CSV export.
- **Exit Criteria / Verification Gate:**
  - **Concurrency Race Test:** Firing 50 simultaneous parallel HTTP `POST /registrations` requests for `capacity = 10` results in **exactly 10** `201 Created` and **40** `409 EVENT_FULL` (`registered_count === 10`).
  - **Outbox Reliability Test:** Simulating Redis unavailability during `POST /registrations` commits the registration + `PENDING` outbox row, and the 5s relay automatically dispatches the confirmation email once Redis recovers—without duplicate emails on retry.
  - Cancelling a seat immediately frees capacity and invalidates the previous QR signature (`ticket_secret` rotated/cancelled).

---

### Milestone 4: QR Check-In System & Gate Operations (Weeks 11–12)
**Goal:** Deliver fast, reliable mobile-browser gate scanning with real-time duplicate protection and manual fallback.

- **PRD Coverage:** `FR-CHK-02`..`04`
- **Key Deliverables:**
  - Build `CheckInModule`: QR signature parser/validator, idempotent `INSERT ... ON CONFLICT DO NOTHING` attendance recorder, manual check-in & reversal endpoints (with mandatory `AuditLog` entries).
  - Build Mobile-First Web QR Gate Scanner UI (`/{slug}/manage/events/{id}/scanner`) using browser WebRTC camera (`html5-qrcode`), supporting:
    - Instant visual + audio feedback (`Green: Checked In`, `Amber: Already Checked In + timestamp/scanner`, `Red: Invalid/Cancelled/Wrong Event`).
    - Prominent display of attendee name & email for visual verification against college ID.
    - Live gate counter (`Checked In: 142 / 200`) with quick switch to `Manual Search Check-In`.
- **Exit Criteria / Verification Gate:**
  - **Idempotency Race Test:** Two concurrent scans of the same QR code return 1 `201 CHECKED_IN_NOW` and 1 `409 ALREADY_CHECKED_IN` with zero duplicate `AttendanceRecord` rows.
  - Physical test on actual iOS Safari + Android Chrome devices confirms camera permission flow and <500ms end-to-end scan-to-result feedback.
  - Scanning an Event A ticket at Event B's scanner returns `422 WRONG_EVENT`.

---

### Milestone 5: Verifiable Certificates & Summary KPIs (Weeks 13–14)
**Goal:** Complete the post-event value loop with outbox-backed verifiable PDF certificates and lightweight event/college summary metrics.

- **PRD Coverage:** `FR-CERT-01`..`04`, `FR-ANL-01`..`03`
- **Key Deliverables:**
  - Build `CertificatesModule`: Eligibility check (`CHECKED_IN`), 128-bit CSPRNG Crockford Base32 `verification_code` (`CMP-YYYY-<20-char>`), immutable `snapshot_json` + keyed `HMAC-SHA256` `integrity_seal`, atomic `outbox_events` batch enqueue (`certificates:render`).
  - Implement idempotent BullMQ Worker PDF pipeline (`runTenantJob` + `withTenantTx` + `PDFKit` + embedded `/verify/{code}` QR + R2 upload + `cert-email` outbox insert).
  - Build Student Certificates Wallet (`/{slug}/my-certificates`) with presigned PDF download & copyable LinkedIn verification link.
  - Build Public Certificate Verification Portal (`/verify/[code]`) backed by `SECURITY DEFINER` non-PII lookup + HMAC `timingSafeEqual` check + rate limiting; add Club/College Admin revocation & superseding re-issuance workflow.
  - Build `AnalyticsModule` summary KPI cards & CSV summary export for College Admins (`/{slug}/admin`) and Club Admins (`/{slug}/clubs/{clubSlug}/manage`), backed by Redis TTL cache (`120s`). *(Time-series Recharts dashboards postponed to MVP+1.)*
- **Exit Criteria / Verification Gate:**
  - Batch issuing 250 test certificates in staging completes in **< 90 seconds** via `worker` while live HTTP `GET /events` latency stays < 150ms.
  - Tampering with `snapshot_json` in Postgres causes `/verify/[code]` to fail closed as `TAMPERED / INVALID`; revoking immediately shows `REVOKED`; unauthenticated responses never contain email or user IDs.
  - Duplicate BullMQ delivery of a `certificates:render` job produces zero duplicate R2 uploads or emails.

---

### Milestone 6: Hardening, Security Audit, Staging & Pilot Launch (Weeks 15–16)
**Goal:** Stress-test production readiness, fix edge cases, set up observability/backups, and launch with 1–3 pilot colleges.

- **Key Deliverables:**
  - **Load & Burst Testing:** Run `k6` load tests simulating 150 req/sec registration stampede and 50 req/sec check-in burst against Railway Staging; benchmark `withTenantTx` p95 latency and tune pool limits.
  - **Security & IDOR Audit:** Systematic review of every endpoint for `AuthGuard`, `TenantGuard`, `ResourceScopeGuard`, Zod strict DTOs, CORS/Origin checks, rate limiting, and cookie configuration across environments.
  - **Observability & Backups:** Wire Sentry error tracking (`apps/web`, `api`, `worker`), configure stuck-outbox/DLQ alerts, verify Resend SPF/DKIM/DMARC (`mail.campusos.app`), and execute a live Staging DB restore drill from snapshot.
  - **Pilot Onboarding Kit:** Create seed scripts / walkthrough guide for pilot College Admins and run an end-to-end 20-user mobile dry-run event.
- **Exit Criteria / Pilot Launch Gate:**
  - Zero critical/high security findings; all CI RLS isolation, outbox, concurrency, and Playwright E2E tests pass.
  - Successful test database restore verified from backup snapshot.
  - First pilot college live on `app.campusos.app/{pilotSlug}` running a real campus event.

---

## 3. Postponed Scope & Post-MVP Roadmap

### 3.1 Deliberately Postponed Features (Protecting the 16-Week Launch)
To allocate realistic time (`M1` auth/RLS/RBAC expansion) without sacrificing a single security invariant, the following non-critical UI/workflow features were intentionally moved out of the 16-week Pilot MVP:

| Postponed Feature | MVP Interim Alternative | Target Reintroduction | Why Safe to Defer |
| :--- | :--- | :--- | :--- |
| **Interactive Recharts Analytics & Club Leaderboards** | Fast cached KPI summary cards + attendee/event CSV exports (`M5`). | **MVP+1 (Wks 17–18)** | Pilot admins need accurate turnout counts and CSV exports immediately; trend charts require multi-month data anyway. |
| **Department Hierarchy CRUD & Sub-Admin Portals** | Simple `department_tag` grouping on `Club` (`M2`). | **MVP+1 (Wks 17–20)** | Departments can be created as Clubs or tagged cleanly without blocking event execution. |
| **Club Join Approval Queues (`APPROVAL_REQUIRED`)** | `OPEN` club joining + Club Admin member add/remove (`M2`). | **MVP+1 (Wks 17–18)** | `CLUB_MEMBERS_ONLY` events still work with Admin-curated rosters; queue UI adds ~1 week of edge cases. |
| **Rich-Text WYSIWYG Event Editor & Image Cropper** | Clean Markdown textarea + direct R2 file upload (`M3`). | **MVP+1 (Wks 18–20)** | Zero impact on registration, attendance, or certificate credibility. |
| **Automated Self-Serve Plan Quota Enforcement UI** | Soft DB plan limits visible to Super Admin (`M1`). | **Phase 2** | First 3–10 pilot colleges are onboarded high-touch by the founder. |

### 3.2 Phase 2 & Phase 3 Milestones

#### MVP+1 Fast-Follow (Weeks 17–20)
- `APPROVAL_REQUIRED` club membership request queues, Department CRUD hierarchy, interactive Recharts engagement dashboards, and Markdown/rich-text UX upgrades driven by first pilot feedback.

#### Phase 2: Growth, White-Labeling & Campus Resilience (Months 6–8)
*Triggered after >= 3 pilot colleges validate weekly active usage:*
- **P2-A (Registration Depth & Reminders):** Waitlist auto-promotion (`WAITLISTED` + FIFO BullMQ promotion), dynamic JSON-schema registration forms, scheduled 24h/1h event reminder emails.
- **P2-B (Resilient Gate Operations):** Optional 30s rotating TOTP QR anti-screenshot mode, IndexedDB offline attendee cache + idempotent `client_scan_id` sync queue for dead-zone auditoriums.
- **P2-C (White-Label & Multi-Day Fests):** Subdomain routing (`{slug}.campusos.app`), custom college domains (`events.college.edu`) via central OAuth broker (`auth.campusos.app`), multi-session tracks, hackathon team registrations, custom certificate templates.

#### Phase 3: Monetization & Enterprise Institutional Scale (Months 9–12)
*Triggered by paid college contracts and fest ticketing demand:*
- **P3-A (Billing & Paid Ticketing):** Stripe Billing for college subscriptions; Stripe Connect / Razorpay Route split payments for paid fest tickets + automated refunds.
- **P3-B (Enterprise SSO & Compliance):** Institutional SAML 2.0 / OIDC login (Microsoft Entra ID / Okta / Shibboleth), automated NAAC/NBA/ABET co-curricular transcripts, student data export tools.
- **P3-C (Inter-College Marketplace & Scale):** Cross-tenant public fest discovery (`campusos.app/discover`), read replicas for `AnalyticsModule`, nightly metric rollups, public webhooks/API keys.

---

## 4. Quality Assurance & Solo-Ops Standards

### 4.1 Testing Pyramid Strategy
| Layer | Tooling | Mandatory Coverage Focus |
| :--- | :--- | :--- |
| **Unit Tests** | Vitest / Jest | RBAC permission evaluator, QR HMAC signing/tamper detection, CSV sanitizer, certificate HMAC `integrity_seal` & 128-bit Base32 code generation, Zod schemas. |
| **Integration Tests** | Vitest + Docker Postgres/Redis | **Every tenant-scoped module** tested for: (1) cross-tenant IDOR prevention (`Tenant A` vs `Tenant B`), (2) PostgreSQL `FORCE RLS` under `campusos_app` role (API & Worker `runTenantJob`), (3) Transactional Outbox delivery & duplicate-job idempotency, (4) concurrent registration seat lock & check-in idempotency. |
| **End-to-End (E2E)** | Playwright | 4 critical journeys against Staging: College Setup -> Event Publish -> Student Register -> QR Check-In -> Certificate Verify & Revocation. |

### 4.2 Definition of Done (Every Feature Ticket)
A feature is only marked complete when:
1. Shared DTOs/schemas exist in `packages/contracts` and are validated on both client and NestJS API.
2. Authorization guards (`AuthGuard`, `TenantGuard`, `ResourceScopeGuard`) and negative tests (401/403/404 cross-tenant) are written.
3. Database changes have reversible or additive Prisma migrations verified against RLS policies.
4. Mobile viewport (375px) and loading/error states are checked in Next.js UI.
5. CI passes (`lint`, `typecheck`, `test`, `build`).
