import {
  corsHeaders,
  createAdminClient,
  getAuthenticatedUser,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  buildLicensePayload,
  isValidSha256Hex,
  sha256Hex,
  signLicenseToken,
} from "../_shared/crypto.ts";

interface RedeemKeyRequest {
  serial_key?: string;
  device_id_hash?: string;
  device_label?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: RedeemKeyRequest;
  try {
    body = (await req.json()) as RedeemKeyRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const serialKey = body.serial_key?.trim().toUpperCase();
  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  const deviceLabel = (body.device_label ?? "").trim().slice(0, 80);

  if (!serialKey || serialKey.length < 8) {
    return jsonResponse({ error: "Format serial key tidak valid" }, 400);
  }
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
    return jsonResponse({ error: "Masuk ke akun terlebih dahulu" }, 401);
  }

  const now = new Date();
  const codeHash = await sha256Hex(serialKey);

  // Check current subscription (block revoked accounts before claiming key).
  const { data: currentSub, error: subErr } = await supabase
    .from("user_subscriptions")
    .select("status, plan, paid_until, max_devices")
    .eq("user_id", user.id)
    .maybeSingle();

  if (subErr) {
    return jsonResponse({ error: "Gagal memeriksa status akun" }, 500);
  }
  if (currentSub?.status === "revoked") {
    return jsonResponse(
      { error: "Akun ini telah dicabut dan tidak dapat menebus key" },
      403,
    );
  }

  // Atomically claim the serial key only if it is still unused.
  const { data: claimedKey, error: claimErr } = await supabase
    .from("serial_keys")
    .update({
      status: "redeemed",
      redeemed_by: user.id,
      redeemed_at: now.toISOString(),
    })
    .eq("code_hash", codeHash)
    .eq("status", "unused")
    .select("id, plan, duration_days, max_devices")
    .maybeSingle();

  if (claimErr) {
    return jsonResponse({ error: "Gagal memproses serial key" }, 500);
  }

  if (!claimedKey) {
    // Distinguish unknown vs already used/revoked for clearer user feedback.
    const { data: existingKey } = await supabase
      .from("serial_keys")
      .select("status")
      .eq("code_hash", codeHash)
      .maybeSingle();

    if (!existingKey) {
      return jsonResponse({ error: "Serial key tidak ditemukan" }, 404);
    }
    if (existingKey.status === "redeemed") {
      return jsonResponse(
        { error: "Serial key ini sudah pernah digunakan" },
        409,
      );
    }
    return jsonResponse(
      { error: "Serial key ini tidak aktif atau telah dicabut" },
      403,
    );
  }

  const existingPaidUntil = currentSub?.paid_until
    ? new Date(currentSub.paid_until)
    : null;
  const baseDate = existingPaidUntil && existingPaidUntil > now
    ? existingPaidUntil
    : now;
  const newPaidUntil = new Date(
    baseDate.getTime() + claimedKey.duration_days * 24 * 60 * 60 * 1000,
  );
  const newMaxDevices = Math.max(
    currentSub?.max_devices ?? 2,
    claimedKey.max_devices,
  );

  const { error: upsertSubErr } = await supabase
    .from("user_subscriptions")
    .upsert(
      {
        user_id: user.id,
        status: "active",
        plan: claimedKey.plan,
        paid_until: newPaidUntil.toISOString(),
        max_devices: newMaxDevices,
        updated_at: now.toISOString(),
      },
      { onConflict: "user_id" },
    );

  if (upsertSubErr) {
    // Roll back key claim best-effort if subscription update failed.
    await supabase
      .from("serial_keys")
      .update({ status: "unused", redeemed_by: null, redeemed_at: null })
      .eq("id", claimedKey.id);
    return jsonResponse({ error: "Gagal mengaktifkan langganan akun" }, 500);
  }

  // Register/refresh current device on this account.
  const { data: devices } = await supabase
    .from("user_devices")
    .select("id, device_id_hash, revoked_at")
    .eq("user_id", user.id);

  const existingDevice = (devices ?? []).find(
    (d) => d.device_id_hash === deviceIdHash,
  );
  const activeDevices = (devices ?? []).filter((d) => d.revoked_at === null);

  if (
    (existingDevice && existingDevice.revoked_at === null) ||
    activeDevices.length < newMaxDevices
  ) {
    await supabase.from("user_devices").upsert(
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
  } else {
    return jsonResponse({
      status: "device_limit",
      paid_until: newPaidUntil.toISOString(),
      error:
        `Serial key berhasil ditambahkan ke akun, namun batas maksimal ${newMaxDevices} perangkat aktif sudah tercapai.`,
    }, 409);
  }

  const payload = buildLicensePayload(
    user.id,
    deviceIdHash,
    newPaidUntil.toISOString(),
    now,
    {
      userId: user.id,
      email: user.email ?? null,
      plan: claimedKey.plan,
    },
  );
  const token = await signLicenseToken(payload, privateKeyB64);

  return jsonResponse({
    status: "active",
    token,
    payload,
    email: user.email ?? null,
    plan: claimedKey.plan,
    paid_until: newPaidUntil.toISOString(),
    max_devices: newMaxDevices,
    server_now: now.toISOString(),
  }, 200);
});
