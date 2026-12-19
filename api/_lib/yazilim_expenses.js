const { query } = require('./db');

const SERVICE_NAMES = [
  'Brüt Ücretler',
  'Danışmanlık Giderleri',
  'Demirbaş ve Bakım Onarım Giderleri',
  'Diğer Giderler',
  'Eğitim Giderleri',
  'Elektrik Giderleri',
  'Haberleşme Giderleri',
  'Hesaplama Hizmeti',
  'Isınma Giderleri',
  'Kira Giderleri',
  'Kırtasiye Giderleri',
  'Nakliye Giderleri',
  'Prim Ödemesi',
  'Sağlık Giderleri',
  'Şirket Kuruluş Giderleri',
  'Su Giderleri',
  'Taşıt Bakım - Onarım Giderleri',
  'Temizlik Giderleri',
  'Yemek Giderleri',
  'Yol, OGS, HGS, Ulaşım Giderleri',
];

let ready = false;

function round2(value) {
  const n = Number(value);
  if (!Number.isFinite(n)) return 0;
  return Math.round(n * 100) / 100;
}

function num(value, fallback = 0) {
  const n = Number(String(value ?? '').replace(',', '.'));
  return Number.isFinite(n) ? n : fallback;
}

async function ensureExpenseTables() {
  if (ready) return;
  await query(`
    create table if not exists public.yazilim_money_accounts (
      id uuid primary key default gen_random_uuid(),
      name text not null unique,
      kind text not null,
      currency text not null default 'TRY',
      is_active boolean not null default true
    )
  `);
  await query(`
    create table if not exists public.yazilim_expenses (
      id uuid primary key default gen_random_uuid(),
      supplier_name text not null,
      document_no text,
      document_date date not null default current_date,
      due_date date,
      currency text not null default 'TRY',
      exchange_rate numeric(14, 6) not null default 1,
      payment_status text not null default 'unpaid',
      account_id uuid references public.yazilim_money_accounts(id),
      paid_at timestamptz,
      description text,
      category text,
      accounting_note text,
      subtotal numeric(14, 2) not null default 0,
      discount_total numeric(14, 2) not null default 0,
      tax_total numeric(14, 2) not null default 0,
      grand_total numeric(14, 2) not null default 0,
      receipt_name text,
      receipt_mime text,
      receipt_bytes bytea,
      created_at timestamptz not null default now()
    )
  `);
  await query(`
    create table if not exists public.yazilim_expense_items (
      id uuid primary key default gen_random_uuid(),
      expense_id uuid not null references public.yazilim_expenses(id) on delete cascade,
      service_name text not null,
      quantity numeric(14, 4) not null default 1,
      unit text not null default 'Adet',
      unit_price numeric(14, 4) not null default 0,
      tax_rate numeric(8, 4) not null default 20,
      discount_rate numeric(8, 4) not null default 0,
      line_total numeric(14, 2) not null default 0,
      description text,
      sort_order integer not null default 0
    )
  `);
  await query(`
    alter table public.yazilim_invoices
      add column if not exists logo_invoice_id text,
      add column if not exists logo_invoice_number text,
      add column if not exists logo_ettn text,
      add column if not exists logo_status text,
      add column if not exists logo_error text,
      add column if not exists logo_synced_at timestamptz
  `);
  for (const account of [
    ['Merkez Kasa', 'cash'],
    ['KUVEYT TÜRK KATILIM BANKASI A.Ş. - KUVEYTTÜRK TL', 'bank'],
    ['TÜRKİYE HALK BANKASI A.Ş. - TL', 'bank'],
  ]) {
    await query(
      `
        insert into public.yazilim_money_accounts (name, kind)
        values ($1, $2)
        on conflict (name) do nothing
      `,
      account,
    );
  }
  ready = true;
}

function parseItems(rawItems) {
  const rows = [];
  let subtotal = 0;
  let discountTotal = 0;
  let taxTotal = 0;
  for (const [index, item] of (Array.isArray(rawItems) ? rawItems : []).entries()) {
    const service = String(item.service_name || item.serviceName || '').trim();
    if (!service) continue;
    const quantity = num(item.quantity, 1);
    const unitPrice = num(item.unit_price ?? item.unitPrice, 0);
    const taxRate = num(item.tax_rate ?? item.taxRate, 20);
    const discountRate = num(item.discount_rate ?? item.discountRate, 0);
    const gross = round2(quantity * unitPrice);
    const discount = round2(gross * discountRate / 100);
    const net = round2(gross - discount);
    const tax = round2(net * taxRate / 100);
    subtotal += net;
    discountTotal += discount;
    taxTotal += tax;
    rows.push({
      service_name: service.slice(0, 120),
      quantity,
      unit: String(item.unit || 'Adet').slice(0, 24),
      unit_price: unitPrice,
      tax_rate: taxRate,
      discount_rate: discountRate,
      line_total: round2(net + tax),
      description: String(item.description || '').trim().slice(0, 240) || null,
      sort_order: index,
    });
  }
  return {
    rows,
    subtotal: round2(subtotal),
    discountTotal: round2(discountTotal),
    taxTotal: round2(taxTotal),
    grandTotal: round2(subtotal + taxTotal),
  };
}

const VAT_RATES = [0, 1, 5, 8, 9, 10, 16, 18, 19, 20];
const PLAIN_MONEY = String.raw`\d{1,3}(?:[.,]\d{3})+[.,]\d{2}|\d+[.,]\d{2}`;
const STAR_MONEY = String.raw`\*\s*(?:\d{1,3}(?:\s\d{3})+(?:[.,\s]\d{2})|\d+\s\d{2}|${PLAIN_MONEY})`;
const MONEY_TOKEN = String.raw`${STAR_MONEY}|${PLAIN_MONEY}`;

function foldTr(value) {
  return String(value || '')
    .replace(/İ/g, 'I')
    .replace(/ı/g, 'i')
    .replace(/Ş/g, 'S')
    .replace(/ş/g, 's')
    .replace(/Ğ/g, 'G')
    .replace(/ğ/g, 'g')
    .replace(/Ü/g, 'U')
    .replace(/ü/g, 'u')
    .replace(/Ö/g, 'O')
    .replace(/ö/g, 'o')
    .replace(/Ç/g, 'C')
    .replace(/ç/g, 'c');
}

function parseMoney(value) {
  const text = String(value || '').replace(/\*/g, '').trim();
  if (!text) return 0;
  const grouped = text.match(/^(\d{1,3}(?:[.,\s]\d{3})+)[.,\s](\d{2})$/);
  if (grouped) return num(`${grouped[1].replace(/[.,\s]/g, '')}.${grouped[2]}`);
  const euro = text.match(/^(\d{1,3}(?:,\d{3})+),(\d{2})$/);
  if (euro) return num(`${euro[1].replace(/,/g, '')}.${euro[2]}`);
  if (text.includes(',')) return num(text.replace(/[.\s]/g, '').replace(',', '.'));
  const spaced = text.match(/^\*?\s*(\d+)\s(\d{2})$/);
  if (spaced) return num(`${spaced[1]}.${spaced[2]}`);
  return num(text);
}

function moneyMatches(line) {
  const re = new RegExp(String.raw`(?:${MONEY_TOKEN})(?!\d)`, 'g');
  const rows = [];
  let match;
  while ((match = re.exec(String(line || '')))) {
    const token = match[0].replace(/^\*\s*/, '');
    const value = parseMoney(token);
    if (value > 0) rows.push({ raw: match[0], value, index: match.index });
  }
  return rows;
}

function moneyList(line) {
  return moneyMatches(line).map((row) => row.value);
}

function lineAmount(line) {
  const amounts = moneyList(line);
  return amounts.length ? amounts[amounts.length - 1] : 0;
}

function labeledAmount(raw, labels) {
  const re = new RegExp(labels, 'i');
  for (const line of String(raw || '').split(/\n+/)) {
    if (!re.test(foldTr(line))) continue;
    const amount = lineAmount(line);
    if (amount > 0) return amount;
  }
  return 0;
}

function vatRateFrom(text) {
  const raw = foldTr(text);
  const labeled = raw.match(/(?:kdv\s*)?%\s*0?(0|1|5|8|9|10|16|18|19|20)\b/i)
    || raw.match(/\bkdv\s*%?\s*0?(0|1|5|8|9|10|16|18|19|20)\b/i)
    || raw.match(/(?:^|\s)(?:x|\*)\s*0?(5|10|20)\b(?!\s*[.,]\d)/i)
    || raw.match(/\b(005|405|410)\b(?=\s+\*?)/);
  const trailing = raw.match(new RegExp(String.raw`\s(?:y0?)?(0|1|5|8|9|10|16|18|19|20)\s+(?:${PLAIN_MONEY})\s*$`, 'i'));
  const match = labeled || trailing;
  if (!match) return null;
  const token = String(match[1]);
  const rate = token === '005' || token === '405' ? 5 : token === '410' ? 10 : Number(token);
  return VAT_RATES.includes(rate) ? rate : null;
}

function guessService(name, supplier) {
  const pick = (text) => {
    if (/kırtasiye|kirtasiye|kalem|kağıt|kagit/.test(text)) return 'Kırtasiye Giderleri';
    if (/akaryakıt|akaryakit|benzin|motorin|otopark|hgs|ogs|ulaşım|ulasim/.test(text)) {
      return 'Yol, OGS, HGS, Ulaşım Giderleri';
    }
    if (/elektrik/.test(text)) return 'Elektrik Giderleri';
    if (/su fatur|iski/.test(text)) return 'Su Giderleri';
    if (/doğalgaz|dogalgaz|ısınma|isinma/.test(text)) return 'Isınma Giderleri';
    if (/telefon|turkcell|vodafone|türk telekom|turk telekom|internet/.test(text)) {
      return 'Haberleşme Giderleri';
    }
    if (/kira/.test(text)) return 'Kira Giderleri';
    if (/temizlik|deterjan/.test(text)) return 'Temizlik Giderleri';
    if (/yemek|restoran|lokanta|cafe|kahve|gıda|gida|ekmek|süt|sut|market|migros|a101|bim|şok|sok/.test(text)) {
      return 'Yemek Giderleri';
    }
    return '';
  };
  const line = String(name || '').toLocaleLowerCase('tr-TR');
  const firm = String(supplier || '').toLocaleLowerCase('tr-TR');
  return pick(line) || pick(firm) || 'Diğer Giderler';
}

function parseReceiptLines(raw) {
  const skip = /toplam|kdv|tarih|fis|fatura\s*no|belge|vkn|tckn|vergi\s*d|mersis|tel|adres|tesekkur|para ustu|nakit|kredi|banka|saat|kasiyer|z\s*no|eku|diger/i;
  const rows = [];
  for (const line of String(raw || '').split(/\n+/).map((item) => item.trim()).filter(Boolean)) {
    const folded = foldTr(line);
    if (skip.test(folded) || line.length < 4) continue;
    if (/^\d{8,}$/.test(line.replace(/\s/g, ''))) continue;
    const amounts = moneyMatches(line);
    if (!amounts.length) continue;
    const qtyMatch = line.match(new RegExp(String.raw`(\d+(?:[.,]\d+)?)\s*[x×]\s*(${PLAIN_MONEY})`, 'i'));
    const quantity = qtyMatch ? num(String(qtyMatch[1]).replace(',', '.'), 1) || 1 : 1;
    const unitGross = qtyMatch ? parseMoney(qtyMatch[2]) : amounts[0].value;
    const lineTotal = amounts[amounts.length - 1].value;
    let name = line;
    if (qtyMatch) name = name.replace(qtyMatch[0], ' ');
    for (const amount of amounts) name = name.replace(amount.raw, ' ');
    name = name
      .replace(/(?:kdv\s*)?%\s*0?(?:0|1|5|8|9|10|16|18|19|20)\b/gi, ' ')
      .replace(/(?:^|\s)(?:x|\*|410|005)\s*0?(?:5|10|20)\b/gi, ' ')
      .replace(/\b(?:410|405|005)\b/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    if (name.length < 2) continue;
    rows.push({
      name: name.slice(0, 120),
      quantity,
      unit_gross: unitGross || (quantity ? round2(lineTotal / quantity) : lineTotal),
      line_total: lineTotal,
      tax_rate: vatRateFrom(line),
    });
  }
  return rows;
}

function itemNetTotal(items) {
  return round2(items.reduce((sum, row) => sum + row.quantity * row.unit_price, 0));
}

function itemTaxTotal(items) {
  return round2(items.reduce((sum, row) => sum + row.quantity * row.unit_price * row.tax_rate / 100, 0));
}

function reconcileLines(lines, grandTotal, receiptAmounts) {
  if (!(grandTotal > 0) || !lines.length) return { lines, repaired: false };
  const sum = round2(lines.reduce((total, row) => total + row.line_total, 0));
  if (Math.abs(sum - grandTotal) <= 0.05) return { lines, repaired: false };
  const known = new Set((receiptAmounts || []).map((value) => round2(value)));
  const candidates = [];
  for (let index = 0; index < lines.length; index += 1) {
    const others = round2(lines.reduce((total, row, rowIndex) => (
      rowIndex === index ? total : total + row.line_total
    ), 0));
    const missing = round2(grandTotal - others);
    if (missing > 0.009 && Math.abs(missing - lines[index].line_total) > 0.05) {
      candidates.push({
        index,
        missing,
        known: known.has(missing),
        size: lines[index].line_total,
      });
    }
  }
  candidates.sort((a, b) => Number(b.known) - Number(a.known) || a.size - b.size);
  const chosen = candidates[0];
  if (!chosen) return { lines, repaired: false };
  return {
    lines: lines.map((row, index) => (
      index === chosen.index
        ? { ...row, quantity: 1, unit_gross: chosen.missing, line_total: chosen.missing }
        : row
    )),
    repaired: true,
  };
}

function parseReceiptText(text) {
  const raw = String(text || '');
  const folded = foldTr(raw);
  const dateMatch = raw.match(/(\d{2})[./](\d{2})[./](\d{4})/);
  const noMatch = folded.match(/(?:fis|fatura|belge)\s*(?:no|numara)?\s*[:#\-—–]*\s*[:#]?\s*([A-Z0-9\-\/]{3,})/i);
  const lines = raw.split(/\n+/).map((line) => line.trim()).filter((line) => line.length > 2);
  const supplier = (
    lines.find((line) => /ltd|a\.?\s*s\.?|sti|limited|ticaret/i.test(foldTr(line)))
    || lines.find((line) => !/^\d/.test(line) && !/fis|tarih|saat|tel/i.test(foldTr(line)))
    || lines[0]
    || ''
  ).replace(/[.,;:]+$/, '');
  const labeledSubtotal = labeledAmount(raw, 'ara\\s*toplam|aratopam|matrah|kdv\\s*haric');
  const taxTotal = labeledAmount(raw, 'top\\s*kdv|topkdv|toplam\\s*kdv|kdv\\s*tutari|hesaplanan\\s*kdv');
  const grandTotal = labeledAmount(raw, 'genel\\s*toplam|odenecek(?:\\s*tutar)?|toplam\\s*tutar')
    || labeledAmount(raw, '(?<!ara\\s)(?<!ara)(?<!top)toplam');
  const inclusiveLabeled = labeledSubtotal > 0 && grandTotal > 0 && Math.abs(labeledSubtotal - grandTotal) <= 0.05;
  const subtotal = inclusiveLabeled ? 0 : labeledSubtotal;
  const vatRows = [...folded.matchAll(/kdv\s*%?\s*v?\s*(0|1|5|8|9|10|16|18|19|20)\s*[:\-]?\s*([0-9.\s]+,[0-9]{2}|[0-9]+[.,\s][0-9]{2})/gi)]
    .map((match) => ({ rate: Number(match[1]), amount: parseMoney(match[2]) }));
  const parsedLines = parseReceiptLines(raw);
  const receiptAmounts = String(raw || '').split(/\n+/).flatMap((line) => moneyList(line));
  const rawLineSum = round2(parsedLines.reduce((sum, row) => sum + row.line_total, 0));
  const exclusiveGuess = subtotal > 0 && Math.abs(rawLineSum - subtotal) <= 0.05;
  const reconciled = exclusiveGuess
    ? { lines: parsedLines, repaired: false }
    : reconcileLines(parsedLines, grandTotal || labeledSubtotal, receiptAmounts);
  const lineSum = round2(reconciled.lines.reduce((sum, row) => sum + row.line_total, 0));
  const inclusive = !exclusiveGuess && (
    (grandTotal > 0 && Math.abs(lineSum - grandTotal) <= 0.05) || inclusiveLabeled
  );
  const exclusive = exclusiveGuess || (subtotal > 0 && Math.abs(lineSum - subtotal) <= 0.05);
  const defaultRate = vatRows.length === 1
    ? vatRows[0].rate
    : (taxTotal > 0 && grandTotal > taxTotal
      ? Math.round((taxTotal / (grandTotal - taxTotal)) * 100)
      : 20);
  const safeDefault = VAT_RATES.includes(defaultRate) ? defaultRate : 20;
  let items = reconciled.lines.map((row) => {
    const rate = row.tax_rate == null ? safeDefault : row.tax_rate;
    const grossUnit = row.unit_gross || row.line_total;
    const unitPrice = inclusive && !exclusive && rate > 0
      ? round2((grossUnit * row.quantity - round2(grossUnit * row.quantity * rate / (100 + rate))) / row.quantity)
      : grossUnit;
    return {
      service_name: guessService(row.name, supplier),
      quantity: row.quantity,
      unit: 'Adet',
      unit_price: unitPrice,
      tax_rate: rate,
      discount_rate: 0,
      description: row.name,
    };
  });
  items = fitInclusiveRates(items, taxTotal, inclusive && !exclusive);
  const itemGross = inclusive && !exclusive
    ? round2(items.reduce((sum, row) => sum + row.quantity * row.unit_price * (1 + row.tax_rate / 100), 0))
    : itemNetTotal(items);
  const linesMatch = exclusive
    ? Math.abs(itemNetTotal(items) - subtotal) <= 0.05 || Math.abs(rawLineSum - subtotal) <= 0.05
    : (grandTotal > 0 && (Math.abs(lineSum - grandTotal) <= 0.05 || Math.abs(itemGross - grandTotal) <= 0.08));
  let warning = '';
  if ((!items.length || !linesMatch) && (grandTotal > 0 || subtotal > 0)) {
    const net = taxTotal > 0 && grandTotal > taxTotal
      ? round2(grandTotal - taxTotal)
      : (subtotal > 0 ? subtotal : grandTotal);
    const rate = taxTotal > 0 && net > 0 ? Math.round((taxTotal / net) * 100) : safeDefault;
    items = [{
      service_name: guessService('', supplier),
      quantity: 1,
      unit: 'Adet',
      unit_price: net,
      tax_rate: VAT_RATES.includes(rate) ? rate : safeDefault,
      discount_rate: 0,
      description: supplier.slice(0, 120),
    }];
    warning = 'Satırlar toplamla uyuşmadı. Form fişteki KDV ve genel toplama göre dolduruldu.';
  } else if (reconciled.repaired) {
    warning = 'Bir satır fiş toplamına göre düzeltildi. Kaydetmeden önce kontrol edin.';
  }
  const computedTax = taxTotal || round2(vatRows.reduce((sum, row) => sum + row.amount, 0)) || itemTaxTotal(items);
  const computedGrand = grandTotal || round2((subtotal || itemNetTotal(items)) + computedTax);
  const computedSubtotal = computedGrand > computedTax
    ? round2(computedGrand - computedTax)
    : (subtotal || itemNetTotal(items));
  return {
    supplier_name: supplier.slice(0, 120),
    document_date: dateMatch ? `${dateMatch[3]}-${dateMatch[2]}-${dateMatch[1]}` : '',
    document_no: noMatch ? noMatch[1] : '',
    amount: computedGrand,
    subtotal: computedSubtotal,
    tax_total: computedTax,
    grand_total: computedGrand,
    vat: vatRows,
    items,
    line_sum: lineSum,
    reconciled: !warning || reconciled.repaired,
    warning,
    text: raw.slice(0, 4000),
  };
}

function fitInclusiveRates(items, taxTotal, inclusive) {
  if (!inclusive || !(taxTotal > 0) || !items.length) return items;
  const currentTax = itemTaxTotal(items);
  if (Math.abs(currentTax - taxTotal) <= 0.05) return items;
  for (let index = 0; index < items.length; index += 1) {
    for (const rate of VAT_RATES) {
      const next = items.map((row, rowIndex) => {
        if (rowIndex !== index) return row;
        const gross = round2(row.unit_price * (1 + row.tax_rate / 100));
        return {
          ...row,
          tax_rate: rate,
          unit_price: rate > 0 ? round2(gross / (1 + rate / 100)) : gross,
        };
      });
      if (Math.abs(itemTaxTotal(next) - taxTotal) <= 0.05) return next;
    }
  }
  return items;
}

function parseScore(parsed) {
  if (!parsed) return -1;
  let score = 0;
  if (parsed.grand_total > 0) score += 40;
  if (parsed.tax_total > 0) score += 30;
  if (parsed.document_date) score += 5;
  if (parsed.document_no) score += 5;
  score += Math.min(20, (parsed.items || []).length * 5);
  if (parsed.grand_total > 0 && Math.abs((parsed.line_sum || 0) - parsed.grand_total) <= 0.05) score += 50;
  if (parsed.warning) score -= 25;
  return score;
}

function pickBestParse(texts) {
  const parsedList = texts.map((text) => parseReceiptText(text)).filter((row) => row.text.trim());
  if (!parsedList.length) return parseReceiptText(texts.join('\n'));
  parsedList.sort((a, b) => parseScore(b) - parseScore(a));
  const best = parsedList[0];
  const merged = parseReceiptText(texts.join('\n'));
  const maxItems = Math.max(...parsedList.map((row) => (row.items || []).length), 0);
  if (
    parseScore(merged) > parseScore(best)
    && (merged.items || []).length <= maxItems
    && !merged.warning
  ) {
    return merged;
  }
  return best;
}

async function ocrImageTexts(buffer) {
  const { createWorker } = require('tesseract.js');
  const worker = await createWorker('tur', 1, { cachePath: '/tmp' });
  try {
    const texts = [];
    for (const psm of ['6', '4', '3']) {
      await worker.setParameters({
        tessedit_pageseg_mode: psm,
        preserve_interword_spaces: '1',
      });
      const result = await worker.recognize(buffer);
      const text = String((result && result.data && result.data.text) || '').trim();
      if (text) texts.push(text);
    }
    return texts;
  } finally {
    await worker.terminate();
  }
}

async function ocrImage(buffer) {
  const texts = await ocrImageTexts(buffer);
  return texts.join('\n');
}

async function readReceipt(buffer, mime) {
  const kind = String(mime || '').toLowerCase();
  let texts = [];
  if (kind.includes('pdf') || buffer.subarray(0, 4).toString() === '%PDF') {
    const { PDFParse } = require('pdf-parse');
    const parser = new PDFParse({ data: buffer });
    try {
      const result = await parser.getText();
      const text = String((result && (result.text || result)) || '');
      if (text.trim().length > 40) texts = [text];
      else {
        const shots = await parser.getScreenshot({ first: 1, scale: 2, imageBuffer: true });
        const page = shots && shots.pages && shots.pages[0];
        if (page && page.data) texts = await ocrImageTexts(Buffer.from(page.data));
      }
    } finally {
      if (typeof parser.destroy === 'function') await parser.destroy();
    }
  } else {
    texts = await ocrImageTexts(buffer);
  }
  if (!texts.length) throw new Error('Fiş yazısı okunamadı.');
  return pickBestParse(texts);
}

async function loadLogoSendMode() {
  await query(`
    create table if not exists public.yazilim_app_settings (
      key text primary key,
      value text not null,
      updated_at timestamptz not null default now()
    )
  `);
  const result = await query(
    `select value from public.yazilim_app_settings where key = 'logo_send_mode'`,
  );
  return result.rows[0] && result.rows[0].value === 'manual' ? 'manual' : 'auto';
}

async function saveLogoSendMode(mode) {
  const value = String(mode || '').trim() === 'manual' ? 'manual' : 'auto';
  await loadLogoSendMode();
  await query(
    `
      insert into public.yazilim_app_settings (key, value, updated_at)
      values ('logo_send_mode', $1, now())
      on conflict (key) do update set value = excluded.value, updated_at = now()
    `,
    [value],
  );
  return value;
}

async function listAccounts() {
  const result = await query(`
    select id, name, kind, currency
    from public.yazilim_money_accounts
    where is_active = true
    order by kind, name
  `);
  return result.rows;
}

async function deleteExpense(id) {
  const result = await query(
    `delete from public.yazilim_expenses where id = $1 returning id`,
    [id],
  );
  return Boolean(result.rows[0]);
}

function normalizeReceiptMime(mime, name) {
  const raw = String(mime || '').trim().toLowerCase();
  const file = String(name || '').toLowerCase();
  if (raw === 'image/jpg' || raw === 'image/pjpeg' || file.endsWith('.jpg') || file.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (raw === 'image/png' || file.endsWith('.png')) return 'image/png';
  if (raw === 'image/webp' || file.endsWith('.webp')) return 'image/webp';
  if (raw === 'application/pdf' || file.endsWith('.pdf')) return 'application/pdf';
  return raw || 'application/octet-stream';
}

async function listExpenses() {
  const result = await query(`
    select e.id, e.supplier_name, e.document_no, e.document_date, e.due_date,
           e.currency, e.payment_status, e.grand_total, e.category, e.accounting_note,
           e.description, e.receipt_name, e.receipt_mime,
           (e.receipt_bytes is not null) as has_receipt,
           a.name as account_name
    from public.yazilim_expenses e
    left join public.yazilim_money_accounts a on a.id = e.account_id
    order by e.document_date desc, e.created_at desc
    limit 300
  `);
  return result.rows;
}

async function loadExpense(id) {
  const expense = await query(
    `
      select e.*, a.name as account_name,
             (e.receipt_bytes is not null) as has_receipt
      from public.yazilim_expenses e
      left join public.yazilim_money_accounts a on a.id = e.account_id
      where e.id = $1
    `,
    [id],
  );
  if (!expense.rows[0]) return null;
  const items = await query(
    `select * from public.yazilim_expense_items where expense_id = $1 order by sort_order, id`,
    [id],
  );
  const row = expense.rows[0];
  delete row.receipt_bytes;
  row.receipt_mime = normalizeReceiptMime(row.receipt_mime, row.receipt_name);
  return { ...row, items: items.rows };
}

async function loadExpenseReceipt(id) {
  const result = await query(
    `
      select receipt_name, receipt_mime, receipt_bytes
      from public.yazilim_expenses
      where id = $1
    `,
    [id],
  );
  const row = result.rows[0];
  if (!row || !row.receipt_bytes) return null;
  const bytes = Buffer.isBuffer(row.receipt_bytes)
    ? row.receipt_bytes
    : Buffer.from(row.receipt_bytes);
  return {
    name: row.receipt_name || 'fis',
    mime: normalizeReceiptMime(row.receipt_mime, row.receipt_name),
    base64: bytes.toString('base64'),
  };
}

async function listMonthExpenses(month) {
  const period = String(month || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) throw new Error('Ay YYYY-AA olmalı.');
  const start = `${period}-01`;
  const expenses = await query(
    `
      select e.id, e.supplier_name, e.document_no, e.document_date, e.due_date,
             e.payment_status, e.subtotal, e.discount_total, e.tax_total, e.grand_total,
             e.category, e.description, e.accounting_note, e.receipt_name, e.receipt_mime,
             (e.receipt_bytes is not null) as has_receipt,
             a.name as account_name
      from public.yazilim_expenses e
      left join public.yazilim_money_accounts a on a.id = e.account_id
      where e.document_date >= $1::date
        and e.document_date < ($1::date + interval '1 month')
      order by e.document_date, e.document_no, e.created_at
    `,
    [start],
  );
  const items = await query(
    `
      select i.expense_id, i.service_name, i.quantity, i.unit, i.unit_price,
             i.tax_rate, i.discount_rate, i.line_total, i.description, i.sort_order
      from public.yazilim_expense_items i
      join public.yazilim_expenses e on e.id = i.expense_id
      where e.document_date >= $1::date
        and e.document_date < ($1::date + interval '1 month')
      order by e.document_date, i.sort_order, i.id
    `,
    [start],
  );
  const byExpense = new Map();
  for (const item of items.rows) {
    const list = byExpense.get(item.expense_id) || [];
    list.push(item);
    byExpense.set(item.expense_id, list);
  }
  return expenses.rows.map((row) => ({
    ...row,
    receipt_mime: normalizeReceiptMime(row.receipt_mime, row.receipt_name),
    items: byExpense.get(row.id) || [],
  }));
}

async function saveExpense(body) {
  const supplier = String(body.supplier_name || body.supplierName || '').trim();
  if (!supplier) throw new Error('Mal / hizmet veren gerekli.');
  const parsed = parseItems(body.items);
  if (!parsed.rows.length) throw new Error('En az bir hizmet satırı gerekli.');
  if (parsed.grandTotal <= 0) throw new Error('Gider tutarı geçersiz.');
  const paid = String(body.payment_status || body.paymentStatus || '') === 'paid';
  const accountId = String(body.account_id || body.accountId || '').trim() || null;
  if (paid && !accountId) throw new Error('Ödenen gider için kasa veya banka seçin.');
  const id = String(body.id || '').trim();
  const values = [
    supplier.slice(0, 160),
    String(body.document_no || body.documentNo || '').trim().slice(0, 60) || null,
    String(body.document_date || body.documentDate || '').trim() || null,
    String(body.due_date || body.dueDate || '').trim() || null,
    String(body.currency || 'TRY').toUpperCase() === 'TL' ? 'TRY' : String(body.currency || 'TRY').toUpperCase(),
    num(body.exchange_rate ?? body.exchangeRate, 1) || 1,
    paid ? 'paid' : 'unpaid',
    paid ? accountId : null,
    String(body.description || '').trim().slice(0, 500) || null,
    String(body.category || '').trim().slice(0, 80) || null,
    String(body.accounting_note || body.accountingNote || '').trim().slice(0, 500) || null,
    parsed.subtotal,
    parsed.discountTotal,
    parsed.taxTotal,
    parsed.grandTotal,
  ];
  let expenseId = id;
  if (id) {
    await query(
      `
        update public.yazilim_expenses set
          supplier_name = $2, document_no = $3, document_date = coalesce($4::date, document_date),
          due_date = $5::date, currency = $6, exchange_rate = $7, payment_status = $8,
          account_id = $9, paid_at = case when $8 = 'paid' then coalesce(paid_at, now()) else null end,
          description = $10, category = $11, accounting_note = $12,
          subtotal = $13, discount_total = $14, tax_total = $15, grand_total = $16
        where id = $1
      `,
      [id, ...values],
    );
    await query(`delete from public.yazilim_expense_items where expense_id = $1`, [id]);
  } else {
    const inserted = await query(
      `
        insert into public.yazilim_expenses (
          supplier_name, document_no, document_date, due_date, currency, exchange_rate,
          payment_status, account_id, paid_at, description, category, accounting_note,
          subtotal, discount_total, tax_total, grand_total
        ) values (
          $1, $2, coalesce($3::date, current_date), $4::date, $5, $6,
          $7, $8, case when $7 = 'paid' then now() else null end, $9, $10, $11,
          $12, $13, $14, $15
        )
        returning id
      `,
      values,
    );
    expenseId = inserted.rows[0].id;
  }
  for (const row of parsed.rows) {
    await query(
      `
        insert into public.yazilim_expense_items (
          expense_id, service_name, quantity, unit, unit_price, tax_rate,
          discount_rate, line_total, description, sort_order
        ) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
      `,
      [
        expenseId, row.service_name, row.quantity, row.unit, row.unit_price, row.tax_rate,
        row.discount_rate, row.line_total, row.description, row.sort_order,
      ],
    );
  }
  const receipt = String(body.receiptBase64 || '').replace(/^data:[^;]+;base64,/, '');
  if (receipt) {
    const bytes = Buffer.from(receipt, 'base64');
    if (bytes.length > 4 * 1024 * 1024) throw new Error('Fiş 4 MB’dan büyük olamaz.');
    await query(
      `
        update public.yazilim_expenses
        set receipt_bytes = $2, receipt_name = $3, receipt_mime = $4
        where id = $1
      `,
      [
        expenseId,
        bytes,
        String(body.receiptName || 'fis').slice(0, 120),
        String(body.receiptMime || 'application/octet-stream').slice(0, 80),
      ],
    );
  }
  return loadExpense(expenseId);
}

async function expenseReport(from, to) {
  const result = await query(
    `
      select e.document_date, e.supplier_name, e.document_no, e.payment_status,
             e.grand_total, e.category, a.name as account_name,
             coalesce(i.service_name, 'Diğer Giderler') as service_name,
             coalesce(i.line_total, e.grand_total) as line_total
      from public.yazilim_expenses e
      left join public.yazilim_money_accounts a on a.id = e.account_id
      left join public.yazilim_expense_items i on i.expense_id = e.id
      where ($1::date is null or e.document_date >= $1::date)
        and ($2::date is null or e.document_date <= $2::date)
      order by e.document_date, e.supplier_name
    `,
    [from || null, to || null],
  );
  const byService = {};
  let paid = 0;
  let unpaid = 0;
  for (const row of result.rows) {
    byService[row.service_name] = round2(
      (byService[row.service_name] || 0) + Number(row.line_total || row.grand_total || 0),
    );
  }
  const expenses = await query(
    `
      select payment_status, grand_total
      from public.yazilim_expenses
      where ($1::date is null or document_date >= $1::date)
        and ($2::date is null or document_date <= $2::date)
    `,
    [from || null, to || null],
  );
  for (const row of expenses.rows) {
    if (row.payment_status === 'paid') paid += Number(row.grand_total || 0);
    else unpaid += Number(row.grand_total || 0);
  }
  return {
    rows: result.rows,
    paid: round2(paid),
    unpaid: round2(unpaid),
    total: round2(paid + unpaid),
    count: expenses.rows.length,
    byService,
  };
}

module.exports = {
  SERVICE_NAMES,
  ensureExpenseTables,
  listAccounts,
  listExpenses,
  loadExpense,
  loadExpenseReceipt,
  listMonthExpenses,
  saveExpense,
  deleteExpense,
  readReceipt,
  parseReceiptText,
  loadLogoSendMode,
  saveLogoSendMode,
  expenseReport,
};
