import {
  corsHeaders,
  createAdminClient,
  getAuthenticatedUser,
  jsonResponse,
} from "../_shared/supabase.ts";
import { isValidSha256Hex, verifyLicenseToken } from "../_shared/crypto.ts";

interface RevokeRequest {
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

  let body: RevokeRequest;
  try {
    body = (await req.json()) as RevokeRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  if (!isValidSha256Hex(deviceIdHash)) {
    return jsonResponse({ error: "Valid device_id_hash is required" }, 400);
  }

  const supabase = createAdminClient();
  const nowIso = new Date().toISOString();

  // Preferred path: authenticated user revoking their current device slot.
  const user = await getAuthenticatedUser(req, supabase);
  if (user) {
    const { error } = await supabase
      .from("user_devices")
      .update({ revoked_at: nowIso })
      .eq("user_id", user.id)
      .eq("device_id_hash", deviceIdHash);

    if (error) {
      return jsonResponse({ error: "Failed to revoke device" }, 500);
    }
    return jsonResponse({ revoked: true }, 200);
  }

  // Legacy token-based revocation fallback.
  const rawToken = body.token?.trim();
  const publicKeyB64 = Deno.env.get("LICENSE_SIGNING_PUBLIC_KEY_B64");
  if (!rawToken || !publicKeyB64) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  const verified = await verifyLicenseToken(rawToken, publicKeyB64);
  if (!verified || verified.device_id_hash !== deviceIdHash) {
    return jsonResponse({ error: "Invalid license token" }, 401);
  }

  if (verified.user_id) {
    const { error } = await supabase
      .from("user_devices")
      .update({ revoked_at: nowIso })
      .eq("user_id", verified.user_id)
      .eq("device_id_hash", deviceIdHash);
    if (error) {
      return jsonResponse({ error: "Failed to revoke device" }, 500);
    }
    return jsonResponse({ revoked: true }, 200);
  }

  const { error } = await supabase
    .from("license_devices")
    .update({ revoked_at: nowIso })
    .eq("license_id", verified.license_id)
    .eq("device_id_hash", deviceIdHash);

  if (error) {
    return jsonResponse({ error: "Failed to revoke device" }, 500);
  }

  return jsonResponse({ revoked: true }, 200);
});
