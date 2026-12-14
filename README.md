# Hunar Near Me

**Version 5.1.12** · Local Skill & Talent

Hunar Near Me is a mobile marketplace for Pakistan that helps customers find,
compare, negotiate with, book and chat with local skilled workers —
electricians, plumbers, carpenters, AC technicians and other trades —
anywhere in the country. One Flutter app carries three experiences:
**Customer**, **Worker**, and a role-gated **Admin mode** (SRS v5.1, CR-02;
there is no separate web admin panel).

## Highlights

- **Dual verification** — register and sign in with email (one-time code
  or verification link) or mobile number (SMS one-time code sent to
  whatever number the user enters, via Firebase Phone Auth). Both methods
  can be linked on one account.
- **Map-first discovery** — Google-Maps-style full-screen map with place
  suggestions while typing, category chips, worker pins and a nearby list.
  No Google API key required (CARTO/OpenStreetMap tiles, Nominatim search).
- **Requests, offers and bookings** — post a job, receive offers, negotiate,
  accept, track and review. Approved/accepted items leave the pending queues
  immediately.
- **Customer–worker chat** — realtime text, photos, video, documents, voice
  notes, location sharing, replies, reactions, typing and read ticks.
- **Worker profiles** — photo, services and base fees, portfolio, ratings,
  availability and service radius, editable in the app.
- **Synced profile photo** — set once in Edit profile and it follows the
  account to any device (customer, worker and Admin), showing on the home
  header, profile, worker cards/profiles and chat. The photo is compressed
  on the phone and stored in Firestore, so no paid storage plan is needed.
- **Admin dashboard** — KPIs, worker approvals, registration-fee review,
  users, requests/bookings, categories, areas, support and moderation,
  announcements, admin accounts and roles, audit log, analytics, settings,
  and a Branding module to change the in-app logo and app name. The admin
  always sees each worker's fee status (Paid, Pending or Unpaid, with
  amount, method and date), and payment never blocks approval: approving
  before fee verification is an explicit, audit-logged "Approve anyway".
- **Profile roles** — every profile shows its own role (Customer, Worker
  or Admin).
- **Support** — call or WhatsApp **0326 2630381** from Help and support.
- English-only interface with a consistent design system.

## Two builds from one codebase

| Build | Flavor | Who it is for |
|---|---|---|
| Public | `public` | Everyone — customer + worker only, no admin code in the binary |
| Admin | `admin` (`--dart-define=ADMIN_BUILD=true`) | Project owner only — full admin dashboard, separate admin password + TOTP |

Never share the Admin APK. Real protection is Firebase custom claims plus the
separate admin password and server-verified TOTP, not hiding the file.

## Architecture

| Part | Technology |
|---|---|
| Mobile app (repo root) | Flutter + Dart, Riverpod, go_router |
| Authentication | Firebase Authentication (Email/Password + Phone Auth) |
| Database | Cloud Firestore, secured by `firestore.rules` |
| File storage | Firebase Storage, secured by `storage.rules` |
| Server logic | Cloud Functions for Firebase (`functions/`, TypeScript) |
| Push notifications | Firebase Cloud Messaging |
| Maps | flutter_map + CARTO Voyager / Esri satellite, Nominatim suggestions |

Admin power lives in Firebase custom claims (`adminRole`, `adminModules`).
The SuperAdmin holds full control; other admin roles see only granted modules.

## Getting started

### Prerequisites

- Flutter SDK (stable) and Android Studio / Android SDK
- A Firebase project with Authentication (Email/Password and Phone providers
  enabled), Cloud Firestore, Storage and Cloud Functions
- Phone Auth SMS requires the Blaze (pay-as-you-go) plan

### Run the app

```bash
git clone https://github.com/maharyasirsumra1/Hunar-Near-Me.git
cd Hunar-Near-Me
flutter pub get
flutter run --flavor public
```

Place your own `google-services.json` in `android/app/` and register your
signing certificate SHA-1/SHA-256 fingerprints in the Firebase console.

### Deploy the backend

```bash
firebase deploy --only firestore:rules,storage,functions
```

Until the backend is deployed the app shows clearly labelled Demo content so
every screen can be explored; real data replaces it automatically and the two
are never mixed.

### Build release APKs

```bash
flutter build apk --release --flavor public
flutter build apk --release --flavor admin --dart-define=ADMIN_BUILD=true
```

## Repository layout

- `lib/` — Flutter app (features: auth, home/map, request, journey, chat,
  worker, profile, admin)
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
