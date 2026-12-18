const crypto = require('crypto');
const https = require('https');

// Kuveyt Türk 3D Model. Mevcut Microvise Innovation sanal POS'undan ayrıdır.
// Hash: base64(sha1(raw)). PHP örneğindeki ikinci sha1 argümanı ham çıktı içindir.

const TEST_PAY_URL =
  'https://boatest.kuveytturk.com.tr/boa.virtualpos.services/Home/ThreeDModelPayGate';
const TEST_PROVISION_URL =
  'https://boatest.kuveytturk.com.tr/boa.virtualpos.services/Home/ThreeDModelProvisionGate';
const LIVE_PAY_URL =
  'https://sanalpos.kuveytturk.com.tr/ServiceGateWay/Home/ThreeDModelPayGate';
const LIVE_PROVISION_URL =
  'https://sanalpos.kuveytturk.com.tr/ServiceGateWay/Home/ThreeDModelProvisionGate';
const TEST_REVERSAL_URL =
  'https://boatest.kuveytturk.com.tr/BOA.Integration.WCFService/BOA.Integration.VirtualPos/VirtualPosService.svc/Basic';
const LIVE_REVERSAL_URL =
  'https://boa.kuveytturk.com.tr/BOA.Integration.WCFService/BOA.Integration.VirtualPos/VirtualPosService.svc/Basic';

function digitsOnly(value) {
  return String(value || '').replace(/\D/g, '');
}

// V0003007 kaydı bankaya 0003007 gider. Harf XML'de tamsayı hatası açar; baştaki sıfırlar durur.
function bankInteger(value) {
  return digitsOnly(value);
}

function sha1Base64(value) {
  return crypto.createHash('sha1').update(String(value), 'utf8').digest('base64');
}

function kuveytMode() {
  const raw = String(process.env.KUVEYT_POS_MODE || 'test').trim().toLowerCase();
  return raw === 'live' || raw === 'production' ? 'live' : 'test';
}

function kuveytConfigFromEnv() {
  const mode = kuveytMode();
  const testDefaults =
    mode === 'test'
      ? {
          customerId: '97228291',
          merchantId: '57902',
          userName: 'TEPKVT2021',
          password: 'api123',
        }
      : {
          customerId: '',
          merchantId: '',
          userName: '',
          password: '',
        };
  return {
    mode,
    customerId: String(process.env.KUVEYT_CUSTOMER_ID || testDefaults.customerId).trim(),
    merchantId: String(process.env.KUVEYT_MERCHANT_ID || testDefaults.merchantId).trim(),
    userName: String(process.env.KUVEYT_USERNAME || testDefaults.userName).trim(),
    password: String(process.env.KUVEYT_PASSWORD || testDefaults.password),
    payUrl: mode === 'live' ? LIVE_PAY_URL : TEST_PAY_URL,
    provisionUrl: mode === 'live' ? LIVE_PROVISION_URL : TEST_PROVISION_URL,
    reversalUrl: mode === 'live' ? LIVE_REVERSAL_URL : TEST_REVERSAL_URL,
  };
}

/** Ortam değişkenleri + test sandbox varsayılanları (senkron). */
function kuveytConfig() {
  return kuveytConfigFromEnv();
}

/**
 * Önce public.yazilim_pos_settings, sonra ortam değişkenleri.
 * Innovation sanal POS veya finance tablolarına dokunmaz.
 */
async function loadKuveytConfig(queryFn) {
  const envFallback = kuveytConfigFromEnv();
  if (typeof queryFn !== 'function') return envFallback;
  try {
    await queryFn(`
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
    const result = await queryFn(
      `
        select mode, kuveyt_customer_id, merchant_id, user_name, password
        from public.yazilim_pos_settings
        order by updated_at desc
        limit 1
      `,
    );
    const row = result.rows[0];
    if (!row) return envFallback;
    const mode =
      String(row.mode || '').trim().toLowerCase() === 'live' ? 'live' : 'test';
    const merged = {
      mode,
      customerId: bankInteger(row.kuveyt_customer_id) || bankInteger(envFallback.customerId),
      merchantId: bankInteger(row.merchant_id) || bankInteger(envFallback.merchantId),
      userName: String(row.user_name || envFallback.userName).trim(),
      password: row.password != null && String(row.password).length > 0
        ? String(row.password)
        : envFallback.password,
      payUrl: mode === 'live' ? LIVE_PAY_URL : TEST_PAY_URL,
      provisionUrl: mode === 'live' ? LIVE_PROVISION_URL : TEST_PROVISION_URL,
      reversalUrl: mode === 'live' ? LIVE_REVERSAL_URL : TEST_REVERSAL_URL,
    };
  return merged;
  } catch (_) {
    return envFallback;
  }
}

function kuveytConfigError(config = kuveytConfigFromEnv()) {
  if (!config.customerId || !config.merchantId || !config.userName || !config.password) {
    return 'Kuveyt Türk sanal POS bilgisi yok. KUVEYT_CUSTOMER_ID, KUVEYT_MERCHANT_ID, KUVEYT_USERNAME ve KUVEYT_PASSWORD tanımlayın.';
  }
  return '';
}

function hashedPassword(password) {
  return sha1Base64(password);
}

function payHash({ merchantId, merchantOrderId, amount, okUrl, failUrl, userName, password }) {
  return sha1Base64(
    `${merchantId}${merchantOrderId}${amount}${okUrl}${failUrl}${userName}${hashedPassword(password)}`,
  );
}

function provisionHash({ merchantId, merchantOrderId, amount, userName, password }) {
  return sha1Base64(
    `${merchantId}${merchantOrderId}${amount}${userName}${hashedPassword(password)}`,
  );
}

function xmlEscape(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function currencyCode(currency) {
  const code = String(currency || 'TRY').trim().toUpperCase();
  if (code === 'USD') return '0840';
  if (code === 'EUR') return '0978';
  return '0949';
}

function toMinorAmount(amount) {
  const value = Number(amount);
  if (!Number.isFinite(value) || value <= 0) return 0;
  return Math.round(value * 100);
}

function ipv4(value) {
  const match = String(value || '').match(/\b(?:\d{1,3}\.){3}\d{1,3}\b/);
  if (!match) return '127.0.0.1';
  const parts = match[0].split('.');
  if (parts.some((part) => Number(part) > 255)) return '127.0.0.1';
  return match[0];
}

function cardTypeFromNumber(cardNumber) {
  const digits = String(cardNumber || '').replace(/\D/g, '');
  if (digits.startsWith('4')) return 'Visa';
  if (digits.startsWith('9792')) return 'Troy';
  return 'MasterCard';
}

function buildPayXml({
  config,
  okUrl,
  failUrl,
  card,
  amountMinor,
  merchantOrderId,
  currency,
  holder,
  clientIp,
}) {
  const merchantId = bankInteger(config.merchantId);
  const customerId = bankInteger(config.customerId);
  const amount = String(Math.round(Number(amountMinor) || 0));
  const hash = payHash({
    merchantId,
    merchantOrderId,
    amount,
    okUrl,
    failUrl,
    userName: config.userName,
    password: config.password,
  });
  const phone = String(holder.phone || '').replace(/\D/g, '');
  const subscriber = phone.startsWith('90') ? phone.slice(2, 12) : phone.slice(-10);
  return (
    '<KuveytTurkVPosMessage xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">' +
    '<APIVersion>TDV2.0.0</APIVersion>' +
    `<OkUrl>${xmlEscape(okUrl)}</OkUrl>` +
    `<FailUrl>${xmlEscape(failUrl)}</FailUrl>` +
    `<HashData>${xmlEscape(hash)}</HashData>` +
    `<MerchantId>${xmlEscape(merchantId)}</MerchantId>` +
    `<CustomerId>${xmlEscape(customerId)}</CustomerId>` +
    `<UserName>${xmlEscape(config.userName)}</UserName>` +
    `<CardNumber>${xmlEscape(card.number)}</CardNumber>` +
    `<CardExpireDateYear>${xmlEscape(card.year)}</CardExpireDateYear>` +
    `<CardExpireDateMonth>${xmlEscape(card.month)}</CardExpireDateMonth>` +
    `<CardCVV2>${xmlEscape(card.cvv)}</CardCVV2>` +
    `<CardHolderName>${xmlEscape(card.name)}</CardHolderName>` +
    `<CardType>${xmlEscape(cardTypeFromNumber(card.number))}</CardType>` +
    '<BatchID>0</BatchID>' +
    '<TransactionType>Sale</TransactionType>' +
    '<InstallmentCount>0</InstallmentCount>' +
    `<Amount>${xmlEscape(amount)}</Amount>` +
    `<DisplayAmount>${xmlEscape(amount)}</DisplayAmount>` +
    `<CurrencyCode>${xmlEscape(currencyCode(currency))}</CurrencyCode>` +
    `<MerchantOrderId>${xmlEscape(merchantOrderId)}</MerchantOrderId>` +
    '<TransactionSecurity>3</TransactionSecurity>' +
    '<DeviceData>' +
    '<DeviceChannel>02</DeviceChannel>' +
    `<ClientIP>${xmlEscape(ipv4(clientIp))}</ClientIP>` +
    '</DeviceData>' +
    '<CardHolderData>' +
    `<BillAddrCity>${xmlEscape(holder.city || 'İstanbul')}</BillAddrCity>` +
    '<BillAddrCountry>792</BillAddrCountry>' +
    `<BillAddrLine1>${xmlEscape(holder.address || 'Merkez')}</BillAddrLine1>` +
    `<BillAddrPostCode>${xmlEscape(holder.postCode || '34000')}</BillAddrPostCode>` +
    `<BillAddrState>${xmlEscape(holder.state || '34')}</BillAddrState>` +
    `<Email>${xmlEscape(holder.email || 'odeme@microvise.net')}</Email>` +
    '<MobilePhone>' +
    '<Cc>90</Cc>' +
    `<Subscriber>${xmlEscape(subscriber || '5000000000')}</Subscriber>` +
    '</MobilePhone>' +
    '</CardHolderData>' +
    '</KuveytTurkVPosMessage>'
  );
}

function buildProvisionXml({
  config,
  amountMinor,
  merchantOrderId,
  currency,
  md,
  merchantId,
  customerId,
  currencyCodeValue,
  amount,
}) {
  const merchant = bankInteger(merchantId || config.merchantId);
  const customer = bankInteger(customerId || config.customerId);
  const amountText = String(amount || Math.round(Number(amountMinor) || 0));
  const currencyText = String(currencyCodeValue || currencyCode(currency));
  const hash = provisionHash({
    merchantId: merchant,
    merchantOrderId,
    amount: amountText,
    userName: config.userName,
    password: config.password,
  });
  return (
    '<KuveytTurkVPosMessage xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">' +
    '<APIVersion>1.0.0</APIVersion>' +
    `<HashData>${xmlEscape(hash)}</HashData>` +
    `<MerchantId>${xmlEscape(merchant)}</MerchantId>` +
    `<CustomerId>${xmlEscape(customer)}</CustomerId>` +
    `<UserName>${xmlEscape(config.userName)}</UserName>` +
    '<TransactionType>Sale</TransactionType>' +
    '<InstallmentCount>0</InstallmentCount>' +
    `<CurrencyCode>${xmlEscape(currencyText)}</CurrencyCode>` +
    `<Amount>${xmlEscape(amountText)}</Amount>` +
    `<MerchantOrderId>${xmlEscape(merchantOrderId)}</MerchantOrderId>` +
    '<TransactionSecurity>3</TransactionSecurity>' +
    '<KuveytTurkVPosAdditionalData>' +
    '<AdditionalData>' +
    '<Key>MD</Key>' +
    `<Data>${xmlEscape(md)}</Data>` +
    '</AdditionalData>' +
    '</KuveytTurkVPosAdditionalData>' +
    '</KuveytTurkVPosMessage>'
  );
}

function soapTag(name, value) {
  return `<ser:${name}>${xmlEscape(value)}</ser:${name}>`;
}

function buildReversalSoap({
  config,
  kind,
  merchantId,
  customerId,
  merchantOrderId,
  orderId,
  amountMinor,
  currency,
  provisionNumber,
  rrn,
  stan,
}) {
  const merchant = bankInteger(merchantId || config.merchantId);
  const customer = bankInteger(customerId || config.customerId);
  const amount = String(Math.round(Number(amountMinor) || 0));
  const hash = provisionHash({
    merchantId: merchant,
    merchantOrderId,
    amount,
    userName: config.userName,
    password: config.password,
  });
  const displayAmount = kind === 'SaleReversal' ? amount : '0';
  return (
    '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ser="http://boa.net/BOA.Integration.VirtualPos/Service">' +
    '<soapenv:Body>' +
    `<ser:${kind}>` +
    '<ser:request>' +
    soapTag('IsFromExternalNetwork', 'true') +
    soapTag('BusinessKey', '0') +
    soapTag('ResourceId', '0') +
    soapTag('ActionId', '0') +
    soapTag('LanguageId', '0') +
    soapTag('CustomerId', customer) +
    soapTag('MailOrTelephoneOrder', 'true') +
    soapTag('Amount', amount) +
    soapTag('MerchantId', merchant) +
    soapTag('OrderId', orderId) +
    soapTag('RRN', rrn) +
    soapTag('Stan', stan) +
    soapTag('ProvisionNumber', provisionNumber) +
    '<ser:VPosMessage>' +
    soapTag('APIVersion', 'TDV2.0.0') +
    soapTag('InstallmentMaturityCommisionFlag', '0') +
    soapTag('HashData', hash) +
    soapTag('MerchantId', merchant) +
    soapTag('SubMerchantId', '0') +
    soapTag('CustomerId', customer) +
    soapTag('UserName', config.userName) +
    soapTag('CardType', 'Visa') +
    soapTag('BatchID', '0') +
    soapTag('TransactionType', kind) +
    soapTag('InstallmentCount', '0') +
    soapTag('Amount', amount) +
    soapTag('DisplayAmount', displayAmount) +
    soapTag('CancelAmount', amount) +
    soapTag('MerchantOrderId', merchantOrderId) +
    soapTag('FECAmount', '0') +
    soapTag('CurrencyCode', currencyCode(currency)) +
    soapTag('QeryId', '0') +
    soapTag('DebtId', '0') +
    soapTag('SurchargeAmount', '0') +
    soapTag('SGKDebtAmount', '0') +
    soapTag('TransactionSecurity', '1') +
    '</ser:VPosMessage>' +
    '</ser:request>' +
    `</ser:${kind}>` +
    '</soapenv:Body>' +
    '</soapenv:Envelope>'
  );
}

function reversalSoapAction(kind) {
  return `http://boa.net/BOA.Integration.VirtualPos/Service/IVirtualPosService/${kind}`;
}

function postXmlViaRelay(relayUrl, token, url, xml, extraHeaders) {
  const relay = new URL(relayUrl);
  const body = Buffer.from(xml, 'utf8');
  const ca = String(process.env.KUVEYT_RELAY_CA || '').trim();
  const headers = {
    'Content-Type': 'application/xml',
    'Content-Length': body.length,
    Authorization: `Bearer ${token}`,
    'X-Kuveyt-Url': url,
    ...(extraHeaders || {}),
  };
  return new Promise((resolve, reject) => {
    const req = https.request(
      {
        protocol: relay.protocol,
        hostname: relay.hostname,
        port: relay.port || 443,
        path: `${relay.pathname}${relay.search}`,
        method: 'POST',
        ca: ca || undefined,
        servername: relay.hostname,
        headers,
        timeout: 50000,
      },
      (res) => {
        const parts = [];
        res.on('data', (chunk) => parts.push(chunk));
        res.on('end', () => {
          const text = Buffer.concat(parts).toString('utf8');
          if (res.statusCode !== 200) {
            const detail = text.replace(/\s+/g, ' ').trim().slice(0, 180);
            reject(new Error(`Ofis ileticisi yanıtı ${res.statusCode || 0}${detail ? `: ${detail}` : ''}`));
            return;
          }
          resolve(text);
        });
      },
    );
    req.on('timeout', () => req.destroy(new Error('Ofis ileticisi zaman aşımı')));
    req.on('error', reject);
    req.end(body);
  });
}

async function postXml(url, xml) {
  return postBank(url, xml, { 'Content-Type': 'application/xml' });
}

async function postBank(url, body, headers) {
  const relay = String(process.env.KUVEYT_RELAY_URL || '').trim();
  const token = String(process.env.KUVEYT_RELAY_TOKEN || '').trim();
  if (relay && token) {
    const extra = {};
    if (headers['Content-Type'] && headers['Content-Type'] !== 'application/xml') {
      extra['X-Kuveyt-Content-Type'] = headers['Content-Type'];
    }
    if (headers.SOAPAction) extra['X-Kuveyt-SoapAction'] = headers.SOAPAction;
    return postXmlViaRelay(relay, token, url, body, extra);
  }
  const response = await fetch(url, {
    method: 'POST',
    redirect: 'manual',
    headers: {
      ...headers,
      'Content-Length': Buffer.byteLength(body).toString(),
    },
    body,
  });
  return response.text();
}

function reversalLooksUseful(xml) {
  const result = reversalResult(xml);
  return Boolean(result.code || result.message || /Envelope|Fault/i.test(String(xml || '')));
}

async function postReversal(config, kind, soap) {
  const headers = {
    'Content-Type': 'text/xml; charset=UTF-8',
    SOAPAction: reversalSoapAction(kind),
  };
  const basic = String(config.reversalUrl || '').replace(/\/$/, '');
  const withBasic = basic.endsWith('/Basic') ? basic : `${basic}/Basic`;
  const plain = withBasic.replace(/\/Basic$/, '');
  const first = await postBank(withBasic, soap, headers);
  if (reversalLooksUseful(first)) return first;
  try {
    const second = await postBank(plain, soap, headers);
    return reversalLooksUseful(second) ? second : first || second;
  } catch (error) {
    if (first) return first;
    throw error;
  }
}

function decodeXml(value) {
  return String(value || '')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, '&');
}

function xmlTag(xml, tag) {
  const match = String(xml || '').match(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, 'i'));
  return match ? decodeXml(match[1].trim()) : '';
}

function xmlTagAny(xml, tag) {
  const match = String(xml || '').match(
    new RegExp(`<(?:[\\w.-]+:)?${tag}(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[\\w.-]+:)?${tag}>`, 'i'),
  );
  return match ? decodeXml(match[1].trim()) : '';
}

function reversalResult(xml) {
  const code = xmlTagAny(xml, 'ResponseCode');
  const message =
    xmlTagAny(xml, 'ErrorMessage') || xmlTagAny(xml, 'ResponseMessage') || xmlTagAny(xml, 'faultstring');
  return { code, message, ok: code === '00' };
}

module.exports = {
  kuveytConfig,
  kuveytConfigFromEnv,
  loadKuveytConfig,
  kuveytConfigError,
  sha1Base64,
  payHash,
  provisionHash,
  toMinorAmount,
  currencyCode,
  buildPayXml,
  buildProvisionXml,
  buildReversalSoap,
  postXml,
  postReversal,
  reversalResult,
  xmlTag,
  xmlTagAny,
};
