# 03. Modelo STRIDE por componente

Cada amenaza tiene ID estable, activo afectado (A-xx de `02-activos-flujos-y-fronteras.md`) y trazabilidad a RNF/backlog. Las mitigaciones describen el control esperado en el sistema objetivo; su verificación pertenece a Fase 5.

## 3.1 Nginx / borde (TB-1, TB-2)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-01** | S | Suplantación de dominio o TLS débil (certificado vencido, HTTP sin redirección, renovación fallida). | Certbot con renovación monitoreada, redirección 80→443, HSTS, TLS 1.2+, CAA/DNSSEC si el DNS lo permite. | RNF-004; tarea 2.2 |
| **T-02** | D | Flood L7 o fuerza bruta contra login/recuperación; el VPS único no absorbe DDoS volumétrico. | `limit_req`/`limit_conn` en Nginx, fail2ban sobre errores de auth, throttle por IP y cuenta en gateway, CAPTCHA progresivo. | RNF-009; tareas 2.4, 3.4, 5.3 |
| **T-03** | I | Tokens, cookies o PII en logs de acceso/error o en query strings. | Excluir `Authorization`/`Cookie` de logs, no aceptar tokens por URL, logging estructurado con redacción y rotación. | RNF-022; tarea 7.1 |

## 3.2 Frontend SPA (TB-1, TB-7)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-04** | S | XSS roba la sesión. El origen guardaba el JWT en `localStorage`; el objetivo usa cookie HttpOnly, que evita exfiltración pero no el abuso de acciones dentro de la sesión. | Cookie HttpOnly+Secure+SameSite, CSP estricta (nonce/hash), sin scripts inline, TTL corto y logout que invalide. | RNF-007, RNF-012; tarea 3.1 |
| **T-05** | T | XSS almacenado en anuncios/mensajes, o inyección vía URL de Google Drive embebida en iframe. | DOMPurify en todo HTML de usuario, allowlist de URLs `https://drive.google.com/...`, CSP `frame-src` acotado, iframe con `sandbox`. | RNF-012; tarea 4.3 |
| **T-06** | I | PII o datos académicos cacheados en navegador/equipo compartido del colegio. | Estado sensible solo en memoria, sin PII en `localStorage`/IndexedDB, `Cache-Control: no-store` en API, limpieza al cerrar sesión. | RNF-007; tarea 3.1 |
| **T-07** | E | Confundir `ProtectedRoute`/`RoleProtectedRoute` del cliente con una frontera de seguridad. | Autorización autoritativa en gateway + RLS; los guards de UI son solo UX; pruebas de integración por rol. | RNF-006; tarea 5.5 |

## 3.3 Gateway Node/TS (TB-2, TB-3)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-08** | S | Falsificación o confusión de JWT (`alg:none`, firma débil, `iss/aud/exp` no verificados, secreto filtrado). | Algoritmo y emisor fijados, verificación completa de claims, secreto ≥32 bytes rotable, rechazo explícito de tokens inválidos. | RNF-011; tarea 3.1 |
| **T-09** | S | Credential stuffing o fuerza bruta distribuida; el origen no tenía rate limit ni CAPTCHA. | Límite por IP y por cuenta, backoff progresivo, CAPTCHA tras umbral, alertas de picos, opción de MFA para administradores (`D5`). | RNF-009; tareas 3.4, 5.3 |
| **T-10** | E | El gateway confía en rol, `userId` o `estudiante_id` enviados por el cliente en body/query/header. | Identidad solo desde el token verificado y la BD (`get_user_role()`); validación de esquema; tests de escalada. | RNF-006; tareas 3.2, 5.5 |
| **T-11** | E | Bypass de RLS por conectar como superusuario/`postgres` (`BYPASSRLS`) o por reutilizar una conexión pooled sin resetear claims/rol. | Rol de login dedicado sin `BYPASSRLS`; `SET LOCAL role/claims` dentro de la transacción de cada request; reset al devolver al pool; test de reutilización. | RNF-006; tarea 3.2 |
| **T-12** | T | Inyección SQL en filtros, ordenamientos o reportes dinámicos. | Consultas parametrizadas, allowlist de columnas/orden, sin concatenación, errores sin detalle interno. | RNF-013; tarea 3.3 |
| **T-13** | I | IDOR/acceso horizontal: un estudiante o padre lee datos de otro cambiando un ID. | RLS efectivo más verificación explícita de pertenencia; UUID; pruebas con dos estudiantes; 404/403 consistentes. | RNF-006; tarea 5.5 |
| **T-14** | D | Consultas costosas o paginación abusiva (por ejemplo `notas_count`) agotan el VPS. | Paginación obligatoria y acotada, `statement_timeout`, rate limit, índices y revisión de planes. | RNF-009; tarea 3.4 |
| **T-15** | R | Cambios de rol, altas masivas, aprobaciones o borrados sin evidencia confiable. | Auditoría append-only (actor, acción, objetivo, antes/después, timestamp), logs estructurados y retención definida. | RNF-022; tarea 7.1 |
| **T-16** | S | Endpoints internos del worker expuestos sin autenticación de servicio. | Solo red interna, no publicados por Nginx, secreto compartido/HMAC o mTLS, mínimo privilegio e idempotencia. | RNF-008; tarea 4.8 |
| **T-17** | S/T | CSRF sobre autenticación por cookie: un sitio externo dispara acciones autenticadas. | `SameSite=Lax/Strict`, verificación de `Origin`/`Referer`, token CSRF en mutaciones, CORS con allowlist, sin mutaciones por GET. | RNF-007, RNF-008; tarea 3.1 |

## 3.4 Auth / GoTrue (TB-3)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-18** | S/E | **Inyección de rol en el signup**: `handle_new_user()` toma `raw_user_meta_data->>'rol'` sin allowlist; un autoregistro con `rol=administrador` crea un administrador. Confirmado en el baseline (líneas 178–192). | **Remediado en DB (2026-12-05):** el trigger solo confía en `raw_app_meta_data->>'rol'` (service_role/Admin API) y solo con allowlist; cualquier otro caso usa `estudiante` (`20261205000000_*`). Queda deshabilitar el autoregistro público en producción y no reintroducirlo en el gateway (`D1`, tarea 3.3). | RNF-006, RF-026; tarea 3.3 |
| **T-19** | I/S | Enumeración de usuarios y abuso de recuperación de contraseña. | Respuestas y tiempos uniformes, límites por IP/cuenta, tokens de un solo uso con TTL, notificación de cambio y sin revelar existencia de la cuenta. | RNF-009; tarea 3.4 |
| **T-20** | T | Hijack de `search_path` en funciones `SECURITY DEFINER` (F5/F6 del ADR). | `search_path` fijado en toda función definer, `EXECUTE` revocado de `PUBLIC`/`anon` cuando no se usa, prueba de regresión. | RNF-006; tareas 0.3, 5.5 |

## 3.5 PostgreSQL y RLS (TB-3)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-21** | I | La política `Users can view active profiles for messaging` expone **todos** los perfiles activos (nombre, correo, teléfono) a cualquier autenticado. Confirmado en el baseline (línea 2134). | **Remediado en DB (2026-12-05):** sustituida por `Users can view messaging counterpart profiles` (`D3`): staff ve perfiles activos; estudiante ve docentes; padre ve docentes/administrativo/administrador. Se conservan las políticas de perfil propio, hijos y estudiantes/padres asignados. Residual: el staff mantiene el directorio completo porque las reglas de envío le permiten escribir a cualquiera; reducirlo exige cambiar el producto. | RNF-006; tarea 5.5 |
| **T-22** | I | Lecturas anónimas de anuncios dirigidos a `todos` y del catálogo `grados` (F7). | **Remediado en DB (2026-12-05):** `grados` queda con política `TO authenticated` (RLS default-deny para `anon`); los anuncios a `todos` se mantienen públicos por `D4` porque la home pública los consume. Verificado por `verify-hardening.sql` (H12, H14, H15). | RNF-006; tarea 5.5 |
| **T-23** | T/E | Exposición directa de PostgreSQL (puerto publicado, contraseña débil, rol de servicio con privilegios excesivos). | Sin puerto público en producción, red Docker interna, contraseñas únicas, roles separados y `pg_hba` con SCRAM; nunca `trust`. | RNF-006, RNF-010; tareas 2.1, 2.4 |
| **T-24** | I | Respaldos con PII completa sin cifrar o accesibles a más personas de las necesarias. | Cifrado en origen, acceso restringido, copia fuera del VPS, retención definida y prueba de restore documentada. | RNF-023; tarea 2.3 |

## 3.6 Worker de correo (TB-4)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-25** | S | Suplantación de correo o inyección de cabeceras (`From`, `Reply-To`, saltos de línea). | SPF/DKIM/DMARC, dominio remitente fijo, validación/normalización de cabeceras, variables de plantilla escapadas. | RNF-011; tarea 4.8 |
| **T-26** | D | Tormenta de reintentos o flood de la cola por mensajes masivos. | Backoff con jitter, máximo de intentos, dead-letter, idempotencia, tope de tasa y alertas. | RNF-026; tarea 4.8 |
| **T-27** | I | Fuga de contenido de la cola (asunto/cuerpo con PII) a roles no autorizados o logs. | RLS en la cola, acceso solo worker/admin, redacción de logs y purga tras envío. | RNF-006, RNF-011; tarea 4.8 |

## 3.7 Host, contenedores y CI/CD (TB-5, TB-6)

| ID | STRIDE | Amenaza | Mitigación | Trazabilidad |
|---|---|---|---|---|
| **T-28** | E | Escape de contenedor o compromiso del host (root en contenedor, socket Docker montado, capabilities de más). | Contenedores non-root, filesystem read-only cuando aplique, `cap_drop`, sin `docker.sock`, imágenes fijadas por digest, redes y límites de recursos. | RNF-010; tarea 2.4 |
| **T-29** | S | Fuga de secretos en repositorio, imágenes, historial o logs. | Secretos fuera del repo, `.env` ignorados, Docker secrets, gitleaks en CI y rotación ante incidente. | RNF-011, RNF-014; tareas 2.4, 6.1 |
| **T-30** | T | Cadena de suministro: dependencia o imagen comprometida, pipeline con privilegios excesivos. | Lockfile, `osv-scanner`/`npm audit`, digests fijados, SBOM/provenance, mínimo privilegio en CI y branch protection. | RNF-014; tarea 6.1 |
| **T-31** | D | Pérdida total por desastre (host destruido, ransomware) sin respaldo externo ni restore probado. | Respaldo cifrado fuera del VPS, restore probado, RPO/RTO declarados, monitoreo y runbook. | RNF-023, RNF-024; tareas 2.3, 7.3 |
