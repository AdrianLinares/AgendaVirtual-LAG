# 02. Activos, actores, flujos y fronteras de confianza

## 1. Activos

| ID | Activo | Contenido | Clasificación |
|---|---|---|---|
| **A-01** | Identidad y sesión | Credenciales, hashes, JWT, cookies de sesión, tokens de recuperación | Crítico |
| **A-02** | PII de estudiantes y familias | Nombres, correos, teléfonos, vínculos `padres_estudiantes`, estado activo | Sensible |
| **A-03** | Datos académicos | Notas, boletines, asistencias, horarios | Confidencial |
| **A-04** | Datos disciplinarios y solicitudes | Seguimientos, permisos/excusas (posible dato de salud), citaciones | Sensible |
| **A-05** | Mensajería y notificaciones | Mensajes internos, `email_notifications_queue`, contenido de correos | Confidencial |
| **A-06** | Configuración de autorización | `profiles.rol`, `asignaciones_docentes`, vínculos, políticas RLS, `feature_flags` | Crítico |
| **A-07** | Secretos de infraestructura | `JWT_SECRET`, credenciales de BD, SMTP, claves TLS, tokens de CI | Crítico |
| **A-08** | Disponibilidad y respaldos | Servicio, datos y copias de seguridad | Crítico |
| **A-09** | Integridad de contenido | Anuncios HTML, URLs de Google Drive, plantillas de correo | Confidencial |
| **A-10** | Cadena de suministro | Imágenes Docker, dependencias npm/pnpm, pipeline CI/CD | Crítico |

## 2. Actores legítimos y adversarios

**Legítimos:** anónimo (login/recuperación), estudiante, padre/acudiente, docente, administrativo, administrador, operador del VPS.

**Adversarios modelados:**

- Atacante externo no autenticado (escaneo, fuerza bruta, explotación de superficie pública).
- Usuario autenticado de bajo privilegio (estudiante/padre) intentando acceso horizontal o escalada.
- Cuenta comprometida de cualquier rol.
- Insider malicioso o negligente (docente, administrativo, administrador, operador).
- Bot automatizado (credential stuffing, spam de correo, scraping).
- Atacante de cadena de suministro (imagen/dependencia comprometida).

## 3. Arquitectura objetivo y flujos

```
Internet
   |  TB-1
[Nginx + TLS/Certbot + headers + límites]        (host VPS, TB-5)
   |  TB-2
   +--> [Frontend estático React/Vite]
   |
   +--> [Gateway Node/TS] --TB-3--> [PostgreSQL supabase/postgres + RLS]
              |                        ^
              |                        | TB-3
              +--> [GoTrue] -----------+
              |
              +--> [Worker correo] --TB-4--> [SMTP externo]
                        |
                        +--> [Cola email_notifications_queue]

Host/Docker (TB-5) <--- CI/CD (TB-6) <--- Repositorio/registry
Navegador <--- TB-7 ---> Google Drive (embeds)
```

| ID | Flujo | Origen → Destino | Datos | Frontera |
|---|---|---|---|---|
| **DF-01** | Login / recuperación | Navegador → Nginx → Gateway → GoTrue → BD `auth` | Credenciales, tokens | TB-1, TB-2, TB-3 |
| **DF-02** | Petición autenticada | Navegador (cookie) → Nginx → Gateway → BD `public` con `SET LOCAL request.jwt.claims` | Datos de negocio según rol | TB-1, TB-2, TB-3 |
| **DF-03** | Administración de usuarios | Admin → Gateway → GoTrue Admin API + `profiles` | Roles, PII, credenciales temporales | TB-1, TB-2, TB-3 |
| **DF-04** | Mensaje → correo | Gateway inserta `mensajes` → trigger encola → Worker → SMTP | Remitente, destinatario, asunto, cuerpo | TB-3, TB-4 |
| **DF-05** | Contenido con embeds | Admin publica anuncio/evento → Frontend renderiza iframe Drive | HTML y URL externa | TB-1, TB-7 |
| **DF-06** | Respaldo / restore | BD → `pg_dump` → almacenamiento externo → restore | Copia completa de A-02..A-05 | TB-5 |
| **DF-07** | Despliegue | Repositorio → CI → registry → VPS | Código, imágenes, secretos de despliegue | TB-6 |
| **DF-08** | Emisión TLS | Certbot ↔ Let's Encrypt | Claves y certificados | TB-1 |

## 4. Fronteras de confianza

| ID | Frontera | Riesgo principal |
|---|---|---|
| **TB-1** | Internet ↔ Nginx | Spoofing de dominio/TLS, floods, payloads maliciosos |
| **TB-2** | Nginx ↔ red de aplicaciones | Exposición indebida de servicios internos, headers/CORS |
| **TB-3** | Gateway/Worker ↔ PostgreSQL/GoTrue | Escalada vía credenciales de servicio, bypass de RLS, inyección SQL |
| **TB-4** | Worker ↔ SMTP/terceros | Suplantación de correo, fuga de PII, inyección de plantillas |
| **TB-5** | Host ↔ contenedores | Escape de contenedor, montaje del socket Docker, secretos en el host |
| **TB-6** | CI/CD ↔ producción | Cadena de suministro, robo de secretos, despliegue no autorizado |
| **TB-7** | Navegador ↔ Google Drive | Contenido embebido malicioso, fuga por URL, dependencia de terceros |

## 5. Notas de exposición ya verificadas

- **Signup controla el rol.** `handle_new_user()` inserta `(raw_user_meta_data->>'rol')::user_role` sin allowlist. Un autoregistro con `rol=administrador` crea un administrador. Confirmado en el baseline consolidado (líneas 178–192) y usado por el propio spike para crear sus usuarios.
- **Perfiles visibles para todos los autenticados.** La política `Users can view active profiles for messaging` permite `SELECT` de todo perfil con `activo = true` a cualquier usuario con `auth.uid()` no nulo (baseline, línea 2134).
- **Lectura anónima.** `anon` puede leer anuncios activos dirigidos a `todos` y el catálogo de `grados` (ADR F7).
- **Sesión en `localStorage` en el origen.** El proyecto original persiste el JWT en `localStorage`; el objetivo lo reemplaza por cookie HttpOnly, pero el riesgo XSS debe tratarse igual.
- **CORS `*` en el origen.** Ambas Edge Functions responden `Access-Control-Allow-Origin: *`; el objetivo exige allowlist (RNF-008).
