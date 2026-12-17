-- Açık fatura listesinde "sonra tahsil" kayıtlarını varsayılan
-- görünümden çıkarmak için. Fatura içeriğini ve tahsilatı değiştirmez.

alter table public.invoices
  add column if not exists open_list_hidden boolean not null default false;

create index if not exists idx_invoices_open_list_hidden
  on public.invoices (open_list_hidden)
  where open_list_hidden = true;

comment on column public.invoices.open_list_hidden is
  'Açık fatura listesinde gizle etiketi. true ise varsayılan listede görünmez.';
