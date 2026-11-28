# Auto-record UPI payments (iOS) — design

Branch: `feature_transaction_record` · Status: built, awaiting on-device test

## Goal

When the user pays with **Google Pay** or **Amazon Pay** on **iPhone**, the
payment lands in Expenses without typing it in. Saved straight to Expenses (no
review queue). Bank SMS is not used — it doesn't always arrive.

## The iOS constraint

iOS gives an app **no way** to see another app's payments: no reading GPay /
Amazon Pay notifications, no reading SMS, no payment callback (Wallet's
"Transaction" automation covers Apple Pay cards only, not UPI). So the app can't
*watch* GPay. It has to *start* the payment and hand it to GPay / Amazon Pay.

## Flow: pay through this app

1. **Pay** button (Expenses screen) → scan the shop's UPI QR with the camera.
   The QR is a `upi://pay?pa=<vpa>&pn=<name>&am=<amount>` link.
2. Amount pre-filled from the QR, or typed if the QR has none (most shop QRs).
3. Pick **Google Pay** or **Amazon Pay** → the app opens it with the same UPI
   link; the user enters the UPI PIN there as usual.
4. When the user switches back, the app saves the Expense straight away:
   `{amount, payee: <pn or vpa>, account: <default UPI account>, note: 'UPI · <app> · <vpa>', date: today}`,
   through `HistoryRepository`, and shows a snackbar **"Recorded ₹250 to Shop — Undo"**.

iOS doesn't tell the app whether the payment succeeded, so a cancelled / failed
payment is still recorded — the Undo snackbar (and History undo) is the fix.
This is the trade-off of "save straight to Expenses".

## Fallback: paying from GPay / Amazon Pay directly

Payments started inside GPay or Amazon Pay can't be seen. For those, an
**iOS Shortcut** (built once in the Shortcuts app, Personal Automation
"When Google Pay is closed") asks "Amount? Paid to?" and opens
`accountsapp://expense?amount=..&payee=..`; the app saves it. Two quick fields
instead of the full form. Optional — the in-app Pay flow is the main path.

## Pieces

1. **QR scan** — add `mobile_scanner` (camera); parse the `upi://pay` query with
   `Uri.parse` (no custom parser). `NSCameraUsageDescription` in `Info.plist`.
2. **Hand-off** — `url_launcher` (new dependency) opens the payment app.
   Schemes to verify on a real iPhone before building:
   GPay `gpay://upi/pay?<same query>`, Amazon Pay (scheme TBD — may only accept
   plain `upi://pay`). Listed under `LSApplicationQueriesSchemes`.
3. **Record on return** — `AppLifecycleListener.onResume` while a payment is
   pending → insert Expense → snackbar with Undo → bump `dataRevisionProvider`.
   The pending payment is kept in `LocalStore` so it still records if iOS
   killed the app while GPay was open.
4. **Default UPI account** — Profile setting: which bank account GPay/Amazon Pay
   debit, so balances move. The user pays online only from **Indian Bank**, so
   every UPI expense defaults to that account (picked once from Accounts).
   Unset → account left empty.
5. **Shortcut link** (fallback) — URL scheme `accountsapp://expense` registered
   in `Info.plist` (`CFBundleURLTypes`), handled at start-up; validates amount
   is a positive number before saving.

## Not in this change

Android. Incoming UPI (money received). Categories. Detecting payments made
inside GPay/Amazon Pay without the Shortcut (not possible on iOS).

## Decisions (user, 2026-11-28)

- Cancelled payments are recorded; the user taps Undo. Accepted.
- Shortcut fallback: yes.
- All online payments come from Indian Bank (set once in Profile → UPI payments).

## Still to verify on a real iPhone

- GPay opens from `gpay://upi/pay?…` with payee and amount filled.
- What `upi://pay?…` opens for "Amazon Pay" (iOS picks the app).
- The Shortcut link records once, both when the app is closed and when it is open.

## Web (Safari on iPhone) — how the user actually runs it

The user runs the Netlify web build in Safari on iPhone, not an installed app.
- Hand-off to GPay navigates the same tab (`webOnlyWindowName: '_self'`);
  a new window after an `await` is dropped by Safari's pop-up blocker.
- "Back from the payment app" = the page becoming visible again (Flutter web
  maps `visibilitychange` to hidden / resumed).
- A hand-off older than 30 minutes is dropped, not recorded (GPay never opened).
- Shortcut link is `https://<site>/#/expense?amount=..&payee=..`; the app clears
  it from the address bar so a reload doesn't record twice. The Shortcut opens
  Safari, which keeps separate storage from a Home Screen web app — fine with
  cloud (Supabase) login, wrong copy in on-device mode.
