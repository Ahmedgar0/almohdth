// بحث عربي متسامح: يتجاهل التشكيل والهمزات والتاء المربوطة والألف المقصورة
const HALL_AR = { 'أ': 'A', 'ا': 'A', 'ب': 'B', 'ج': 'C', 'د': 'D', 'ه': 'E', 'هـ': 'E', 'و': 'F', 'ز': 'G' }

export function arKey(s) {
  return String(s || '')
    .normalize('NFKC')
    .toLowerCase()
    .replace(/[ً-ٰٟـ]/g, '')
    .replace(/[أإآٱ]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/ؤ/g, 'و')
    .replace(/ئ/g, 'ي')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
}

// «d104» أو «D 104» أو «د-104» ← «D-104»؛ يرجع null إن لم يكن النص رقم جناح
export function boothQuery(q) {
  const s = String(q || '').trim().replace(/[–—]/g, '-')
  const m = s.match(/^([A-Ga-g]|هـ|[أابجدهوز])\s*-?\s*(\d{0,3})$/)
  if (!m) return null
  if (!/[A-Za-z]/.test(m[1]) && !m[2]) return null
  const letter = /[A-Za-z]/.test(m[1]) ? m[1].toUpperCase() : HALL_AR[m[1]]
  return { letter, num: m[2] }
}

export const boothKey = (b) => String(b || '').toUpperCase().replace(/\s+/g, '').replace(/[–—]/g, '-')

// يرتّب دور النشر حسب قرب الاسم أو الجناح من البحث
export function searchPublishers(list, q, limit = 8) {
  const query = String(q || '').trim()
  if (!query) return []
  const bq = boothQuery(query)
  const key = arKey(query)
  const words = key.split(' ').filter(Boolean)
  const out = []
  for (const p of list) {
    let score = -1
    if (bq) {
      const b = boothKey(p.booth)
      const [L, N = ''] = b.split('-')
      if (L === bq.letter && (!bq.num || N === bq.num.padStart(N.length, '0') || N === bq.num)) score = 100
      else if (L === bq.letter && bq.num && N.startsWith(bq.num)) score = 80
    }
    if (score < 0 && words.length) {
      const nk = p._k || (p._k = arKey(p.name))
      if (words.every((w) => nk.includes(w))) {
        score = nk.startsWith(key) ? 60 : (` ${nk}`).includes(` ${words[0]}`) ? 40 : 20
        score -= nk.length / 100
      }
    }
    if (score >= 0) out.push([score, p])
  }
  return out.sort((a, b) => b[0] - a[0]).slice(0, limit).map((x) => x[1])
}
