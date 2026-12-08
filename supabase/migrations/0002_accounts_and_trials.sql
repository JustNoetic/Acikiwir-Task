-- Acikiwir Tasks — Accounts, 7-Day Device Trials & Redeemable Serial Keys
-- Server stores ONLY account subscription status, device hashes, and key hashes.
-- Zero task, schedule, or personal note data is ever stored in PostgreSQL.

create extension if not exists pgcrypto;

create table if not exists public.device_trials (
  device_id_hash text primary key,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  linked_user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.user_subscriptions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null default 'unpaid' check (status in ('unpaid', 'active', 'revoked')),
  plan text not null default 'none',
  paid_until timestamptz,
  max_devices integer not null default 2 check (max_devices > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.user_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id_hash text not null,
  device_label text not null default '',
  activated_at timestamptz not null default now(),
  last_validated_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique (user_id, device_id_hash)
);

create table if not exists public.serial_keys (
  id uuid primary key default gen_random_uuid(),
  code_hash text not null unique,
  plan text not null default 'semester',
  duration_days integer not null default 180 check (duration_days > 0),
  max_devices integer not null default 2 check (max_devices > 0),
  status text not null default 'unused' check (status in ('unused', 'redeemed', 'revoked')),
  redeemed_by uuid references auth.users(id) on delete set null,
  redeemed_at timestamptz,
  buyer_note text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists idx_user_devices_active
  on public.user_devices (user_id, device_id_hash)
  where revoked_at is null;

create index if not exists idx_serial_keys_code_hash
  on public.serial_keys (code_hash);

-- Automatically provision an unpaid subscription row when a new user signs up.
create or replace function public.handle_new_user_subscription()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.user_subscriptions (user_id, status, plan)
  values (new.id, 'unpaid', 'none')
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_subscription on auth.users;
create trigger on_auth_user_created_subscription
  after insert on auth.users
  for each row execute function public.handle_new_user_subscription();

-- Helper function for admins (service_role / SQL editor) to mint a new redeemable key.
-- Example: select public.mint_serial_key('ACIK-2026-ABCD-1234', 'semester', 180, 2, 'Buyer name');
create or replace function public.mint_serial_key(
  raw_code text,
  key_plan text default 'semester',
  key_duration_days integer default 180,
  key_max_devices integer default 2,
  note text default ''
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  normalized text := upper(trim(raw_code));
  inserted_id uuid;
begin
  if length(normalized) < 8 then
    raise exception 'Serial key must be at least 8 characters';
  end if;

  insert into public.serial_keys (
    code_hash,
    plan,
    duration_days,
    max_devices,
    buyer_note
  )
  values (
    encode(digest(normalized, 'sha256'), 'hex'),
    key_plan,
    key_duration_days,
    key_max_devices,
    coalesce(note, '')
  )
  returning id into inserted_id;

  return inserted_id;
end;
$$;

revoke all on function public.mint_serial_key(text, text, integer, integer, text) from public, anon, authenticated;

-- Lock down direct client access; only Edge Functions using service_role may read/write.
alter table public.device_trials enable row level security;
alter table public.user_subscriptions enable row level security;
alter table public.user_devices enable row level security;
alter table public.serial_keys enable row level security;
