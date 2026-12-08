import {
  corsHeaders,
  createAdminClient,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  buildTrialPayload,
  isValidSha256Hex,
  signLicenseToken,
} from "../_shared/crypto.ts";

interface StartTrialRequest {
  device_id_hash?: string;
}

const TRIAL_DURATION_MS = 7 * 24 * 60 * 60 * 1000;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: StartTrialRequest;
  try {
    body = (await req.json()) as StartTrialRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const deviceIdHash = body.device_id_hash?.trim().toLowerCase();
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
  const now = new Date();

  const { data: existing, error: lookupErr } = await supabase
    .from("device_trials")
    .select("device_id_hash, started_at, expires_at")
    .eq("device_id_hash", deviceIdHash)
    .maybeSingle();

  if (lookupErr) {
    return jsonResponse({ error: "Failed to check device trial" }, 500);
  }

  let expiresAtIso: string;

  if (existing) {
    expiresAtIso = existing.expires_at;
    if (new Date(expiresAtIso) <= now) {
      return jsonResponse({
        status: "trial_expired",
        expires_at: expiresAtIso,
        server_now: now.toISOString(),
        message: "Masa uji coba 7 hari pada perangkat ini sudah berakhir.",
      }, 200);
    }
  } else {
    expiresAtIso = new Date(now.getTime() + TRIAL_DURATION_MS).toISOString();
    const { data: inserted, error: insertErr } = await supabase
      .from("device_trials")
      .upsert(
        {
          device_id_hash: deviceIdHash,
          started_at: now.toISOString(),
          expires_at: expiresAtIso,
        },
        { onConflict: "device_id_hash", ignoreDuplicates: true },
      )
      .select("expires_at")
      .maybeSingle();

    if (insertErr) {
      return jsonResponse({ error: "Failed to register device trial" }, 500);
    }

    if (inserted?.expires_at) {
      expiresAtIso = inserted.expires_at;
    } else {
      // Concurrent insert raced with us; re-read canonical row.
      const { data: raced } = await supabase
        .from("device_trials")
        .select("expires_at")
        .eq("device_id_hash", deviceIdHash)
        .maybeSingle();
      if (raced?.expires_at) {
        expiresAtIso = raced.expires_at;
      }
    }

    if (new Date(expiresAtIso) <= now) {
      return jsonResponse({
        status: "trial_expired",
        expires_at: expiresAtIso,
        server_now: now.toISOString(),
        message: "Masa uji coba 7 hari pada perangkat ini sudah berakhir.",
      }, 200);
    }
  }

  const payload = buildTrialPayload(deviceIdHash, expiresAtIso, now);
  const token = await signLicenseToken(payload, privateKeyB64);

  return jsonResponse({
    status: "trial",
    token,
    payload,
    server_now: now.toISOString(),
  }, 200);
});
