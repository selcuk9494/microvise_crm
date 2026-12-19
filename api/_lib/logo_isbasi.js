const { query } = require('./db');

const IBAN_NOTE = [
  'MİCROVİSE YAZILIM VE DIŞ TİCARET LİMİTED ŞİRKETİ',
  'Halk Bank TL: TR87 0001 2001 5490 0010 1013 89',
  'Halk Bank USD: TR35 0001 2001 5490 0053 1002 91',
].join('\n');

let session = null;

function logoConfig() {
  const baseUrl = String(process.env.LOGO_ISBASI_BASE_URL || '').trim().replace(/\/$/, '');
  const apiKey = String(process.env.LOGO_ISBASI_API_KEY || '').trim();
  const username = String(process.env.LOGO_ISBASI_USERNAME || '').trim();
  const password = String(process.env.LOGO_ISBASI_PASSWORD || '');
  if (!baseUrl || !apiKey || !username || !password) return null;
  return { baseUrl, apiKey, username, password };
}

async function logoFetch(path, { method = 'GET', body, token, tenantId, apiKey } = {}) {
  const headers = {
    ApiKey: apiKey,
    'Content-Type': 'application/json',
    lang: 'tr-TR',
  };
  if (token) headers.Authorization = `Bearer ${token}`;
  if (tenantId) headers.tenantId = tenantId;
  const response = await fetch(path, {
    method,
    headers,
    body: body == null ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch (_) {
    data = { message: text.slice(0, 300) };
  }
  return { ok: response.ok && data && data.isError !== true, status: response.status, data };
}

async function login() {
  const config = logoConfig();
  if (!config) throw new Error('Logo İşbaşı test bilgisi yok.');
  if (session && session.expiresAt > Date.now() + 60_000) return session;
  const result = await logoFetch(`${config.baseUrl}/api/v1.0/user/integrationLogin`, {
    method: 'POST',
    apiKey: config.apiKey,
    body: { username: config.username, password: config.password },
  });
  const data = result.data && result.data.data;
  if (!result.ok || !data || !data.accessToken) {
    throw new Error((result.data && result.data.message) || 'Logo girişi başarısız.');
  }
  session = {
    ...config,
    baseUrl: String(data.baseUrl || config.baseUrl).replace(/\/$/, ''),
    token: data.accessToken,
    tenantId: data.tenantId,
    userId: data.userId,
    userName: data.userName || data.email || config.username,
    expiresAt: Date.now() + 30 * 60_000,
  };
  return session;
}

async function authed(path, options = {}) {
  const auth = await login();
  return logoFetch(`${auth.baseUrl}${path}`, {
    ...options,
    apiKey: auth.apiKey,
    token: auth.token,
    tenantId: auth.tenantId,
  });
}

function invoiceDate(value) {
  const date = value ? new Date(value) : new Date();
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} 12:00:00`;
}

async function loadPaidInvoice(invoiceId) {
  const invoice = await query(
    `
      select
        i.*,
        to_jsonb(c)->>'address' as address,
        to_jsonb(c)->>'city' as city,
        to_jsonb(c)->>'country' as country,
        to_jsonb(c)->>'tax_office' as tax_office,
        coalesce(to_jsonb(c)->>'phone_1', to_jsonb(c)->>'phone1') as phone_1
      from public.yazilim_invoices i
      left join public.customers c on c.id = i.customer_id
      where i.id = $1
    `,
    [invoiceId],
  );
  const row = invoice.rows[0];
  if (!row) return null;
  const items = await query(
    `
      select description, quantity, unit, unit_price, tax_rate, line_total
      from public.yazilim_invoice_items
      where invoice_id = $1
      order by sort_order, id
    `,
    [invoiceId],
  );
  const payment = await query(
    `
      select amount_minor
      from public.yazilim_pos_payments
      where invoice_id = $1 and status = 'paid'
      order by paid_at desc nulls last
      limit 1
    `,
    [invoiceId],
  );
  return { invoice: row, items: items.rows, paidMinor: payment.rows[0]?.amount_minor };
}

function tryTotal(invoice, paidMinor) {
  if (paidMinor != null && Number(paidMinor) > 0) return Math.round(Number(paidMinor)) / 100;
  const total = Number(invoice.grand_total || 0);
  const currency = String(invoice.currency || 'TRY').toUpperCase();
  if (currency === 'TRY' || currency === 'TL') return Math.round(total * 100) / 100;
  const rate = Number(invoice.exchange_rate || 0);
  if (!(rate > 1)) throw new Error('Dövizli fatura için kur yok.');
  return Math.round(total * rate * 100) / 100;
}

function listRows(payload) {
  const data = payload && payload.data;
  if (Array.isArray(data)) return data;
  if (data && Array.isArray(data.data)) return data.data;
  if (data && Array.isArray(data.items)) return data.items;
  return [];
}

async function listSalesInvoices() {
  const result = await authed('/api/v1.0/invoices/invoices', {
    method: 'POST',
    body: {
      filters: [],
      sorting: { invoiceDate: 'Desc' },
      paging: { currentPage: 1, pageSize: 20 },
      columnNames: null,
      count: true,
      excel: { export: false },
    },
  });
  return listRows(result.data);
}

async function findSalesInvoice(logoId, invoiceNumber) {
  const rows = await listSalesInvoices();
  return rows.find((row) => {
    const id = row.id ?? row.invoiceId ?? row.Id;
    const number = row.invoiceNumber || row.invoiceId || row.number;
    return (logoId && String(id) === String(logoId))
      || (invoiceNumber && (String(number) === String(invoiceNumber) || String(row.invoiceNumber) === String(invoiceNumber)));
  }) || null;
}

async function findOutgoing(invoiceNumber) {
  if (!invoiceNumber) return null;
  const result = await authed('/api/v1.0/einvoices/GetOutgoingInvoiceDataList', {
    method: 'POST',
    body: {
      filters: [],
      sorting: { invoiceDate: 'Desc' },
      paging: { currentPage: 1, pageSize: 20 },
      count: true,
      excel: { export: false },
    },
  });
  const rows = listRows(result.data);
  return rows.find((row) => String(row.invoiceId) === String(invoiceNumber)) || null;
}

async function exemptionCode() {
  const result = await authed('/api/v1.0/master/vatexcepts', {
    method: 'POST',
    body: { filters: [], paging: { currentPage: 1, pageSize: 100 }, count: true },
  });
  const rows = listRows(result.data);
  const match = rows.find((row) => String(row.code || row.Code || '') === '302');
  return (match && (match.code || match.Code)) || '302';
}

async function collectionAccount() {
  const banks = await authed('/api/v1.0/payments/banks', {
    method: 'POST',
    body: { filters: [], paging: { currentPage: 1, pageSize: 100 }, count: true },
  });
  const bankRows = listRows(banks.data);
  const halk = bankRows.find((row) => /HALK/i.test(String(row.name || '')));
  if (halk) {
    return { safeOrBankType: 2, safeOrBankId: String(halk.id), safeOrBankCode: halk.code, safeOrBankName: halk.name };
  }
  const safes = await authed('/api/v1.0/payments/safes', {
    method: 'POST',
    body: { filters: [], paging: { currentPage: 1, pageSize: 50 }, count: true },
  });
  const safeRows = listRows(safes.data);
  const cash = safeRows.find((row) => /Merkez Kasa/i.test(String(row.name || ''))) || safeRows[0];
  if (!cash) return null;
  return { safeOrBankType: 1, safeOrBankId: String(cash.id), safeOrBankCode: cash.code, safeOrBankName: cash.name };
}

async function syncPaidInvoice(invoiceId) {
  if (!logoConfig()) return { skipped: true };
  const loaded = await loadPaidInvoice(invoiceId);
  if (!loaded) return { error: 'Fatura bulunamadı.' };
  const { invoice, items } = loaded;
  if (String(invoice.status) !== 'paid') return { skipped: true };
  if (invoice.logo_invoice_id) {
    await refreshLogoStatus(invoiceId);
    return { already: true };
  }
  try {
    const amount = tryTotal(invoice, loaded.paidMinor);
    const vatCode = await exemptionCode();
    const lines = items.length
      ? items
      : [{ description: invoice.description || 'Yazılım hizmeti', quantity: 1, unit: 'Adet' }];
    const lineAmount = Math.round((amount / lines.length) * 100) / 100;
    const created = await authed('/api/v1.0/invoices/integrationInvoices', {
      method: 'POST',
      body: {
        invoiceId: 0,
        invoiceDate: invoiceDate(invoice.invoice_date),
        currency: 'TL',
        exchangeRate: 1,
        vatIncluded: false,
        description: `${invoice.invoice_number}\n${IBAN_NOTE}`,
        customer: {
          code: '',
          isPerson: false,
          name: invoice.customer_name,
          tcknVkn: '2222222222',
          taxOffice: invoice.tax_office || '',
          country: invoice.country || 'Kuzey Kıbrıs Türk Cumhuriyeti',
          city: invoice.city || 'Lefkoşa',
          address: invoice.address || invoice.country || 'Kuzey Kıbrıs Türk Cumhuriyeti',
          email: invoice.customer_email || '',
          phone: invoice.customer_phone || '',
        },
        eGovernmentInvoice: {
          eGovernmentType: 3,
          invoiceTypeForEinvoice: 2,
          dispatchIncluded: true,
        },
        eArchivePortalInvoice: {
          isEArchive: true,
          dispatchIncluded: true,
          eGovernmentType: 3,
        },
        salesInvoiceDetails: lines.map((line, index) => ({
          quantity: Number(line.quantity || 1),
          price: index === lines.length - 1
            ? Math.round((amount - lineAmount * (lines.length - 1)) * 100) / 100
            : lineAmount,
          taxRate: 0,
          vatExemptionCode: vatCode,
          vatExemption: { code: vatCode, governmentType: 3 },
          description: line.description || invoice.description || 'Yazılım hizmeti',
          productDetail: {
            itemCode: `YZ-${invoice.invoice_number}-${index + 1}`.slice(0, 40),
            itemType: 2,
            name: String(line.description || 'Yazılım hizmeti').slice(0, 80),
            vat: 0,
            unit: line.unit || 'Adet',
          },
        })),
      },
    });
    if (!created.ok) {
      throw new Error((created.data && created.data.message) || 'Logo faturası kesilemedi.');
    }
    const createdData = created.data && created.data.data;
    const logoId = createdData && (createdData.invoiceId || createdData.id || createdData);
    const logoNumber = createdData && (createdData.no || createdData.invoiceNumber);
    const logoUuid = createdData && (createdData.uuid || createdData.uuId);
    await query(
      `
        update public.yazilim_invoices
        set logo_invoice_id = $2,
            logo_invoice_number = coalesce($3, logo_invoice_number),
            logo_ettn = coalesce($4, logo_ettn),
            logo_status = 'gonderildi',
            logo_error = null,
            logo_synced_at = now()
        where id = $1
      `,
      [
        invoiceId,
        logoId == null ? null : String(logoId),
        logoNumber || null,
        logoUuid || null,
      ],
    );
    await refreshLogoStatus(invoiceId);
    await postCollection(invoiceId, amount, logoId);
    return { ok: true, logoInvoiceId: logoId };
  } catch (error) {
    await query(
      `
        update public.yazilim_invoices
        set logo_status = 'hata',
            logo_error = $2,
            logo_synced_at = now()
        where id = $1
      `,
      [invoiceId, String(error.message || error).slice(0, 400)],
    );
    return { error: String(error.message || error) };
  }
}

async function postCollection(invoiceId, amount, logoId) {
  if (!logoId) return;
  const listed = await findSalesInvoice(logoId, '');
  const account = await collectionAccount();
  if (!account) return;
  const paid = await authed('/api/v2.0/payment/transaction', {
    method: 'PUT',
    body: {
      id: 0,
      date: invoiceDate().slice(0, 10),
      processType: 1,
      ...account,
      transactionProcessType: 1,
      customerCode: listed && listed.firm && listed.firm.firmCode,
      customerName: listed && listed.firm && listed.firm.name,
      total: amount,
      currency: 'TL',
      exchangeRate: 1,
      description: 'Yazılım faturası tahsilatı',
      invoiceId: Number(logoId) || logoId,
      invoiceNumber: listed && listed.invoiceNumber,
    },
  });
  if (!paid.ok) {
    await query(
      `update public.yazilim_invoices set logo_error = $2 where id = $1`,
      [invoiceId, String((paid.data && paid.data.message) || 'Logo tahsilatı yazılamadı.').slice(0, 400)],
    );
  }
}

async function refreshLogoStatus(invoiceId) {
  const current = await query(
    `select logo_invoice_id, logo_invoice_number from public.yazilim_invoices where id = $1`,
    [invoiceId],
  );
  const row = current.rows[0];
  if (!row || !logoConfig()) return null;
  const currentEttn = await query(
    `select logo_ettn from public.yazilim_invoices where id = $1`,
    [invoiceId],
  );
  const listed = await findSalesInvoice(row.logo_invoice_id, row.logo_invoice_number);
  const number = (listed && (listed.invoiceNumber || listed.number)) || row.logo_invoice_number;
  const outgoing = await findOutgoing(number);
  if (!listed && !outgoing) return null;
  const ettn = (outgoing && outgoing.uuId)
    || (listed && (listed.uuId || listed.ettn))
    || (currentEttn.rows[0] && currentEttn.rows[0].logo_ettn)
    || null;
  const status = (outgoing && outgoing.status)
    || (listed && (listed.eStatusDescription || listed.eArchiveStatus || listed.status))
    || 'gonderildi';
  await query(
    `
      update public.yazilim_invoices
      set logo_invoice_number = coalesce($2, logo_invoice_number),
          logo_ettn = coalesce($3, logo_ettn),
          logo_status = $4,
          logo_synced_at = now()
      where id = $1
    `,
    [invoiceId, number || null, ettn, status],
  );
  if (ettn) {
    const pdf = await authed(
      `/api/v1.0/einvoices/DocumentDatawithuuid?uuid=${encodeURIComponent(ettn)}&fileFormat=PDF`,
    );
    const content = pdf.data && pdf.data.data && (pdf.data.data.content || pdf.data.data);
    if (typeof content === 'string' && content.length > 20) {
      const bytes = Buffer.from(content, 'base64');
      if (bytes.subarray(0, 4).toString() === '%PDF') {
        await query(
          `
            update public.yazilim_invoices
            set external_pdf = $2,
                external_pdf_name = $3,
                external_invoice_number = coalesce($4, external_invoice_number)
            where id = $1
          `,
          [invoiceId, bytes, `${number || 'logo'}.pdf`, number || null],
        );
      }
    }
  }
  return outgoing || listed;
}

async function syncLogoRefund(invoiceId) {
  if (!logoConfig()) return;
  const current = await query(
    `select logo_invoice_id, status from public.yazilim_invoices where id = $1`,
    [invoiceId],
  );
  const row = current.rows[0];
  if (!row || !row.logo_invoice_id) return;
  if (String(row.status) === 'paid') {
    await refreshLogoStatus(invoiceId);
    return;
  }
  const deleted = await authed(
    `/api/v1.0/invoices/deleteInvoice?Ids=${encodeURIComponent(row.logo_invoice_id)}`,
    { method: 'DELETE' },
  );
  await query(
    `
      update public.yazilim_invoices
      set logo_status = $2,
          logo_error = $3,
          logo_synced_at = now()
      where id = $1
    `,
    [
      invoiceId,
      deleted.ok ? 'iade' : 'iade-bekliyor',
      deleted.ok ? null : 'GİB’e giden Logo faturası silinemedi. İade faturası gerekir.',
    ],
  );
}

module.exports = {
  logoConfig,
  login,
  syncPaidInvoice,
  refreshLogoStatus,
  syncLogoRefund,
};
