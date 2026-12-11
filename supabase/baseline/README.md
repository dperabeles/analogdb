# Baseline de aplicación — 14 de octubre de 2026

Este directorio complementa `../schema.sql`, snapshot de metadatos de producción
después de Perfil/username. No contiene usuarios, contraseñas, configuración SMTP,
secretos de notificaciones, beneficiarios de reservas ni archivos de Storage.
La base canónica vive en este repositorio web; el cliente Flutter no mantiene
otro esquema.

## Reconstrucción local, no despliegue

Requiere una fundación Supabase administrada compatible (Auth y roles existentes,
Postgres17 probado). El runner acepta exclusivamente contenedores locales
dedicados `supabase_db_analog_profile_audit_*` o `..._restore_*`, en ejecución y
con la etiqueta del mismo proyecto. No acepta URL, `--linked`, reset ni DROP.

```sh
node tools/database/rebuild-local.mjs bootstrap supabase_db_analog_profile_audit_SUFIJO
node tools/database/rebuild-local.mjs contracts supabase_db_analog_profile_audit_SUFIJO
node tools/database/rebuild-local.mjs verify supabase_db_analog_profile_audit_SUFIJO
```

`bootstrap` exige aplicación vacía y ejecuta en una transacción:

1. `prerequisites.sql`: valida Auth, prepara el rol NOLOGIN y extensiones, limpia
   defaults ACL del constructor antes de crear objetos.
2. `schema.sql`: objetos, propietarios, RLS, funciones y ACL capturados.
3. `auth-links.sql`: tres triggers en `auth.users`, fuera del dump public/private.
4. `operational-seed.sql`: política de altas desactivada, tres nombres neutrales
   sin UUID beneficiario, un job horario de limpieza.
5. Aserciones; commit y comprobación desde otra conexión.

Repetir bootstrap sobre una aplicación existente debe fallar. `contracts`
ejecuta la matriz de identidad con fixtures dentro de BEGIN/ROLLBACK y vuelve a
comprobar vacío desde otra conexión. No se debe aplicar el snapshot a producción.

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
restaura a otro contenedor dedicado `..._restore_*`, vacío, con inventario exacto
y hashes comprobados antes de Docker/SQL. No es un restaurador de respaldos
productivos ni acepta sus dumps. Mantiene los datos locales para inspección.

Una recuperación real aún requiere respaldo actual completo, roles adicionales,
inventario de Storage/objetos, configuración Auth/SMTP/hook/redirects y secretos
gestionados por separado, destino compatible y ensayo privado autorizado. Las
funciones de notificación del snapshot conservan endpoints históricos de
producción: no configurar su secreto en otro entorno sin revisar esos destinos.

`catalog_fingerprint.sql` compara ocho grupos de metadatos (columnas, constraints,
funciones/ACL, tablas/ACL, políticas y triggers). Coincidir no prueba datos ni toda
configuración externa; no sustituye las aserciones funcionales ni un restore.

### Límite conocido del motor local

La imagen probada `supabase/postgres:17.6.1.106` falla con SIGSEGV en la ruta de
EXECUTE denegado para anon/authenticated. Es el bug de `supautils.hint_roles`
[reportado por Supabase](https://github.com/supabase/supautils/issues/214), corregido
en otra versión del motor. No es un rechazo SQLSTATE42501 ni una prueba verde.
El probe de recuperación comprueba la ACL real con `has_function_privilege`,
como recomienda ese reporte; no concede permisos ni cambia configuración para
pasar. El comando independiente `denial` exige42501 y falla ante crash/desconexión.
Ejecutarlo sólo después de comprobar que la imagen local contiene la corrección.
No actualizar el motor productivo ni inferir su versión de esta imagen local.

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
