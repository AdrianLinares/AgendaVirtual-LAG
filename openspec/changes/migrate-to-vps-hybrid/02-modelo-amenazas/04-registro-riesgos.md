# 04. Registro de riesgos, decisiones y verificación

## 1. Registro de riesgos

Escala: probabilidad (L) e impacto (I) 1–5; puntaje `L×I`; bandas Crítico 20–25, Alto 12–19, Medio 6–11, Bajo 1–5. El riesgo residual asume que la mitigación se implementa y verifica; no es un estado actual.

| ID | Amenaza (resumen) | L | I | Puntaje | Severidad | Tratamiento | Residual | Fase |
|---|---|---|---|---|---|---|---|---|
| **T-18** | Inyección de rol en signup vía metadata | 5 | 5 | 25 | Crítico | Remediado en DB (trigger confía solo en `app_metadata` con allowlist); falta deshabilitar signup público en producción | Bajo (DB); condicionado a `D1` en prod | 0.5 (DB), 3.3 |
| **T-11** | Bypass de RLS por superusuario o pool sin reset | 4 | 5 | 20 | Crítico | Mitigar (rol sin BYPASSRLS + claims por transacción) | Bajo | 3.2, 5.5 |
| **T-04** | XSS y abuso de sesión | 4 | 4 | 16 | Alto | Mitigar (cookie HttpOnly, CSP, sanitización) | Medio | 3.1, 5.1 |
| **T-09** | Fuerza bruta / credential stuffing | 4 | 4 | 16 | Alto | Mitigar (rate limit, CAPTCHA, MFA admin) | Medio | 3.4, 5.3 |
| **T-21** | Política de perfiles expone toda la PII activa | 4 | 4 | 16 | Alto | Remediado en DB (política por contraparte de mensajería) | Bajo para estudiante/padre; Medio para staff (directorio por reglas de envío) | 0.5 (DB), 5.5 |
| **T-10** | Gateway confía en rol/identidad del cliente | 3 | 5 | 15 | Alto | Mitigar (identidad solo desde token/BD) | Bajo | 3.2, 5.5 |
| **T-29** | Fuga de secretos | 3 | 5 | 15 | Alto | Mitigar (gestión de secretos, gitleaks, rotación) | Bajo | 2.4, 6.1 |
| **T-05** | XSS almacenado / URL Drive maliciosa | 3 | 4 | 12 | Alto | Mitigar (DOMPurify, allowlist, CSP) | Medio | 4.3, 5.1 |
| **T-13** | IDOR / acceso horizontal | 3 | 4 | 12 | Alto | Mitigar (RLS + pertenencia + pruebas) | Bajo | 5.5 |
| **T-16** | Endpoints internos del worker expuestos | 3 | 4 | 12 | Alto | Mitigar (red interna, secreto/HMAC) | Bajo | 4.8 |
| **T-17** | CSRF sobre sesión por cookie | 3 | 4 | 12 | Alto | Mitigar (SameSite, Origin, token CSRF) | Bajo | 3.1 |
| **T-24** | Respaldos con PII sin cifrar | 3 | 4 | 12 | Alto | Mitigar (cifrado, acceso, offsite, restore) | Bajo | 2.3 |
| **T-02** | Flood L7 / fuerza bruta en el borde | 4 | 3 | 12 | Alto | Mitigar (Nginx, fail2ban, throttle) | Medio | 2.4, 3.4 |
| **T-27** | Fuga de contenido de la cola de correo | 3 | 3 | 9 | Medio | Mitigar (RLS, acceso, redacción) | Bajo | 4.8 |
| **T-28** | Escape de contenedor / compromiso del host | 2 | 5 | 10 | Medio | Mitigar (non-root, caps, sin socket) | Bajo | 2.4 |
| **T-30** | Cadena de suministro comprometida | 2 | 5 | 10 | Medio | Mitigar (digests, lockfile, escaneos) | Bajo | 6.1 |
| **T-08** | Falsificación/confusión de JWT | 2 | 5 | 10 | Medio | Mitigar (verificación estricta, secreto fuerte) | Bajo | 3.1 |
| **T-12** | Inyección SQL | 2 | 5 | 10 | Medio | Mitigar (parametrización, allowlist) | Bajo | 3.3 |
| **T-20** | Hijack de `search_path` en definer | 2 | 5 | 10 | Medio | Mitigar (search_path fijo, EXECUTE mínimo) | Bajo | 5.5 |
| **T-23** | Exposición directa de PostgreSQL | 2 | 5 | 10 | Medio | Mitigar (red interna, roles, SCRAM) | Bajo | 2.1, 2.4 |
| **T-31** | Desastre sin respaldo externo probado | 2 | 5 | 10 | Medio | Mitigar (offsite, restore, RPO/RTO) | Bajo | 2.3, 7.3 |
| **T-03** | Tokens/PII en logs | 3 | 3 | 9 | Medio | Mitigar (redacción, sin tokens en URL) | Bajo | 7.1 |
| **T-06** | Datos sensibles cacheados en equipo compartido | 3 | 3 | 9 | Medio | Mitigar (memoria, no-store, logout) | Medio | 3.1 |
| **T-07** | Guards de cliente como frontera de seguridad | 3 | 3 | 9 | Medio | Mitigar (autorización servidor+RLS) | Bajo | 5.5 |
| **T-14** | Agotamiento por consultas costosas | 3 | 3 | 9 | Medio | Mitigar (paginación, timeout, límites) | Bajo | 3.4 |
| **T-15** | Acciones privilegiadas sin auditoría | 3 | 3 | 9 | Medio | Mitigar (auditoría append-only) | Bajo | 7.1 |
| **T-19** | Enumeración / abuso de recuperación | 3 | 3 | 9 | Medio | Mitigar (respuestas uniformes, TTL, límites) | Bajo | 3.4 |
| **T-22** | Lecturas anónimas de anuncios/grados | 3 | 3 | 9 | Medio | Resuelto: `grados` solo autenticado; anuncios `todos` públicos por `D4` | Bajo | 0.5 (DB), 5.5 |
| **T-25** | Suplantación de correo / header injection | 3 | 3 | 9 | Medio | Mitigar/transferir (SPF/DKIM/DMARC, escape) | Bajo | 4.8 |
| **T-26** | Tormenta de reintentos / flood de cola | 3 | 3 | 9 | Medio | Mitigar (backoff, dead-letter, idempotencia) | Bajo | 4.8 |
| **T-01** | Suplantación de dominio / TLS débil | 2 | 3 | 6 | Medio | Mitigar (Certbot, HSTS, TLS moderno) | Bajo | 2.2 |

### Remediación temprana (2026-12-05)

Los hallazgos T-18, T-21 y T-22 se corrigieron en la base antes de Fase 1 mediante `db/migrations/20261205000000_harden_signup_and_profile_visibility.sql`:

- **T-18:** `handle_new_user()` solo acepta `raw_app_meta_data->>'rol'` con allowlist; cualquier otro caso cae a `estudiante`. El autoregistro público sigue pendiente de deshabilitarse en producción (D1, Fase 3.3).
- **T-21:** la política amplia se reemplazó por `Users can view messaging counterpart profiles`; estudiante y padre ya no enumeran a otros estudiantes/padres. El staff conserva el directorio completo porque las reglas de envío vigentes le permiten escribir a cualquiera.
- **T-22:** `grados` quedó con política `TO authenticated`; los anuncios a `todos` siguen públicos por D4.

Evidencia: matrices RED (8 fallos de endurecimiento, 4 de matriz) y GREEN (16/16, 48/48, 2/2 write denials), más triangulación end-to-end. Ver `odd/tasks/endurecer-hallazgos-stride.md`.

### Riesgos aceptados explícitamente

- **XSS residual (T-04/T-05):** una CSP estricta y la sanitización reducen el vector, pero un XSS exitoso aún puede ejecutar acciones dentro de la sesión. Se acepta el residual con CSP, revisión y pruebas; no se promete inmunidad.
- **Dependencia de Google Drive (TB-7):** la disponibilidad y el contenido del tercero no están bajo control; se mitiga con allowlist y `sandbox`, no se elimina.
- **DDoS volumétrico:** un VPS único no puede absorberlo; el alcance se limita a límites de aplicación y fail2ban.

## 2. Decisiones requeridas antes de implementar

| ID | Decisión | Amenazas | Responsable | Fase límite |
|---|---|---|---|---|
| **D1** | Deshabilitar autoregistro público en producción; alta solo por administrador; ignorar `rol` del metadata; default `estudiante`. | T-18 | Dueño del proyecto | 3.3 |
| **D2** | Rol de BD del gateway: login dedicado sin `BYPASSRLS`, `SET LOCAL` por transacción, sin superusuario en rutas públicas. | T-11, T-23 | Arquitectura | 3.2 |
| **D3** | Alcance de visibilidad de perfiles: ¿todos los autenticados o solo contrapartes de mensajería/relación? | T-21 | Dueño + diseño | 4.3 |
| **D4** | ¿Anuncios dirigidos a `todos` y catálogo `grados` son públicos para `anon`? | T-22 | Dueño + diseño | 5.5 |
| **D5** | CAPTCHA en login/recuperación y MFA para administradores: proveedor y obligatoriedad. | T-09 | Dueño + diseño | 5.3 |
| **D6** | Alcance, retención y almacenamiento de la auditoría de acciones privilegiadas. | T-15 | Operación | 7.1 |
| **D7** | Cifrado, destino externo, retención y RPO/RTO de respaldos. | T-24, T-31 | Operación | 2.3 |

**Estado al 2026-12-05:** D1, D3 y D4 quedaron aplicadas en la capa de base de datos. D1 todavía requiere deshabilitar el autoregistro público en la configuración de producción (Fase 3.3); D3 conserva el residual de visibilidad para staff; D4 se resolvió aceptando anuncios `todos` públicos y restringiendo `grados`. D2 y D5–D7 siguen abiertas.

## 3. Cobertura de RNF-006 a RNF-014

| RNF | Amenazas cubiertas | Verificación |
|---|---|---|
| **RNF-006** (RLS en tablas sensibles) | T-07, T-10, T-11, T-13, T-20, T-21, T-22, T-23, T-27 | Matriz RLS ampliada + pruebas adversariales (5.5) |
| **RNF-007** (cookie HttpOnly/Secure) | T-04, T-06, T-17 | Revisión de cookies + pruebas de sesión (3.1/5.1) |
| **RNF-008** (CORS allowlist) | T-16, T-17 | Prueba de origen cruzado + configuración (5.1) |
| **RNF-009** (rate limiting) | T-02, T-09, T-14, T-19 | Pruebas de límites y carga controlada (3.4/5.3) |
| **RNF-010** (hardening VPS) | T-23, T-28 | Checklist de host y contenedores (2.4) |
| **RNF-011** (gestión de secretos) | T-03, T-08, T-25, T-27, T-29 | gitleaks + revisión de configuración (6.1) |
| **RNF-012** (sanitización HTML) | T-04, T-05 | Pruebas XSS y revisión de DOMPurify (5.1) |
| **RNF-013** (OWASP ASVS/Top 10) | Todas | Checklist ASVS/Top 10 (5.1) |
| **RNF-014** (escaneo dependencias/secretos) | T-29, T-30 | `npm audit`/`osv-scanner`/gitleaks en CI (6.1) |

## 4. Plan de verificación

1. **Fase 3.2/3.3:** pruebas de integración que demuestren que el gateway no puede actuar como otro usuario ni evadir RLS, incluida la reutilización de conexiones del pool.
2. **Fase 0.5 (DB) / 3.3 (gateway):** prueba negativa de signup con `rol=administrador` (debe degradarse a `estudiante`). **Hecho en DB (2026-12-05):** H1/H2/H16 y un signup end-to-end por GoTrue con `data.rol=administrador` producen `estudiante` (`verify-hardening.sql`). Pendiente en 3.3: deshabilitar el autoregistro público y verificar que el gateway no acepte ni propague roles del cliente.
3. **Fase 5.1:** checklist OWASP ASVS/Top 10 contra gateway y frontend.
4. **Fase 5.3/5.4:** rate limit, CAPTCHA y escaneos de dependencias/secretos.
5. **Fase 0.5 (DB) / 5.5 (gateway):** ampliar la matriz RLS con casos de dos estudiantes sin relación, padre de otro estudiante, `anon`, y escrituras forjadas; registrar evidencia. **Hecho en DB (2026-12-05):** 16 checks H1–H16 más matriz consolidada 48/48 y 2/2 write denials (`verify-hardening.sql`, `verify-consolidated.sql`). Pendiente en 5.5: repetir los ataques contra el gateway con su pool de conexiones y claims por transacción, y auditar el residual de visibilidad del staff.
6. **Fase 2.3/7.3:** restore probado y runbook de incidentes.

La evidencia de cada control se acumula en la fase correspondiente; este documento no declara controles implementados, solo el modelo y su verificación esperada.
