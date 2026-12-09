# syntax=docker/dockerfile:1.7
# Imagen de producción para Cloud Run: páginas prerenderizadas + proxy /api/* con el token de PortalDEB.
#
#   docker build --secret id=portaldeb_token,env=PORTALDEB_TOKEN -t arboles .
#   docker run -p 8080:8080 -e PORTALDEB_TOKEN arboles
#
# El token entra al build como secreto de BuildKit: no queda en capas, historial ni en la imagen final.
# En Cloud Build lo lee de Secret Manager (ver cloudbuild.yaml y docs/despliegue-gcp.md).
#
# A diferencia de las apps Laravel, aquí no hay nginx, supervisor ni entrypoint: el servidor standalone
# de Astro sirve los archivos estáticos y las rutas /api/* él solo, y lee la configuración de process.env
# (Cloud Run la inyecta con --set-env-vars / --set-secrets), así que no hace falta escribir un .env.

ARG NODE_VERSION=24

# bookworm-slim fijo (no solo "slim") para que una nueva versión de Debian no cambie la imagen sin avisar.
FROM node:${NODE_VERSION}-bookworm-slim AS base
ENV PNPM_HOME=/pnpm PATH=/pnpm:$PATH
# corepack instala la versión de pnpm fijada en package.json ("packageManager").
RUN corepack enable
WORKDIR /app
COPY package.json pnpm-lock.yaml ./

FROM base AS prod-deps
RUN --mount=type=cache,id=pnpm,target=/pnpm/store pnpm install --prod --frozen-lockfile

FROM base AS build
RUN --mount=type=cache,id=pnpm,target=/pnpm/store pnpm install --frozen-lockfile
COPY . .
ARG PORTALDEB_URL=https://portaldeb.marn.gob.sv
ARG SITE_URL
ARG PUBLIC_PROTOTIPO
ENV PORTALDEB_URL=${PORTALDEB_URL} SITE_URL=${SITE_URL} PUBLIC_PROTOTIPO=${PUBLIC_PROTOTIPO}
# Rompe la caché del paso de compilación en cada build. El build escribe en el HTML los datos de PortalDEB,
# y un secreto montado no cuenta para la caché: sin esto, la recompilación diaria (mismo código) reutilizaría
# la capa anterior y publicaría datos viejos. Cloud Build pasa su $BUILD_ID.
ARG BUILD_ID=local
# El certificado del Portal lo firma la CA interna del MARN, que Node no trae: se agrega sin desactivar TLS.
ENV NODE_EXTRA_CA_CERTS=/app/certs/marn-ca.pem
RUN --mount=type=secret,id=portaldeb_token,required=true \
    echo "build ${BUILD_ID}" && \
    PORTALDEB_TOKEN="$(cat /run/secrets/portaldeb_token)" pnpm build

FROM node:${NODE_VERSION}-bookworm-slim AS runtime
ENV NODE_ENV=production HOST=0.0.0.0 PORT=8080 NODE_EXTRA_CA_CERTS=/app/certs/marn-ca.pem
WORKDIR /app
COPY --from=prod-deps /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
COPY certs ./certs
COPY package.json ./
# El sitio no escribe en disco: corre como el usuario sin privilegios de la imagen de Node.
USER node
EXPOSE 8080
# Cloud Run define PORT; PORTALDEB_URL y PORTALDEB_TOKEN se inyectan en el servicio.
CMD ["node", "./dist/server/entry.mjs"]
