# 01. Modelo de amenazas: alcance y metodología

## 1. Propósito

Producir el modelo de amenazas inicial del sistema objetivo (VPS autoalojado, arquitectura híbrida) como insumo verificable para el diseño (Fase 1), la implementación (Fases 2–4) y la validación de seguridad (Fase 5). Cubre la tarea 0.5 del backlog y aporta evidencia para el punto 6 del SENA (*Seguridad informática*), enlazado a los RNF-006 a RNF-014.

## 2. Alcance

- Arquitectura objetivo completa: Nginx/TLS, frontend estático (React/Vite), gateway Node/TS, GoTrue, PostgreSQL `supabase/postgres` con RLS, worker de correo, host Docker/VPS y cadena CI/CD.
- Activos de datos del SRS: identidad y sesión, PII de estudiantes y familias, notas/boletines/asistencias, seguimientos y permisos, mensajería y cola de correo, configuración de autorización y secretos.
- Hallazgos ya probados en Fase 0: contrato `auth.uid()` (ADR F1–F4), fixes F5/F6, lectura anónima F7, deltas de visibilidad F8, matriz RLS consolidada 48/48 y denegaciones de escritura 2/2.
- Nivel de análisis: diseño, previo a implementación. No sustituye un pentest ni la auditoría OWASP ASVS de Fase 5.

## 3. Fuera de alcance

- Pruebas dinámicas de penetración y revisión línea a línea de código (Fase 5, tarea 5.1).
- Endurecimiento efectivo del VPS (Fase 2.4) y del pipeline (Fase 6.1); aquí se enumeran como controles, no se ejecutan.
- Internals de terceros (Google Drive, proveedor SMTP, registry de imágenes).
- Cumplimiento legal específico (por ejemplo, tratamiento de datos de menores); se señala como decisión pendiente, no se certifica.
- Mitigación volumétrica DDoS más allá de límites básicos de Nginx y fail2ban; un VPS único no es un anti-DDoS.

## 4. Método

STRIDE aplicado por elemento y por cruce de frontera de confianza, con registro de riesgo cuantitativo simple:

- **Probabilidad (L)** e **impacto (I)**: escala 1–5.
- **Puntaje**: `L × I`. Bandas: Crítico 20–25, Alto 12–19, Medio 6–11, Bajo 1–5.
- Cada amenaza tiene ID estable (`T-xx`), componente, activos afectados, mitigación propuesta y trazabilidad a RNF/backlog.
- Las decisiones de producto o arquitectura que no pueden resolverse en este documento se registran como `D-x` en `04-registro-riesgos.md`.

| Letra | Categoría | Pregunta guía |
|---|---|---|
| **S** | Spoofing | ¿Puede alguien hacerse pasar por otro usuario, servicio o dominio? |
| **T** | Tampering | ¿Puede alterarse dato, código o configuración sin detección? |
| **R** | Repudiation | ¿Puede negarse una acción sensible sin evidencia confiable? |
| **I** | Information disclosure | ¿Puede filtrarse información a quien no le corresponde? |
| **D** | Denial of service | ¿Puede degradarse o bloquearse el servicio? |
| **E** | Elevation of privilege | ¿Puede obtenerse más autoridad que la asignada? |

## 5. Insumos

| Insumo | Uso |
|---|---|
| `01-analisis-levantamiento-requisitos/` (RF/RNF/actores/trazabilidad) | Activos, actores y requisitos de seguridad |
| `proposal.md` y `tasks.md` | Arquitectura objetivo, fases y deuda conocida del origen |
| `adr-auth-rls-contract.md` (F1–F8) | Contrato auth/RLS y hallazgos probados |
| `db/README.md` + baseline consolidado | Superficie real de políticas y funciones |
| Proyecto origen (solo lectura) | Evidencia de gaps: CORS `*`, JWT en `localStorage`, rutas protegidas en cliente, sin rate limit/CAPTCHA/auditoría |
| `docker/spike-auth-rls/` | Matriz RLS y verificaciones de escritura |

## 6. Supuestos

- Despliegue en un único VPS, expuesto a internet, con TLS terminado en Nginx.
- El gateway corre con un rol de base **sin** `BYPASSRLS`; ninguna ruta pública usa credenciales de superusuario.
- En producción el alta de usuarios es administrativa; el autoregistro público queda deshabilitado (ver `D1`).
- Correo saliente vía proveedor SMTP autenticado; respaldos fuera del VPS.
- Un solo tenant (una institución); no hay aislamiento multi-institución.

## 7. Limitaciones

- El modelo describe el diseño; la implementación puede introducir desviaciones que deben re-evaluarse.
- Las políticas analizadas provienen del snapshot consolidado; cambios futuros de RLS requieren actualizar este documento.
- No se modelan ataques físicos al VPS ni compromiso del proveedor de hosting.
- La ausencia de una amenaza en este documento no implica ausencia de riesgo: STRIDE es una guía, no una enumeración exhaustiva.

## 8. Uso y mantenimiento

- **Fase 1 (Diseño):** cada subsistema debe declarar cómo resuelve las amenazas que le corresponden y cerrar las decisiones `D-x`.
- **Fase 5 (Seguridad):** verificar los controles con pruebas adversariales de RLS (5.5), checklist ASVS/Top 10 (5.1) y escaneos (5.4).
- **Fase 2/4/6:** implementar los controles de infraestructura, gateway y CI referenciados.
- Revisar este modelo ante cambios de arquitectura, de modelo de autenticación o de políticas RLS.
