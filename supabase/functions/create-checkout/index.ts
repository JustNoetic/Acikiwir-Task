import {
  corsHeaders,
  createAdminClient,
  getAuthenticatedUser,
  jsonResponse,
} from "../_shared/supabase.ts";
import {
  getMidtransConfig,
  midtransAuthHeader,
  parsePlanId,
} from "../_shared/payments.ts";

interface CreateCheckoutRequest {
  plan?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  let body: CreateCheckoutRequest;
  try {
    body = (await req.json()) as CreateCheckoutRequest;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const plan = parsePlanId(body.plan);
  if (!plan) {
    return jsonResponse(
      { error: "Paket tidak valid. Pilih 'monthly' atau 'semester'." },
      400,
    );
  }

  const midtrans = getMidtransConfig();
  if (!midtrans) {
    return jsonResponse(
      { error: "Pembayaran QRIS belum dikonfigurasi di server." },
      503,
    );
  }

  const supabase = createAdminClient();
  const user = await getAuthenticatedUser(req, supabase);
  if (!user) {
    return jsonResponse({ error: "Masuk ke akun terlebih dahulu." }, 401);
  }

  const { data: currentSub, error: subErr } = await supabase
    .from("user_subscriptions")
    .select("status")
    .eq("user_id", user.id)
    .maybeSingle();

  if (subErr) {
    return jsonResponse({ error: "Gagal memeriksa status akun." }, 500);
  }
  if (currentSub?.status === "revoked") {
    return jsonResponse(
      { error: "Akun ini telah dicabut dan tidak dapat melakukan pembelian." },
      403,
    );
  }

  // Midtrans order_id max length is 50 chars.
  const shortCode = crypto.randomUUID().replaceAll("-", "").slice(0, 12)
    .toUpperCase();
  const prefix = plan.id === "semester" ? "SEM" : "BLN";
  const orderId = `ACIK-${prefix}-${shortCode}`;

  const customerName = (user.email?.split("@")[0] ?? "Pengguna Acikiwir")
    .replace(/[^a-zA-Z0-9 ._-]/g, " ")
    .trim()
    .slice(0, 40) || "Pengguna";

  const snapPayload = {
    transaction_details: {
      order_id: orderId,
      gross_amount: plan.amount,
    },
    item_details: [
      {
        id: plan.id,
        price: plan.amount,
        quantity: 1,
        name: plan.name,
      },
    ],
    enabled_payments: ["other_qris", "gopay"],
    customer_details: {
      first_name: customerName,
      ...(user.email ? { email: user.email } : {}),
    },
    expiry: {
      unit: "minutes",
      duration: 30,
    },
  };

  let snapResp: Response;
  try {
    snapResp = await fetch(`${midtrans.snapBaseUrl}/snap/v1/transactions`, {
      method: "POST",
      headers: {
        Accept: "application/json",
        "Content-Type": "application/json",
        Authorization: midtransAuthHeader(midtrans.serverKey),
      },
      body: JSON.stringify(snapPayload),
    });
  } catch {
    return jsonResponse(
      { error: "Tidak dapat menghubungi gateway pembayaran saat ini." },
      502,
    );
  }

  const snapData = await snapResp.json().catch(() => ({})) as {
    token?: string;
    redirect_url?: string;
    error_messages?: string[];
  };

  if (!snapResp.ok || !snapData.redirect_url) {
    const detail = snapData.error_messages?.join("; ") ??
      `HTTP ${snapResp.status}`;
    return jsonResponse(
      { error: `Gagal membuat transaksi QRIS (${detail}).` },
      502,
    );
  }

  const { error: insertErr } = await supabase.from("payment_orders").insert({
    order_id: orderId,
    user_id: user.id,
    provider: "midtrans",
    environment: midtrans.isProduction ? "production" : "sandbox",
    plan: plan.id,
    duration_days: plan.durationDays,
    amount: plan.amount,
    status: "pending",
    snap_token: snapData.token ?? null,
    checkout_url: snapData.redirect_url,
  });

  if (insertErr) {
    return jsonResponse({ error: "Gagal menyimpan pesanan pembayaran." }, 500);
  }

  return jsonResponse({
    order_id: orderId,
    plan: plan.id,
    plan_name: plan.name,
    amount: plan.amount,
    duration_days: plan.durationDays,
    environment: midtrans.isProduction ? "production" : "sandbox",
    snap_token: snapData.token ?? null,
    checkout_url: snapData.redirect_url,
  }, 200);
});
