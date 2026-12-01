// Runs the Supabase migration + seed on PGlite/PostGIS with stubbed Supabase auth, then checks RLS and the radius function.
import { PGlite } from '@electric-sql/pglite';
import { postgis } from '@electric-sql/pglite-postgis';
import { readFileSync } from 'node:fs';

const root = process.argv[2] ?? process.cwd();
const migration = readFileSync(`${root}/supabase/migrations/20261201000000_init_schema.sql`, 'utf8');
const seed = readFileSync(`${root}/supabase/seed.sql`, 'utf8');

const pg = new PGlite({ extensions: { postgis } });

// --- Supabase stubs -----------------------------------------------------------
await pg.exec(`
  create schema extensions;
  create schema auth;
  create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
  grant usage on schema public, extensions, auth to anon, authenticated, service_role;
  alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
  alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
  alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
  alter default privileges in schema extensions grant all on functions to anon, authenticated, service_role;
  create table auth.users (id uuid primary key);
  create function auth.jwt() returns jsonb language sql stable as
    $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
  grant execute on all functions in schema auth to anon, authenticated, service_role;
  create publication supabase_realtime;
`);

await pg.exec(migration);
await pg.exec(seed);
await pg.exec(`grant usage on schema extensions to anon, authenticated; grant select on all tables in schema extensions to anon, authenticated;`);

const U = {
  citizenA: '00000000-0000-0000-0000-00000000000a',
  citizenB: '00000000-0000-0000-0000-00000000000b',
  staff:    '00000000-0000-0000-0000-00000000000c',
  staff2:   '00000000-0000-0000-0000-00000000000e',
  command:  '00000000-0000-0000-0000-00000000000d',
};
await pg.exec(`insert into auth.users values ${Object.values(U).map((u) => `('${u}')`).join(',')};`);

let failures = 0;
const check = (name, ok, extra = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${extra ? '  — ' + extra : ''}`);
  if (!ok) failures++;
};

async function as(user, role, fn) {
  await pg.exec('reset role');
  if (user === null) {
    await pg.query(`select set_config('request.jwt.claims', '', false)`);
    await pg.exec('set role anon');
  } else {
    const claims = { sub: user, role: 'authenticated', app_metadata: role ? { role } : {} };
    await pg.query(`select set_config('request.jwt.claims', $1, false)`, [JSON.stringify(claims)]);
    await pg.exec('set role authenticated');
  }
  try { return await fn(); } finally { await pg.exec('reset role'); }
}
const fails = async (p) => { try { await p; return false; } catch (e) { return e.message; } };
const pt = (lat, lng) => `extensions.st_setsrid(extensions.st_makepoint(${lng}, ${lat}), 4326)::extensions.geography`;

// --- seed + radius function ---------------------------------------------------
const cnt = await pg.query(`select t.code, count(*)::int n from assets a join asset_types t on t.id = a.asset_type_id group by 1 order by 1`);
check('seed: 20 assets (12 bins, 8 hydrants)', JSON.stringify(cnt.rows) === JSON.stringify([{ code: 'fire_hydrant', n: 8 }, { code: 'trash_bin', n: 12 }]), JSON.stringify(cnt.rows));

const idx = await pg.query(`select indexname from pg_indexes where indexdef ilike '%using gist%' order by 1`);
check('3 GIST indexes', idx.rows.length === 3, idx.rows.map((r) => r.indexname).join(', '));

await as(null, null, async () => {
  const r = await pg.query(`select code, type_code, round(distance_m::numeric,1) d, latitude, longitude from assets_within_radius(13.5360, 99.8130, 300)`);
  console.log('      anon, 300 m from centre:', r.rows.map((x) => `${x.code}@${x.d}m`).join(', '));
  check('radius: nearest is BIN-001 at 0 m', r.rows[0]?.code === 'BIN-001' && Number(r.rows[0].d) === 0);
  check('radius: sorted by distance', r.rows.every((x, i) => i === 0 || Number(r.rows[i - 1].d) <= Number(x.d)));
  check('radius: all within 300 m', r.rows.every((x) => Number(x.d) <= 300));
  check('radius: lat/lng round-trip', r.rows[0].latitude === 13.536 && r.rows[0].longitude === 99.813);

  const h = await pg.query(`select code from assets_within_radius(13.5360, 99.8130, 300, 'fire_hydrant')`);
  check('radius: type filter', h.rows.length > 0 && h.rows.every((x) => x.code.startsWith('HYD')), h.rows.map((x) => x.code).join(','));

  const all = await pg.query(`select count(*)::int n from assets_within_radius(13.5360, 99.8130, 5000)`);
  check('radius: 5 km covers all 20', all.rows[0].n === 20);
  const lim = await pg.query(`select count(*)::int n from assets_within_radius(13.5360, 99.8130, 5000, null, 5)`);
  check('radius: max_results', lim.rows[0].n === 5);

  check('radius: rejects radius 0', !!(await fails(pg.query(`select * from assets_within_radius(13.5, 99.8, 0)`))));
  check('radius: rejects radius > 50 km', !!(await fails(pg.query(`select * from assets_within_radius(13.5, 99.8, 60000)`))));
  check('radius: rejects bad lat', !!(await fails(pg.query(`select * from assets_within_radius(95, 99.8, 100)`))));

  const plan = await pg.query(`explain select * from assets a where extensions.st_dwithin(a.location, ${pt(13.536, 99.813)}, 300)`);
  console.log('      plan:', plan.rows.map((r) => r['QUERY PLAN']).join(' | '));
});

// --- anon ---------------------------------------------------------------------
await as(null, null, async () => {
  check('anon: reads assets', (await pg.query('select count(*)::int n from assets')).rows[0].n === 20);
  check('anon: cannot insert report', !!(await fails(pg.query(`insert into incident_reports (reporter_id, category, location) values ('${U.citizenA}', 'flood', ${pt(13.536, 99.813)})`))));
  check('anon: sees no incidents', (await pg.query('select count(*)::int n from incidents')).rows[0].n === 0);
});

// --- command_center creates incidents -----------------------------------------
let openId, resolvedId;
await as(U.command, 'command_center', async () => {
  const r1 = await pg.query(`insert into incidents (category, title, location, assigned_to) values ('flood', 'น้ำท่วมตลาดสด', ${pt(13.537, 99.8145)}, '${U.staff}') returning id, created_by`);
  openId = r1.rows[0].id;
  check('command: insert incident, created_by defaults to uid', r1.rows[0].created_by === U.command);
  const r2 = await pg.query(`insert into incidents (category, title, location, status) values ('fire', 'ไฟไหม้หญ้า', ${pt(13.531, 99.81)}, 'resolved') returning id`);
  resolvedId = r2.rows[0].id;
});

// --- citizens -----------------------------------------------------------------
let reportA;
await as(U.citizenA, 'citizen', async () => {
  const r = await pg.query(`insert into incident_reports (category, description, location) values ('flood', 'น้ำท่วมสูง 30 ซม.', ${pt(13.537, 99.8145)}) returning id, reporter_id, status`);
  reportA = r.rows[0].id;
  check('citizen: insert own report (reporter defaults to uid)', r.rows[0].reporter_id === U.citizenA && r.rows[0].status === 'pending');
  check('citizen: cannot report as someone else', !!(await fails(pg.query(`insert into incident_reports (reporter_id, category, location) values ('${U.citizenB}', 'fire', ${pt(13.5, 99.8)})`))));
  check('citizen: cannot pre-set status accepted', !!(await fails(pg.query(`insert into incident_reports (category, location, status) values ('fire', ${pt(13.5, 99.8)}, 'accepted')`))));
  check('citizen: cannot pre-link incident', !!(await fails(pg.query(`insert into incident_reports (category, location, incident_id) values ('fire', ${pt(13.5, 99.8)}, '${openId}')`))));
  const inc = await pg.query('select id from incidents');
  check('citizen: sees only active incidents', inc.rows.length === 1 && inc.rows[0].id === openId);
  check('citizen: cannot create incident', !!(await fails(pg.query(`insert into incidents (category, title, location) values ('fire', 'x', ${pt(13.5, 99.8)})`))));
  const upd = await pg.query(`update assets set status = 'damaged' where code = 'BIN-001'`);
  check('citizen: cannot update assets', upd.affectedRows === 0);
  const upd2 = await pg.query(`update incident_reports set status = 'accepted' where id = '${reportA}'`);
  check('citizen: cannot change own report status', upd2.affectedRows === 0);
});
await as(U.citizenB, null /* no role → citizen */, async () => {
  await pg.query(`insert into incident_reports (category, location) values ('fire', ${pt(13.54, 99.81)})`);
  const r = await pg.query('select reporter_id from incident_reports');
  check('citizen (no role claim): sees only own reports', r.rows.length === 1 && r.rows[0].reporter_id === U.citizenB);
});

// --- field_staff --------------------------------------------------------------
await as(U.staff, 'field_staff', async () => {
  check('staff: sees all reports', (await pg.query('select count(*)::int n from incident_reports')).rows[0].n === 2);
  check('staff: sees all incidents', (await pg.query('select count(*)::int n from incidents')).rows[0].n === 2);
  const u = await pg.query(`update assets set status = 'maintenance', last_inspected_at = now() where code = 'HYD-001'`);
  check('staff: update asset status', u.affectedRows === 1);
  const e = await fails(pg.query(`update assets set location = ${pt(13.6, 99.9)} where code = 'HYD-001'`));
  check('staff: cannot move asset', !!e, e || '');
  check('staff: cannot insert asset', !!(await fails(pg.query(`insert into assets (asset_type_id, code, name, location) values (1, 'X', 'x', ${pt(13.5, 99.8)})`))));
  const a = await pg.query(`update incidents set status = 'in_progress' where id = '${openId}'`);
  check('staff: update assigned incident', a.affectedRows === 1);
  const b = await pg.query(`update incidents set status = 'closed' where id = '${resolvedId}'`);
  check('staff: cannot update unassigned incident', b.affectedRows === 0);
  check('staff: cannot reassign incident away', !!(await fails(pg.query(`update incidents set assigned_to = '${U.staff2}' where id = '${openId}'`))));
  const d = await pg.query(`delete from incident_reports where id = '${reportA}'`);
  check('staff: cannot delete reports', d.affectedRows === 0);
});

// --- command_center -----------------------------------------------------------
await as(U.command, 'command_center', async () => {
  const l = await pg.query(`update incident_reports set incident_id = '${openId}', status = 'accepted' where id = '${reportA}'`);
  check('command: link report to incident', l.affectedRows === 1);
  const m = await pg.query(`update assets set location = ${pt(13.5361, 99.8131)} where code = 'BIN-001'`);
  check('command: move asset', m.affectedRows === 1);
  const t = await pg.query(`select updated_at > created_at as bumped from assets where code = 'BIN-001'`);
  check('updated_at trigger fires', t.rows[0].bumped === true);
  check('command: insert asset_type', !(await fails(pg.query(`insert into asset_types (code, name_th) values ('street_light', 'เสาไฟ')`))));
});
await as(U.citizenA, 'citizen', async () => {
  check('citizen: cannot add asset_type', !!(await fails(pg.query(`insert into asset_types (code, name_th) values ('x', 'x')`))));
});

// --- metadata -----------------------------------------------------------------
const rls = await pg.query(`select relname from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity`);
check('RLS enabled on every public table', rls.rows.length === 0, rls.rows.map((r) => r.relname).join(','));
const pub = await pg.query(`select tablename from pg_publication_tables where pubname = 'supabase_realtime' order by 1`);
check('realtime publication', pub.rows.map((r) => r.tablename).join(',') === 'incident_reports,incidents');

console.log(failures ? `\n${failures} FAILED` : '\nALL PASSED');
process.exit(failures ? 1 : 0);
