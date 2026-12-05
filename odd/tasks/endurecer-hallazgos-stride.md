# Endurecer hallazgos STRIDE T-18, T-21 y T-22

## Objective
Remediar en el esquema los tres hallazgos confirmados del modelo de amenazas de Fase 0.5, con pruebas de regresión RED→GREEN y una matriz RLS re-derivada para la nueva composición de migraciones.

## Problem
El baseline consolidado conservaba tres defectos explotables:

- **T-18 (crítico):** `handle_new_user()` tomaba `raw_user_meta_data->>'rol'` sin allowlist, así que un autoregistro con `rol=administrador` creaba un administrador.
- **T-21 (alto):** la política `Users can view active profiles for messaging` exponía nombre, correo, teléfono y rol de todo perfil activo a cualquier usuario autenticado.
- **T-22 (medio):** `anon` leía el catálogo `grados` y los anuncios dirigidos a `todos`.

Sin corrección, el gateway y el frontend se construirían sobre un contrato de autorización que ya permite escalada y exposición horizontal.

## Why
- Los tres hallazgos están probados contra el baseline, no son hipótesis.
- La política de perfiles es la superficie que usan los selectores de destinatarios y de estudiantes; hay que acotarla sin romper el flujo real.
- El modelo de amenazas exige decisiones D1, D3 y D4 antes de implementar. Este trabajo las aplica en la capa de base de datos.
- La matriz RLS es el oráculo de regresión de Fase 0 y debe seguir siendo confiable después del cambio.

## Scope and constraints
- Solo base de datos: una migración dbmate nueva sobre el baseline, verificadores y documentación. Sin cambios de frontend ni gateway.
- El repositorio origen `agenda-virtual-liceo` es de solo lectura.
- D1 (deshabilitar autoregistro público en producción) y la aplicación de identidad en el gateway siguen siendo tareas de Fase 3; aquí se neutraliza la inyección en el trigger incluso con signup habilitado.
- La verificación corre sobre un stack efímero `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0`.
- Presupuesto de revisión: 300 líneas. Este cambio es aditivo de seguridad y lo excede; se documenta la excepción igual que en el baseline SRS.

## TDD plan and evidence
Ciclo estricto sobre el mismo verificador (`docker/spike-auth-rls/sql/verify-hardening.sql`):

- **RED:** stack limpio con el baseline únicamente (migración de endurecimiento fuera del directorio de migraciones). Resultado: **8 fallos** de endurecimiento (`H1`, `H2`, `H5`, `H6`, `H7`, `H8`, `H12`, `H16`), **4 fallos** en la matriz consolidada (`estudiante.profiles`, `padre.profiles`, `otro_estudiante.profiles`, `anon.grados`) y **2/2 write denials** vigentes.
- **GREEN:** stack limpio con baseline + endurecimiento aplicados antes de cualquier signup. Resultado: **16/16** checks de endurecimiento PASS, **48/48** matriz consolidada PASS, **2/2** write denials.
- **TRIANGULATE:**
  - Signup end-to-end por GoTrue con `data.rol=administrador`: perfil resultante `estudiante`.
  - `administrativo` ve los 6 perfiles activos (5 fixtures + él mismo).
  - Estudiante y padre no ven estudiantes/padres sin relación.
  - `anon` solo ve el anuncio `todos`; no ve anuncios por rol ni expirados.
  - Admin y docente conservan el directorio completo que necesitan para mensajería.
- **REFACTOR:** `dbmate down` restaura la superficie previa y `dbmate up` la vuelve a aplicar; ambos pasos verificados.

Artefactos (gitignored, en `docker/spike-auth-rls/artifacts/`):
`hardening-red-matrix.txt`, `hardening-red-hardening.txt`, `hardening-red-writes.txt`, `hardening-green-matrix.txt`, `hardening-green-hardening.txt`, `hardening-green-writes.txt`.

## Changes
- `db/migrations/20261205000000_harden_signup_and_profile_visibility.sql`:
  - `handle_new_user()` ignora `raw_user_meta_data`; solo acepta `raw_app_meta_data->>'rol'` de la allowlist y, en cualquier otro caso, usa `estudiante`.
  - Sustituye la política de perfiles por `Users can view messaging counterpart profiles`: staff ve perfiles activos; estudiante ve docentes; padre ve docentes/administrativo/administrador.
  - Reemplaza `Public read grados` por `Authenticated read grados` (RLS default-deny para `anon`).
  - Hace explícito `TO anon, authenticated` en la política de anuncios públicos.
  - Incluye `migrate:down` reversible.
- `docker/spike-auth-rls/sql/verify-hardening.sql`: 16 checks H1–H16 (inyección de rol, allowlist, paridad de nombre, visibilidad por rol, anon en perfiles/grados/anuncios).
- `docker/spike-auth-rls/sql/verify-consolidated.sql`: expectativas re-derivadas (`estudiante 5→2`, `padre 5→4`, `otro 5→2`, `anon.grados 12→0`).
- `db/README.md`, modelo STRIDE, registro de riesgos, ADR y backlog actualizados.

## Checklist and progress
- [x] R1 — Migración de endurecimiento con up/down.
- [x] R2 — Verificador dedicado con expectativas deseadas.
- [x] R3 — Evidencia RED con baseline únicamente.
- [x] R4 — Evidencia GREEN con baseline + endurecimiento.
- [x] R5 — Matriz consolidada re-derivada 48/48 y write denials 2/2.
- [x] R6 — Triangulación end-to-end y por rol.
- [x] R7 — Reversibilidad down/up.
- [x] R8 — Documentación y trazabilidad.

## Findings
- **No revocar el grant de `anon` sobre `grados`:** revocarlo convierte la lectura denegada en un error `42501`; acotar la política a `authenticated` produce el resultado vacío esperado por PostgREST y mantiene la matriz como conteo de filas. La revocación de grants queda como defensa en profundidad para una fase posterior.
- **El residual de T-21 es asimétrico:** estudiantes y padres ya no se enumeran entre sí; el staff conserva visibilidad de todo perfil activo porque las reglas de envío vigentes le permiten escribir a cualquiera. Reducir eso requiere cambiar el producto (reglas de mensajería), no solo la política.
- **`manage-users` no envía `rol` en `user_metadata`:** crea el usuario y luego hace un upsert privilegiado de `profiles`. Por eso el trigger endurecido no rompe el alta administrativa; el flujo de fixtures se alineó con ese camino.
- **La home pública usa `eventos` y `anuncios` como `anon`, no `grados`.** Por eso los anuncios `todos` se aceptan como públicos (D4) y `grados` se restringe.
- **El baseline dependía del metadata para los fixtures.** La nueva verificación crea usuarios sin rol y asigna roles por el camino privilegiado, que es el flujo real de producción.

## Next step
Fase 1.1 (contrato Auth/Gateway). El gateway debe: deshabilitar autoregistro público en producción (D1), tomar identidad solo del token verificado, usar un rol de base sin `BYPASSRLS` con claims por transacción (D2) y no reintroducir visibilidad amplia de perfiles. La auditoría adversarial de 5.5 debe repetir estos casos a nivel gateway.
