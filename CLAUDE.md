@AGENTS.md

# Smartrath City – POC

## เป้าหมาย

POC ระบบ City: (1) ปักหมุดอุปกรณ์บนแผนที่ (2) ประชาชนแจ้งเหตุผ่าน LINE แล้วศูนย์บัญชาการเห็นแบบ realtime

## Stack

- Next.js (App Router) + TypeScript + Tailwind
- Supabase: PostgreSQL + PostGIS, Auth, Storage, Realtime
- แผนที่: Leaflet + OpenStreetMap (react-leaflet, markercluster)
- LINE OA + LIFF สำหรับประชาชน, LINE Messaging API สำหรับประกาศเตือน
- Deploy: Vercel

## ขอบเขต POC

- อุปกรณ์ 2 ประเภท: ถังขยะ, หัวดับเพลิง (พื้นที่ 1 ตำบล)
- เหตุ 2 ประเภท: น้ำท่วม, ไฟไหม้
- ไม่ทำ: SMS, IoT, ข้อมูลกรมอุตุฯ/GISTDA, แอป native

## กติกา

- UI เป็นภาษาไทย
- secrets อยู่ใน .env.local เท่านั้น ห้าม commit
- ทุก table เปิด Row Level Security
- ทำเสร็จแต่ละเฟสให้รัน build/test และ commit

## คำสั่ง

- `npm run dev` / `npm run build` / `npm run lint`
- `npm run test:db` — รัน migration + seed บน PGlite/PostGIS (ไม่ต้องใช้ Docker) แล้วตรวจ RLS ทุก role และฟังก์ชันค้นหารัศมี (`scripts/test-db.mjs`, มี stub ของ `auth.uid()`/`auth.jwt()`) — แก้ migration แล้วต้องรันทุกครั้ง
- `npx supabase db reset` — สร้าง DB local ใหม่จาก migrations + `supabase/seed.sql` (ต้องมี Docker)

## ฐานข้อมูล

- Migrations อยู่ที่ `supabase/migrations/`, ข้อมูลตัวอย่างที่ `supabase/seed.sql`
- PostGIS อยู่ใน schema `extensions` → ฟังก์ชันที่ตั้ง `search_path = ''` ต้องเขียน `extensions.st_*` / `extensions.geography`
- Role อ่านจาก JWT `app_metadata.role` ผ่าน `public.current_app_role()` (`citizen` | `field_staff` | `command_center`, ไม่มี role = citizen) — ตั้งค่าได้เฉพาะฝั่ง server ด้วย service_role
- `incident_reports` = รายงานดิบจากประชาชน (LIFF), `incidents` = เหตุที่ศูนย์บัญชาการยืนยัน; ศูนย์ฯ ผูกรายงานเข้ากับ incident
- field_staff แก้ assets ได้เฉพาะ status/properties/last_inspected_at (บังคับด้วย trigger เพราะ RLS คุมระดับคอลัมน์ไม่ได้)
- ค้นหาอุปกรณ์ในรัศมี: `supabase.rpc('assets_within_radius', { lat, lng, radius_m, asset_type_code?, max_results? })`
- Supabase client: `src/lib/supabase/client.ts` (browser), `src/lib/supabase/server.ts` (server); `src/proxy.ts` รีเฟรช session ทุก request (Next 16 ใช้ `proxy.ts` แทน `middleware.ts`)
- เครือข่ายนี้ต่อ Postgres ตรงไม่ได้ (ECONNRESET) → `db push --remote` ใช้ไม่ได้ ให้ใช้ `npx supabase db query --remote -f <file>` (ผ่าน HTTPS) แทน
