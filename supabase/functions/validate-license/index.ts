import {
  corsHeaders,
  createAdminClient,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  buildLicensePayload,
  signLicenseToken,
  verifyLicenseToken,
} from "../_shared/crypto.ts";

interface ValidateRequest {
  token?: string;
  device_id_hash?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: ValidateRequest;
  try {
    body = (await req.json()) as ValidateRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const rawToken = body.token?.trim();
  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  if (!rawToken || !deviceIdHash) {
    return jsonResponse(
      { error: "token and device_id_hash are required" },
      400,
    );
  }

  const publicKeyB64 = Deno.env.get("LICENSE_SIGNING_PUBLIC_KEY_B64");
  const privateKeyB64 = Deno.env.get("LICENSE_SIGNING_PRIVATE_KEY_B64");
  if (!publicKeyB64 || !privateKeyB64) {
    return jsonResponse({ error: "Server signing keys not configured" }, 500);
  }

  const verified = await verifyLicenseToken(rawToken, publicKeyB64);
  if (!verified || verified.device_id_hash !== deviceIdHash) {
    return jsonResponse({ error: "Invalid license token" }, 401);
  }

  const supabase = createAdminClient();
  const now = new Date();

  const { data: license, error: licenseError } = await supabase
    .from("licenses")
    .select("id, status, expires_at")
    .eq("id", verified.license_id)
    .maybeSingle();

  if (licenseError) {
    return jsonResponse({ error: "Database lookup failed" }, 500);
  }
  if (!license || license.status !== "active" || new Date(license.expires_at) <= now) {
    return jsonResponse(
      { error: "Lisensi dicabut atau sudah kedaluwarsa" },
      403,
    );
  }

  const { data: device, error: deviceError } = await supabase
    .from("license_devices")
    .select("id, revoked_at")
    .eq("license_id", license.id)
    .eq("device_id_hash", deviceIdHash)
    .maybeSingle();

  if (deviceError) {
    return jsonResponse({ error: "Device lookup failed" }, 500);
  }
  if (!device || device.revoked_at !== null) {
    return jsonResponse({ error: "Perangkat ini telah dicabut" }, 403);
  }

  const { error: updateErr } = await supabase
    .from("license_devices")
    .update({ last_validated_at: now.toISOString() })
    .eq("id", device.id);

  if (updateErr) {
    return jsonResponse({ error: "Failed to update validation timestamp" }, 500);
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
