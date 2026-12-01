-- =============================================================================
-- ข้อมูลตัวอย่าง: อุปกรณ์ 20 จุด (ถังขยะ 12, หัวดับเพลิง 8)
-- รันอัตโนมัติหลัง migration เมื่อสั่ง `npx supabase db reset`
-- พิกัดเป็นตัวอย่างรอบจุดศูนย์กลาง (13.5360, 99.8130) รัศมีราว 1.5 กม.
-- เปลี่ยนเป็นพิกัดตำบลจริงก่อนใช้งาน
-- =============================================================================

insert into public.assets (asset_type_id, code, name, location, address, status, properties)
select
  t.id,
  v.code,
  v.name,
  extensions.st_setsrid(extensions.st_makepoint(v.lng, v.lat), 4326)::extensions.geography,
  v.address,
  v.status::public.asset_status,
  v.properties::jsonb
from (values
  -- ถังขยะ
  ('trash_bin', 'BIN-001', 'ถังขยะหน้าที่ว่าการอำเภอ',     13.53600, 99.81300, 'ถนนหน้าที่ว่าการอำเภอ',  'active',      '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-002', 'ถังขยะตลาดสด',                 13.53720, 99.81450, 'ตลาดสดเทศบาล',           'active',      '{"capacity_l": 660, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-003', 'ถังขยะรีไซเคิลตลาดสด',         13.53735, 99.81470, 'ตลาดสดเทศบาล',           'active',      '{"capacity_l": 240, "bin_kind": "recycle"}'),
  ('trash_bin', 'BIN-004', 'ถังขยะสวนสาธารณะ',             13.53480, 99.81120, 'สวนสาธารณะเทศบาล',       'active',      '{"capacity_l": 120, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-005', 'ถังขยะป้ายรถเมล์',             13.53850, 99.81200, 'ถนนสายหลัก',             'damaged',     '{"capacity_l": 120, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-006', 'ถังขยะโรงเรียนประจำตำบล',      13.53300, 99.81500, 'โรงเรียนประจำตำบล',      'active',      '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-007', 'ถังขยะอันตรายโรงพยาบาล',       13.53950, 99.81650, 'โรงพยาบาลส่งเสริมสุขภาพตำบล', 'active',  '{"capacity_l": 120, "bin_kind": "hazardous"}'),
  ('trash_bin', 'BIN-008', 'ถังขยะวัด',                    13.53150, 99.81000, 'วัดประจำตำบล',           'active',      '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-009', 'ถังขยะท่าน้ำ',                 13.54100, 99.80950, 'ท่าน้ำริมแม่น้ำ',         'maintenance', '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-010', 'ถังขยะหมู่บ้าน 1',             13.52950, 99.81750, 'หมู่ 1',                 'active',      '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-011', 'ถังขยะหมู่บ้าน 2',             13.54250, 99.81850, 'หมู่ 2',                 'active',      '{"capacity_l": 240, "bin_kind": "general"}'),
  ('trash_bin', 'BIN-012', 'ถังขยะรีไซเคิลสวนสาธารณะ',     13.53465, 99.81135, 'สวนสาธารณะเทศบาล',       'active',      '{"capacity_l": 240, "bin_kind": "recycle"}'),
  -- หัวดับเพลิง
  ('fire_hydrant', 'HYD-001', 'หัวดับเพลิงหน้าที่ว่าการอำเภอ', 13.53620, 99.81280, 'ถนนหน้าที่ว่าการอำเภอ', 'active',     '{"pressure_bar": 4.5, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-002', 'หัวดับเพลิงตลาดสด',           13.53700, 99.81500, 'ตลาดสดเทศบาล',          'active',      '{"pressure_bar": 4.0, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-003', 'หัวดับเพลิงโรงเรียน',          13.53320, 99.81460, 'โรงเรียนประจำตำบล',     'active',      '{"pressure_bar": 3.8, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-004', 'หัวดับเพลิงโรงพยาบาล',         13.53930, 99.81620, 'โรงพยาบาลส่งเสริมสุขภาพตำบล', 'active', '{"pressure_bar": 4.2, "outlet_mm": 100}'),
  ('fire_hydrant', 'HYD-005', 'หัวดับเพลิงวัด',              13.53180, 99.81030, 'วัดประจำตำบล',          'maintenance', '{"pressure_bar": 2.1, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-006', 'หัวดับเพลิงถนนสายหลัก',        13.53880, 99.81150, 'ถนนสายหลัก',            'active',      '{"pressure_bar": 4.1, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-007', 'หัวดับเพลิงหมู่ 1',            13.52980, 99.81720, 'หมู่ 1',                'damaged',     '{"pressure_bar": 0.0, "outlet_mm": 65}'),
  ('fire_hydrant', 'HYD-008', 'หัวดับเพลิงหมู่ 2',            13.54220, 99.81880, 'หมู่ 2',                'active',      '{"pressure_bar": 3.9, "outlet_mm": 65}')
) as v (type_code, code, name, lat, lng, address, status, properties)
join public.asset_types t on t.code = v.type_code;
