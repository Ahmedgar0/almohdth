-- =====================================================================
-- تحديث 002 — شغّله مرة واحدة في Supabase → SQL Editor → New query
-- آمن للتشغيل أكثر من مرة، ولا يحذف أي بيانات.
--   • رقم الجناح يكتبه العميل مع اسم دار النشر
--   • وقت بداية الخدمة ونهايتها، وموعد إيصال الطلبات
--   • رسائل واتساب قابلة للتخصيص من الإعدادات
--   • صور مصغّرة للكتب
--   • سياسة: إرسال الطلب يُعد اعتماداً له
-- =====================================================================

alter table public.settings add column if not exists service_starts_at timestamptz;
alter table public.settings add column if not exists service_ends_at timestamptz;
alter table public.settings add column if not exists delivery_from date;
alter table public.settings add column if not exists delivery_to date;
alter table public.settings add column if not exists message_templates jsonb not null default '{}'::jsonb;

alter table public.order_items add column if not exists booth text;
alter table public.order_items add column if not exists thumb_path text;

-- رقم الجناح للكتب السابقة من جدول دور النشر
update public.order_items i set booth = p.booth
from public.publishers p
where i.publisher_id = p.id and i.booth is null and p.booth is not null;

-- إضافة بند الاعتماد في أول السياسات إن لم يكن موجوداً
update public.settings
set policies = 'إرسال الطلب يُعد اعتماداً له، ونبدأ تجهيزه فور استلامه.' || E'\n' || policies
where id = 1 and policies not like '%يُعد اعتماداً له%';

create or replace function public.submit_order(p jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  s public.settings;
  o_id uuid;
  o_no text;
  it jsonb;
  n int;
  v_country text := upper(coalesce(p->>'country', ''));
  v_phone text := coalesce(p->>'phone', '');
  v_short text := upper(coalesce(p->>'short_address', ''));
  v_carrier text := lower(coalesce(p->>'shipping_carrier', ''));
  v_ship numeric;
  v_pub_id uuid;
  v_pub_name text;
  v_qty int;
  v_booth text;
  excluded text[] := array[
    'DZ','AO','BJ','BW','BF','BI','CV','CM','CF','TD','KM','CG','CD','CI','DJ','EG','GQ','ER','SZ','ET',
    'GA','GM','GH','GN','GW','KE','LS','LR','LY','MG','MW','ML','MR','MU','MA','MZ','NA','NE','NG','RW',
    'ST','SN','SC','SL','SO','ZA','SS','SD','TZ','TG','TN','UG','ZM','ZW','EH','RE','YT','SH',
    'YE','IQ','SY','LB','JO','PS','IL'
  ];
begin
  select * into s from public.settings where id = 1;
  if not coalesce(s.accepting_orders, false) then raise exception 'استقبال الطلبات متوقف حالياً'; end if;
  if s.service_starts_at is not null and now() < s.service_starts_at then
    raise exception 'لم تبدأ الخدمة بعد';
  end if;
  if s.service_ends_at is not null and now() > s.service_ends_at then
    raise exception 'انتهت فترة استقبال الطلبات';
  end if;

  if v_country !~ '^[A-Z]{2}$' or v_country = any(excluded) then raise exception 'الشحن غير متاح لهذه الدولة'; end if;
  if length(trim(coalesce(p->>'customer_name', ''))) < 3 then raise exception 'اكتب الاسم الكامل'; end if;
  if coalesce(p->>'phone_dial', '') !~ '^\d{1,4}$' then raise exception 'مفتاح الدولة غير صحيح'; end if;
  if (v_country = 'SA' and v_phone !~ '^5\d{8}$') or v_phone !~ '^\d{6,14}$' then raise exception 'رقم الجوال غير صحيح'; end if;

  if v_country = 'SA' then
    if v_short !~ '^[A-Z]{4}\d{4}$' then raise exception 'العنوان الوطني المختصر غير صحيح'; end if;
    if v_carrier = 'redbox' then v_ship := s.ship_redbox;
    elsif v_carrier = 'smsa' then v_ship := s.ship_smsa;
    else raise exception 'اختر شركة الشحن'; end if;
  else
    if length(trim(coalesce(p->>'city', ''))) < 2 or length(trim(coalesce(p->>'address_line', ''))) < 6 then
      raise exception 'العنوان غير مكتمل';
    end if;
    v_carrier := 'dhl';
    v_ship := null; -- يحدده فريق الإدارة بعد التسعير
  end if;

  n := jsonb_array_length(coalesce(p->'items', '[]'::jsonb));
  if n < 1 or n > 30 then raise exception 'عدد الكتب يجب أن يكون بين 1 و30'; end if;

  -- حماية من الإغراق: 5 طلبات كحد أقصى لكل رقم جوال في الساعة، و300 طلب للموقع كله
  if (select count(*) from public.orders where phone = v_phone and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'أرسلت عدداً كبيراً من الطلبات خلال ساعة، حاول لاحقاً';
  end if;
  if (select count(*) from public.orders where created_at > now() - interval '1 hour') >= 300 then
    raise exception 'الضغط على الخدمة مرتفع الآن، حاول بعد قليل';
  end if;

  o_no := 'RF-' || nextval('public.order_no_seq');

  insert into public.orders (
    order_no, customer_name, country, phone_dial, phone,
    short_address, city, address_line, postal_code, address_notes, customer_notes,
    shipping_carrier, shipping_cost,
    fee_mode, fee_fixed, fee_per_book, fee_percent, fee_min
  ) values (
    o_no, left(trim(p->>'customer_name'), 100), v_country, p->>'phone_dial', v_phone,
    case when v_country = 'SA' then v_short end,
    case when v_country <> 'SA' then left(trim(p->>'city'), 100) end,
    case when v_country <> 'SA' then left(trim(p->>'address_line'), 250) end,
    case when v_country <> 'SA' then nullif(left(trim(coalesce(p->>'postal_code', '')), 20), '') end,
    nullif(left(trim(coalesce(p->>'address_notes', '')), 200), ''),
    nullif(left(trim(coalesce(p->>'customer_notes', '')), 500), ''),
    v_carrier,
    v_ship,
    s.fee_mode, s.fee_fixed, s.fee_per_book, s.fee_percent, s.fee_min
  ) returning id into o_id;

  for it in select * from jsonb_array_elements(p->'items') loop
    if length(trim(coalesce(it->>'title', ''))) = 0 then raise exception 'اسم الكتاب مطلوب'; end if;
    v_qty := coalesce((it->>'quantity')::int, 1);
    if v_qty < 1 or v_qty > 20 then raise exception 'الكمية غير صحيحة'; end if;

    v_pub_id := null;
    v_pub_name := null;
    v_booth := nullif(upper(left(trim(coalesce(it->>'booth', '')), 20)), '');
    if coalesce(it->>'publisher_id', '') ~ '^[0-9a-f-]{36}$' then
      select id, name, coalesce(v_booth, booth) into v_pub_id, v_pub_name, v_booth
      from public.publishers where id = (it->>'publisher_id')::uuid;
    end if;
    v_pub_name := coalesce(v_pub_name, nullif(left(trim(coalesce(it->>'publisher_name', '')), 150), ''));
    if v_pub_name is null then raise exception 'دار النشر مطلوبة'; end if;

    insert into public.order_items (order_id, title, author, publisher_id, publisher_name, booth, quantity, accept_alternative, image_path, thumb_path)
    values (
      o_id, left(trim(it->>'title'), 200), nullif(left(trim(coalesce(it->>'author', '')), 150), ''),
      v_pub_id, v_pub_name, v_booth, v_qty, coalesce((it->>'accept_alternative')::boolean, false),
      case when coalesce(it->>'image_path', '') ~ '^\d{4}-\d{2}-\d{2}/[0-9a-f-]{36}\.jpg$' then it->>'image_path' end,
      case when coalesce(it->>'thumb_path', '') ~ '^\d{4}-\d{2}-\d{2}/[0-9a-f-]{36}_t\.jpg$' then it->>'thumb_path' end
    );
  end loop;

  insert into public.order_events (order_id, actor, message) values (o_id, 'العميل', 'أرسل العميل الطلب');

  return jsonb_build_object('order_no', o_no);
end;
$$;

create or replace function public.fair_board()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not public.is_staff() then raise exception 'غير مصرح'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', o.id, 'order_no', o.order_no, 'created_at', o.created_at, 'status', o.status,
      'customer_name', o.customer_name, 'country', o.country, 'shipping_carrier', o.shipping_carrier,
      'paid_at', o.paid_at,
      'items', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', i.id, 'title', i.title, 'author', i.author, 'publisher_id', i.publisher_id,
          'publisher_name', i.publisher_name, 'booth', i.booth, 'quantity', i.quantity, 'accept_alternative', i.accept_alternative,
          'image_path', i.image_path, 'thumb_path', i.thumb_path, 'unit_price', i.unit_price, 'status', i.status, 'fair_note', i.fair_note
        ) order by i.created_at)
        from public.order_items i where i.order_id = o.id
      ), '[]'::jsonb)
    ) order by o.created_at)
    from public.orders o
    where o.status in ('new', 'priced', 'paid', 'purchased', 'ready_to_ship')
       or (o.status = 'shipped' and o.shipped_at > now() - interval '2 days')
  ), '[]'::jsonb);
end;
$$;
