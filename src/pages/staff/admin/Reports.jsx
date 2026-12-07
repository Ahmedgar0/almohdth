import { useMemo, useState } from 'react'
import { orderTotals } from '../../../lib/fees'
import { ORDER_STATUS, PIPELINE, CARRIERS, num, sar, dayKey, normTitle } from '../../../lib/format'
import { countryName } from '../../../lib/countries'
import { Icon } from '../../../components/ui'

const PAID = ['paid', 'purchased', 'ready_to_ship', 'shipped']
const QUOTED = ['awaiting_payment', ...PAID]
const PERIODS = [
  ['all', 'كل الفترة'],
  ['today', 'اليوم'],
  ['7', 'آخر 7 أيام'],
  ['30', 'آخر 30 يوماً'],
  ['custom', 'فترة محددة'],
]
const TABS = [
  ['overview', 'نظرة عامة'],
  ['books', 'طلب الكتب'],
  ['publishers', 'دور النشر'],
  ['missing', 'كتب لم تتوفر'],
  ['customers', 'العملاء'],
]
const avg = (a) => (a.length ? a.reduce((x, y) => x + y, 0) / a.length : null)
const hrs = (a, b) => (a && b ? (new Date(b) - new Date(a)) / 3600e3 : null)
const fmtH = (h) => (h == null ? '—' : h < 1 ? `${num(Math.round(h * 60))} د` : h < 48 ? `${num(Math.round(h * 10) / 10)} س` : `${num(Math.round((h / 24) * 10) / 10)} يوم`)

function downloadCSV(name, head, rows) {
  const csv = '﻿' + [head, ...rows].map((r) => r.map((v) => `"${String(v ?? '').replace(/"/g, '""')}"`).join(',')).join('\n')
  const a = document.createElement('a')
  a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8' }))
  a.download = `${name}-${dayKey(new Date().toISOString())}.csv`
  a.click()
}

export default function Reports({ orders }) {
  const [period, setPeriod] = useState('all')
  const [from, setFrom] = useState('')
  const [to, setTo] = useState('')
  const [tab, setTab] = useState('overview')

  const scoped = useMemo(() => {
    const now = Date.now()
    return orders.filter((o) => {
      const t = new Date(o.created_at).getTime()
      if (period === 'today') return dayKey(o.created_at) === dayKey(new Date().toISOString())
      if (period === '7') return t >= now - 7 * 86400e3
      if (period === '30') return t >= now - 30 * 86400e3
      if (period === 'custom') {
        const d = dayKey(o.created_at)
        if (from && d < from) return false
        if (to && d > to) return false
      }
      return true
    })
  }, [orders, period, from, to])

  const r = useMemo(() => analyze(scoped), [scoped])

  return (
    <>
      <div className="s-head">
        <div>
          <h1>التقارير</h1>
          <p>{num(r.orders)} طلب في الفترة المختارة. الأرقام المالية تشمل الطلبات المدفوعة فقط.</p>
        </div>
        <div className="row">
          <select className="input" style={{ width: 'auto' }} value={period} onChange={(e) => setPeriod(e.target.value)} aria-label="الفترة">
            {PERIODS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
          </select>
          {period === 'custom' && (
            <>
              <input className="input ltr-in" type="date" style={{ width: 'auto' }} value={from} onChange={(e) => setFrom(e.target.value)} aria-label="من" />
              <input className="input ltr-in" type="date" style={{ width: 'auto' }} value={to} onChange={(e) => setTo(e.target.value)} aria-label="إلى" />
            </>
          )}
        </div>
      </div>

      <div className="tabs" style={{ marginBottom: 16 }}>
        {TABS.map(([k, l]) => (
          <button key={k} className={`tab ${tab === k ? 'on' : ''}`} onClick={() => setTab(k)}>{l}</button>
        ))}
      </div>

      {tab === 'overview' && <Overview r={r} />}
      {tab === 'books' && <BooksTable rows={r.books} />}
      {tab === 'publishers' && <PublishersTable rows={r.publishers} />}
      {tab === 'missing' && <Missing rows={r.books.filter((b) => b.unavailable > 0)} />}
      {tab === 'customers' && <Customers r={r} />}
    </>
  )
}

/* ============================== التحليل ============================== */

function analyze(all) {
  const live = all.filter((o) => o.status !== 'cancelled')
  const paid = live.filter((o) => PAID.includes(o.status))
  const quoted = live.filter((o) => QUOTED.includes(o.status))
  const shipped = live.filter((o) => o.status === 'shipped')
  const sum = (arr, k) => arr.reduce((s, o) => s + (orderTotals(o)[k] || 0), 0)

  const books = new Map()
  const pubs = new Map()
  const days = new Map()
  const carriers = new Map()
  const countries = new Map()
  const customers = new Map()
  let copies = 0

  for (const o of live) {
    const isPaid = PAID.includes(o.status)
    const d = dayKey(o.created_at)
    const day = days.get(d) || { day: d, orders: 0, paid: 0, value: 0 }
    day.orders++
    if (isPaid) { day.paid++; day.value += orderTotals(o).total }
    days.set(d, day)
    carriers.set(o.shipping_carrier, (carriers.get(o.shipping_carrier) || 0) + 1)
    countries.set(o.country, (countries.get(o.country) || 0) + 1)

    const ck = `${o.phone_dial}${o.phone}`
    const c = customers.get(ck) || { name: o.customer_name, phone: `+${o.phone_dial} ${o.phone}`, orders: 0, paid: 0, value: 0, copies: 0, last: o.created_at }
    c.orders++
    if (isPaid) { c.paid++; c.value += orderTotals(o).total }
    if (o.created_at > c.last) c.last = o.created_at
    customers.set(ck, c)

    for (const i of o.items) {
      copies += i.quantity
      c.copies += i.quantity
      const pk = normTitle(i.publisher_name)
      const bk = `${normTitle(i.title)}|${pk}`
      const b = books.get(bk) || { title: i.title, author: i.author || '', publisher: i.publisher_name, booth: i.booth || '', requested: 0, orders: new Set(), available: 0, unavailable: 0, declined: 0, purchased: 0, prices: [], revenue: 0, alt: 0 }
      b.requested += i.quantity
      b.orders.add(o.id)
      if (!b.author && i.author) b.author = i.author
      if (!b.booth && i.booth) b.booth = i.booth
      if (i.accept_alternative) b.alt++
      if (i.status === 'available' || i.status === 'purchased') b.available += i.quantity
      if (i.status === 'unavailable') b.unavailable += i.quantity
      if (i.status === 'declined') b.declined += i.quantity
      if (i.status === 'purchased') b.purchased += i.quantity
      if (i.unit_price != null) b.prices.push(Number(i.unit_price))
      if (isPaid && (i.status === 'available' || i.status === 'purchased')) b.revenue += (Number(i.unit_price) || 0) * i.quantity
      books.set(bk, b)

      const p = pubs.get(pk) || { name: i.publisher_name, booth: i.booth || '', requested: 0, titles: new Set(), unavailable: 0, decided: 0, revenue: 0 }
      p.requested += i.quantity
      p.titles.add(normTitle(i.title))
      if (!p.booth && i.booth) p.booth = i.booth
      if (i.status !== 'pending') p.decided += i.quantity
      if (i.status === 'unavailable') p.unavailable += i.quantity
      if (isPaid && (i.status === 'available' || i.status === 'purchased')) p.revenue += (Number(i.unit_price) || 0) * i.quantity
      pubs.set(pk, p)
    }
  }

  const custList = [...customers.values()]
  return {
    orders: live.length,
    cancelled: all.length - live.length,
    copies,
    customers: custList.length,
    repeat: custList.filter((c) => c.orders > 1).length,
    paidN: paid.length,
    quotedN: quoted.length,
    shippedN: shipped.length,
    conversion: quoted.length ? (paid.length / quoted.length) * 100 : 0,
    books$: sum(paid, 'books'),
    fees: sum(paid, 'fee'),
    shipping: sum(paid, 'shipping'),
    total: sum(paid, 'total'),
    avgOrder: paid.length ? sum(paid, 'total') / paid.length : 0,
    waiting: sum(live.filter((o) => o.status === 'awaiting_payment'), 'total'),
    tPrep: avg(live.map((o) => hrs(o.created_at, o.quote_sent_at)).filter((x) => x != null)),
    tPay: avg(live.map((o) => hrs(o.quote_sent_at, o.paid_at)).filter((x) => x != null)),
    tShip: avg(live.map((o) => hrs(o.paid_at, o.shipped_at)).filter((x) => x != null)),
    funnel: PIPELINE.map((s) => ({ key: s, label: ORDER_STATUS[s].label, v: live.filter((o) => PIPELINE.indexOf(o.status) >= PIPELINE.indexOf(s)).length })),
    days: [...days.values()].sort((a, b) => (a.day < b.day ? -1 : 1)),
    carriers: [...carriers.entries()].map(([k, v]) => ({ label: CARRIERS[k]?.name || k, v })).sort((a, b) => b.v - a.v),
    countries: [...countries.entries()].map(([k, v]) => ({ label: countryName(k), v })).sort((a, b) => b.v - a.v),
    books: [...books.values()].map((b) => ({ ...b, orders: b.orders.size, avgPrice: avg(b.prices) })).sort((a, b) => b.requested - a.requested),
    publishers: [...pubs.values()].map((p) => ({ ...p, titles: p.titles.size, unRate: p.decided ? (p.unavailable / p.decided) * 100 : null })).sort((a, b) => b.requested - a.requested),
    customerList: custList.sort((a, b) => b.value - a.value || b.orders - a.orders),
  }
}

/* ============================== الواجهات ============================== */

const Kpi = ({ l, v, s }) => (
  <div className="kpi"><div className="l">{l}</div><div className="v">{v}</div>{s && <div className="s">{s}</div>}</div>
)

function Bars({ title, rows, ltr, fmt = num }) {
  const max = Math.max(1, ...rows.map((x) => x.v))
  return (
    <section className="panel panel-tight">
      <h3 style={{ fontSize: '.98rem', marginBottom: 12 }}>{title}</h3>
      {rows.length === 0 ? <p className="muted small">لا توجد بيانات بعد</p> : (
        <div className="bars">
          {rows.map((x, k) => (
            <div className="bar-row" key={k} title={`${x.label}: ${fmt(x.v)}`}>
              <span className={`name ${ltr ? 'ltr' : ''}`}>{x.label}</span>
              <div className="bar-track"><div className="bar-fill" style={{ width: `${(x.v / max) * 100}%` }} /></div>
              <span className="val">{fmt(x.v)}</span>
            </div>
          ))}
        </div>
      )}
    </section>
  )
}

function Overview({ r }) {
  return (
    <div className="stack-lg">
      <div className="kpis">
        <Kpi l="الطلبات" v={num(r.orders)} s={r.cancelled ? `و${num(r.cancelled)} ملغاة` : null} />
        <Kpi l="النسخ المطلوبة" v={num(r.copies)} />
        <Kpi l="العملاء" v={num(r.customers)} s={`${num(r.repeat)} طلبوا أكثر من مرة`} />
        <Kpi l="نسبة الدفع" v={`${num(r.conversion)}٪`} s={`${num(r.paidN)} دفعوا من ${num(r.quotedN)} وصلهم السعر`} />
        <Kpi l="إجمالي المدفوع" v={sar(r.total)} />
        <Kpi l="قيمة الكتب المدفوعة" v={sar(r.books$)} />
        <Kpi l="رسوم الخدمة المحصّلة" v={sar(r.fees)} />
        <Kpi l="الشحن المحصّل" v={sar(r.shipping)} />
        <Kpi l="متوسط الطلب المدفوع" v={sar(r.avgOrder)} />
        <Kpi l="بانتظار الدفع" v={sar(r.waiting)} />
      </div>

      <div className="kpis">
        <Kpi l="متوسط وقت التجهيز" v={fmtH(r.tPrep)} s="من وصول الطلب حتى إرسال السعر" />
        <Kpi l="متوسط وقت الدفع" v={fmtH(r.tPay)} s="من إرسال السعر حتى الدفع" />
        <Kpi l="متوسط وقت الشحن" v={fmtH(r.tShip)} s="من الدفع حتى الشحن" />
      </div>

      <div className="cols-2">
        <Bars title="مسار الطلبات: كم طلباً وصل كل مرحلة" rows={r.funnel} />
        <section className="panel panel-tight">
          <h3 style={{ fontSize: '.98rem', marginBottom: 12 }}>الطلبات حسب اليوم</h3>
          {r.days.length === 0 ? <p className="muted small">لا توجد بيانات بعد</p> : (
            <table className="table">
              <thead><tr><th>اليوم</th><th className="end">الطلبات</th><th className="end">المدفوعة</th><th className="end">المدفوع</th></tr></thead>
              <tbody>
                {r.days.slice().reverse().map((d) => (
                  <tr key={d.day}><td className="ltr">{d.day}</td><td className="end num">{num(d.orders)}</td><td className="end num">{num(d.paid)}</td><td className="end num">{sar(d.value)}</td></tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
        <Bars title="الكتب الأكثر طلباً (نسخ)" rows={r.books.slice(0, 10).map((b) => ({ label: b.title, v: b.requested }))} />
        <Bars title="دور النشر الأكثر طلباً (نسخ)" rows={r.publishers.slice(0, 10).map((p) => ({ label: p.name, v: p.requested }))} />
        <Bars title="شركات الشحن (طلبات)" rows={r.carriers} />
        <Bars title="الدول (طلبات)" rows={r.countries.slice(0, 10)} />
      </div>
    </div>
  )
}

function useSorted(rows, initial) {
  const [sort, setSort] = useState(initial)
  const [q, setQ] = useState('')
  const list = useMemo(() => {
    const s = q.trim()
    const f = s ? rows.filter((x) => Object.values(x).some((v) => typeof v === 'string' && v.includes(s))) : rows
    return [...f].sort((a, b) => (b[sort] ?? -1) - (a[sort] ?? -1))
  }, [rows, sort, q])
  return { list, sort, setSort, q, setQ }
}

function Th({ k, children, t }) {
  return (
    <th className="end">
      <button className="link" style={{ textDecoration: t.sort === k ? 'underline' : 'none', color: t.sort === k ? 'var(--ink)' : 'inherit' }} onClick={() => t.setSort(k)}>{children}</button>
    </th>
  )
}

function TableHead({ t, placeholder, onExport }) {
  return (
    <div className="row-between" style={{ marginBottom: 12 }}>
      <div style={{ position: 'relative' }}>
        <input className="input" style={{ width: 280, paddingInlineStart: 38 }} placeholder={placeholder} value={t.q} onChange={(e) => t.setQ(e.target.value)} />
        <span style={{ position: 'absolute', insetInlineStart: 12, top: 13, color: 'var(--muted)' }}><Icon name="search" /></span>
      </div>
      <button className="btn" onClick={onExport}>تصدير CSV</button>
    </div>
  )
}

function BooksTable({ rows }) {
  const t = useSorted(rows, 'requested')
  return (
    <section className="panel">
      <p className="muted small" style={{ marginBottom: 12 }}>كل كتاب طُلب في الفترة، مع عدد النسخ المطلوبة وما توفر منها وما اشتُري. اضغط على عنوان العمود للترتيب.</p>
      <TableHead t={t} placeholder="ابحث بالكتاب أو المؤلف أو الدار"
        onExport={() => downloadCSV('طلب-الكتب', ['الكتاب', 'المؤلف', 'الدار', 'الجناح', 'النسخ المطلوبة', 'عدد الطلبات', 'متوفر', 'غير متوفر', 'ألغاه العميل', 'تم شراؤه', 'متوسط السعر', 'قيمة المبيع'],
          t.list.map((b) => [b.title, b.author, b.publisher, b.booth, b.requested, b.orders, b.available, b.unavailable, b.declined, b.purchased, b.avgPrice ?? '', b.revenue]))} />
      <div className="scroll-x">
        <table className="table">
          <thead>
            <tr>
              <th>الكتاب</th>
              <Th k="requested" t={t}>النسخ المطلوبة</Th>
              <Th k="orders" t={t}>الطلبات</Th>
              <Th k="available" t={t}>متوفر</Th>
              <Th k="unavailable" t={t}>غير متوفر</Th>
              <Th k="purchased" t={t}>اشتُري</Th>
              <Th k="avgPrice" t={t}>متوسط السعر</Th>
              <Th k="revenue" t={t}>قيمة المبيع</Th>
            </tr>
          </thead>
          <tbody>
            {t.list.length === 0 && <tr><td colSpan={8} className="muted">لا توجد نتائج</td></tr>}
            {t.list.map((b) => (
              <tr key={`${b.title}|${b.publisher}`}>
                <td>
                  <div className="strong">{b.title}</div>
                  <div className="muted tiny">{[b.author, b.publisher].filter(Boolean).join('، ')} {b.booth && <span className="booth">{b.booth}</span>}</div>
                </td>
                <td className="end num strong">{num(b.requested)}</td>
                <td className="end num">{num(b.orders)}</td>
                <td className="end num">{num(b.available)}</td>
                <td className="end num" style={b.unavailable ? { color: 'var(--bad)' } : null}>{num(b.unavailable)}</td>
                <td className="end num">{num(b.purchased)}</td>
                <td className="end num">{b.avgPrice == null ? '—' : sar(b.avgPrice)}</td>
                <td className="end num">{sar(b.revenue)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  )
}

function PublishersTable({ rows }) {
  const t = useSorted(rows, 'requested')
  return (
    <section className="panel">
      <TableHead t={t} placeholder="ابحث باسم الدار"
        onExport={() => downloadCSV('دور-النشر', ['الدار', 'الجناح', 'النسخ المطلوبة', 'عناوين مختلفة', 'غير متوفر', 'نسبة عدم التوفر', 'قيمة المبيع'],
          t.list.map((p) => [p.name, p.booth, p.requested, p.titles, p.unavailable, p.unRate == null ? '' : p.unRate.toFixed(1), p.revenue]))} />
      <div className="scroll-x">
        <table className="table">
          <thead>
            <tr>
              <th>الدار</th>
              <Th k="requested" t={t}>النسخ المطلوبة</Th>
              <Th k="titles" t={t}>عناوين مختلفة</Th>
              <Th k="unavailable" t={t}>غير متوفر</Th>
              <Th k="unRate" t={t}>نسبة عدم التوفر</Th>
              <Th k="revenue" t={t}>قيمة المبيع</Th>
            </tr>
          </thead>
          <tbody>
            {t.list.map((p) => (
              <tr key={p.name}>
                <td><span className="strong">{p.name}</span> {p.booth && <span className="booth">{p.booth}</span>}</td>
                <td className="end num strong">{num(p.requested)}</td>
                <td className="end num">{num(p.titles)}</td>
                <td className="end num">{num(p.unavailable)}</td>
                <td className="end num">{p.unRate == null ? '—' : `${num(p.unRate)}٪`}</td>
                <td className="end num">{sar(p.revenue)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  )
}

function Missing({ rows }) {
  const list = [...rows].sort((a, b) => b.unavailable - a.unavailable)
  return (
    <section className="panel">
      <p className="muted small" style={{ marginBottom: 12 }}>
        كتب طلبها العملاء ولم تتوفر في المعرض، مرتبة بعدد النسخ المطلوبة. هذه فرص مباشرة لتوفيرها في متجرك بعد المعرض.
      </p>
      <div className="row-between" style={{ marginBottom: 12 }}>
        <span className="muted small">{num(list.length)} كتاب</span>
        <button className="btn" onClick={() => downloadCSV('كتب-لم-تتوفر', ['الكتاب', 'المؤلف', 'الدار', 'الجناح', 'النسخ غير المتوفرة', 'يقبل طبعة أخرى'], list.map((b) => [b.title, b.author, b.publisher, b.booth, b.unavailable, b.alt]))}>تصدير CSV</button>
      </div>
      {list.length === 0 ? <div className="empty"><h3>توفرت كل الكتب المطلوبة</h3></div> : (
        <table className="table">
          <thead><tr><th>الكتاب</th><th className="end">النسخ</th><th className="end">يقبلون طبعة أخرى</th></tr></thead>
          <tbody>
            {list.map((b) => (
              <tr key={`${b.title}|${b.publisher}`}>
                <td><div className="strong">{b.title}</div><div className="muted tiny">{[b.author, b.publisher].filter(Boolean).join('، ')}</div></td>
                <td className="end num strong">{num(b.unavailable)}</td>
                <td className="end num">{num(b.alt)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  )
}

function Customers({ r }) {
  const t = useSorted(r.customerList, 'value')
  return (
    <section className="panel">
      <TableHead t={t} placeholder="ابحث بالاسم أو الرقم"
        onExport={() => downloadCSV('العملاء', ['الاسم', 'الجوال', 'الطلبات', 'المدفوعة', 'النسخ', 'المدفوع', 'آخر طلب'], t.list.map((c) => [c.name, c.phone, c.orders, c.paid, c.copies, c.value, dayKey(c.last)]))} />
      <div className="scroll-x">
        <table className="table">
          <thead>
            <tr>
              <th>العميل</th>
              <Th k="orders" t={t}>الطلبات</Th>
              <Th k="paid" t={t}>المدفوعة</Th>
              <Th k="copies" t={t}>النسخ</Th>
              <Th k="value" t={t}>المدفوع</Th>
            </tr>
          </thead>
          <tbody>
            {t.list.map((c) => (
              <tr key={c.phone}>
                <td><div className="strong">{c.name}</div><div className="muted tiny ltr">{c.phone}</div></td>
                <td className="end num">{num(c.orders)}</td>
                <td className="end num">{num(c.paid)}</td>
                <td className="end num">{num(c.copies)}</td>
                <td className="end num strong">{sar(c.value)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  )
}
