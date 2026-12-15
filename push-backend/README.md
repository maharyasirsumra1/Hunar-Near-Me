# Hunar Near Me — Push Notification Backend

A small Node.js service (Vercel serverless) that sends **FCM push
notifications** so a booking request, offer, accept or chat message
reaches the other phone even when the Hunar app is fully closed.

The Firebase service-account key lives **only** in the
`FIREBASE_SERVICE_ACCOUNT_JSON` environment variable on Vercel.
**Never put it in this repo, in the app, or in chat** — anyone holding
it has full admin access to the Firebase project.

## How it works

1. The app stores each device's FCM token on `users/{uid}`
   (`fcmTokens` array + `fcmToken`).
2. When a customer posts a request, a worker sends an offer, a booking
   is accepted, or a chat message is sent, the app writes the in-app
   notification document **and** calls `POST /send-push` here with the
   caller's Firebase ID token.
3. This service verifies the ID token, reads the recipients' tokens
   from Firestore server-side, and sends the push through Firebase
   Cloud Messaging. Dead tokens are removed from Firestore.

## Endpoints

### `GET /health`

```json
{ "ok": true, "service": "hunar-push-backend", "configured": true }
```

`configured: false` means `FIREBASE_SERVICE_ACCOUNT_JSON` is missing
or is not a valid service-account JSON.

### `POST /send-push`

Headers: `Authorization: Bearer <Firebase ID token>`

```json
{
  "userIds": ["<worker uid>"],
  "type": "new_request",
  "title": "New booking request",
  "body": "Fix my tap • Rs 1,500",
  "requestId": "<request id>"
}
```

`type` must be one of: `new_request`, `new_offer`, `offer_accepted`,
`offer_rejected`, `offer_countered`, `booking_update`, `new_message`, `announcement`,
`worker_approved`, `worker_rejected`, `fee_update`, `support_reply`,
`review`, `general`. Optional `requestId` / `bookingId` / `chatId` /
`announcementId` ride along in the push data so tapping the
notification opens the related screen.

Response: `{ "ok": true, "sent": 1, "failed": 0, "recipients": 1 }`

## Deploy on Vercel (one time)

1. **Get the service-account key** (keep it secret):
   Firebase Console → project **Hunar Near Me** → ⚙️ **Project
   settings** → **Service accounts** tab → **Generate new private
   key** → a JSON file downloads. Do not share this file or paste its
   contents in chat.
2. **Create the Vercel project:** Vercel → **Add New → Project** →
   import the **Hunar-Near-Me** repo → Project Name
   `hunar-push-backend` → **Root Directory** `push-backend` →
   Framework Preset **Other**.
3. **Environment variable:** add `FIREBASE_SERVICE_ACCOUNT_JSON` and
   paste the **entire contents** of the downloaded JSON file as the
   value.
4. **Deploy**, then open `https://hunar-push-backend.vercel.app/health`
   — it must say `"configured": true`.
5. Delete the downloaded key file from your computer after deploying
   (the only copy should live in Vercel's environment variables).

The app already points at `https://hunar-push-backend.vercel.app` by
default (override with `--dart-define=PUSH_BACKEND_URL=https://<host>`).
Until this backend is deployed, in-app banners, badges and the
notification centre keep working exactly as before; only closed-app
pushes wait for this service.

## Tests

```bash
npm test
```
