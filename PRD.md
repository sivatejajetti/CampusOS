# CampusOS — Product Requirements Document (PRD)

**Document Status:** Baseline Architecture & MVP Specification  
**Version:** 1.0  
**Author:** Senior Product Manager & Software Architect  
**Last Updated:** December 21, 2026  
**Related Documents:** [ARCHITECTURE.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ARCHITECTURE.md), [TECHNICAL-DECISIONS.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/TECHNICAL-DECISIONS.md), [ROADMAP.md](file:///c:/Users/legen/OneDrive/Desktop/CampusOS/ROADMAP.md)  

---

## 1. Executive Summary & Product Vision

### 1.1 Vision
**CampusOS** is an independent, multi-tenant SaaS platform that serves as the unified digital operating system for college campus ecosystems—connecting institution administrators, academic departments, student clubs, event organizers, and students on one reliable, strictly isolated platform.

Today, college event and community management is fragmented across Google Forms for registration, spreadsheets for attendee lists, WhatsApp/Discord groups for announcements, ad-hoc QR generators or paper sheets for attendance, Canva/PowerPoint for manual certificates, and zero institutional memory or analytics when student club leaders graduate each year.

CampusOS replaces this fragmented toolchain with an end-to-end campus workflow:
1. **Institutional Structure:** Colleges onboard as isolated tenants with departments and student clubs.
2. **Community & Discovery:** Clubs manage rosters and activities; students discover and join campus life in one portal.
3. **Structured Events & Atomic Registration:** Organizers publish events with capacity enforcement and digital passes.
4. **Fast Gate Operations:** Organizers verify attendance at venue gates via mobile-web QR scanning.
5. **Trustworthy Credentials:** Students receive cryptographically verifiable participation certificates with public verification URLs.
6. **Institutional Insights:** Administrators gain durable, cross-semester engagement analytics.

### 1.2 Target Customer & Commercial Reality
- **Primary Buyer:** College Administration / Dean of Student Affairs / Student Council bodies seeking centralized governance, verifiable co-curricular records, and institutional continuity.
- **Bottom-Up Wedge:** Active technical, cultural, and departmental clubs tired of managing 500-person hackathons and workshops across spreadsheets and Canva.
- **Operational Constraint:** Built for a **solo founder/engineer**—every product workflow must optimize for self-serve tenant onboarding, low support overhead, predictable unit economics (student MAU spikes during college fests), and strict MVP scoping.

---

## 2. User Roles & Scoped Role Model

CampusOS defines **five authenticated platform roles** plus one unauthenticated external actor (**Public Verifier**).

### 2.1 Critical Product Insight: Multi-Role Campus Reality
In real universities, roles are **contextual, not mutually exclusive**:
- A single student (`priya@oakridge.edu`) may simultaneously be:
  - A **Student** across the college (discovering and attending events),
  - A **Club Admin** of the *AI & Robotics Society*, and
  - An **Event Organizer** for an upcoming *CS Department Symposium*.
- A **Club Admin** of one club must **never** gain administrative or check-in privileges over another club's events.

Therefore, CampusOS models roles via **Platform Role + Tenant Membership + Scoped Resource Assignments**, allowing one user account to seamlessly switch between Student view and Organizer/Admin workflows within their authorized scopes.

### 2.2 Role Definitions

| Role | Scope | Primary Responsibilities |
| :--- | :--- | :--- |
| **Super Admin** | Platform-wide (Cross-tenant) | Platform operator (CampusOS founder). Provisions/suspends college tenants, assigns initial College Admins, manages tenant plan limits, monitors platform health and aggregate usage metrics. Does not casually browse private student PII without audited impersonation/support reason. |
| **College Admin** | Single Tenant (College) | Institutional owner. Configures college branding and email domain rules, creates/manages academic Departments and Clubs, appoints Club Admins, views college-wide analytics, moderates/overrides any event or certificate within their college. |
| **Club Admin** | Assigned Club(s) / Department(s) | Leader of a specific club or department unit. Manages club profile, approves/removes club members, creates events under the club, assigns Event Organizers for club events, issues/revokes club event certificates, views club-level analytics. |
| **Event Organizer** | Assigned Event(s) or Club Events | Operational manager for specific events. Configures event details, monitors registrations, exports attendee rosters, operates the QR gate scanner, performs manual check-ins, and triggers certificate issuance for checked-in attendees. |
| **Student** | Single Tenant (Default Member) | Core campus participant. Discovers college events, joins clubs, registers/cancels event seats, displays digital QR entry pass, tracks participation history, downloads PDF certificates, shares public verification links. |
| **Public Verifier** *(Unauthenticated)* | Single Certificate | External recruiter, faculty member, or scholarship reviewer opening a certificate verification URL or scanning the QR printed on a PDF certificate to confirm authenticity. |

---

## 3. Scope Separation: MVP vs. Future Phases

To enable a solo developer to launch a production-grade, pilot-ready platform in **16 weeks**, features are strictly partitioned.

### 3.1 MVP Scope (v1.0 — Pilot-Ready Core)
The MVP is complete when 1–3 pilot colleges can independently onboard, run live club events with 50–1,000 attendees, scan QR passes at gates, issue verifiable PDF certificates, and inspect engagement analytics—all with strict tenant isolation.

| Domain | Included in MVP (v1.0) |
| :--- | :--- |
| **Platform & Tenancy** | Super Admin manual/assisted tenant creation, tenant slug routing (`app.campusos.app/{slug}`), tenant suspension, soft DB plan limits, College Admin invite onboarding. |
| **Auth & Onboarding** | Email + Password, Google OAuth, Email OTP verification & password reset, verified-email domain auto-join (e.g., `@oakridge.edu`) + invite-link onboarding for non-institutional student emails. |
| **Campus Organization** | College profile settings & logo; Club CRUD with `department_tag` grouping (`OPEN` club membership in MVP + Admin add/remove roster); Scoped role assignments (`College Admin`, `Club Admin`, `Event Organizer`). |
| **Events & Registration** | Single-track event creation (Markdown description, venue/online URL, cover banner, capacity limits, registration window, `COLLEGE_WIDE` vs. `CLUB_MEMBERS_ONLY`), free registration with atomic seat locking, student cancellation, CSV roster export. |
| **QR Attendance** | Automatic signed QR ticket pass on registration (email + web portal), mobile-browser camera QR scanner for organizers, instant check-in validation (valid / duplicate / invalid / wrong-event), manual ticket-code / student lookup check-in, live headcount counter. |
| **Certificates** | Standardized CampusOS PDF certificate template parameterized with college logo, college name, club/department tag, event title, recipient name, date, and signatory text; transactional-outbox async batch issuance for `CHECKED_IN` attendees; frozen JSON snapshot + `HMAC-SHA256` integrity seal + 128-bit CSPRNG code; public `/verify/{code}` portal; certificate revocation. |
| **Notifications** | Reliable outbox-backed emails via BullMQ: email verification OTP, registration confirmation with QR pass, certificate issued notification with download/verify link. |
| **Analytics** | Lightweight cached KPI summary cards + CSV export for College Admin (total students, active clubs, events run, overall turnout %) and Club Admin (member count, event turnout %). |
| **Audit & Compliance** | Audit trail for privileged actions (tenant changes, role assignments, manual check-in overrides, certificate issuance/revocation). |

### 3.2 Future Scope — Phase 1.1 Fast-Follow & Phase 2 (Growth & Campus Engagement)
*Explicitly excluded from the 16-week Pilot MVP codebase and UI complexity until pilot feedback validates demand:*
- **Fast-Follow Polish (MVP+1, Weeks 17–20):** Club join approval queues (`APPROVAL_REQUIRED` workflow), dedicated Department hierarchy CRUD & department-scoped admin views, interactive Recharts time-series analytics dashboards & club leaderboards, automated self-serve tenant quota enforcement UI.
- **Custom Registration Form Builder:** Dynamic JSON-schema custom fields per event (T-shirt size, dietary restrictions, GitHub URL).
- **Waitlist & Auto-Promotion:** FIFO queue when capacity fills, automatically promoting and notifying waitlisted students upon cancellation.
- **Anti-Screenshot & Offline Gate Mode:** Rotating 30-second TOTP dynamic QR codes + IndexedDB offline gate check-in sync for low-connectivity basements/auditoriums.
- **Multi-Session & Team Events:** Multi-day fest schedules, per-session check-ins, and hackathon team registrations (2–4 students per team).
- **Custom Certificate Designer:** Visual template positioning / custom background uploads per college or club.
- **White-Label Domains:** Subdomain routing (`mit.campusos.app`) and custom CNAME domains (`events.oakridge.edu`).
- **Automated Reminders & In-App Bell:** Scheduled 24-hour and 1-hour pre-event reminders and in-app notification center.

### 3.3 Future Scope — Phase 3 (Monetization & Enterprise Scale)
*Explicitly excluded until multiple paying institutional contracts exist:*
- **Paid Event Ticketing:** Stripe Connect / Razorpay Route split payments, paid tiers, promo codes, GST/tax invoices, automated refunds.
- **Self-Serve SaaS Billing:** Automated subscription upgrades, Stripe Billing portal, usage-based overage billing.
- **Enterprise Institutional SSO:** SAML 2.0 / OIDC integration with campus Microsoft Entra ID, Okta, or Shibboleth.
- **Cross-Campus Public Marketplace:** Inter-college discovery portal allowing external students to register for open fests across tenants.
- **Accreditation & ERP Exports:** Automated NAAC / NBA / ABET student co-curricular credit transcripts and SIS/ERP webhooks.
- **WhatsApp / SMS Channels:** Twilio / Meta WhatsApp API event pass delivery.

---

## 4. User Journeys by Role

### 4.1 Super Admin Journeys
1. **Provision a New College Tenant:**
   - Logs into the Platform Admin console (`/admin`).
   - Enters college name (`Oakridge Institute of Technology`), URL slug (`oakridge`), allowed student email domains (`oakridge.edu`), plan tier (`PILOT`), and primary College Admin email (`dean.student@oakridge.edu`).
   - System creates the `Tenant` record, reserves the slug, generates a secure time-limited College Admin onboarding invite, and sends the welcome email.
   - *Failure/Edge State:* Duplicate slug or invalid domain syntax is rejected before provisioning; invite expiry (7 days) allows one-click resend.
2. **Suspend / Reactivate a Tenant & Inspect Usage:**
   - Views tenant table showing active students, events created this month, storage consumed, and status (`ACTIVE`, `SUSPENDED`).
   - Toggles a non-paying or abusive tenant to `SUSPENDED`, immediately blocking mutations and login access for that tenant while preserving data and keeping existing public certificate verification pages optionally marked or read-only.

### 4.2 College Admin Journeys
1. **Initial Campus Setup:**
   - Clicks onboarding invite link, sets credentials / signs in with Google, lands in `/oakridge/admin`.
   - Uploads college logo, configures college tagline/colors, verifies allowed email domain (`oakridge.edu`), and enables/disables open student self-signup by domain vs. invite-only.
2. **Structure Clubs & Department Tags:**
   - Creates clubs tagged by academic department (`Computer Science`, `Mechanical Engineering`, `Cultural Council`) with open student join in MVP (`APPROVAL_REQUIRED` added in MVP+1), and assigns initial `Club Admin` users (sending invite if user hasn't registered yet).
3. **Monitor Institutional Engagement:**
   - Opens College Summary Dashboard; inspects core campus metrics (total active students, active clubs, events held, overall registration-to-attendance turnout %) and exports summary CSVs.

### 4.3 Club Admin Journeys
1. **Manage Club Identity & Membership Roster:**
   - Switches to `/oakridge/clubs/robotics-club/manage`.
   - Updates club description, logo/banner, and social/contact links.
   - Views member roster, removes inactive/ineligible members if needed, and promotes active senior members to `Event Organizer` for the club or specific events. *(Pending-request approval queues follow in MVP+1.)*
2. **Oversee Club Events & Issue Certificates:**
   - Creates a club event (e.g., *Intro to ROS2 Workshop*) or reviews an event drafted by an assigned Event Organizer.
   - After event completion, reviews the checked-in attendee list and triggers batch certificate generation; revokes an erroneously issued certificate if a student left early or falsified attendance.

### 4.4 Event Organizer Journeys
1. **Create & Publish an Event:**
   - Opens organizer workspace, creates event: title, Markdown description, banner image, category (`Workshop`, `Hackathon`, `Seminar`, `Cultural`), date/time + timezone, venue (`Auditorium B`), capacity (`120`), registration cutoff, and visibility (`COLLEGE_WIDE` vs. `CLUB_MEMBERS_ONLY`).
   - Saves as `DRAFT` to preview, then clicks `Publish`—event immediately appears in the college discovery feed.
2. **Run Gate Check-In (Live Event Day):**
   - Opens mobile browser on phone/tablet, navigates to Event -> `Gate Scanner`, grants camera permission.
   - Scans student's QR pass:
     - **Valid Seat:** Green banner + chime + student name/ID + seat verified (`104 / 120 checked in`).
     - **Already Checked In:** Amber warning banner showing exact original check-in timestamp and who scanned it (`Already checked in at 09:42 AM by Alex`). Prevents double counting.
     - **Invalid / Wrong Event / Cancelled:** Red error banner with reason (`Ticket belongs to a different event` or `Registration was cancelled`).
   - For a student whose phone battery died, clicks `Manual Check-In`, searches student by name/email or ticket code, verifies college ID card visually, and checks them in (logged in audit trail as `MANUAL`).
3. **Post-Event Wrap-up:**
   - Exports final attendee CSV (registered vs. checked-in) for department records and triggers `Issue Certificates` for all `CHECKED_IN` participants.

### 4.5 Student Journeys
1. **Join Campus & Discover Events:**
   - Navigates to `app.campusos.app/oakridge` (or clicks campus invite link), signs in with `@oakridge.edu` Google account—automatically verified as a `Student` member of Oakridge.
   - Browses upcoming events feed, filters by `Computer Science` or `This Week`, views club pages, and joins the *Robotics Club*.
2. **Register & Attend an Event:**
   - Clicks `Register` on *Intro to ROS2 Workshop* (shows `18 seats remaining`).
   - Receives instant confirmation on screen and via email containing a unique QR Entry Pass (`My Tickets`).
   - Arrives at venue, opens QR pass on phone (bright screen mode), gets scanned in <1 second.
3. **Track Participation & Share Credentials:**
   - After the event, receives an email *"Your certificate is ready"*.
   - Visits `My Participation -> Certificates`, downloads the official PDF certificate, and copies the public verification URL (`campusos.app/verify/CMP-2026-4K9M2P7X8Q3R6N1V5T2H`) onto LinkedIn or their resume.

### 4.6 Public Verifier Journey
1. **Verify Certificate Authenticity:**
   - Recruiter clicks the LinkedIn credential link or scans the QR code on a student's PDF certificate.
   - Lands on `campusos.app/verify/CMP-2026-4K9M2P7X8Q3R6N1V5T2H` (zero login required).
   - Sees verified badge (`VALID` or `REVOKED`), Student Full Name, Issuing College Name + Logo, Organizing Club/Department, Event Title, Event Date, Issuance Timestamp, and Certificate ID—without exposing student email, phone, or internal IDs.

---

## 5. Functional Requirements

### 5.1 Authentication & Identity (`FR-AUTH`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-AUTH-01` | Support email/password registration, Google OAuth, and email verification/password reset. | MVP | Users can register, verify email via OTP/link, reset forgotten passwords, and sign in via Google within one unified identity table. |
| `FR-AUTH-02` | Support verified-email tenant domain auto-enrollment and invite links. | MVP | Only accounts with `email_verified = true` auto-join a tenant on exact lowercase domain match (`@oakridge.edu`); Google OAuth invalidates unverified password stubs before linking; non-institutional emails require a valid tenant invite token; suspended memberships are never auto-reactivated. |
| `FR-AUTH-03` | Single user identity supports multi-context role switching within a tenant. | MVP | A user who is `Student` + `Club Admin` + `Event Organizer` accesses all authorized dashboards without re-authenticating or maintaining multiple accounts. |
| `FR-AUTH-04` | Session management with secure logout and token revocation. | MVP | Logout invalidates session in Redis/DB immediately; password reset revokes all active sessions. |

### 5.2 Tenancy & Platform Admin (`FR-TEN`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-TEN-01` | Super Admin can create, configure, suspend, and reactivate college tenants. | MVP | Creating a tenant reserves a globally unique URL slug (`^[a-z0-9-]+$`), sets status `ACTIVE`, and generates an onboarding invite for the initial College Admin. |
| `FR-TEN-02` | Strict logical data isolation across all tenant-owned data. | MVP | No user in Tenant A can view, enumerate, mutate, or reference clubs, events, users, registrations, or analytics belonging to Tenant B. |
| `FR-TEN-03` | Soft tenant plan quotas with Super Admin visibility. | MVP | Tenants persist plan tier and soft limits in DB; Super Admin views usage vs. limits (automated self-serve enforcement UI deferred to MVP+1). |

### 5.3 Campus Organization: Clubs & Rosters (`FR-ORG`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-ORG-01` | College Admin can CRUD Clubs (with `department_tag`) and assign Club Admins. | MVP | Clubs belong strictly to one tenant; slug uniqueness is enforced per tenant (`(tenant_id, slug)`). |
| `FR-ORG-02` | Open club join in MVP; approval-based membership queues in Fast-Follow. | MVP / P1.1 | MVP clubs support immediate `OPEN` student enrollment and Admin roster removal; `APPROVAL_REQUIRED` queues ship in MVP+1 without breaking schema. |
| `FR-ORG-03` | Scoped Organizer delegation. | MVP | College Admin or Club Admin can assign/revoke `Event Organizer` permissions for a club or specific event to any active tenant member. |

### 5.4 Event Lifecycle & Registration (`FR-EVT`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-EVT-01` | Event CRUD with draft/published/cancelled/completed states. | MVP | Only `PUBLISHED` events appear in student feeds; cancelling a published event prevents new registrations and triggers cancellation notices to registered attendees. |
| `FR-EVT-02` | Event discovery feed with search, club/department filter, category filter, and date sorting. | MVP | Discovery queries return results within tenant boundaries in <300ms p95 with pagination. |
| `FR-EVT-03` | Atomic capacity-enforced student registration. | MVP | Concurrent registrations for the final remaining seat allow exactly 1 `CONFIRMED` registration and reject surplus requests with a clear `EVENT_FULL` response—never exceeding `capacity`. |
| `FR-EVT-04` | Registration uniqueness and self-cancellation. | MVP | One student cannot hold two active registrations for the same event; cancelling before the event frees the seat atomically and invalidates their QR ticket. |
| `FR-EVT-05` | Attendee roster view and CSV export for organizers. | MVP | Organizers can filter registrations by status (`CONFIRMED`, `CANCELLED`, `CHECKED_IN`) and export safe CSV (formula-injection sanitized). |

### 5.5 QR Check-In & Attendance (`FR-CHK`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-CHK-01` | Cryptographically signed QR ticket generated per confirmed registration. | MVP | QR payload encodes signed ticket identifier (`HMAC-SHA256`); tampering with payload fails signature check immediately. |
| `FR-CHK-02` | Mobile-browser QR scanner endpoint & UI. | MVP | Organizers scan via device camera without installing a native app; response differentiates `CHECKED_IN_NOW`, `ALREADY_CHECKED_IN`, `CANCELLED`, `WRONG_EVENT`, and `INVALID_TOKEN`. |
| `FR-CHK-03` | Idempotent attendance recording under concurrent scans. | MVP | Simultaneous scans of the same QR code at two entrance gates produce exactly one `AttendanceRecord` (`201`) and one deterministic duplicate warning (`409`) with initial scan metadata. |
| `FR-CHK-04` | Manual check-in & check-in reversal by authorized event staff. | MVP | Organizers can manually mark or undo attendance with mandatory audit log recording actor, timestamp, and method (`QR_SCAN` vs. `MANUAL`). |

### 5.6 Verifiable Certificates (`FR-CERT`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-CERT-01` | Eligibility-gated certificate issuance. | MVP | Certificates can only be generated for registrations with verified `CHECKED_IN` attendance (unless explicitly overridden by College Admin, logged in audit). |
| `FR-CERT-02` | Transactional-outbox async PDF generation and durable object storage. | MVP | Batch issuance for 500 attendees commits `PENDING` certificates + `OutboxEvent` atomically and returns `202 Accepted`; BullMQ worker renders PDFs idempotently, stores in Cloudflare R2, and sends exactly-once completion emails. |
| `FR-CERT-03` | 128-bit CSPRNG verification code, frozen snapshot, HMAC seal & public verification endpoint. | MVP | Every certificate has a 128-bit CSPRNG Crockford Base32 code (`CMP-YYYY-<20-char>`), an immutable `snapshot_json`, and a server-keyed `HMAC-SHA256` `integrity_seal`; `/verify/{code}` checks DB status + HMAC seal and exposes zero student PII. |
| `FR-CERT-04` | Certificate revocation and superseding re-issuance. | MVP | Club Admin or College Admin can revoke a certificate with a reason code; `/verify/{code}` immediately reflects `REVOKED`. Re-issuance revokes the prior record (`superseded_by_id`) and generates a new immutable certificate. |

### 5.7 Analytics & Reporting (`FR-ANL`)
| ID | Requirement | Priority | Acceptance Criteria |
| :--- | :--- | :--- | :--- |
| `FR-ANL-01` | Event-level real-time summary for Organizers. | MVP | Displays total capacity, confirmed registrations, checked-in count, turnout %, and certificates issued. |
| `FR-ANL-02` | Club-level summary counters for Club Admins. | MVP | Displays member count, total events, and average turnout rate over selectable date ranges (trend charts in MVP+1). |
| `FR-ANL-03` | College-wide summary KPI dashboard for College Admins. | MVP | Displays active students, total clubs, total events, campus-wide turnout rate, and CSV summary export (served from Redis cache; time-series charts in MVP+1). |

---

## 6. Non-Functional Requirements (NFRs)

| Category | Target / Requirement | Measurement & Rationale |
| :--- | :--- | :--- |
| **Performance (API Latency)** | Read APIs p95 < **200ms**; Write APIs p95 < **400ms**; QR Check-In validation p95 < **250ms**. | Gate queues build rapidly if QR scanning takes >1s per student. |
| **Throughput (Burst Traffic)** | Support **150 req/sec** burst on registration launch & gate check-in for a 1,000-student fest opening. | Typical campus fest releases 500 seats at 12:00 PM sharp; atomic DB + Redis caching handles burst on modest hardware. |
| **Background Job SLA** | Batch certificate generation of **500 PDFs** completes within **< 3 minutes** without degrading HTTP API latency. | Isolated BullMQ worker process prevents CPU/RAM exhaustion from affecting live users. |
| **Availability** | **99.5%** monthly uptime in MVP; **99.9%** target in Phase 2+ (excluding scheduled maintenance windows). | Realistic SLA for a solo-operated SaaS on managed cloud PaaS before multi-region HA. |
| **Security & Isolation** | Zero cross-tenant read/write leakage (verified by automated CI isolation test suite); TLS 1.2+ in transit; AES-256 at rest; Argon2id passwords; HttpOnly cookies. | Multi-tenant educational data requires institutional trust; DB-level RLS backs up app-level filters. |
| **Privacy & Data Minimization** | Public certificate verification exposes only display name, college, club, event, date, and status—never email, phone, or student ID. Support tenant data export/deletion on offboarding. | Aligns with FERPA/DPDP/GDPR minimization principles without premature enterprise certification overhead. |
| **Mobile Usability** | QR Gate Scanner & Student QR Pass work smoothly on budget Android/iOS browsers (Chrome/Safari) down to 360px viewport width; Lighthouse Mobile Performance >= 85. | 90%+ of student attendees and gate volunteers use mobile browsers on campus. |
| **Accessibility** | WCAG 2.1 Level AA compliance for student discovery, registration, and public verification portals (keyboard navigation, contrast, screen-reader labels). | Essential for inclusive higher-education institutions. |
| **Observability** | Structured JSON logs with `requestId`, `tenantId`, `userId`; error tracking (Sentry); queue depth & dead-letter alerts. | Essential for a single engineer to diagnose production issues in minutes. |

---

## 7. Key Product Metrics & Success KPIs

| Metric | Definition | Target (Pilot Phase) |
| :--- | :--- | :--- |
| **Tenant Activation** | % of onboarded colleges that create >= 2 clubs and publish >= 1 event within 14 days | >= 80% |
| **Student Adoption** | % of registered students who attend >= 1 event within 30 days | >= 60% |
| **Gate Scan Speed & Reliability** | % of check-ins completed via QR scan (vs. manual fallback) | >= 90% |
| **Certificate Verification Trust** | % of issued certificates viewed/verified at least once via public link | >= 25% |
| **Organizer Time Saved** | Time from event end to all certificates delivered | < 10 minutes (vs. days manually) |

---

## 8. Assumptions, Risks & Dependencies

### 8.1 Assumptions
1. Pilot colleges have reliable 4G/campus Wi-Fi at main event venues (justifying deferring offline IndexedDB check-in to Phase 2, with manual code check-in as immediate fallback).
2. Colleges will accept a clean, co-branded standardized certificate template in MVP rather than requiring pixel-perfect custom PDF builders on Day 1.
3. Students primarily access CampusOS via mobile web browsers (PWA-ready responsive web), eliminating the need to maintain iOS/Android native apps in MVP.
4. Most students possess a college `.edu`/institutional email or can be onboarded via College Admin controlled invite links.

### 8.2 Product Risks & Mitigations
| Risk | Likelihood | Impact | Mitigation |
| :--- | :--- | :--- | :--- |
| **Low student adoption if registration feels heavy** | High | High | One-click Google OAuth with `.edu` auto-join; zero-friction 1-click registration without long forms in MVP. |
| **Buddy check-in via QR screenshot sharing** | Medium | Medium | Show student full name & email/roll identifier prominently on organizer scanner screen upon scan for quick visual confirmation; add rotating 30s TOTP QR in Phase 2. |
| **Email deliverability failure (QR passes landing in spam)** | High | High | Always surface the QR pass immediately in the web UI (`My Tickets`) so email is a convenience, not a single point of failure; configure SPF/DKIM/DMARC properly on transactional email domain. |
| **Club leadership turnover each academic year** | High | Medium | Allow College Admins to reassign `Club Admin` roles anytime; retain all historical events, rosters, and certificates under the College tenant regardless of individual user graduation. |
| **Scope creep delaying launch past semester start** | High | High | Strictly enforce MVP vs. Phase 2 boundaries; defer payments, custom forms, and custom domains until 3 pilot colleges validate core loop. |
