# Acikiwir Paywall & Account Backend Setup (Supabase)

## 1. Run Migrations
Run both migrations in the Supabase SQL Editor (or via `supabase db push`):
1. `supabase/migrations/0001_create_licenses.sql`
2. `supabase/migrations/0002_accounts_and_trials.sql`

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
supabase secrets set \
  LICENSE_SIGNING_PRIVATE_KEY_B64="<base64_pkcs8_private_key>" \
  LICENSE_SIGNING_PUBLIC_KEY_B64="<base64_spki_public_key>"

supabase functions deploy start-trial
supabase functions deploy sync-entitlement
supabase functions deploy redeem-key
supabase functions deploy revoke-device
```

## 5. Mint a Redeemable Serial Key (Admin SQL)
In the Supabase SQL Editor (runs as service role):
```sql
-- Syntax: mint_serial_key(code, plan, duration_days, max_devices, buyer_note)
select public.mint_serial_key('ACIK-2026-SEM1-7842', 'semester', 180, 2, 'Budi - QRIS');
```
Give `ACIK-2026-SEM1-7842` to the buyer. They sign in to the app and redeem it once; their account becomes active for 180 days on up to 2 devices.

## 6. Build Direct APK
```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL="https://<your-project>.supabase.co" \
  --dart-define=SUPABASE_ANON_KEY="<your-publishable-or-anon-key>" \
  --dart-define=LICENSE_PUBLIC_KEY_B64="<base64_spki_public_key>"
```
