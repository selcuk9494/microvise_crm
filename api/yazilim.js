const crypto = require('crypto');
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
  toMinorAmount,
  buildPayXml,
  buildProvisionXml,
  postXml,
  xmlTag,
} = require('./_lib/kuveyt_pos');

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
      paid_at timestamptz
    )
  `);
  await query(`
    create index if not exists idx_yazilim_pos_payments_invoice
      on public.yazilim_pos_payments (invoice_id, created_at desc)
  `);
  await query(`
    alter table public.yazilim_invoices
      add column if not exists external_invoice_number text,
      add column if not exists external_pdf_name text,
      add column if not exists external_pdf bytea
  `);
  schemaReady = true;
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
    body{margin:0;font-family:Arial,sans-serif;background:#f4f7fb;color:#0f172a}
    main{max-width:460px;margin:32px auto;background:#fff;border:1px solid #dbe4f0;border-radius:16px;padding:22px}
    h1{font-size:20px;margin:0 0 6px}
    p{color:#475569;line-height:1.45}
    label{display:block;font-size:13px;font-weight:700;margin:12px 0 4px}
    input{width:100%;box-sizing:border-box;border:1px solid #cbd5e1;border-radius:10px;padding:10px}
    button{margin-top:16px;width:100%;border:0;border-radius:10px;background:#1d4ed8;color:#fff;font-weight:700;padding:12px}
    .muted{font-size:12px;color:#64748b}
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
  return `${value.toLocaleString('tr-TR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${currency || 'TRY'}`;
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
             i.grand_total, i.paid_amount
      from public.yazilim_pos_payments p
      join public.yazilim_invoices i on i.id = p.invoice_id
      where p.token = $1
      limit 1
    `,
    [token],
  );
  return result.rows[0] || null;
}

function paymentForm(payment, error) {
  const testNote =
    kuveytConfig().mode === 'test'
      ? '<p class="muted">Test ortamı. Banka dokümanındaki test kartı kullanılır. Canlı tahsilat değildir.</p>'
      : '';
  return htmlPage(
    'Microvise Yazılım ödeme',
    `<h1>Microvise Yazılım</h1>
     <p>${escapeHtml(payment.invoice_number)} · ${escapeHtml(payment.customer_name)}</p>
     <p><strong>${escapeHtml(moneyLabel(payment.amount_minor / 100, payment.currency))}</strong></p>
     ${payment.description ? `<p>${escapeHtml(payment.description)}</p>` : ''}
     ${error ? `<p>${escapeHtml(error)}</p>` : ''}
     ${testNote}
     <form method="post">
       <label>Kart üzerindeki isim</label>
       <input name="cardName" autocomplete="cc-name" required>
       <label>Kart numarası</label>
       <input name="cardNumber" inputmode="numeric" autocomplete="cc-number" required>
       <label>Ay</label>
       <input name="cardMonth" inputmode="numeric" maxlength="2" placeholder="06" required>
       <label>Yıl</label>
       <input name="cardYear" inputmode="numeric" maxlength="2" placeholder="28" required>
       <label>CVV</label>
       <input name="cardCvv" inputmode="numeric" maxlength="4" autocomplete="cc-csc" required>
       <button type="submit">3D Secure ile öde</button>
     </form>
     <p class="muted">Kart bilgisi Kuveyt Türk’e gider, burada saklanmaz.</p>`,
  );
}

async function handlePublicPay(req, res, token) {
  const payment = await loadPayment(token);
  if (!payment) {
    sendHtml(res, 404, htmlPage('Ödeme yok', '<h1>Ödeme linki bulunamadı</h1>'));
    return;
  }
  if (payment.status === 'paid') {
    sendHtml(
      res,
      200,
      htmlPage('Ödendi', `<h1>Ödeme alınmış</h1><p>${escapeHtml(payment.invoice_number)} tahsil edildi.</p>`),
    );
    return;
  }
  if (req.method === 'GET') {
    sendHtml(res, 200, paymentForm(payment));
    return;
  }
  if (req.method !== 'POST') {
    sendHtml(res, 405, htmlPage('Hata', '<h1>Bu istek desteklenmiyor</h1>'));
    return;
  }
  const configError = kuveytConfigError();
  if (configError) {
    sendHtml(res, 200, paymentForm(payment, configError));
    return;
  }
  const body = await readBody(req);
  const cardNumber = String(body.cardNumber || '').replace(/\D/g, '');
  const cardMonth = String(body.cardMonth || '').replace(/\D/g, '').padStart(2, '0').slice(-2);
  const cardYear = String(body.cardYear || '').replace(/\D/g, '').slice(-2);
  const cardCvv = String(body.cardCvv || '').replace(/\D/g, '');
  const cardName = String(body.cardName || '').trim();
  if (cardNumber.length < 15 || cardMonth.length !== 2 || cardYear.length !== 2 || cardCvv.length < 3 || !cardName) {
    sendHtml(res, 200, paymentForm(payment, 'Kart bilgisi eksik.'));
    return;
  }
  const base = publicBaseUrl(req);
  const okUrl = `${base}/api/yazilim?action=ok&token=${encodeURIComponent(token)}`;
  const failUrl = `${base}/api/yazilim?action=fail&token=${encodeURIComponent(token)}`;
  const config = kuveytConfig();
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
  const bankHtml = await postXml(config.payUrl, xml);
  await query(
    `update public.yazilim_pos_payments set status = 'awaiting_3d' where id = $1 and status <> 'paid'`,
    [payment.id],
  );
  sendHtml(res, 200, bankHtml || htmlPage('Banka yanıtı yok', '<h1>Kuveyt Türk yanıt vermedi</h1>'));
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
  if (!updated.rows.length) return;
  const fresh = await query(
    `select paid_amount, grand_total from public.yazilim_invoices where id = $1`,
    [payment.invoice_id],
  );
  const current = fresh.rows[0] || {};
  const paid = Number(current.paid_amount || 0) + payment.amount_minor / 100;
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
}

async function handleCallback(req, res, token, failed) {
  const payment = await loadPayment(token);
  if (!payment) {
    sendHtml(res, 404, htmlPage('Ödeme yok', '<h1>Ödeme bulunamadı</h1>'));
    return;
  }
  if (payment.status === 'paid') {
    sendHtml(res, 200, htmlPage('Ödendi', '<h1>Ödeme zaten alınmış</h1>'));
    return;
  }
  const body = req.method === 'POST' ? await readBody(req) : {};
  let raw = String(body.AuthenticationResponse || '');
  try {
    raw = decodeURIComponent(raw);
  } catch (_) {}
  const code = xmlTag(raw, 'ResponseCode');
  const message = xmlTag(raw, 'ResponseMessage');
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
  const config = kuveytConfig();
  const configError = kuveytConfigError(config);
  if (configError) {
    await markFailed(payment, 'config', configError);
    sendHtml(res, 200, htmlPage('Ayar eksik', `<h1>${escapeHtml(configError)}</h1>`));
    return;
  }
  const xml = buildProvisionXml({
    config,
    amountMinor: payment.amount_minor,
    merchantOrderId: payment.merchant_order_id,
    currency: payment.currency,
    md,
  });
  const provision = await postXml(config.provisionUrl, xml);
  const provisionCode = xmlTag(provision, 'ResponseCode');
  const provisionMessage = xmlTag(provision, 'ResponseMessage');
  if (provisionCode !== '00') {
    await markFailed(payment, provisionCode, provisionMessage || 'Provizyon alınamadı');
    sendHtml(
      res,
      200,
      htmlPage('Provizyon yok', `<h1>Ödeme onaylanmadı</h1><p>${escapeHtml(provisionMessage || '')}</p>`),
    );
    return;
  }
  await markPaid(payment, {
    orderId: xmlTag(provision, 'OrderId'),
    provisionNumber: xmlTag(provision, 'ProvisionNumber'),
    rrn: xmlTag(provision, 'RRN'),
    stan: xmlTag(provision, 'Stan'),
    code: provisionCode,
    message: provisionMessage,
  });
  sendHtml(
    res,
    200,
    htmlPage(
      'Ödeme alındı',
      `<h1>Ödeme alındı</h1><p>${escapeHtml(payment.invoice_number)} tahsil edildi.</p>`,
    ),
  );
}

async function handleCrm(req, res) {
  const user = await getAuthenticatedUser(req);
  if (!user) return unauthorized(req, res);
  if (!hasPageAccess(user, 'e_fatura') && !hasPageAccess(user, 'faturalama')) {
    return forbidden(req, res, 'Microvise Yazılım faturaları için yetki yok.');
  }
  const params = getQuery(req);
  const action = String(params.action || '').trim();
  if (req.method === 'GET') {
    const view = String(params.view || 'fatura');
    if (view === 'sanal_pos' || view === 'tahsilat') {
      const statuses = view === 'tahsilat' ? ['paid'] : ['pending', 'awaiting_3d', 'failed'];
      const result = await query(
        `
          select p.id, p.token, p.status, p.amount_minor, p.currency, p.response_message,
                 p.created_at, p.paid_at, p.provision_number,
                 i.invoice_number, i.customer_name, i.description
          from public.yazilim_pos_payments p
          join public.yazilim_invoices i on i.id = p.invoice_id
          where p.status = any($1::text[])
          order by coalesce(p.paid_at, p.created_at) desc
          limit 200
        `,
        [statuses],
      );
      return ok(req, res, { payments: result.rows, mode: kuveytConfig().mode });
    }
    const onlyOpen = view === 'acik';
    const result = await query(
      `
        select
          id, customer_name, customer_email, customer_phone, invoice_number,
          description, currency, grand_total, paid_amount, status, created_at,
          external_invoice_number, external_pdf_name,
          (external_pdf is not null) as has_external_pdf
        from public.yazilim_invoices
        where is_active = true
          and ($1::boolean = false or (status in ('open', 'partial') and grand_total - paid_amount > 0.009))
        order by created_at desc
        limit 200
      `,
      [onlyOpen],
    );
    return ok(req, res, { invoices: result.rows, mode: kuveytConfig().mode });
  }
  if (req.method !== 'POST') return badRequest(req, res, 'İstek desteklenmiyor.');
  const body = await readBody(req);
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
  if (action === 'link' || action === 'mail') {
    const invoice = await loadYazilimInvoice(String(body.invoiceId || '').trim(), action === 'mail');
    if (!invoice) return badRequest(req, res, 'Fatura bulunamadı.');
    const linked = await ensurePaymentLink(req, invoice);
    if (linked.error) return badRequest(req, res, linked.error);
    if (action === 'link') {
      return ok(req, res, { payment: linked.payment, url: linked.url });
    }
    if (!invoice.customer_email) {
      return badRequest(req, res, 'Faturada e-posta yok.');
    }
    if (!invoice.external_pdf) {
      return badRequest(req, res, 'Önce Kıbrıs e-faturasının PDF’ini yükleyin.');
    }
    const pdf = pdfBuffer(invoice.external_pdf);
    const official = String(invoice.external_invoice_number || invoice.invoice_number);
    const filename = String(invoice.external_pdf_name || `efatura-${official}.pdf`)
      .replace(/[^\w.\-]+/g, '_')
      .slice(0, 80);
    const amountLabel = moneyLabel(linked.payment.amount_minor / 100, linked.payment.currency);
    await sendEmail({
      to: invoice.customer_email,
      subject: `Microvise Yazılım ödeme · ${official}`,
      text:
        `Merhaba ${invoice.customer_name},\n\n` +
        `Kıbrıs şirketinden kesilen ${official} e-faturanız ektedir.\n` +
        `Türkiye şirketi Microvise Yazılım tahsilatı için ödeme linki:\n${linked.url}\n\n` +
        `Tutar: ${amountLabel}\n`,
      html:
        `<p>Merhaba ${escapeHtml(invoice.customer_name)},</p>` +
        `<p>Kıbrıs şirketinden kesilen <strong>${escapeHtml(official)}</strong> e-faturası ektedir.</p>` +
        `<p>Türkiye şirketi Microvise Yazılım tahsilatı için ödeme linki:<br>` +
        `<a href="${escapeHtml(linked.url)}">${escapeHtml(linked.url)}</a></p>` +
        `<p>Tutar: <strong>${escapeHtml(amountLabel)}</strong></p>`,
      attachments: [
        {
          filename: filename.toLowerCase().endsWith('.pdf') ? filename : `${filename}.pdf`,
          content: pdf.toString('base64'),
          contentType: 'application/pdf',
        },
      ],
    });
    return ok(req, res, { url: linked.url, emailed: invoice.customer_email });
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
                 description, currency, grand_total, paid_amount, status,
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
  const remaining = Number(invoice.grand_total) - Number(invoice.paid_amount || 0);
  const minor = toMinorAmount(remaining);
  if (minor <= 0) return { error: 'Bu faturanın açık tutarı yok.' };
  const existing = await query(
    `
      select token, amount_minor, currency, status
      from public.yazilim_pos_payments
      where invoice_id = $1
        and status in ('pending', 'awaiting_3d', 'failed')
        and amount_minor = $2
      order by created_at desc
      limit 1
    `,
    [invoice.id, minor],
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
        (invoice_id, token, merchant_order_id, amount_minor, currency)
      values ($1, $2, $3, $4, $5)
      returning token, amount_minor, currency, status
    `,
    [invoice.id, token, merchantOrderId, minor, invoice.currency || 'TRY'],
  );
  const row = inserted.rows[0];
  return { payment: row, url: `${publicBaseUrl(req)}/y/${row.token}` };
}

module.exports = async (req, res) => {
  if (handleCors(req, res, 'GET,POST,OPTIONS')) return;
  try {
    await ensureYazilimTables();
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
