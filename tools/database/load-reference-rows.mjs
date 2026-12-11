// Copies production's approved catalogs (currencies, lens mounts,
// manufacturers, camera models, catalog film stocks) into a LOCAL rebuilt base.
// Nothing is written to the repository or to disk: rows travel from the
// read-only production query straight into the local container. Columns
// that name a person are blanked before loading; labs are never copied.
import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { executeLocalSql, inspectTarget } from './rebuild-local.mjs';
import { assertProductionLinked, productionCliArgs } from './production-link.mjs';
import { isMain } from './cli.mjs';

const PEOPLE = ['created_by', 'reviewed_by'];
const BLANK = ['created_by', 'reviewed_by', 'merged_into'];
const approved = (alias) => `${alias}.status = 'approved'`;

export const REFERENCE_TABLES = [
  { table: 'public.currencies', where: 'true', blank: [] },
  { table: 'public.lens_mounts', where: approved('t'), blank: ['merged_into'] },
  { table: 'public.manufacturers', where: approved('t'), blank: BLANK },
  { table: 'public.camera_models', blank: BLANK, where: `${approved('t')}
    and exists (select 1 from public.manufacturers m where m.id = t.manufacturer_id and m.status = 'approved')
    and (t.mount_id is null or exists (select 1 from public.lens_mounts l where l.id = t.mount_id and l.status = 'approved'))` },
  { table: 'public.film_stocks', blank: BLANK, where: `${approved('t')} and t.in_catalog
    and (t.manufacturer_id is null or exists (select 1 from public.manufacturers m where m.id = t.manufacturer_id and m.status = 'approved'))` },
];

export function referenceSelect(table) {
  const spec = REFERENCE_TABLES.find((t) => t.table === table);
  if (!spec) throw new Error(`${table} is not a reference table`);
  const blank = spec.blank.length ? ' || jsonb_build_object(' + spec.blank.map((c) => `'${c}', null`).join(', ') + ')' : '';
  return `select to_jsonb(t)${blank} as row from ${table} t where ${spec.where} order by 1`;
}

export function assertNoPeople(rows, table) {
  for (const row of rows) {
    for (const column of PEOPLE) {
      if (row[column] !== undefined && row[column] !== null) throw new Error(`${table}: a row still names a person in ${column}`);
    }
  }
}

function readProduction(linkedDir, sql) {
  const out = execFileSync('supabase', productionCliArgs(linkedDir, ['db', 'query', '--linked', '--agent=no', '-o', 'json', sql]),
    { cwd: linkedDir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 180000, maxBuffer: 64_000_000 });
  const rows = JSON.parse(out.slice(out.indexOf('[')));
  if (!Array.isArray(rows)) throw new Error('Production query returned no rows array');
  return rows.map((r) => (typeof r.row === 'string' ? JSON.parse(r.row) : r.row));
}

export async function loadReferenceRows(container, linkedDir) {
  assertProductionLinked(linkedDir);
  inspectTarget(container);
  const batches = REFERENCE_TABLES.map(({ table }) => {
    const rows = readProduction(linkedDir, referenceSelect(table));
    assertNoPeople(rows, table);
    if (rows.length === 0) throw new Error(`${table}: production returned no approved rows`);
    return { table, rows };
  });
  const tag = '$rows_' + randomBytes(6).toString('hex') + '$';
  const statements = batches.map(({ table, rows }) => {
    const json = JSON.stringify(rows);
    if (json.includes(tag)) throw new Error('Unsafe row payload');
    const identity = table === 'public.currencies' ? '' :
      `\nselect setval(pg_get_serial_sequence('${table}', 'id'), (select max(id) from ${table}));`;
    return `insert into ${table} overriding system value\n  select * from jsonb_populate_recordset(null::${table}, ${tag}${json}${tag}::jsonb);${identity}`;
  });
  const empty = REFERENCE_TABLES.map(({ table }) =>
    `  if exists (select 1 from ${table}) then raise exception 'Refusing to load: ${table} already has rows'; end if;`).join('\n');
  executeLocalSql(container, `begin;\ndo $$\nbegin\n${empty}\nend $$;\n${statements.join('\n')}\ncommit;`);
  const counts = Object.fromEntries(batches.map(({ table, rows }) => [table, rows.length]));
  return { local: true, productionChanged: false, counts };
}

if (isMain(import.meta.url)) {
  const [container, flag, linkedDir, ...extra] = process.argv.slice(2);
  try {
    if (!container || flag !== '--linked-dir' || !linkedDir || extra.length) {
      throw new Error('Usage: load-reference-rows.mjs <local-container> --linked-dir <dir linked to production>');
    }
    console.log(JSON.stringify(await loadReferenceRows(container, linkedDir)));
  } catch (error) {
    console.error(error.stderr?.toString().trim() || error.message);
    process.exit(1);
  }
}
