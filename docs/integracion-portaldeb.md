# Integración PortalDEB ↔ Árboles para El Salvador

Contexto para desarrollar en PortalDEB (`~/portaldeb/main`, rama base `develop`) lo que
necesita el sitio estático **Árboles para El Salvador**.

## El sitio estático

- Repo: `~/arbolesElSalvador` · GitHub `david-parrillas/arboles-el-salvador`
- Prototipo publicado: https://david-parrillas.github.io/arboles-el-salvador/
- Producción futura: `https://reforestacion.ambiente.gob.sv` (reemplaza el WordPress comprometido)
- Astro 7 estático + islas React 19 + TanStack Query + Zod. Sin base de datos.
- Consume la API pública de PortalDEB en dos momentos:
  1. **Build** (GitHub Actions, en cada push y a diario a las 06:00 SV): datos al HTML.
  2. **Navegador**: las islas refrescan los datos en vivo (CORS).
- Cliente: `src/lib/portaldeb/` (`client.ts`, `schemas.ts`, `resumen.ts`, `queries.tsx`).

## Lo que consume hoy (rutas existentes en `routes/api/viveros.php`)

| Endpoint                                                  | Uso                                                      |
| --------------------------------------------------------- | -------------------------------------------------------- |
| `GET /api/viveros/viveros?withLocation=1`                 | id, nombre, codigo, direccion, ubicacion (GeoJSON Point) |
| `GET /api/viveros/especies/disponibles?visibility=public` | id, nombre_comun, nombre_cientifico                      |
| `GET /api/viveros/inventario`                             | vivero_id, especie_id, cantidad (~230 KB)                |
| Enlace (no API) `/public/viveros/solicitud/form`          | botón "Solicitar árboles"                                |

## Reglas de negocio acordadas

- **No se publican cantidades** de plantas (ni totales ni por vivero/especie). Sí se puede
  publicar qué especies hay, en qué viveros, y en cuántos viveros está cada especie.
- El sitio no menciona PortalDEB en textos visibles (solo afecta al sitio, no a la API).
- Commits y PRs **sin** atribución de Claude (sin `Co-Authored-By`, sin "Generated with Claude Code").

## Trabajo pendiente en PortalDEB (por prioridad)

### 1. Endpoint de disponibilidad sin cantidades — ✅ hecho (sin desplegar)

`GET /api/public/arboles/resumen` devuelve la interfaz `Resumen` del sitio ya armada y sin
cantidades: solo especies públicas, filas con `cantidad > 0`, nombre común cortado en la
primera coma, orden alfabético y sin viveros eliminados. Caché de 10 min
(`Cache::remember` + `Cache-Control: public, max-age=600`), `throttle:30,1`. Pesa ~40 KB
frente a los ~230 KB del inventario.

- **PortalDEB:** rama local `feat/sitio-arboles-el-salvador` (commit `d2799eea`, desde
  `develop`), sin push ni PR todavía por la migración. Archivos:
  `ResumenPublicoArbolesService`, `ResumenArbolesResource`, `ResumenPublicoArbolesController`,
  `routes/api/public.php` y `tests/Feature/Viveros/ResumenPublicoArbolesTest.php`. Se borró
  `resources/js/modules/viveros/services/getInventario.ts` (no lo importaba nadie).
- **Sitio:** ya lo consume (commit `6a21d8e`). Si responde 404, arma el resumen con las
  3 rutas anteriores, así que el cambio entra solo cuando se despliegue el Portal.

**Pendiente después del despliegue:**

1. Quitar el respaldo de `cargarResumen()` en el sitio (TODO en `src/lib/portaldeb/resumen.ts`).
2. Revisar los logs de acceso del servidor: si nadie más llama a `/api/viveros/inventario`,
   quitar la ruta o ponerla detrás de autenticación. Ninguna pantalla del Portal la usa.
3. `/viveros/{vivero}/inventario`, `/especies/{especie}/inventario` y la de asignaciones
   también muestran `cantidad` sin login; esas sí las usa el Portal, así que hay que
   ponerlas detrás de autenticación sin romper esas pantallas.

### 2. Módulo de jornadas de reforestación — ❌ descartado

Se quitó del Portal. En el sitio también se quitaron el calendario (isla `JornadasList`), el
proxy `/api/jornadas` y los datos de ejemplo.

### 3. Formulario público de voluntariado

El sitio enlaza a `/public/voluntarios/form` (aún no existe). Mismo patrón que el
formulario público de solicitud de árboles (Turnstile, throttle).

### 4. CORS

`config/cors.php` tiene `allowed_origins => ['*']`. Restringir las rutas públicas a:
`https://reforestacion.ambiente.gob.sv`, `https://david-parrillas.github.io` (prototipo),
`http://localhost:4321` (dev). GitHub Actions no necesita CORS (es servidor).

## Notas

- Throttle actual de la API pública: `throttle:30,1`. Suficiente si el resumen va cacheado.
- Dentro de la red MARN, `portaldeb.marn.gob.sv` resuelve a IP privada (192.168.6.137) y
  Chrome pide permiso de "red local" en el sitio. Fuera de la red no pasa. Solución de
  infraestructura: DNS dividido o servir la API bajo el dominio del sitio.
- Después del despliegue, en el sitio: quitar el respaldo por 404 de `cargarResumen()`.
