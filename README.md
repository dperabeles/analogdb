# Analog Archive

Private beta web app for tracking analog film rolls from camera to archive.

The current product is still centered on a single-file frontend, [`analog-db-dashboard.html`](./analog-db-dashboard.html), backed by Supabase and intended to ship as a lightweight browser-based experience.

## Current State

- Private beta access with email/password auth
- Manual approval flow for new users
- Founder/admin access inside the app
- Per-user private rolls and cameras
- Shared global catalogs for film stocks and labs
- Public landing page with global archive metrics
- Darkroom-inspired editorial UI

## Main Features

### Archive

- Dashboard with archive counts, workflow sections, and recent activity
- Sortable roll database with filters and search
- Roll editor with smart selects, tags, categories, rating, push/pull, and notes
- Timeline and statistics views
- Camera catalog with usage summaries
- JSON export/import tools

### Multi-user Beta

- Users sign up from the landing page
- New accounts stay pending until approved by an admin
- Each user sees only their own rolls, stats, and private cameras
- Shared metrics remain global where intended, such as landing metrics and film stock popularity

### Supported Formats

- `35`
- `120`
- `Super8`
- `110`
- `16mm`
- `Large Format`

## Stack

| Layer | Technology |
|---|---|
| Frontend | HTML + CSS + Vanilla JavaScript |
| Backend | [Supabase](https://supabase.com) |
| Auth | Supabase Auth |
| Database | PostgreSQL + RLS |
| Runtime | Browser, no build step |

## Design Direction

- Warm darkroom palette with safelight red accents
- Editorial composition instead of generic dashboard chrome
- Serif display typography mixed with technical monospace UI
- Lightweight, direct browser delivery

## Longer-term Roadmap

- Full photo gallery per roll with frame tagging
- Richer anonymous global analytics
- User-submitted stock examples and shooting references
- Country-aware lab presets and better lab analytics
- Cross-platform product expansion after beta

## Operación

### Dependencias fijas

`package.json` fija versiones exactas, y `package-lock.json` coincide con ellas (lo comprueba `tests/dependencies-pinned.test.js`). Vercel instala lo que dice el lockfile. Para actualizar algo, hazlo a propósito: `npm install paquete@X.Y.Z --save-exact`, corre las pruebas y el build, y commitea los dos archivos.

### Después de cada migración

1. Ensaya la migración con rollback en staging y en producción, como siempre.
2. Ya aplicada, corre `supabase/tests/smoke_after_migration.sql`, primero en staging y luego en producción. Como usuario normal crea, edita y borra un rollo por escritura directa, lee `rolls_flat` por su `#` y comprueba que otra cuenta no lo ve. Termina en RAISE: el resultado esperado es `RESULTADO: OK` y no deja nada escrito.
3. Prueba la web y la app contra staging antes de tocar producción (ver abajo).
4. Vuelve a capturar el esquema (`node tools/database/capture-schema.mjs --linked-dir <carpeta enlazada a producción>`), levanta la base local desde cero y compara la huella con producción (`compare-fingerprint.mjs`). La captura nueva va en el mismo PR que la migración. Si la huella no da `EQUAL`, el PR no se mergea.

Así se detecta lo que rompió producción el 11-nov-2026: los ensayos solo usaban RPC `security definer`, y crear un rollo por insert directo fallaba (ANA-191).

### Base reconstruible

Levanta en la Mac una base vacía igual a producción, solo con lo que hay en este repo, para ensayar migraciones, restauraciones y `supabase/tests` sin tocar staging. Necesita Docker y la CLI de Supabase. La base local no puede llamar hacia afuera: cada envío de `pg_net` queda anotado en `analog_local.outbound_calls`. Detalles en [`supabase/baseline/README.md`](./supabase/baseline/README.md).

```sh
supabase start --workdir tools/database/stacks/rebuild
node tools/database/rebuild-local.mjs bootstrap supabase_db_analog_rebuild_main
node tools/database/compare-fingerprint.mjs supabase_db_analog_rebuild_main --linked-dir <carpeta enlazada a producción>
supabase start --workdir tools/database/stacks/restore
node tools/database/restore-probe.mjs seed supabase_db_analog_rebuild_main
node tools/database/restore-probe.mjs capture supabase_db_analog_rebuild_main
node tools/database/restore-probe.mjs restore supabase_db_analog_restore_main <carpeta que imprimió capture>
supabase stop --workdir tools/database/stacks/rebuild --no-backup
supabase start --workdir tools/database/stacks/rebuild
node tools/database/rebuild-local.mjs bootstrap supabase_db_analog_rebuild_main
node tools/database/load-reference-rows.mjs supabase_db_analog_rebuild_main --linked-dir <carpeta enlazada a producción>
node tools/database/run-sql-tests.mjs supabase_db_analog_rebuild_main
supabase stop --workdir tools/database/stacks/rebuild --no-backup
supabase stop --workdir tools/database/stacks/restore --no-backup
```

`compare-fingerprint.mjs` y `load-reference-rows.mjs` solo leen producción. Los catálogos aprobados (monedas, monturas, fabricantes, cámaras y films) se copian a la base local y nunca al repo. El ensayo de restauración va antes de cargar catálogos, porque parte de una base sin filas, y deja su cuenta sintética en el origen: por eso la base se levanta otra vez antes de cargar catálogos. `npm test` falla si hay una migración más nueva que la captura. Para volver a empezar, `supabase stop --no-backup` borra la base local.

### Web de staging (por configurar en Vercel)

Hoy analog-archive.com solo habla con producción. Para probar la web contra staging:

1. En Vercel → Project → Settings → Environments, crea un entorno personalizado `staging`, ligado a una rama `staging`; o usa los Preview deployments de la rama.
2. Define ahí `NEXT_PUBLIC_SUPABASE_URL` y `NEXT_PUBLIC_SUPABASE_ANON_KEY` del proyecto de staging (`wxwfcxlyqnczujuoqnlj`). No pongas `RESEND_API_KEY`, para que staging no mande correos.
3. En Supabase de staging → Authentication → URL Configuration, agrega la URL de ese despliegue a las Redirect URLs.

## Status

Active development.

## License

This project is proprietary software. All rights reserved.
See [LICENSE](./LICENSE).
