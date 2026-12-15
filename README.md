# Hunar Near Me

**Version 5.1.24** · Local Skill & Talent

Hunar Near Me is a mobile marketplace for Pakistan that helps customers find,
compare, negotiate with, book and chat with local skilled workers —
electricians, plumbers, carpenters, AC technicians and other trades —
anywhere in the country. One Flutter codebase carries three experiences:
**Customer**, **Worker**, and a role-gated **Admin mode** (SRS v5.1, CR-02),
on Android and on the web.

**Live web app:** https://hunar-near-me-web-app.vercel.app

## Highlights

- **Email OTP verification** — register with a 6-digit one-time code sent to
  your email. The code is the verification; no verification link is sent or
  offered. **Google Sign-In** is also available with any Gmail account, and
  the mobile-number OTP option is kept in the app. Verification methods can
  be linked on one account.
- **Full validation** — wrong, fake or temporary emails and unofficial
  details are rejected with clear errors on every form (registration, worker
  profile, offers, requests and fees). Only a real email address proven by
  the 6-digit OTP is accepted.
- **One map everywhere** — the Search, Location picker and Chat location
  screens all use the same OpenStreetMap map, with place search worldwide
  (Pakistan locations first), offline Pakistan place suggestions, an exact
  tap/drag pin, a landmark note and Confirm location. No API key and no
  watermark.
- **Requests with notification badge** — a customer request goes only to
  approved, Available workers of the relevant trade. The worker sees a
  badge count on Requests, can **Accept** at the customer's price or make a
  counter offer, and the confirmed job appears in My jobs.
- **WhatsApp-style chat** — realtime customer–worker messaging with
  sent/delivered/read ticks, unread badge, photos, voice notes, location
  sharing, replies, reactions, typing indicator, edit and delete.
- **Worker profiles** — photo, services and base fees, portfolio, ratings,
  availability and service radius, editable in the app. Only officially
  registered, admin-approved real workers are shown; there is no demo
  content anywhere.
- **Per-user profile photo** — every person has their own photo, synced
  through Firestore so it follows the account to any device and shows on
  the home header, profile, worker cards/profiles, chat and Admin. Accounts
  without a photo show their own initials avatar, never a shared image.
- **Profile role labels** — a customer sees **Customer** on every screen, a
  worker sees **Worker** on every screen, and **Admin** appears only inside
  the Admin module.
- **Admin dashboard** — KPIs, worker approvals, registration-fee review,
  users, requests/bookings, categories, areas, support and moderation,
  announcements, admin accounts and roles, audit log, analytics, settings,
  and a Branding module to change the in-app logo and app name. The admin
  always sees each worker's fee status (Paid, Pending or Unpaid, with
  amount, method and date), and payment never blocks approval: approving
  before fee verification is an explicit, audit-logged "Approve anyway".
- **Support** — call or WhatsApp **0326 2630381** from Help and support.
- English-only interface with a consistent design system, the same in the
  app and the web version.

## Two builds from one codebase

| Build | Flavor | Who it is for |
|---|---|---|
| Public | `public` | Everyone — customer + worker only, no admin code in the binary |
| Admin | `admin` (`--dart-define=ADMIN_BUILD=true`) | Project owner only — full admin dashboard behind the separate admin login |

The web build includes the Admin login behind the same admin account and
server-side role checks. Never share the Admin APK; real protection is the
admin account plus Firebase custom claims, not hiding the file.

## Architecture

| Part | Technology |
|---|---|
| Mobile app + web app (repo root, `web-app/`) | Flutter + Dart, Riverpod, go_router |
| Authentication | Firebase Authentication (Email/Password, Google Sign-In, Phone) |
| Email OTP | Serverless OTP backend (`otp-backend/`) sending codes by email |
| Database | Cloud Firestore, secured by `firestore.rules` |
| File storage | Firebase Storage, secured by `storage.rules` |
| Server logic | Cloud Functions for Firebase (`functions/`, TypeScript) |
| Push notifications | Firebase Cloud Messaging, sent by the serverless push backend (`push-backend/`) |
| Maps | flutter_map + OpenStreetMap tiles, Nominatim/Photon place search |

Admin power lives in Firebase custom claims (`adminRole`, `adminModules`).
The SuperAdmin holds full control; other admin roles see only granted modules.

## Getting started

### Prerequisites

- Flutter SDK (stable) and Android Studio / Android SDK
- A Firebase project with Authentication (Email/Password and Google providers
  enabled) and Cloud Firestore
- The OTP backend deployed with its email-provider keys in server
  environment variables only

### Run the app

```bash
git clone https://github.com/maharyasirsumra1/Hunar-Near-Me.git
cd Hunar-Near-Me
flutter pub get
flutter run --flavor public
```

Place your own `google-services.json` in `android/app/` and register your
signing certificate SHA-1/SHA-256 fingerprints in the Firebase console.

### Build release APKs

```bash
flutter build apk --release --flavor public --dart-define=OTP_BACKEND_URL=https://hunar-otp-backend.vercel.app
flutter build apk --release --flavor admin --dart-define=ADMIN_BUILD=true --dart-define=OTP_BACKEND_URL=https://hunar-otp-backend.vercel.app
```

## Repository layout

- `lib/` — Flutter app (features: auth, home/map, request, journey, chat,
  worker, profile, admin)
- `web-app/` — built web version deployed on Vercel
- `otp-backend/` — serverless email OTP backend
- `push-backend/` — serverless FCM push notification sender (see its README for deploy steps)
- `functions/` — Cloud Functions (TypeScript)
- `firestore.rules`, `storage.rules`, `firebase.json` — backend configuration
- `assets/` — app logo, category and hero artwork
- `test/` — widget and unit tests (`flutter test`)
- `docs/` — setup, security and testing notes
- `backend/`, `admin/`, `flutter_app/` — earlier prototypes, kept for
  reference (legacy; not part of the current app)

## Project

Built by Muhammad Yasir and Shoaib Pervaiz, BS Software Engineering,
Riphah International University, Islamabad, from SRS v5.1 (Final, CR-02).
