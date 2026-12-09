# Integración PortalDEB ↔ Árboles para El Salvador

Contexto para desarrollar en PortalDEB (`~/portaldeb/main`, rama base `develop`) lo que
necesita el sitio estático **Árboles para El Salvador**.

## El sitio estático

- Repo: `~/arbolesElSalvador` · GitHub `david-parrillas/arboles-el-salvador`
- Prototipo publicado: https://david-parrillas.github.io/arboles-el-salvador/
- Producción futura: `https://reforestacion.ambiente.gob.sv` (reemplaza el WordPress comprometido), en
  Cloud Run (ver `docs/despliegue-gcp.md`).
- Astro 7 (páginas prerenderizadas) + islas React 19 + TanStack Query + Zod. Sin base de datos.
- Consume la API de PortalDEB con un token de Sanctum en dos momentos:
  1. **Build:** datos al HTML (SEO y respaldo).
  2. **Navegador:** las islas refrescan los datos a través del proxy del propio sitio
     (`src/pages/api/resumen.ts`), que añade el token. El navegador nunca llama a PortalDEB.
- Cliente: `src/lib/portaldeb/` (`servidor.ts`, `proxy.ts`, `build.ts`, `schemas.ts`, `queries.tsx`).

## Lo que consume hoy

| Endpoint                                         | Uso                                                 |
| ------------------------------------------------ | --------------------------------------------------- |
| `GET /api/arboles/resumen`                       | Especies, viveros y en qué viveros hay cada especie |
| Enlace (no API) `/public/viveros/solicitud/form` | Botón "Solicitar plantas"                           |

`/api/arboles/resumen` exige un token de un cliente API (Admin > Clientes API) con la ability
`arboles:read` y tiene `throttle:60,1` por token.

## Reglas de negocio acordadas

- **No se publican cantidades** de plantas (ni totales ni por vivero/especie). Sí se puede
  publicar qué especies hay, en qué viveros, y en cuántos viveros está cada especie.
- El sitio no menciona PortalDEB en textos visibles (solo afecta al sitio, no a la API).
- Commits y PRs **sin** atribución de Claude (sin `Co-Authored-By`, sin "Generated with Claude Code").

## Trabajo pendiente en PortalDEB (por prioridad)

### 1. Endpoint de disponibilidad sin cantidades — ✅ en producción

`GET /api/arboles/resumen` (`routes/api/arboles.php`) devuelve la interfaz `Resumen` del sitio
ya armada y sin cantidades: solo especies públicas, filas con `cantidad > 0`, nombre común
cortado en la primera coma, orden alfabético y sin viveros eliminados. Caché de 10 min. Pesa
~40 KB frente a los ~230 KB del inventario. El sitio ya no usa las rutas anteriores
(`/api/viveros/viveros`, `/especies/disponibles`, `/inventario`).

**Pendiente:**

1. Revisar los logs de acceso: si nadie más llama a `/api/viveros/inventario`, quitar la ruta
   o ponerla detrás de autenticación. Ninguna pantalla del Portal la usa.
2. `/viveros/{vivero}/inventario`, `/especies/{especie}/inventario` y la de asignaciones
   también muestran `cantidad` sin login; esas sí las usa el Portal, así que hay que
   ponerlas detrás de autenticación sin romper esas pantallas.

### 2. Módulo de jornadas de reforestación — ❌ descartado

Se quitó del Portal. En el sitio también se quitaron el calendario (isla `JornadasList`), el
proxy `/api/jornadas` y los datos de ejemplo.

### 3. Formulario público de voluntariado — ❌ descartado

No se va a hacer. El sitio ya no enlaza a ningún formulario de voluntarios.

### 4. CORS

El sitio ya no necesita CORS: el navegador llama al proxy del propio sitio, no a PortalDEB. Si
ninguna otra web llama a la API desde el navegador, `config/cors.php` puede dejar de aceptar
`allowed_origins => ['*']`.

## Notas

- `throttle:60,1` por token. El proxy guarda el resumen 5 min por instancia, así que PortalDEB
  recibe unas pocas peticiones por minuto aunque el sitio tenga mucho tráfico.
- Dentro de la red MARN, `portaldeb.marn.gob.sv` resuelve a IP privada (192.168.6.137). Ya no
  afecta a los visitantes (el navegador no llama a PortalDEB), pero sí a quien compile el sitio
  desde la red del MARN.
