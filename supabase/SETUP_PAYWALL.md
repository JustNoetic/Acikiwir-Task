# Acikiwir Paywall & Account Backend Setup (Supabase)

## 1. Run Migrations
Run all migrations in the Supabase SQL Editor (or via `npx supabase db push --remote`):
1. `supabase/migrations/0001_create_licenses.sql`
2. `supabase/migrations/0002_accounts_and_trials.sql`
3. `supabase/migrations/0003_payment_orders.sql`

## 2. Configure Supabase Auth
In **Supabase Dashboard → Authentication → Providers → Email**:
- Enable **Email** provider.
- For instant sign-up without email verification friction on Direct APK, you can disable **Confirm email** (or leave it enabled if you configure SMTP — the app handles both flows).

## 3. Generate Ed25519 Signing Keypair
Generate a PKCS#8 private key and SPKI public key (requires Node 20+ or OpenSSL):

```bash
openssl genpkey -algorithm ED25519 -out ed25519_private.pem
openssl pkey -in ed25519_private.pem -pubout -out ed25519_public.pem

# Base64 DER strings (single line, no PEM headers)
openssl pkey -in ed25519_private.pem -outform DER | base64 -w 0   # -> LICENSE_SIGNING_PRIVATE_KEY_B64
openssl pkey -in ed25519_public.pem -pubin -outform DER | base64 -w 0  # -> LICENSE_SIGNING_PUBLIC_KEY_B64 & LICENSE_PUBLIC_KEY_B64
```

Keep `ed25519_private.pem` secret (never commit it).

## 4. Set Edge Function Secrets & Deploy
```bash
npx supabase secrets set --remote \
  LICENSE_SIGNING_PRIVATE_KEY_B64="<base64_pkcs8_private_key>" \
  LICENSE_SIGNING_PUBLIC_KEY_B64="<base64_spki_public_key>" \
  MIDTRANS_SERVER_KEY="<SB-Mid-server-...>" \
  MIDTRANS_IS_PRODUCTION="false"

npx supabase functions deploy start-trial --remote --no-verify-jwt --use-api
npx supabase functions deploy sync-entitlement --remote --no-verify-jwt --use-api
npx supabase functions deploy redeem-key --remote --no-verify-jwt --use-api
npx supabase functions deploy revoke-device --remote --no-verify-jwt --use-api
npx supabase functions deploy create-checkout --remote --no-verify-jwt --use-api
npx supabase functions deploy midtrans-webhook --remote --no-verify-jwt --use-api
```

## 5. Configure Midtrans QRIS Webhook (Sandbox / Production)
1. Register or sign in at `https://dashboard.sandbox.midtrans.com` (individual / non-PT accounts work for free in Sandbox).
2. In **Settings → Access Keys**, copy your **Server Key** (`SB-Mid-server-...`) and set it as `MIDTRANS_SERVER_KEY` on Supabase (`MIDTRANS_IS_PRODUCTION="false"`).
3. In **Settings → Payment → Notification URL**, set **Payment Notification URL** to:
   ```
   https://<your-project>.supabase.co/functions/v1/midtrans-webhook
   ```
4. To test QRIS without real money:
   - Open the app, sign in, choose **1 Bulan (Rp 5.000)** or **1 Semester (Rp 20.000)**, and tap **Bayar (QRIS)**.
   - Copy the QR image URL from the Snap sandbox page, paste it into `https://simulator.sandbox.midtrans.com/qris/index`, and click **Pay**.
   - Midtrans fires the SHA-512 signed webhook to `midtrans-webhook`, and returning to the app automatically unlocks the subscription.
5. When moving to Production later, switch Midtrans to Live, set `MIDTRANS_SERVER_KEY` to your live `Mid-server-...` key, and set `MIDTRANS_IS_PRODUCTION="true"`.

## 6. Mint a Redeemable Serial Key (Admin SQL, Optional)
In the Supabase SQL Editor (runs as service role):
```sql
-- Syntax: mint_serial_key(code, plan, duration_days, max_devices, buyer_note)
select public.mint_serial_key('ACIK-2026-SEM1-7842', 'semester', 180, 2, 'Budi - QRIS');
```
Give `ACIK-2026-SEM1-7842` to the buyer. They sign in to the app and redeem it once; their account becomes active for 180 days on up to 2 devices.

## 7. Build Direct APK
```bash
flutter build apk --release --dart-define-from-file=../app.env
```
