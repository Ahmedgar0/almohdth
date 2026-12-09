import { orderTotals } from './fees'
import { num, sar, CARRIERS, shipText } from './format'
import { countryName } from './countries'

export const waLink = (o, text) =>
  `https://wa.me/${o.phone_dial}${o.phone}${text ? `?text=${encodeURIComponent(text)}` : ''}`

export const allUnavailable = (o) => o.items.length > 0 && o.items.every((i) => i.status === 'unavailable')

export function addressText(o) {
  if (o.country === 'SA') return [o.short_address, o.address_notes].filter(Boolean).join(' — ')
  return [o.address_line, o.city, o.postal_code, countryName(o.country), o.address_notes].filter(Boolean).join('، ')
}

/* ===================== رسائل واتساب القابلة للتخصيص ===================== */
// كل رسالة نص فيه متغيرات بين قوسين {}، والسطر الذي تبقى متغيراته فارغة يُحذف تلقائياً

export const MESSAGE_TYPES = {
  quote: 'إرسال المبلغ ورابط الدفع',
  reminder: 'تذكير بالدفع',
  paid: 'تأكيد استلام الدفع',
  shipped: 'إشعار الشحن',
  unavailable: 'الكتب غير متوفرة',
}

export const MESSAGE_VARS = {
  '{الاسم}': 'الاسم الأول للعميل',
  '{الاسم_الكامل}': 'الاسم الكامل',
  '{رقم_الطلب}': 'رقم الطلب',
  '{المعرض}': 'اسم المعرض',
  '{المتجر}': 'اسم المتجر',
  '{الكتب_المتوفرة}': 'قائمة الكتب المتوفرة بأسعارها',
  '{الكتب_غير_المتوفرة}': 'قائمة الكتب غير المتوفرة',
  '{قيمة_الكتب}': 'مجموع أسعار الكتب',
  '{رسوم_الخدمة}': 'رسوم الخدمة',
  '{الشحن}': 'تكلفة الشحن',
  '{شركة_الشحن}': 'اسم شركة الشحن',
  '{المبلغ_الكامل}': 'المبلغ الكامل',
  '{رابط_الدفع}': 'رابط الدفع',
  '{مهلة_الدفع}': 'مهلة الدفع بالساعات',
  '{رقم_الشحنة}': 'رقم الشحنة',
  '{موعد_التوصيل}': 'موعد إيصال الطلبات من الإعدادات',
}

export const DEFAULT_TEMPLATES = {
  quote: `السلام عليكم {الاسم}،
طلبك رقم {رقم_الطلب} من {المعرض} جاهز:

الكتب المتوفرة:
{الكتب_المتوفرة}

غير متوفرة في المعرض:
{الكتب_غير_المتوفرة}

قيمة الكتب: {قيمة_الكتب}
رسوم الخدمة: {رسوم_الخدمة}
الشحن ({شركة_الشحن}): {الشحن}
المبلغ الكامل: {المبلغ_الكامل}

رابط الدفع: {رابط_الدفع}

صلاحية رابط الدفع {مهلة_الدفع} ساعة، ونشتري الكتب فور إتمام الدفع.
إن أردت حذف أي كتاب من الطلب فأخبرنا قبل الدفع.
{المتجر}`,
  reminder: `السلام عليكم {الاسم}،
تذكير بطلبك رقم {رقم_الطلب}: المبلغ {المبلغ_الكامل} بانتظار الدفع.
رابط الدفع: {رابط_الدفع}
الكتب في المعرض محدودة، وننصح بالدفع قريباً حتى لا تنفد.
{المتجر}`,
  paid: `السلام عليكم {الاسم}،
استلمنا دفعتك لطلب رقم {رقم_الطلب}، شكراً لك.
فريقنا يجهّز طلبك الآن، وسنبلغك فور شحنه.
موعد إيصال الطلبات: {موعد_التوصيل}
{المتجر}`,
  shipped: `السلام عليكم {الاسم}،
شُحن طلبك رقم {رقم_الطلب} عبر {شركة_الشحن}.
رقم الشحنة: {رقم_الشحنة}
شكراً لثقتك.
{المتجر}`,
  unavailable: `السلام عليكم {الاسم}،
نعتذر منك، الكتب المطلوبة في طلبك رقم {رقم_الطلب} غير متوفرة في {المعرض}.
لم يُخصم منك أي مبلغ، ونسعد بخدمتك في طلب آخر.
{المتجر}`,
}

export const templateOf = (s, type) => (s.message_templates && s.message_templates[type]) || DEFAULT_TEMPLATES[type]

function deliveryLabel(s) {
  const f = (d) => {
    try {
      return new Date(`${d}T12:00:00`).toLocaleDateString('ar-SA', { day: 'numeric', month: 'long', calendar: 'gregory', numberingSystem: 'latn' })
    } catch {
      return d
    }
  }
  if (s.delivery_from && s.delivery_to) return `بين ${f(s.delivery_from)} و${f(s.delivery_to)}`
  if (s.delivery_from) return `ابتداءً من ${f(s.delivery_from)}`
  if (s.delivery_to) return `قبل ${f(s.delivery_to)}`
  return ''
}

export function messageVars(o, s) {
  const t = orderTotals(o)
  const ok = o.items.filter((i) => i.status === 'available' || i.status === 'purchased')
  const no = o.items.filter((i) => i.status === 'unavailable')
  const name = String(o.customer_name || '').trim()
  return {
    '{الاسم}': name.split(/\s+/)[0] || name,
    '{الاسم_الكامل}': name,
    '{رقم_الطلب}': o.order_no,
    '{المعرض}': s.event_name,
    '{المتجر}': s.store_name,
    '{الكتب_المتوفرة}': ok
      .map((i) => `• ${i.title}${i.quantity > 1 ? ` (${i.quantity} نسخ)` : ''}: ${sar((i.unit_price || 0) * i.quantity)}${i.fair_note ? `\n  ملاحظة: ${i.fair_note}` : ''}`)
      .join('\n'),
    '{الكتب_غير_المتوفرة}': no.map((i) => `• ${i.title}`).join('\n'),
    '{قيمة_الكتب}': sar(t.books),
    '{رسوم_الخدمة}': sar(t.fee),
    '{الشحن}': t.shippingKnown ? shipText(t.shipping) : '',
    '{شركة_الشحن}': CARRIERS[o.shipping_carrier]?.name || '',
    '{المبلغ_الكامل}': sar(t.total),
    '{رابط_الدفع}': o.payment_link || '',
    '{مهلة_الدفع}': String(s.payment_hours || 24),
    '{رقم_الشحنة}': o.tracking_number || '',
    '{موعد_التوصيل}': deliveryLabel(s),
  }
}

export function renderTemplate(tpl, vars) {
  const lines = String(tpl || '').split('\n')
  const out = []
  for (let k = 0; k < lines.length; k++) {
    const line = lines[k]
    const found = line.match(/\{[^{}\s]+\}/g) || []
    const known = found.filter((v) => v in vars)
    // سطر متغيراته كلها فارغة يُحذف، ومعه العنوان الذي قبله إن كان عنواناً لقائمة فارغة
    if (known.length && known.every((v) => !vars[v])) {
      if (out.length && /:\s*$/.test(out[out.length - 1])) out.pop()
      continue
    }
    out.push(known.reduce((acc, v) => acc.split(v).join(vars[v]), line))
  }
  return out.join('\n').replace(/\n{3,}/g, '\n\n').trim()
}

export const buildMessage = (type, o, s) => renderTemplate(templateOf(s, type), messageVars(o, s))
export const quoteMessage = (o, s) => buildMessage('quote', o, s)
export const reminderMessage = (o, s) => buildMessage('reminder', o, s)
export const unavailableMessage = (o, s) => buildMessage('unavailable', o, s)
export const paidMessage = (o, s) => buildMessage('paid', o, s)
export const shippedMessage = (o, s) => buildMessage('shipped', o, s)

export function toCSV(orders) {
  const head = ['رقم الطلب', 'التاريخ', 'المرحلة', 'العميل', 'الجوال', 'الدولة', 'العنوان', 'الشحن', 'الكتاب', 'المؤلف', 'دار النشر', 'الكمية', 'حالة الكتاب', 'السعر', 'قيمة الكتب', 'رسوم الخدمة', 'تكلفة الشحن', 'الإجمالي']
  const rows = [head]
  for (const o of orders) {
    const t = orderTotals(o)
    for (const i of o.items) {
      rows.push([
        o.order_no, o.created_at, o.status, o.customer_name, `+${o.phone_dial}${o.phone}`,
        countryName(o.country), addressText(o), CARRIERS[o.shipping_carrier]?.name || '', i.title, i.author || '',
        i.publisher_name, i.quantity, i.status, i.unit_price ?? '', num(t.books), num(t.fee), t.shipping ?? '', num(t.total),
      ])
    }
  }
  return '﻿' + rows.map((r) => r.map((v) => `"${String(v).replace(/"/g, '""')}"`).join(',')).join('\n')
}
