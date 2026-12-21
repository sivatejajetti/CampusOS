# CampusOS — Engineering & Product Development Roadmap

**Document Status:** Execution Plan  
**Version:** 1.0  
**Related Documents:** [PRD.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/PRD.md), [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [TECHNICAL-DECISIONS.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/TECHNICAL-DECISIONS.md)  

---

## 1. Solo-Developer Delivery Philosophy & Assumptions

### 1.1 Pacing & Capacity Assumptions
- **Target Team:** 1 full-stack engineer / solo founder (~30–35 focused engineering hours/week).
- **MVP Horizon:** **16 Weeks (Milestones M0–M6)** to launch with 1–3 live pilot colleges.
- **Vertical Slice Rule:** Never spend 4 weeks building "all backend APIs" followed by 4 weeks of "all frontend UI". Every milestone delivers working end-to-end vertical slices (DB migration -> NestJS module -> Next.js UI -> Automated isolation tests).
- **Hard Scope Guardrail:** If any MVP milestone slips by >5 days, cut UI polish or defer secondary features to Phase 2—never skip multi-tenant isolation tests, atomic locking, or backup verification.

### 1.2 Timeline & Dependency Flow

```mermaid
flowchart LR
    M0["M0 (Wks 1-2)\nFoundation, Monorepo,\nCI/CD & RLS Skeleton"] --> M1["M1 (Wks 3-4)\nAuth, Tenancy,\nScoped RBAC Core"]
    M1 --> M2["M2 (Wks 5-6)\nDepartments, Clubs\n& Member Rosters"]
    M2 --> M3["M3 (Wks 7-9)\nEvents Lifecycle &\nAtomic Registration"]
    M3 --> M4["M4 (Wks 10-11)\nQR Check-In &\nGate Scanner UI"]
    M4 --> M5["M5 (Wks 12-13)\nPDF Certificates,\nPublic Verify & Analytics"]
    M5 --> M6["M6 (Wks 14-16)\nLoad/Security Hardening,\nStaging & Pilot Launch"]
    M6 --> P2["Phase 2 (Mos 5-7)\nWaitlists, Offline QR,\nSubdomains, Custom Forms"]
    P2 --> P3["Phase 3 (Mos 8-12)\nPaid Ticketing, SSO,\nERP & Public Marketplace"]
```

---

## 2. MVP Milestones (Weeks 1–16)

### Milestone 0: Foundation, Monorepo, CI/CD & Multi-Tenant Skeleton (Weeks 1–2)
**Goal:** Establish a production-grade workspace, local parity environment, CI checks, and fail-closed multi-tenant database foundation before writing any feature code.

- **Key Deliverables:**
  - Initialize `pnpm` workspace (`apps/web`, `apps/api`, `packages/contracts`, `packages/config`).
  - Configure `apps/web` (Next.js App Router, Tailwind CSS, `shadcn/ui` base theme, layout shell) and `apps/api` (NestJS modular monolith shell with `api` + headless `worker` bootstrap entrypoints).
  - Create `infra/docker-compose.yml` running PostgreSQL 16 (configured with non-superuser `campusos_app` role), Redis 7, MinIO (S3/R2 local emulator), and Mailpit.
  - Implement `DatabaseModule` (`PrismaService` + `TenantContextModule` using `AsyncLocalStorage` + Prisma `$extends` tenant guardrail) and initial `Tenant` schema migration with RLS test helper.
  - Set up `StorageModule` (R2 presigned URL generator), `RedisModule`, `QueueModule` (BullMQ baseline), and structured Pino JSON logger.
  - Configure GitHub Actions CI workflow (lint, typecheck, unit/integration test runner against Postgres+Redis service containers) + deploy empty skeleton to Vercel Staging & Railway Staging.
- **Exit Criteria / Verification Gate:**
  - Pushing a PR runs CI green in <4 minutes.
  - Attempting a tenant-scoped Prisma query without an active `TenantContext` throws `TenantContextMissingError` in automated tests.
  - Staging `/health/ready` returns `200 OK` verifying live Postgres + Redis connectivity.

---

### Milestone 1: Identity, Authentication, Tenancy & Scoped RBAC Core (Weeks 3–4)
**Goal:** Enable Super Admins to provision colleges and allow College Admins and Students to sign in cleanly with airtight cross-tenant isolation.

- **PRD Coverage:** `FR-AUTH-01`..`04`, `FR-TEN-01`..`03`
- **Key Deliverables:**
  - Embed **Better Auth** inside `IdentityAuthModule` (Email/Password, Google OAuth, Email Verification/Password Reset via BullMQ + Mailpit/Resend) issuing `.campusos.app` `HttpOnly` cookies.
  - Implement `TenancyModule` & `PlatformAdminModule`: Super Admin console (`/admin`) to create/suspend tenants, configure allowed `.edu` email domains, and send time-limited College Admin onboarding invites.
  - Implement Next.js tenant middleware & `/{tenantSlug}` app router layout (`TenantHeader`, role switcher).
  - Implement domain auto-enrollment (`.edu` domain match -> automatic `Student` `TenantMembership`) and invite-link enrollment.
  - Build the 4-stage NestJS Guard chain (`AuthGuard -> TenantGuard -> RolesGuard -> ResourceScopeGuard`) and `AuditLogModule`.
- **Exit Criteria / Verification Gate:**
  - Super Admin provisions Tenant A (`oakridge`) and Tenant B (`riverside`).
  - Automated **Cross-Tenant Isolation Integration Test Suite** proves a user/College Admin in Tenant A receives `403`/`404` when querying or mutating Tenant B resources—even if forging IDs or calling DB queries via RLS-restricted role.
  - Suspended tenant users are immediately rejected with `403 TENANT_SUSPENDED`.

---

### Milestone 2: Campus Ecosystem — Departments, Clubs & Rosters (Weeks 5–6)
**Goal:** Let College Admins structure their institution and empower Club Admins to build member rosters and delegate organizer privileges.

- **PRD Coverage:** `FR-ORG-01`..`03`
- **Key Deliverables:**
  - Build `OrganizationModule` (Departments CRUD, Clubs CRUD with `OPEN` vs. `APPROVAL_REQUIRED` join policies, Club Admin assignment).
  - Build College Admin Management UI (`/{slug}/admin/settings`, `/departments`, `/clubs`): college branding logo upload via Cloudflare R2 presigned URL, club creation, College Admin roster view.
  - Build Student Club Directory (`/{slug}/clubs`) & Club Detail page with join/leave/pending states.
  - Build Club Admin Workspace (`/{slug}/clubs/{clubSlug}/manage`): approve/reject pending join requests, assign/revoke `Event Organizer` permissions to members, audit-log role changes.
- **Exit Criteria / Verification Gate:**
  - A single user who is `Student` across `oakridge` and `Club Admin` of `Robotics Club` can manage `Robotics Club` roster while receiving `403` on `Drama Club` admin endpoints.
  - Logo upload succeeds directly browser-to-R2 without buffering bytes through NestJS.

---

### Milestone 3: Event Management & Atomic Registration Engine (Weeks 7–9)
**Goal:** Deliver the core event discovery, publishing, and zero-oversell registration loop with digital QR ticket delivery.

- **PRD Coverage:** `FR-EVT-01`..`05`, `FR-CHK-01`
- **Key Deliverables:**
  - Build `EventsModule`: Event lifecycle (`DRAFT`, `PUBLISHED`, `CANCELLED`, `COMPLETED`), cover image upload, visibility rules (`COLLEGE_WIDE` vs. `CLUB_MEMBERS_ONLY`), capacity limits, and `EventStaff` assignments.
  - Build Event Creation & Management UI for Club Admins / Event Organizers (`/{slug}/manage/events`).
  - Build Student Discovery Feed (`/{slug}/events`) with search, club/department filters, category chips, and Redis-cached feed queries (`TTL 30s` with cache invalidation on publish/update).
  - Implement **Atomic Registration Engine** (PostgreSQL conditional `UPDATE` inside `$transaction` + unique partial index preventing duplicate active registrations + cancellation seat release).
  - Generate signed `HMAC-SHA256` QR ticket payloads on registration confirmation.
  - Build `NotificationsModule` BullMQ consumer sending Registration Confirmation + QR Ticket Pass emails via Resend + in-app `My Tickets` page (`/{slug}/my-tickets`).
  - Build Organizer Attendee Roster view + sanitized CSV export (formula-injection hardened).
- **Exit Criteria / Verification Gate:**
  - **Concurrency Race Test:** Firing 50 simultaneous parallel HTTP `POST /registrations` requests for an event with `capacity = 10` results in **exactly 10** `201 Created` responses and **40** `409 EVENT_FULL` responses (`registered_count === 10`).
  - Club-only event cannot be registered for by non-members.
  - Cancelling a seat immediately makes 1 seat available and invalidates the previous QR signature (`ticket_secret` rotated/cancelled).

---

### Milestone 4: QR Check-In System & Gate Operations (Weeks 10–11)
**Goal:** Deliver fast, reliable mobile-browser gate scanning with real-time duplicate protection and manual fallback.

- **PRD Coverage:** `FR-CHK-02`..`04`
- **Key Deliverables:**
  - Build `CheckInModule`: QR signature parser/validator, idempotent `INSERT ... ON CONFLICT DO NOTHING` attendance recorder, manual check-in & check-in reversal endpoints (with mandatory `AuditLog` entries).
  - Build Mobile-First Web QR Gate Scanner UI (`/{slug}/manage/events/{id}/scanner`) using browser WebRTC camera (`html5-qrcode`), supporting:
    - Instant visual + audio feedback (`Green: Checked In`, `Amber: Already Checked In + timestamp/scanner`, `Red: Invalid/Cancelled/Wrong Event`).
    - Prominent display of attendee name & email for visual verification against college ID.
    - Live gate counter (`Checked In: 142 / 200`) with quick switch to `Manual Search Check-In`.
- **Exit Criteria / Verification Gate:**
  - **Idempotency Race Test:** Two concurrent scans of the same QR code return 1 `201 CHECKED_IN_NOW` and 1 `409 ALREADY_CHECKED_IN` with zero duplicate `AttendanceRecord` rows.
  - Manual physical test on actual iOS Safari + Android Chrome devices confirms camera permission flow and <500ms end-to-end scan-to-result feedback.
  - Scanning an Event A ticket at Event B's scanner returns `422 WRONG_EVENT`.

---

### Milestone 5: Verifiable Certificates & Analytics Dashboards (Weeks 12–13)
**Goal:** Complete the post-event value loop with async verifiable PDF certificates and institutional/club engagement insights.

- **PRD Coverage:** `FR-CERT-01`..`04`, `FR-ANL-01`..`03`
- **Key Deliverables:**
  - Build `CertificatesModule`: Eligibility check (`CHECKED_IN`), cryptographic `verification_code` + `SHA-256` `payload_hash` generation, BullMQ job producer (`certificates:render`).
  - Implement BullMQ Worker PDF pipeline using `PDFKit` + embedded `/verify/{code}` QR code + upload to private Cloudflare R2 bucket + `Certificate Issued` email dispatch.
  - Build Student Certificates Wallet (`/{slug}/my-certificates`) with presigned PDF download & copyable LinkedIn verification link.
  - Build Public Certificate Verification Portal (`/verify/[code]`) with rate-limiting, `VALID` / `REVOKED` badge, and strictly non-PII credential details; add Club/College Admin certificate revocation workflow.
  - Build `AnalyticsModule` & Recharts/shadcn dashboards for College Admins (`/{slug}/admin/analytics`) and Club Admins (`/{slug}/clubs/{clubSlug}/analytics`), backed by Redis TTL cache (`120s`).
- **Exit Criteria / Verification Gate:**
  - Batch issuing 250 test certificates in staging completes in **< 90 seconds** via `worker` while live HTTP `GET /events` latency stays < 150ms.
  - Unauthenticated `/verify/[code]` never returns `email`, `userId`, or internal IDs in API payload or HTML source.
  - Revoking a certificate immediately flips `/verify/[code]` to `REVOKED`.

---

### Milestone 6: Hardening, Security Audit, Staging & Pilot Launch (Weeks 14–16)
**Goal:** Stress-test production readiness, fix edge cases, set up observability/backups, and launch with 1–3 pilot colleges.

- **Key Deliverables:**
  - **Load & Burst Testing:** Run `k6` load tests simulating 150 req/sec registration stampede and 50 req/sec check-in burst against Railway Staging; tune Postgres pool sizes and indexes.
  - **Security & IDOR Audit:** Systematic checklist review of every controller endpoint for `AuthGuard`, `TenantGuard`, `ResourceScopeGuard`, Zod strict DTO validation (reject unknown fields), CORS headers, rate limiting, and CSRF verification.
  - **Observability & Backups:** Wire Sentry error tracking (`apps/web`, `api`, `worker`), configure BullMQ dead-letter alerts, verify Resend SPF/DKIM/DMARC records (`mail.campusos.app`), and test a full PostgreSQL backup + restore runbook on staging.
  - **Pilot Onboarding Kit:** Create seed scripts / documentation for pilot College Admins, run dry-run mock event end-to-end with 20 beta testers on mobile devices.
- **Exit Criteria / Pilot Launch Gate:**
  - Zero critical/high security findings; all CI isolation + concurrency + Playwright E2E tests pass.
  - Successful test database restore verified from backup snapshot.
  - First pilot college live on `app.campusos.app/{pilotSlug}` running a real campus event.

---

## 3. Post-MVP Roadmap

### Phase 2: Growth, White-Labeling & Campus Resilience (Months 5–7)
*Triggered after >= 3 pilot colleges validate weekly active usage and request deeper workflows:*

| Milestone | Scope | Key Engineering Additions |
| :--- | :--- | :--- |
| **P2-A: Registration Depth & Reminders** | Waitlist auto-promotion, custom event registration form builder (JSON Schema + Zod runtime validation), scheduled 24h/1h event reminder emails. | `Event.form_schema` JSONB, `WAITLISTED` registration state + BullMQ FIFO promotion job, delayed BullMQ reminder scheduler. |
| **P2-B: Resilient Gate Operations** | Anti-screenshot 30s rotating TOTP QR option per event, IndexedDB offline attendee cache + background check-in sync queue for dead-zone halls. | PWA service worker / IndexedDB queue, `client_scan_id` idempotency key, conflict resolution UI for offline sync. |
| **P2-C: White-Label & Multi-Day Fests** | Subdomain routing (`{slug}.campusos.app`), custom college domains (`events.college.edu`), multi-session tracks, team-based hackathon registrations, custom certificate visual templates. | Vercel Multi-Tenant Domain API, OAuth central callback broker (`auth.campusos.app`), `EventSession` & `Team` entities. |

### Phase 3: Monetization & Enterprise Institutional Scale (Months 8–12)
*Triggered by paid college contracts and fest ticketing demand:*

| Milestone | Scope | Key Engineering Additions |
| :--- | :--- | :--- |
| **P3-A: SaaS Billing & Paid Ticketing** | Self-serve Stripe Billing for college plans; Stripe Connect / Razorpay Route split payments for paid student fest tickets + automated refunds. | `BillingModule` (idempotent webhook processor, ledger entries, invoice PDFs), plan-tier feature flags. |
| **P3-B: Enterprise SSO & Compliance** | Institutional SAML 2.0 / OIDC login (Microsoft Entra ID / Okta / Shibboleth), automated NAAC/NBA/ABET co-curricular transcripts, student data retention/export tools. | Better Auth Enterprise SSO / SAML adapter, student transcript PDF aggregator. |
| **P3-C: Inter-College Marketplace & Scale** | Cross-tenant public fest discovery (`campusos.app/discover`), read replicas for analytics, nightly metric rollups, public webhooks/API keys for college ERPs. | Dedicated Read Replica connection in `AnalyticsModule`, `DailyTenantMetric` rollup worker, signed outbound webhooks. |

---

## 4. Quality Assurance & Solo-Ops Standards

### 4.1 Testing Pyramid Strategy
| Layer | Tooling | Mandatory Coverage Focus |
| :--- | :--- | :--- |
| **Unit Tests** | Vitest / Jest | RBAC permission evaluator, QR HMAC signing/tamper detection, CSV sanitizer, certificate payload hashing, Zod schemas. |
| **Integration Tests** | Vitest + Docker Postgres/Redis | **Every tenant-scoped module** tested for: (1) cross-tenant IDOR prevention (`Tenant A` vs `Tenant B`), (2) PostgreSQL RLS enforcement under `campusos_app` role, (3) concurrent registration capacity lock & check-in idempotency. |
| **End-to-End (E2E)** | Playwright | 4 critical journeys against Staging: College Setup -> Event Publish -> Student Register -> QR Check-In -> Certificate Verify. |

### 4.2 Definition of Done (Every Feature Ticket)
A feature is only marked complete when:
1. Shared DTOs/schemas exist in `packages/contracts` and are validated on both client and NestJS API.
2. Authorization guards (`AuthGuard`, `TenantGuard`, `ResourceScopeGuard`) and negative tests (401/403/404 cross-tenant) are written.
3. Database changes have reversible or additive Prisma migrations verified against RLS policies.
4. Mobile viewport (375px) and loading/error states are checked in Next.js UI.
5. CI passes (`lint`, `typecheck`, `test`, `build`).
