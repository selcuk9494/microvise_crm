-- Yazılım fatura kalemleri, cari bağlantısı ve Kuveyt POS ayarları.

alter table public.yazilim_invoices
  add column if not exists customer_id uuid references public.customers(id),
  add column if not exists invoice_date date not null default current_date,
  add column if not exists due_date date,
  add column if not exists notes text,
  add column if not exists prices_include_vat boolean not null default false,
  add column if not exists subtotal numeric(14, 2) not null default 0,
  add column if not exists tax_total numeric(14, 2) not null default 0,
  add column if not exists discount_total numeric(14, 2) not null default 0,
  add column if not exists exchange_rate numeric(14, 6) not null default 1;

create index if not exists idx_yazilim_invoices_customer
  on public.yazilim_invoices (customer_id);

create table if not exists public.yazilim_invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.yazilim_invoices(id) on delete cascade,
  product_id uuid references public.products(id),
  description text not null default '',
  notes text,
  quantity numeric(14, 4) not null default 1,
  unit text not null default 'Adet',
  unit_price numeric(14, 4) not null default 0,
  tax_rate numeric(8, 4) not null default 20,
  tax_amount numeric(14, 2) not null default 0,
  discount_rate numeric(8, 4) not null default 0,
  discount_amount numeric(14, 2) not null default 0,
  line_total numeric(14, 2) not null default 0,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists idx_yazilim_invoice_items_invoice
  on public.yazilim_invoice_items (invoice_id, sort_order);

create table if not exists public.yazilim_pos_settings (
  id uuid primary key default gen_random_uuid(),
  mode text not null default 'test',
  kuveyt_customer_id text,
  merchant_id text,
  user_name text,
  password text,
  updated_by uuid,
  updated_at timestamptz not null default now()
);
