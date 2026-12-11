# Base reconstruible

`../schema.sql` es la captura de la estructura de producción (`public` y
`app_private`), sin filas. Se vuelve a capturar en cada migración, en el mismo
PR. No contiene usuarios, contraseñas, configuración SMTP, secretos de
notificaciones, beneficiarios de reservas ni archivos de Storage. La base
canónica vive en este repositorio; el cliente Flutter no mantiene otro esquema.

## Captura

```sh
node tools/database/capture-schema.mjs --linked-dir <carpeta enlazada a producción>
```

Exige que la carpeta esté enlazada a producción, solo lee (`supabase db dump`),
rechaza la captura si encuentra filas, correos, UUID, tokens o llaves
(`scanPublicCapture`) y actualiza `checkpoint.json` con el tamaño y el sha256 de
cada archivo de esta carpeta, más la migración más nueva que la captura ya
incluye. `npm test` falla si `supabase/migrations/` tiene una más nueva: una
migración sin captura nueva no pasa CI. `--checkpoint-only` solo recalcula los
hashes y conserva la fecha, el commit y la migración de la última captura.

## Reconstrucción local, no despliegue

Requiere Docker y la CLI de Supabase. Los stacks viven en
`tools/database/stacks/rebuild` y `tools/database/stacks/restore`, con la misma
imagen de Postgres que producción (`supabase/.temp/postgres-version`). Los
scripts aceptan solo los contenedores `supabase_db_analog_rebuild_*` y
`supabase_db_analog_restore_*`, en ejecución. No aceptan URL, `--linked`, reset
ni DROP.

```sh
node tools/database/rebuild-local.mjs bootstrap supabase_db_analog_rebuild_main
node tools/database/rebuild-local.mjs contracts supabase_db_analog_rebuild_main
node tools/database/rebuild-local.mjs verify supabase_db_analog_rebuild_main
```

`bootstrap` exige una base vacía y corre, en orden:

1. `local-engine.sql` (fuera de transacción): rodea el bug de supautils del
   motor local (ver abajo).
2. `local-guard.sql` (su propia transacción): quita `pg_graphql`, deja `pg_net`
   donde lo tiene producción y cambia `net.http_post` por una versión local que
   anota cada envío en `analog_local.outbound_calls` sin salir a la red. Un
   trigger en `net.http_request_queue` hace lo mismo con cualquier otro envío de
   `pg_net` (`http_get`, `http_delete` o uno futuro): la fila nunca entra a la cola.
3. En una sola transacción: `prerequisites.sql` (Auth, rol NOLOGIN, extensiones,
   defaults ACL del constructor), `schema.sql`, `auth-links.sql` (los cuatro
   triggers de producción en `auth.users`), `operational-seed.sql` (política de
   altas desactivada, tres nombres neutrales sin UUID, las banderas `costs` y
   `film_inventory` como en producción y los tres jobs de cron con sus horarios)
   y `baseline_contract.sql`.
4. Commit y el mismo contrato desde otra conexión.

El contrato prueba, dentro de un rollback, que ni las llamadas directas a
`net.http_post`, `http_get` y `http_delete` ni los triggers que avisan por HTTP
llegan a la cola de `pg_net`.
Repetir bootstrap sobre una base existente falla. No se debe aplicar nada de esto
a producción.

## Comparación con producción

```sh
node tools/database/compare-fingerprint.mjs supabase_db_analog_rebuild_main --linked-dir <carpeta enlazada a producción>
```

Corre `catalog_fingerprint.sql` en los dos lados (columnas, constraints,
funciones y ACL, tablas y secuencias con su ACL, permisos por columna, permisos
de esquema, privilegios por omisión, políticas, triggers, índices, vistas, tipos,
extensiones y jobs de cron) e imprime `EQUAL`, `DIFFERENT` o `ERROR`.
Una sección vacía o ausente es un error, nunca un empate. Las diferencias de
plataforma aceptadas van en `platform-differences.json`, con su motivo; hoy no
hay ninguna.

## Catálogos, solo en la Mac

```sh
node tools/database/load-reference-rows.mjs supabase_db_analog_rebuild_main --linked-dir <carpeta enlazada a producción>
```

Copia de producción a la base local las monedas y las monturas, fabricantes,
cámaras y films aprobados, con `created_by` y demás referencias a personas en
nulo. Se niega si alguna de esas tablas ya tiene filas. Estas filas nunca se
escriben en el repo ni en archivos: pasan por la entrada estándar y viven solo en
el contenedor local.

## Historia y procedencia

Los SQL de `migrations/` anteriores a este checkpoint son fuentes históricas,
**no** una lista para replay después del snapshot. Incluyen las dos fuentes de
expiración recuperadas, cuyos timestamps remotos pueden diferir de sus archivos.
Los archivos `history-*.json` conservan metadatos observados por entorno;
`provenance-*.json` fija SHA-256 de cada fuente y sólo equivalencias remotas
observadas. No copian contenido de filas de usuarios.

```sh
node tools/database/migration-plan.mjs supabase/baseline/provenance-production.json supabase/baseline/history-production.json .
```

El historial heredado contiene SQL NULL y variantes todavía no verificadas.
Salida2 es la incertidumbre esperada: **retiene todos los pendientes**. No alterar
versiones ni convertir un hash desconocido en válido. Ver
[`MIGRATION-PLAN.md`](../../tools/database/MIGRATION-PLAN.md). Una futura entrega
forward necesita comparación fresca y revisión explícita de sus fuentes;
este inventario fechado no autoriza SQL remoto.

## Integridad y recuperación

```sh
node tools/database/backup-manifest.mjs verify /ruta/privada/al/respaldo REF_ESPERADA
node --test tests/database/*.test.mjs
```

Verificar no crea ni cambia el manifest. La creación es exclusiva y no sobrescribe
uno existente. Un checksum correcto no prueba recuperación.

`restore-probe.mjs` ensaya captura y restore **sintéticos**, con una cuenta sin
contraseña ni correo entregable y un rollo/frame/equipo/preferencias/meta. Sólo
restaura a otro contenedor dedicado `supabase_db_analog_restore_*`, vacío, con
inventario exacto y hashes comprobados antes de Docker/SQL; el destino recibe
antes `local-engine.sql` y `local-guard.sql`, como la base reconstruida. El origen
debe estar recién reconstruido y sin catálogos. No es un restaurador de respaldos
productivos ni acepta sus dumps. Mantiene los datos locales para inspección.

Una recuperación real aún requiere respaldo actual completo, roles adicionales,
inventario de Storage/objetos, configuración Auth/SMTP/hook/redirects y secretos
gestionados por separado, destino compatible y ensayo privado autorizado. Las
funciones de notificación de la captura apuntan a endpoints de producción
(en local, `local-guard.sql` los detiene): no configurar su secreto en otro entorno sin revisar esos destinos.

Que la huella coincida no prueba datos ni toda la configuración externa; no
sustituye las aserciones funcionales ni un restore.

### Límite conocido del motor local

La imagen local de Supabase falla con SIGSEGV en la ruta de EXECUTE denegado para
anon/authenticated mientras `supautils.hint_roles` tiene valor: el bug de
[supautils reportado por Supabase](https://github.com/supabase/supautils/issues/214).
`local-engine.sql` vacía esa lista en los stacks locales (reconstrucción y destino
del restore); solo se pierde la pista del mensaje de error, los permisos y el
SQLSTATE no cambian. Con eso, `restore-probe.mjs denial` comprueba en vivo que anon
recibe 42501, y el probe de recuperación sigue comprobando además la ACL real con
`has_function_privilege`. No se toca el motor de producción.

## Pruebas SQL en la base local

`node tools/database/run-sql-tests.mjs supabase_db_analog_rebuild_main [archivo.sql ...]`
corre cada prueba de `supabase/tests/` dentro de `BEGIN` / `ROLLBACK`, después
del ayudante que usa. Necesita los catálogos cargados (`load-reference-rows.mjs`).
`smoke_after_migration.sql` pasa solo si termina en `RESULTADO: OK`.

Corrida completa del 11-dic-2026 (imagen local 17.6.1.104, la de producción):
65 pasan y 2 fallan, las dos por diseño.

- `film_catalog_process_merge.sql`: solo corre en el ensayo de su migración; usa
  `pg_temp.catalog_merge`, que existe únicamente en esa sesión.
- `push_flush.sql`: cuenta los envíos en `net.http_request_queue`, que aquí queda
  vacía a propósito; la base local anota cada envío en `analog_local.outbound_calls`.

`local-engine.sql` vacía `supautils.hint_roles` en el stack local: con esa lista
puesta, la imagen local se cae (SIGSEGV) cuando se niega EXECUTE a anon o
authenticated (el mismo bug de supautils descrito arriba). Vaciarla solo quita la
pista del mensaje de error; los permisos y el SQLSTATE no cambian.
