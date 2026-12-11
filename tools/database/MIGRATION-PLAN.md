# Plan de historia y procedencia

`migration-plan.mjs` compara evidencia y sólo imprime JSON. No conecta a una base,
ejecuta SQL, aplica migraciones ni repara versiones.

```sh
node tools/database/migration-plan.mjs manifest.json remote-history.json /ruta/al/repo
node --test tests/database/migration-plan.test.mjs
```

El tercer argumento contiene las fuentes reales indicadas por `path`. El CLI
rechaza archivos ausentes, rutas que escapan del directorio y symlinks. Verifica
SHA-256 de sus bytes actuales antes de interpretar la historia. Salida 0: comparación
completa; 1: entrada inválida o contradicción; 2: comparación con incertidumbre,
con sus razones en JSON y todos los pendientes retenidos.

## Entradas

```json
{
  "formatVersion": 1,
  "mode": "forward",
  "migrations": [{
    "name": "private_profile",
    "path": "supabase/migrations/ejemplo.sql",
    "sourceSha256": "SHA256_HEXADECIMAL_DE_64_CARACTERES",
    "kind": "historical",
    "remote": [{
      "version": "20260929210718",
      "recordedName": "private_profile",
      "statementMd5": "MD5_HEXADECIMAL_DE_32_CARACTERES"
    }]
  }]
}
```

Los placeholders son ilustrativos: deben reemplazarse por hashes observados,
en minúsculas. `remote` enumera pares exactos de versión y MD5 comprobados para
ese nombre lógico; un cambio de comentarios puede justificar otro par, sólo tras
compararlo y registrarlo explícitamente. MD5 se usa para concordancia con el
ledger existente, no como autenticación ni sustituto del SHA-256 de fuente.
`recordedName` es opcional y, si falta, equivale exactamente al `name` lógico.
Permite conservar nombres crudos como
`20260929210718_private_profile_and_annual_goals` para la versión staging
`20261001022646`. Se exige coincidencia exacta de versión y nombre registrado;
no se retiran prefijos numéricos ni se adivinan equivalencias. Las observaciones
mapeadas conservan el nombre lógico y añaden `recordedName` si difiere. Dos filas
remotas que mapeen a la misma migración lógica se rechazan como duplicado.
Un alias con `statementMd5: null` registra solamente una versión histórica
observada sin prueba de contenido; permanece incierto incluso si una lectura
posterior trae un hash. Se requiere revisar ese contenido antes de fijar el alias.

`remote-history.json` es un arreglo de `{name, version, statementMd5}` leído del
entorno que se compara. `name` conserva el nombre crudo registrado, incluidos
prefijos numéricos existentes; `version` es texto con
8 o 14 dígitos. `statementMd5` es el MD5 observado del SQL completo y con la misma
serialización usada al verificar los aliases. Cuando `statements` sea NULL o no
esté disponible, declarar `statementMd5: null`, nunca el hash del texto vacío.
No inferir un hash a partir del nombre ni de la versión. Los ledgers por entorno
deben conservarse separados; no mezclar filas de producción y staging.

La interfaz pura exportada es `planHistory(manifest, remoteRows, localSources)`;
`localSources` es un arreglo `{name, content}` con texto o Buffer de cada fuente.
El llamador debe obtener esos bytes del archivo real. Retorna
`{observations, pending, warnings}` sin modificar las entradas.

## Decisiones

- Fuente SHA-256 correcta + alias remoto exacto + MD5 remoto observado igual:
  observación `verified`; ninguna acción aunque el timestamp difiera del archivo.
- Migración `kind: "forward"` ausente de una historia sin incertidumbre: `pending`,
  con nombre, ruta y SHA-256. Ser pendiente no ejecuta ni autoriza su aplicación.
- Contenido remoto NULL o historia sin mapeo: `uncertain` y razón explícita.
  Cualquier incertidumbre retiene todos los pendientes.
- Versión desconocida para un nombre conocido, hash distinto, nombres/versiones
  duplicados o entradas inválidas: excepción. Nunca convertirlos en pendientes.
- `kind: "historical"` ausente en modo `forward`: incertidumbre. En modo
  `baseline-reconstruction`: `consumed-by-baseline`, sin repetir DDL histórico.

El modo de reconstrucción supone que un baseline revisado ya contiene esa
historia. El planner verifica procedencia de fuentes y concordancia del ledger;
no prueba por sí solo que un baseline reconstruya columnas, ACL, enlaces Auth,
estado operativo ni datos. Esa prueba requiere el restore aislado y sus
aserciones. Los historiales antiguos sin SQL siguen siendo evidencia incompleta.
