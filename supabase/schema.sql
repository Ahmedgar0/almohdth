-- =====================================================================
-- طلبات المعرض — دار المحدث
-- قاعدة البيانات (Supabase / PostgreSQL)
-- شغّل هذا الملف كاملاً مرة واحدة من: Supabase → SQL Editor → New query
--
-- الأدوار:
--   العميل   : بلا حساب في Supabase. يدخل بالاسم ورقم الجوال، ورقم الجوال هو حسابه.
--              يرسل الطلب ويرى طلباته عبر دالتين محددتين لا تكشفان الاسم ولا العنوان.
--   الإدارة  : staff.role = 'admin'  — صلاحية كاملة. الفريق يدخل بالبريد وكلمة المرور.
--   المعرض   : staff.role = 'fair'   — يرى الطلبات بلا بيانات تواصل، ويسعّر ويشتري ويغلّف عبر دوال محددة.
--
-- مراحل الطلب (orders.status):
--   new → priced → awaiting_payment → paid → purchased → ready_to_ship → shipped
--   (و cancelled في أي مرحلة)
--   new↔priced و paid↔purchased تتغير تلقائياً حسب حالة الكتب.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- الإعدادات (صف واحد)
-- ---------------------------------------------------------------------
create table if not exists public.settings (
  id int primary key default 1 check (id = 1),
  store_name text not null default 'دار المحدث',
  event_name text not null default 'معرض الرياض للكتاب',
  accepting_orders boolean not null default true,
  fee_mode text not null default 'fixed' check (fee_mode in ('fixed', 'per_book', 'percent')),
  fee_fixed numeric(10,2) not null default 15,
  fee_per_book numeric(10,2) not null default 5,
  fee_percent numeric(5,2) not null default 10,
  fee_min numeric(10,2) not null default 10,
  ship_redbox numeric(10,2) not null default 11.35,
  ship_smsa numeric(10,2) not null default 26,
  payment_hours int not null default 24,
  policies text not null default '',
  updated_at timestamptz not null default now()
);

insert into public.settings (id, policies) values (1,
'رسوم الخدمة منفصلة عن قيمة الكتب وتكلفة الشحن، وتُضاف إليهما في رابط الدفع.
نتواصل معك عبر واتساب على الرقم المسجّل لإبلاغك بأسعار الكتب والمبلغ الكامل وإرسال رابط الدفع.
لا نشتري أي كتاب قبل إتمام الدفع، ومدة صلاحية رابط الدفع 24 ساعة.
إذا نفد الكتاب من الجناح بعد الدفع، نعيد قيمته كاملة أو نضيفها رصيداً في محفظتك في المتجر حسب اختيارك.
يُشحن الطلب خلال 3 أيام عمل من تاريخ الدفع.
الطلبات الدولية تُشحن عبر DHL، وتكلفة الشحن تُحدد بعد تسعير الطلب حسب الدولة والوزن، والرسوم الجمركية في بلد العميل يتحملها العميل.')
on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- الفريق: يُضاف بالبريد من لوحة الإدارة، قبل أو بعد أول دخول
-- ---------------------------------------------------------------------
create table if not exists public.staff (
  email text primary key check (email = lower(email)),
  name text,
  role text not null default 'fair' check (role in ('admin', 'fair')),
  created_at timestamptz not null default now()
);

create or replace function public.my_email()
returns text language sql stable as $$
  select lower(coalesce(auth.jwt()->>'email', ''));
$$;

create or replace function public.staff_role()
returns text
language sql stable security definer set search_path = public
as $$
  select role from public.staff where email = public.my_email() and public.my_email() <> '';
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public
as $$ select coalesce(public.staff_role() = 'admin', false); $$;

create or replace function public.is_staff()
returns boolean language sql stable security definer set search_path = public
as $$ select public.staff_role() is not null; $$;

grant execute on function public.staff_role() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_staff() to authenticated;

-- ---------------------------------------------------------------------
-- دور النشر والأجنحة
-- ---------------------------------------------------------------------
create table if not exists public.publishers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  booth text,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- الطلبات والكتب وسجل الأحداث
-- ---------------------------------------------------------------------
create sequence if not exists public.order_no_seq start 1001;

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_no text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  customer_name text not null,
  country text not null,
  phone_dial text not null,
  phone text not null,
  short_address text,
  city text,
  address_line text,
  postal_code text,
  address_notes text,
  customer_notes text,
  shipping_carrier text not null check (shipping_carrier in ('redbox', 'smsa', 'dhl')),
  shipping_cost numeric(10,2),
  status text not null default 'new' check (status in
    ('new', 'priced', 'awaiting_payment', 'paid', 'purchased', 'ready_to_ship', 'shipped', 'cancelled')),
  -- نسخة من إعدادات الرسوم وقت إرسال الطلب
  fee_mode text not null,
  fee_fixed numeric(10,2) not null default 0,
  fee_per_book numeric(10,2) not null default 0,
  fee_percent numeric(5,2) not null default 0,
  fee_min numeric(10,2) not null default 0,
  payment_link text,
  quote_sent_at timestamptz,
  paid_at timestamptz,
  shipped_at timestamptz,
  tracking_number text,
  admin_notes text
);
create index if not exists orders_status_idx on public.orders (status, created_at desc);
create index if not exists orders_phone_idx on public.orders (phone_dial, phone, created_at desc);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  created_at timestamptz not null default now(),
  title text not null,
  author text,
  publisher_id uuid references public.publishers(id) on delete set null,
  publisher_name text not null,
  quantity int not null default 1 check (quantity between 1 and 20),
  accept_alternative boolean not null default false,
  image_path text,
  unit_price numeric(10,2) check (unit_price is null or unit_price >= 0),
  -- pending: بانتظار التسعير · available: مسعّر ومتوفر · unavailable: غير متوفر
  -- declined: ألغاه العميل بعد معرفة السعر · purchased: تم الشراء
  status text not null default 'pending' check (status in ('pending', 'available', 'unavailable', 'declined', 'purchased')),
  fair_note text
);
create index if not exists order_items_order_idx on public.order_items (order_id);

create table if not exists public.order_events (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  created_at timestamptz not null default now(),
  actor text,
  message text not null
);
create index if not exists order_events_order_idx on public.order_events (order_id, created_at);

-- ---------------------------------------------------------------------
-- منطق المراحل التلقائي
-- ---------------------------------------------------------------------
create or replace function public.actor_label()
returns text language sql stable security definer set search_path = public
as $$
  select coalesce(
    (select coalesce(name, email) from public.staff where email = public.my_email()),
    nullif(public.my_email(), ''),
    'النظام');
$$;

create or replace function public.sync_order_status(p_order uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  st text;
  pending int;
  live int;
  bought int;
begin
  select status into st from public.orders where id = p_order for update;
  select
    count(*) filter (where status = 'pending'),
    count(*) filter (where status in ('available', 'purchased', 'pending')),
    count(*) filter (where status = 'purchased')
  into pending, live, bought
  from public.order_items where order_id = p_order;

  if st in ('new', 'priced') then
    update public.orders set status = case when pending > 0 then 'new' else 'priced' end, updated_at = now()
    where id = p_order and status <> case when pending > 0 then 'new' else 'priced' end;
  elsif st in ('paid', 'purchased') then
    update public.orders set status = case when live > 0 and bought = live then 'purchased' else 'paid' end, updated_at = now()
    where id = p_order and status <> case when live > 0 and bought = live then 'purchased' else 'paid' end;
  end if;
end;
$$;

create or replace function public.trg_items_sync()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform public.sync_order_status(coalesce(new.order_id, old.order_id));
  return null;
end;
$$;

drop trigger if exists items_sync on public.order_items;
create trigger items_sync after update of status, unit_price on public.order_items
  for each row execute function public.trg_items_sync();

create or replace function public.status_label(s text)
returns text language sql immutable as $$
  select case s
    when 'new' then 'بانتظار التسعير'
    when 'priced' then 'تم التسعير'
    when 'awaiting_payment' then 'بانتظار الدفع'
    when 'paid' then 'مدفوع، بانتظار الشراء'
    when 'purchased' then 'تم الشراء، بانتظار التغليف'
    when 'ready_to_ship' then 'جاهز للشحن'
    when 'shipped' then 'تم الشحن'
    when 'cancelled' then 'ملغي'
    else s end;
$$;

create or replace function public.trg_order_status_log()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.status is distinct from old.status then
    insert into public.order_events (order_id, actor, message)
    values (new.id, public.actor_label(), 'نقل الطلب إلى «' || public.status_label(new.status) || '»');
    if new.status = 'awaiting_payment' and new.quote_sent_at is null then new.quote_sent_at := now(); end if;
    if new.status = 'paid' and new.paid_at is null then new.paid_at := now(); end if;
    if new.status = 'shipped' and new.shipped_at is null then new.shipped_at := now(); end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists order_status_log on public.orders;
create trigger order_status_log before update on public.orders
  for each row execute function public.trg_order_status_log();

-- ---------------------------------------------------------------------
-- الصلاحيات (RLS)
-- ---------------------------------------------------------------------
alter table public.settings enable row level security;
alter table public.staff enable row level security;
alter table public.publishers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_events enable row level security;

drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select using (true);
drop policy if exists settings_admin on public.settings;
create policy settings_admin on public.settings for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists staff_admin on public.staff;
create policy staff_admin on public.staff for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists publishers_read on public.publishers;
create policy publishers_read on public.publishers for select using (true);
drop policy if exists publishers_admin on public.publishers;
create policy publishers_admin on public.publishers for all to authenticated using (public.is_admin()) with check (public.is_admin());


drop policy if exists orders_admin on public.orders;
create policy orders_admin on public.orders for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists items_admin on public.order_items;
create policy items_admin on public.order_items for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists events_admin on public.order_events;
create policy events_admin on public.order_events for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ---------------------------------------------------------------------
-- العميل: إرسال الطلب
-- ---------------------------------------------------------------------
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
  excluded text[] := array[
    'DZ','AO','BJ','BW','BF','BI','CV','CM','CF','TD','KM','CG','CD','CI','DJ','EG','GQ','ER','SZ','ET',
    'GA','GM','GH','GN','GW','KE','LS','LR','LY','MG','MW','ML','MR','MU','MA','MZ','NA','NE','NG','RW',
    'ST','SN','SC','SL','SO','ZA','SS','SD','TZ','TG','TN','UG','ZM','ZW','EH','RE','YT','SH',
    'YE','IQ','SY','LB','JO','PS','IL'
  ];
begin
  select * into s from public.settings where id = 1;
  if not coalesce(s.accepting_orders, false) then raise exception 'استقبال الطلبات متوقف حالياً'; end if;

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
    if coalesce(it->>'publisher_id', '') ~ '^[0-9a-f-]{36}$' then
      select id, name into v_pub_id, v_pub_name from public.publishers where id = (it->>'publisher_id')::uuid;
    end if;
    v_pub_name := coalesce(v_pub_name, nullif(left(trim(coalesce(it->>'publisher_name', '')), 150), ''));
    if v_pub_name is null then raise exception 'دار النشر مطلوبة'; end if;

    insert into public.order_items (order_id, title, author, publisher_id, publisher_name, quantity, accept_alternative, image_path)
    values (
      o_id, left(trim(it->>'title'), 200), nullif(left(trim(coalesce(it->>'author', '')), 150), ''),
      v_pub_id, v_pub_name, v_qty, coalesce((it->>'accept_alternative')::boolean, false),
      case when coalesce(it->>'image_path', '') ~ '^\d{4}-\d{2}-\d{2}/[0-9a-f-]{36}\.jpg$' then it->>'image_path' end
    );
  end loop;

  insert into public.order_events (order_id, actor, message) values (o_id, 'العميل', 'أرسل العميل الطلب');

  return jsonb_build_object('order_no', o_no);
end;
$$;
revoke all on function public.submit_order(jsonb) from public;
grant execute on function public.submit_order(jsonb) to anon, authenticated;

-- ---------------------------------------------------------------------
-- العميل: طلباتي (بلا ملاحظات داخلية)
-- ---------------------------------------------------------------------
drop function if exists public.my_orders();

-- توحيد رقم الجوال: أرقام فقط، بلا مفتاح الدولة ولا الصفر البادئ
create or replace function public.norm_phone(p_dial text, p_phone text)
returns text language plpgsql immutable as $$
declare ph text;
begin
  ph := regexp_replace(translate(coalesce(p_phone, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
  ph := regexp_replace(ph, '^00', '');
  if left(ph, length(p_dial)) = p_dial and length(ph) > length(p_dial) + 6 then
    ph := substr(ph, length(p_dial) + 1);
  end if;
  return regexp_replace(ph, '^0+', '');
end;
$$;

-- طلبات رقم جوال: المرحلة والكتب والمبالغ فقط، بلا اسم ولا عنوان
create or replace function public.my_orders(p_dial text, p_phone text)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'order_no', o.order_no,
    'status', o.status,
    'created_at', o.created_at,
    'shipping_carrier', o.shipping_carrier,
    'shipping_cost', case when o.shipping_carrier = 'dhl' and o.status in ('new', 'priced') then null else o.shipping_cost end,
    'payment_link', case when o.status = 'awaiting_payment' then o.payment_link end,
    'tracking_number', case when o.status = 'shipped' then o.tracking_number end,
    'fee_mode', o.fee_mode, 'fee_fixed', o.fee_fixed, 'fee_per_book', o.fee_per_book,
    'fee_percent', o.fee_percent, 'fee_min', o.fee_min,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'title', i.title, 'publisher_name', i.publisher_name, 'quantity', i.quantity, 'status', i.status,
        'unit_price', case when o.status in ('new', 'priced') then null else i.unit_price end
      ) order by i.created_at)
      from public.order_items i where i.order_id = o.id
    ), '[]'::jsonb)
  ) order by o.created_at desc), '[]'::jsonb)
  from public.orders o
  where coalesce(p_dial, '') ~ '^\d{1,4}$'
    and o.phone_dial = p_dial
    and o.phone = public.norm_phone(p_dial, p_phone)
    and length(public.norm_phone(p_dial, p_phone)) >= 6;
$$;
revoke all on function public.my_orders(text, text) from public;
grant execute on function public.my_orders(text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- المعرض: لوحة العمل (بلا جوال ولا بريد ولا عنوان)
-- ---------------------------------------------------------------------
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
          'publisher_name', i.publisher_name, 'quantity', i.quantity, 'accept_alternative', i.accept_alternative,
          'image_path', i.image_path, 'unit_price', i.unit_price, 'status', i.status, 'fair_note', i.fair_note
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
revoke all on function public.fair_board() from public, anon;
grant execute on function public.fair_board() to authenticated;

-- تحديث كتب من المعرض. p_action: price | unavailable | note | purchased | unpurchase | reprice
create or replace function public.fair_update_items(p_ids uuid[], p_action text, p_price numeric default null, p_note text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  r record;
begin
  if not public.is_staff() then raise exception 'غير مصرح'; end if;
  for r in
    select i.id, i.title, o.id as order_id, o.status as ostatus, i.status
    from public.order_items i join public.orders o on o.id = i.order_id
    where i.id = any(p_ids)
  loop
    if p_action in ('price', 'unavailable', 'reprice') then
      if r.ostatus not in ('new', 'priced') then raise exception 'لا يمكن تعديل السعر بعد إرسال السعر للعميل'; end if;
      if p_action = 'unavailable' then
        insert into public.order_events (order_id, actor, message) values (r.order_id, public.actor_label(), '«' || r.title || '» غير متوفر');
        update public.order_items set status = 'unavailable', unit_price = null where id = r.id;
      elsif p_action = 'reprice' then
        update public.order_items set status = 'pending', unit_price = null where id = r.id;
      else
        if p_price is null or p_price < 0 then raise exception 'السعر غير صحيح'; end if;
        insert into public.order_events (order_id, actor, message) values (r.order_id, public.actor_label(), 'سعّر «' || r.title || '» بـ ' || p_price || ' ر.س');
        update public.order_items set status = 'available', unit_price = p_price where id = r.id;
      end if;
    elsif p_action = 'note' then
      update public.order_items set fair_note = nullif(left(trim(coalesce(p_note, '')), 200), '') where id = r.id;
    elsif p_action in ('purchased', 'unpurchase', 'soldout') then
      if r.ostatus not in ('paid', 'purchased') then raise exception 'الشراء متاح بعد تأكيد الدفع فقط'; end if;
      if p_action = 'purchased' and r.status = 'available' then
        update public.order_items set status = 'purchased' where id = r.id;
      elsif p_action = 'unpurchase' and r.status = 'purchased' then
        update public.order_items set status = 'available' where id = r.id;
      elsif p_action = 'soldout' and r.status in ('available', 'purchased') then
        update public.order_items set status = 'unavailable' where id = r.id;
        insert into public.order_events (order_id, actor, message)
        values (r.order_id, public.actor_label(), '«' || r.title || '» نفد بعد الدفع، يلزم استرجاع قيمته للعميل');
      end if;
    else
      raise exception 'إجراء غير معروف';
    end if;
  end loop;
end;
$$;
revoke all on function public.fair_update_items(uuid[], text, numeric, text) from public, anon;
grant execute on function public.fair_update_items(uuid[], text, numeric, text) to authenticated;

-- المعرض: تم التغليف (purchased → ready_to_ship)
create or replace function public.fair_mark_packed(p_order uuid, p_undo boolean default false)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_staff() then raise exception 'غير مصرح'; end if;
  if p_undo then
    update public.orders set status = 'purchased' where id = p_order and status = 'ready_to_ship';
  else
    update public.orders set status = 'ready_to_ship' where id = p_order and status = 'purchased';
    if not found then raise exception 'الطلب ليس جاهزاً للتغليف'; end if;
  end if;
end;
$$;
revoke all on function public.fair_mark_packed(uuid, boolean) from public, anon;
grant execute on function public.fair_mark_packed(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------
-- صور الكتب (Storage): الزائر يرفع فقط، والصور بروابط عامة بأسماء عشوائية
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('book-images', 'book-images', true, 3145728, array['image/jpeg'])
on conflict (id) do nothing;

drop policy if exists "book images: customers upload" on storage.objects;
create policy "book images: customers upload" on storage.objects
  for insert to anon, authenticated with check (bucket_id = 'book-images');

drop policy if exists "book images: admin manage" on storage.objects;
create policy "book images: admin manage" on storage.objects
  for all to authenticated
  using (bucket_id = 'book-images' and public.is_admin())
  with check (bucket_id = 'book-images' and public.is_admin());

-- ---------------------------------------------------------------------
-- التحديث اللحظي
-- ---------------------------------------------------------------------
do $$
begin
  begin alter publication supabase_realtime add table public.orders; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.order_items; exception when duplicate_object then null; end;
end $$;

-- =====================================================================
-- تحديث 002 (مضمّن هنا للتثبيت الجديد)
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

-- =====================================================================
-- تحديث 003 (مضمّن هنا للتثبيت الجديد): دور النشر المشاركة في معرض الرياض الدولي للكتاب 2026 وأجنحتها (402 دار)
-- آمن للتشغيل أكثر من مرة: يحدّث جناح الدار الموجودة بالاسم نفسه ويضيف غير الموجودة
-- =====================================================================
alter table public.publishers add column if not exists country text;

with v(name, booth, country) as (values
  ('دار إدراك المعرفية للنشر والتوزيع', 'C-19', 'السعودية'),
  ('دار الصميعي للنشر والتوزيع', 'A-40', 'السعودية'),
  ('محيط القمة', 'A-48', 'السعودية'),
  ('شركة مكتبة المتنبي المحدودة', 'D-110', 'السعودية'),
  ('دار المحبرة للنشر والتوزيع', 'E-80', 'السعودية'),
  ('الناشر المتميز', 'D-32', 'السعودية'),
  ('دار بصيرة للنشر والتوزيع', 'G-55', 'السعودية'),
  ('دار ركن حيث السفر للنشر و التوزيع', 'C-106', 'السعودية'),
  ('مؤسسة دار المنارة التجارية', 'A-74', 'السعودية'),
  ('ميلاد', 'C-47', 'السعودية'),
  ('شركة دار تشكيل للنشر والتوزيع', 'A-60', 'السعودية'),
  ('دار الآمال الكبرى للنشر والتوزيع', 'B-30', 'السعودية'),
  ('مؤسسة المحتوى الرابع للنشر', 'A-75', 'السعودية'),
  ('دار أطلس الخضراء للنشر والتوزيع', 'D-88', 'السعودية'),
  ('مكتبة قيصرية الكتاب', 'D-35', 'السعودية'),
  ('مؤسسة المستقبل للنشر والتوزيع', 'E-69', 'السعودية'),
  ('مؤسسة التراث غير الربحية', 'B-01', 'السعودية'),
  ('ناشر للنشر والتوزيع', 'E-12', 'السعودية'),
  ('دار سلف للنشر والتوزيع', 'E-134', 'السعودية'),
  ('دار مضامين للنشر والتوزيع', 'B-03', 'السعودية'),
  ('مؤسسة مدينة الاذكياء للتجارة', 'G-27', 'السعودية'),
  ('منشورات ضفة', 'E-119', 'السعودية'),
  ('Epilogue', 'D-26', 'السعودية'),
  ('مكتبة دار المنهاج للنشر والتوزيع بالرياض', 'D-104', 'السعودية'),
  ('نادي الكتاب العربي للنشر والتوزيع', 'E-102', 'السعودية'),
  ('نضد للنشر والتوزيع', 'D-14', 'السعودية'),
  ('رصانة: المعهد الدولي للدراسات الإيرانية', 'E-17', 'السعودية'),
  ('برايم بوك للنشر', 'E-50', 'السعودية'),
  ('دار جامعة الملك سعود', 'D-77', 'السعودية'),
  ('كلية الملك فهد الامنية', 'D-153', 'السعودية'),
  ('دار العجائب للنشر والتوزيع', 'F-03', 'السعودية'),
  ('عالم حروف', 'G-19', 'السعودية'),
  ('مركز الملك عبدالعزيز الثقافي العالمي (اثراء)', 'D-98', 'السعودية'),
  ('دار لوامع الانوار للنشر والتوزيع', 'D-148', 'السعودية'),
  ('مكتبة كتبكم', 'E-79', 'السعودية'),
  ('الدار العربية للعلوم ناشرون', 'B-19', 'السعودية'),
  ('دار اسفار للنشر', 'G-13', 'السعودية'),
  ('شركة مفازة للإنتاج الاعلامي', 'D-162', 'السعودية'),
  ('مركز الادب العربي للنشر والتوزيع', 'C-71', 'السعودية'),
  ('دار صفحات كتاب للنشر والتوزيع', 'A-24', 'السعودية'),
  ('دار شبابنا للنشر', 'G-11', 'السعودية'),
  ('دار وقف دلائل للنشر والتوزيع', 'D-66', 'السعودية'),
  ('Kingdom of Books', 'D-146', 'السعودية'),
  ('مركز ادب بوك للنشر والتوزيع', 'C-95', 'السعودية'),
  ('دار كايزن', 'E-99', 'السعودية'),
  ('دار عاصمة للنشر والتوزيع', 'D-121', 'السعودية'),
  ('دار السياق للنشر والتوزيع', 'D-81', 'السعودية'),
  ('دار الخيال السردي', 'C-101', 'السعودية'),
  ('شركة دار ميثاق ناشرون للنشر والتوزيع', 'A-12', 'السعودية'),
  ('دار راوي للنشر', 'E-06', 'السعودية'),
  ('شركة دار عصير الكتب للنشر', 'D-01', 'السعودية'),
  ('شركة دار الافهام للنشر والتوزيع', 'D-158', 'السعودية'),
  ('مكتية القانون والاقتصاد', 'A-55', 'السعودية'),
  ('كادي ورمادي للنشر والتوزيع', 'E-03', 'السعودية'),
  ('دار إرفاء للنشر والتوزيع', 'A-26', 'السعودية'),
  ('دار إن بي دي للنشر والتوزيع', 'D-138', 'السعودية'),
  ('دار كيان للشر والتوزيع', 'A-62', 'السعودية'),
  ('دار أفكار مبتكرة للنشر', 'E-62', 'السعودية'),
  ('دار كلمات للنشر والتوزيع', 'B-11', 'السعودية'),
  ('منشورات زرافة', 'G-31', 'السعودية'),
  ('أمّا بعد', 'B-31', 'السعودية'),
  ('منشورات نخلة', 'D-107', 'السعودية'),
  ('دار حبر للنشر', 'A-71', 'السعودية'),
  ('مؤسسة سرمدية', 'F-24', 'السعودية'),
  ('دار ماي بوك للنشر والتوزيع', 'A-81', 'السعودية'),
  ('جسور الثقافة للنشر والتوزيع', 'A-82', 'السعودية'),
  ('دار الاثراء المعرفي للنشر والتوزيع', 'C-93', 'السعودية'),
  ('دار أهوى للنشر', 'C-22', 'السعودية'),
  ('منشورات صفحات', 'C-13', 'السعودية'),
  ('شركة آفاق المعرفة للنشر والتوزيع', 'F-36', 'السعودية'),
  ('منشورات سدرة أدب', 'A-50', 'السعودية'),
  ('دار العمرية للنشر والتوزيع', 'D-117', 'السعودية'),
  ('المجلة العربية', 'C-94', 'السعودية'),
  ('دار العلياء للنشر والتوزيع', 'E-05', 'السعودية'),
  ('شركة مجموعة زاد للنشر', 'D-103', 'السعودية'),
  ('دار ملتقى الأدباء للنشر والتوزيع', 'A-47', 'السعودية'),
  ('الدار العالمية للكتاب الإسلامي', 'E-77', 'السعودية'),
  ('مركز البحوث والتواصل المعرفي', 'A-38', 'السعودية'),
  ('متجر صفحات', 'C-23', 'السعودية'),
  ('شركة تمام العالمية', 'D-163', 'السعودية'),
  ('مكتبة دارة التحبير للنشر والتوزيع', 'F-22', 'السعودية'),
  ('روائع الكتب للنشر والتوزيع', 'A-57', 'السعودية'),
  ('دار الثلوثية للنشر والتوزيع', 'D-46', 'السعودية'),
  ('خطوط وظلال للنشر والتوزيع', 'A-46', 'السعودية'),
  ('دار الكتاب التربوي للتجارة', 'D-149', 'السعودية'),
  ('دار المحدث للنشر والتوزيع', 'A-07', 'السعودية'),
  ('دار العقل المضيء', 'G-17', 'السعودية'),
  ('مؤسسة الدرر السنية للنشر', 'E-127', 'السعودية'),
  ('دار مؤسسة ساعي لتطوير الاوقاف', 'A-80', 'السعودية'),
  ('دار ابن الجوزي للنشر', 'B-09', 'السعودية'),
  ('دار الفيصل الثقافية للنشر والتوزيع', 'D-100', 'السعودية'),
  ('يسطرون للنشر', 'A-49', 'السعودية'),
  ('دار طيبة الخضراء للنشر والتوزيع', 'D-56', 'السعودية'),
  ('دار بوابة المصادر للنشر والتوزيع', 'E-118', 'السعودية'),
  ('شركة مدارك للنشر والتوزيع', 'C-43', 'السعودية'),
  ('مكتبة الملك عبدالعزيز العامة', 'D-07', 'السعودية'),
  ('دارالاندلسية للنشر والتوزيع', 'C-103', 'السعودية'),
  ('شركة دار الوراق للنشر والتوزيع', 'C-99', 'السعودية'),
  ('مكتبة الرشد للنشر', 'D-34', 'السعودية'),
  ('دارة الملك عبدالعزيز', 'E-54', 'السعودية'),
  ('دار عالم اللغات للنشر والتوزيع', 'B-29', 'السعودية'),
  ('دارريادة للنشر والتوزيع', 'F-05', 'السعودية'),
  ('مؤسسة دار ورقاء للنشر والتوزيع', 'E-87', 'السعودية'),
  ('شركة العبيكان للتغليم', 'C-15', 'السعودية'),
  ('دار نزهات للنشر والتوزيع', 'E-82', 'السعودية'),
  ('دار الفكر الجديد للنشر والتوزيع', 'A-83', 'السعودية'),
  ('مركز مشروع أفق المعرفي', 'D-112', 'السعودية'),
  ('دار نشر بجامعة الامام محمد بن سعود', 'E-51', 'السعودية'),
  ('شركة المستقبل الرقمي التجارية', 'D-144', 'السعودية'),
  ('عطاءات العلم', 'C-01', 'السعودية'),
  ('دار اروى العربية للنشر والتوزيع', 'G-56', 'السعودية'),
  ('الأمانة العامة لجائزة الملك فيصل', 'F-08', 'السعودية'),
  ('دار سليمان عبدالله الميمان للنشر والتوزيع', 'B-17', 'السعودية'),
  ('ناشر الصحراء', 'B-05', 'السعودية'),
  ('ثقف للنشر', 'A-13', 'السعودية'),
  ('دار الإداوة للنشر', 'C-20', 'السعودية'),
  ('دار الحضارة للنشر والتوزيع', 'E-10', 'السعودية'),
  ('دار ورقة', 'G-06', 'السعودية'),
  ('مكتبة سقف الكفاية للتجارة', 'A-10', 'السعودية'),
  ('مركز نون', 'D-58', 'السعودية'),
  ('مؤسسة العلامة الذهبى للنشر والتوزيع', 'A-22', 'السعودية'),
  ('دار صوت مؤلف للنشر والتوزيع', 'A-72', 'السعودية'),
  ('مؤسسة زياد فهد الرويلي للنشر والتجارة', 'G-05', 'السعودية'),
  ('مكتبة الطفل الذكى للنشر والطباعة', 'F-20', 'السعودية'),
  ('شركة دار سماوة للنشر والانتاج الاعلامي', 'E-47', 'السعودية'),
  ('دار كاغد للنشر والتوزيع', 'A-30', 'السعودية'),
  ('شركة يعرب الأدبية للنشر والتوزيع', 'A-67', 'السعودية'),
  ('التعلم التقنى للنشر', 'F-18', 'السعودية'),
  ('الحكمي', 'C-08', 'السعودية'),
  ('دار الكاتب', 'C-64', 'السعودية'),
  ('دار ندفة للنشر', 'F-04', 'السعودية'),
  ('دار البشير للنشر والتوزيع', 'E-92', 'السعودية'),
  ('دار شجون للنشر والتوزيع', 'A-04', 'السعودية'),
  ('دار امجاد حنين للنشر والتوزيع', 'G-47', 'السعودية'),
  ('التربويون للنشر والتوزيع', 'G-23', 'السعودية'),
  ('أضواء المعرفة', 'E-130', 'السعودية'),
  ('منشورات حياه', 'A-23', 'السعودية'),
  ('سارت للفنون', 'D-140', 'السعودية'),
  ('شركة النخبة المثقفة', 'D-16', 'السعودية'),
  ('الرواية والراوى للنشر والتوزيع', 'F-28', 'السعودية'),
  ('دار رشم', 'A-58', 'السعودية'),
  ('مجمع الملك عبدالعزيز للمكتبات والوقفية', 'D-115', 'السعودية'),
  ('جبل عمان', 'A-16', 'السعودية'),
  ('الكتاب الجامعي', 'A-41', 'السعودية'),
  ('الإجادة المطورة', 'D-126', 'السعودية'),
  ('متون الثقافة', 'D-127', 'السعودية'),
  ('جدل للنشر', 'A-18', 'السعودية'),
  ('جمعية الترجمة', 'B-07', 'السعودية'),
  ('كنوز اشبيليا', 'B-28', 'السعودية'),
  ('مناهج الطفولة', 'E-38', 'السعودية'),
  ('تربية قيادية', 'G-20', 'السعودية'),
  ('نجمة القراء', 'D-78', 'السعودية'),
  ('دار تنوين للنشر والتوزيع', 'E-108', 'السعودية'),
  ('الرواية الخليجية', 'G-51', 'السعودية'),
  ('سلمى التجارية', 'A-69', 'السعودية'),
  ('ايجل الكتاب', 'E-94', 'السعودية'),
  ('الهدى الثقافية', 'E-40', 'السعودية'),
  ('الصفحة سبعة', 'E-100', 'السعودية'),
  ('الطفل القارئ', 'G-41', 'السعودية'),
  ('مقاربة للن', 'A-08', 'السعودية'),
  ('سطور البحث العلمي', 'C-89', 'السعودية'),
  ('خوارزميات التعليمية', 'D-150', 'السعودية'),
  ('أديب المدينة', 'A-37', 'السعودية'),
  ('جمعية الفلسفة', 'E-116', 'السعودية'),
  ('دار المنهاج', 'E-43', 'السعودية'),
  ('دار قرطبة', 'A-73', 'السعودية'),
  ('جسور الدانة', 'B-27', 'السعودية'),
  ('دار أثر للنشر والتوزيع', 'D-92', 'السعودية'),
  ('دار مدار الفكر للنشر والتوزيع', 'C-50', 'السعودية'),
  ('مركز اس مس للنشر والتوزيع', 'E-01', 'السعودية'),
  ('تميمة الخليج', 'G-21', 'السعودية'),
  ('دار الطرفين', 'E-78', 'السعودية'),
  ('دار أملاك التراث', 'E-09', 'السعودية'),
  ('دار أحجية للنشر والتوزيع', 'E-135', 'السعودية'),
  ('Manga Arabia', 'G-43', 'السعودية'),
  ('Asora X', 'G-07', 'السعودية'),
  ('مكتبة الملك فهد الوطنية', 'D-54', 'السعودية'),
  ('وهد العربية', 'A-14', 'السعودية'),
  ('معهد الإدارة العامة', 'D-24', 'السعودية'),
  ('دار طرس للنشر والتوزيع', 'C-73', 'السعودية'),
  ('جمعية الأدب المهنية', 'F-02', 'السعودية'),
  ('جائزة الامير محمد بن سلمان للتعاون الثقافي بين المملكة العربية السعودية وجمهورية الصين الشعبية', 'F-10', 'السعودية'),
  ('جامعة الرياض للفنون', 'E-52', 'السعودية'),
  ('جامعة الأميرة نورة', 'D-106', 'السعودية'),
  ('تأثير للنشر', 'D-21', 'السعودية'),
  ('جمعية النشر', 'B-25', 'السعودية'),
  ('هيئة فنون الطهي', 'D-22', 'السعودية'),
  ('مؤسسة الشيخ محمد بن صالح العثيمين الخيرية', 'C-35', 'السعودية'),
  ('مركز عباقر للنشر والتوزيع', 'E-34', 'السعودية'),
  ('مركز عبدالرحمن السديري الثقافي', 'C-105', 'السعودية'),
  ('مؤسسة الشيخ حمد الجاسر الثقافية', 'D-123', 'السعودية'),
  ('مجمع الملك سلمان العالمي للغة العربية', 'D-52', 'السعودية'),
  ('دار أدب للنشر والتوزيع', 'A-84', 'السعودية'),
  ('دعوة البشير-فنون', 'E-16', 'السعودية'),
  ('مؤسسة دار أسفار المعرفة للنشر والتوزيع', 'D-76', 'السعودية'),
  ('مجموعة شركة تكوين المتحدة', 'G-49', 'السعودية'),
  ('شركة إثراء المتون المحدودة', 'F-42', 'السعودية'),
  ('وزارة الشؤون الإسلامية والدعوة والإرشاد', 'D-105', 'السعودية'),
  ('دار زارت', 'E-48', 'السعودية'),
  ('مركز الريادة الثقافية للفنون', 'D-160', 'السعودية'),
  ('شركة تفسير البيان للبحوث والدراسات', 'D-159', 'السعودية'),
  ('جمعية آداب وفنون السرد', 'D-59', 'السعودية'),
  ('دار العلماء', 'D-11', 'مصر'),
  ('دار رؤية', 'C-76', 'مصر'),
  ('دار السلام للطباعة والنشر والتوزيع والترجمة', 'D-15', 'مصر'),
  ('الكرمة للنشر', 'C-31', 'مصر'),
  ('المؤسسة العربية ناشرون وموزعون', 'E-45', 'مصر'),
  ('الدار المصرية اللبنانية', 'E-24', 'مصر'),
  ('العالية للنشر والخدمات التعليمية', 'G-46', 'مصر'),
  ('مكتبة الانجلو المصرية', 'C-48', 'مصر'),
  ('مكتبة مدبولي', 'F-34', 'مصر'),
  ('دار نهضة مصر للنشر', 'D-69', 'مصر'),
  ('مركز المحروسة للنشر والخدمات الصحفية والمعلومات', 'C-87', 'مصر'),
  ('افاق للنشر والتوزيع', 'C-63', 'مصر'),
  ('دار الشروق', 'C-05', 'مصر'),
  ('دار التدوين العربي', 'D-118', 'مصر'),
  ('الدار الذهبية', 'D-161', 'مصر'),
  ('شركة دار اللؤلؤة للنشر', 'B-06', 'مصر'),
  ('الرواق للنشر والتوزيع', 'C-59', 'مصر'),
  ('دار دون', 'A-01', 'مصر'),
  ('ديوان الشرق', 'F-32', 'مصر'),
  ('دار مصر للنشر والتوزيع', 'C-78', 'مصر'),
  ('مجموعة بيت الحكمة للصناعات الثقافية', 'D-19', 'مصر'),
  ('دار الؤلؤة', 'D-12', 'مصر'),
  ('السندباد', 'E-125', 'مصر'),
  ('مؤسسة ابداع للاعلام والنشر', 'D-13', 'مصر'),
  ('مدارات للأبحاث', 'A-39', 'مصر'),
  ('مؤسسة مون', 'G-45', 'مصر'),
  ('دار الهالة للنشر والتوزيع', 'D-124', 'مصر'),
  ('دار أدباء 2000للنشر والتوزيع', 'D-60', 'مصر'),
  ('يورك للنشر والتوزيع', 'E-90', 'مصر'),
  ('دار العين للنشر والتوزيع', 'C-61', 'مصر'),
  ('Master for Publishing and Distribution', 'C-29', 'مصر'),
  ('دار النفائس مصر للنشر والتوزيع', 'D-156', 'مصر'),
  ('نيسان للنشر والتوزيع', 'D-79', 'مصر'),
  ('مكتبة المعارف الحديثة', 'C-104', 'مصر'),
  ('السراج للنشر والتوزيع', 'D-122', 'مصر'),
  ('صفحات عربية', 'D-33', 'مصر'),
  ('دار التوفيق للطباعة', 'G-22', 'سوريا'),
  ('دار مملكة المعرفة', 'G-52', 'سوريا'),
  ('دار القلم العربي', 'A-21', 'سوريا'),
  ('دار الرواد للنشر', 'E-36', 'سوريا'),
  ('دار شروق', 'B-04', 'سوريا'),
  ('دار التقوى للطباعة والنشر والتوزيع', 'E-117', 'سوريا'),
  ('بيت الحكمة', 'C-102', 'سوريا'),
  ('العلماء الصغار', 'E-39', 'سوريا'),
  ('دار الفكر للطباعة والتوزيع والنشر-سوريا', 'C-37', 'سوريا'),
  ('ارشاد للنشر', 'C-11', 'سوريا'),
  ('دار تموز ديموزي', 'C-49', 'سوريا'),
  ('دار نينوى للدراسات والنشر والتوزيع', 'E-123', 'سوريا'),
  ('الدار الشامية -دمشق', 'C-10', 'سوريا'),
  ('دار روائع الكتب', 'A-03', 'سوريا'),
  ('دار ربيع للنشر', 'G-35', 'سوريا'),
  ('دار نجمة', 'G-53', 'سوريا'),
  ('العصماء', 'A-63', 'سوريا'),
  ('دار المنهاج القويم للنشر والتوزيع', 'D-157', 'سوريا'),
  ('دار أفكار للنشر', 'C-12', 'سوريا'),
  ('دار المعراج', 'E-129', 'سوريا'),
  ('دار المبدع', 'A-54', 'سوريا'),
  ('ممدوح عدوان للنشر', 'A-06', 'سوريا'),
  ('دار الغوثاني', 'C-09', 'سوريا'),
  ('دار ورد للنشر والتوزيع', 'E-98', 'سوريا'),
  ('دار الحوار', 'C-77', 'سوريا'),
  ('دار وحي القلم', 'E-109', 'سوريا'),
  ('دار القلم للطباعة والنشر والتوزيع', 'F-30', 'سوريا'),
  ('دار مؤسسة السباعي للنشر', 'G-04', 'سوريا'),
  ('دار اليقين سورية', 'E-35', 'سوريا'),
  ('دار كلمات للطباعة والنشر والتوزيع', 'D-155', 'سوريا'),
  ('Encyclomedia', 'E-70', 'لبنان'),
  ('مؤسسة الانتشار العربي', 'D-108', 'لبنان'),
  ('مكتبة حسن العصرية', 'A-35', 'لبنان'),
  ('دار هاشيت أنطوان / نوفل', 'D-29', 'لبنان'),
  ('دار البشائر الاسلامية', 'D-142', 'لبنان'),
  ('مكتبة لبنان ناشرون', 'D-96', 'لبنان'),
  ('دار التنوير', 'D-74', 'لبنان'),
  ('دار الساقي للنشر والتوزيع', 'F-44', 'لبنان'),
  ('المؤسسة العربية للدراسات والنشر', 'C-27', 'لبنان'),
  ('دار الروافد الثقافية ناشرون', 'E-106', 'لبنان'),
  ('جداول للنشر والترجمة والتوزيع', 'E-110', 'لبنان'),
  ('Turn the page', 'C-79', 'لبنان'),
  ('دار عويدات للنشر والطباعة', 'C-92', 'لبنان'),
  ('Dar Kreidieh', 'C-57', 'لبنان'),
  ('أكاديميا انترناشيونال – بيروت -لبنان', 'D-132', 'لبنان'),
  ('دار ابن الكثير', 'D-86', 'لبنان'),
  ('دار الفارابي', 'D-141', 'لبنان'),
  ('دار الثقافة للطباعة والنشر', 'A-05', 'لبنان'),
  ('جروس برس', 'D-64', 'لبنان'),
  ('دار كتاب سامر للطباعة والنشر', 'E-37', 'لبنان'),
  ('دار لبنان للطباعة والنشر', 'D-61', 'لبنان'),
  ('دار الغرب الاسلامي', 'D-94', 'لبنان'),
  ('Universal Publisher & Distributor', 'D-41', 'لبنان'),
  ('Books and beyond', 'C-75', 'لبنان'),
  ('DAR EL CHIMAL', 'D-152', 'لبنان'),
  ('منشورات الحلبي الحقوقيى', 'D-43', 'لبنان'),
  ('بلاتنيوم للنشر', 'F-26', 'الكويت'),
  ('منشورات تكوين', 'C-83', 'الكويت'),
  ('مكتبة ضحى', 'G-39', 'الكويت'),
  ('دار همس للنشر والتوزيع', 'G-37', 'الكويت'),
  ('دار بوك لاند للنشر والتوزيع', 'F-38', 'الكويت'),
  ('كشمش', 'G-25', 'الكويت'),
  ('دار حكاية للنشر و التوزيع', 'C-85', 'الكويت'),
  ('مركز نهوض للدراسات والبحوث', 'D-03', 'الكويت'),
  ('المجلس الوطني للثقافة و الفنون والآداب', 'F-54', 'الكويت'),
  ('آي كاريزما', 'A-29', 'الكويت'),
  ('منشورات فوجي', 'F-06', 'الكويت'),
  ('دريم بوك للنشر والتوزيع', 'D-48', 'الكويت'),
  ('دار شغف', 'E-20', 'الكويت'),
  ('دار نوفا بلس للنشر والتوزيع', 'C-39', 'الكويت'),
  ('منشورات الوسم لنشر والتوزيع', 'C-55', 'الكويت'),
  ('دار صوفيا للنشر والتوزيع', 'D-71', 'الكويت'),
  ('مكتبة حزاية', 'G-33', 'الكويت'),
  ('مجرة للنشر', 'D-09', 'الكويت'),
  ('ذات السلاسل', 'D-42', 'الكويت'),
  ('دار مرايا الكويت للنشر والتوزيع', 'A-66', 'الكويت'),
  ('بوكازيون للتجارة', 'F-14', 'الإمارات'),
  ('سوا للنشر', 'D-36', 'الإمارات'),
  ('دار ملهمون للنشر والتوزيع', 'E-96', 'الإمارات'),
  ('بيت الكتب للتجارة', 'C-17', 'الإمارات'),
  ('موكابوك م م ح ذ م م', 'D-50', 'الإمارات'),
  ('كيان للنشر والتوزيع الإمارات', 'E-85', 'الإمارات'),
  ('شركة منصة للتوقيع', 'F-46', 'الإمارات'),
  ('مجموعة كلمات', 'D-113', 'الإمارات'),
  ('مركز أبوظبي للغة العربية', 'D-67', 'الإمارات'),
  ('ماستر دور للتجارة', 'G-01', 'الإمارات'),
  ('دار الادب', 'A-56', 'الإمارات'),
  ('انترناشونال جروب للنشر والتوزيع', 'C-03', 'الإمارات'),
  ('مكتبة آفاق المعرفة', 'C-67', 'الإمارات'),
  ('Blind Date With A Book FZ', 'D-05', 'الإمارات'),
  ('جيني لتجارة الكتب', 'F-16', 'الإمارات'),
  ('نيو ازبكية', 'C-81', 'الإمارات'),
  ('دار سما للنشر والتوزيع م.م.ح', 'F-12', 'الإمارات'),
  ('هيئة الشارقة', 'F-50', 'الإمارات'),
  ('مكتبة الحكمة', 'F-40', 'الإمارات'),
  ('مركز التفكر للتدريب', 'E-07', 'الأردن'),
  ('ألف باء تاء ناشرون', 'G-15', 'الأردن'),
  ('دار صفاء للطباعة والنشر والتوزيع / الاردن', 'E-28', 'الأردن'),
  ('دار غيداء للنشر والتوزيع', 'D-80', 'الأردن'),
  ('كليلة ودمنة دار نشر وتوزيع', 'E-04', 'الأردن'),
  ('دار النفائس للنشر والتوزيع', 'A-31', 'الأردن'),
  ('دار المنهل ناشرون', 'E-08', 'الأردن'),
  ('دار كنوز المعرفة للنشر والتوزيع', 'D-17', 'الأردن'),
  ('دار الاهلية للنشر والتوزيع', 'D-62', 'الأردن'),
  ('دار الياسمين للنشر والتوزيع', 'G-30', 'الأردن'),
  ('دار الفكر ناشرون وموزعون', 'C-45', 'الأردن'),
  ('دار المدى', 'E-60', 'العراق'),
  ('دار ومكتبة النهضة العربية', 'E-18', 'العراق'),
  ('منشورات نصوص', 'C-91', 'العراق'),
  ('دار براق لثقافة الاطفال', 'G-29', 'العراق'),
  ('مؤسسة ابجد للترجمة والنشر والتوزيع', 'A-64', 'العراق'),
  ('المركز الأكاديمي للأبحاث', 'A-52', 'العراق'),
  ('دار الحلاج للنشر والتوزيع', 'E-133', 'العراق'),
  ('دار سطور للنشر والتوزيع', 'C-51', 'العراق'),
  ('دار الفرات للثقافة والإعلام -بابل', 'E-76', 'العراق'),
  ('دار شهريار للنشر والتوزيع', 'E-59', 'العراق'),
  ('الدار المغربية', 'E-120', 'المغرب'),
  ('مشنورات باب الحكمة', 'E-132', 'المغرب'),
  ('سيزان للنشر', 'D-72', 'المغرب'),
  ('انكويل للنشر', 'D-102', 'المغرب'),
  ('المركز الثقافي العربي', 'E-121', 'المغرب'),
  ('وزارة الثقافة والرياضة والشباب', 'F-48', 'عُمان'),
  ('دار ورقه وقلم ش م م', 'A-20', 'عُمان'),
  ('مكتبة الدراسات العربية', 'F-01', 'عُمان'),
  ('دار النسائم للنشر والتوزيع', 'E-27', 'عُمان'),
  ('مركز مكتبة امجاد', 'G-03', 'عُمان'),
  ('دار المالكية للنشر والتوزيع', 'E-91', 'تونس'),
  ('دار المتوسطية للنشر', 'E-14', 'تونس'),
  ('منشورات ميسكلياني', 'A-33', 'تونس'),
  ('دار الامام المازري', 'C-21', 'تونس'),
  ('دار الاجنحة للنشر والتوزيع', 'D-57', 'السودان'),
  ('مكتبة الشريف الاكاديمية', 'D-125', 'السودان'),
  ('دار المصورات للنشر', 'D-31', 'السودان'),
  ('مجمع الأطرش للكتاب المختص', 'C-66', 'تونس'),
  ('دار الحكمة لندن', 'E-131', 'المملكة المتحدة'),
  ('Art book shop', 'D-27', 'المملكة المتحدة'),
  ('Harper''s Books And Creativity Products Limited', 'E-66', 'المملكة المتحدة'),
  ('Al warrak Publishing Ltd', 'C-33', 'المملكة المتحدة'),
  ('دار ارت بوك', 'D-143', 'البحرين'),
  ('دار دلمون للنشر والتوزيع', 'G-28', 'البحرين'),
  ('دار اللباب', 'D-151', 'تركيا'),
  ('دار السمان', 'C-36', 'تركيا'),
  ('موازييك للدراسات والنشر', 'C-07', 'تركيا'),
  ('Zaglool Store زغلول', 'G-54', 'السويد'),
  ('دار المنى للنشر و التوزيع', 'E-56', 'السويد'),
  ('دار الرفاق', 'G-44', 'السويد'),
  ('Embassy of Sweden in Riyadh', 'E-58', 'السويد'),
  ('الدار اليمنية للطباعة والنشر', 'D-154', 'اليمن'),
  ('دار عناوين بوكس', 'C-65', 'اليمن'),
  ('بيت الحكمة للثقافة', 'E-88', 'الصين'),
  ('Awtar Publishing', 'A-28', 'الصين'),
  ('وزارة الثقافة', 'F-52', 'قطر'),
  ('سمرقند', 'C-53', 'قطر'),
  ('VyCommerce Inc', 'E-68', 'الولايات المتحدة'),
  ('الجامعة الامريكية لعلوم المستقبل – مركز النشر العربي', 'A-65', 'الولايات المتحدة'),
  ('دار القنطرة للنشر', 'E-26', 'قطر'),
  ('دار جامعة حمد بن خليفة للنشر', 'C-25', 'قطر'),
  ('Universal Art Group', 'A-15', 'ألمانيا'),
  ('Haritham Books', 'E-89', 'الهند'),
  ('عالم المعرفة للنشر والتوزيع', 'E-81', 'الجزائر'),
  ('دار الجندي للنشر والتوزيع', 'A-32', 'فلسطين'),
  ('دار الإسراء', 'E-46', 'موريتانيا'),
  ('ويلوز هاوس للطباعة و النشر', 'C-38', 'جنوب السودان'),
  ('كتب نون: مؤسسة ناهد الشوا الثقافية', 'G-09', 'كندا')
),
upd as (
  update public.publishers p set booth = v.booth, country = v.country
  from v where btrim(p.name) = v.name
  returning p.name
)
insert into public.publishers (name, booth, country)
select v.name, v.booth, v.country from v
where not exists (select 1 from public.publishers p where btrim(p.name) = v.name);


-- =====================================================================
-- أول مدير:
--   1) أنشئ حسابه من Authentication → Users → Add user (بريد وكلمة مرور، مع Auto Confirm)
--   2) غيّر البريد في السطر التالي ثم شغّله مرة واحدة.
-- بعدها يضيف المدير بقية الفريق بكلمات مرورهم من لوحة الإدارة ← الفريق.
--
--   insert into public.staff (email, name, role) values ('you@example.com', 'أحمد', 'admin');
-- =====================================================================
