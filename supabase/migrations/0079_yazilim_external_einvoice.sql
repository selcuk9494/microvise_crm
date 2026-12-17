-- Kıbrıs şirketinde kesilmiş e-fatura PDF'i, Türkiye Microvise Yazılım
-- tahsilat kaydına eklenir. Innovation fatura tablosuna yazılmaz.

alter table public.yazilim_invoices
  add column if not exists external_invoice_number text,
  add column if not exists external_pdf_name text,
  add column if not exists external_pdf bytea;

comment on column public.yazilim_invoices.external_pdf is
  'Başka sistemde (Kıbrıs) kesilmiş e-faturanın PDF’i. Ödeme mailine eklenir.';
