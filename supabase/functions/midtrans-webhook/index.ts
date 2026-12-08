import {
  corsHeaders,
  createAdminClient,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  applyMidtransUpdate,
  getMidtransConfig,
  MidtransTransactionData,
  verifyMidtransSignature,
} from "../_shared/payments.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const midtrans = getMidtransConfig();
  if (!midtrans) {
    return jsonResponse({ error: "Midtrans server key not configured" }, 500);
  }

  let body: MidtransTransactionData;
  try {
    body = (await req.json()) as MidtransTransactionData;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const orderId = typeof body.order_id === "string" ? body.order_id.trim() : "";
  const statusCode = body.status_code !== undefined
    ? String(body.status_code)
    : "";
  const grossAmount = body.gross_amount !== undefined
    ? String(body.gross_amount)
    : "";
  const signatureKey = typeof body.signature_key === "string"
    ? body.signature_key.trim()
    : "";

  if (!orderId || !statusCode || !grossAmount || !signatureKey) {
    return jsonResponse({ error: "Missing required notification fields" }, 400);
  }

  const validSignature = await verifyMidtransSignature({
    orderId,
    statusCode,
    grossAmount,
    signatureKey,
    serverKey: midtrans.signatureKey,
  });

  if (!validSignature) {
    return jsonResponse({ error: "Invalid signature" }, 403);
  }

  // Midtrans Dashboard's "Test" webhook button sends `payment_notif_test_*`.
  if (orderId.startsWith("payment_notif_test_")) {
    return jsonResponse({ ok: true, test: true }, 200);
  }

  const supabase = createAdminClient();
  try {
    const result = await applyMidtransUpdate(supabase, orderId, body);
    if (result.outcome === "mismatch") {
      return jsonResponse({ error: "Order amount mismatch" }, 400);
    }
    return jsonResponse({ ok: true, outcome: result.outcome }, 200);
  } catch (err) {
    const message = err instanceof Error ? err.message : "Internal error";
    return jsonResponse({ error: message }, 500);
  }
});
