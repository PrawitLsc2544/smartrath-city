-- =============================================================================
-- Smartrath City POC — โครงสร้างฐานข้อมูลเริ่มต้น
--   asset_types, assets, incidents, incident_reports
--   + PostGIS, GIST index, RLS ตาม role, ฟังก์ชันค้นหาอุปกรณ์ในรัศมี
--
-- Role ของผู้ใช้อ่านจาก JWT: auth.jwt() -> 'app_metadata' ->> 'role'
--   'citizen' | 'field_staff' | 'command_center'
--   app_metadata แก้ได้จากฝั่ง server (service_role) เท่านั้น ผู้ใช้แก้เองไม่ได้
--   ผู้ใช้ที่ login แล้วแต่ไม่มี role จะถือเป็น 'citizen'
-- =============================================================================

create extension if not exists postgis with schema extensions;

-- -----------------------------------------------------------------------------
-- Enum types
-- -----------------------------------------------------------------------------
create type public.app_role as enum ('citizen', 'field_staff', 'command_center');

create type public.asset_status as enum ('active', 'maintenance', 'damaged', 'inactive');

create type public.incident_category as enum ('flood', 'fire');

create type public.incident_status as enum ('open', 'in_progress', 'resolved', 'closed');

create type public.report_status as enum ('pending', 'accepted', 'rejected');

-- -----------------------------------------------------------------------------
-- Helper: role ของผู้ใช้ปัจจุบัน (null = anon / ยังไม่ login)
-- -----------------------------------------------------------------------------
create or replace function public.current_app_role()
returns public.app_role
language sql
stable
set search_path = ''
as $$
  select case
    when auth.uid() is null then null
    when (auth.jwt() -> 'app_metadata' ->> 'role')
         in ('citizen', 'field_staff', 'command_center')
      then (auth.jwt() -> 'app_metadata' ->> 'role')::public.app_role
    else 'citizen'::public.app_role
  end;
$$;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- asset_types: ประเภทอุปกรณ์ (ข้อมูลอ้างอิง)
-- -----------------------------------------------------------------------------
create table public.asset_types (
  id          smallint generated always as identity primary key,
  code        text not null unique check (code ~ '^[a-z_]+$'),
  name_th     text not null,
  icon        text,
  created_at  timestamptz not null default now()
);

insert into public.asset_types (code, name_th, icon) values
  ('trash_bin',    'ถังขยะ',      'trash'),
  ('fire_hydrant', 'หัวดับเพลิง', 'hydrant');

-- -----------------------------------------------------------------------------
-- assets: อุปกรณ์ที่ปักหมุดบนแผนที่
-- -----------------------------------------------------------------------------
create table public.assets (
  id                 uuid primary key default gen_random_uuid(),
  asset_type_id      smallint not null references public.asset_types (id) on delete restrict,
  code               text not null unique,
  name               text not null,
  location           extensions.geography(Point, 4326) not null,
  address            text,
  status             public.asset_status not null default 'active',
  properties         jsonb not null default '{}'::jsonb,
  last_inspected_at  timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create index assets_location_gix on public.assets using gist (location);
create index assets_asset_type_id_idx on public.assets (asset_type_id);
create index assets_status_idx on public.assets (status);

create trigger assets_set_updated_at
  before update on public.assets
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- incidents: เหตุการณ์ที่ศูนย์บัญชาการยืนยันแล้ว (รวมหลายรายงานเป็นเหตุเดียวได้)
-- -----------------------------------------------------------------------------
create table public.incidents (
  id           uuid primary key default gen_random_uuid(),
  category     public.incident_category not null,
  title        text not null,
  description  text,
  location     extensions.geography(Point, 4326) not null,
  severity     smallint not null default 3 check (severity between 1 and 5),
  status       public.incident_status not null default 'open',
  assigned_to  uuid references auth.users (id) on delete set null,
  created_by   uuid references auth.users (id) on delete set null default auth.uid(),
  resolved_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index incidents_location_gix on public.incidents using gist (location);
create index incidents_status_idx on public.incidents (status);
create index incidents_assigned_to_idx on public.incidents (assigned_to);
create index incidents_created_by_idx on public.incidents (created_by);
create index incidents_created_at_idx on public.incidents (created_at desc);

create trigger incidents_set_updated_at
  before update on public.incidents
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- incident_reports: รายงานจากประชาชน (ผ่าน LINE LIFF) หรือเจ้าหน้าที่ภาคสนาม
--   incident_id เป็น null จนกว่าศูนย์บัญชาการจะผูกเข้ากับ incident
-- -----------------------------------------------------------------------------
create table public.incident_reports (
  id           uuid primary key default gen_random_uuid(),
  incident_id  uuid references public.incidents (id) on delete set null,
  reporter_id  uuid not null references auth.users (id) on delete cascade default auth.uid(),
  category     public.incident_category not null,
  description  text,
  location     extensions.geography(Point, 4326) not null,
  photo_paths  text[] not null default '{}',
  status       public.report_status not null default 'pending',
  created_at   timestamptz not null default now()
);

create index incident_reports_location_gix on public.incident_reports using gist (location);
create index incident_reports_incident_id_idx on public.incident_reports (incident_id);
create index incident_reports_reporter_id_idx on public.incident_reports (reporter_id);
create index incident_reports_status_idx on public.incident_reports (status);
create index incident_reports_created_at_idx on public.incident_reports (created_at desc);

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.asset_types      enable row level security;
alter table public.assets           enable row level security;
alter table public.incidents        enable row level security;
alter table public.incident_reports enable row level security;

-- asset_types: ทุกคนอ่านได้ (รวม anon สำหรับแผนที่สาธารณะ), command_center จัดการ
create policy "asset_types: everyone can read"
  on public.asset_types for select
  to anon, authenticated
  using (true);

create policy "asset_types: command_center manages"
  on public.asset_types for all
  to authenticated
  using ((select public.current_app_role()) = 'command_center')
  with check ((select public.current_app_role()) = 'command_center');

-- assets: ทุกคนอ่านได้, field_staff อัปเดตสถานะ/ผลตรวจ, command_center จัดการทั้งหมด
create policy "assets: everyone can read"
  on public.assets for select
  to anon, authenticated
  using (true);

create policy "assets: command_center inserts"
  on public.assets for insert
  to authenticated
  with check ((select public.current_app_role()) = 'command_center');

create policy "assets: staff update"
  on public.assets for update
  to authenticated
  using ((select public.current_app_role()) in ('field_staff', 'command_center'))
  with check ((select public.current_app_role()) in ('field_staff', 'command_center'));

create policy "assets: command_center deletes"
  on public.assets for delete
  to authenticated
  using ((select public.current_app_role()) = 'command_center');

-- RLS กำหนดสิทธิ์ระดับคอลัมน์ไม่ได้ จึงใช้ trigger กัน field_staff แก้ตำแหน่ง/ประเภท/รหัส
create or replace function public.assets_guard_field_staff_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.current_app_role() = 'field_staff' and (
       new.asset_type_id is distinct from old.asset_type_id
    or new.code          is distinct from old.code
    or new.name          is distinct from old.name
    or new.location      is distinct from old.location
    or new.address       is distinct from old.address
  ) then
    raise exception 'field_staff may only update status, properties and last_inspected_at'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger assets_guard_field_staff_update
  before update on public.assets
  for each row execute function public.assets_guard_field_staff_update();

-- incidents: ประชาชนเห็นเฉพาะเหตุที่ยังไม่ปิด (ไว้แสดงประกาศเตือน)
--            field_staff เห็นทั้งหมด และอัปเดตได้เฉพาะงานที่ได้รับมอบหมาย
--            command_center จัดการทั้งหมด
create policy "incidents: citizens read active"
  on public.incidents for select
  to authenticated
  using (
    (select public.current_app_role()) = 'citizen'
    and status in ('open', 'in_progress')
  );

create policy "incidents: staff read all"
  on public.incidents for select
  to authenticated
  using ((select public.current_app_role()) in ('field_staff', 'command_center'));

create policy "incidents: command_center inserts"
  on public.incidents for insert
  to authenticated
  with check ((select public.current_app_role()) = 'command_center');

create policy "incidents: command_center updates"
  on public.incidents for update
  to authenticated
  using ((select public.current_app_role()) = 'command_center')
  with check ((select public.current_app_role()) = 'command_center');

create policy "incidents: field_staff updates assigned"
  on public.incidents for update
  to authenticated
  using (
    (select public.current_app_role()) = 'field_staff'
    and assigned_to = (select auth.uid())
  )
  with check (
    (select public.current_app_role()) = 'field_staff'
    and assigned_to = (select auth.uid())
  );

create policy "incidents: command_center deletes"
  on public.incidents for delete
  to authenticated
  using ((select public.current_app_role()) = 'command_center');

-- incident_reports: ผู้ใช้ที่ login แล้วส่งรายงานในนามตัวเองได้ (สถานะ pending, ยังไม่ผูก incident)
--                   ประชาชนเห็นเฉพาะรายงานของตัวเอง, เจ้าหน้าที่เห็นทั้งหมด
--                   command_center ตรวจสอบ/ผูก/ลบ
create policy "incident_reports: users create own"
  on public.incident_reports for insert
  to authenticated
  with check (
    reporter_id = (select auth.uid())
    and status = 'pending'
    and incident_id is null
  );

create policy "incident_reports: read own"
  on public.incident_reports for select
  to authenticated
  using (reporter_id = (select auth.uid()));

create policy "incident_reports: staff read all"
  on public.incident_reports for select
  to authenticated
  using ((select public.current_app_role()) in ('field_staff', 'command_center'));

create policy "incident_reports: command_center updates"
  on public.incident_reports for update
  to authenticated
  using ((select public.current_app_role()) = 'command_center')
  with check ((select public.current_app_role()) = 'command_center');

create policy "incident_reports: command_center deletes"
  on public.incident_reports for delete
  to authenticated
  using ((select public.current_app_role()) = 'command_center');

-- -----------------------------------------------------------------------------
-- ค้นหาอุปกรณ์ในรัศมี N เมตร (เรียงจากใกล้ไปไกล)
--   เรียกจาก client: supabase.rpc('assets_within_radius', { lat, lng, radius_m: 500 })
--   security invoker → RLS ของ assets ยังมีผล
-- -----------------------------------------------------------------------------
create or replace function public.assets_within_radius(
  lat              double precision,
  lng              double precision,
  radius_m         double precision,
  asset_type_code  text default null,
  max_results      integer default 100
)
returns table (
  id               uuid,
  code             text,
  name             text,
  type_code        text,
  type_name        text,
  status           public.asset_status,
  address          text,
  latitude         double precision,
  longitude        double precision,
  distance_m       double precision
)
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  origin extensions.geography;
begin
  if lat is null or lng is null or lat not between -90 and 90 or lng not between -180 and 180 then
    raise exception 'invalid coordinates: lat=%, lng=%', lat, lng using errcode = '22023';
  end if;
  if radius_m is null or radius_m <= 0 or radius_m > 50000 then
    raise exception 'radius_m must be between 0 and 50000 (got %)', radius_m using errcode = '22023';
  end if;
  if max_results is null or max_results < 1 or max_results > 1000 then
    raise exception 'max_results must be between 1 and 1000 (got %)', max_results using errcode = '22023';
  end if;

  origin := extensions.st_setsrid(extensions.st_makepoint(lng, lat), 4326)::extensions.geography;

  return query
  select
    a.id,
    a.code,
    a.name,
    t.code,
    t.name_th,
    a.status,
    a.address,
    extensions.st_y(a.location::extensions.geometry),
    extensions.st_x(a.location::extensions.geometry),
    extensions.st_distance(a.location, origin)
  from public.assets a
  join public.asset_types t on t.id = a.asset_type_id
  where extensions.st_dwithin(a.location, origin, radius_m)
    and (assets_within_radius.asset_type_code is null
         or t.code = assets_within_radius.asset_type_code)
  order by extensions.st_distance(a.location, origin), a.code
  limit max_results;
end;
$$;

grant execute on function public.assets_within_radius(double precision, double precision, double precision, text, integer)
  to anon, authenticated;

-- -----------------------------------------------------------------------------
-- Realtime: ศูนย์บัญชาการรับเหตุ/รายงานใหม่แบบ realtime (ยังคงผ่าน RLS)
-- -----------------------------------------------------------------------------
alter publication supabase_realtime add table public.incidents, public.incident_reports;
