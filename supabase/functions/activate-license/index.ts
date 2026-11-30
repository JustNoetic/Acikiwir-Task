import {
  corsHeaders,
  createAdminClient,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  buildLicensePayload,
  sha256Hex,
  signLicenseToken,
} from "../_shared/crypto.ts";

interface ActivateRequest {
  serial_key?: string;
  device_id_hash?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: ActivateRequest;
  try {
    body = (await req.json()) as ActivateRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const serialKey = body.serial_key?.trim().toUpperCase();
  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  if (!serialKey || !deviceIdHash) {
    return jsonResponse(
      { error: "serial_key and device_id_hash are required" },
      400,
    );
  }

  const privateKeyB64 = Deno.env.get("LICENSE_SIGNING_PRIVATE_KEY_B64");
  if (!privateKeyB64) {
    return jsonResponse({ error: "Server signing key not configured" }, 500);
  }

  const supabase = createAdminClient();
  const serialKeyHash = await sha256Hex(serialKey);

  const { data: license, error: licenseError } = await supabase
    .from("licenses")
    .select("id, status, expires_at, max_devices")
    .eq("serial_key_hash", serialKeyHash)
    .maybeSingle();

  if (licenseError) {
    return jsonResponse({ error: "Database lookup failed" }, 500);
  }
  if (!license) {
    return jsonResponse({ error: "Serial key tidak ditemukan" }, 404);
  }

  const now = new Date();
  if (license.status !== "active" || new Date(license.expires_at) <= now) {
    return jsonResponse(
      { error: "Serial key tidak aktif atau sudah kedaluwarsa" },
      403,
    );
  }

  const { data: devices, error: devicesError } = await supabase
    .from("license_devices")
    .select("id, device_id_hash, revoked_at")
    .eq("license_id", license.id);

  if (devicesError) {
    return jsonResponse({ error: "Device lookup failed" }, 500);
  }

  const existing = (devices ?? []).find(
    (d) => d.device_id_hash === deviceIdHash,
  );
  const activeDevices = (devices ?? []).filter((d) => d.revoked_at === null);

  if (existing && existing.revoked_at === null) {
    const { error: updateErr } = await supabase
      .from("license_devices")
      .update({ last_validated_at: now.toISOString() })
      .eq("id", existing.id);
    if (updateErr) {
      return jsonResponse({ error: "Failed to update device check-in" }, 500);
    }
  } else {
    if (activeDevices.length >= license.max_devices) {
      return jsonResponse(
        {
          error: `Batas maksimal ${license.max_devices} perangkat per serial key telah tercapai`,
        },
        409,
      );
    }

    const { error: upsertErr } = await supabase
      .from("license_devices")
      .upsert(
        {
          license_id: license.id,
          device_id_hash: deviceIdHash,
          activated_at: now.toISOString(),
          last_validated_at: now.toISOString(),
          revoked_at: null,
        },
        { onConflict: "license_id,device_id_hash" },
      );

    if (upsertErr) {
      return jsonResponse({ error: "Failed to register device" }, 500);
    }
  }

  const payload = buildLicensePayload(
    license.id,
    deviceIdHash,
    license.expires_at,
    now,
  );
  const token = await signLicenseToken(payload, privateKeyB64);

  return jsonResponse({ token, payload }, 200);
});
