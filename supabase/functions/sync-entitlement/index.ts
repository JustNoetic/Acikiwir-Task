import {
  corsHeaders,
  createAdminClient,
  getAuthenticatedUser,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  buildLicensePayload,
  buildTrialPayload,
  isValidSha256Hex,
  signLicenseToken,
} from "../_shared/crypto.ts";
import { reconcilePendingOrderForUser } from "../_shared/payments.ts";

interface SyncEntitlementRequest {
  device_id_hash?: string;
  device_label?: string;
  order_id?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: SyncEntitlementRequest;
  try {
    body = (await req.json()) as SyncEntitlementRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  const deviceLabel = (body.device_label ?? "").trim().slice(0, 80);
  if (!isValidSha256Hex(deviceIdHash)) {
    return jsonResponse(
      { error: "device_id_hash must be a valid SHA-256 hex digest" },
      400,
    );
  }

  const privateKeyB64 = Deno.env.get("LICENSE_SIGNING_PRIVATE_KEY_B64");
  if (!privateKeyB64) {
    return jsonResponse({ error: "Server signing key not configured" }, 500);
  }

  const supabase = createAdminClient();
  const user = await getAuthenticatedUser(req, supabase);
  if (!user) {
    return jsonResponse({ error: "Sesi login tidak valid atau kedaluwarsa" }, 401);
  }

  const now = new Date();

  const pendingOrderId = typeof body.order_id === "string"
    ? body.order_id.trim()
    : "";
  if (pendingOrderId.length > 0 && pendingOrderId.length <= 64) {
    await reconcilePendingOrderForUser(supabase, user.id, pendingOrderId);
  }

  // Ensure subscription row exists.
  const { data: subRow, error: subErr } = await supabase
    .from("user_subscriptions")
    .select("user_id, status, plan, paid_until, max_devices")
    .eq("user_id", user.id)
    .maybeSingle();

  if (subErr) {
    return jsonResponse({ error: "Gagal memeriksa status langganan" }, 500);
  }

  const sub = subRow ?? {
    user_id: user.id,
    status: "unpaid",
    plan: "none",
    paid_until: null,
    max_devices: 2,
  };

  if (!subRow) {
    await supabase
      .from("user_subscriptions")
      .upsert({ user_id: user.id, status: "unpaid", plan: "none" }, {
        onConflict: "user_id",
      });
  }

  if (sub.status === "revoked") {
    return jsonResponse({
      status: "revoked",
      email: user.email ?? null,
      server_now: now.toISOString(),
      message: "Akses akun ini telah dicabut. Hubungi admin untuk bantuan.",
    }, 200);
  }

  const isPaidActive = sub.status === "active" &&
    sub.paid_until !== null &&
    new Date(sub.paid_until) > now;

  if (isPaidActive) {
    const { data: devices, error: devErr } = await supabase
      .from("user_devices")
      .select("id, device_id_hash, revoked_at")
      .eq("user_id", user.id);

    if (devErr) {
      return jsonResponse({ error: "Gagal memeriksa perangkat akun" }, 500);
    }

    const existing = (devices ?? []).find(
      (d) => d.device_id_hash === deviceIdHash,
    );
    const activeDevices = (devices ?? []).filter((d) => d.revoked_at === null);

    if (existing && existing.revoked_at === null) {
      await supabase
        .from("user_devices")
        .update({
          last_validated_at: now.toISOString(),
          ...(deviceLabel ? { device_label: deviceLabel } : {}),
        })
        .eq("id", existing.id);
    } else {
      if (activeDevices.length >= sub.max_devices) {
        return jsonResponse({
          status: "device_limit",
          email: user.email ?? null,
          max_devices: sub.max_devices,
          active_devices: activeDevices.length,
          server_now: now.toISOString(),
          error:
            `Batas maksimal ${sub.max_devices} perangkat untuk akun ini sudah tercapai. Keluar dari perangkat lain terlebih dahulu.`,
        }, 409);
      }

      const { error: upsertErr } = await supabase
        .from("user_devices")
        .upsert(
          {
            user_id: user.id,
            device_id_hash: deviceIdHash,
            device_label: deviceLabel,
            activated_at: now.toISOString(),
            last_validated_at: now.toISOString(),
            revoked_at: null,
          },
          { onConflict: "user_id,device_id_hash" },
        );

      if (upsertErr) {
        return jsonResponse({ error: "Gagal mendaftarkan perangkat" }, 500);
      }
    }

    const payload = buildLicensePayload(
      user.id,
      deviceIdHash,
      sub.paid_until!,
      now,
      {
        userId: user.id,
        email: user.email ?? null,
        plan: sub.plan,
      },
    );
    const token = await signLicenseToken(payload, privateKeyB64);

    return jsonResponse({
      status: "active",
      token,
      payload,
      email: user.email ?? null,
      plan: sub.plan,
      paid_until: sub.paid_until,
      max_devices: sub.max_devices,
      server_now: now.toISOString(),
    }, 200);
  }

  // Account is unpaid (or paid_until passed): preserve any remaining active
  // device trial so signing up mid-trial never punishes the user.
  const { data: trial } = await supabase
    .from("device_trials")
    .select("expires_at")
    .eq("device_id_hash", deviceIdHash)
    .maybeSingle();

  if (trial && new Date(trial.expires_at) > now) {
    await supabase
      .from("device_trials")
      .update({ linked_user_id: user.id })
      .eq("device_id_hash", deviceIdHash);

    const payload = buildTrialPayload(deviceIdHash, trial.expires_at, now, {
      userId: user.id,
      email: user.email ?? null,
    });
    const token = await signLicenseToken(payload, privateKeyB64);

    return jsonResponse({
      status: "trial",
      token,
      payload,
      email: user.email ?? null,
      paid_until: sub.paid_until,
      server_now: now.toISOString(),
    }, 200);
  }

  const wasPreviouslyPaid = sub.paid_until !== null &&
    new Date(sub.paid_until) <= now;

  return jsonResponse({
    status: wasPreviouslyPaid ? "expired" : "unpaid",
    email: user.email ?? null,
    plan: sub.plan,
    paid_until: sub.paid_until,
    server_now: now.toISOString(),
    message: wasPreviouslyPaid
      ? "Masa aktif akunmu sudah berakhir. Perpanjang paket via QRIS atau serial key untuk melanjutkan."
      : "Akun belum memiliki paket aktif. Pilih paket QRIS atau tebus serial key untuk membuka akses penuh.",
  }, 200);
});
