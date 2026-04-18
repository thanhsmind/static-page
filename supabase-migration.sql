-- ═══════════════════════════════════════════════════════════════════════════
--  LinkedIn Sales Dashboard — Supabase Migration
--  Anphabe · Year 2026
--  Chạy 1 lần trong Supabase SQL Editor (https://app.supabase.com → SQL Editor).
--  Sau khi chạy xong, dashboard HTML chỉ cần đổi từ MOCK_DATA sang Supabase
--  client là dùng được ngay — schema của `v_sales_performance` và
--  `v_grand_total` khớp 100% với MOCK_PERF / MOCK_GT.
-- ═══════════════════════════════════════════════════════════════════════════


-- ═══ 1. EXTENSIONS ═════════════════════════════════════════════════════════
create extension if not exists "pgcrypto";   -- cho gen_random_uuid()


-- ═══ 2. TABLES ═════════════════════════════════════════════════════════════

-- 2.1 sales_people — danh sách sales (dimension)
create table if not exists sales_people (
  id          uuid        primary key default gen_random_uuid(),
  name        text        not null unique,     -- "Ân", "Hùng", ...
  full_name   text,                            -- tuỳ chọn
  email       text        unique,              -- dùng cho RLS (khớp auth.jwt().email)
  active      boolean     not null default true,
  created_at  timestamptz not null default now()
);

-- 2.2 products — 4 dòng sản phẩm LinkedIn (dimension)
create table if not exists products (
  id            uuid primary key default gen_random_uuid(),
  code          text not null unique,
  family        text not null check (family in ('LTS','LL')),
  deal_type     text not null check (deal_type in ('NEW','RENEWAL')),
  display_name  text not null,
  sort_order    int  not null default 0
);

-- 2.3 sales_targets — KPI mỗi sales × product × năm (fact)
create table if not exists sales_targets (
  id                 uuid        primary key default gen_random_uuid(),
  year               int         not null,
  sales_id           uuid        not null references sales_people(id) on delete cascade,
  product_id         uuid        not null references products(id)      on delete cascade,
  revenue_target     numeric(12,2) not null default 0,
  deal_count_target  int         not null default 0,
  updated_at         timestamptz not null default now(),
  unique (year, sales_id, product_id)
);

-- 2.4 clients — khách hàng (dimension, để đếm distinct clients)
create table if not exists clients (
  id            uuid        primary key default gen_random_uuid(),
  name          text        not null unique,
  industry      text,
  first_won_at  date,
  notes         text,
  created_at    timestamptz not null default now()
);

-- 2.5 deals — từng deal Closed Won (fact)
create table if not exists deals (
  id          uuid        primary key default gen_random_uuid(),
  deal_date   date        not null,
  sales_id    uuid        not null references sales_people(id) on delete restrict,
  product_id  uuid        not null references products(id)      on delete restrict,
  client_id   uuid                 references clients(id)       on delete set null,
  revenue     numeric(12,2) not null,
  currency    text        not null default 'USD',
  stage       text        not null default 'Closed Won',
  notes       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);


-- ═══ 3. INDEXES ════════════════════════════════════════════════════════════
create index if not exists idx_deals_sales_date on deals(sales_id, deal_date);
create index if not exists idx_deals_product    on deals(product_id);
create index if not exists idx_deals_client     on deals(client_id);
create index if not exists idx_deals_year       on deals((extract(year from deal_date)));
create index if not exists idx_targets_year     on sales_targets(year);


-- ═══ 4. VIEWS (dashboard query thẳng từ đây) ═══════════════════════════════

-- 4.1 v_sales_performance — feed cho Leaderboard + Heatmap + 4 KPI cards
create or replace view v_sales_performance as
select
  t.year,
  sp.name        as sales_name,
  p.code         as product_code,
  p.family,
  p.deal_type,
  t.revenue_target,
  t.deal_count_target,
  coalesce(sum(d.revenue)            filter (where extract(year from d.deal_date) = t.year), 0) as revenue_ytd,
  coalesce(count(d.id)               filter (where extract(year from d.deal_date) = t.year), 0) as deal_count_ytd,
  coalesce(count(distinct d.client_id) filter (where extract(year from d.deal_date) = t.year), 0) as distinct_clients_ytd
from sales_targets t
  join sales_people sp on sp.id = t.sales_id
  join products p      on p.id  = t.product_id
  left join deals d    on d.sales_id   = t.sales_id
                       and d.product_id = t.product_id
group by t.year, sp.name, p.code, p.family, p.deal_type, t.revenue_target, t.deal_count_target;

-- 4.2 v_grand_total — feed cho Hero Card
create or replace view v_grand_total as
with tgt as (
  select year, sum(revenue_target) as total_target
  from sales_targets group by year
),
act as (
  select extract(year from deal_date)::int as year,
         sum(revenue)                 as total_ytd,
         count(*)                     as total_deals,
         count(distinct client_id)    as distinct_clients
  from deals
  group by extract(year from deal_date)
)
select
  t.year,
  t.total_target,
  coalesce(a.total_ytd, 0)         as total_ytd,
  coalesce(a.total_deals, 0)       as total_deals,
  coalesce(a.distinct_clients, 0)  as distinct_clients,
  case when t.total_target > 0
       then round(100.0 * coalesce(a.total_ytd,0) / t.total_target, 1)
       else 0 end                  as achievement_pct
from tgt t
left join act a on a.year = t.year;


-- ═══ 5. ROW LEVEL SECURITY ═════════════════════════════════════════════════
-- Mọi user đã đăng nhập (qua Azure SSO) được SELECT tất cả.
-- Write chỉ cho service_role (admin nhập liệu qua Supabase Studio hoặc API).

alter table sales_people   enable row level security;
alter table products       enable row level security;
alter table sales_targets  enable row level security;
alter table clients        enable row level security;
alter table deals          enable row level security;

drop policy if exists "read all" on sales_people;
drop policy if exists "read all" on products;
drop policy if exists "read all" on sales_targets;
drop policy if exists "read all" on clients;
drop policy if exists "read all" on deals;

create policy "read all" on sales_people   for select using (auth.role() = 'authenticated');
create policy "read all" on products       for select using (auth.role() = 'authenticated');
create policy "read all" on sales_targets  for select using (auth.role() = 'authenticated');
create policy "read all" on clients        for select using (auth.role() = 'authenticated');
create policy "read all" on deals          for select using (auth.role() = 'authenticated');

-- Nếu sau này cần chỉ cho CEO/manager thấy tất cả, và sales chỉ thấy deal của mình:
-- create policy "sales own deals" on deals for select
--   using (sales_id = (select id from sales_people where email = auth.jwt()->>'email'));
-- create policy "managers see all"  on deals for select
--   using ((auth.jwt()->>'role') in ('ceo','manager'));


-- ═══ 6. SEED: products (4 rows) ════════════════════════════════════════════
insert into products (code, family, deal_type, display_name, sort_order) values
  ('LTS_NEW',     'LTS', 'NEW',     'LTS New',     1),
  ('LTS_RENEWAL', 'LTS', 'RENEWAL', 'LTS Renewal', 2),
  ('LL_NEW',      'LL',  'NEW',     'LL New',      3),
  ('LL_RENEWAL',  'LL',  'RENEWAL', 'LL Renewal',  4)
on conflict (code) do nothing;


-- ═══ 7. SEED: sales_people (10 rows) ═══════════════════════════════════════
-- Email đang để NULL — anh cập nhật lại cho đúng domain @anphabe.com để RLS
-- theo email hoạt động sau này.
insert into sales_people (name, full_name, email) values
  ('Ân',     null, null),
  ('Hùng',   null, null),
  ('Hương',  null, null),
  ('Khoa',   null, null),
  ('Ngọc',   null, null),
  ('Phương', null, null),
  ('Thắm',   null, null),
  ('Thanh',  null, null),
  ('Trang',  null, null),
  ('Yến',    null, null)
on conflict (name) do nothing;


-- ═══ 8. SEED: sales_targets — Năm 2026 (40 rows = 10 sales × 4 products) ══
with t(sales_name, product_code, revenue_target) as (values
  ('Ân',     'LTS_NEW',      88000),   ('Ân',     'LTS_RENEWAL',  81987),   ('Ân',     'LL_NEW', 37763),   ('Ân',     'LL_RENEWAL', 0),
  ('Hùng',   'LTS_NEW',      88000),   ('Hùng',   'LTS_RENEWAL', 197296),   ('Hùng',   'LL_NEW', 37763),   ('Hùng',   'LL_RENEWAL', 33390),
  ('Hương',  'LTS_NEW',      88000),   ('Hương',  'LTS_RENEWAL', 315397),   ('Hương',  'LL_NEW', 37763),   ('Hương',  'LL_RENEWAL', 0),
  ('Khoa',   'LTS_NEW',      88000),   ('Khoa',   'LTS_RENEWAL', 112042),   ('Khoa',   'LL_NEW', 37763),   ('Khoa',   'LL_RENEWAL', 0),
  ('Ngọc',   'LTS_NEW',      88000),   ('Ngọc',   'LTS_RENEWAL', 139392),   ('Ngọc',   'LL_NEW', 37763),   ('Ngọc',   'LL_RENEWAL', 11775),
  ('Phương', 'LTS_NEW',      84000),   ('Phương', 'LTS_RENEWAL', 113164),   ('Phương', 'LL_NEW', 37763),   ('Phương', 'LL_RENEWAL', 0),
  ('Thắm',   'LTS_NEW',      88000),   ('Thắm',   'LTS_RENEWAL', 151916),   ('Thắm',   'LL_NEW', 37763),   ('Thắm',   'LL_RENEWAL', 0),
  ('Thanh',  'LTS_NEW',          0),   ('Thanh',  'LTS_RENEWAL', 851313),   ('Thanh',  'LL_NEW', 37763),   ('Thanh',  'LL_RENEWAL', 63075),
  ('Trang',  'LTS_NEW',      88000),   ('Trang',  'LTS_RENEWAL', 279139),   ('Trang',  'LL_NEW', 37763),   ('Trang',  'LL_RENEWAL', 0),
  ('Yến',    'LTS_NEW',          0),   ('Yến',    'LTS_RENEWAL', 145348),   ('Yến',    'LL_NEW', 37763),   ('Yến',    'LL_RENEWAL', 14130)
)
insert into sales_targets (year, sales_id, product_id, revenue_target)
select 2026, sp.id, p.id, t.revenue_target
from t
  join sales_people sp on sp.name = t.sales_name
  join products p      on p.code = t.product_code
on conflict (year, sales_id, product_id) do update
  set revenue_target = excluded.revenue_target,
      updated_at     = now();


-- ═══ 9. SEED: clients (57 rows) ════════════════════════════════════════════
-- Tên placeholder Client-001..057 — anh rename thành tên thật sau.
insert into clients (name)
select 'Client-' || lpad(g::text, 3, '0')
from generate_series(1, 57) g
on conflict (name) do nothing;


-- ═══ 10. SEED: deals (58 rows — tổng hợp từ YTD snapshot) ══════════════════
-- Vì sheet Excel chỉ có tổng YTD, không có từng deal, em sinh deal synthetic:
--   · Số deal/khách theo cột "# deals" của sheet (tổng = 58 deals / 57 distinct clients)
--   · Revenue/deal chia đều (phần lẻ được gom vào deal cuối để tổng khớp chính xác)
--   · deal_date rải đều Q1–đầu Q2 2026
--   · Client-007 xuất hiện 2 lần (Hương LTS_NEW + LTS_RENEWAL) → distinct=57, deals=58
-- Anh có thể update từng deal sau để có ngày / revenue / client chuẩn.

with d(sales_name, product_code, client_name, revenue, deal_date) as (values
  -- Ân
  ('Ân',     'LTS_NEW',     'Client-001',   3719, '2026-01-15'::date),
  -- Hùng
  ('Hùng',   'LTS_NEW',     'Client-002',   8701, '2026-01-20'::date),
  ('Hùng',   'LTS_RENEWAL', 'Client-003',  10511, '2026-01-25'::date),
  ('Hùng',   'LTS_RENEWAL', 'Client-004',  10511, '2026-02-08'::date),
  ('Hùng',   'LTS_RENEWAL', 'Client-005',  10511, '2026-02-22'::date),
  ('Hùng',   'LL_NEW',      'Client-006',  12777, '2026-03-05'::date),
  -- Hương (Client-007 dùng 2 lần để distinct=57)
  ('Hương',  'LTS_NEW',     'Client-007',   9410, '2026-01-12'::date),
  ('Hương',  'LTS_NEW',     'Client-008',   9410, '2026-01-18'::date),
  ('Hương',  'LTS_NEW',     'Client-009',   9410, '2026-02-02'::date),
  ('Hương',  'LTS_NEW',     'Client-010',   9410, '2026-02-15'::date),
  ('Hương',  'LTS_NEW',     'Client-011',   9410, '2026-03-01'::date),
  ('Hương',  'LTS_NEW',     'Client-012',   9410, '2026-03-18'::date),
  ('Hương',  'LTS_NEW',     'Client-013',   9409, '2026-04-02'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-014',   8336, '2026-01-22'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-015',   8336, '2026-02-06'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-016',   8336, '2026-02-19'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-017',   8336, '2026-03-04'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-018',   8336, '2026-03-20'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-019',   8336, '2026-04-08'::date),
  ('Hương',  'LTS_RENEWAL', 'Client-007',   8334, '2026-04-15'::date),  -- reuse
  -- Khoa
  ('Khoa',   'LTS_RENEWAL', 'Client-020',   4675, '2026-02-10'::date),
  -- Ngọc
  ('Ngọc',   'LTS_RENEWAL', 'Client-021',   6029, '2026-01-28'::date),
  ('Ngọc',   'LTS_RENEWAL', 'Client-022',   6029, '2026-02-14'::date),
  ('Ngọc',   'LTS_RENEWAL', 'Client-023',   6029, '2026-03-07'::date),
  ('Ngọc',   'LTS_RENEWAL', 'Client-024',   6030, '2026-03-25'::date),
  -- Phương
  ('Phương', 'LTS_NEW',     'Client-025',   8702, '2026-01-14'::date),
  ('Phương', 'LTS_NEW',     'Client-026',   8702, '2026-02-04'::date),
  ('Phương', 'LTS_NEW',     'Client-027',   8701, '2026-03-03'::date),
  ('Phương', 'LTS_NEW',     'Client-028',   8701, '2026-04-01'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-029',   5164, '2026-01-21'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-030',   5164, '2026-02-05'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-031',   5164, '2026-02-17'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-032',   5164, '2026-03-02'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-033',   5164, '2026-03-16'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-034',   5164, '2026-04-03'::date),
  ('Phương', 'LTS_RENEWAL', 'Client-035',   5162, '2026-04-12'::date),
  -- Thắm
  ('Thắm',   'LTS_NEW',     'Client-036',   8701, '2026-01-30'::date),
  ('Thắm',   'LTS_NEW',     'Client-037',   8701, '2026-03-11'::date),
  ('Thắm',   'LTS_RENEWAL', 'Client-038',  24640, '2026-02-24'::date),
  -- Thanh (star performer)
  ('Thanh',  'LTS_NEW',     'Client-039',  31391, '2026-02-12'::date),
  ('Thanh',  'LTS_RENEWAL', 'Client-040',  58204, '2026-01-10'::date),
  ('Thanh',  'LTS_RENEWAL', 'Client-041',  58204, '2026-01-28'::date),
  ('Thanh',  'LTS_RENEWAL', 'Client-042',  58204, '2026-02-20'::date),
  ('Thanh',  'LTS_RENEWAL', 'Client-043',  58204, '2026-03-12'::date),
  ('Thanh',  'LTS_RENEWAL', 'Client-044',  58203, '2026-04-05'::date),
  ('Thanh',  'LL_RENEWAL',  'Client-045',  42300, '2026-03-22'::date),
  -- Trang
  ('Trang',  'LTS_NEW',     'Client-046',  20376, '2026-02-28'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-047',   8918, '2026-01-17'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-048',   8918, '2026-02-03'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-049',   8918, '2026-02-18'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-050',   8918, '2026-03-09'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-051',   8918, '2026-03-24'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-052',   8918, '2026-04-07'::date),
  ('Trang',  'LTS_RENEWAL', 'Client-053',   8917, '2026-04-14'::date),
  -- Yến
  ('Yến',    'LTS_NEW',     'Client-054',   6030, '2026-02-07'::date),
  ('Yến',    'LTS_RENEWAL', 'Client-055',   7079, '2026-01-26'::date),
  ('Yến',    'LTS_RENEWAL', 'Client-056',   7079, '2026-03-06'::date),
  ('Yến',    'LTS_RENEWAL', 'Client-057',   7079, '2026-04-09'::date)
)
insert into deals (deal_date, sales_id, product_id, client_id, revenue, stage, notes)
select
  d.deal_date, sp.id, p.id, c.id, d.revenue, 'Closed Won',
  'Seed từ sheet LinkedIn Summary snapshot 2026 — revenue/ngày chia đều, cần update khi có deal thật'
from d
  join sales_people sp on sp.name = d.sales_name
  join products p      on p.code = d.product_code
  join clients c       on c.name = d.client_name;


-- ═══ 11. VERIFY (chạy để check kết quả khớp screenshot) ════════════════════

-- 11.1 Grand total phải ra: target 3,586,994 · YTD 797,513 · 22.2% · 58 deals · 57 clients
select * from v_grand_total where year = 2026;

-- 11.2 Sales performance matrix — so với heatmap
select sales_name, product_code, revenue_target, revenue_ytd, deal_count_ytd,
       round(100.0 * revenue_ytd / nullif(revenue_target,0), 1) as pct
from v_sales_performance
where year = 2026
order by sales_name, product_code;

-- 11.3 Tổng theo product — so với KPI cards
select product_code,
       sum(revenue_target) as target,
       sum(revenue_ytd)    as ytd,
       sum(deal_count_ytd) as deals,
       round(100.0 * sum(revenue_ytd) / nullif(sum(revenue_target),0), 1) as pct
from v_sales_performance
where year = 2026
group by product_code
order by product_code;

-- 11.4 Leaderboard
select sales_name,
       sum(revenue_target) as target,
       sum(revenue_ytd)    as ytd,
       sum(deal_count_ytd) as deals,
       round(100.0 * sum(revenue_ytd) / nullif(sum(revenue_target),0), 1) as pct
from v_sales_performance
where year = 2026
group by sales_name
order by ytd desc;
