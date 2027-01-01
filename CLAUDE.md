# CLAUDE.md

## Project structure

Monorepo with two main modules:

- `quizonline-server/` : Django 6 backend (REST API, Celery, Redis)
- `quizonline-frontend/` : Angular 22 frontend (TypeScript 6.0; Optimus UI 2.x — 2.x = Angular 22, 1.x = Angular 21 — `@openng/optimus-ui`, the MIT community fork of PrimeNG 21, same components/selectors/API, `provideOptimus`, Aura via `@openng/optimus-ui-themes`, `pi pi-*` icons via `@openng/icons`; **PrimeNG ≥ 22 is banned in the fleet** (commercial licence) — see foxugly-ops `STANDARD-frontend-layout.md` « Bibliothèque UI »; generated API client)

## Frontend conventions

- Change detection: `OnPush` everywhere
- Dependency injection: `inject()` function, not constructor injection
- Signals: use Angular signals for reactive state
- Component I/O: `input()` / `output()` functions, not decorators
- Do NOT add `standalone: true` (it is the default in Angular 21)
- Layout pattern: meta-grid pattern for responsive layouts
- **Button sizing**:
  - `size="small"` only for actions inside a table row or tightly coupled to a list (row actions, inline list-item buttons, table toolbar buttons such as "Clear filters" / "Export CSV" that live in the same card as the table).
  - Default (no `size`) for page-level primary/secondary actions: page hero CTAs, form submit/cancel, dialog footer, page toolbar primary actions.
  - Never `size="large"`.
- **Tooltip position**: row-action button tooltips in tables/lists use `tooltipPosition="top"` (Optimus UI defaults to `"right"`, which overflows the rightmost actions column and clips the last button). Page-header / toolbar button tooltips use `tooltipPosition="bottom"`.
- **Empty states**: use `<app-empty-state>` (under `shared/components/empty-state/`) with `density="compact"` inside table empty rows and dropdowns, default density on page sections.
- **State display & controls**:
  - Display ANY state (`active`/`inactive`, `published`/`draft`, access mode `open`/`approval`/`invite`) with `<app-status-badge>` (under `shared/components/status-badge/`) — never a bare icon or an ad-hoc `<p-tag>`. Labels come from the shared `inject(UiTextService).ui` dictionary (`ui().status.*` / `ui().access.*`). `inactive` and `draft` are both grey (`secondary`) on purpose — "not live"; red is reserved for real errors.
  - Toggle a binary state with `<p-toggleswitch>` (active, course/section/lesson publish). A publish toggle that fails a server pre-condition reverts and surfaces the reason via `AppToastService` — see `course-edit.ts onPublishToggle`.
- **Dates in tables**: prefer `| relativeDate` over `| date:'short'` / `'medium'`. Keep the absolute date one hover away via `[attr.title]="value | date:'medium'"`. Keep `| date:` for genuinely future timestamps (e.g. `expires_at`) and for recap pages where exact dates matter.

## i18n

5 supported languages: FR, EN, NL, IT, ES.

- `editor-ui-text/` : labels for quiz editor UI
- `ui-text/` : shell, auth and admin UI text — accessed via `inject(UiTextService).ui` / `.editor`
- Page-scoped i18n lives next to the component (`pages/<page>/<page>.i18n.ts`) and is bound reactively through `inject(UiTextService).localized(getXxxUiText)`
- Every new page-scoped dictionary must be registered in `quizonline-frontend/scripts/check-i18n.ts` so the build-time completeness check covers it
- **EN terminology**: the LMS / quiz concept formerly labelled "Subject" is rendered as "Topic" in English (FR/NL/IT/ES keep `Sujet` / `Onderwerp` / `Argomento` / `Tema`). Code identifiers (`SubjectService`, `subject_ids`, route `/subject/...`, JSON keys `"subjects"`) still use the canonical backend name — the rename is purely user-facing.

## Shared UI building blocks

- `<app-page-header [title]>` (under `shared/components/page-header/`) is the canonical page header used by every LMS shell. Three slots: `[slot=left]` / centered title / `[slot=right]`. Project content **directly** onto the slot (no inner wrapping `<div slot="left">`) so the slot's `gap: 0.5rem` applies between siblings. `@if` / `@for` work transparently — the projected elements still match the slot selector after the conditional resolves.
- `<app-block-translate-button>` (under `shared/learning/block-editors/block-translate-button.ts`) is the inline "translate from current tab" affordance every translatable block editor renders next to its language tabs. Reads the active tab as source, fills blanks only.
- `<app-lesson-reader>` (under `shared/learning/lesson-reader/`) is the shared outline + body + scroll-spy host used by both `/lesson/{id}` (with `scrollSpy=true`) and the preview mode of the course editor's lesson pane (`<app-lesson-content-editor>`). Owns the single `block-{id}` anchor scheme.
- `shared/learning/default-lang.ts` exposes `pickDefaultLang(availableLangs, userLang)` — every multilingual editor uses this to pick the initial active tab (user's UI language when allowed, else first allowed language).

## Backend conventions

- Admin endpoints: protected with `IsSuperUser` permission class
- Rate limiting: `ScopedRateThrottle` on public endpoints; every scope is overridable via `THROTTLE_*` env vars (see `.env.example`)
- Email: outbox pattern with Celery delivery
- Tests: `pytest` and Django test runner
- Course create: the slug is always made unique server-side (`-2`, `-3`…, explicit slugs too) with a bounded retry on a concurrent-insert collision; a model `full_clean()` error is returned as a DRF 400 keyed by API field names (`language_code`, not `language`), model-level errors under `non_field_errors`. Section / lesson creates pick `order` (and the lesson slug) server-side too.
- Private files (certificate PDFs) use `core.storage.private_storage` (`private_media/`, outside `MEDIA_ROOT`, random names) and are served only by a permission-checked view via `core.private_files.private_file_response` (prod: `X-Accel-Redirect` to nginx's `internal` `/_protected/`). Never put personal documents under `/media/`.
- Block uploads are allow-listed by extension AND magic bytes (`block/upload_validation.py`; mirror any change in the editors' `accept`). nginx adds a sandboxing CSP + `attachment` on `/media/`.
- **Refresh token transport (fleet design, piloted on PushIT — PushIT_server #69 / PushIT_frontend #92).** The SPA sends `X-Auth-Mode: cookie` (+ `withCredentials`) on its auth calls only (`services/auth/auth-cookie.ts`): login `POST /api/v1/token/` (`remember_me` → `persist=false` claim → browser-session cookie, kept by rotation and copied into access tokens), magic-link exchange, `token/refresh/`, `token/blacklist/` (logout, 204, idempotent, no Bearer needed), password change (now revokes every refresh token **and returns a fresh pair**) and `DELETE /user/me/` (clears the cookie). In cookie mode the refresh token goes into `quizonline_refresh` — `HttpOnly; Secure; SameSite=Lax; Path=/api/v1/token/`, host-only — and is omitted from the body (`customuser/refresh_cookie.py`, `token_views.py`). Without the header nothing changes (body tokens for scripts / old bundles). Every cookie-mode call must carry an `Origin` in `CORS_ALLOWED_ORIGINS` (403 `origin_not_allowed`; prod lists `https://quizonline.foxugly.com`). Prod is **same-origin** (nginx proxies `/api/`), so no CORS preflight there; dev/e2e (`:4200` → `:8000`/`:8001`) is cross-origin but same-site, hence `CORS_ALLOW_CREDENTIALS` + `x-auth-mode` in `CORS_ALLOW_HEADERS` (a `*` origin is refused at import). SPA: access token in memory only; `AuthService.restore()` (APP_INITIALIZER) refreshes through the cookie when the non-secret `quizonline.session` hint exists (10 s cap); `storage` events on that hint sync tabs (never a token); Web Lock `quizonline-token-refresh` serialises refreshes; a legacy `refresh_token` in local/session storage is presented once in the refresh body then deleted; only 400/401/403 from refresh end the session.
- Auth tokens: e-mail confirmation uses `customuser.tokens.email_confirmation_token_generator` (never the password-reset generator); magic links are single-use (account-state fingerprint + `last_login` bump under a row lock).
- GDPR: account deletion detaches certificates (`holder_name` snapshot, no e-mail) and cascades login logs; `core.tasks.purge_expired_personal_data` (daily beat) applies `RETENTION_CONNECTION_EVENT_DAYS` (365) / `RETENTION_OUTBOUND_EMAIL_DAYS` (30).
- Iframe URLs: video / embed blocks only accept https YouTube / Vimeo (`block/url_policy.py`, + `LMS_EMBED_ALLOWED_HOSTS`); the SPA mirrors the CSP `frame-src` in `block-renderers/frame-policy.ts` and sandboxes every frame. Extend all three together.
- Domain ownership transfer links carry a nonce stored on the `transfer.initiate` audit row: a newer transfer, an accept or `DELETE /domain/{id}/transfer/` kills the link (`transfer_token.transfer_is_current`).
- Prod hides the OpenAPI schema / Swagger UI (`API_SCHEMA_PUBLIC=False`, staff only); `/health/` never returns error details and caches the Celery ping 30 s.
- Lint: ruff is pinned to the same version in `requirements.in` (and its lock), `.pre-commit-config.yaml` (`rev:`) and CI — bump all three together.

## Admin 2FA

`/admin/` requires a TOTP second factor for **every** staff account (django-otp 1.8.1 + qrcode 8.2,
app `quizonline-server/admin_2fa/`, ported from the fleet reference Poker_server). API/JWT users
(SPA, cookie or body tokens) see nothing of it.

- **Wiring**: `"admin_2fa.apps.OTPAdminConfig"` *replaces* `"django.contrib.admin"` (it makes
  `admin.site` an `Admin2FASite`, whose `has_permission` also needs `user.is_verified()`); plus
  `django_otp`, `otp_totp`, `otp_static`, `admin_2fa` in INSTALLED_APPS and
  `django_otp.middleware.OTPMiddleware` right after `AuthenticationMiddleware`
  (`config/settings_base.py`). `OTP_TOTP_ISSUER` is the label in the authenticator app. A missing
  piece fails `manage.py check` (`admin_2fa.E001-E004`). A custom `AdminSite` must subclass
  `admin_2fa.sites.Admin2FASite`.
- **Flow**: password on `/admin/login/` → `/admin/2fa/setup/` (first time: QR code + key, confirm one
  code, 10 single-use backup codes shown **once**) or `/admin/2fa/verify/` (TOTP code or a backup
  code). Server-rendered admin templates, CSRF, `never_cache`, no inline script/style.
- **Brute force**: django-otp throttles each device (1 s, 2 s, 4 s… after each wrong code) and nginx
  puts `/admin/2fa/` in the same `quizonline_admin_login` zone as the login (10 r/min per IP,
  `deploy/nginx/quizonline-limits.conf`).
- **Lost phone / locked out** (on the box, as the gunicorn unit would run it):

  ```bash
  sudo systemd-run --wait --pipe --quiet --uid=quizonline --gid=quizonline \
    -p EnvironmentFile=/run/quizonline/.env -p WorkingDirectory=/srv/quizonline/QuizOnline/quizonline-server \
    /srv/quizonline/QuizOnline/quizonline-server/.venv/bin/python manage.py admin_2fa_reset <email>
  ```

  deletes the user's devices (re-enrolment at the next admin login); `--unlock` only clears the delay.
- **Tests on admin pages**: use `admin_2fa.testing.force_admin_login(client, user)`, not
  `client.force_login` (the admin would redirect to the second factor).
- **Secrets**: never log or send to Sentry the TOTP key, the QR code or a backup code — the views keep
  them in `Redacted` wrappers and the form field is named `token` (scrubbed by Sentry).

## Domain features (Phase B / C / D)

Production-grade moderation, invitations and observability on every `Domain`:

- **Bulk approve / reject** join requests via `POST /api/domain/{id}/join-request/bulk-approve|bulk-reject/` (atomic, audited, returns `{processed, skipped}`)
- **Multi-domain invite** fan-out: `POST /api/domain/{id}/invite/` accepts `additional_domain_ids` to invite the same email list to several domains in one call; tighter `domain_invite_fanout` throttle bucket
- **Analytics** per domain: `GET /api/domain/{id}/analytics/` returns counters + acceptance rate + median time-to-decision + top deciders. Surfaced as the "Analytics" tab in `/domain/{id}/edit` and deep-linked via `?tab=analytics`
- **Moderation tile** (`GET /api/domain/moderation-summary/`) cached per-user 60 s with proactive invalidation on every mutation that changes pending count or the moderator set
- **Magic-link login** via `/api/auth/magic-link/request|exchange/` — passwordless sign-in
- **Transfer ownership** — `POST /api/domain/{id}/transfer/` issues a signed invitation to the future owner
- **Persistent invitations** (`DomainInvite`) with resend / revoke / accept-state lookup
- **Audit log** (`DomainAuditLog`) per domain, exposed in the edit page
- **Per-user notification preferences** on `CustomUser.notification_prefs`

## Domain features (Phase E — LMS)

LMS lives in flat Django apps mounted at `/api/` (no `/api/lms/` prefix):

- `course/` + `lesson/` + `block/` : `Course / Section / Lesson / Block` (parler-translated). All content scoped to a `Domain`. `Block` has 8 types (`rich_text / image / video / file / quiz / callout / code / embed`) validated by `.clean()`. HTML in `rich_text` is sanitised via `nh3` on save (XSS-safe whitelist).
- `enrollment/` + `certificate/` : `CourseEnrollment / LessonProgress / CourseProgress / Certificate / CertificateSequence`. Services handle the lifecycle: `enroll_user_to_course` (3 modes), `mark_lesson_completed`, `calculate_course_progress`, `issue_certificate_if_eligible`. Celery + `reportlab` render the certificate PDF on-commit. On-commit notifications send 5 email templates (enrollment created/approved/rejected, course completed, certificate issued) localised via `gettext` + `.po`. Per-course certificate config: `Course.issues_certificate` gates emission (default true) and `Course.certificate_validity_months` drives a frozen `Certificate.expires_at` at issue time (0 = no expiration). Per-domain PDF branding (logo + signatory name + translatable signatory title) lives on `Domain.certificate_logo` / `certificate_signatory_name` / `certificate_signatory_title` and is embedded by `pdf_export.build_certificate_pdf`.
- `assessment/` : `LessonQuiz` bridge to `quiz.QuizTemplate`. `post_save` signal on `quiz.Quiz` propagates passing scores (`>= required_score_percent`) to `enrollment.mark_lesson_completed` and to `issue_certificate_if_eligible` for course-level final quizzes.

Machine translation on create: creating a section or lesson enqueues `course.tasks.fill_missing_translations` on commit, which DeepL-translates the course-language values into the domain's other allowed languages, filling ONLY empty values (no-op when DeepL is not configured, never raises).

Roles map directly onto existing Domain roles: superuser = admin; Domain owner/manager = instructor; Domain member = learner. No new permission tables.

A Course's primary `language` and parler translations are constrained to `Domain.allowed_languages` — enforced at the model `.clean()` level AND in `TranslationsField.to_internal_value()`.

Key endpoints under `/api/` (`config/api_urls.py`):
- `course/`, `section/`, `lesson/`, `block/` — CRUD + `reorder` actions + `publish` / `unpublish` / `clone` on courses
- `lesson/{id}/move/` (POST `{section, position}`) — moves a lesson within / across sections of its course in one transaction
- `course/?domain=<id>&level=<lvl>` — list filters consumed by the catalog dropdowns
- `course/{id}/analytics/` — instructor-gated aggregated KPIs (enrollment counts, completion rate, median progress, certificates issued, 30-day enrollment trend) used by the course-edit "Analytics" tab
- `enrollment/`, `course/{id}/enroll/`, `lesson/{id}/start/`, `lesson/{id}/complete/`
- `progress/`, `me/progress/`
- `certificate/`, `certificate/{id}/pdf/`, `verify/{token}/` (public, anon throttle scope `lms_cert_verify`)
- `validation-quiz/`

`LessonDetailSerializer` is the read-heavy shape consumed by both `lesson-view` (learner) and `<app-lesson-content-editor>` (instructor). On top of the model fields it surfaces:
- `course_id` / `course_slug` / `domain_id` — used by back buttons, the quiz-template picker scope, and routing
- `can_manage` — gates the instructor "Edit" affordance + every write action on the lesson
- `prev_lesson` / `next_lesson` (`{id, title}` or null) — power the lesson-view footer's previous / next chevron buttons. Ordered by `(section.order, lesson.order)` so the traversal bridges section boundaries.
- `section_title` + `position_in_section` (`{current, total}`) — power the "Leçon 2/5 — Setup" subtitle above the lesson title

`ContentBlock` exposes a translatable `title` field on every type (including `rich_text`, `quiz`, `code` — previously they had none). The title feeds the lesson-view block outline and the in-content card heading. Empty payload draft creates are explicitly allowed (`ContentBlockSerializer.validate` skips `full_clean` when `self.instance is None`, and `_filter_allowed_lang_codes` short-circuits on empty input so a domain with no `allowed_languages` does not 400 the empty-translation draft).

Frontend pages live directly under `pages/` (no `lms/` prefix):
- Learner: `catalog` (search + level + domain filters), `course-detail`, `lesson-view` (left block outline + prev/next footer + position subtitle), `progress`, `certificate-list`, `certificate-view`, `certificate-verify` (public, no auth)
- Instructor: `course-edit` (tabs: info / content / enrollment / analytics, active tab in `?tab=` — analytics tab pulls from `/api/course/{id}/analytics/` and renders KPIs + a 30-day sparkline). The **Content** tab is a two-pane editor: `CourseOutline` (sections + lessons, inline add / rename, drag-and-drop incl. cross-section moves via `POST /api/v1/lesson/{id}/move/`, per-row "Translations…" dialog) on the left, `<app-lesson-content-editor>` (`shared/learning/lesson-content-editor/`) for the lesson in `?lesson=` on the right: block list via `@angular/cdk/drag-drop` + 8 block editors with explicit Save / Cancel / Édit per block + per-language translation tabs + inline translate button per editor + learner preview toggle. Unsaved block edits are guarded by `unsavedChangesGuard` (route re-runs it on `?tab=` / `?lesson=` changes, incl. browser back / forward) + a `beforeunload` prompt. `/lesson/{id}/edit` (`lesson-edit`) is only a redirect to `/course/{courseId}/edit?tab=content&lesson={id}`. Callout blocks carry a semantic variant (info / success / warning / error) stored in `metadata.variant` that drives the left-border colour.
- Unified post-login hub: `/dashboard` aggregates LMS courses + certificates + quizzes + catalog (auth-gated). Users who manage at least one domain (owner / manager / superuser — same rule as course creation server-side) also get a "Mes cours en rédaction" tile (≤ 5 unpublished manageable courses → `?tab=content`, plus "Créer un cours"), and the top menu "Cours" adds "Mes cours" + "Créer un cours" for them.

Quiz block editor uses a `<p-autoComplete>` template picker scoped to the parent course's `domain_id` (from `LessonDetailSerializer.domain_id`); search by title, dropdown shows mode + question count. Image / file blocks use `<p-fileupload customUpload>` so the existing `UploadService` keeps owning the multipart PATCH. Video block auto-detects the provider from the URL (YouTube / Vimeo) and renders a live preview iframe.

The rich-text sanitizer (`block/sanitizer.py`) allows inline `style` attributes on a small set of formatting tags with a strict CSS allowlist (`color`, `background-color`, `text-align`, `text-decoration`, `font-weight/style/size`) so Quill colour / alignment round-trips through save — anything else (including `url(...)` and `expression(...)` payloads) is scrubbed.

Throttle scopes env-overridable + SSM-seedable (`/quizonline/prod/THROTTLE_*`):
- `lms_enroll` (default 20/min)
- `lms_block_write` (default 120/min)
- `lms_cert_verify` (default 60/min — anon)
- `translate` (default 30/min — caps the paid DeepL batch fan-out on `POST /api/translate/`; the request body is also bounded to ≤50 items, ≤20000 chars/item)

Spec + plan:
- [docs/superpowers/specs/2026-05-18-lms-app-design.md](docs/superpowers/specs/2026-05-18-lms-app-design.md) — design spec
- [docs/superpowers/plans/2026-05-18-lms-app-implementation.md](docs/superpowers/plans/2026-05-18-lms-app-implementation.md) — implementation plan

## Deployment

- AWS EC2 in **eu-west-1**, repo at `/srv/quizonline/QuizOnline/`
- Own Unix user `quizonline`, without sudo (OPERATIONS.md §3.31): code `750`, closed to the other sites; nginx only reads `/srv/quizonline/{static,media,private_media,www}` (setgid, group `www-data`). Gunicorn binds 127.0.0.1:8000
- Reverse proxy: **nginx** (the `deploy/apache.conf` template is kept for parity but unused)
- **CI → Deploy pipeline** (GitHub Actions on push to `main`): assumes the `quizonline-deploy` IAM role via OIDC (no long-lived SSH key in GH Secrets), builds the Angular bundle on the runner, uploads it to S3 (`foxugly-deploy/builds/quizonline/<sha>.tar.gz`), then fires `aws ssm send-command` against the EC2 instance. On the box, root installs units and nginx files from its own git mirror, runs `deploy/deploy.sh` as `quizonline`, restarts the services, then swaps the bundle into `/srv/quizonline/www/site`
- systemd units in `deploy/`: `quizonline-gunicorn.service`, `quizonline-celery.service`, `quizonline-celery-beat.service`. Scheduled DB backup is fleet-wide (`OPERATIONS.md §3.23`, weekly to S3); `deploy/backup-db.sh` stays for manual pre-migration dumps
- Frontend bundle served from `/srv/quizonline/www/site`; CSS-referenced media bundled to `bundle-media/` to avoid clashing with Django uploads at `/media/`
- **Dependencies**: `quizonline-server/requirements.in` lists the direct deps (dev tools included); `requirements.txt` is the hash-pinned lock generated from it — `uv pip compile requirements.in --generate-hashes --universal --python-version 3.14 -o requirements.txt` (universal: Linux prod + Windows dev). Install with `pip install --require-hashes -r requirements.txt`; `deploy.sh` installs exactly the lock (`--require-hashes --no-deps` + `pip check`). Python **3.14** (deadsnakes `/usr/bin/python3.14` on the box; system `python3` stays 3.12): `deploy.sh` rebuilds `quizonline-server/.venv` **in place** when it is not on 3.14 (old one kept as `.venv.prev`, restored on failure). Never hand-edit the lock.
- **Full operator runbook** (day-to-day deploy, manual deploy, 3-level rollback, AWS resources inventory, bootstrap a fresh EC2): **`deploy/README.md`**
- **Per-credential rotation procedures + EBS encryption check**: **`deploy/SECRETS-ROTATION.md`**

## CI notes
- Frontend coverage gate (`angular.json` `test.configurations.coverage.coverageThresholds`): `branches` rebaselined 37 → 32 on the Angular 22 / TypeScript 6 upgrade (2026-11-23). Same tests, statements/lines unchanged (37.8 → 37.5 %, 39.6 → 39.3 %), but the instrumented branch total changed with the new compiled output (8307 → 7382 branches, 37.6 → 32.7 % covered) — a measurement shift, not lost coverage.

- The `contract` job keeps the OpenAPI generator JAR (version pinned in `quizonline-frontend/openapitools.json`) in the Actions cache, with three download tries on a miss — bumping the generator version means a new cache key.
- Unit specs run with a global `TestBed.resetTestingModule()` after each test (`src/test-setup.ts`); provide `MessageService` explicitly when a component injects `AppToastService`.
- To check whether a red job is flaky, re-run the same commit on a throwaway draft PR, never on `main` (its CI success triggers a deploy).

## OpenAPI sync

Synchronize the API contract between backend and frontend:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-openapi.ps1
```

This regenerates `quizonline-frontend/src/app/api/generated` from the backend schema.
