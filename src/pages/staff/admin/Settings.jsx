import { useRef, useState } from 'react'
import { api } from '../../../lib/api'
import { FEE_MODES, sar } from '../../../lib/format'
import { serviceFee } from '../../../lib/fees'
import { useToast, Confirm } from '../../../components/ui'
import { MESSAGE_TYPES, MESSAGE_VARS, DEFAULT_TEMPLATES, renderTemplate, messageVars } from '../../../lib/workflow'

// تحويل بين التاريخ المحفوظ وحقل التاريخ والوقت في المتصفح (بتوقيت الجهاز)
const toLocalInput = (iso) => {
  if (!iso) return ''
  const d = new Date(iso)
  const p = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`
}
const fromLocalInput = (v) => (v ? new Date(v).toISOString() : null)

// طلب نموذجي لمعاينة الرسائل
const SAMPLE = {
  order_no: 'RF-1024', customer_name: 'عبدالله القحطاني', shipping_carrier: 'smsa', shipping_cost: 26, payment_link: 'https://salla.sa/pay/xxxx',
  tracking_number: '290011223344', fee_mode: 'fixed', fee_fixed: 15,
  items: [
    { title: 'زاد المعاد', quantity: 1, unit_price: 120, status: 'available' },
    { title: 'فتح الباري', quantity: 1, unit_price: 380, status: 'available', fair_note: 'الطبعة المتوفرة في 13 مجلداً' },
    { title: 'الكامل في التاريخ', quantity: 1, status: 'unavailable' },
  ],
}

export default function Settings({ settings, onSaved }) {
  const [s, setS] = useState({
    ...settings,
    starts: toLocalInput(settings.service_starts_at),
    ends: toLocalInput(settings.service_ends_at),
    templates: { ...DEFAULT_TEMPLATES, ...(settings.message_templates || {}) },
  })
  const [msgType, setMsgType] = useState('quote')
  const [cleanOpen, setCleanOpen] = useState(false)
  const taRef = useRef(null)
  const [busy, setBusy] = useState(false)
  const [toast, show] = useToast()
  const set = (k, v) => setS((x) => ({ ...x, [k]: v }))
  const setTpl = (v) => setS((x) => ({ ...x, templates: { ...x.templates, [msgType]: v } }))
  function insertVar(v) {
    const ta = taRef.current
    const cur = s.templates[msgType]
    const at = ta ? ta.selectionStart : cur.length
    setTpl(cur.slice(0, at) + v + cur.slice(ta ? ta.selectionEnd : at))
    requestAnimationFrame(() => { if (ta) { ta.focus(); ta.selectionStart = ta.selectionEnd = at + v.length } })
  }
  const n = (k) => ({ value: s[k], onChange: (e) => set(k, e.target.value), className: 'input ltr-in', inputMode: 'decimal' })

  async function save() {
    setBusy(true)
    try {
      await api.saveSettings({
        store_name: s.store_name.trim(), event_name: s.event_name.trim(), accepting_orders: !!s.accepting_orders,
        fee_mode: s.fee_mode, fee_fixed: +s.fee_fixed || 0, fee_per_book: +s.fee_per_book || 0, fee_percent: +s.fee_percent || 0, fee_min: +s.fee_min || 0,
        ship_redbox: +s.ship_redbox || 0, ship_smsa: +s.ship_smsa || 0, payment_hours: Math.max(1, parseInt(s.payment_hours) || 24), policies: s.policies,
        service_starts_at: fromLocalInput(s.starts), service_ends_at: fromLocalInput(s.ends),
        delivery_from: s.delivery_from || null, delivery_to: s.delivery_to || null,
        // نحفظ فقط الرسائل التي عُدّلت، والباقي يبقى على النص الافتراضي
        message_templates: Object.fromEntries(Object.entries(s.templates).filter(([k, v]) => v.trim() && v !== DEFAULT_TEMPLATES[k])),
      })
      await onSaved()
      show('حُفظت الإعدادات')
    } catch {
      show('تعذّر الحفظ', true)
    } finally {
      setBusy(false)
    }
  }

  const fee = { ...s, fee_fixed: +s.fee_fixed, fee_per_book: +s.fee_per_book, fee_percent: +s.fee_percent, fee_min: +s.fee_min }
  const ex = [['كتاب واحد بـ 50 ر.س', [{ unit_price: 50, quantity: 1 }]], ['3 كتب بـ 300 ر.س', [{ unit_price: 100, quantity: 3 }]]]

  return (
    <>
      {toast}
      <div className="s-head">
        <div><h1>الإعدادات</h1><p>التغييرات تسري على الطلبات الجديدة فقط، وكل طلب يحتفظ برسومه وقت إرساله.</p></div>
        <button className="btn btn-primary" onClick={save} disabled={busy}>حفظ الإعدادات</button>
      </div>
      <div className="cols-2">
        <div className="stack-lg">
          <section className="panel stack">
            <h3>استقبال الطلبات</h3>
            <label className="check">
              <input type="checkbox" checked={!!s.accepting_orders} onChange={(e) => set('accepting_orders', e.target.checked)} />
              <span><b>مفتوح للعملاء</b><span className="muted small" style={{ display: 'block' }}>أغلقه بعد انتهاء المعرض، فتظهر للعملاء رسالة بأن الطلبات متوقفة.</span></span>
            </label>
            <div className="grid-2">
              <label className="field"><span className="label">اسم المتجر</span><input className="input" value={s.store_name} onChange={(e) => set('store_name', e.target.value)} /></label>
              <label className="field"><span className="label">اسم المعرض</span><input className="input" value={s.event_name} onChange={(e) => set('event_name', e.target.value)} /></label>
            </div>
          </section>

          <section className="panel stack">
            <h3>وقت الخدمة وموعد التوصيل</h3>
            <div className="grid-2">
              <label className="field"><span className="label">بداية استقبال الطلبات</span><input className="input ltr-in" type="datetime-local" value={s.starts} onChange={(e) => set('starts', e.target.value)} /></label>
              <label className="field"><span className="label">نهاية استقبال الطلبات</span><input className="input ltr-in" type="datetime-local" value={s.ends} onChange={(e) => set('ends', e.target.value)} /></label>
              <label className="field"><span className="label">إيصال الطلبات من</span><input className="input ltr-in" type="date" value={s.delivery_from || ''} onChange={(e) => set('delivery_from', e.target.value)} /></label>
              <label className="field"><span className="label">إيصال الطلبات حتى</span><input className="input ltr-in" type="date" value={s.delivery_to || ''} onChange={(e) => set('delivery_to', e.target.value)} /></label>
            </div>
            <p className="hint">قبل البداية تظهر للعميل رسالة بموعد بدء الخدمة، وبعد النهاية يُغلق استقبال الطلبات تلقائياً. موعد التوصيل يظهر للعميل في صفحة الطلب وفي رسالة تأكيد الدفع. اترك أي حقل فارغاً إن لم تحتجه.</p>
          </section>

          <section className="panel stack">
            <h3>رسوم الخدمة</h3>
            {Object.entries(FEE_MODES).map(([k, l]) => (
              <label key={k} className={`choice ${s.fee_mode === k ? 'on' : ''}`}>
                <input type="radio" name="fee" checked={s.fee_mode === k} onChange={() => set('fee_mode', k)} />
                <span className="dot" /><span className="strong">{l}</span>
              </label>
            ))}
            <div className="grid-2">
              {s.fee_mode === 'fixed' && <label className="field"><span className="label">المبلغ لكل طلب (ر.س)</span><input {...n('fee_fixed')} /></label>}
              {s.fee_mode === 'per_book' && <label className="field"><span className="label">المبلغ لكل كتاب (ر.س)</span><input {...n('fee_per_book')} /></label>}
              {s.fee_mode === 'percent' && <>
                <label className="field"><span className="label">النسبة من قيمة الكتب (٪)</span><input {...n('fee_percent')} /></label>
                <label className="field"><span className="label">الحد الأدنى (ر.س)</span><input {...n('fee_min')} /></label>
              </>}
            </div>
            <div className="notice brand small" style={{ display: 'block' }}>
              {ex.map(([l, items]) => <div key={l}>{l}: رسوم الخدمة {sar(serviceFee(fee, items))}</div>)}
            </div>
          </section>
        </div>

        <div className="stack-lg">
          <section className="panel stack">
            <h3>الشحن والدفع</h3>
            <div className="grid-2">
              <label className="field"><span className="label">ريدبوكس (ر.س)</span><input {...n('ship_redbox')} /></label>
              <label className="field"><span className="label">سمسا (ر.س)</span><input {...n('ship_smsa')} /></label>
            </div>
            <p className="muted small">اكتب 0 في الحقلين إن كان التوصيل داخل السعودية مشمولاً في رسوم الخدمة، فيظهر للعميل «مشمول في رسوم الخدمة». DHL للطلبات الدولية فقط، وتكلفتها تُدخل لكل طلب بعد التسعير.</p>
            <label className="field" style={{ maxWidth: 240 }}>
              <span className="label">مهلة الدفع (ساعات)</span>
              <input {...n('payment_hours')} inputMode="numeric" />
              <span className="hint">بعدها يظهر الطلب «متأخراً» للإدارة</span>
            </label>
          </section>

          <section className="panel stack">
            <div className="row-between"><h3>سياسات الخدمة</h3><span className="muted tiny">كل سطر بند مستقل</span></div>
            <textarea className="input" style={{ minHeight: 260 }} value={s.policies} onChange={(e) => set('policies', e.target.value)} />
          </section>
        </div>
      </div>

      <section className="panel stack" style={{ marginTop: 20 }}>
        <div className="row-between">
          <h3>رسائل واتساب للعميل</h3>
          <button className="link small" onClick={() => setTpl(DEFAULT_TEMPLATES[msgType])}>استعادة النص الافتراضي</button>
        </div>
        <div className="tabs">
          {Object.entries(MESSAGE_TYPES).map(([k, l]) => (
            <button key={k} className={`tab ${msgType === k ? 'on' : ''}`} onClick={() => setMsgType(k)}>
              {l}{s.templates[k] !== DEFAULT_TEMPLATES[k] ? ' •' : ''}
            </button>
          ))}
        </div>
        <div className="cols-2">
          <div className="stack">
            <textarea ref={taRef} className="input" style={{ minHeight: 320, lineHeight: 1.8 }} value={s.templates[msgType]} onChange={(e) => setTpl(e.target.value)} />
            <div>
              <div className="label" style={{ marginBottom: 6 }}>أضف متغيراً في مكان المؤشر</div>
              <div className="row" style={{ gap: 6 }}>
                {Object.entries(MESSAGE_VARS).map(([v, d]) => (
                  <button key={v} type="button" className="tab" title={d} onClick={() => insertVar(v)}>{d}</button>
                ))}
              </div>
            </div>
            <p className="hint">السطر الذي يبقى متغيره فارغاً يُحذف تلقائياً، مثل رقم الشحنة قبل إدخاله أو قائمة الكتب غير المتوفرة حين تتوفر كلها.</p>
          </div>
          <div>
            <div className="label" style={{ marginBottom: 6 }}>معاينة بطلب نموذجي</div>
            <div className="notice wa" style={{ whiteSpace: 'pre-wrap', display: 'block', minHeight: 320, lineHeight: 1.8 }}>
              {renderTemplate(s.templates[msgType], messageVars(SAMPLE, { ...s, delivery_from: s.delivery_from, delivery_to: s.delivery_to }))}
            </div>
          </div>
        </div>
        <button className="btn btn-primary" style={{ alignSelf: 'flex-start' }} onClick={save} disabled={busy}>حفظ الإعدادات</button>
      </section>

      <section className="panel stack" style={{ marginTop: 20 }}>
        <h3>صور الكتب</h3>
        <p className="muted small">الصور تُضغط عند الرفع وتُعرض مصغّرة في القوائم. لإبقاء المساحة خفيفة، احذف صور الطلبات المشحونة والملغاة منذ أكثر من أسبوعين. الطلبات نفسها تبقى كما هي.</p>
        <button className="btn" style={{ alignSelf: 'flex-start' }} onClick={() => setCleanOpen(true)}>تنظيف الصور القديمة</button>
        <Confirm open={cleanOpen} title="حذف صور الطلبات المنتهية؟" body="تُحذف صور كتب الطلبات المشحونة والملغاة منذ أكثر من 14 يوماً، ولا يمكن استرجاعها." confirmLabel="حذف الصور" danger
          onCancel={() => setCleanOpen(false)}
          onConfirm={async () => { setCleanOpen(false); try { const n = await api.cleanupImages(14); show(n ? `حُذفت صور ${n} كتاب` : 'لا توجد صور قديمة للحذف') } catch (e) { show(e.message, true) } }} />
      </section>
    </>
  )
}
