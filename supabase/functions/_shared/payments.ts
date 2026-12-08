import { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";

export type PlanId = "monthly" | "semester";

export interface SubscriptionPlan {
  id: PlanId;
  name: string;
  amount: number;
  durationDays: number;
  maxDevices: number;
}

/** Server-side source of truth for pricing & duration (never trust client prices). */
export const SUBSCRIPTION_PLANS: Record<PlanId, SubscriptionPlan> = {
  monthly: {
    id: "monthly",
    name: "Acikiwir 1 Bulan",
    amount: 5000,
    durationDays: 30,
    maxDevices: 2,
  },
  semester: {
    id: "semester",
    name: "Acikiwir 1 Semester (4 Bulan)",
    amount: 20000,
    durationDays: 120,
    maxDevices: 2,
  },
};

export function parsePlanId(raw: unknown): SubscriptionPlan | null {
  if (typeof raw !== "string") return null;
  const key = raw.trim().toLowerCase() as PlanId;
  return SUBSCRIPTION_PLANS[key] ?? null;
}

export interface MidtransConfig {
  serverKey: string;
  signatureKey: string;
  isProduction: boolean;
  snapBaseUrl: string;
  apiBaseUrl: string;
}

export function getMidtransConfig(): MidtransConfig | null {
  const serverKey = Deno.env.get("MIDTRANS_SERVER_KEY")?.trim();
  if (!serverKey) return null;

  const signatureKey =
    Deno.env.get("MIDTRANS_SIGNATURE_KEY")?.trim() || serverKey;

  const isProduction =
    (Deno.env.get("MIDTRANS_IS_PRODUCTION") ?? "false").trim().toLowerCase() ===
      "true";

  return {
    serverKey,
    signatureKey,
    isProduction,
    snapBaseUrl: isProduction
      ? "https://app.midtrans.com"
      : "https://app.sandbox.midtrans.com",
    apiBaseUrl: isProduction
      ? "https://api.midtrans.com"
      : "https://api.sandbox.midtrans.com",
  };
}

export function midtransAuthHeader(serverKey: string): string {
  return `Basic ${btoa(`${serverKey}:`)}`;
}

const textEncoder = new TextEncoder();

/** Computes lowercase hex SHA-512 digest of a UTF-8 string. */
export async function sha512Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-512",
    textEncoder.encode(input),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** Constant-time ASCII string comparison for signature verification. */
export function timingSafeEqualAscii(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

/** Verifies Midtrans webhook SHA-512 signature: sha512(order_id + status_code + gross_amount + serverKey). */
export async function verifyMidtransSignature(params: {
  orderId: string;
  statusCode: string;
  grossAmount: string;
  signatureKey: string;
  serverKey: string;
}): Promise<boolean> {
  const expected = await sha512Hex(
    `${params.orderId}${params.statusCode}${params.grossAmount}${params.serverKey}`,
  );
  return timingSafeEqualAscii(
    expected,
    params.signatureKey.trim().toLowerCase(),
  );
}

export function isMidtransPaidStatus(
  transactionStatus: string | undefined,
  fraudStatus: string | undefined,
): boolean {
  const tx = (transactionStatus ?? "").toLowerCase();
  const fraud = (fraudStatus ?? "").toLowerCase();
  if (tx === "settlement") return true;
  if (tx === "capture") return fraud === "" || fraud === "accept";
  return false;
}

export function mapMidtransTerminalStatus(
  transactionStatus: string | undefined,
): "expired" | "cancelled" | "failed" | null {
  switch ((transactionStatus ?? "").toLowerCase()) {
    case "expire":
      return "expired";
    case "cancel":
      return "cancelled";
    case "deny":
    case "failure":
      return "failed";
    default:
      return null;
  }
}

export interface MidtransTransactionData {
  order_id?: string;
  transaction_id?: string;
  transaction_status?: string;
  fraud_status?: string;
  payment_type?: string;
  gross_amount?: string | number;
  status_code?: string;
  signature_key?: string;
  [key: string]: unknown;
}

export interface FulfillResult {
  outcome: "paid" | "already_paid" | "updated_status" | "ignored" | "mismatch";
  paidUntil?: string | null;
}

/**
 * Applies a verified Midtrans transaction update to `payment_orders` and,
 * atomically on the first `pending -> paid` transition, extends `user_subscriptions`.
 */
export async function applyMidtransUpdate(
  supabase: SupabaseClient,
  orderId: string,
  tx: MidtransTransactionData,
): Promise<FulfillResult> {
  const { data: order, error: fetchErr } = await supabase
    .from("payment_orders")
    .select("order_id, user_id, plan, duration_days, amount, status")
    .eq("order_id", orderId)
    .maybeSingle();

  if (fetchErr || !order) {
    return { outcome: "ignored" };
  }

  if (tx.gross_amount !== undefined && tx.gross_amount !== null) {
    const parsedGross = Math.round(Number(tx.gross_amount));
    if (!Number.isFinite(parsedGross) || parsedGross !== order.amount) {
      return { outcome: "mismatch" };
    }
  }

  const now = new Date();
  const nowIso = now.toISOString();

  if (isMidtransPaidStatus(tx.transaction_status, tx.fraud_status)) {
    // Atomic conditional transition: only the first caller moving pending -> paid
    // credits the subscription duration (prevents double-credit on retries/races).
    const { data: claimed, error: claimErr } = await supabase
      .from("payment_orders")
      .update({
        status: "paid",
        paid_at: nowIso,
        updated_at: nowIso,
        provider_transaction_id: tx.transaction_id ?? null,
        payment_type: tx.payment_type ?? null,
        raw_notification: tx,
      })
      .eq("order_id", orderId)
      .eq("status", "pending")
      .select("order_id, user_id, plan, duration_days")
      .maybeSingle();

    if (claimErr) {
      throw new Error(`Failed updating payment_orders: ${claimErr.message}`);
    }

    if (!claimed) {
      return { outcome: "already_paid" };
    }

    const { data: currentSub } = await supabase
      .from("user_subscriptions")
      .select("status, plan, paid_until, max_devices")
      .eq("user_id", claimed.user_id)
      .maybeSingle();

    // Do not auto-unrevoke a manually revoked account.
    if (currentSub?.status === "revoked") {
      return { outcome: "paid", paidUntil: currentSub.paid_until ?? null };
    }

    const existingPaidUntil = currentSub?.paid_until
      ? new Date(currentSub.paid_until)
      : null;
    const baseDate = existingPaidUntil && existingPaidUntil > now
      ? existingPaidUntil
      : now;
    const newPaidUntil = new Date(
      baseDate.getTime() + claimed.duration_days * 24 * 60 * 60 * 1000,
    );
    const maxDevices = Math.max(currentSub?.max_devices ?? 2, 2);

    const { error: upsertErr } = await supabase
      .from("user_subscriptions")
      .upsert(
        {
          user_id: claimed.user_id,
          status: "active",
          plan: claimed.plan,
          paid_until: newPaidUntil.toISOString(),
          max_devices: maxDevices,
          updated_at: nowIso,
        },
        { onConflict: "user_id" },
      );

    if (upsertErr) {
      // Roll back order to pending best-effort so Midtrans retry can succeed.
      await supabase
        .from("payment_orders")
        .update({ status: "pending", paid_at: null, updated_at: nowIso })
        .eq("order_id", orderId);
      throw new Error(`Failed updating user_subscriptions: ${upsertErr.message}`);
    }

    return { outcome: "paid", paidUntil: newPaidUntil.toISOString() };
  }

  const terminal = mapMidtransTerminalStatus(tx.transaction_status);
  if (terminal && order.status === "pending") {
    await supabase
      .from("payment_orders")
      .update({
        status: terminal,
        updated_at: nowIso,
        provider_transaction_id: tx.transaction_id ?? null,
        payment_type: tx.payment_type ?? null,
        raw_notification: tx,
      })
      .eq("order_id", orderId)
      .eq("status", "pending");
    return { outcome: "updated_status" };
  }

  // Pending or informational status update: store metadata without changing status.
  if (order.status === "pending") {
    await supabase
      .from("payment_orders")
      .update({
        updated_at: nowIso,
        provider_transaction_id: tx.transaction_id ?? null,
        payment_type: tx.payment_type ?? null,
        raw_notification: tx,
      })
      .eq("order_id", orderId)
      .eq("status", "pending");
  }

  return { outcome: "updated_status" };
}

/**
 * Reconciles a user's pending order directly against Midtrans Status API.
 * Used as a fast resilience fallback when the user returns to the app right
 * after paying, in case the webhook is still in flight.
 */
export async function reconcilePendingOrderForUser(
  supabase: SupabaseClient,
  userId: string,
  orderId: string,
): Promise<boolean> {
  const cfg = getMidtransConfig();
  if (!cfg) return false;

  const { data: order } = await supabase
    .from("payment_orders")
    .select("order_id, user_id, status")
    .eq("order_id", orderId)
    .eq("user_id", userId)
    .maybeSingle();

  if (!order || order.status !== "pending") return false;

  try {
    const res = await fetch(
      `${cfg.apiBaseUrl}/v2/${encodeURIComponent(orderId)}/status`,
      {
        method: "GET",
        headers: {
          Accept: "application/json",
          Authorization: midtransAuthHeader(cfg.serverKey),
        },
      },
    );
    if (!res.ok) return false;
    const tx = (await res.json()) as MidtransTransactionData;
    const result = await applyMidtransUpdate(supabase, orderId, tx);
    return result.outcome === "paid" || result.outcome === "already_paid";
  } catch {
    return false;
  }
}
