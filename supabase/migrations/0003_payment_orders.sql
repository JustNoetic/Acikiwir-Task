-- Acikiwir Tasks — Automatic QRIS Payment Orders (Midtrans Snap)
-- Stores only payment order metadata linked to auth.users; zero task data.

create table if not exists public.payment_orders (
  order_id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null default 'midtrans',
  environment text not null default 'sandbox' check (environment in ('sandbox', 'production')),
  plan text not null check (plan in ('monthly', 'semester')),
  duration_days integer not null check (duration_days > 0),
  amount integer not null check (amount > 0),
  status text not null default 'pending' check (status in ('pending', 'paid', 'expired', 'failed', 'cancelled')),
  snap_token text,
  checkout_url text,
  provider_transaction_id text,
  payment_type text,
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  updated_at timestamptz not null default now(),
  raw_notification jsonb
);

create index if not exists idx_payment_orders_user_created
  on public.payment_orders (user_id, created_at desc);

create index if not exists idx_payment_orders_status
  on public.payment_orders (status);

-- Lock down direct client access; only Edge Functions using service_role may read/write.
alter table public.payment_orders enable row level security;
