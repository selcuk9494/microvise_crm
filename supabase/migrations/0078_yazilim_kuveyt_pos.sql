-- Microvise Yazılım fatura ve Kuveyt Türk sanal POS.
-- Mevcut Innovation faturalarından ve ödeme linklerinden bağımsızdır.

create table if not exists public.yazilim_invoices (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null,
  customer_email text,
  customer_phone text,
  invoice_number text not null,
  description text not null default '',
  currency text not null default 'TRY',
  grand_total numeric(14, 2) not null,
  paid_amount numeric(14, 2) not null default 0,
  status text not null default 'open',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index if not exists idx_yazilim_invoices_number
  on public.yazilim_invoices (invoice_number);

create table if not exists public.yazilim_pos_payments (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.yazilim_invoices(id),
  token text not null unique,
  merchant_order_id text not null unique,
  amount_minor integer not null,
  currency text not null default 'TRY',
  status text not null default 'pending',
  order_id text,
  provision_number text,
  rrn text,
  stan text,
  response_code text,
  response_message text,
  created_at timestamptz not null default now(),
  paid_at timestamptz
);

create index if not exists idx_yazilim_pos_payments_invoice
  on public.yazilim_pos_payments (invoice_id, created_at desc);
