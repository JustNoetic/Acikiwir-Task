import {
  corsHeaders,
  createAdminClient,
  jsonResponse,
} from "../_shared/supabase.ts";
import { verifyLicenseToken } from "../_shared/crypto.ts";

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

  const rawToken = body.token?.trim();
  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
  if (!rawToken || !deviceIdHash) {
    return jsonResponse(
      { error: "token and device_id_hash are required" },
      400,
    );
  }

  const publicKeyB64 = Deno.env.get("LICENSE_SIGNING_PUBLIC_KEY_B64");
  if (!publicKeyB64) {
    return jsonResponse({ error: "Server signing key not configured" }, 500);
  }

  const verified = await verifyLicenseToken(rawToken, publicKeyB64);
  if (!verified || verified.device_id_hash !== deviceIdHash) {
    return jsonResponse({ error: "Invalid license token" }, 401);
  }

  const supabase = createAdminClient();
  const { error } = await supabase
    .from("license_devices")
    .update({ revoked_at: new Date().toISOString() })
    .eq("license_id", verified.license_id)
    .eq("device_id_hash", deviceIdHash);

  if (error) {
    return jsonResponse({ error: "Failed to revoke device" }, 500);
  }

  return jsonResponse({ revoked: true }, 200);
});
