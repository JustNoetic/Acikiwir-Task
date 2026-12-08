export type TokenKind = "trial" | "paid";

export interface LicenseTokenPayload {
  kind?: TokenKind;
  license_id: string;
  user_id?: string | null;
  email?: string | null;
  plan?: string | null;
  device_id_hash: string;
  issued_at: string;
  expires_at: string;
  revalidate_after: string;
  grace_until: string;
}

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

const SHA256_HEX_RE = /^[a-f0-9]{64}$/;

export function isValidSha256Hex(value: string | undefined | null): value is string {
  return typeof value === "string" && SHA256_HEX_RE.test(value);
}

/** Computes lowercase hex SHA-256 digest of a UTF-8 string. */
export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    textEncoder.encode(input),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

export function base64UrlDecode(str: string): Uint8Array {
  const padded = str.replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (str.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function base64ToBytes(b64: string): Uint8Array {
  const binary = atob(b64.trim());
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

/** Signs a LicenseTokenPayload using an Ed25519 PKCS#8 private key (base64). */
export async function signLicenseToken(
  payload: LicenseTokenPayload,
  pkcs8PrivateKeyB64: string,
): Promise<string> {
  const keyBytes = base64ToBytes(pkcs8PrivateKeyB64);
  const privateKey = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes,
    { name: "Ed25519" },
    false,
    ["sign"],
  );

  const payloadB64 = base64UrlEncode(
    textEncoder.encode(JSON.stringify(payload)),
  );
  const signature = await crypto.subtle.sign(
    "Ed25519",
    privateKey,
    textEncoder.encode(payloadB64),
  );
  const sigB64 = base64UrlEncode(new Uint8Array(signature));
  return `${payloadB64}.${sigB64}`;
}

/** Verifies an Ed25519-signed license token using an SPKI public key (base64). */
export async function verifyLicenseToken(
  token: string,
  spkiPublicKeyB64: string,
): Promise<LicenseTokenPayload | null> {
  const parts = token.split(".");
  if (parts.length !== 2) return null;

  const [payloadB64, sigB64] = parts;
  if (!payloadB64 || !sigB64) return null;

  try {
    const publicKey = await crypto.subtle.importKey(
      "spki",
      base64ToBytes(spkiPublicKeyB64),
      { name: "Ed25519" },
      false,
      ["verify"],
    );

    const valid = await crypto.subtle.verify(
      "Ed25519",
      publicKey,
      base64UrlDecode(sigB64),
      textEncoder.encode(payloadB64),
    );
    if (!valid) return null;

    const jsonStr = textDecoder.decode(base64UrlDecode(payloadB64));
    return JSON.parse(jsonStr) as LicenseTokenPayload;
  } catch {
    return null;
  }
}

/** Builds a signed paid token with 7-day revalidation and 14-day offline grace. */
export function buildLicensePayload(
  licenseId: string,
  deviceIdHash: string,
  licenseExpiresAtIso: string,
  now: Date = new Date(),
  options?: {
    userId?: string | null;
    email?: string | null;
    plan?: string | null;
  },
): LicenseTokenPayload {
  const expiresMs = new Date(licenseExpiresAtIso).getTime();
  const revalidateMs = Math.min(
    expiresMs,
    now.getTime() + 7 * 24 * 60 * 60 * 1000,
  );
  const graceMs = Math.min(
    expiresMs,
    now.getTime() + 14 * 24 * 60 * 60 * 1000,
  );

  return {
    kind: "paid",
    license_id: licenseId,
    user_id: options?.userId ?? null,
    email: options?.email ?? null,
    plan: options?.plan ?? "premium",
    device_id_hash: deviceIdHash,
    issued_at: now.toISOString(),
    expires_at: new Date(expiresMs).toISOString(),
    revalidate_after: new Date(revalidateMs).toISOString(),
    grace_until: new Date(graceMs).toISOString(),
  };
}

/** Builds a signed 7-day device-bound trial token (no grace period past expiry). */
export function buildTrialPayload(
  deviceIdHash: string,
  trialExpiresAtIso: string,
  now: Date = new Date(),
  options?: {
    userId?: string | null;
    email?: string | null;
  },
): LicenseTokenPayload {
  const expiresIso = new Date(trialExpiresAtIso).toISOString();
  return {
    kind: "trial",
    license_id: `trial:${deviceIdHash.slice(0, 16)}`,
    user_id: options?.userId ?? null,
    email: options?.email ?? null,
    plan: "trial",
    device_id_hash: deviceIdHash,
    issued_at: now.toISOString(),
    expires_at: expiresIso,
    revalidate_after: expiresIso,
    grace_until: expiresIso,
  };
}
