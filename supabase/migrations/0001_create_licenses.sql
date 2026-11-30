-- Acikiwir Tasks — Cloud License Schema (DPS v1.1 Compliant)
-- Server stores ONLY license metadata (buyer email, serial key hash, expiry, device ID hash).
-- Zero task, schedule, or personal note data is ever stored in PostgreSQL.

create extension if not exists pgcrypto;

create table if not exists public.licenses (
  id uuid primary key default gen_random_uuid(),
  buyer_email text not null,
  serial_key_hash text not null unique,
  status text not null default 'active' check (status in ('active', 'revoked', 'expired')),
  expires_at timestamptz not null,
  max_devices integer not null default 2 check (max_devices > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.license_devices (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  device_id_hash text not null,
  activated_at timestamptz not null default now(),
  last_validated_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique (license_id, device_id_hash)
);

create index if not exists idx_licenses_serial_key_hash
  on public.licenses (serial_key_hash);

create index if not exists idx_license_devices_license_active
  on public.license_devices (license_id, device_id_hash)
  where revoked_at is null;

-- Lock down direct client access; only Edge Functions using service_role may read/write.
alter table public.licenses enable row level security;
alter table public.license_devices enable row level security;
