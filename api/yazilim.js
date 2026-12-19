const crypto = require('crypto');
const https = require('https');
const { query } = require('./_lib/db');
const { getAuthenticatedUser, hasPageAccess } = require('./_lib/auth');
const {
  handleCors,
  ok,
  badRequest,
  unauthorized,
  forbidden,
  serverError,
} = require('./_lib/http');
const { sendEmail } = require('./_lib/mail');
const {
  kuveytConfig,
  kuveytConfigError,
  loadKuveytConfig,
  toMinorAmount,
  buildPayXml,
  buildProvisionXml,
  buildReversalSoap,
  postXml,
  postReversal,
  reversalResult,
  xmlTag,
  xmlTagAny,
} = require('./_lib/kuveyt_pos');
const {
  ensureExpenseTables,
  listAccounts,
  listExpenses,
  loadExpense,
  loadExpenseReceipt,
  listMonthExpenses,
  saveExpense,
  deleteExpense,
  readReceipt,
  expenseReport,
  loadLogoSendMode,
  saveLogoSendMode,
  SERVICE_NAMES,
} = require('./_lib/yazilim_expenses');
const { syncPaidInvoice, refreshLogoStatus, syncLogoRefund, logoConfig } = require('./_lib/logo_isbasi');
const {
  ensureBooks,
  listMoneyAccounts,
  listMovements,
  addMovement,
  transferMoney,
  recordExpensePayment,
  clearExpenseMovement,
  recordPosCollection,
  reversePosCollection,
  listCatalog,
  saveCatalogItem,
  listStockMoves,
  moveStock,
  ensureOfficialMonth,
  listOfficial,
  saveOfficial,
  payOfficial,
  listPayroll,
  savePayroll,
  listEinvoices,
  monthlyReport,
} = require('./_lib/yazilim_books');

let schemaReady = false;

async function ensureYazilimTables() {
  if (schemaReady) return;
  await query(`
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
    )
  `);
  await query(`
    create unique index if not exists idx_yazilim_invoices_number
      on public.yazilim_invoices (invoice_number)
  `);
  await query(`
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
      paid_at timestamptz,
      reminded_at timestamptz
    )
  `);
  await query(`
    alter table public.yazilim_pos_payments
      add column if not exists reminded_at timestamptz,
      add column if not exists bank_request_xml text,
      add column if not exists bank_response_xml text,
      add column if not exists reversal_xml text,
      add column if not exists fx_amount numeric(14, 2),
      add column if not exists fx_currency text,
      add column if not exists exchange_rate numeric(14, 6)
  `);
  await query(`
    create index if not exists idx_yazilim_pos_payments_invoice
      on public.yazilim_pos_payments (invoice_id, created_at desc)
  `);
  await query(`
    alter table public.yazilim_invoices
      add column if not exists external_invoice_number text,
      add column if not exists external_pdf_name text,
      add column if not exists external_pdf bytea,
      add column if not exists customer_id uuid references public.customers(id),
      add column if not exists invoice_date date not null default current_date,
      add column if not exists due_date date,
      add column if not exists notes text,
      add column if not exists prices_include_vat boolean not null default false,
      add column if not exists subtotal numeric(14, 2) not null default 0,
      add column if not exists tax_total numeric(14, 2) not null default 0,
      add column if not exists discount_total numeric(14, 2) not null default 0,
      add column if not exists exchange_rate numeric(14, 6) not null default 1,
      add column if not exists list_note text,
      add column if not exists list_note_color text,
      add column if not exists mail_sent_at timestamptz
  `);
  await query(`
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
    )
  `);
  await query(`
    create index if not exists idx_yazilim_invoice_items_invoice
      on public.yazilim_invoice_items (invoice_id, sort_order)
  `);
  await query(`
    create table if not exists public.yazilim_pos_settings (
      id uuid primary key default gen_random_uuid(),
      mode text not null default 'test',
      kuveyt_customer_id text,
      merchant_id text,
      user_name text,
      password text,
      updated_by uuid,
      updated_at timestamptz not null default now()
    )
  `);
  schemaReady = true;
}

function round2(value) {
  const n = Number(value);
  if (!Number.isFinite(n)) return 0;
  return Math.round(n * 100) / 100;
}

function num(value, fallback = 0) {
  const n = Number(String(value ?? '').replace(',', '.'));
  return Number.isFinite(n) ? n : fallback;
}

function parseYazilimLineItems(rawItems, pricesIncludeVat) {
  const input = Array.isArray(rawItems) ? rawItems : [];
  const rows = [];
  let subtotal = 0;
  let discountTotal = 0;
  let taxTotal = 0;
  for (let i = 0; i < input.length; i++) {
    const item = input[i] || {};
    const description = String(item.description || '').trim();
    const quantity = num(item.quantity, 0);
    if (!description || quantity <= 0) continue;
    const taxRate = num(item.tax_rate ?? item.taxRate, 20);
    const discountRate = num(item.discount_rate ?? item.discountRate, 0);
    let unitPrice = num(item.unit_price ?? item.unitPrice, 0);
    if (pricesIncludeVat && taxRate > 0) {
      unitPrice = round2(unitPrice / (1 + taxRate / 100));
    }
    const lineSubtotal = round2(quantity * unitPrice);
    const lineDiscount = round2(lineSubtotal * (discountRate / 100));
    const afterDiscount = round2(lineSubtotal - lineDiscount);
    const lineTax = round2(afterDiscount * (taxRate / 100));
    const lineTotal = round2(afterDiscount + lineTax);
    subtotal += lineSubtotal;
    discountTotal += lineDiscount;
    taxTotal += lineTax;
    rows.push({
      product_id: uuidOrNull(item.product_id ?? item.productId),
      description,
      notes: String(item.notes || '').trim() || null,
      quantity,
      unit: String(item.unit || 'Adet').trim() || 'Adet',
      unit_price: unitPrice,
      tax_rate: taxRate,
      tax_amount: lineTax,
      discount_rate: discountRate,
      discount_amount: lineDiscount,
      line_total: lineTotal,
      sort_order: i,
    });
  }
  subtotal = round2(subtotal);
  discountTotal = round2(discountTotal);
  taxTotal = round2(taxTotal);
  const grandTotal = round2(subtotal - discountTotal + taxTotal);
  return { rows, subtotal, discountTotal, taxTotal, grandTotal };
}

function uuidOrNull(value) {
  const text = String(value || '').trim();
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(text)
    ? text
    : null;
}

async function loadCustomerContact(customerId) {
  const id = uuidOrNull(customerId);
  if (!id) return null;
  const result = await query(
    `
      select
        c.id,
        c.name,
        coalesce(to_jsonb(c)->>'email', to_jsonb(c)->>'email_2') as email,
        coalesce(
          nullif(to_jsonb(c)->>'phone_1', ''),
          nullif(to_jsonb(c)->>'phone1', ''),
          nullif(to_jsonb(c)->>'phone_2', ''),
          nullif(to_jsonb(c)->>'phone2', ''),
          nullif(to_jsonb(c)->>'gsm', '')
        ) as phone
      from public.customers c
      where c.id = $1::uuid
        and coalesce(c.is_active, true) = true
      limit 1
    `,
    [id],
  );
  return result.rows[0] || null;
}

async function yazilimCustomerOpenBalance(customerId) {
  if (!customerId) return 0;
  const result = await query(
    `
      select coalesce(sum(grand_total - paid_amount), 0)::numeric as open_total
      from public.yazilim_invoices
      where is_active = true
        and customer_id = $1
        and status in ('open', 'partial', 'draft')
        and grand_total - paid_amount > 0.009
    `,
    [customerId],
  );
  return round2(Number(result.rows[0]?.open_total || 0));
}

async function loadYazilimInvoiceDetail(invoiceId) {
  if (!invoiceId) return null;
  const invoice = await query(
    `
      select
        id, customer_id, customer_name, customer_email, customer_phone,
        invoice_number, description, currency, exchange_rate, prices_include_vat,
        subtotal, tax_total, discount_total, grand_total, paid_amount, status,
        invoice_date, due_date, notes, created_at,
        external_invoice_number, external_pdf_name,
        (external_pdf is not null) as has_external_pdf
      from public.yazilim_invoices
      where id = $1 and is_active = true
    `,
    [invoiceId],
  );
  if (!invoice.rows[0]) return null;
  const items = await query(
    `
      select id, invoice_id, product_id, description, notes, quantity, unit,
             unit_price, tax_rate, tax_amount, discount_rate, discount_amount,
             line_total, sort_order
      from public.yazilim_invoice_items
      where invoice_id = $1
      order by sort_order asc, created_at asc
    `,
    [invoiceId],
  );
  return { ...invoice.rows[0], yazilim_invoice_items: items.rows };
}

async function loadYazilimPosSettingsMasked() {
  const result = await query(
    `
      select mode, kuveyt_customer_id, merchant_id, user_name,
             (password is not null and password <> '') as has_password,
             coalesce(length(password), 0) as password_length,
             updated_at
      from public.yazilim_pos_settings
      order by updated_at desc
      limit 1
    `,
  );
  const row = result.rows[0];
  if (!row) return null;
  return {
    ...row,
    kuveyt_customer_id: String(row.kuveyt_customer_id || '').replace(/\D/g, ''),
    merchant_id: storedMerchantId(row.merchant_id),
    password_length: Number(row.password_length) || 0,
  };
}

function isPasswordMask(value) {
  if (value === undefined || value === null) return true;
  const text = String(value).trim();
  return text === '' || /^•+$/.test(text);
}

function storedMerchantId(value) {
  const raw = String(value || '').trim();
  const digits = raw.replace(/\D/g, '');
  if (!digits) return '';
  const prefix = /^[vV]/.test(raw) ? raw[0] : '';
  return prefix ? `${prefix}${digits}` : digits;
}

function getQuery(req) {
  if (req.query && typeof req.query === 'object') return req.query;
  try {
    return Object.fromEntries(new URL(req.url || '/', 'http://localhost').searchParams);
  } catch {
    return {};
  }
}

function publicBaseUrl(req) {
  const fromEnv = String(
    process.env.YAZILIM_PAYMENT_BASE_URL ||
      process.env.INVOICE_PAYMENT_BASE_URL ||
      process.env.PUBLIC_API_BASE_URL ||
      '',
  ).trim();
  if (fromEnv) return fromEnv.replace(/\/+$/, '');
  const proto =
    String(req.headers['x-forwarded-proto'] || 'https').split(',')[0].trim() ||
    'https';
  const host = String(req.headers['x-forwarded-host'] || req.headers.host || '')
    .split(',')[0]
    .trim();
  return host ? `${proto}://${host}` : 'https://crm.microvise.net';
}

function clientIp(req) {
  const forwarded = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return forwarded || String(req.socket?.remoteAddress || '127.0.0.1');
}

async function readBody(req) {
  if (req.body && typeof req.body === 'object' && !Buffer.isBuffer(req.body)) {
    return req.body;
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const raw = Buffer.concat(chunks).toString('utf8');
  if (!raw.trim()) return {};
  const contentType = String(req.headers['content-type'] || '').toLowerCase();
  if (contentType.includes('application/json')) {
    try {
      return JSON.parse(raw);
    } catch {
      return {};
    }
  }
  const params = new URLSearchParams(raw);
  return Object.fromEntries(params.entries());
}

function htmlPage(title, body) {
  return `<!doctype html>
<html lang="tr">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${escapeHtml(title)}</title>
  <style>
    *{box-sizing:border-box}
    body{margin:0;min-height:100vh;font-family:"Segoe UI",system-ui,sans-serif;background:#eef3f9;color:#0f172a}
    main{max-width:420px;margin:28px auto;background:#fff;border:1px solid #e2e8f0;border-radius:20px;padding:22px 22px 18px;box-shadow:0 16px 40px rgba(15,23,42,.06)}
    h1{font-size:22px;margin:0;letter-spacing:-.02em}
    p{color:#475569;line-height:1.45}
    .brand{font-size:13px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;color:#1d4ed8;margin-bottom:8px}
    .summary{display:flex;justify-content:space-between;gap:12px;align-items:flex-end;margin:14px 0 8px;padding:12px 14px;background:#f8fafc;border:1px solid #e2e8f0;border-radius:14px}
    .kicker{font-size:12px;color:#64748b}
    .who{font-size:14px;font-weight:600;margin-top:2px}
    .amount{font-size:20px;font-weight:700;letter-spacing:-.03em;white-space:nowrap}
    .try{margin-top:3px;font-size:13px;font-weight:650;color:#475569;white-space:nowrap}
    .desc{margin:0 0 8px;font-size:13px}
    label{display:block;font-size:12px;font-weight:600;margin:0 0 6px;color:#334155}
    .field{margin-top:12px}
    input{width:100%;border:1px solid #d6dee8;border-radius:12px;padding:12px 12px;font-size:16px;background:#fff;color:#0f172a}
    input:focus{outline:2px solid #bfdbfe;border-color:#2563eb}
    .split{display:grid;grid-template-columns:1fr 1fr 1fr;gap:10px}
    button{margin-top:16px;width:100%;border:0;border-radius:12px;background:#1d4ed8;color:#fff;font-weight:700;font-size:15px;padding:13px;cursor:pointer}
    button:hover{background:#1e40af}
    .error{margin:12px 0 0;padding:10px 12px;border-radius:12px;background:#fef2f2;color:#b91c1c;font-size:13px}
    .muted{font-size:12px;color:#64748b;margin:12px 0 0}
  </style>
</head>
<body><main>${body}</main></body>
</html>`;
}

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function sendHtml(res, status, html) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.end(html);
}

function moneyLabel(amount, currency) {
  const value = Number(amount || 0);
  const code = String(currency || 'TRY').toUpperCase() === 'TRY' ? 'TL' : currency;
  return `${value.toLocaleString('tr-TR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${code || 'TL'}`;
}

function roundMoney(amount) {
  return Math.round(Number(amount || 0) * 100) / 100;
}

function invoiceCurrency(invoice) {
  const code = String(invoice?.currency || 'TRY').trim().toUpperCase();
  return code === 'TL' ? 'TRY' : code || 'TRY';
}

function chargeForInvoice(invoice) {
  const remaining = roundMoney(Number(invoice.grand_total || 0) - Number(invoice.paid_amount || 0));
  if (remaining <= 0) return { error: 'Bu faturanın açık tutarı yok.' };
  const currency = invoiceCurrency(invoice);
  if (currency === 'TRY') {
    return {
      minor: toMinorAmount(remaining),
      currency: 'TRY',
      fxAmount: null,
      fxCurrency: null,
      rate: 1,
    };
  }
  const rate = Number(invoice.exchange_rate || 0);
  if (!(rate > 1)) {
    return { error: 'Döviz faturada kur yok. Faturayı düzenleyip kuru kaydedin.' };
  }
  const tryAmount = roundMoney(remaining * rate);
  const minor = toMinorAmount(tryAmount);
  if (minor <= 0) return { error: 'TL karşılığı hesaplanamadı.' };
  return {
    minor,
    currency: 'TRY',
    fxAmount: remaining,
    fxCurrency: currency,
    rate,
  };
}

function invoiceCredit(payment) {
  const fx = Number(payment?.fx_amount || 0);
  if (fx > 0) return fx;
  return Number(payment?.amount_minor || 0) / 100;
}

function chargeLabel(payment) {
  const tryLabel = moneyLabel(Number(payment.amount_minor || 0) / 100, 'TL');
  if (payment.fx_currency && Number(payment.fx_amount || 0) > 0) {
    return `${moneyLabel(payment.fx_amount, payment.fx_currency)} · ${tryLabel}`;
  }
  return tryLabel;
}

function paymentAmountHtml(payment) {
  if (payment.fx_currency && Number(payment.fx_amount || 0) > 0) {
    const rate = Number(payment.invoice_exchange_rate || payment.exchange_rate || 0);
    const rateLabel = payment.rate_source === 'frankfurter' ? 'Kur' : 'Halkbank satış kuru';
    const rateLine =
      rate > 1
        ? `<div class="muted">${rateLabel} ${escapeHtml(rate.toLocaleString('tr-TR', { minimumFractionDigits: 4, maximumFractionDigits: 4 }))}</div>`
        : '';
    return (
      `<div class="amount">${escapeHtml(moneyLabel(payment.fx_amount, payment.fx_currency))}</div>` +
      `<div class="try">${escapeHtml(moneyLabel(Number(payment.amount_minor || 0) / 100, 'TL'))}</div>` +
      rateLine
    );
  }
  return `<div class="amount">${escapeHtml(moneyLabel(Number(payment.amount_minor || 0) / 100, payment.currency))}</div>`;
}

let liveRateCache = { fetchedAtMs: 0, rates: null, source: null };

function fetchText(url, { timeoutMs = 9000 } = {}) {
  return new Promise((resolve, reject) => {
    const req = https.get(
      url,
      {
        headers: {
          'user-agent': 'microvise-crm/1.0',
          accept: 'text/html,application/json,*/*',
          'accept-encoding': 'identity',
        },
      },
      (res) => {
        let data = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          data += chunk;
        });
        res.on('end', () => resolve(data));
      },
    );
    req.on('error', reject);
    req.setTimeout(timeoutMs, () => {
      req.destroy(new Error('timeout'));
    });
  });
}

function parseTrNumber(input) {
  const normalized = String(input || '')
    .trim()
    .replace(/\./g, '')
    .replace(',', '.');
  const value = Number.parseFloat(normalized);
  return Number.isFinite(value) ? value : null;
}

function parseHalkbankSelling(html, slug) {
  const idx = String(html || '').indexOf(`/halkbank/${slug}`);
  if (idx < 0) return null;
  const slice = html.substring(idx, Math.min(html.length, idx + 1000));
  const bold = [...slice.matchAll(/<td class="[^"]*text-bold[^"]*"[^>]*>([^<]+)<\/td>/g)].map((match) =>
    String(match[1] || '').trim(),
  );
  const selling = parseTrNumber(bold[1]);
  return selling != null && selling > 1 ? selling : null;
}

async function fetchHalkbankRates() {
  const html = await fetchText('https://kur.doviz.com/halkbank');
  if (!html || html.length < 1000) return null;
  const rates = {
    USD: parseHalkbankSelling(html, 'amerikan-dolari'),
    EUR: parseHalkbankSelling(html, 'euro'),
    GBP: parseHalkbankSelling(html, 'sterlin'),
  };
  if (rates.USD || rates.EUR || rates.GBP) return rates;
  return null;
}

async function fetchFrankfurterRates() {
  const raw = await fetchText('https://api.frankfurter.dev/v1/latest?base=TRY&symbols=USD,EUR,GBP');
  const data = JSON.parse(raw);
  const rates = data?.rates || {};
  const invert = (value) => {
    const number = Number(value);
    return number > 0 ? 1 / number : null;
  };
  return {
    USD: invert(rates.USD),
    EUR: invert(rates.EUR),
    GBP: invert(rates.GBP),
  };
}

async function currentSellingRate(currency) {
  const code = String(currency || '').trim().toUpperCase();
  if (!code || code === 'TRY' || code === 'TL') return 1;
  const now = Date.now();
  if (!liveRateCache.rates || now - liveRateCache.fetchedAtMs > 60 * 1000) {
    let rates = null;
    let source = null;
    try {
      rates = await fetchHalkbankRates();
      if (rates) source = 'halkbank';
    } catch (_) {
      rates = null;
    }
    if (!rates) {
      try {
        rates = await fetchFrankfurterRates();
        if (rates) source = 'frankfurter';
      } catch (_) {
        rates = null;
      }
    }
    if (rates) liveRateCache = { fetchedAtMs: now, rates, source };
  }
  const rate = Number(liveRateCache.rates?.[code] || 0);
  return rate > 1 ? rate : null;
}

async function refreshInvoiceRateForPayment(payment) {
  if (!payment) return payment;
  if (!['pending', 'failed'].includes(String(payment.status || ''))) return payment;
  const currency = invoiceCurrency({ currency: payment.invoice_currency });
  if (currency === 'TRY') return payment;
  const live = await currentSellingRate(currency);
  if (!(live > 1)) return payment;
  await query(
    `
      update public.yazilim_invoices
      set exchange_rate = $2
      where id = $1
        and is_active = true
    `,
    [payment.invoice_id, live],
  );
  return {
    ...payment,
    invoice_exchange_rate: live,
    rate_source: liveRateCache.source || 'halkbank',
  };
}

const PAYMENT_ACCOUNT = {
  name: 'MİCROVİSE YAZILIM VE DIŞ TİCARET LİMİTED ŞİRKETİ',
  tl: 'TR87 0001 2001 5490 0010 1013 89',
  usd: 'TR35 0001 2001 5490 0053 1002 91',
};

function invoiceDateLabel(value) {
  if (!value) return '';
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return String(value).slice(0, 10);
  return date.toLocaleDateString('tr-TR');
}

function invoiceAmountLabel(invoice) {
  const currency = invoiceCurrency(invoice);
  const total = moneyLabel(invoice.grand_total, currency === 'TRY' ? 'TL' : currency);
  const rate = Number(invoice.exchange_rate || 0);
  if (currency !== 'TRY' && rate > 1) {
    return `${total} · ${moneyLabel(roundMoney(Number(invoice.grand_total || 0) * rate), 'TL')}`;
  }
  return total;
}

function invoiceAmountHtml(invoice) {
  const currency = invoiceCurrency(invoice);
  const total = escapeHtml(moneyLabel(invoice.grand_total, currency === 'TRY' ? 'TL' : currency));
  const rate = Number(invoice.exchange_rate || 0);
  if (currency !== 'TRY' && rate > 1) {
    const tl = escapeHtml(moneyLabel(roundMoney(Number(invoice.grand_total || 0) * rate), 'TL'));
    return `${total}<br>${tl}`;
  }
  return total;
}

function invoiceContentText(invoice, items) {
  const lines = (items || []).map((item) => {
    const qty = Number(item.quantity || 0).toLocaleString('tr-TR');
    const note = String(item.notes || '').trim();
    return `- ${item.description || 'Kalem'}${note ? ` (${note})` : ''} · ${qty} ${item.unit || ''} · ${moneyLabel(item.line_total, invoiceCurrency(invoice) === 'TRY' ? 'TL' : invoiceCurrency(invoice))}`;
  });
  return [
    `Fatura: ${invoice.invoice_number}`,
    invoice.invoice_date ? `Tarih: ${invoiceDateLabel(invoice.invoice_date)}` : '',
    invoice.description ? `Açıklama: ${invoice.description}` : '',
    ...lines,
    `Toplam: ${invoiceAmountLabel(invoice)}`,
  ]
    .filter(Boolean)
    .join('\n');
}

function invoiceContentHtml(invoice, items) {
  const currency = invoiceCurrency(invoice) === 'TRY' ? 'TL' : invoiceCurrency(invoice);
  const cell = 'padding:2px 0;border-bottom:1px solid #eef2f7;font-family:Segoe UI,Arial,sans-serif;vertical-align:top;line-height:1.2;';
  const rows = (items || [])
    .map((item) => {
      const note = String(item.notes || '').trim();
      return `<tr>
        <td style="${cell}font-size:12px;color:#0f172a;word-break:break-word;">
          ${escapeHtml(item.description || 'Kalem')}${note ? `<span style="color:#64748b;"> · ${escapeHtml(note)}</span>` : ''}
        </td>
        <td width="72" align="right" style="${cell}width:72px;font-size:11px;color:#475569;">${escapeHtml(Number(item.quantity || 0).toLocaleString('tr-TR'))}</td>
        <td width="88" align="right" style="${cell}width:88px;font-size:12px;font-weight:700;color:#0f172a;">${escapeHtml(moneyLabel(item.line_total, currency))}</td>
      </tr>`;
    })
    .join('');
  return `<tr>
      <td style="padding:2px 20px 4px;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="width:100%;table-layout:fixed;">
          ${rows || `<tr><td style="font-family:Segoe UI,Arial,sans-serif;font-size:12px;color:#475569;">${escapeHtml(invoice.description || 'Fatura')}</td></tr>`}
          <tr>
            <td style="padding:6px 0 0;font-family:Segoe UI,Arial,sans-serif;font-size:12px;color:#64748b;vertical-align:top;">Toplam</td>
            <td colspan="2" align="right" style="padding:6px 0 0;font-family:Segoe UI,Arial,sans-serif;font-size:13px;line-height:1.25;font-weight:800;color:#0f172a;">${invoiceAmountHtml(invoice)}</td>
          </tr>
        </table>
      </td>
    </tr>`;
}

function mailIntro({ paid, attached }) {
  if (paid && attached) return 'Ödemeniz alınmıştır. E-faturanız bu iletinin ekinde.';
  if (paid) return 'Ödemeniz alınmıştır. Fatura içeriği aşağıdadır.';
  if (attached) return 'E-faturanız ektedir. Ödeme için son tarih aşağıdadır.';
  return 'Fatura içeriği aşağıdadır. E-fatura, ödeme alındıktan sonra ayrıca gönderilir.';
}

function paymentDueLabel() {
  const today = istanbulDay(new Date());
  const [year, month, day] = today.split('-').map(Number);
  const due = new Date(Date.UTC(year, month - 1, day + 7));
  return due.toLocaleDateString('tr-TR', {
    timeZone: 'UTC',
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
  });
}

function paymentNoticeText(due) {
  return (
    `Bu iletiyi Mic AI göndermiştir.\n` +
    `Son ödeme tarihi: ${due}\n` +
    `Bu tarihe kadar ödeme alınmazsa faturaya bağlı hizmet aksar.\n`
  );
}

function paymentNoticeHtml(due) {
  const date = escapeHtml(due);
  return `<tr>
    <td style="padding:8px 20px 2px;">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#fffbeb;border:1px solid #fde68a;border-radius:12px;">
        <tr>
          <td style="padding:12px 14px;font-family:Segoe UI,Arial,sans-serif;">
            <div style="font-size:12px;font-weight:700;color:#92400e;">Son ödeme tarihi</div>
            <div style="margin-top:2px;font-size:18px;font-weight:800;color:#92400e;">${date}</div>
            <div style="margin-top:8px;font-size:13px;line-height:1.45;color:#78350f;">Bu iletiyi Mic AI göndermiştir. Belirtilen tarihe kadar ödeme alınmazsa faturaya bağlı hizmet aksar.</div>
          </td>
        </tr>
      </table>
    </td>
  </tr>`;
}

function paymentMailText({ customerName, invoiceNumber, amountLabel, url, intro, content }) {
  const due = url ? paymentDueLabel() : '';
  return (
    `Merhaba ${customerName},\n\n` +
    `${intro}\n` +
    (due ? `${paymentNoticeText(due)}\n` : '') +
    `${invoiceNumber}\n` +
    `${content}\n` +
    `Tutar: ${amountLabel}\n` +
    (url ? `Güvenli ödeme: ${url}\n\n` : '\n') +
    (url
      ? `Hesaba ödeme yapmak isterseniz:\n` +
        `${PAYMENT_ACCOUNT.name}\n` +
        `Halk Bank TL: ${PAYMENT_ACCOUNT.tl}\n` +
        `Halk Bank USD: ${PAYMENT_ACCOUNT.usd}\n`
      : '') +
    `\nBu iletiyi Mic AI göndermiştir.\n`
  );
}

function paymentMailHtml({ customerName, invoiceNumber, amountLabel, url, intro, contentHtml, paid }) {
  const name = escapeHtml(customerName);
  const number = escapeHtml(invoiceNumber);
  const amount = escapeHtml(amountLabel);
  const href = escapeHtml(url || '');
  const lead = escapeHtml(intro || '');
  const notice = url ? paymentNoticeHtml(paymentDueLabel()) : '';
  return `<!doctype html>
<html lang="tr">
<head><meta charset="utf-8"></head>
<body style="margin:0;padding:0;background:#eef3f9;">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#eef3f9;padding:28px 12px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#ffffff;border:1px solid #e2e8f0;border-radius:18px;">
          <tr>
            <td style="background:#1d4ed8;padding:14px 20px;border-radius:18px 18px 0 0;">
              <div style="font-family:Segoe UI,Arial,sans-serif;font-size:13px;line-height:1.35;font-weight:700;color:#dbeafe;">MİCROVİSE YAZILIM VE DIŞ TİCARET LİMİTED ŞİRKETİ</div>
              <div style="font-family:Segoe UI,Arial,sans-serif;font-size:22px;font-weight:700;color:#ffffff;margin-top:4px;">${paid ? 'Ödeme alındı' : 'Ödeme'}</div>
            </td>
          </tr>
          <tr>
            <td style="padding:14px 20px 6px;font-family:Segoe UI,Arial,sans-serif;font-size:14px;line-height:1.4;color:#0f172a;">
              Merhaba ${name},<br>${lead}
            </td>
          </tr>
          ${notice}
          <tr>
            <td style="padding:8px 20px 4px;">
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:14px;">
                <tr>
                  <td style="padding:14px 16px;font-family:Segoe UI,Arial,sans-serif;">
                    <div style="font-size:12px;color:#64748b;">Fatura</div>
                    <div style="font-size:16px;font-weight:700;color:#0f172a;margin-top:2px;">${number}</div>
                  </td>
                  <td align="right" style="padding:14px 16px;font-family:Segoe UI,Arial,sans-serif;">
                    <div style="font-size:12px;color:#64748b;">Tutar</div>
                    <div style="font-size:18px;font-weight:800;color:#1d4ed8;margin-top:2px;line-height:1.25;">${amount.replace(' · ', '<br>')}</div>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
          ${
            url
              ? `<tr>
            <td align="center" style="padding:10px 20px 8px;">
              <a href="${href}" style="display:block;background:#1d4ed8;color:#ffffff;font-family:Segoe UI,Arial,sans-serif;font-size:16px;font-weight:700;text-decoration:none;padding:13px 18px;border-radius:12px;text-align:center;">Güvenli öde</a>
            </td>
          </tr>`
              : ''
          }
          ${contentHtml || ''}
          ${
            url
              ? `<tr>
            <td style="padding:8px 20px 4px;">
              <div style="font-family:Segoe UI,Arial,sans-serif;font-size:12px;letter-spacing:0.04em;color:#94a3b8;text-align:center;padding-bottom:6px;">veya hesaba yatırın</div>
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:14px;">
                <tr>
                  <td style="padding:14px 16px 6px;font-family:Segoe UI,Arial,sans-serif;">
                    <div style="font-size:12px;color:#64748b;">Hesap sahibi</div>
                    <div style="font-size:13px;font-weight:700;line-height:1.4;color:#0f172a;margin-top:2px;">${escapeHtml(PAYMENT_ACCOUNT.name)}</div>
                  </td>
                </tr>
                <tr>
                  <td style="padding:8px 16px 4px;font-family:Segoe UI,Arial,sans-serif;">
                    <div style="font-size:12px;color:#64748b;">Halk Bank TL</div>
                    <div style="font-size:15px;font-weight:700;letter-spacing:0.02em;color:#1d4ed8;margin-top:2px;">${escapeHtml(PAYMENT_ACCOUNT.tl)}</div>
                  </td>
                </tr>
                <tr>
                  <td style="padding:8px 16px 14px;font-family:Segoe UI,Arial,sans-serif;">
                    <div style="font-size:12px;color:#64748b;">Halk Bank USD</div>
                    <div style="font-size:15px;font-weight:700;letter-spacing:0.02em;color:#1d4ed8;margin-top:2px;">${escapeHtml(PAYMENT_ACCOUNT.usd)}</div>
                  </td>
                </tr>
              </table>
            </td>
          </tr>`
              : ''
          }
          <tr>
            <td style="padding:6px 20px 16px;font-family:Segoe UI,Arial,sans-serif;font-size:12px;line-height:1.4;color:#64748b;">
              ${url ? 'Kartla ödeme Kuveyt Türk 3D Secure ile alınır. Kart bilgisi Microvise’de saklanmaz.<br>' : ''}
              Bu iletiyi Mic AI göndermiştir.<br>
              crm.microvise.net
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

async function nextInvoiceNumber() {
  const year = new Date().getFullYear();
  const result = await query(
    `
      select count(*)::int as count
      from public.yazilim_invoices
      where invoice_number like $1
    `,
    [`YZ-${year}-%`],
  );
  const seq = Number(result.rows[0]?.count || 0) + 1;
  return `YZ-${year}-${String(seq).padStart(4, '0')}`;
}

async function loadPayment(token) {
  const result = await query(
    `
      select p.*, i.customer_name, i.customer_email, i.customer_phone,
             i.description, i.invoice_number, i.status as invoice_status,
             i.grand_total, i.paid_amount, i.currency as invoice_currency,
             i.exchange_rate as invoice_exchange_rate
      from public.yazilim_pos_payments p
      join public.yazilim_invoices i on i.id = p.invoice_id
      where p.token = $1
      limit 1
    `,
    [token],
  );
  return result.rows[0] || null;
}

function paymentForm(payment, error, posMode = 'test') {
  const testNote =
    posMode === 'test'
      ? '<p class="muted">Test ortamı. Banka dokümanındaki test kartı kullanılır. Canlı tahsilat değildir.</p>'
      : '';
  return htmlPage(
    'Microvise Yazılım ödeme',
    `<div class="brand">Microvise Yazılım</div>
     <h1>Kart ile öde</h1>
     <div class="summary">
       <div>
         <div class="kicker">${escapeHtml(payment.invoice_number)}</div>
         <div class="who">${escapeHtml(payment.customer_name)}</div>
       </div>
       <div>${paymentAmountHtml(payment)}</div>
     </div>
     ${payment.description ? `<p class="desc">${escapeHtml(payment.description)}</p>` : ''}
     ${error ? `<p class="error">${escapeHtml(error)}</p>` : ''}
     ${testNote}
     <form method="post">
       <div class="field">
         <label>Kart üzerindeki isim</label>
         <input name="cardName" autocomplete="cc-name" placeholder="Ad Soyad" required>
       </div>
       <div class="field">
         <label>Kart numarası</label>
         <input name="cardNumber" inputmode="numeric" autocomplete="cc-number" placeholder="•••• •••• •••• ••••" required>
       </div>
       <div class="split">
         <div class="field">
           <label>Ay</label>
           <input name="cardMonth" inputmode="numeric" maxlength="2" placeholder="06" autocomplete="cc-exp-month" required>
         </div>
         <div class="field">
           <label>Yıl</label>
           <input name="cardYear" inputmode="numeric" maxlength="2" placeholder="28" autocomplete="cc-exp-year" required>
         </div>
         <div class="field">
           <label>CVV</label>
           <input name="cardCvv" inputmode="numeric" maxlength="4" autocomplete="cc-csc" placeholder="•••" required>
         </div>
       </div>
       <button type="submit">3D Secure ile öde</button>
     </form>
     <p class="muted">Kart bilgisi Kuveyt Türk’e gider, burada saklanmaz.</p>`,
  );
}

async function repriceOpenPayments() {
  const open = await query(
    `
      select p.*, i.currency as invoice_currency, i.exchange_rate as invoice_exchange_rate,
             i.grand_total, i.paid_amount
      from public.yazilim_pos_payments p
      join public.yazilim_invoices i on i.id = p.invoice_id
      where p.status in ('pending', 'failed')
    `,
  );
  for (const payment of open.rows) {
    await priceUnpaidPayment(payment);
  }
}

async function priceUnpaidPayment(payment) {
  if (!payment) return { payment };
  if (!['pending', 'failed'].includes(String(payment.status || ''))) return { payment };
  const charge = chargeForInvoice({
    currency: payment.invoice_currency,
    exchange_rate: payment.invoice_exchange_rate,
    grand_total: payment.grand_total,
    paid_amount: payment.paid_amount,
  });
  if (charge.error) return charge;
  const same =
    Number(payment.amount_minor) === charge.minor &&
    String(payment.currency || '').toUpperCase() === 'TRY' &&
    Number(payment.fx_amount || 0) === Number(charge.fxAmount || 0) &&
    String(payment.fx_currency || '') === String(charge.fxCurrency || '');
  if (same) return { payment };
  const updated = await query(
    `
      update public.yazilim_pos_payments
      set amount_minor = $2,
          currency = 'TRY',
          fx_amount = $3,
          fx_currency = $4,
          exchange_rate = $5
      where id = $1 and status in ('pending', 'failed')
      returning amount_minor, currency, fx_amount, fx_currency, exchange_rate, status
    `,
    [payment.id, charge.minor, charge.fxAmount, charge.fxCurrency, charge.rate],
  );
  if (!updated.rows[0]) return { payment };
  return { payment: { ...payment, ...updated.rows[0] } };
}

async function handlePublicPay(req, res, token) {
  let payment = await loadPayment(token);
  if (!payment) {
    sendHtml(res, 404, htmlPage('Ödeme yok', '<h1>Ödeme linki bulunamadı</h1>'));
    return;
  }
  payment = await refreshInvoiceRateForPayment(payment);
  const priced = await priceUnpaidPayment(payment);
  if (priced.error) {
    sendHtml(res, 200, htmlPage('Kur yok', `<h1>${escapeHtml(priced.error)}</h1>`));
    return;
  }
  payment = {
    ...priced.payment,
    invoice_exchange_rate: payment.invoice_exchange_rate,
    rate_source: payment.rate_source,
  };
  if (payment.status === 'paid') {
    sendHtml(
      res,
      200,
      htmlPage('Ödendi', `<h1>Ödeme alınmış</h1><p>${escapeHtml(payment.invoice_number)} tahsil edildi.</p>`),
    );
    return;
  }
  const posConfig = await loadKuveytConfig(query);
  if (req.method === 'GET') {
    sendHtml(res, 200, paymentForm(payment, '', posConfig.mode));
    return;
  }
  if (req.method !== 'POST') {
    sendHtml(res, 405, htmlPage('Hata', '<h1>Bu istek desteklenmiyor</h1>'));
    return;
  }
  const configError = kuveytConfigError(posConfig);
  if (configError) {
    sendHtml(res, 200, paymentForm(payment, configError, posConfig.mode));
    return;
  }
  const body = await readBody(req);
  const cardNumber = String(body.cardNumber || '').replace(/\D/g, '');
  const cardMonth = String(body.cardMonth || '').replace(/\D/g, '').padStart(2, '0').slice(-2);
  const cardYear = String(body.cardYear || '').replace(/\D/g, '').slice(-2);
  const cardCvv = String(body.cardCvv || '').replace(/\D/g, '');
  const cardName = String(body.cardName || '').trim();
  if (cardNumber.length < 15 || cardMonth.length !== 2 || cardYear.length !== 2 || cardCvv.length < 3 || !cardName) {
    sendHtml(res, 200, paymentForm(payment, 'Kart bilgisi eksik.', posConfig.mode));
    return;
  }
  const base = publicBaseUrl(req);
  const okUrl = `${base}/api/yazilim?action=ok&token=${encodeURIComponent(token)}`;
  const failUrl = `${base}/api/yazilim?action=fail&token=${encodeURIComponent(token)}`;
  const config = posConfig;
  const xml = buildPayXml({
    config,
    okUrl,
    failUrl,
    amountMinor: payment.amount_minor,
    merchantOrderId: payment.merchant_order_id,
    currency: payment.currency,
    clientIp: clientIp(req),
    card: {
      number: cardNumber,
      month: cardMonth,
      year: cardYear,
      cvv: cardCvv,
      name: cardName,
    },
    holder: {
      email: payment.customer_email,
      phone: payment.customer_phone,
      city: 'İstanbul',
      address: 'Merkez',
    },
  });
  let bankHtml = '';
  try {
    bankHtml = await postXml(config.payUrl, xml);
  } catch (error) {
    await query(
      `update public.yazilim_pos_payments set bank_request_xml = $2, bank_response_xml = $3 where id = $1`,
      [payment.id, redactBankXml(xml), redactBankXml(error.message)],
    );
    sendHtml(res, 200, paymentForm(payment, 'Banka bağlantısı kurulamadı. Biraz sonra yeniden deneyin.', posConfig.mode));
    return;
  }
  await query(
    `update public.yazilim_pos_payments set bank_request_xml = $2, bank_response_xml = $3 where id = $1`,
    [payment.id, redactBankXml(xml), redactBankXml(bankHtml)],
  );
  await query(
    `update public.yazilim_pos_payments set status = 'awaiting_3d' where id = $1 and status <> 'paid'`,
    [payment.id],
  );
  sendHtml(res, 200, bankHtml || htmlPage('Banka yanıtı yok', '<h1>Kuveyt Türk yanıt vermedi</h1>'));
}

function refundPasswordOk(value) {
  const given = Buffer.from(String(value || ''));
  const expected = Buffer.from('9494');
  if (given.length !== expected.length) return false;
  return crypto.timingSafeEqual(given, expected);
}

function istanbulDay(value) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Europe/Istanbul',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(date);
}

function bankText(value) {
  return String(value || '')
    .replace(/\+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function formField(html, name) {
  const source = String(html || '');
  const patterns = [
    new RegExp(`name=["']${name}["'][^>]*value=["']([^"']*)["']`, 'i'),
    new RegExp(`value=["']([^"']*)["'][^>]*name=["']${name}["']`, 'i'),
  ];
  for (const pattern of patterns) {
    const match = source.match(pattern);
    if (match) return bankText(match[1]);
  }
  return '';
}

function redactBankXml(value) {
  return String(value || '')
    .replace(/<HashData>[\s\S]*?<\/HashData>/gi, '<HashData>[gizli]</HashData>')
    .replace(/<CardNumber>[\s\S]*?<\/CardNumber>/gi, '<CardNumber>[kart]</CardNumber>')
    .replace(/<CardCVV2>[\s\S]*?<\/CardCVV2>/gi, '<CardCVV2>[gizli]</CardCVV2>')
    .replace(/<Password>[\s\S]*?<\/Password>/gi, '<Password>[gizli]</Password>')
    .slice(0, 12000);
}

function bankPlain(value) {
  return String(value || '')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<HashData>[\s\S]*?<\/HashData>/gi, ' ')
    .replace(/<CardNumber>[\s\S]*?<\/CardNumber>/gi, ' ')
    .replace(/<CardCVV2>[\s\S]*?<\/CardCVV2>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/\b\d{13,19}\b/g, '[kart]')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 700);
}

async function markFailed(payment, code, message) {
  await query(
    `
      update public.yazilim_pos_payments
      set status = 'failed', response_code = $2, response_message = $3
      where id = $1 and status <> 'paid'
    `,
    [payment.id, code || '', String(message || '').slice(0, 400)],
  );
}

async function markPaid(payment, result) {
  const updated = await query(
    `
      update public.yazilim_pos_payments
      set status = 'paid',
          order_id = $2,
          provision_number = $3,
          rrn = $4,
          stan = $5,
          response_code = $6,
          response_message = $7,
          paid_at = now()
      where id = $1 and status <> 'paid'
      returning id
    `,
    [
      payment.id,
      result.orderId,
      result.provisionNumber,
      result.rrn,
      result.stan,
      result.code,
      result.message,
    ],
  );
  if (!updated.rows.length) return { applied: false, closed: false };
  const fresh = await query(
    `select paid_amount, grand_total from public.yazilim_invoices where id = $1`,
    [payment.invoice_id],
  );
  const current = fresh.rows[0] || {};
  const paid = Number(current.paid_amount || 0) + invoiceCredit(payment);
  const total = Number(current.grand_total || 0);
  const status = paid + 0.009 >= total ? 'paid' : 'partial';
  await query(
    `
      update public.yazilim_invoices
      set paid_amount = $2, status = $3
      where id = $1
    `,
    [payment.invoice_id, paid.toFixed(2), status],
  );
  try {
    await recordPosCollection(payment);
  } catch (error) {
    console.error('Kasa tahsilatı', error && error.message ? error.message : error);
  }
  if (status === 'paid') {
    try {
      const sendMode = await loadLogoSendMode();
      if (sendMode === 'auto') await syncPaidInvoice(payment.invoice_id);
    } catch (error) {
      console.error('Logo aktarımı', error && error.message ? error.message : error);
    }
  }
  return { applied: true, closed: status === 'paid' };
}

function receiptPage(payment, closed) {
  const fx = payment.fx_currency && Number(payment.fx_amount || 0) > 0;
  const amount = escapeHtml(
    fx ? moneyLabel(payment.fx_amount, payment.fx_currency) : moneyLabel(payment.amount_minor / 100, 'TL'),
  );
  const tryLine = fx
    ? `<div class="try">${escapeHtml(moneyLabel(payment.amount_minor / 100, 'TL'))}</div>`
    : '';
  const spoken = escapeHtml(chargeLabel(payment));
  const number = escapeHtml(payment.invoice_number);
  const customer = escapeHtml(payment.customer_name || '');
  const sentence = closed
    ? `${spoken} tutarındaki ${number} numaralı fatura kapanmıştır.`
    : `${spoken} tutarındaki ${number} numaralı faturaya tahsilat işlenmiştir.`;
  const state = closed ? 'Fatura kapandı' : 'Tahsilat işlendi';
  return `<!doctype html>
<html lang="tr">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Ödeme alındı</title>
  <style>
    *{box-sizing:border-box}
    body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:24px 16px;font-family:"Segoe UI",system-ui,sans-serif;background:#f4f6f9;color:#0f172a}
    .card{width:min(440px,100%);background:#fff;border:1px solid #e2e8f0;border-radius:16px;box-shadow:0 18px 40px rgba(15,23,42,.06);overflow:hidden}
    .top{padding:28px 28px 22px;text-align:center}
    .mark{width:56px;height:56px;margin:0 auto 16px;border-radius:50%;background:#ecfdf5;color:#059669;display:flex;align-items:center;justify-content:center}
    h1{margin:0;font-size:22px;font-weight:650;letter-spacing:-.03em}
    .who{margin:6px 0 0;color:#64748b;font-size:13px}
    .amount{margin:18px 0 0;font-size:34px;font-weight:700;letter-spacing:-.04em}
    .try{margin-top:4px;color:#475569;font-size:16px;font-weight:650}
    .chip{display:inline-block;margin-top:10px;padding:4px 10px;border-radius:999px;background:#f8fafc;border:1px solid #e2e8f0;color:#475569;font-size:12px;font-weight:650}
    .note{margin:0;padding:16px 28px 22px;border-top:1px solid #eef2f7;color:#334155;font-size:15px;line-height:1.5}
    .foot{padding:0 28px 22px;color:#94a3b8;font-size:12px}
  </style>
</head>
<body>
  <article class="card">
    <div class="top">
      <div class="mark" aria-hidden="true">
        <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>
      </div>
      <h1>Ödeme alındı</h1>
      ${customer ? `<p class="who">${customer}</p>` : ''}
      <div class="amount">${amount}</div>
      ${tryLine}
      <div class="chip">${state} · ${number}</div>
    </div>
    <p class="note">${sentence}</p>
    <div class="foot">Microvise Yazılım · Kuveyt Türk 3D Secure</div>
  </article>
</body>
</html>`;
}

async function handleCallback(req, res, token, failed) {
  const payment = await loadPayment(token);
  if (!payment) {
    sendHtml(res, 404, htmlPage('Ödeme yok', '<h1>Ödeme bulunamadı</h1>'));
    return;
  }
  if (payment.status === 'paid') {
    sendHtml(res, 200, receiptPage(payment, payment.invoice_status === 'paid'));
    return;
  }
  const body = req.method === 'POST' ? await readBody(req) : {};
  let raw = String(body.AuthenticationResponse || '');
  try {
    raw = decodeURIComponent(raw);
  } catch (_) {}
  if (raw) {
    await query(
      `update public.yazilim_pos_payments set bank_response_xml = $2 where id = $1`,
      [payment.id, redactBankXml(raw)],
    );
  }
  const code = xmlTag(raw, 'ResponseCode');
  const message = bankText(xmlTag(raw, 'ResponseMessage'));
  const md = xmlTag(raw, 'MD');
  const bankAmount = xmlTag(raw, 'Amount');
  if (failed || code !== '00' || !md) {
    await markFailed(payment, code, message || 'Kart doğrulanamadı');
    sendHtml(
      res,
      200,
      htmlPage('Ödeme olmadı', `<h1>Ödeme tamamlanmadı</h1><p>${escapeHtml(message || 'Kart doğrulanamadı')}</p>`),
    );
    return;
  }
  if (bankAmount && String(bankAmount) !== String(payment.amount_minor)) {
    await markFailed(payment, 'amount', 'Banka tutarı fatura tutarıyla uyuşmuyor');
    sendHtml(res, 200, htmlPage('Tutar uyuşmuyor', '<h1>Ödeme tutarı uyuşmadığı için alınmadı</h1>'));
    return;
  }
  const config = await loadKuveytConfig(query);
  const configError = kuveytConfigError(config);
  if (configError) {
    await markFailed(payment, 'config', configError);
    sendHtml(res, 200, htmlPage('Ayar eksik', `<h1>${escapeHtml(configError)}</h1>`));
    return;
  }
  const xml = buildProvisionXml({
    config,
    amountMinor: payment.amount_minor,
    merchantOrderId: xmlTag(raw, 'MerchantOrderId') || payment.merchant_order_id,
    currency: payment.currency,
    md,
    merchantId: xmlTag(raw, 'MerchantId'),
    customerId: xmlTag(raw, 'CustomerId'),
    currencyCodeValue: xmlTag(raw, 'CurrencyCode'),
    amount: bankAmount,
  });
  let provision = '';
  try {
    provision = await postXml(config.provisionUrl, xml);
  } catch (error) {
    await markFailed(payment, 'relay', 'Banka bağlantısı kurulamadı');
    sendHtml(res, 200, htmlPage('Banka bağlantısı yok', '<h1>Ödeme onayı bankaya ulaşmadı</h1>'));
    return;
  }
  const provisionCode = xmlTag(provision, 'ResponseCode');
  const provisionMessage = bankText(xmlTag(provision, 'ResponseMessage'));
  if (provisionCode !== '00') {
    await markFailed(payment, provisionCode, provisionMessage || 'Provizyon alınamadı');
    sendHtml(
      res,
      200,
      htmlPage('Provizyon yok', `<h1>Ödeme onaylanmadı</h1><p>${escapeHtml(provisionMessage || '')}</p>`),
    );
    return;
  }
  const paid = await markPaid(payment, {
    orderId: xmlTag(provision, 'OrderId'),
    provisionNumber: xmlTag(provision, 'ProvisionNumber'),
    rrn: xmlTag(provision, 'RRN'),
    stan: xmlTag(provision, 'Stan'),
    code: provisionCode,
    message: provisionMessage,
  });
  sendHtml(res, 200, receiptPage(payment, Boolean(paid && paid.closed)));
}

async function handleCrm(req, res) {
  const user = await getAuthenticatedUser(req);
  if (!user) return unauthorized(req, res);
  if (!hasPageAccess(user, 'e_fatura') && !hasPageAccess(user, 'faturalama')) {
    return forbidden(req, res, 'Microvise Yazılım faturaları için yetki yok.');
  }
  const params = getQuery(req);
  const action = String(params.action || '').trim();
  const posConfig = await loadKuveytConfig(query);
  if (req.method === 'GET') {
    const view = String(params.view || 'fatura');
    if (view === 'settings') {
      const settings = await loadYazilimPosSettingsMasked();
      return ok(req, res, { settings, mode: posConfig.mode });
    }
    if (view === 'customer_balance') {
      const customerId = String(params.customerId || '').trim();
      const openTotal = await yazilimCustomerOpenBalance(customerId);
      return ok(req, res, { customerId, openTotal });
    }
    if (view === 'gider') {
      const expenses = await listExpenses();
      return ok(req, res, { expenses, accounts: await listAccounts(), services: SERVICE_NAMES });
    }
    if (view === 'gider_detail') {
      const expense = await loadExpense(String(params.id || '').trim());
      if (!expense) return badRequest(req, res, 'Gider bulunamadı.');
      return ok(req, res, { expense, accounts: await listAccounts(), services: SERVICE_NAMES });
    }
    if (view === 'gider_meta') {
      return ok(req, res, { accounts: await listAccounts(), services: SERVICE_NAMES });
    }
    if (view === 'gider_rapor') {
      const report = await expenseReport(params.from || null, params.to || null);
      return ok(req, res, { report });
    }
    if (view === 'gider_receipt') {
      const receipt = await loadExpenseReceipt(String(params.id || '').trim());
      if (!receipt) return badRequest(req, res, 'Fiş görseli bulunamadı.');
      return ok(req, res, { receipt });
    }
    if (view === 'gider_aylik') {
      try {
        const expenses = await listMonthExpenses(params.month || '');
        return ok(req, res, { month: String(params.month || '').trim(), expenses });
      } catch (error) {
        return badRequest(req, res, error.message || 'Aylık giderler alınamadı.');
      }
    }
    if (view === 'para') {
      return ok(req, res, {
        accounts: await listMoneyAccounts(),
        movements: await listMovements(params.accountId || null),
      });
    }
    if (view === 'stok') {
      return ok(req, res, {
        items: await listCatalog(params.kind || null),
        moves: await listStockMoves(),
      });
    }
    if (view === 'e_fatura') {
      const config = logoConfig();
      return ok(req, res, {
        invoices: await listEinvoices(),
        logo: {
          configured: Boolean(config),
          mode: !config ? 'yok' : /test/i.test(config.baseUrl) ? 'test' : 'canli',
          sendMode: await loadLogoSendMode(),
        },
      });
    }
    if (view === 'resmi' || view === 'aylik_rapor') {
      const now = new Date();
      const year = Number(params.year || now.getFullYear());
      const month = Number(params.month || now.getMonth() + 1);
      const period = `${year}-${String(month).padStart(2, '0')}`;
      await ensureOfficialMonth(year, month);
      if (view === 'aylik_rapor') {
        return ok(req, res, { report: await monthlyReport(year, month) });
      }
      return ok(req, res, {
        period,
        official: await listOfficial(period),
        payroll: await listPayroll(period),
        accounts: await listMoneyAccounts(),
      });
    }
    if (view === 'invoice') {
      const invoiceId = String(params.id || '').trim();
      const detail = await loadYazilimInvoiceDetail(invoiceId);
      if (!detail) return badRequest(req, res, 'Fatura bulunamadı.');
      return ok(req, res, { invoice: detail, mode: posConfig.mode });
    }
    if (view === 'sanal_pos' || view === 'tahsilat') {
      const statuses = view === 'tahsilat'
        ? ['paid']
        : ['pending', 'awaiting_3d', 'failed', 'cancelled', 'paid', 'refunded'];
      if (view === 'sanal_pos') await repriceOpenPayments();
      const result = await query(
        `
          select p.id, p.invoice_id, p.token, p.status, p.amount_minor, p.currency,
                 p.fx_amount, p.fx_currency,
                 p.response_message, p.created_at, p.paid_at, p.reminded_at,
                 p.provision_number,
                 i.invoice_number, i.customer_name, i.customer_email, i.description
          from public.yazilim_pos_payments p
          join public.yazilim_invoices i on i.id = p.invoice_id
          where p.status = any($1::text[])
          order by coalesce(p.paid_at, p.created_at) desc
          limit 200
        `,
        [statuses],
      );
      return ok(req, res, { payments: result.rows, mode: posConfig.mode });
    }
    const onlyOpen = view === 'acik';
    const onlyPassive = view === 'pasif';
    const result = await query(
      `
        select
          id, customer_id, customer_name, customer_email, customer_phone, invoice_number,
          description, currency, exchange_rate, grand_total, paid_amount, status, created_at, invoice_date,
          is_active, list_note, list_note_color, mail_sent_at, external_invoice_number, external_pdf_name,
          (external_pdf is not null) as has_external_pdf,
          logo_invoice_id, logo_invoice_number, logo_status, logo_error
        from public.yazilim_invoices
        where ($2::boolean = true or is_active = true)
          and ($2::boolean = false or is_active = false)
          and ($1::boolean = false or (status in ('open', 'partial') and grand_total - paid_amount > 0.009))
        order by created_at desc
        limit 200
      `,
      [onlyOpen, onlyPassive],
    );
    return ok(req, res, { invoices: result.rows, mode: posConfig.mode });
  }
  if (req.method !== 'POST') return badRequest(req, res, 'İstek desteklenmiyor.');
  const body = await readBody(req);
  if (action === 'settings') {
    const mode =
      String(body.mode || 'test').trim().toLowerCase() === 'live' ? 'live' : 'test';
    const kuveytCustomerId = String(
      body.kuveytCustomerId || body.customerId || '',
    ).replace(/\D/g, '');
    const merchantId = storedMerchantId(body.merchantId);
    if (!kuveytCustomerId || !merchantId) {
      return badRequest(
        req,
        res,
        'CustomerId rakam olmalı. MerchantId rakam olmalı; başına v eklenebilir.',
      );
    }
    const userName = String(body.userName || body.username || '').trim();
    const passwordRaw = body.password;
    const existing = await query(
      `select id, password from public.yazilim_pos_settings order by updated_at desc limit 1`,
    );
    const keepPassword = isPasswordMask(passwordRaw);
    const password = keepPassword
      ? existing.rows[0]?.password || ''
      : String(passwordRaw);
    if (existing.rows[0]) {
      await query(
        `
          update public.yazilim_pos_settings
          set mode = $2,
              kuveyt_customer_id = $3,
              merchant_id = $4,
              user_name = $5,
              password = coalesce(nullif($6, ''), password),
              updated_by = $7,
              updated_at = now()
          where id = $1
        `,
        [
          existing.rows[0].id,
          mode,
          kuveytCustomerId,
          merchantId,
          userName,
          keepPassword ? '' : password,
          user.id,
        ],
      );
    } else {
      await query(
        `
          insert into public.yazilim_pos_settings
            (mode, kuveyt_customer_id, merchant_id, user_name, password, updated_by)
          values ($1, $2, $3, $4, $5, $6)
        `,
        [mode, kuveytCustomerId, merchantId, userName, password, user.id],
      );
    }
    const settings = await loadYazilimPosSettingsMasked();
    const freshConfig = await loadKuveytConfig(query);
    return ok(req, res, { settings, mode: freshConfig.mode });
  }
  if (action === 'pos_test') {
    const config = posConfig;
    const sent = {
      mode: config.mode,
      customerId: config.customerId,
      merchantId: config.merchantId,
      userName: config.userName,
      passwordLength: String(config.password || '').length,
      url: config.payUrl,
    };
    const configError = kuveytConfigError(config);
    if (configError) {
      return ok(req, res, { ok: false, sent, log: configError });
    }
    const base = publicBaseUrl(req);
    const xml = buildPayXml({
      config,
      okUrl: `${base}/api/yazilim?action=ok&token=test`,
      failUrl: `${base}/api/yazilim?action=fail&token=test`,
      amountMinor: 100,
      merchantOrderId: `YZTEST${Date.now().toString(36).toUpperCase()}`,
      currency: 'TRY',
      clientIp: '127.0.0.1',
      holder: {
        email: 'odeme@microvise.net',
        phone: '5338519494',
        city: 'İstanbul',
        address: 'Merkez',
      },
      card: {
        number: '0000000000000000',
        month: '12',
        year: '30',
        cvv: '000',
        name: 'TEST',
      },
    });
    let status = 0;
    let bodyText = '';
    try {
      bodyText = await postXml(config.payUrl, xml);
      status = 200;
    } catch (error) {
      return ok(req, res, {
        ok: false,
        sent,
        log: [
          `Ortam: ${sent.mode}`,
          `CustomerId: ${sent.customerId}`,
          `MerchantId: ${sent.merchantId}`,
          `UserName: ${sent.userName}`,
          `Şifre uzunluğu: ${sent.passwordLength}`,
          `Banka bağlantısı kurulamadı: ${error.message}`,
        ].join('\n'),
      });
    }
    const code =
      bankText(xmlTag(bodyText, 'ResponseCode')) || formField(bodyText, 'ResponseCode');
    const message =
      bankText(xmlTag(bodyText, 'ResponseMessage')) ||
      formField(bodyText, 'ResponseMessage');
    const plain = bankPlain(bodyText);
    const postsToFail = /action=fail/i.test(bodyText);
    const acceptedForm =
      !code &&
      !postsToFail &&
      /<form[\s>]/i.test(bodyText) &&
      status >= 200 &&
      status < 400;
    const lines = [
      `Ortam: ${sent.mode}`,
      `CustomerId: ${sent.customerId}`,
      `MerchantId: ${sent.merchantId}`,
      `UserName: ${sent.userName}`,
      `Şifre uzunluğu: ${sent.passwordLength}`,
      `HTTP: ${status}`,
      code ? `ResponseCode: ${code}` : '',
      message ? `ResponseMessage: ${message}` : '',
      acceptedForm ? 'Banka 3D formu döndü. Kullanıcı ve mağaza kabul edildi.' : '',
      postsToFail && !acceptedForm
        ? 'Bu yanıt 3D ekranı değil. Banka hatayı ödeme sayfasının fail adresine postalıyor.'
        : '',
      !code && !message && plain ? `Banka metni: ${plain}` : '',
    ].filter(Boolean);
    return ok(req, res, {
      ok: code === '00' || acceptedForm,
      sent,
      code,
      message,
      log: lines.join('\n'),
    });
  }
  if (action === 'deactivate' || action === 'activate') {
    const invoiceId = String(body.invoiceId || body.id || '').trim();
    if (!invoiceId) return badRequest(req, res, 'Fatura yok.');
    const active = action === 'activate';
    const updated = await query(
      `
        update public.yazilim_invoices
        set is_active = $2
        where id = $1
        returning id, invoice_number, is_active
      `,
      [invoiceId, active],
    );
    if (!updated.rows.length) return badRequest(req, res, 'Fatura bulunamadı.');
    if (!active) {
      await query(
        `
          update public.yazilim_pos_payments
          set status = 'cancelled'
          where invoice_id = $1 and status in ('pending', 'awaiting_3d', 'failed')
        `,
        [invoiceId],
      );
    }
    return ok(req, res, { invoice: updated.rows[0] });
  }
  if (action === 'purge') {
    const invoiceId = String(body.invoiceId || body.id || '').trim();
    if (!invoiceId) return badRequest(req, res, 'Fatura yok.');
    const found = await query(
      `select id, is_active, paid_amount from public.yazilim_invoices where id = $1`,
      [invoiceId],
    );
    const invoice = found.rows[0];
    if (!invoice) return badRequest(req, res, 'Fatura bulunamadı.');
    if (invoice.is_active) return badRequest(req, res, 'Önce faturayı pasife alın.');
    if (Number(invoice.paid_amount || 0) > 0.009) {
      return badRequest(req, res, 'Tahsilatı duran fatura silinemez.');
    }
    const paid = await query(
      `
        select id from public.yazilim_pos_payments
        where invoice_id = $1 and status = 'paid'
        limit 1
      `,
      [invoiceId],
    );
    if (paid.rows.length) return badRequest(req, res, 'Kart tahsilatı duran fatura silinemez.');
    await query(`delete from public.yazilim_pos_payments where invoice_id = $1`, [invoiceId]);
    await query(`delete from public.yazilim_invoice_items where invoice_id = $1`, [invoiceId]);
    await query(`delete from public.yazilim_invoices where id = $1 and is_active = false`, [invoiceId]);
    return ok(req, res, { ok: true });
  }
  if (action === 'save') {
    const invoiceId = String(body.id || body.invoiceId || '').trim();
    const customerId = String(body.customer_id || body.customerId || '').trim();
    const status = String(body.status || 'open').trim() === 'draft' ? 'draft' : 'open';
    const currency = String(body.currency || 'TRY').trim().toUpperCase() || 'TRY';
    const exchangeRate = num(body.exchange_rate ?? body.exchangeRate, 1);
    const pricesIncludeVat =
      body.prices_include_vat === true ||
      String(body.prices_include_vat) === 'true' ||
      body.pricesIncludeVat === true;
    const invoiceDate = String(body.invoice_date || body.invoiceDate || '').slice(0, 10);
    const dueDateRaw = String(body.due_date || body.dueDate || '').slice(0, 10);
    const notes = String(body.notes || '').trim();
    const parsed = parseYazilimLineItems(body.items || body.rows, pricesIncludeVat);
    if (!customerId) return badRequest(req, res, 'Cari seçin.');
    if (!parsed.rows.length) return badRequest(req, res, 'En az bir kalem gerekli.');
    if (parsed.grandTotal <= 0) return badRequest(req, res, 'Fatura tutarı geçersiz.');
    const customer = await loadCustomerContact(customerId);
    if (!customer) return badRequest(req, res, 'Cari bulunamadı.');
    const submittedEmail = String(body.customer_email || body.customerEmail || '').trim();
    const email = submittedEmail || String(customer.email || '').trim();
    if (!email.includes('@') || email.startsWith('@') || email.endsWith('@') || /\s/.test(email)) {
      return badRequest(req, res, 'Geçerli bir e-posta gerekli.');
    }
    const phone = String(customer.phone || '').trim();
    const storedEmail = String(customer.email || '').trim();
    if (email.toLowerCase() !== storedEmail.toLowerCase()) {
      await query(`update public.customers set email = $2 where id = $1`, [
        customer.id,
        email,
      ]);
    }
    if (invoiceId) {
      const current = await loadYazilimInvoice(invoiceId, false);
      if (!current) return badRequest(req, res, 'Fatura bulunamadı.');
      if (Number(current.paid_amount || 0) > 0.009) {
        return badRequest(req, res, 'Tahsilatı olan Yazılım faturası düzenlenemez.');
      }
    }
    const description =
      parsed.rows.map((row) => row.description).filter(Boolean).slice(0, 3).join(' · ') ||
      notes ||
      'Yazılım faturası';
    const invoiceNumber = invoiceId
      ? (
          await query(`select invoice_number from public.yazilim_invoices where id = $1`, [
            invoiceId,
          ])
        ).rows[0]?.invoice_number
      : await nextInvoiceNumber();
    if (!invoiceNumber) return badRequest(req, res, 'Fatura numarası üretilemedi.');
    let savedId = invoiceId;
    if (invoiceId) {
      await query(
        `
          update public.yazilim_invoices
          set customer_id = $2,
              customer_name = $3,
              customer_email = $4,
              customer_phone = $5,
              description = $6,
              currency = $7,
              exchange_rate = $8,
              prices_include_vat = $9,
              subtotal = $10,
              tax_total = $11,
              discount_total = $12,
              grand_total = $13,
              status = $14,
              invoice_date = coalesce(nullif($15, '')::date, current_date),
              due_date = nullif($16, '')::date,
              notes = nullif($17, '')
          where id = $1 and is_active = true
        `,
        [
          invoiceId,
          customerId,
          customer.name,
          email || null,
          phone || null,
          description,
          currency,
          currency === 'TRY' ? 1 : exchangeRate,
          pricesIncludeVat,
          parsed.subtotal,
          parsed.taxTotal,
          parsed.discountTotal,
          parsed.grandTotal,
          status,
          invoiceDate,
          dueDateRaw,
          notes,
        ],
      );
      await query(`delete from public.yazilim_invoice_items where invoice_id = $1`, [
        invoiceId,
      ]);
    } else {
      const inserted = await query(
        `
          insert into public.yazilim_invoices (
            customer_id, customer_name, customer_email, customer_phone,
            invoice_number, description, currency, exchange_rate, prices_include_vat,
            subtotal, tax_total, discount_total, grand_total, status,
            invoice_date, due_date, notes
          ) values (
            $1, $2, $3, $4, $5, $6, $7, $8, $9,
            $10, $11, $12, $13, $14,
            coalesce(nullif($15, '')::date, current_date), nullif($16, '')::date, nullif($17, '')
          )
          returning id
        `,
        [
          customerId,
          customer.name,
          email || null,
          phone || null,
          invoiceNumber,
          description,
          currency,
          currency === 'TRY' ? 1 : exchangeRate,
          pricesIncludeVat,
          parsed.subtotal,
          parsed.taxTotal,
          parsed.discountTotal,
          parsed.grandTotal,
          status,
          invoiceDate,
          dueDateRaw,
          notes,
        ],
      );
      savedId = inserted.rows[0]?.id;
    }
    for (const row of parsed.rows) {
      await query(
        `
          insert into public.yazilim_invoice_items (
            invoice_id, product_id, description, notes, quantity, unit,
            unit_price, tax_rate, tax_amount, discount_rate, discount_amount,
            line_total, sort_order
          ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
        `,
        [
          savedId,
          row.product_id || null,
          row.description,
          row.notes,
          row.quantity,
          row.unit,
          row.unit_price,
          row.tax_rate,
          row.tax_amount,
          row.discount_rate,
          row.discount_amount,
          row.line_total,
          row.sort_order,
        ],
      );
    }
    const detail = await loadYazilimInvoiceDetail(savedId);
    return ok(req, res, { invoice: detail });
  }
  if (action === 'copy') {
    const sourceId = String(body.invoiceId || body.id || '').trim();
    const source = await loadYazilimInvoiceDetail(sourceId);
    if (!source) return badRequest(req, res, 'Kopyalanacak fatura bulunamadı.');
    const invoiceNumber = await nextInvoiceNumber();
    const inserted = await query(
      `
        insert into public.yazilim_invoices (
          customer_id, customer_name, customer_email, customer_phone,
          invoice_number, description, currency, exchange_rate, prices_include_vat,
          subtotal, tax_total, discount_total, grand_total, status,
          invoice_date, due_date, notes
        )
        select
          customer_id, customer_name, customer_email, customer_phone,
          $2, description, currency, exchange_rate, prices_include_vat,
          subtotal, tax_total, discount_total, grand_total, 'open',
          current_date, due_date, notes
        from public.yazilim_invoices
        where id = $1
        returning id
      `,
      [sourceId, invoiceNumber],
    );
    const newId = inserted.rows[0]?.id;
    if (!newId) return badRequest(req, res, 'Kopya oluşturulamadı.');
    await query(
      `
        insert into public.yazilim_invoice_items (
          invoice_id, product_id, description, notes, quantity, unit,
          unit_price, tax_rate, tax_amount, discount_rate, discount_amount,
          line_total, sort_order
        )
        select
          $2, product_id, description, notes, quantity, unit,
          unit_price, tax_rate, tax_amount, discount_rate, discount_amount,
          line_total, sort_order
        from public.yazilim_invoice_items
        where invoice_id = $1
      `,
      [sourceId, newId],
    );
    const detail = await loadYazilimInvoiceDetail(newId);
    return ok(req, res, { invoice: detail });
  }
  if (action === 'create') {
    const name = String(body.customerName || '').trim();
    const email = String(body.email || '').trim();
    const phone = String(body.phone || '').trim();
    const description = String(body.description || '').trim();
    const amount = Number(String(body.amount || '').replace(',', '.'));
    if (!name) return badRequest(req, res, 'Cari adı gerekli.');
    if (!email) return badRequest(req, res, '3D Secure için e-posta gerekli.');
    if (!Number.isFinite(amount) || amount <= 0) return badRequest(req, res, 'Tutar gerekli.');
    const invoiceNumber = await nextInvoiceNumber();
    const inserted = await query(
      `
        insert into public.yazilim_invoices
          (customer_name, customer_email, customer_phone, invoice_number, description, grand_total)
        values ($1, $2, $3, $4, $5, $6)
        returning *
      `,
      [name, email, phone, invoiceNumber, description, amount.toFixed(2)],
    );
    return ok(req, res, { invoice: inserted.rows[0] });
  }
  if (action === 'cancel_payment') {
    const paymentId = String(body.paymentId || body.id || '').trim();
    if (!paymentId) return badRequest(req, res, 'Ödeme kaydı yok.');
    const updated = await query(
      `
        update public.yazilim_pos_payments
        set status = 'cancelled'
        where id = $1 and status in ('pending', 'awaiting_3d', 'failed')
        returning id, status
      `,
      [paymentId],
    );
    if (!updated.rows.length) {
      return badRequest(req, res, 'Tahsil edilmiş ödeme listeden çıkarılamaz.');
    }
    return ok(req, res, { ok: true });
  }
  if (action === 'refund_payment') {
    const paymentId = String(body.paymentId || body.id || '').trim();
    if (!paymentId) return badRequest(req, res, 'Ödeme kaydı yok.');
    if (!refundPasswordOk(body.password)) return badRequest(req, res, 'Şifre yanlış.');
    const found = await query(
      `
        select p.*, i.grand_total, i.paid_amount, i.invoice_number
        from public.yazilim_pos_payments p
        join public.yazilim_invoices i on i.id = p.invoice_id
        where p.id = $1
      `,
      [paymentId],
    );
    const payment = found.rows[0];
    if (!payment) return badRequest(req, res, 'Ödeme kaydı yok.');
    if (payment.status === 'refunded') return badRequest(req, res, 'Bu ödeme zaten iptal edilmiş.');
    if (payment.status !== 'paid') return badRequest(req, res, 'Yalnız tahsil edilmiş ödeme iptal edilir.');
    if (!payment.order_id || !payment.provision_number || !payment.rrn || !payment.stan) {
      return badRequest(req, res, 'Banka iptal numaraları eksik. Bu ödeme buradan iptal edilemez.');
    }
    const config = await loadKuveytConfig(query);
    const configError = kuveytConfigError(config);
    if (configError) return badRequest(req, res, configError);
    const bankCustomerId = xmlTagAny(payment.bank_response_xml, 'CustomerId') || config.customerId;
    const bankMerchantId = xmlTagAny(payment.bank_response_xml, 'MerchantId') || config.merchantId;
    const sameDay = istanbulDay(payment.paid_at) === istanbulDay(new Date());
    const kinds = sameDay ? ['SaleReversal', 'DrawBack'] : ['DrawBack'];
    let last = { code: '', message: 'Banka iptali yanıt vermedi.' };
    let usedKind = kinds[0];
    for (const kind of kinds) {
      usedKind = kind;
      const soap = buildReversalSoap({
        config,
        kind,
        merchantId: bankMerchantId,
        customerId: bankCustomerId,
        merchantOrderId: payment.merchant_order_id,
        orderId: payment.order_id,
        amountMinor: payment.amount_minor,
        currency: payment.currency,
        provisionNumber: payment.provision_number,
        rrn: payment.rrn,
        stan: payment.stan,
      });
      let raw = '';
      try {
        raw = await postReversal(config, kind, soap);
      } catch (error) {
        const detail = String(error && error.message ? error.message : error);
        if (/yanıtı 400/.test(detail)) {
          return badRequest(
            req,
            res,
            'Ofis bilgisayarındaki program iptali henüz geçirmiyor. Masaüstündeki KuveytIletici klasörünü o bilgisayara kopyalayıp Kur.bat dosyasını yönetici olarak çalıştırın.',
          );
        }
        return badRequest(req, res, 'İptal bankaya ulaşmadı. Ofis bilgisayarı açık olmalı.');
      }
      const stored = redactBankXml(raw) || '(bos yanit)';
      await query(
        `update public.yazilim_pos_payments set reversal_xml = $2 where id = $1`,
        [payment.id, stored],
      );
      last = reversalResult(raw);
      if (!last.message && !last.code) last.message = 'Banka iptal yanıtı boş geldi.';
      if (last.ok || /daha önce iptal/i.test(last.message || '')) break;
      if (kind === 'SaleReversal' && /gün sonu|iade|iptal edilemez|batch/i.test(last.message || '')) {
        continue;
      }
      break;
    }
    if (!last.ok && !/daha önce iptal/i.test(last.message || '')) {
      return badRequest(req, res, last.message || 'Banka iptali onaylamadı.');
    }
    const marked = await query(
      `
        update public.yazilim_pos_payments
        set status = 'refunded',
            response_code = $2,
            response_message = $3
        where id = $1 and status = 'paid'
        returning id
      `,
      [payment.id, last.code || '00', (last.message || 'İptal edildi').slice(0, 400)],
    );
    if (marked.rows.length) {
      const paid = Math.max(0, Number(payment.paid_amount || 0) - invoiceCredit(payment));
      const total = Number(payment.grand_total || 0);
      const status = paid <= 0.009 ? 'open' : paid + 0.009 >= total ? 'paid' : 'partial';
      await query(
        `
          update public.yazilim_invoices
          set paid_amount = $2, status = $3
          where id = $1
        `,
        [payment.invoice_id, paid.toFixed(2), status],
      );
      try {
        await reversePosCollection(payment);
      } catch (error) {
        console.error('Kasa iadesi', error && error.message ? error.message : error);
      }
      try {
        await syncLogoRefund(payment.invoice_id);
      } catch (error) {
        console.error('Logo iade', error && error.message ? error.message : error);
      }
    }
    return ok(req, res, {
      ok: true,
      kind: usedKind,
      message: 'Ödeme iptal edildi. Tutar karta döner.',
    });
  }
  if (action === 'logo_send_mode') {
    const mode = await saveLogoSendMode(body.mode || body.sendMode);
    return ok(req, res, { ok: true, sendMode: mode });
  }
  if (action === 'logo_sync') {
    const invoiceId = String(body.invoiceId || body.id || '').trim();
    if (!invoiceId) return badRequest(req, res, 'Fatura yok.');
    if (!logoConfig()) return badRequest(req, res, 'Logo İşbaşı bağlantısı yok.');
    const invoice = await loadYazilimInvoice(invoiceId, false);
    if (!invoice) return badRequest(req, res, 'Fatura bulunamadı.');
    if (String(invoice.status) !== 'paid') {
      return badRequest(req, res, 'Logo’ya yalnız ödenmiş fatura aktarılır.');
    }
    const result = await syncPaidInvoice(invoiceId);
    if (result && result.error) return badRequest(req, res, result.error);
    const refreshed = await refreshLogoStatus(invoiceId);
    return ok(req, res, { ok: true, logo: result, status: refreshed });
  }
  if (action === 'logo_refresh') {
    if (!logoConfig()) return badRequest(req, res, 'Logo İşbaşı bağlantısı yok.');
    const invoiceId = String(body.invoiceId || body.id || '').trim();
    if (invoiceId) {
      const refreshed = await refreshLogoStatus(invoiceId);
      return ok(req, res, { ok: true, status: refreshed });
    }
    const pending = await query(
      `
        select id
        from public.yazilim_invoices
        where is_active = true
          and logo_invoice_id is not null
        order by logo_synced_at desc nulls last
        limit 80
      `,
    );
    for (const row of pending.rows) {
      try {
        await refreshLogoStatus(row.id);
      } catch (error) {
        console.error('Logo durum', error && error.message ? error.message : error);
      }
    }
    return ok(req, res, { ok: true, count: pending.rows.length });
  }
  if (action === 'logo_sync_pending') {
    if (!logoConfig()) return badRequest(req, res, 'Logo İşbaşı bağlantısı yok.');
    const pending = await query(
      `
        select id
        from public.yazilim_invoices
        where is_active = true
          and status = 'paid'
          and logo_invoice_id is null
        order by invoice_date, created_at
        limit 40
      `,
    );
    const results = [];
    for (const row of pending.rows) {
      const result = await syncPaidInvoice(row.id);
      results.push({ id: row.id, ...(result || {}) });
    }
    return ok(req, res, { ok: true, results });
  }
  if (action === 'gider_save') {
    try {
      const expense = await saveExpense(body);
      await recordExpensePayment(expense);
      return ok(req, res, { expense });
    } catch (error) {
      return badRequest(req, res, error.message || 'Gider kaydedilemedi.');
    }
  }
  if (action === 'gider_delete') {
    const id = String(body.id || '').trim();
    if (!id) return badRequest(req, res, 'Gider yok.');
    await clearExpenseMovement(id);
    const deleted = await deleteExpense(id);
    if (!deleted) return badRequest(req, res, 'Gider bulunamadı.');
    return ok(req, res, { ok: true });
  }
  if (action === 'para_hareket') {
    try {
      const movement = await addMovement(body);
      return ok(req, res, { movement, accounts: await listMoneyAccounts() });
    } catch (error) {
      return badRequest(req, res, error.message || 'Hareket kaydedilemedi.');
    }
  }
  if (action === 'para_virman') {
    try {
      const accounts = await transferMoney(body);
      return ok(req, res, { accounts });
    } catch (error) {
      return badRequest(req, res, error.message || 'Virman yapılamadı.');
    }
  }
  if (action === 'stok_kaydet') {
    try {
      const items = await saveCatalogItem(body);
      return ok(req, res, { items });
    } catch (error) {
      return badRequest(req, res, error.message || 'Kart kaydedilemedi.');
    }
  }
  if (action === 'stok_hareket') {
    try {
      const items = await moveStock(body);
      return ok(req, res, { items, moves: await listStockMoves() });
    } catch (error) {
      return badRequest(req, res, error.message || 'Stok hareketi kaydedilemedi.');
    }
  }
  if (action === 'resmi_kaydet') {
    try {
      const official = await saveOfficial(body);
      return ok(req, res, { official });
    } catch (error) {
      return badRequest(req, res, error.message || 'Resmi ödeme kaydedilemedi.');
    }
  }
  if (action === 'resmi_ode') {
    try {
      const official = await payOfficial(body);
      return ok(req, res, { official, accounts: await listMoneyAccounts() });
    } catch (error) {
      return badRequest(req, res, error.message || 'Resmi ödeme işlenemedi.');
    }
  }
  if (action === 'bordro_kaydet') {
    try {
      const payroll = await savePayroll(body);
      return ok(req, res, { payroll });
    } catch (error) {
      return badRequest(req, res, error.message || 'Bordro kaydedilemedi.');
    }
  }
  if (action === 'gider_ocr') {
    const raw = String(body.receiptBase64 || '').replace(/^data:[^;]+;base64,/, '');
    let bytes;
    try {
      bytes = Buffer.from(raw, 'base64');
    } catch (_) {
      return badRequest(req, res, 'Fiş okunamadı.');
    }
    if (bytes.length < 8) return badRequest(req, res, 'Fiş dosyası boş.');
    if (bytes.length > 4 * 1024 * 1024) return badRequest(req, res, 'Fiş 4 MB’dan büyük olamaz.');
    try {
      const parsed = await readReceipt(bytes, body.receiptMime || '');
      return ok(req, res, { parsed });
    } catch (error) {
      return badRequest(req, res, error.message || 'Fiş okunamadı.');
    }
  }
  if (action === 'remind') {
    const paymentId = String(body.paymentId || body.id || '').trim();
    if (!paymentId) return badRequest(req, res, 'Ödeme kaydı yok.');
    const found = await query(
      `
        select p.id, p.invoice_id, p.token, p.status, p.amount_minor, p.currency,
               p.fx_amount, p.fx_currency,
               i.customer_name, i.customer_email, i.invoice_number,
               i.currency as invoice_currency, i.exchange_rate as invoice_exchange_rate,
               i.grand_total, i.paid_amount,
               i.external_invoice_number, i.external_pdf, i.external_pdf_name
        from public.yazilim_pos_payments p
        join public.yazilim_invoices i on i.id = p.invoice_id
        where p.id = $1
      `,
      [paymentId],
    );
    let row = found.rows[0];
    if (!row) return badRequest(req, res, 'Ödeme kaydı yok.');
    const priced = await priceUnpaidPayment(row);
    if (priced.error) return badRequest(req, res, priced.error);
    row = priced.payment;
    if (row.status === 'paid') {
      return badRequest(req, res, 'Tahsil edilmiş ödemeye hatırlatma gitmez.');
    }
    if (row.status === 'cancelled') {
      return badRequest(req, res, 'Listeden çıkarılmış kayda hatırlatma gitmez.');
    }
    if (!row.customer_email) return badRequest(req, res, 'Faturada e-posta yok.');
    const detail = await loadYazilimInvoiceDetail(row.invoice_id);
    if (!detail) return badRequest(req, res, 'Fatura bulunamadı.');
    const attached = Boolean(row.external_pdf);
    const official = String(row.external_invoice_number || row.invoice_number);
    const amountLabel = chargeLabel(row);
    const url = `${publicBaseUrl(req)}/y/${row.token}`;
    const intro = mailIntro({ paid: false, attached });
    const content = invoiceContentText(detail, detail.yazilim_invoice_items);
    const attachments = [];
    if (attached) {
      const pdf = pdfBuffer(row.external_pdf);
      const filename = String(row.external_pdf_name || `efatura-${official}.pdf`)
        .replace(/[^\w.\-]+/g, '_')
        .slice(0, 80);
      attachments.push({
        filename: filename.toLowerCase().endsWith('.pdf') ? filename : `${filename}.pdf`,
        content: pdf.toString('base64'),
        contentType: 'application/pdf',
      });
    }
    await sendEmail({
      to: row.customer_email,
      subject: `Ödeme hatırlatması · ${official}`,
      text: paymentMailText({
        customerName: row.customer_name,
        invoiceNumber: official,
        amountLabel,
        url,
        intro,
        content,
      }),
      html: paymentMailHtml({
        customerName: row.customer_name,
        invoiceNumber: official,
        amountLabel,
        url,
        intro,
        contentHtml: invoiceContentHtml(detail, detail.yazilim_invoice_items),
        paid: false,
      }),
      attachments,
    });
    await query(
      `update public.yazilim_pos_payments set reminded_at = now() where id = $1`,
      [paymentId],
    );
    return ok(req, res, { emailed: row.customer_email });
  }
  if (action === 'link' || action === 'mail') {
    const invoiceId = String(body.invoiceId || '').trim();
    const invoice = await loadYazilimInvoice(invoiceId, action === 'mail');
    if (!invoice) return badRequest(req, res, 'Fatura bulunamadı.');
    const remaining = Number(invoice.grand_total || 0) - Number(invoice.paid_amount || 0);
    const paid = remaining <= 0.009 || String(invoice.status || '') === 'paid';
    if (action === 'link') {
      const linked = await ensurePaymentLink(req, invoice);
      if (linked.error) return badRequest(req, res, linked.error);
      return ok(req, res, { payment: linked.payment, url: linked.url });
    }
    if (!invoice.customer_email) {
      return badRequest(req, res, 'Faturada e-posta yok.');
    }
    const detail = await loadYazilimInvoiceDetail(invoice.id);
    if (!detail) return badRequest(req, res, 'Fatura bulunamadı.');
    let url = '';
    let amountLabel = invoiceAmountLabel(invoice);
    if (!paid) {
      const linked = await ensurePaymentLink(req, invoice);
      if (linked.error) return badRequest(req, res, linked.error);
      url = linked.url;
      amountLabel = chargeLabel(linked.payment);
    }
    const attached = Boolean(invoice.external_pdf);
    const official = String(invoice.external_invoice_number || invoice.invoice_number);
    const intro = mailIntro({ paid, attached });
    const content = invoiceContentText(detail, detail.yazilim_invoice_items);
    const attachments = [];
    if (attached) {
      const pdf = pdfBuffer(invoice.external_pdf);
      const filename = String(invoice.external_pdf_name || `efatura-${official}.pdf`)
        .replace(/[^\w.\-]+/g, '_')
        .slice(0, 80);
      attachments.push({
        filename: filename.toLowerCase().endsWith('.pdf') ? filename : `${filename}.pdf`,
        content: pdf.toString('base64'),
        contentType: 'application/pdf',
      });
    }
    await sendEmail({
      to: invoice.customer_email,
      subject: paid
        ? `Microvise Yazılım · ödeme alındı · ${official}`
        : `Microvise Yazılım ödeme · ${official}`,
      text: paymentMailText({
        customerName: invoice.customer_name,
        invoiceNumber: official,
        amountLabel,
        url,
        intro,
        content,
      }),
      html: paymentMailHtml({
        customerName: invoice.customer_name,
        invoiceNumber: official,
        amountLabel,
        url,
        intro,
        contentHtml: invoiceContentHtml(detail, detail.yazilim_invoice_items),
        paid,
      }),
      attachments,
    });
    await query(
      `update public.yazilim_invoices set mail_sent_at = now() where id = $1`,
      [invoice.id],
    );
    return ok(req, res, {
      url,
      emailed: invoice.customer_email,
      attached,
      paid,
    });
  }
  if (action === 'upload') {
    const invoiceId = String(body.invoiceId || '').trim();
    const invoice = await loadYazilimInvoice(invoiceId, false);
    if (!invoice) return badRequest(req, res, 'Fatura bulunamadı.');
    const raw = String(body.pdfBase64 || '').replace(/^data:application\/pdf;base64,/, '');
    let pdf;
    try {
      pdf = Buffer.from(raw, 'base64');
    } catch (_) {
      return badRequest(req, res, 'PDF okunamadı.');
    }
    if (pdf.length < 5 || pdf.subarray(0, 4).toString() !== '%PDF') {
      return badRequest(req, res, 'Yalnızca PDF e-fatura yüklenebilir.');
    }
    if (pdf.length > 4 * 1024 * 1024) {
      return badRequest(req, res, 'PDF 4 MB’dan büyük olamaz.');
    }
    const official = String(body.externalInvoiceNumber || '').trim();
    const filename = String(body.filename || 'efatura.pdf').trim() || 'efatura.pdf';
    await query(
      `
        update public.yazilim_invoices
        set external_pdf = $2,
            external_pdf_name = $3,
            external_invoice_number = coalesce(nullif($4, ''), external_invoice_number)
        where id = $1
      `,
      [invoice.id, pdf, filename, official],
    );
    return ok(req, res, { ok: true, externalInvoiceNumber: official || invoice.external_invoice_number });
  }
  if (action === 'tag') {
    const invoiceId = String(body.invoiceId || body.id || '').trim();
    if (!invoiceId) return badRequest(req, res, 'Fatura yok.');
    const note = String(body.note || '').trim().slice(0, 80);
    const colors = new Set(['orange', 'blue', 'purple', 'green', 'pink', 'teal']);
    const color = colors.has(String(body.color || '')) ? String(body.color) : 'orange';
    const updated = await query(
      `
        update public.yazilim_invoices
        set list_note = nullif($2, ''),
            list_note_color = case when nullif($2, '') is null then null else $3 end
        where id = $1
        returning id, list_note, list_note_color
      `,
      [invoiceId, note, color],
    );
    if (!updated.rows.length) return badRequest(req, res, 'Fatura bulunamadı.');
    return ok(req, res, { invoice: updated.rows[0] });
  }
  return badRequest(req, res, 'Bilinmeyen işlem.');
}

function pdfBuffer(value) {
  if (Buffer.isBuffer(value)) return value;
  if (value instanceof Uint8Array) return Buffer.from(value);
  const text = String(value || '');
  if (text.startsWith('\\x')) return Buffer.from(text.slice(2), 'hex');
  return Buffer.from(text, 'base64');
}

async function loadYazilimInvoice(invoiceId, withPdf) {
  if (!invoiceId) return null;
  const result = await query(
    withPdf
      ? `select * from public.yazilim_invoices where id = $1 and is_active = true`
      : `
          select id, customer_name, customer_email, customer_phone, invoice_number,
                 description, currency, exchange_rate, grand_total, paid_amount, status,
                 external_invoice_number, external_pdf_name,
                 (external_pdf is not null) as has_external_pdf
          from public.yazilim_invoices
          where id = $1 and is_active = true
        `,
    [invoiceId],
  );
  return result.rows[0] || null;
}

async function ensurePaymentLink(req, invoice) {
  const charge = chargeForInvoice(invoice);
  if (charge.error) return { error: charge.error };
  await query(
    `
      update public.yazilim_pos_payments
      set amount_minor = $2,
          currency = 'TRY',
          fx_amount = $3,
          fx_currency = $4,
          exchange_rate = $5
      where invoice_id = $1
        and status in ('pending', 'failed')
    `,
    [invoice.id, charge.minor, charge.fxAmount, charge.fxCurrency, charge.rate],
  );
  const existing = await query(
    `
      select token, amount_minor, currency, status, fx_amount, fx_currency, exchange_rate
      from public.yazilim_pos_payments
      where invoice_id = $1
        and status in ('pending', 'awaiting_3d', 'failed')
        and amount_minor = $2
        and currency = 'TRY'
      order by created_at desc
      limit 1
    `,
    [invoice.id, charge.minor],
  );
  if (existing.rows[0]) {
    const row = existing.rows[0];
    return { payment: row, url: `${publicBaseUrl(req)}/y/${row.token}` };
  }
  const token = crypto.randomBytes(18).toString('hex');
  const merchantOrderId = `YZ${crypto.randomBytes(6).toString('hex')}`.toUpperCase();
  const inserted = await query(
    `
      insert into public.yazilim_pos_payments
        (invoice_id, token, merchant_order_id, amount_minor, currency, fx_amount, fx_currency, exchange_rate)
      values ($1, $2, $3, $4, 'TRY', $5, $6, $7)
      returning token, amount_minor, currency, status, fx_amount, fx_currency, exchange_rate
    `,
    [invoice.id, token, merchantOrderId, charge.minor, charge.fxAmount, charge.fxCurrency, charge.rate],
  );
  const row = inserted.rows[0];
  return { payment: row, url: `${publicBaseUrl(req)}/y/${row.token}` };
}

module.exports = async (req, res) => {
  if (handleCors(req, res, 'GET,POST,OPTIONS')) return;
  try {
    await ensureYazilimTables();
    await ensureExpenseTables();
    await ensureBooks();
    const params = getQuery(req);
    const token = String(params.pay || params.token || '').trim();
    const action = String(params.action || '').trim();
    if (params.pay) return handlePublicPay(req, res, token);
    if (action === 'ok' || action === 'fail') {
      return handleCallback(req, res, token, action === 'fail');
    }
    return handleCrm(req, res);
  } catch (error) {
    return serverError(req, res, error);
  }
};
